#!/usr/bin/env python3
"""Render a Markdown test summary from an Xcode .xcresult bundle for $GITHUB_STEP_SUMMARY."""

from __future__ import annotations

import argparse
import json
import os
import subprocess
import sys
from pathlib import Path
from typing import Any, Dict, List, Tuple


def run_xcresulttool(subcommand: str, path: Path) -> Dict[str, Any]:
    output = subprocess.check_output(
        ["xcrun", "xcresulttool", "get", "test-results", subcommand, "--path", str(path)],
        text=True,
    )
    return json.loads(output)


def format_duration(seconds: float) -> str:
    if seconds < 1:
        return f"{seconds:.2f}s"
    if seconds < 60:
        return f"{seconds:.1f}s"
    minutes = int(seconds // 60)
    rem = seconds - minutes * 60
    return f"{minutes}m {rem:.1f}s"


def collect_suites(node: Dict[str, Any], out: List[Tuple[str, int, int, int, float]]) -> None:
    if node.get("nodeType") == "Test Suite":
        passed = failed = skipped = 0
        duration = 0.0
        for child in node.get("children", []):
            if child.get("nodeType") != "Test Case":
                continue
            res = child.get("result", "")
            if res == "Passed":
                passed += 1
            elif res == "Skipped":
                skipped += 1
            else:
                failed += 1
            duration += float(child.get("durationInSeconds") or 0.0)
        if passed + failed + skipped > 0:
            out.append((node.get("name", "Unknown"), passed, failed, skipped, duration))
        return
    for child in node.get("children", []):
        collect_suites(child, out)


def render_markdown(title: str, xcresult: Path) -> str:
    if not xcresult.exists():
        return f"### {title}\n\nNo `.xcresult` bundle was produced (build or test host likely failed before tests ran).\n\n"

    summary = run_xcresulttool("summary", xcresult)
    tests = run_xcresulttool("tests", xcresult)

    result = summary.get("result", "Unknown")
    icon = "✅" if result == "Passed" else "❌"
    total = summary.get("totalTestCount", 0)
    passed = summary.get("passedTests", 0)
    failed = summary.get("failedTests", 0)
    skipped = summary.get("skippedTests", 0)
    start = summary.get("startTime")
    finish = summary.get("finishTime")
    duration_text = format_duration(max(0.0, float(finish) - float(start))) if start and finish else "n/a"

    device_text = "Unknown"
    devices = summary.get("devicesAndConfigurations") or []
    if devices:
        dev = devices[0].get("device", {})
        name = dev.get("deviceName", "Simulator")
        os_ver = dev.get("osVersion", "")
        platform = dev.get("platform", "")
        device_text = f"{name} ({platform} {os_ver})".strip()

    lines = [
        f"### {icon} {title}",
        "",
        "| Status | Device | Total | Passed | Failed | Skipped | Duration |",
        "| --- | --- | ---: | ---: | ---: | ---: | ---: |",
        f"| **{result}** | {device_text} | {total} | {passed} | {failed} | {skipped} | {duration_text} |",
        "",
    ]

    failures = summary.get("testFailures") or []
    if failures:
        lines.append("#### Failures")
        lines.append("")
        for failure in failures:
            test_name = failure.get("testName") or failure.get("testIdentifierString") or "Unknown test"
            message = (failure.get("failureText") or "").strip().replace("\n", " ")
            lines.append(f"- **`{test_name}`**: {message}")
        lines.append("")

    suites: List[Tuple[str, int, int, int, float]] = []
    for root in tests.get("testNodes", []):
        collect_suites(root, suites)

    if suites:
        lines.append(f"<details><summary>Suite breakdown ({len(suites)} suites)</summary>")
        lines.append("")
        lines.append("| Suite | Passed | Failed | Skipped | Duration |")
        lines.append("| --- | ---: | ---: | ---: | ---: |")
        for name, s_pass, s_fail, s_skip, s_dur in sorted(suites, key=lambda item: item[0]):
            badge = "❌ " if s_fail > 0 else ""
            lines.append(f"| {badge}`{name}` | {s_pass} | {s_fail} | {s_skip} | {format_duration(s_dur)} |")
        lines.append("")
        lines.append("</details>")
        lines.append("")

    return "\n".join(lines) + "\n"


def main() -> int:
    parser = argparse.ArgumentParser(description="Write Markdown test summary from .xcresult.")
    parser.add_argument("--title", required=True)
    parser.add_argument("--xcresult", required=True)
    parser.add_argument("--output", default=os.environ.get("GITHUB_STEP_SUMMARY", ""))
    args = parser.parse_args()

    markdown = render_markdown(args.title, Path(args.xcresult))
    if args.output:
        with open(args.output, "a", encoding="utf-8") as fh:
            fh.write(markdown)
    else:
        print(markdown)
    return 0


if __name__ == "__main__":
    sys.exit(main())
