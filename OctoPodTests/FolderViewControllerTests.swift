import UIKit
import XCTest
@testable import OctoPod

final class FolderViewControllerTests: XCTestCase {

    func testDeletingWhileSearchingRemovesTheSelectedFileFromTheFolder() throws {
        let (controller, folder, cleanup) = try makeFolderFixture(fileNames: ["bracket.gcode", "cover.gcode", "spool.gcode"])
        defer { cleanup() }
        let files = try XCTUnwrap(folder.children)
        let (first, second, last) = (files[0], files[1], files[2])

        controller.searchBar.text = "spool"
        controller.searchBar(controller.searchBar, textDidChange: "spool")
        XCTAssertEqual(controller.searchedFiles, [last])

        controller.tableView.selectRow(at: IndexPath(row: 0, section: 0), animated: false, scrollPosition: .none)
        controller.backFromDelete(UIStoryboardSegue(identifier: nil, source: controller, destination: controller))

        XCTAssertEqual(controller.searchedFiles, [])
        XCTAssertEqual(controller.files, [first, second])
        XCTAssertEqual(folder.children, [first, second])
    }

    func testDeletingLaterSearchMatchAndReenteringFolderKeepsRemainingFiles() throws {
        let (controller, folder, cleanup) = try makeFolderFixture(fileNames: [
            "alpha.gcode",
            "cover-small.gcode",
            "bracket.gcode",
            "cover-large.gcode"
        ])
        defer { cleanup() }
        let files = try XCTUnwrap(folder.children)
        let (alpha, coverSmall, bracket, coverLarge) = (files[0], files[1], files[2], files[3])

        controller.searchBar.text = "cover"
        controller.searchBar(controller.searchBar, textDidChange: "cover")
        XCTAssertEqual(controller.searchedFiles, [coverSmall, coverLarge])

        controller.tableView.selectRow(at: IndexPath(row: 1, section: 0), animated: false, scrollPosition: .none)
        controller.backFromDelete(UIStoryboardSegue(identifier: nil, source: controller, destination: controller))

        XCTAssertEqual(controller.searchedFiles, [coverSmall])
        XCTAssertEqual(controller.files, [alpha, coverSmall, bracket])
        XCTAssertEqual(folder.children, [alpha, coverSmall, bracket])

        // Leaving and re-entering reloads `files` from the in-memory `folder.children`.
        controller.searchBarCancelButtonClicked(controller.searchBar)
        controller.beginAppearanceTransition(true, animated: false)
        controller.endAppearanceTransition()
        defer {
            controller.beginAppearanceTransition(false, animated: false)
            controller.endAppearanceTransition()
        }

        XCTAssertEqual(controller.files, [alpha, coverSmall, bracket])
        XCTAssertEqual(folder.children, [alpha, coverSmall, bracket])
        XCTAssertEqual(controller.tableView.numberOfRows(inSection: 0), 3)
    }

    func testDeletingWithoutSearchRemovesTheSelectedFileFromTheFolder() throws {
        let (controller, folder, cleanup) = try makeFolderFixture(fileNames: ["bracket.gcode", "cover.gcode", "spool.gcode"])
        defer { cleanup() }
        let files = try XCTUnwrap(folder.children)
        let (first, last) = (files[0], files[2])

        controller.tableView.selectRow(at: IndexPath(row: 1, section: 0), animated: false, scrollPosition: .none)
        controller.backFromDelete(UIStoryboardSegue(identifier: nil, source: controller, destination: controller))

        XCTAssertEqual(controller.files, [first, last])
        XCTAssertEqual(folder.children, [first, last])
    }

    private func makeFolderFixture(fileNames: [String]) throws -> (FolderViewController, PrintFile, () -> Void) {
        let storyboard = UIStoryboard(name: "Main", bundle: Bundle(for: FolderViewController.self))
        let controller = try XCTUnwrap(storyboard.instantiateViewController(withIdentifier: "FolderViewController") as? FolderViewController)

        // Without an HTTP client the delete request is not sent.
        let restClient = try XCTUnwrap(controller.octoprintClient.octoPrintRESTClient)
        let httpClient = restClient.httpClient
        restClient.httpClient = nil

        let files = fileNames.map(makeFile)
        let folder = PrintFile()
        folder.display = "parts"
        folder.type = "folder"
        folder.origin = "local"
        folder.path = "parts"
        folder.children = files
        controller.folder = folder
        controller.files = files
        controller.loadViewIfNeeded()

        return (controller, folder, {
            restClient.httpClient = httpClient
        })
    }

    private func makeFile(_ name: String) -> PrintFile {
        let file = PrintFile()
        file.display = name
        file.name = name
        file.path = "parts/\(name)"
        file.origin = "local"
        file.type = "machinecode"
        return file
    }
}
