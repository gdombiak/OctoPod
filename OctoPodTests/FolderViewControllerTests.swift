import CoreData
import UIKit
import XCTest
@testable import OctoPod

final class FolderViewControllerTests: PrinterManagerTestCase {

    func testDeletingWhileSearchingRemovesTheSelectedFileFromTheFolder() throws {
        let (controller, folder) = try makeFolderFixture(fileNames: ["bracket.gcode", "cover.gcode", "spool.gcode"])
        let files = try XCTUnwrap(folder.children)
        let (first, second, last) = (files[0], files[1], files[2])

        controller.searchBar.text = "spool"
        controller.searchBar(controller.searchBar, textDidChange: "spool")
        XCTAssertEqual(controller.searchedFiles, [last])

        controller.tableView.selectRow(at: IndexPath(row: 0, section: 0), animated: false, scrollPosition: .none)
        deleteSelectedFile(from: controller)

        XCTAssertEqual(controller.searchedFiles, [])
        XCTAssertEqual(controller.files, [first, second])
        XCTAssertEqual(folder.children, [first, second])
    }

    func testDeletingLaterSearchMatchAndReenteringFolderKeepsRemainingFiles() throws {
        let (controller, folder) = try makeFolderFixture(fileNames: [
            "alpha.gcode",
            "cover-small.gcode",
            "bracket.gcode",
            "cover-large.gcode"
        ])
        let files = try XCTUnwrap(folder.children)
        let (alpha, coverSmall, bracket, coverLarge) = (files[0], files[1], files[2], files[3])

        controller.searchBar.text = "cover"
        controller.searchBar(controller.searchBar, textDidChange: "cover")
        XCTAssertEqual(controller.searchedFiles, [coverSmall, coverLarge])

        controller.tableView.selectRow(at: IndexPath(row: 1, section: 0), animated: false, scrollPosition: .none)
        deleteSelectedFile(from: controller)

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
        let (controller, folder) = try makeFolderFixture(fileNames: ["bracket.gcode", "cover.gcode", "spool.gcode"])
        let files = try XCTUnwrap(folder.children)
        let (first, last) = (files[0], files[2])

        controller.tableView.selectRow(at: IndexPath(row: 1, section: 0), animated: false, scrollPosition: .none)
        deleteSelectedFile(from: controller)

        XCTAssertEqual(controller.files, [first, last])
        XCTAssertEqual(folder.children, [first, last])
    }

    private func deleteSelectedFile(from folder: FolderViewController) {
        let details = FileDetailsViewController(style: .plain)
        folder.prepare(for: UIStoryboardSegue(identifier: "gotoFileDetails", source: folder, destination: details), sender: nil)
        folder.backFromDelete(UIStoryboardSegue(identifier: "backFromDelete", source: details, destination: folder))
    }

    private func makeFolderFixture(fileNames: [String]) throws -> (FolderViewController, PrintFile) {
        _ = try insertPrinter(defaultPrinter: true, hostname: "http://first.local")
        let (_, filesTree, _, _) = try showFiles()
        waitForState("printer's root files loaded") { filesTree.files.first?.path == "parts" }
        let storyboard = UIStoryboard(name: "Main", bundle: Bundle(for: FolderViewController.self))
        let controller = try XCTUnwrap(storyboard.instantiateViewController(withIdentifier: "FolderViewController") as? FolderViewController)

        let files = fileNames.map(makeFile)
        let folder = PrintFile()
        folder.display = "parts"
        folder.type = "folder"
        folder.origin = "local"
        folder.path = "parts"
        folder.children = files
        controller.configure(folder: folder, in: filesTree)
        controller.files = files
        controller.loadViewIfNeeded()

        return (controller, folder)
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

final class FilesPrinterSwitchTests: PrinterManagerTestCase {
    func testReturningToFilesAfterSwitchingPrintersClosesTheOldFolder() throws {
        _ = try insertPrinter(defaultPrinter: true, hostname: "http://first.local")
        let nextID = try insertPrinter(defaultPrinter: false, hostname: "http://second.local")
        let nextPrinter = try XCTUnwrap(persistentContainer.viewContext.existingObject(with: nextID) as? Printer)
        let (tabs, files, selection, _) = try showFiles()
        let filesNavigation = try XCTUnwrap(files.navigationController)
        let storyboard = UIStoryboard(name: "Main", bundle: Bundle(for: FolderViewController.self))
        let otherTab = try XCTUnwrap(tabs.viewControllers?.last)

        waitForState("first printer's files loaded") { files.files.first?.path == "parts" }
        let folder = try XCTUnwrap(storyboard.instantiateViewController(withIdentifier: "FolderViewController") as? FolderViewController)
        folder.configure(folder: try XCTUnwrap(files.files.first), in: files)
        filesNavigation.pushViewController(folder, animated: false)
        waitForState("first printer's folder displayed") { folder.viewIfLoaded?.window != nil }
        XCTAssertEqual(folder.files.first?.path, "parts/first.gcode")

        tabs.selectedViewController = otherTab
        waitForState("Files tab is hidden") { folder.viewIfLoaded?.window == nil }
        tabs.selectedViewController = filesNavigation
        waitForState("same printer's folder remains open") {
            filesNavigation.topViewController === folder && folder.viewIfLoaded?.window != nil
        }
        XCTAssertEqual(folder.files.first?.path, "parts/first.gcode")

        tabs.selectedViewController = otherTab
        waitForState("Files tab is hidden before switching") { folder.viewIfLoaded?.window == nil }
        selection.changeToDefaultPrinter(printer: nextPrinter, updateWatch: false, connect: false)
        XCTAssertEqual(printerManager.getDefaultPrinter()?.objectID, nextID)
        tabs.selectedViewController = filesNavigation

        waitForState("second printer's Files root displayed") {
            filesNavigation.topViewController === files && files.files.map(\.path) == ["second.gcode"]
        }
    }

    func testChangingPrintersClearsCachedFilesAndDiscardsAnOldResponse() throws {
        _ = try insertPrinter(defaultPrinter: true, hostname: "http://first.local")
        let nextID = try insertPrinter(defaultPrinter: false, hostname: "http://second.local")
        let nextPrinter = try XCTUnwrap(persistentContainer.viewContext.existingObject(with: nextID) as? Printer)
        let (_, files, selection, client) = try showFiles()
        waitForState("first printer's files loaded") { files.files.first?.path == "parts" }

        client.holdNextResponse = true
        files.refreshFiles()
        let respondForFirstPrinter = try XCTUnwrap(client.heldResponse)
        client.heldResponse = nil

        client.holdNextResponse = true
        selection.changeToDefaultPrinter(printer: nextPrinter, updateWatch: false, connect: false)
        waitForState("second printer's request started") { client.heldResponse != nil }
        XCTAssertTrue(files.files.isEmpty, "The previous printer's files must not remain visible while loading")

        let respondForSecondPrinter = try XCTUnwrap(client.heldResponse)
        client.heldResponse = nil
        respondForSecondPrinter()
        waitForState("second printer's files loaded") { files.files.map(\.path) == ["second.gcode"] }

        respondForFirstPrinter()
        let delivered = expectation(description: "old file response processed")
        DispatchQueue.main.async { delivered.fulfill() }
        wait(for: [delivered], timeout: 5)
        XCTAssertEqual(files.files.map(\.path), ["second.gcode"])
    }

    func testReturningToFilesAfterSwitchingPrintersClosesFileDetailsAndBlocksStaleRootActions() throws {
        _ = try insertPrinter(defaultPrinter: true, hostname: "http://first.local")
        let nextID = try insertPrinter(defaultPrinter: false, hostname: "http://second.local")
        let nextPrinter = try XCTUnwrap(persistentContainer.viewContext.existingObject(with: nextID) as? Printer)
        let (tabs, files, selection, client) = try showFiles()
        let filesNavigation = try XCTUnwrap(files.navigationController)
        let otherTab = try XCTUnwrap(tabs.viewControllers?.last)

        waitForState("first printer's files loaded") {
            files.files.contains { $0.path == "first-root.gcode" }
        }
        let rootFileRow = try XCTUnwrap(files.files.firstIndex { $0.path == "first-root.gcode" })
        files.tableView.selectRow(at: IndexPath(row: rootFileRow, section: 0), animated: false, scrollPosition: .none)
        files.performSegue(withIdentifier: "gotoFileDetails", sender: nil)
        waitForState("root file details displayed") {
            (filesNavigation.topViewController as? FileDetailsViewController)?.viewIfLoaded?.window != nil
        }
        let details = try XCTUnwrap(filesNavigation.topViewController as? FileDetailsViewController)
        XCTAssertEqual(details.printFile?.path, "first-root.gcode")

        tabs.selectedViewController = otherTab
        waitForState("Files tab hidden while viewing details") { details.viewIfLoaded?.window == nil }
        tabs.selectedViewController = filesNavigation
        waitForState("same printer keeps file details open") {
            filesNavigation.topViewController === details && details.viewIfLoaded?.window != nil
        }

        tabs.selectedViewController = otherTab
        waitForState("Files tab hidden before switching") { details.viewIfLoaded?.window == nil }
        selection.changeToDefaultPrinter(printer: nextPrinter, updateWatch: false, connect: false)

        // Even if unwind actions fire before Files reloads, stale root rows must not act on the new printer.
        files.backFromPrint(UIStoryboardSegue(identifier: "backFromPrint", source: details, destination: files))
        files.backFromDelete(UIStoryboardSegue(identifier: "backFromDelete", source: details, destination: files))
        XCTAssertTrue(client.printedPaths.isEmpty)
        XCTAssertTrue(client.deletedPaths.isEmpty)

        tabs.selectedViewController = filesNavigation
        waitForState("second printer's Files root displayed after closing FileDetails") {
            filesNavigation.topViewController === files && files.files.map(\.path) == ["second.gcode"]
        }

        files.tableView.selectRow(at: IndexPath(row: 0, section: 0), animated: false, scrollPosition: .none)
        files.backFromPrint(UIStoryboardSegue(identifier: "backFromPrint", source: details, destination: files))
        XCTAssertTrue(client.printedPaths.isEmpty, "A stale File Details action must not use the new printer's selected row")
    }

    func testReturningToFilesAfterSwitchingPrintersClosesSubfolderFileDetails() throws {
        _ = try insertPrinter(defaultPrinter: true, hostname: "http://first.local")
        let nextID = try insertPrinter(defaultPrinter: false, hostname: "http://second.local")
        let nextPrinter = try XCTUnwrap(persistentContainer.viewContext.existingObject(with: nextID) as? Printer)
        let (tabs, files, selection, _) = try showFiles()
        let filesNavigation = try XCTUnwrap(files.navigationController)
        let storyboard = UIStoryboard(name: "Main", bundle: Bundle(for: FolderViewController.self))
        let otherTab = try XCTUnwrap(tabs.viewControllers?.last)

        waitForState("first printer's files loaded") { files.files.first?.path == "parts" }
        let folder = try XCTUnwrap(storyboard.instantiateViewController(withIdentifier: "FolderViewController") as? FolderViewController)
        folder.configure(folder: try XCTUnwrap(files.files.first), in: files)
        filesNavigation.pushViewController(folder, animated: false)
        waitForState("first printer's folder displayed") { folder.viewIfLoaded?.window != nil }

        folder.tableView.selectRow(at: IndexPath(row: 0, section: 0), animated: false, scrollPosition: .none)
        folder.performSegue(withIdentifier: "gotoFileDetails", sender: nil)
        waitForState("subfolder file details displayed") {
            (filesNavigation.topViewController as? FileDetailsViewController)?.viewIfLoaded?.window != nil
        }
        let details = try XCTUnwrap(filesNavigation.topViewController as? FileDetailsViewController)

        tabs.selectedViewController = otherTab
        waitForState("Files tab hidden before switching") { details.viewIfLoaded?.window == nil }
        selection.changeToDefaultPrinter(printer: nextPrinter, updateWatch: false, connect: false)
        tabs.selectedViewController = filesNavigation

        waitForState("second printer's Files root displayed from subfolder FileDetails") {
            filesNavigation.topViewController === files && files.files.map(\.path) == ["second.gcode"]
        }
    }

    func testAbortedStaleFolderAppearanceRestoresFolderWhenOriginalPrinterReturns() throws {
        let firstID = try insertPrinter(defaultPrinter: true, hostname: "http://first.local")
        let nextID = try insertPrinter(defaultPrinter: false, hostname: "http://second.local")
        let firstPrinter = try XCTUnwrap(persistentContainer.viewContext.existingObject(with: firstID) as? Printer)
        let nextPrinter = try XCTUnwrap(persistentContainer.viewContext.existingObject(with: nextID) as? Printer)
        let (tabs, files, selection, _) = try showFiles()
        let filesNavigation = try XCTUnwrap(files.navigationController)
        let storyboard = UIStoryboard(name: "Main", bundle: Bundle(for: FolderViewController.self))
        let otherTab = try XCTUnwrap(tabs.viewControllers?.last)

        waitForState("first printer's files loaded") { files.files.first?.path == "parts" }
        let folder = try XCTUnwrap(storyboard.instantiateViewController(withIdentifier: "FolderViewController") as? FolderViewController)
        folder.configure(folder: try XCTUnwrap(files.files.first), in: files)
        filesNavigation.pushViewController(folder, animated: false)
        waitForState("first printer's folder displayed") { folder.viewIfLoaded?.window != nil }

        tabs.selectedViewController = otherTab
        waitForState("Files tab hidden") { folder.viewIfLoaded?.window == nil }

        // Simulate an aborted appearance while another printer is selected (viewWillAppear without viewDidAppear).
        selection.changeToDefaultPrinter(printer: nextPrinter, updateWatch: false, connect: false)
        folder.beginAppearanceTransition(true, animated: false)
        XCTAssertEqual(folder.navigationItem.rightBarButtonItem?.isEnabled, false)
        XCTAssertEqual(folder.tableView.numberOfRows(inSection: 0), 0)
        folder.beginAppearanceTransition(false, animated: false)
        folder.endAppearanceTransition()

        // Switch back to the original printer and return to Files: the folder must remain open and usable.
        selection.changeToDefaultPrinter(printer: firstPrinter, updateWatch: false, connect: false)
        tabs.selectedViewController = filesNavigation
        waitForState("original folder restored") {
            filesNavigation.topViewController === folder && folder.viewIfLoaded?.window != nil
        }
        let settled = expectation(description: "post-appearance main queue turn")
        DispatchQueue.main.async { settled.fulfill() }
        wait(for: [settled], timeout: 5)
        XCTAssertTrue(filesNavigation.topViewController === folder)
        XCTAssertEqual(folder.navigationItem.rightBarButtonItem?.isEnabled, true)
        XCTAssertEqual(folder.files.first?.path, "parts/first.gcode")
        folder.tableView.layoutIfNeeded()
        XCTAssertEqual(folder.tableView.numberOfRows(inSection: 0), 1, "The restored folder must display its file again")
    }

    func testRapidRoundTripPrinterSwitchDiscardsOlderSamePrinterResponse() throws {
        let firstID = try insertPrinter(defaultPrinter: true, hostname: "http://first.local")
        let nextID = try insertPrinter(defaultPrinter: false, hostname: "http://second.local")
        let firstPrinter = try XCTUnwrap(persistentContainer.viewContext.existingObject(with: firstID) as? Printer)
        let nextPrinter = try XCTUnwrap(persistentContainer.viewContext.existingObject(with: nextID) as? Printer)
        let (_, files, selection, client) = try showFiles()
        waitForState("first printer's files loaded") { files.files.first?.path == "parts" }

        client.holdNextResponse = true
        client.overrideFiles = [["name": "stale.gcode", "path": "stale.gcode", "type": "machinecode", "origin": "local"]]
        files.refreshFiles()
        let respondStaleFirst = try XCTUnwrap(client.heldResponse)
        client.heldResponse = nil
        client.overrideFiles = nil

        selection.changeToDefaultPrinter(printer: nextPrinter, updateWatch: false, connect: false)
        waitForState("second printer loaded") { files.files.map(\.path) == ["second.gcode"] }

        selection.changeToDefaultPrinter(printer: firstPrinter, updateWatch: false, connect: false)
        waitForState("first printer reloaded") { files.files.contains { $0.path == "first-root.gcode" } }

        respondStaleFirst()
        let delivered = expectation(description: "stale same-printer response processed")
        DispatchQueue.main.async { delivered.fulfill() }
        wait(for: [delivered], timeout: 5)
        XCTAssertFalse(files.files.contains { $0.path == "stale.gcode" })
        XCTAssertTrue(files.files.contains { $0.path == "first-root.gcode" })
    }

    func testConfirmingRootSwipeDeleteAfterPrinterSwitchDoesNotDeleteTheNewPrintersFile() throws {
        _ = try insertPrinter(defaultPrinter: true, hostname: "http://first.local")
        let nextID = try insertPrinter(defaultPrinter: false, hostname: "http://second.local")
        let nextPrinter = try XCTUnwrap(persistentContainer.viewContext.existingObject(with: nextID) as? Printer)
        let (_, files, selection, client) = try showFiles()
        waitForState("original printer loaded") { files.files.first?.path == "parts" }
        client.overrideFiles = [
            ["name": "first-root.gcode", "path": "first-root.gcode", "type": "machinecode", "origin": "local"]
        ]
        files.refreshFiles()
        waitForState("original file occupies the first row") { files.files.map(\.path) == ["first-root.gcode"] }
        let confirm = try prepareSwipeDelete(in: files, row: 0)

        client.overrideFiles = nil
        selection.changeToDefaultPrinter(printer: nextPrinter, updateWatch: false, connect: false)
        waitForState("new printer's file occupies the first row") { files.files.map(\.path) == ["second.gcode"] }

        XCTAssertEqual(confirm(), false)
        XCTAssertTrue(client.deletedPaths.isEmpty)
        XCTAssertEqual(files.files.map(\.path), ["second.gcode"])
    }

    func testConfirmingRootSwipeDeleteAfterSearchChangesDeletesTheOriginalFile() throws {
        _ = try insertPrinter(defaultPrinter: true, hostname: "http://first.local")
        let (_, files, _, client) = try showFiles()
        waitForState("original printer loaded") { files.files.first?.path == "parts" }
        client.overrideFiles = [
            ["name": "first.gcode", "path": "first.gcode", "type": "machinecode", "origin": "local"],
            ["name": "second.gcode", "path": "second.gcode", "type": "machinecode", "origin": "local"]
        ]
        files.refreshFiles()
        waitForState("both root files loaded") { files.files.count == 2 && files.files.allSatisfy { !$0.isFolder() } }
        files.searchBar.text = "first"
        files.searchBar(files.searchBar, textDidChange: "first")
        let confirm = try prepareSwipeDelete(in: files, row: 0)

        files.searchBar.text = "second"
        files.searchBar(files.searchBar, textDidChange: "second")

        XCTAssertEqual(confirm(), true)
        XCTAssertEqual(client.deletedPaths, ["first.gcode"])
        XCTAssertEqual(files.files.map(\.path), ["second.gcode"])
        XCTAssertEqual(files.searchedFiles.map(\.path), ["second.gcode"])
    }

    func testConfirmingFolderSwipeDeleteAfterRefreshReplacesTheFileDoesNothing() throws {
        let (folder, client) = try showFolderForDelete()
        let refreshControl = try XCTUnwrap(folder.refreshControl)
        client.overrideFiles = folderResponse(fileNames: ["replacement.gcode"])
        client.holdNextResponse = true
        folder.refreshFiles(refreshControl)
        let deliver = try XCTUnwrap(client.heldResponse)

        let confirm = try prepareFolderSwipeDelete(in: folder, row: 0)

        deliver()
        waitForState("refresh replaced the original file at the same row") { folder.files.map(\.path) == ["parts/replacement.gcode"] }
        XCTAssertEqual(confirm(), false)
        XCTAssertTrue(client.deletedPaths.isEmpty, "A pending confirmation must never delete the replacement file")
        XCTAssertEqual(folder.files.map(\.path), ["parts/replacement.gcode"])
    }

    func testConfirmingFolderSwipeDeleteAfterRefreshShrinksTheListDeletesTheOriginalFile() throws {
        let (folder, client) = try showFolderForDelete()
        client.overrideFiles = folderResponse(fileNames: ["first.gcode", "second.gcode"])
        let refreshControl = try XCTUnwrap(folder.refreshControl)
        folder.refreshFiles(refreshControl)
        waitForState("folder contains two files") { folder.files.count == 2 }
        let originalFile = try XCTUnwrap(folder.files.last)
        let originalName = try XCTUnwrap(originalFile.name)
        let originalPath = try XCTUnwrap(originalFile.path)

        client.overrideFiles = folderResponse(fileNames: [originalName])
        client.holdNextResponse = true
        folder.refreshFiles(refreshControl)
        let deliver = try XCTUnwrap(client.heldResponse)
        let confirm = try prepareFolderSwipeDelete(in: folder, row: 1)

        deliver()
        waitForState("original file moved to the first row") { folder.files.map(\.path) == [originalPath] }

        XCTAssertEqual(confirm(), true)
        XCTAssertEqual(client.deletedPaths, [originalPath])
        XCTAssertTrue(folder.files.isEmpty)
        XCTAssertEqual(folder.folder.children?.isEmpty, true)
    }

    func testFolderDetailsDeleteUsesTheShownFileAfterRefreshClearsTheSelection() throws {
        let (folder, client) = try showFolderForDelete()
        let navigation = try XCTUnwrap(folder.navigationController)
        let row = IndexPath(row: 0, section: 0)
        folder.tableView.selectRow(at: row, animated: false, scrollPosition: .none)
        folder.performSegue(withIdentifier: "gotoFileDetails", sender: nil)
        waitForState("original file details displayed") {
            (navigation.topViewController as? FileDetailsViewController)?.viewIfLoaded?.window != nil
        }
        let details = try XCTUnwrap(navigation.topViewController as? FileDetailsViewController)
        XCTAssertEqual(details.printFile?.path, "parts/first.gcode")

        client.overrideFiles = folderResponse(fileNames: ["first.gcode", "second.gcode"])
        folder.refreshFiles(try XCTUnwrap(folder.refreshControl))
        waitForState("folder refreshed while details were open") { folder.files.count == 2 }
        folder.tableView.deselectRow(at: row, animated: false)
        XCTAssertNil(folder.tableView.indexPathForSelectedRow)

        details.performSegue(withIdentifier: "backFromDelete", sender: details)
        waitForState("Delete unwinds to the folder") { navigation.topViewController === folder }

        XCTAssertEqual(client.deletedPaths, ["parts/first.gcode"])
        XCTAssertEqual(folder.files.map(\.path), ["parts/second.gcode"])
        XCTAssertEqual(folder.folder.children?.map(\.path), ["parts/second.gcode"])
    }

    func testRootDetailsPrintDoesNotUseTheReplacementAfterRefresh() throws {
        _ = try insertPrinter(defaultPrinter: true, hostname: "http://first.local")
        let (_, files, _, client) = try showFiles()
        let navigation = try XCTUnwrap(files.navigationController)
        waitForState("root file loaded") { files.files.contains { $0.path == "first-root.gcode" } }
        let originalRow = try XCTUnwrap(files.files.firstIndex { $0.path == "first-root.gcode" })
        files.tableView.selectRow(at: IndexPath(row: originalRow, section: 0), animated: false, scrollPosition: .none)
        files.performSegue(withIdentifier: "gotoFileDetails", sender: nil)
        waitForState("original root file details displayed") {
            (navigation.topViewController as? FileDetailsViewController)?.viewIfLoaded?.window != nil
        }
        let details = try XCTUnwrap(navigation.topViewController as? FileDetailsViewController)
        XCTAssertEqual(details.printFile?.path, "first-root.gcode")

        client.overrideFiles = [
            ["name": "replacement.gcode", "path": "replacement.gcode", "type": "machinecode", "origin": "local"]
        ]
        files.refreshFiles()
        waitForState("root refreshed without the original file") { files.files.map(\.path) == ["replacement.gcode"] }
        files.tableView.selectRow(at: IndexPath(row: 0, section: 0), animated: false, scrollPosition: .none)

        details.performSegue(withIdentifier: "backFromPrint", sender: details)
        waitForState("Print unwinds to the root") { navigation.topViewController === files }

        XCTAssertTrue(client.printedPaths.isEmpty, "File Details must never print the replacement row")
    }

    func testFolderDetailsPrintUsesTheShownFileAfterRefreshClearsTheSelection() throws {
        let (folder, client) = try showFolderForDelete()
        let navigation = try XCTUnwrap(folder.navigationController)
        let printerID = try XCTUnwrap(folder.filesTreeVC.selectedPrinterID)
        let row = IndexPath(row: 0, section: 0)
        folder.tableView.selectRow(at: row, animated: false, scrollPosition: .none)
        folder.performSegue(withIdentifier: "gotoFileDetails", sender: nil)
        waitForState("original folder file details displayed") {
            (navigation.topViewController as? FileDetailsViewController)?.viewIfLoaded?.window != nil
        }
        let details = try XCTUnwrap(navigation.topViewController as? FileDetailsViewController)
        XCTAssertEqual(details.printFile?.path, "parts/first.gcode")

        client.overrideFiles = folderResponse(fileNames: ["first.gcode", "second.gcode"])
        folder.refreshFiles(try XCTUnwrap(folder.refreshControl))
        waitForState("folder refreshed while details were open") { folder.files.count == 2 }
        folder.tableView.deselectRow(at: row, animated: false)
        XCTAssertNil(folder.tableView.indexPathForSelectedRow)

        details.performSegue(withIdentifier: "backFromPrint", sender: details)
        waitForState("Print unwinds to the folder") { navigation.topViewController === folder }

        XCTAssertEqual(client.printedPaths, ["parts/first.gcode"])
        XCTAssertEqual(client.printedOrigins, ["local"])
        XCTAssertEqual(client.printedPrinterIDs, [printerID])
    }

    private func prepareFolderSwipeDelete(in folder: FolderViewController, row: Int) throws -> () -> Bool? {
        var confirm: ((UIAlertAction) -> Void)?
        var completed: Bool?
        folder.presentConfirmation = { _, _, yes, _ in confirm = yes }
        defer { folder.presentConfirmation = UIUtils.showConfirm }
        let configuration = folder.tableView(folder.tableView, trailingSwipeActionsConfigurationForRowAt: IndexPath(row: row, section: 0))
        let action = try XCTUnwrap(configuration?.actions.first)
        action.handler(action, UIView()) { completed = $0 }
        let confirmDelete = try XCTUnwrap(confirm)
        return {
            confirmDelete(UIAlertAction(title: "Yes", style: .default))
            return completed
        }
    }

    private func showFolderForDelete() throws -> (FolderViewController, FileListStub) {
        _ = try insertPrinter(defaultPrinter: true, hostname: "http://first.local")
        let (_, files, _, client) = try showFiles()
        waitForState("folder listed") { files.files.first?.path == "parts" }
        let navigation = try XCTUnwrap(files.navigationController)
        let storyboard = UIStoryboard(name: "Main", bundle: Bundle(for: FolderViewController.self))
        let folder = try XCTUnwrap(storyboard.instantiateViewController(withIdentifier: "FolderViewController") as? FolderViewController)
        folder.configure(folder: try XCTUnwrap(files.files.first), in: files)
        navigation.pushViewController(folder, animated: false)
        waitForState("folder displayed") { folder.viewIfLoaded?.window != nil }
        return (folder, client)
    }

    private func folderResponse(fileNames: [String]) -> [[String: Any]] {
        let children = fileNames.map { name in
            ["name": name, "path": "parts/\(name)", "type": "machinecode", "origin": "local"]
        }
        return [["name": "parts", "path": "parts", "type": "folder", "origin": "local", "children": children]]
    }

    func testSupersedingFolderRefreshStopsSpinnerAndKeepsFolderOpen() throws {
        _ = try insertPrinter(defaultPrinter: true, hostname: "http://first.local")
        let (_, files, _, client) = try showFiles()
        waitForState("folder listed") { files.files.first?.path == "parts" }
        let navigation = try XCTUnwrap(files.navigationController)
        let storyboard = UIStoryboard(name: "Main", bundle: Bundle(for: FolderViewController.self))
        let folder = try XCTUnwrap(storyboard.instantiateViewController(withIdentifier: "FolderViewController") as? FolderViewController)
        folder.configure(folder: try XCTUnwrap(files.files.first), in: files)
        navigation.pushViewController(folder, animated: false)
        waitForState("folder displayed") { folder.viewIfLoaded?.window != nil }

        let refreshControl = try XCTUnwrap(folder.refreshControl)
        refreshControl.beginRefreshing()
        XCTAssertTrue(refreshControl.isRefreshing)
        client.holdNextResponse = true
        folder.refreshFiles(refreshControl)
        let deliverSupersededResponse = try XCTUnwrap(client.heldResponse)
        client.heldResponse = nil

        client.overrideFiles = [
            ["name": "fresh-root.gcode", "path": "fresh-root.gcode", "type": "machinecode", "origin": "local"]
        ]
        files.refreshFiles()
        waitForState("newer root refresh applied") { files.files.map(\.path) == ["fresh-root.gcode"] }
        XCTAssertFalse(refreshControl.isRefreshing)

        deliverSupersededResponse()
        let delivered = expectation(description: "superseded reply processed")
        DispatchQueue.main.async { delivered.fulfill() }
        wait(for: [delivered], timeout: 5)
        XCTAssertTrue(navigation.topViewController === folder)
        XCTAssertEqual(folder.files.map(\.path), ["parts/first.gcode"])
        XCTAssertEqual(files.files.map(\.path), ["fresh-root.gcode"])
    }

    func testFilesConnectsAndLoadsFirstPrinterWithoutVisitingPanel() throws {
        let firstID = try insertPrinter(defaultPrinter: true, hostname: "http://first.local")
        let (_, files, _, client) = try showFiles(requireConnection: true)

        waitForState("Files connected and loaded first printer") {
            files.files.contains { $0.path == "first-root.gcode" }
        }
        XCTAssertEqual(client.connectedPrinterIDs, [firstID])
    }

    func testFilesReconnectsAfterDefaultPrinterDeletedWithoutVisitingPanel() throws {
        let firstID = try insertPrinter(defaultPrinter: true, hostname: "http://first.local")
        let secondID = try insertPrinter(defaultPrinter: false, hostname: "http://second.local")
        let (tabs, files, _, client) = try showFiles(requireConnection: true)
        let filesNavigation = try XCTUnwrap(files.navigationController)
        let otherTab = try XCTUnwrap(tabs.viewControllers?.last)
        waitForState("first printer connected and loaded") {
            files.files.contains { $0.path == "first-root.gcode" }
        }
        XCTAssertEqual(client.connectedPrinterIDs, [firstID])

        // Leave Files, delete the default printer in Settings/CoreData (no connectToServer), then return to Files.
        tabs.selectedViewController = otherTab
        waitForState("Files hidden before deleting default printer") { files.viewIfLoaded?.window == nil }
        let firstPrinter = try XCTUnwrap(persistentContainer.viewContext.existingObject(with: firstID) as? Printer)
        XCTAssertTrue(printerManager.deletePrinter(firstPrinter, context: persistentContainer.viewContext))
        XCTAssertEqual(printerManager.getDefaultPrinter()?.objectID, secondID)

        tabs.selectedViewController = filesNavigation
        waitForState("Files reconnected to replacement default printer") {
            files.files.map(\.path) == ["second.gcode"]
        }
        XCTAssertEqual(client.connectedPrinterIDs, [firstID, secondID])
    }

    func testUnconfiguredFileDetailsRejectsMissingIdentityAndCloses() throws {
        _ = try insertPrinter(defaultPrinter: true, hostname: "http://first.local")
        let (_, files, _, _) = try showFiles()
        let navigation = try XCTUnwrap(files.navigationController)
        waitForState("root files loaded") { files.files.contains { $0.path == "first-root.gcode" } }

        // Deselect so prepare(for: "gotoFileDetails") skips configure(file:in:), exercising the nil-identity segue path.
        if let selected = files.tableView.indexPathForSelectedRow {
            files.tableView.deselectRow(at: selected, animated: false)
        }
        files.performSegue(withIdentifier: "gotoFileDetails", sender: nil)
        let pushedDetails = try XCTUnwrap(navigation.topViewController as? FileDetailsViewController)
        XCTAssertFalse(pushedDetails.fileBelongsToSelectedPrinter)
        waitForState("unconfigured FileDetails closes back to root") {
            navigation.topViewController === files
        }

        // Explicitly passing a nil identity must never forge the current printer's identity.
        let storyboard = UIStoryboard(name: "Main", bundle: Bundle(for: FolderViewController.self))
        let unconfiguredFolder = try XCTUnwrap(storyboard.instantiateViewController(withIdentifier: "FolderViewController") as? FolderViewController)
        unconfiguredFolder.configure(folder: try XCTUnwrap(files.files.first), in: files, printerIdentity: nil)
        XCTAssertNil(unconfiguredFolder.folderPrinterIdentity)

        let upload = FileUploadViewController()
        upload.modalPresentationStyle = .popover
        unconfiguredFolder.prepare(for: UIStoryboardSegue(identifier: "gotoUploadLocation", source: unconfiguredFolder, destination: upload), sender: nil)
        XCTAssertNil(upload.uploadPrinterIdentity)

        let unconfiguredDetails = FileDetailsViewController(style: .plain)
        unconfiguredDetails.configure(file: try XCTUnwrap(files.files.first { $0.path == "first-root.gcode" }), in: files, printerIdentity: nil)
        XCTAssertNil(unconfiguredDetails.filePrinterIdentity)
        XCTAssertFalse(unconfiguredDetails.fileBelongsToSelectedPrinter)
    }

    func testPrinterSwitchBeforeChildAppearsClosesStaleFolderAndBlocksSwipeDelete() throws {
        let firstID = try insertPrinter(defaultPrinter: true, hostname: "http://first.local")
        let secondID = try insertPrinter(defaultPrinter: false, hostname: "http://second.local")
        let secondPrinter = try XCTUnwrap(persistentContainer.viewContext.existingObject(with: secondID) as? Printer)
        let (_, files, selection, client) = try showFiles()
        let navigation = try XCTUnwrap(files.navigationController)
        waitForState("first printer files loaded") { files.files.first?.path == "parts" }

        let storyboard = UIStoryboard(name: "Main", bundle: Bundle(for: FolderViewController.self))
        let folder = try XCTUnwrap(storyboard.instantiateViewController(withIdentifier: "FolderViewController") as? FolderViewController)
        folder.configure(folder: try XCTUnwrap(files.files.first), in: files)
        XCTAssertEqual(folder.folderPrinterIdentity?.printerID, firstID)

        let details = FileDetailsViewController(style: .plain)
        let printButton = UIButton()
        let deleteButton = UIButton()
        let thumbnailImageView = UIImageView()
        details.printButton = printButton
        details.deleteButton = deleteButton
        details.thumbnailImageView = thumbnailImageView
        details.configure(file: try XCTUnwrap(files.files.first { $0.path == "first-root.gcode" }), in: files)
        XCTAssertEqual(details.filePrinterIdentity?.printerID, firstID)

        // Switch default printer BEFORE either child screen appears.
        selection.changeToDefaultPrinter(printer: secondPrinter, updateWatch: false, connect: false)
        waitForState("second printer files loaded") { files.files.map(\.path) == ["second.gcode"] }

        // Stale folder must not mint a fresh delete target for the new printer.
        folder.loadViewIfNeeded()
        folder.files = folder.folder.children ?? []
        let swipe = folder.tableView(folder.tableView, trailingSwipeActionsConfigurationForRowAt: IndexPath(row: 0, section: 0))
        XCTAssertEqual(swipe?.actions.isEmpty, true)
        XCTAssertTrue(client.deletedPaths.isEmpty)

        // Pushing the stale folder or FileDetails must reject the stale identity and pop to root.
        navigation.pushViewController(folder, animated: false)
        waitForState("stale folder pops to root") { navigation.topViewController === files }

        XCTAssertFalse(details.fileBelongsToSelectedPrinter)
        navigation.pushViewController(details, animated: false)
        waitForState("stale FileDetails pops to root") { navigation.topViewController === files }
        XCTAssertFalse(details.printButton.isEnabled)
        XCTAssertFalse(details.deleteButton.isEnabled)
    }

    func testBackgroundRoundTripPrinterSwitchClosesStaleFolderFileDetailsAndBlocksFolderSwipeDelete() throws {
        let firstID = try insertPrinter(defaultPrinter: true, hostname: "http://first.local")
        let secondID = try insertPrinter(defaultPrinter: false, hostname: "http://second.local")
        let firstPrinter = try XCTUnwrap(persistentContainer.viewContext.existingObject(with: firstID) as? Printer)
        let secondPrinter = try XCTUnwrap(persistentContainer.viewContext.existingObject(with: secondID) as? Printer)
        let (tabs, files, selection, client) = try showFiles()
        let navigation = try XCTUnwrap(files.navigationController)
        let otherTab = try XCTUnwrap(tabs.viewControllers?.last)
        let storyboard = UIStoryboard(name: "Main", bundle: Bundle(for: FolderViewController.self))

        waitForState("first printer files loaded") { files.files.first?.path == "parts" }
        let folder = try XCTUnwrap(storyboard.instantiateViewController(withIdentifier: "FolderViewController") as? FolderViewController)
        folder.configure(folder: try XCTUnwrap(files.files.first), in: files)
        navigation.pushViewController(folder, animated: false)
        waitForState("folder displayed") { folder.viewIfLoaded?.window != nil }

        // Leave Files, switch A -> B -> A with root Files loads in between so selectedPrinterID
        // and filesPrinterID both match firstID again, but filesPrinterGeneration has advanced.
        tabs.selectedViewController = otherTab
        waitForState("Files tab hidden") { folder.viewIfLoaded?.window == nil }
        selection.changeToDefaultPrinter(printer: secondPrinter, updateWatch: false, connect: false)
        files.refreshFiles()
        waitForState("background Files load moved to second printer") { files.files.map(\.path) == ["second.gcode"] }
        selection.changeToDefaultPrinter(printer: firstPrinter, updateWatch: false, connect: false)
        files.refreshFiles()
        waitForState("background Files load returned to first printer at newer generation") {
            files.files.first?.path == "parts"
        }

        // Even though selectedPrinterID and filesPrinterID are back to firstID, generation advanced
        // so stale folder swipe-delete must NOT mint a fresh target for the newer generation.
        let swipe = folder.tableView(folder.tableView, trailingSwipeActionsConfigurationForRowAt: IndexPath(row: 0, section: 0))
        XCTAssertEqual(swipe?.actions.isEmpty, true)
        XCTAssertTrue(client.deletedPaths.isEmpty)

        // Returning to Files must pop the stale folder to root instead of keeping it open.
        tabs.selectedViewController = navigation
        waitForState("stale folder popped on A->B->A generation mismatch") {
            navigation.topViewController === files && files.files.first?.path == "parts"
        }

        // Repeat A -> B -> A check for FileDetailsViewController.
        let rootRow = try XCTUnwrap(files.files.firstIndex { $0.path == "first-root.gcode" })
        files.tableView.selectRow(at: IndexPath(row: rootRow, section: 0), animated: false, scrollPosition: .none)
        files.performSegue(withIdentifier: "gotoFileDetails", sender: nil)
        waitForState("FileDetails displayed") {
            (navigation.topViewController as? FileDetailsViewController)?.viewIfLoaded?.window != nil
        }
        let details = try XCTUnwrap(navigation.topViewController as? FileDetailsViewController)

        tabs.selectedViewController = otherTab
        waitForState("Files hidden while viewing details") { details.viewIfLoaded?.window == nil }
        selection.changeToDefaultPrinter(printer: secondPrinter, updateWatch: false, connect: false)
        files.refreshFiles()
        waitForState("background load advanced generation for details test") { files.files.map(\.path) == ["second.gcode"] }
        selection.changeToDefaultPrinter(printer: firstPrinter, updateWatch: false, connect: false)
        files.refreshFiles()
        waitForState("background load returned to first printer for details test") {
            files.files.contains { $0.path == "first-root.gcode" }
        }
        XCTAssertFalse(details.fileBelongsToSelectedPrinter)

        tabs.selectedViewController = navigation
        waitForState("stale FileDetails popped on A->B->A generation mismatch") {
            navigation.topViewController === files && files.files.contains { $0.path == "first-root.gcode" }
        }
    }

    func testStaleUploadFallbackCompletionAfterPrinterSwitchIgnoresRefreshAlertAndTabSwitch() throws {
        _ = try insertPrinter(defaultPrinter: true, hostname: "http://first.local")
        let secondID = try insertPrinter(defaultPrinter: false, hostname: "http://second.local")
        let secondPrinter = try XCTUnwrap(persistentContainer.viewContext.existingObject(with: secondID) as? Printer)
        let (tabs, files, selection, client) = try showFiles()
        let otherTab = try XCTUnwrap(tabs.viewControllers?.last)
        let filesNavigation = try XCTUnwrap(files.navigationController)
        tabs.viewControllers = [otherTab, filesNavigation]
        tabs.selectedIndex = 1
        waitForState("first printer files loaded") { files.files.first?.path == "parts" }

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).gcode")
        try Data("; test upload".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        func startReleasedFolderUpload(location: CloudFilesManager.Location) throws -> FileUploadViewController {
            let upload = FileUploadViewController()
            upload.modalPresentationStyle = .popover
            upload.octoprintClient = client
            let storyboard = UIStoryboard(name: "Main", bundle: Bundle(for: FolderViewController.self))
            weak var releasedFolder: FolderViewController?
            try autoreleasepool {
                let folder = try XCTUnwrap(storyboard.instantiateViewController(withIdentifier: "FolderViewController") as? FolderViewController)
                releasedFolder = folder
                folder.configure(folder: try XCTUnwrap(files.files.first), in: files)
                let segue = UIStoryboardSegue(identifier: "gotoUploadLocation", source: folder, destination: upload)
                folder.prepare(for: segue, sender: nil)
                upload.uploadFile(at: url, to: location)
            }
            XCTAssertNil(releasedFolder)
            return upload
        }

        // Start 3 uploads from Printer A's released FolderViewController (OctoPrint success, SD Card success, failure).
        let octoPrintUpload = try startReleasedFolderUpload(location: .OctoPrint)
        let finishOctoPrint = try XCTUnwrap(client.uploadCompletion)
        client.uploadCompletion = nil

        let sdUpload = try startReleasedFolderUpload(location: .SDCard)
        let finishSD = try XCTUnwrap(client.uploadCompletion)
        client.uploadCompletion = nil

        let failedUpload = try startReleasedFolderUpload(location: .OctoPrint)
        let finishFailed = try XCTUnwrap(client.uploadCompletion)
        client.uploadCompletion = nil

        // Switch to Printer B before any of the uploads complete.
        selection.changeToDefaultPrinter(printer: secondPrinter, updateWatch: false, connect: false)
        waitForState("second printer loaded before stale uploads finish") { files.files.map(\.path) == ["second.gcode"] }
        let filesRequestsBefore = client.filesRequestCount

        let created = HTTPURLResponse(url: URL(string: "http://first.local/api/files/local")!,
                                      statusCode: 201, httpVersion: nil, headerFields: nil)!
        let conflict = HTTPURLResponse(url: URL(string: "http://first.local/api/files/local")!,
                                       statusCode: 409, httpVersion: nil, headerFields: nil)!
        finishOctoPrint(true, nil, created)
        finishSD(true, nil, created)
        finishFailed(false, nil, conflict)

        // Drain two main-queue turns: hop 1 is FileUploadViewController's callback, hop 2 is UIUtils.showAlert.
        let settled = expectation(description: "stale upload completions and alert hops drained")
        DispatchQueue.main.async {
            DispatchQueue.main.async {
                settled.fulfill()
            }
        }
        wait(for: [settled], timeout: 5)

        XCTAssertTrue(octoPrintUpload.uploaded)
        XCTAssertTrue(sdUpload.uploaded)
        XCTAssertFalse(failedUpload.uploaded)
        XCTAssertEqual(client.filesRequestCount, filesRequestsBefore, "Stale upload fallback must not refresh the new printer's Files")
        XCTAssertNil(files.presentedViewController, "Stale upload fallback must not present alerts over the new printer")
        XCTAssertNil(tabs.presentedViewController, "Stale upload fallback must not present alerts on the tab bar")
        XCTAssertEqual(tabs.selectedIndex, 1, "Stale SD Card upload fallback must not switch tabs")
    }

    func testQueuedUploadAlertRechecksPrinterIdentityBeforePresentingForRootAndFolder() throws {
        _ = try insertPrinter(defaultPrinter: true, hostname: "http://first.local")
        let secondID = try insertPrinter(defaultPrinter: false, hostname: "http://second.local")
        let secondPrinter = try XCTUnwrap(persistentContainer.viewContext.existingObject(with: secondID) as? Printer)
        let (tabs, files, selection, client) = try showFiles()
        let otherTab = try XCTUnwrap(tabs.viewControllers?.last)
        let filesNavigation = try XCTUnwrap(files.navigationController)
        tabs.viewControllers = [otherTab, filesNavigation]
        tabs.selectedIndex = 1
        waitForState("first printer files loaded") { files.files.first?.path == "parts" }

        // 1. Root upload failure & SD Card alerts queued while Printer A is selected, then printer switches to B before presenting.
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).gcode")
        try Data("; test upload".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let rootUpload = FileUploadViewController()
        rootUpload.modalPresentationStyle = .popover
        rootUpload.octoprintClient = client
        files.prepare(for: UIStoryboardSegue(identifier: "gotoUploadLocation", source: files, destination: rootUpload), sender: nil)
        rootUpload.uploadFile(at: url, to: .SDCard)
        let finishRootSD = try XCTUnwrap(client.uploadCompletion)
        client.uploadCompletion = nil

        let created = HTTPURLResponse(url: URL(string: "http://first.local/api/files/sdcard")!,
                                      statusCode: 201, httpVersion: nil, headerFields: nil)!
        files.showFileUploadFailure(rootUpload, message: "Printer A failure")
        finishRootSD(true, nil, created)
        // Switch printer immediately while both queued alerts are pending on the main queue.
        selection.changeToDefaultPrinter(printer: secondPrinter, updateWatch: false, connect: false)
        waitForState("second printer loaded after root alerts queued") { files.files.map(\.path) == ["second.gcode"] }

        let rootDrained = expectation(description: "queued root upload alerts drained")
        DispatchQueue.main.async {
            DispatchQueue.main.async { rootDrained.fulfill() }
        }
        wait(for: [rootDrained], timeout: 5)
        XCTAssertNil(files.presentedViewController, "Root upload alerts from Printer A must not appear over Printer B")
        XCTAssertNil(tabs.presentedViewController, "Root upload alerts from Printer A must not appear on tab bar")
        XCTAssertEqual(tabs.selectedIndex, 1)

        // 2. Folder upload failure & SD Card alerts queued while Printer B is selected, then printer switches back to A before presenting.
        let firstPrinter = try XCTUnwrap(printerManager.getPrinters().first { $0.objectID != secondID })
        client.overrideFiles = folderResponse(fileNames: ["second-part.gcode"])
        files.refreshFiles()
        waitForState("second printer folder loaded") { files.files.first?.path == "parts" }
        let storyboard = UIStoryboard(name: "Main", bundle: Bundle(for: FolderViewController.self))
        let folder = try XCTUnwrap(storyboard.instantiateViewController(withIdentifier: "FolderViewController") as? FolderViewController)
        folder.configure(folder: try XCTUnwrap(files.files.first), in: files)
        filesNavigation.pushViewController(folder, animated: false)
        waitForState("second printer folder displayed") { folder.viewIfLoaded?.window != nil }

        let folderUpload = FileUploadViewController()
        folderUpload.modalPresentationStyle = .popover
        folderUpload.octoprintClient = client
        folder.prepare(for: UIStoryboardSegue(identifier: "gotoUploadLocation", source: folder, destination: folderUpload), sender: nil)
        folderUpload.uploadFile(at: url, to: .SDCard)
        let finishFolderSD = try XCTUnwrap(client.uploadCompletion)
        client.uploadCompletion = nil

        folder.showFileUploadFailure(folderUpload, message: "Printer B failure")
        finishFolderSD(true, nil, created)
        client.overrideFiles = nil
        selection.changeToDefaultPrinter(printer: firstPrinter, updateWatch: false, connect: false)
        XCTAssertEqual(printerManager.getDefaultPrinter()?.objectID, firstPrinter.objectID)

        let folderDrained = expectation(description: "queued folder upload alerts drained")
        DispatchQueue.main.async {
            DispatchQueue.main.async { folderDrained.fulfill() }
        }
        wait(for: [folderDrained], timeout: 5)
        XCTAssertNil(folder.presentedViewController, "Folder upload alerts from Printer B must not appear over Printer A")
        XCTAssertNil(files.presentedViewController, "Folder upload alerts from Printer B must not appear on root Files")
        XCTAssertNil(tabs.presentedViewController, "Folder upload alerts from Printer B must not appear on tab bar")
        XCTAssertEqual(tabs.selectedIndex, 1)
    }

    func testUploadPickerCannotWriteToTheNewPrinter() throws {
        let first = try LoopbackHTTPServer()
        let second = try LoopbackHTTPServer()
        defer {
            first.stop()
            second.stop()
        }
        for server in [first, second] {
            let listing = server === first
                ? #"{"files":[{"name":"parts","path":"parts","type":"folder","origin":"local","children":[]}]}"#
                : #"{"files":[{"name":"second.gcode","path":"second.gcode","type":"machinecode","origin":"local"}]}"#
            server.reply = { method, target, _ in
                if method == "GET", target.hasPrefix("/api/files?") {
                    return LoopbackHTTPResponse(status: 200, body: listing)
                }
                if method == "POST", target.hasPrefix("/api/files/") {
                    return LoopbackHTTPResponse(status: 201, body: "{}")
                }
                return LoopbackHTTPResponse(status: 404, body: "")
            }
        }

        let firstID = try insertPrinter(defaultPrinter: true, hostname: "http://127.0.0.1:\(first.port)")
        let nextID = try insertPrinter(defaultPrinter: false, hostname: "http://127.0.0.1:\(second.port)")
        let configuration = AppConfiguration()
        let transport = OctoPrintClient(printerManager: printerManager, appConfiguration: configuration)
        let (_, files, selection) = try hostFiles(using: transport, configuration: configuration)
        waitForState("first printer's Files loaded") { files.files.first?.path == "parts" }
        let folder = try XCTUnwrap(files.files.first)
        let storyboard = UIStoryboard(name: "Main", bundle: Bundle(for: FolderViewController.self))
        let folderController = try XCTUnwrap(storyboard.instantiateViewController(withIdentifier: "FolderViewController") as? FolderViewController)
        folderController.configure(folder: folder, in: files)

        func prepareUpload() -> FileUploadViewController {
            let upload = FileUploadViewController()
            upload.modalPresentationStyle = .popover
            upload.octoprintClient = transport
            let segue = UIStoryboardSegue(identifier: "gotoUploadLocation", source: folderController, destination: upload)
            folderController.prepare(for: segue, sender: nil)
            return upload
        }
        let localUpload = prepareUpload()
        let sdUpload = prepareUpload()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).gcode")
        try Data("; test only".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let currentLocalUpload = prepareUpload()
        currentLocalUpload.uploadFile(at: url, to: .OctoPrint)
        waitForState("current printer's local upload finished") { currentLocalUpload.uploaded }
        let currentSDUpload = prepareUpload()
        currentSDUpload.uploadFile(at: url, to: .SDCard)
        waitForState("current printer's SD upload finished") { currentSDUpload.uploaded }
        let firstUploads = first.requests.filter { $0.method == "POST" && $0.target.hasPrefix("/api/files/") }
        XCTAssertEqual(firstUploads.map(\.target), ["/api/files/local", "/api/files/sdcard"])
        XCTAssertTrue(try XCTUnwrap(firstUploads.first).body.contains("\r\n\r\nparts\r\n"))
        files.presentedViewController?.dismiss(animated: false)

        let nextPrinter = try XCTUnwrap(persistentContainer.viewContext.existingObject(with: nextID) as? Printer)
        selection.changeToDefaultPrinter(printer: nextPrinter, updateWatch: false)
        waitForState("second printer's Files loaded") { files.files.map(\.path) == ["second.gcode"] }

        localUpload.uploadFile(at: url, to: .OctoPrint)
        sdUpload.uploadFile(at: url, to: .SDCard)
        waitForState("both upload attempts settled") { !localUpload.isModalInPresentation && !sdUpload.isModalInPresentation }
        XCTAssertFalse(localUpload.uploaded)
        XCTAssertFalse(sdUpload.uploaded)

        // Even if the switch happens after the UI check, the transport must reject the old printer ID.
        let rejected = expectation(description: "transport rejected the mismatched printer")
        transport.uploadFileToOctoPrint(path: "parts", filename: url.lastPathComponent, fileContent: Data(), toPrinter: firstID) { success, _, response in
            XCTAssertFalse(success)
            XCTAssertEqual(response.statusCode, 503)
            rejected.fulfill()
        }
        wait(for: [rejected], timeout: 5)
        XCTAssertEqual(first.requests.filter { $0.method == "POST" && $0.target.hasPrefix("/api/files/") }.count, 2)
        XCTAssertEqual(second.requests.filter { $0.method == "POST" && $0.target.hasPrefix("/api/files/") }.map(\.target), [],
                       "Neither destination may upload a file from Printer A's picker to Printer B")
    }

    func testSDRefreshConflictCannotInitializeTheNewPrinter() throws {
        let firstID = try insertPrinter(defaultPrinter: true, hostname: "http://first.local")
        let nextID = try insertPrinter(defaultPrinter: false, hostname: "http://second.local")
        let nextPrinter = try XCTUnwrap(persistentContainer.viewContext.existingObject(with: nextID) as? Printer)
        let (_, files, selection, client) = try showFiles(requireConnection: true)
        waitForState("first printer's Files loaded") { files.files.first?.path == "parts" }

        files.refreshSDCard(self)
        XCTAssertEqual(client.sdRefreshPrinterIDs, [firstID])
        let finishRefresh = try XCTUnwrap(client.sdRefreshCompletion)
        selection.changeToDefaultPrinter(printer: nextPrinter, updateWatch: false)
        waitForState("second printer's Files loaded") { files.files.map(\.path) == ["second.gcode"] }
        let conflict = try XCTUnwrap(HTTPURLResponse(url: URL(string: "http://first.local/api/printer/sd")!,
                                                    statusCode: 409, httpVersion: nil, headerFields: nil))
        finishRefresh(false, nil, conflict)
        let delivered = expectation(description: "SD refresh response processed")
        DispatchQueue.main.async { delivered.fulfill() }
        wait(for: [delivered], timeout: 5)
        XCTAssertEqual(client.sdInitPrinterIDs, [], "A delayed response from Printer A must not initialize Printer B")

        // The same conflict on the currently selected printer should still initialize its SD card.
        files.refreshSDCard(self)
        XCTAssertEqual(client.sdRefreshPrinterIDs, [firstID, nextID])
        try XCTUnwrap(client.sdRefreshCompletion)(false, nil, conflict)
        waitForState("current printer's SD initialized") { client.sdInitPrinterIDs.last == nextID }
        XCTAssertEqual(client.sdInitPrinterIDs, [nextID])
    }

    func testFolderRefreshFailurePreservesTheFolderAndItsFiles() throws {
        try assertFolderRefreshFailurePreservesFiles(error: URLError(.timedOut))
    }

    func testFolderRefreshHTTPFailurePreservesTheFolderAndItsFiles() throws {
        try assertFolderRefreshFailurePreservesFiles(error: nil)
    }

    private func assertFolderRefreshFailurePreservesFiles(error: Error?) throws {
        _ = try insertPrinter(defaultPrinter: true, hostname: "http://first.local")
        let (_, files, _, client) = try showFiles()
        let (navigation, folder) = try openPartsFolder(in: files)
        client.nextFilesFailure = (statusCode: 503, error: error)
        let refresh = UIRefreshControl()
        refresh.beginRefreshing()
        folder.refreshFiles(refresh)
        waitForState("folder refresh ended") { !refresh.isRefreshing }
        XCTAssertTrue(navigation.topViewController === folder)
        XCTAssertEqual(folder.files.map(\.path), ["parts/first.gcode"])
        XCTAssertEqual(files.files.first?.path, "parts")
        waitForState("folder shows the refresh error") { folder.presentedViewController is UIAlertController }
    }

    func testFolderDeleteFailureRestoresTheFileAfterLeavingTheFolder() throws {
        _ = try insertPrinter(defaultPrinter: true, hostname: "http://first.local")
        let (_, files, _, client) = try showFiles()
        let (navigation, folder) = try openPartsFolder(in: files)
        let original = try XCTUnwrap(folder.files.first)
        let editedFolder = try XCTUnwrap(folder.folder)
        let details = FileDetailsViewController(style: .plain)
        details.configure(file: original, in: files)
        client.holdNextDeletion = true
        folder.backFromDelete(UIStoryboardSegue(identifier: "backFromDelete", source: details, destination: folder))
        let finishDeletion = try XCTUnwrap(client.deleteCompletion)
        XCTAssertTrue(editedFolder.children?.isEmpty == true)

        navigation.popViewController(animated: false)
        waitForState("folder view has disappeared") { folder.viewIfLoaded?.window == nil }
        let conflict = try XCTUnwrap(HTTPURLResponse(url: URL(string: "http://first.local/api/files/local/parts/first.gcode")!,
                                                    statusCode: 409, httpVersion: nil, headerFields: nil))
        finishDeletion(false, nil, conflict)
        let delivered = expectation(description: "delete response processed")
        DispatchQueue.main.async { delivered.fulfill() }
        wait(for: [delivered], timeout: 5)
        XCTAssertEqual(editedFolder.children, [original], "Restoring the folder data must not require dismissing an alert")
    }

    func testRootReloadDoesNotBringBackFileWhileDetailsDeletionIsInFlight() throws {
        _ = try insertPrinter(defaultPrinter: true, hostname: "http://first.local")
        let (_, files, _, client) = try showFiles()
        waitForState("root files loaded") { files.files.contains { $0.path == "first-root.gcode" } }
        let original = try XCTUnwrap(files.files.first { $0.path == "first-root.gcode" })
        let details = FileDetailsViewController(style: .plain)
        details.configure(file: original, in: files)
        client.holdNextDeletion = true
        files.backFromDelete(UIStoryboardSegue(identifier: "backFromDelete", source: details, destination: files))
        XCTAssertFalse(files.files.contains { $0.path == "first-root.gcode" })

        // Returning from Details refreshes the list while the server can still report the file.
        files.refreshFiles()
        let delivered = expectation(description: "overlapping Files response processed")
        DispatchQueue.main.async { delivered.fulfill() }
        wait(for: [delivered], timeout: 5)
        XCTAssertFalse(files.files.contains { $0.path == "first-root.gcode" })
        let success = try XCTUnwrap(HTTPURLResponse(url: URL(string: "http://first.local/api/files/local/first-root.gcode")!,
                                                   statusCode: 204, httpVersion: nil, headerFields: nil))
        client.holdNextResponse = true
        files.refreshFiles()
        let oldList = try XCTUnwrap(client.heldResponse)
        client.heldResponse = nil
        try XCTUnwrap(client.deleteCompletion)(true, nil, success)
        oldList()
        let staleListDelivered = expectation(description: "list started before deletion succeeded was processed")
        DispatchQueue.main.async { staleListDelivered.fulfill() }
        wait(for: [staleListDelivered], timeout: 5)
        XCTAssertFalse(files.files.contains { $0.path == "first-root.gcode" })

        files.refreshFiles()
        waitForState("server can list a newly uploaded file at the same path") {
            files.files.contains { $0.path == "first-root.gcode" }
        }
    }

    func testOpeningFolderWithOmittedChildrenShowsAnEmptyFolder() throws {
        _ = try insertPrinter(defaultPrinter: true, hostname: "http://first.local")
        let (_, files, _, client) = try showFiles()
        waitForState("initial files view loaded") { files.files.first?.path == "parts" }
        client.overrideFiles = [["name": "parts", "path": "parts", "type": "folder", "origin": "local"]]
        files.refreshFiles()
        waitForState("folder without children loaded") { files.files.first?.path == "parts" && files.files.first?.children == nil }
        let (navigation, folder) = try openPartsFolder(in: files)
        XCTAssertTrue(navigation.topViewController === folder)
        XCTAssertEqual(folder.tableView.numberOfRows(inSection: 0), 0)
    }

    func testFolderSegueWithoutASelectionDoesNotConfigureADestination() throws {
        _ = try insertPrinter(defaultPrinter: true, hostname: "http://first.local")
        let (_, files, _, _) = try showFiles()
        waitForState("root files loaded") { files.files.first?.path == "parts" }
        let destination = FolderViewController(style: .plain)
        let segue = UIStoryboardSegue(identifier: "gotoFolder", source: files, destination: destination)
        files.prepare(for: segue, sender: nil)
        XCTAssertNil(destination.folder)
    }

    private func openPartsFolder(in files: FilesTreeViewController) throws -> (UINavigationController, FolderViewController) {
        waitForState("parts folder listed") { files.files.first?.path == "parts" }
        let navigation = try XCTUnwrap(files.navigationController)
        files.tableView.selectRow(at: IndexPath(row: 0, section: 0), animated: false, scrollPosition: .none)
        files.performSegue(withIdentifier: "gotoFolder", sender: nil)
        waitForState("parts folder opened") { (navigation.topViewController as? FolderViewController)?.viewIfLoaded?.window != nil }
        return (navigation, try XCTUnwrap(navigation.topViewController as? FolderViewController))
    }

    private func prepareSwipeDelete(in files: FilesTreeViewController, row: Int) throws -> () -> Bool? {
        var confirm: ((UIAlertAction) -> Void)?
        var completed: Bool?
        files.presentConfirmation = { _, _, yes, _ in confirm = yes }
        defer { files.presentConfirmation = UIUtils.showConfirm }
        let configuration = files.tableView(files.tableView,
                                            trailingSwipeActionsConfigurationForRowAt: IndexPath(row: row, section: 0))
        let action = try XCTUnwrap(configuration?.actions.first)
        action.handler(action, UIView()) { completed = $0 }
        let confirmDelete = try XCTUnwrap(confirm)
        return {
            confirmDelete(UIAlertAction(title: "Yes", style: .default))
            return completed
        }
    }
}

private extension PrinterManagerTestCase {
    func showFiles(requireConnection: Bool = false) throws -> (UITabBarController, FilesTreeViewController, DefaultPrinterManager, FileListStub) {
        let configuration = AppConfiguration()
        let client = FileListStub(printerManager: printerManager, appConfiguration: configuration)
        client.requireConnection = requireConnection
        let (tabs, files, selection) = try hostFiles(using: client, configuration: configuration)
        addTeardownBlock { client.heldResponse = nil }
        return (tabs, files, selection, client)
    }

    func hostFiles(using client: OctoPrintClient, configuration: AppConfiguration) throws -> (UITabBarController, FilesTreeViewController, DefaultPrinterManager) {
        let selection = DefaultPrinterManager(
            printerManager: printerManager,
            octoprintClient: client,
            watchSessionManager: WatchSessionManager(
                printerManager: printerManager,
                cloudKitPrinterManager: CloudKitPrinterManager(printerManager: printerManager),
                octoprintClient: client
            )
        )

        let storyboard = UIStoryboard(name: "Main", bundle: Bundle(for: FolderViewController.self))
        let tabs = try XCTUnwrap(storyboard.instantiateInitialViewController() as? UITabBarController)
        let filesNavigation = try XCTUnwrap(tabs.viewControllers?.compactMap { $0 as? UINavigationController }
            .first { $0.viewControllers.first is FilesTreeViewController })
        let files = try XCTUnwrap(filesNavigation.viewControllers.first as? FilesTreeViewController)
        files.printerManager = printerManager
        files.defaultPrinterManager = selection
        files.appConfiguration = configuration
        files.octoprintClient = client

        let otherTab = UIViewController()
        tabs.viewControllers = [filesNavigation, otherTab]
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window.rootViewController = tabs
        window.makeKeyAndVisible()
        addTeardownBlock {
            window.isHidden = true
            client.disconnectFromServer()
            configuration.remove(appConfigurationDelegate: client)
        }
        return (tabs, files, selection)
    }

    func waitForState(_ description: String, until condition: @escaping () -> Bool) {
        let reached = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
        reached.expectationDescription = description
        wait(for: [reached], timeout: 5)
    }
}

private final class FileListStub: OctoPrintClient {
    var requireConnection = false
    var connectedPrinterID: NSManagedObjectID?
    var connectedPrinterIDs: [NSManagedObjectID] = []
    var filesRequestCount = 0
    var holdNextResponse = false
    var heldResponse: (() -> Void)?
    var overrideFiles: [[String: Any]]?
    var nextFilesFailure: (statusCode: Int, error: Error?)?
    var uploadCompletion: ((Bool, Error?, HTTPURLResponse) -> Void)?
    var sdRefreshCompletion: ((Bool, Error?, HTTPURLResponse) -> Void)?
    var sdRefreshPrinterIDs: [NSManagedObjectID] = []
    var sdInitPrinterIDs: [NSManagedObjectID] = []
    var printedPaths: [String] = []
    var printedOrigins: [String] = []
    var printedPrinterIDs: [NSManagedObjectID] = []
    var deletedPaths: [String] = []
    var holdNextDeletion = false
    var deleteCompletion: ((Bool, Error?, HTTPURLResponse) -> Void)?

    override func connectToServer(printer: Printer) {
        connectedPrinterID = printer.objectID
        connectedPrinterIDs.append(printer.objectID)
    }

    override func files(forPrinter printerID: NSManagedObjectID?, callback: @escaping (NSObject?, Error?, HTTPURLResponse) -> Void) -> Bool {
        if requireConnection {
            guard let printerID, connectedPrinterID == printerID else { return false }
        }
        filesRequestCount += 1
        if let failure = nextFilesFailure {
            nextFilesFailure = nil
            let response = HTTPURLResponse(url: URL(string: "http://fixture.local/api/files")!,
                                           statusCode: failure.statusCode, httpVersion: nil, headerFields: nil)!
            callback(nil, failure.error, response)
            return true
        }
        let files: [[String: Any]]
        if let overrideFiles {
            files = overrideFiles
        } else if printerManager.getDefaultPrinter()?.hostname == "http://first.local" {
            files = [
                ["name": "parts", "path": "parts", "type": "folder", "origin": "local", "children": [
                    ["name": "first.gcode", "path": "parts/first.gcode", "type": "machinecode", "origin": "local"]
                ]],
                ["name": "first-root.gcode", "path": "first-root.gcode", "type": "machinecode", "origin": "local"]
            ]
        } else {
            files = [["name": "second.gcode", "path": "second.gcode", "type": "machinecode", "origin": "local"]]
        }
        let response = HTTPURLResponse(url: URL(string: "http://fixture.local/api/files")!,
                                       statusCode: 200, httpVersion: nil, headerFields: nil)!
        let deliver = { callback(["files": files] as NSDictionary, nil, response) }
        if holdNextResponse {
            holdNextResponse = false
            heldResponse = deliver
        } else {
            deliver()
        }
        return true
    }

    override func printFile(origin: String, path: String, callback: @escaping (Bool, Error?, HTTPURLResponse) -> Void) {
        XCTFail("File Details must request Print for an explicit printer")
    }

    override func printFile(origin: String, path: String, onPrinter printerID: NSManagedObjectID,
                            callback: @escaping (Bool, Error?, HTTPURLResponse) -> Void) {
        printedPaths.append(path)
        printedOrigins.append(origin)
        printedPrinterIDs.append(printerID)
        let response = HTTPURLResponse(url: URL(string: "http://fixture.local/api/files/\(origin)/\(path)")!,
                                       statusCode: 204, httpVersion: nil, headerFields: nil)!
        callback(true, nil, response)
    }

    override func deleteFile(origin: String, path: String, fromPrinter printerID: NSManagedObjectID,
                             callback: @escaping (Bool, Error?, HTTPURLResponse) -> Void) -> Bool {
        deletedPaths.append(path)
        if holdNextDeletion {
            holdNextDeletion = false
            deleteCompletion = callback
            return true
        }
        let response = HTTPURLResponse(url: URL(string: "http://fixture.local/api/files/\(origin)/\(path)")!,
                                       statusCode: 204, httpVersion: nil, headerFields: nil)!
        callback(true, nil, response)
        return true
    }

    override func uploadFileToOctoPrint(path: String?, filename: String, fileContent: Data, toPrinter printerID: NSManagedObjectID,
                                       callback: @escaping (Bool, Error?, HTTPURLResponse) -> Void) {
        uploadCompletion = callback
    }

    override func uploadFileToSDCard(filename: String, fileContent: Data, toPrinter printerID: NSManagedObjectID,
                                     callback: @escaping (Bool, Error?, HTTPURLResponse) -> Void) {
        uploadCompletion = callback
    }

    override func refreshSD(onPrinter printerID: NSManagedObjectID, callback: @escaping (Bool, Error?, HTTPURLResponse) -> Void) {
        XCTAssertEqual(printerID, connectedPrinterID)
        if let connectedPrinterID { sdRefreshPrinterIDs.append(connectedPrinterID) }
        sdRefreshCompletion = callback
    }

    override func initSD(onPrinter printerID: NSManagedObjectID, callback: @escaping (Bool, Error?, HTTPURLResponse) -> Void) {
        XCTAssertEqual(printerID, connectedPrinterID)
        if let connectedPrinterID { sdInitPrinterIDs.append(connectedPrinterID) }
    }
}
