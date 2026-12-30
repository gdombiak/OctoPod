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

    private func showFiles() throws -> (UITabBarController, FilesTreeViewController, DefaultPrinterManager, FileListStub) {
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

    private func waitForState(_ description: String, until condition: @escaping () -> Bool) {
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
    var deletedPaths: [String] = []

    override func files(folder: PrintFile?, recursive: Bool, callback: @escaping (NSObject?, Error?, HTTPURLResponse) -> Void) {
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
    }

    override func printFile(origin: String, path: String, callback: @escaping (Bool, Error?, HTTPURLResponse) -> Void) {
        printedPaths.append(path)
        let response = HTTPURLResponse(url: URL(string: "http://fixture.local/api/files/\(origin)/\(path)")!,
                                       statusCode: 204, httpVersion: nil, headerFields: nil)!
        callback(true, nil, response)
    }

    override func deleteFile(origin: String, path: String, callback: @escaping (Bool, Error?, HTTPURLResponse) -> Void) {
        deletedPaths.append(path)
        let response = HTTPURLResponse(url: URL(string: "http://fixture.local/api/files/\(origin)/\(path)")!,
                                       statusCode: 204, httpVersion: nil, headerFields: nil)!
        callback(true, nil, response)
    }
}
