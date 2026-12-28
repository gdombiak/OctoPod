#!/usr/bin/env python3
"""Determine which OctoPod CI jobs (ios, watch, tvos) need to run for a set of changed files.

Parses OctoPod.xcodeproj/project.pbxproj directly so shared files (e.g. HTTPClient.swift,
OctoPrintRESTClient.swift, WatchPanelInfo.swift, Core Data models, Assets) automatically map
to the exact Xcode targets that compile or bundle them.
"""

from __future__ import annotations

import argparse
import os
import posixpath
import re
import subprocess
import sys
from pathlib import Path
from typing import Dict, Iterable, List, Set, Tuple

IOS_TARGETS = {
    "OctoPod",
    "OctoPodTests",
    "OctoPod Widget",
    "OctoPod Intent",
    "OctoPod Notification Extension",
    "OctoPod Intent UI - Take Snapshot",
    "OctoPodWidget14Extension",
}
WATCH_EMBEDDED_TARGETS = {
    "OctoPod Watch",
    "OctoPod Watch Extension",
}
WATCH_TEST_TARGETS = {
    "OctoPod Watch Extension Tests",
}
TVOS_TARGETS = {
    "OctoPod TV",
    "OctoPod TVUITests",
}

DOC_ONLY_EXACT = {
    ".github/FUNDING.yml",
    "LICENSE",
    "LICENSE.md",
    "LICENSE.txt",
}
DOC_ONLY_PREFIXES = (
    "docs/",
    "images/",
    "screenshots/",
)
ALL_TARGETS_FILES = {
    ".gitignore",
    "OctoPod.xcodeproj/project.pbxproj",
    "OctoPod.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved",
    ".github/workflows/ci.yml",
}
ALL_TARGETS_PREFIXES = (
    ".github/scripts/",
)
SCHEME_JOBS = {
    "OctoPod.xcodeproj/xcshareddata/xcschemes/OctoPod.xcscheme": {"ios"},
    "OctoPod.xcodeproj/xcshareddata/xcschemes/OctoPod Watch.xcscheme": {"watch"},
    "OctoPod.xcodeproj/xcshareddata/xcschemes/OctoPod TV.xcscheme": {"tvos"},
}


def jobs_for_target(target_name: str) -> Set[str]:
    if target_name in IOS_TARGETS:
        return {"ios"}
    if target_name in WATCH_EMBEDDED_TARGETS:
        # OctoPod embeds the Watch app and OctoPodTests compiles shared Watch model files.
        return {"watch", "ios"}
    if target_name in WATCH_TEST_TARGETS:
        return {"watch"}
    if target_name in TVOS_TARGETS:
        return {"tvos"}
    return {"ios", "watch", "tvos"}


def _unquote(value: str) -> str:
    value = value.strip()
    if len(value) >= 2 and value[0] == '"' and value[-1] == '"':
        return value[1:-1].replace('\\"', '"').replace("\\\\", "\\")
    return value


def _extract_section(text: str, section_name: str) -> str:
    pattern = (
        rf"/\* Begin {re.escape(section_name)} section \*/"
        r"(.*?)"
        rf"/\* End {re.escape(section_name)} section \*/"
    )
    match = re.search(pattern, text, re.S)
    return match.group(1) if match else ""


def _parse_pbx_objects(section_text: str) -> Dict[str, str]:
    """Parse top-level `<24-HEX> /* comment */ = { ... };` entries in a pbxproj section."""
    objects: Dict[str, str] = {}
    i = 0
    n = len(section_text)
    header_re = re.compile(r"([A-F0-9]{24})(?:\s*/\*.*?\*/)?\s*=\s*\{")
    while i < n:
        match = header_re.search(section_text, i)
        if not match:
            break
        obj_id = match.group(1)
        start = match.end()
        depth = 1
        in_string = False
        j = start
        while j < n and depth > 0:
            ch = section_text[j]
            if in_string:
                if ch == "\\":
                    j += 2
                    continue
                if ch == '"':
                    in_string = False
            else:
                if ch == '"':
                    in_string = True
                elif ch == "{":
                    depth += 1
                elif ch == "}":
                    depth -= 1
            j += 1
        objects[obj_id] = section_text[start : j - 1]
        i = j
    return objects


def _extract_field(body: str, field: str) -> str | None:
    match = re.search(rf"\b{re.escape(field)}\s*=\s*(\"[^\"]*\"|[^;]+);", body)
    if not match:
        return None
    raw = re.sub(r"/\*.*?\*/", "", match.group(1)).strip()
    return _unquote(raw)


def _extract_id_list(body: str, field: str) -> List[str]:
    match = re.search(rf"\b{re.escape(field)}\s*=\s*\((.*?)\);", body, re.S)
    if not match:
        return []
    return re.findall(r"\b([A-F0-9]{24})\b", match.group(1))


def load_pbxproj_target_paths(pbxproj_path: Path) -> Dict[str, Set[str]]:
    """Return mapping of repo-relative file/bundle path -> set of CI jobs (`ios`, `watch`, `tvos`)."""
    text = pbxproj_path.read_text(encoding="utf-8")

    projects = _parse_pbx_objects(_extract_section(text, "PBXProject"))
    groups = _parse_pbx_objects(_extract_section(text, "PBXGroup"))
    variant_groups = _parse_pbx_objects(_extract_section(text, "PBXVariantGroup"))
    version_groups = _parse_pbx_objects(_extract_section(text, "XCVersionGroup"))
    file_refs = _parse_pbx_objects(_extract_section(text, "PBXFileReference"))
    build_files = _parse_pbx_objects(_extract_section(text, "PBXBuildFile"))
    sources_phases = _parse_pbx_objects(_extract_section(text, "PBXSourcesBuildPhase"))
    resources_phases = _parse_pbx_objects(_extract_section(text, "PBXResourcesBuildPhase"))
    native_targets = _parse_pbx_objects(_extract_section(text, "PBXNativeTarget"))
    config_lists = _parse_pbx_objects(_extract_section(text, "XCConfigurationList"))
    build_configs = _parse_pbx_objects(_extract_section(text, "XCBuildConfiguration"))

    # Resolve full repo-relative path for every file reference, variant group, and version group.
    node_paths: Dict[str, str] = {}

    def walk_group(group_id: str, prefix: str) -> None:
        body = groups.get(group_id) or variant_groups.get(group_id) or version_groups.get(group_id)
        if body is None:
            return
        own_path = _extract_field(body, "path")
        source_tree = _extract_field(body, "sourceTree")
        if own_path:
            if source_tree == "SOURCE_ROOT":
                current = posixpath.normpath(own_path)
            else:
                current = posixpath.normpath(posixpath.join(prefix, own_path)) if prefix else posixpath.normpath(own_path)
        else:
            current = prefix

        if group_id in variant_groups or group_id in version_groups:
            node_paths[group_id] = current

        for child_id in _extract_id_list(body, "children"):
            if child_id in groups or child_id in variant_groups or child_id in version_groups:
                walk_group(child_id, current)
            elif child_id in file_refs:
                ref_body = file_refs[child_id]
                ref_path = _extract_field(ref_body, "path")
                ref_tree = _extract_field(ref_body, "sourceTree")
                if not ref_path:
                    continue
                if ref_tree == "SOURCE_ROOT":
                    full_path = posixpath.normpath(ref_path)
                elif ref_tree == "<group>":
                    full_path = posixpath.normpath(posixpath.join(current, ref_path)) if current else posixpath.normpath(ref_path)
                else:
                    continue
                node_paths[child_id] = full_path

    for proj_body in projects.values():
        main_group = _extract_field(proj_body, "mainGroup")
        if main_group:
            walk_group(main_group, "")

    # Map PBXBuildFile -> fileRef
    build_file_to_ref: Dict[str, str] = {}
    for bf_id, bf_body in build_files.items():
        ref_id = _extract_field(bf_body, "fileRef")
        if ref_id:
            build_file_to_ref[bf_id] = ref_id

    path_to_jobs: Dict[str, Set[str]] = {}

    def record_path(path: str, jobs: Set[str]) -> None:
        normalized = posixpath.normpath(path)
        if normalized.startswith("./"):
            normalized = normalized[2:]
        path_to_jobs.setdefault(normalized, set()).update(jobs)

    for target_body in native_targets.values():
        target_name = _extract_field(target_body, "name")
        if not target_name:
            continue
        jobs = jobs_for_target(target_name)

        # Sources and Resources build phases
        for phase_id in _extract_id_list(target_body, "buildPhases"):
            phase_body = sources_phases.get(phase_id) or resources_phases.get(phase_id)
            if not phase_body:
                continue
            for bf_id in _extract_id_list(phase_body, "files"):
                ref_id = build_file_to_ref.get(bf_id)
                if not ref_id:
                    continue
                if ref_id in variant_groups:
                    for child_id in _extract_id_list(variant_groups[ref_id], "children"):
                        if child_id in node_paths:
                            record_path(node_paths[child_id], jobs)
                elif ref_id in version_groups:
                    if ref_id in node_paths:
                        record_path(node_paths[ref_id], jobs)
                    for child_id in _extract_id_list(version_groups[ref_id], "children"):
                        if child_id in node_paths:
                            record_path(node_paths[child_id], jobs)
                elif ref_id in node_paths:
                    record_path(node_paths[ref_id], jobs)

        # Target Info.plist and entitlements from build settings
        config_list_id = _extract_field(target_body, "buildConfigurationList")
        if config_list_id and config_list_id in config_lists:
            for cfg_id in _extract_id_list(config_lists[config_list_id], "buildConfigurations"):
                cfg_body = build_configs.get(cfg_id, "")
                for setting in ("INFOPLIST_FILE", "CODE_SIGN_ENTITLEMENTS"):
                    val = _extract_field(cfg_body, setting)
                    if val and not val.startswith("$"):
                        record_path(val, jobs)

    return path_to_jobs


def is_doc_only(path: str) -> bool:
    if path in DOC_ONLY_EXACT:
        return True
    if any(path.startswith(prefix) for prefix in DOC_ONLY_PREFIXES):
        return True
    if path.lower().endswith(".md"):
        return True
    return False


def classify_changed_files(
    changed_files: Iterable[str],
    path_to_jobs: Dict[str, Set[str]],
) -> Tuple[Set[str], Dict[str, Set[str]]]:
    selected_jobs: Set[str] = set()
    reasons: Dict[str, Set[str]] = {}

    # Pre-sort container paths (e.g. Assets.xcassets, .xcdatamodeld) for prefix matching
    container_paths = [
        (p, jobs)
        for p, jobs in path_to_jobs.items()
        if any(p.endswith(ext) for ext in (".xcassets", ".xcdatamodeld", ".xcdatamodel", ".bundle", ".intentdefinition"))
    ]

    for raw in changed_files:
        path = posixpath.normpath(raw.strip())
        if not path or path == ".":
            continue
        if path.startswith("./"):
            path = path[2:]

        if path in ALL_TARGETS_FILES or any(path.startswith(prefix) for prefix in ALL_TARGETS_PREFIXES):
            jobs = {"ios", "watch", "tvos"}
        elif path in SCHEME_JOBS:
            jobs = set(SCHEME_JOBS[path])
        elif is_doc_only(path):
            jobs = set()
        elif path in path_to_jobs:
            jobs = set(path_to_jobs[path])
        else:
            matched: Set[str] = set()
            for container, c_jobs in container_paths:
                if path == container or path.startswith(container + "/"):
                    matched.update(c_jobs)
            if matched:
                jobs = matched
            elif path.startswith("OctoPod TV/") or path.startswith("OctoPod TVUITests/"):
                jobs = {"tvos"}
            elif path.startswith("OctoPod Watch Extension Tests/"):
                jobs = {"watch"}
            elif path.startswith("OctoPod Watch/") or path.startswith("OctoPod Watch Extension/"):
                jobs = {"watch", "ios"}
            elif path.startswith("OctoPodTests/"):
                jobs = {"ios"}
            else:
                # Safe fallback for unrecognized non-doc files (e.g. new source or config files)
                jobs = {"ios", "watch", "tvos"}

        selected_jobs.update(jobs)
        reasons[path] = jobs

    return selected_jobs, reasons


def git_changed_files(base: str, head: str) -> List[str]:
    if not base or set(base) == {"0"}:
        # Initial push or force-push with zero SHA -> diff against parent commit if available.
        parent = subprocess.run(
            ["git", "rev-parse", "--verify", f"{head}^"],
            capture_output=True,
            text=True,
        )
        if parent.returncode != 0:
            return ["OctoPod.xcodeproj/project.pbxproj"]
        base = parent.stdout.strip()

    # Use two-dot diff when base is already an ancestor, three-dot for PR branches.
    merge_base = subprocess.run(
        ["git", "merge-base", base, head],
        capture_output=True,
        text=True,
    )
    diff_range = f"{merge_base.stdout.strip()}..{head}" if merge_base.returncode == 0 else f"{base}..{head}"
    output = subprocess.check_output(["git", "diff", "--name-only", diff_range], text=True)
    return [line for line in output.splitlines() if line.strip()]


def main() -> int:
    parser = argparse.ArgumentParser(description="Detect impacted OctoPod CI jobs from changed files.")
    parser.add_argument("--pbxproj", default="OctoPod.xcodeproj/project.pbxproj")
    parser.add_argument("--base", default="")
    parser.add_argument("--head", default="HEAD")
    parser.add_argument("--all", action="store_true", help="Force all jobs to run (e.g. workflow_dispatch).")
    parser.add_argument("--files", nargs="*", help="Explicit changed file list (for local testing).")
    parser.add_argument("--github-output", default=os.environ.get("GITHUB_OUTPUT", ""))
    parser.add_argument("--github-summary", default=os.environ.get("GITHUB_STEP_SUMMARY", ""))
    args = parser.parse_args()

    if args.all:
        selected = {"ios", "watch", "tvos"}
        reasons = {"(manual workflow_dispatch)": set(selected)}
    else:
        path_to_jobs = load_pbxproj_target_paths(Path(args.pbxproj))
        files = args.files if args.files is not None else git_changed_files(args.base, args.head)
        selected, reasons = classify_changed_files(files, path_to_jobs)

    flags = {job: ("true" if job in selected else "false") for job in ("ios", "watch", "tvos")}

    if args.github_output:
        with open(args.github_output, "a", encoding="utf-8") as fh:
            for job, val in flags.items():
                fh.write(f"{job}={val}\n")

    if args.github_summary:
        with open(args.github_summary, "a", encoding="utf-8") as fh:
            fh.write("### Target Impact Detection\n\n")
            fh.write("| Job | Scheduled |\n| --- | --- |\n")
            fh.write(f"| iOS Tests | {'Yes' if 'ios' in selected else 'Skipped'} |\n")
            fh.write(f"| Watch Tests | {'Yes' if 'watch' in selected else 'Skipped'} |\n")
            fh.write(f"| tvOS Build | {'Yes' if 'tvos' in selected else 'Skipped'} |\n\n")
            if reasons:
                fh.write("<details><summary>Changed files</summary>\n\n")
                for path, jobs in sorted(reasons.items()):
                    label = ", ".join(sorted(jobs)) if jobs else "none (docs/meta)"
                    fh.write(f"- `{path}` → {label}\n")
                fh.write("\n</details>\n\n")

    print(f"ios={flags['ios']} watch={flags['watch']} tvos={flags['tvos']}")
    for path, jobs in sorted(reasons.items()):
        label = ", ".join(sorted(jobs)) if jobs else "none"
        print(f"  {path} -> {label}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
