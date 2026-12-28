import UIKit
import XCTest
@testable import OctoPod

final class FolderViewControllerTests: XCTestCase {

    func testDeletingWhileSearchingRemovesTheSelectedFileFromTheFolder() throws {
        let storyboard = UIStoryboard(name: "Main", bundle: Bundle(for: FolderViewController.self))
        let controller = try XCTUnwrap(storyboard.instantiateViewController(withIdentifier: "FolderViewController") as? FolderViewController)

        // Without an HTTP client the delete request is not sent.
        let restClient = try XCTUnwrap(controller.octoprintClient.octoPrintRESTClient)
        let httpClient = restClient.httpClient
        restClient.httpClient = nil
        defer { restClient.httpClient = httpClient }

        let first = makeFile("bracket.gcode")
        let second = makeFile("cover.gcode")
        let last = makeFile("spool.gcode")
        let folder = PrintFile()
        folder.display = "parts"
        folder.type = "folder"
        folder.children = [first, second, last]
        controller.folder = folder
        controller.files = [first, second, last]

        controller.loadViewIfNeeded()
        controller.searchBar.text = "spool"
        controller.searchBar(controller.searchBar, textDidChange: "spool")
        XCTAssertEqual(controller.searchedFiles, [last])

        controller.tableView.selectRow(at: IndexPath(row: 0, section: 0), animated: false, scrollPosition: .none)
        controller.backFromDelete(UIStoryboardSegue(identifier: nil, source: controller, destination: controller))

        XCTAssertEqual(controller.searchedFiles, [])
        XCTAssertEqual(controller.files, [first, second])
        XCTAssertEqual(folder.children, [first, second])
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
