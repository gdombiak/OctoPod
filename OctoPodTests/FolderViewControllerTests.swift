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
        controller.filesTreeVC = filesTree
        controller.folder = folder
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
        folder.filesTreeVC = files
        folder.folder = try XCTUnwrap(files.files.first)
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
        folder.filesTreeVC = files
        folder.folder = try XCTUnwrap(files.files.first)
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
        folder.filesTreeVC = files
        folder.folder = try XCTUnwrap(files.files.first)
        filesNavigation.pushViewController(folder, animated: false)
        waitForState("first printer's folder displayed") { folder.viewIfLoaded?.window != nil }

        tabs.selectedViewController = otherTab
        waitForState("Files tab hidden") { folder.viewIfLoaded?.window == nil }

        // Simulate an aborted appearance while another printer is selected (viewWillAppear without viewDidAppear).
        selection.changeToDefaultPrinter(printer: nextPrinter, updateWatch: false, connect: false)
        folder.beginAppearanceTransition(true, animated: false)
        XCTAssertEqual(folder.navigationItem.rightBarButtonItem?.isEnabled, false)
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
        folder.filesTreeVC = files
        folder.folder = try XCTUnwrap(files.files.first)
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
        folder.filesTreeVC = files
        folder.folder = try XCTUnwrap(files.files.first)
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
    func showFiles() throws -> (UITabBarController, FilesTreeViewController, DefaultPrinterManager, FileListStub) {
        let configuration = AppConfiguration()
        let client = FileListStub(printerManager: printerManager, appConfiguration: configuration)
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
            client.heldResponse = nil
            configuration.remove(appConfigurationDelegate: client)
        }
        return (tabs, files, selection, client)
    }

    func waitForState(_ description: String, until condition: @escaping () -> Bool) {
        let reached = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
        reached.expectationDescription = description
        wait(for: [reached], timeout: 5)
    }
}

private final class FileListStub: OctoPrintClient {
    var holdNextResponse = false
    var heldResponse: (() -> Void)?
    var overrideFiles: [[String: Any]]?
    var printedPaths: [String] = []
    var printedOrigins: [String] = []
    var printedPrinterIDs: [NSManagedObjectID] = []
    var deletedPaths: [String] = []

    override func files(forPrinter printerID: NSManagedObjectID?, callback: @escaping (NSObject?, Error?, HTTPURLResponse) -> Void) -> Bool {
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
        let response = HTTPURLResponse(url: URL(string: "http://fixture.local/api/files/\(origin)/\(path)")!,
                                       statusCode: 204, httpVersion: nil, headerFields: nil)!
        callback(true, nil, response)
        return true
    }
}
