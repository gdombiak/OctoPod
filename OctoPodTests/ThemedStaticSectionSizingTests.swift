import CoreData
import UIKit
import XCTest
@testable import OctoPod

/// Issue 769: non-Settings static tables must not inherit Dynamic Type section
/// height delegate overrides, so UIKit keeps its native section header and
/// footer sizing (collapsing untitled plain sections while preserving titled
/// plain sections, custom views, and grouped spacing).
final class ThemedStaticSectionSizingTests: XCTestCase {

    private var hostedWindows: [UIWindow] = []

    override func tearDown() {
        for window in hostedWindows {
            window.rootViewController?.dismiss(animated: false)
            window.rootViewController = nil
            window.isHidden = true
        }
        hostedWindows.removeAll()
        super.tearDown()
    }

    // MARK: - Delegate selector contract

    func testDelegateMethodOwnershipContract() {
        let headerSelector = #selector(UITableViewDelegate.tableView(_:heightForHeaderInSection:))
        let footerSelector = #selector(UITableViewDelegate.tableView(_:heightForFooterInSection:))
        let uiKitHeaderIMP = class_getMethodImplementation(UITableViewController.self, headerSelector)
        let uiKitFooterIMP = class_getMethodImplementation(UITableViewController.self, footerSelector)

        // Non-Dynamic-Type static tables that do not override section heights must keep
        // UITableViewController's native implementation instead of inheriting overrides
        // from ThemedStaticUITableViewController.
        let plainStaticTypes: [ThemedStaticUITableViewController.Type] = [
            ThemedStaticUITableViewController.self,
            PSUControlViewController.self,
            FileDetailsViewController.self,
            AddOctoEverywherePrinterViewController.self,
            AddTSDPrinterViewController.self
        ]
        for type in plainStaticTypes {
            XCTAssertEqual(class_getMethodImplementation(type, headerSelector), uiKitHeaderIMP,
                           "\(type) should inherit UIKit's native heightForHeaderInSection:")
            XCTAssertEqual(class_getMethodImplementation(type, footerSelector), uiKitFooterIMP,
                           "\(type) should inherit UIKit's native heightForFooterInSection:")
        }

        // Subclasses that override only heightForHeaderInSection keep UIKit's native footer.
        let customHeaders: [ThemedStaticUITableViewController.Type] = [
            PrinterDetailsViewController.self, AppKeyViewController.self
        ]
        for type in customHeaders {
            XCTAssertNotEqual(class_getMethodImplementation(type, headerSelector), uiKitHeaderIMP,
                              "\(type) overrides heightForHeaderInSection:")
            XCTAssertEqual(class_getMethodImplementation(type, footerSelector), uiKitFooterIMP,
                           "\(type) should inherit UIKit's native heightForFooterInSection:")
        }

        // Subclasses that explicitly override both keep their own implementations.
        for type in [MoveSubViewController.self, Palette2ViewController.self, PrinterSubpanelViewController.self] as [ThemedStaticUITableViewController.Type] {
            XCTAssertNotEqual(class_getMethodImplementation(type, headerSelector), uiKitHeaderIMP)
            XCTAssertNotEqual(class_getMethodImplementation(type, footerSelector), uiKitFooterIMP)
        }

        // Dynamic Type Settings controllers inherit overrides from DynamicTypeStaticUITableViewController.
        let dynamicTypes: [DynamicTypeStaticUITableViewController.Type] = [
            DynamicTypeStaticUITableViewController.self,
            AppearanceViewController.self,
            AppleWatchSettingsViewController.self,
            DevicesSyncViewController.self,
            DialogsViewController.self,
            SecurityViewController.self,
            SettingsViewController.self,
            SiriViewController.self,
            SupportViewController.self
        ]
        for type in dynamicTypes {
            XCTAssertNotEqual(class_getMethodImplementation(type, headerSelector), uiKitHeaderIMP)
            XCTAssertNotEqual(class_getMethodImplementation(type, footerSelector), uiKitFooterIMP)
        }
    }

    // MARK: - Storyboard regressions

    func testPSUControlPlainStaticTableCollapsesUntitledHeaderAndFooter() throws {
        let vc = try instantiateStoryboardViewController("PSUControlViewController", as: PSUControlViewController.self)
        host(vc, size: CGSize(width: 320, height: 480))
        let table = try XCTUnwrap(vc.tableView)

        XCTAssertEqual(table.style, .plain)
        XCTAssertEqual(table.sectionFooterHeight, 28)
        XCTAssertEqual(table.numberOfSections, 1)
        XCTAssertNil(vc.tableView(table, titleForHeaderInSection: 0))
        XCTAssertNil(vc.tableView(table, titleForFooterInSection: 0))

        table.layoutIfNeeded()

        let rowsHeight = totalRowsHeight(in: table, section: 0)
        XCTAssertGreaterThan(rowsHeight, 0)
        XCTAssertEqual(table.rectForHeader(inSection: 0).height, 0, accuracy: 0.5)
        XCTAssertEqual(table.rectForFooter(inSection: 0).height, 0, accuracy: 0.5)
        XCTAssertEqual(table.contentSize.height, rowsHeight, accuracy: 0.5)
    }

    func testUploadPopoverOpensFromFilesAndFitsBothDestinations() throws {
        let (tabBar, filesVC) = try findTabController(FilesTreeViewController.self)
        host(tabBar, size: CGSize(width: 375, height: 667))

        filesVC.performSegue(withIdentifier: "gotoUploadLocation", sender: nil)
        let upload = try XCTUnwrap(presentedViewController(from: filesVC, tabBar: tabBar) as? FileUploadViewController)
        if let coordinator = upload.transitionCoordinator {
            let appeared = expectation(description: "Upload popover presentation finished")
            coordinator.animate(alongsideTransition: nil) { _ in appeared.fulfill() }
            wait(for: [appeared], timeout: 5)
        }

        upload.view.layoutIfNeeded()
        XCTAssertNil(upload.currentFolder)
        XCTAssertTrue(upload.octoPrintButton.isEnabled)
        if #available(iOS 26.0, *) {
            let bar = try XCTUnwrap(filesVC.navigationController?.navigationBar)
            let popover = try XCTUnwrap(upload.popoverPresentationController)
            XCTAssertTrue(popover.sourceView === bar)
            XCTAssertEqual(popover.sourceRect.maxY, bar.bounds.maxY, accuracy: 0.5)
            XCTAssertEqual(popover.permittedArrowDirections, .up)
        }
        XCTAssertEqual(upload.content.arrangedSubviews.suffix(2), [upload.octoPrintButton, upload.sdCardButton])
        XCTAssertGreaterThanOrEqual(upload.octoPrintButton.bounds.height, 44)
        XCTAssertGreaterThanOrEqual(upload.sdCardButton.bounds.height, 44)
        XCTAssertGreaterThanOrEqual(upload.scrollView.contentSize.height + 1, upload.sdCardButton.frame.maxY)
    }

    func testUploadPopoverBlocksOutsideDismissalOnlyWhileTransferIsPending() throws {
        let (tabBar, filesVC) = try findTabController(FilesTreeViewController.self)
        host(tabBar, size: CGSize(width: 375, height: 667))
        filesVC.performSegue(withIdentifier: "gotoUploadLocation", sender: nil)
        let upload = try XCTUnwrap(presentedViewController(from: filesVC, tabBar: tabBar) as? FileUploadViewController)
        let appeared = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            upload.viewIfLoaded?.window != nil && !upload.isBeingPresented
        }, object: nil)
        wait(for: [appeared], timeout: 5)

        let app = try XCTUnwrap(UIApplication.shared.delegate as? AppDelegate)
        let client = PendingUploadClient(printerManager: try XCTUnwrap(app.printerManager), appConfiguration: app.appConfiguration)
        defer { app.appConfiguration.remove(appConfigurationDelegate: client) }
        upload.octoprintClient = client
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).gcode")
        try Data("; test file".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        XCTAssertFalse(upload.isModalInPresentation)
        upload.uploadFile(at: url, to: .OctoPrint)
        XCTAssertTrue(upload.isModalInPresentation)
        XCTAssertFalse(upload.octoPrintButton.isEnabled)
        XCTAssertTrue(upload.octoPrintButton.configuration?.showsActivityIndicator == true)
        XCTAssertFalse(upload.sdCardButton.isEnabled)

        let complete = try XCTUnwrap(client.completion)
        let response = try XCTUnwrap(HTTPURLResponse(url: URL(string: "http://fixture.local/api/files/local")!,
                                                   statusCode: 409, httpVersion: nil, headerFields: nil))
        complete(false, nil, response)
        let alertShown = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            filesVC.presentedViewController is UIAlertController
                || tabBar.presentedViewController is UIAlertController
        }, object: nil)
        wait(for: [alertShown], timeout: 5)
        XCTAssertFalse(upload.isModalInPresentation)
        XCTAssertTrue(upload.octoPrintButton.isEnabled)
        XCTAssertFalse(upload.octoPrintButton.configuration?.showsActivityIndicator == true)
        XCTAssertFalse(upload.uploaded)
        XCTAssertNil(upload.presentingViewController)

        (filesVC.presentedViewController ?? tabBar.presentedViewController)?.dismiss(animated: false)
        let alertGone = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            filesVC.presentedViewController == nil && tabBar.presentedViewController == nil
        }, object: nil)
        wait(for: [alertGone], timeout: 5)
        upload.uploadFile(at: url, to: .OctoPrint)
        let responseURL = try XCTUnwrap(response.url)
        let success = try XCTUnwrap(HTTPURLResponse(url: responseURL, statusCode: 201, httpVersion: nil, headerFields: nil))
        try XCTUnwrap(client.completion)(true, nil, success)
        let uploadGone = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            upload.presentingViewController == nil
        }, object: nil)
        wait(for: [uploadGone], timeout: 5)
        XCTAssertTrue(upload.uploaded)
        XCTAssertFalse(upload.isModalInPresentation)
    }

    func testImmediateUploadFailureAppearsAfterDocumentPickerDismisses() throws {
        let (tabBar, filesVC) = try findTabController(FilesTreeViewController.self)
        host(tabBar, size: CGSize(width: 375, height: 667))
        filesVC.performSegue(withIdentifier: "gotoUploadLocation", sender: nil)
        let upload = try XCTUnwrap(presentedViewController(from: filesVC, tabBar: tabBar) as? FileUploadViewController)
        let appeared = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            upload.viewIfLoaded?.window != nil && !upload.isBeingPresented
        }, object: nil)
        wait(for: [appeared], timeout: 5)

        let app = try XCTUnwrap(UIApplication.shared.delegate as? AppDelegate)
        let client = PendingUploadClient(printerManager: try XCTUnwrap(app.printerManager), appConfiguration: app.appConfiguration)
        defer { app.appConfiguration.remove(appConfigurationDelegate: client) }
        upload.octoprintClient = client
        let responseURL = try XCTUnwrap(URL(string: "http://fixture.local/api/files/local"))
        client.immediateFailure = try XCTUnwrap(HTTPURLResponse(url: responseURL, statusCode: 400, httpVersion: nil, headerFields: nil))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).gcode")
        try Data("; test file".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        upload.presentDocumentPicker(for: .OctoPrint)
        let pickerAppeared = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            guard let picker = upload.presentedViewController as? UIDocumentPickerViewController else { return false }
            return picker.viewIfLoaded?.window != nil && !picker.isBeingPresented
        }, object: nil)
        wait(for: [pickerAppeared], timeout: 10)
        let picker = try XCTUnwrap(upload.presentedViewController as? UIDocumentPickerViewController)
        picker.delegate?.documentPicker?(picker, didPickDocumentsAt: [url])
        let selectionDelivered = expectation(description: "The picker still covers the uploader after a main queue turn")
        DispatchQueue.main.async {
            XCTAssertNotNil(picker.presentingViewController)
            XCTAssertNil(client.completion)
            selectionDelivered.fulfill()
        }
        wait(for: [selectionDelivered], timeout: 5)

        picker.dismiss(animated: true)
        let alertShown = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            filesVC.presentedViewController is UIAlertController
                || tabBar.presentedViewController is UIAlertController
        }, object: nil)
        wait(for: [alertShown], timeout: 5)
        let alert = try XCTUnwrap((filesVC.presentedViewController ?? tabBar.presentedViewController) as? UIAlertController)
        XCTAssertEqual(alert.title, NSLocalizedString("Upload failed", comment: ""))
        XCTAssertEqual(alert.message, NSLocalizedString("Invalid file type", comment: ""))
        XCTAssertFalse(upload.isModalInPresentation)
        XCTAssertTrue(upload.octoPrintButton.isEnabled)
        XCTAssertNil(upload.presentingViewController)
    }

    func testSuccessfulUploadWhilePopoverPresentedDismissesAndRefreshesFiles() throws {
        let (tabBar, filesVC) = try findTabController(FilesTreeViewController.self)
        host(tabBar, size: CGSize(width: 375, height: 667))
        filesVC.performSegue(withIdentifier: "gotoUploadLocation", sender: nil)
        let upload = try XCTUnwrap(presentedViewController(from: filesVC, tabBar: tabBar) as? FileUploadViewController)
        let appeared = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            upload.viewIfLoaded?.window != nil && !upload.isBeingPresented
        }, object: nil)
        wait(for: [appeared], timeout: 5)

        let app = try XCTUnwrap(UIApplication.shared.delegate as? AppDelegate)
        let client = PendingUploadClient(printerManager: try XCTUnwrap(app.printerManager), appConfiguration: app.appConfiguration)
        defer { app.appConfiguration.remove(appConfigurationDelegate: client) }
        upload.octoprintClient = client
        filesVC.octoprintClient = client
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).gcode")
        try Data("; test file".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        XCTAssertNotNil(upload.presentingViewController)
        upload.uploadFile(at: url, to: .OctoPrint)
        let success = try XCTUnwrap(HTTPURLResponse(url: URL(string: "http://fixture.local/api/files/local")!,
                                                   statusCode: 201, httpVersion: nil, headerFields: nil))
        try XCTUnwrap(client.completion)(true, nil, success)
        let finished = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            upload.presentingViewController == nil && client.filesRequested
        }, object: nil)
        wait(for: [finished], timeout: 5)
        XCTAssertTrue(upload.uploaded)
        XCTAssertNil(upload.presentingViewController)
        XCTAssertTrue(client.filesRequested)
    }

    func testSuccessfulUploadAfterFolderPopRefreshesWithoutCrashing() throws {
        let (tabBar, filesVC) = try findTabController(FilesTreeViewController.self)
        host(tabBar, size: CGSize(width: 375, height: 667))
        let folder = PrintFile()
        folder.type = "folder"
        folder.display = "Print files"
        folder.origin = "local"
        folder.path = "Print files"
        folder.children = []
        let folderVC = try instantiateStoryboardViewController("FolderViewController", as: FolderViewController.self)
        folderVC.folder = folder
        folderVC.filesTreeVC = filesVC
        let nav = try XCTUnwrap(filesVC.navigationController)
        folderVC.loadViewIfNeeded()
        nav.pushViewController(folderVC, animated: false)
        tabBar.view.layoutIfNeeded()
        nav.view.layoutIfNeeded()
        let pushed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            nav.topViewController === folderVC
        }, object: nil)
        wait(for: [pushed], timeout: 5)
        folderVC.performSegue(withIdentifier: "gotoUploadLocation", sender: nil)
        let upload = try XCTUnwrap((folderVC.presentedViewController ?? filesVC.presentedViewController ?? tabBar.presentedViewController) as? FileUploadViewController)
        let appeared = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            upload.viewIfLoaded?.window != nil && !upload.isBeingPresented
        }, object: nil)
        wait(for: [appeared], timeout: 5)

        let app = try XCTUnwrap(UIApplication.shared.delegate as? AppDelegate)
        let client = PendingUploadClient(printerManager: try XCTUnwrap(app.printerManager), appConfiguration: app.appConfiguration)
        defer { app.appConfiguration.remove(appConfigurationDelegate: client) }
        client.filesJSON = ["files": []]
        upload.octoprintClient = client
        filesVC.octoprintClient = client
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).gcode")
        try Data("; test file".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        upload.uploadFile(at: url, to: .OctoPrint)
        nav.popToRootViewController(animated: false)
        let popped = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            folderVC.navigationController == nil
        }, object: nil)
        wait(for: [popped], timeout: 5)
        let success = try XCTUnwrap(HTTPURLResponse(url: URL(string: "http://fixture.local/api/files/local")!,
                                                   statusCode: 201, httpVersion: nil, headerFields: nil))
        try XCTUnwrap(client.completion)(true, nil, success)
        let refreshed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            client.filesRequested
        }, object: nil)
        wait(for: [refreshed], timeout: 5)
        XCTAssertTrue(upload.uploaded)
        XCTAssertTrue(client.filesRequested)
        XCTAssertTrue(nav.topViewController is FilesTreeViewController)
    }

    func testSuccessfulUploadAfterFolderIsReleasedRefreshesRootFiles() throws {
        let (tabBar, filesVC) = try findTabController(FilesTreeViewController.self)
        host(tabBar, size: CGSize(width: 375, height: 667))
        let app = try XCTUnwrap(UIApplication.shared.delegate as? AppDelegate)
        let client = PendingUploadClient(printerManager: try XCTUnwrap(app.printerManager), appConfiguration: app.appConfiguration)
        defer { app.appConfiguration.remove(appConfigurationDelegate: client) }
        client.filesJSON = ["files": []]
        filesVC.octoprintClient = client

        let folder = PrintFile()
        folder.type = "folder"
        folder.path = "Print files"
        let upload = FileUploadViewController()
        upload.modalPresentationStyle = .popover
        upload.octoprintClient = client
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).gcode")
        try Data("; test file".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        weak var folderHost: FolderViewController?
        try autoreleasepool {
            let folderVC = try instantiateStoryboardViewController("FolderViewController", as: FolderViewController.self)
            folderHost = folderVC
            folderVC.folder = folder
            folderVC.filesTreeVC = filesVC
            let segue = UIStoryboardSegue(identifier: "gotoUploadLocation", source: folderVC, destination: upload)
            folderVC.prepare(for: segue, sender: nil)
            upload.uploadFile(at: url, to: .OctoPrint)
        }
        XCTAssertNil(folderHost)
        XCTAssertFalse(client.filesRequested)

        let success = try XCTUnwrap(HTTPURLResponse(url: URL(string: "http://fixture.local/api/files/local")!,
                                                   statusCode: 201, httpVersion: nil, headerFields: nil))
        try XCTUnwrap(client.completion)(true, nil, success)
        let refreshed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            client.filesRequested
        }, object: nil)
        wait(for: [refreshed], timeout: 3)
        XCTAssertTrue(upload.uploaded)
    }

    func testSuccessfulUploadFromFolderRefreshesFolderWithoutCrashing() throws {
        let (tabBar, filesVC) = try findTabController(FilesTreeViewController.self)
        host(tabBar, size: CGSize(width: 375, height: 667))
        let folder = PrintFile()
        folder.type = "folder"
        folder.display = "Print files"
        folder.origin = "local"
        folder.path = "Print files"
        folder.children = []
        let folderVC = try instantiateStoryboardViewController("FolderViewController", as: FolderViewController.self)
        folderVC.folder = folder
        folderVC.filesTreeVC = filesVC
        let nav = try XCTUnwrap(filesVC.navigationController)
        folderVC.loadViewIfNeeded()
        nav.pushViewController(folderVC, animated: false)
        tabBar.view.layoutIfNeeded()
        nav.view.layoutIfNeeded()
        let pushed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            nav.topViewController === folderVC
        }, object: nil)
        wait(for: [pushed], timeout: 5)
        folderVC.performSegue(withIdentifier: "gotoUploadLocation", sender: nil)
        let upload = try XCTUnwrap((folderVC.presentedViewController ?? filesVC.presentedViewController ?? tabBar.presentedViewController) as? FileUploadViewController)
        let appeared = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            upload.viewIfLoaded?.window != nil && !upload.isBeingPresented
        }, object: nil)
        wait(for: [appeared], timeout: 5)

        let app = try XCTUnwrap(UIApplication.shared.delegate as? AppDelegate)
        let client = PendingUploadClient(printerManager: try XCTUnwrap(app.printerManager), appConfiguration: app.appConfiguration)
        defer { app.appConfiguration.remove(appConfigurationDelegate: client) }
        client.filesJSON = [
            "files": [[
                "name": "Print files",
                "path": "Print files",
                "type": "folder",
                "origin": "local",
                "children": []
            ]]
        ]
        upload.octoprintClient = client
        filesVC.octoprintClient = client
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).gcode")
        try Data("; test file".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        XCTAssertEqual(upload.currentFolder?.path, "Print files")
        upload.uploadFile(at: url, to: .OctoPrint)
        let success = try XCTUnwrap(HTTPURLResponse(url: URL(string: "http://fixture.local/api/files/local")!,
                                                   statusCode: 201, httpVersion: nil, headerFields: nil))
        try XCTUnwrap(client.completion)(true, nil, success)
        let finished = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            upload.presentingViewController == nil && client.filesRequested && nav.topViewController === folderVC
        }, object: nil)
        wait(for: [finished], timeout: 5)
        XCTAssertTrue(upload.uploaded)
        XCTAssertNil(upload.presentingViewController)
        XCTAssertTrue(client.filesRequested)
        XCTAssertTrue(nav.topViewController === folderVC)
    }

    func testFailedUploadFromFolderAfterPopoverDismissedShowsAlert() throws {
        let (tabBar, filesVC) = try findTabController(FilesTreeViewController.self)
        host(tabBar, size: CGSize(width: 375, height: 667))
        let folder = PrintFile()
        folder.type = "folder"
        folder.display = "Print files"
        folder.origin = "local"
        folder.path = "Print files"
        folder.children = []
        let folderVC = try instantiateStoryboardViewController("FolderViewController", as: FolderViewController.self)
        folderVC.folder = folder
        folderVC.filesTreeVC = filesVC
        let nav = try XCTUnwrap(filesVC.navigationController)
        folderVC.loadViewIfNeeded()
        nav.pushViewController(folderVC, animated: false)
        tabBar.view.layoutIfNeeded()
        nav.view.layoutIfNeeded()
        folderVC.performSegue(withIdentifier: "gotoUploadLocation", sender: nil)
        let upload = try XCTUnwrap((folderVC.presentedViewController ?? filesVC.presentedViewController ?? tabBar.presentedViewController) as? FileUploadViewController)
        let appeared = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            upload.viewIfLoaded?.window != nil && !upload.isBeingPresented
        }, object: nil)
        wait(for: [appeared], timeout: 5)

        let app = try XCTUnwrap(UIApplication.shared.delegate as? AppDelegate)
        let client = PendingUploadClient(printerManager: try XCTUnwrap(app.printerManager), appConfiguration: app.appConfiguration)
        defer { app.appConfiguration.remove(appConfigurationDelegate: client) }
        upload.octoprintClient = client
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).gcode")
        try Data("; test file".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        upload.uploadFile(at: url, to: .OctoPrint)
        upload.dismiss(animated: false)
        let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            upload.presentingViewController == nil
        }, object: nil)
        wait(for: [dismissed], timeout: 5)

        let failure = try XCTUnwrap(HTTPURLResponse(url: URL(string: "http://fixture.local/api/files/local")!,
                                                   statusCode: 409, httpVersion: nil, headerFields: nil))
        try XCTUnwrap(client.completion)(false, nil, failure)
        let alertShown = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            folderVC.presentedViewController is UIAlertController
                || filesVC.presentedViewController is UIAlertController
                || tabBar.presentedViewController is UIAlertController
        }, object: nil)
        wait(for: [alertShown], timeout: 5)
        let alert = try XCTUnwrap((folderVC.presentedViewController ?? filesVC.presentedViewController ?? tabBar.presentedViewController) as? UIAlertController)
        XCTAssertEqual(alert.title, NSLocalizedString("Upload failed", comment: ""))
        XCTAssertEqual(alert.message, NSLocalizedString("Cannot replace file that is being printed or printer is busy", comment: ""))
        XCTAssertFalse(upload.uploaded)
        XCTAssertTrue(nav.topViewController === folderVC)
    }

    func testSuccessfulSDCardUploadDuringAnimatedDismissalShowsCopyAlert() throws {
        let (tabBar, filesVC) = try findTabController(FilesTreeViewController.self)
        host(tabBar, size: CGSize(width: 375, height: 667))
        filesVC.performSegue(withIdentifier: "gotoUploadLocation", sender: nil)
        let upload = try XCTUnwrap(presentedViewController(from: filesVC, tabBar: tabBar) as? FileUploadViewController)
        let appeared = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            upload.viewIfLoaded?.window != nil && !upload.isBeingPresented
        }, object: nil)
        wait(for: [appeared], timeout: 5)

        let app = try XCTUnwrap(UIApplication.shared.delegate as? AppDelegate)
        let client = PendingUploadClient(printerManager: try XCTUnwrap(app.printerManager), appConfiguration: app.appConfiguration)
        defer { app.appConfiguration.remove(appConfigurationDelegate: client) }
        upload.octoprintClient = client
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).gcode")
        try Data("; test file".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        upload.uploadFile(at: url, to: .SDCard)
        upload.dismiss(animated: true)
        XCTAssertTrue(upload.isBeingDismissed)
        let success = try XCTUnwrap(HTTPURLResponse(url: URL(string: "http://fixture.local/api/files/sdcard")!,
                                                   statusCode: 201, httpVersion: nil, headerFields: nil))
        try XCTUnwrap(client.completion)(true, nil, success)
        let alertShown = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            filesVC.presentedViewController is UIAlertController
                || tabBar.presentedViewController is UIAlertController
        }, object: nil)
        wait(for: [alertShown], timeout: 5)
        let alert = try XCTUnwrap((filesVC.presentedViewController ?? tabBar.presentedViewController) as? UIAlertController)
        XCTAssertEqual(alert.title, NSLocalizedString("SD Card", comment: ""))
        XCTAssertEqual(alert.message, NSLocalizedString("File is being copied to SD Card", comment: ""))
        XCTAssertTrue(upload.uploaded)
    }

    func testSuccessfulUploadAfterPopoverDismissedRefreshesFilesWithoutCrashing() throws {
        let (tabBar, filesVC) = try findTabController(FilesTreeViewController.self)
        host(tabBar, size: CGSize(width: 375, height: 667))
        filesVC.performSegue(withIdentifier: "gotoUploadLocation", sender: nil)
        let upload = try XCTUnwrap(presentedViewController(from: filesVC, tabBar: tabBar) as? FileUploadViewController)
        let appeared = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            upload.viewIfLoaded?.window != nil && !upload.isBeingPresented
        }, object: nil)
        wait(for: [appeared], timeout: 5)

        let app = try XCTUnwrap(UIApplication.shared.delegate as? AppDelegate)
        let client = PendingUploadClient(printerManager: try XCTUnwrap(app.printerManager), appConfiguration: app.appConfiguration)
        defer { app.appConfiguration.remove(appConfigurationDelegate: client) }
        upload.octoprintClient = client
        filesVC.octoprintClient = client
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).gcode")
        try Data("; test file".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        upload.uploadFile(at: url, to: .OctoPrint)
        upload.dismiss(animated: false)
        let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            upload.presentingViewController == nil
        }, object: nil)
        wait(for: [dismissed], timeout: 5)

        let success = try XCTUnwrap(HTTPURLResponse(url: URL(string: "http://fixture.local/api/files/local")!,
                                                   statusCode: 201, httpVersion: nil, headerFields: nil))
        try XCTUnwrap(client.completion)(true, nil, success)
        let refreshed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            client.filesRequested && filesVC.refreshControl?.isRefreshing == true
        }, object: nil)
        wait(for: [refreshed], timeout: 5)
        XCTAssertTrue(upload.uploaded)
        XCTAssertNil(upload.presentingViewController)
        XCTAssertTrue(client.filesRequested)
    }

    func testFailedUploadAfterPopoverDismissedShowsAlertOnFiles() throws {
        let (tabBar, filesVC) = try findTabController(FilesTreeViewController.self)
        host(tabBar, size: CGSize(width: 375, height: 667))
        filesVC.performSegue(withIdentifier: "gotoUploadLocation", sender: nil)
        let upload = try XCTUnwrap(presentedViewController(from: filesVC, tabBar: tabBar) as? FileUploadViewController)
        let appeared = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            upload.viewIfLoaded?.window != nil && !upload.isBeingPresented
        }, object: nil)
        wait(for: [appeared], timeout: 5)

        let app = try XCTUnwrap(UIApplication.shared.delegate as? AppDelegate)
        let client = PendingUploadClient(printerManager: try XCTUnwrap(app.printerManager), appConfiguration: app.appConfiguration)
        defer { app.appConfiguration.remove(appConfigurationDelegate: client) }
        upload.octoprintClient = client
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).gcode")
        try Data("; test file".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        upload.uploadFile(at: url, to: .OctoPrint)
        upload.dismiss(animated: false)
        let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            upload.presentingViewController == nil
        }, object: nil)
        wait(for: [dismissed], timeout: 5)

        let failure = try XCTUnwrap(HTTPURLResponse(url: URL(string: "http://fixture.local/api/files/local")!,
                                                   statusCode: 400, httpVersion: nil, headerFields: nil))
        try XCTUnwrap(client.completion)(false, nil, failure)
        let alertShown = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            filesVC.presentedViewController is UIAlertController
                || tabBar.presentedViewController is UIAlertController
        }, object: nil)
        wait(for: [alertShown], timeout: 5)
        let alert = try XCTUnwrap((filesVC.presentedViewController ?? tabBar.presentedViewController) as? UIAlertController)
        XCTAssertEqual(alert.title, NSLocalizedString("Upload failed", comment: ""))
        XCTAssertEqual(alert.message, NSLocalizedString("Invalid file type", comment: ""))
        XCTAssertFalse(upload.uploaded)
    }

    func testSuccessfulSDCardUploadAfterPopoverDismissedShowsCopyAlert() throws {
        let (tabBar, filesVC) = try findTabController(FilesTreeViewController.self)
        host(tabBar, size: CGSize(width: 375, height: 667))
        filesVC.performSegue(withIdentifier: "gotoUploadLocation", sender: nil)
        let upload = try XCTUnwrap(presentedViewController(from: filesVC, tabBar: tabBar) as? FileUploadViewController)
        let appeared = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            upload.viewIfLoaded?.window != nil && !upload.isBeingPresented
        }, object: nil)
        wait(for: [appeared], timeout: 5)

        let app = try XCTUnwrap(UIApplication.shared.delegate as? AppDelegate)
        let client = PendingUploadClient(printerManager: try XCTUnwrap(app.printerManager), appConfiguration: app.appConfiguration)
        defer { app.appConfiguration.remove(appConfigurationDelegate: client) }
        upload.octoprintClient = client
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).gcode")
        try Data("; test file".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        upload.uploadFile(at: url, to: .SDCard)
        upload.dismiss(animated: false)
        let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            upload.presentingViewController == nil
        }, object: nil)
        wait(for: [dismissed], timeout: 5)

        let success = try XCTUnwrap(HTTPURLResponse(url: URL(string: "http://fixture.local/api/files/sdcard")!,
                                                   statusCode: 201, httpVersion: nil, headerFields: nil))
        try XCTUnwrap(client.completion)(true, nil, success)
        let alertShown = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            filesVC.presentedViewController is UIAlertController
                || tabBar.presentedViewController is UIAlertController
        }, object: nil)
        wait(for: [alertShown], timeout: 5)
        let alert = try XCTUnwrap((filesVC.presentedViewController ?? tabBar.presentedViewController) as? UIAlertController)
        XCTAssertEqual(alert.title, NSLocalizedString("SD Card", comment: ""))
        XCTAssertEqual(alert.message, NSLocalizedString("File is being copied to SD Card", comment: ""))
        XCTAssertTrue(upload.uploaded)
    }

    private final class PendingUploadClient: OctoPrintClient {
        var completion: ((Bool, Error?, HTTPURLResponse) -> Void)?
        var immediateFailure: HTTPURLResponse?
        var filesRequested = false
        var filesJSON: NSDictionary?

        override func uploadFileToOctoPrint(folder: PrintFile?, filename: String, fileContent: Data,
                                           callback: @escaping (Bool, Error?, HTTPURLResponse) -> Void) {
            completion = callback
            if let immediateFailure {
                callback(false, nil, immediateFailure)
            }
        }

        override func uploadFileToSDCard(filename: String, fileContent: Data,
                                        callback: @escaping (Bool, Error?, HTTPURLResponse) -> Void) {
            completion = callback
            if let immediateFailure {
                callback(false, nil, immediateFailure)
            }
        }

        override func files(forPrinter printerID: NSManagedObjectID?,
                            callback: @escaping (NSObject?, Error?, HTTPURLResponse) -> Void) -> Bool {
            filesRequested = true
            if let filesJSON {
                let response = HTTPURLResponse(url: URL(string: "http://fixture.local/api/files")!,
                                               statusCode: 200, httpVersion: nil, headerFields: nil)!
                callback(filesJSON, nil, response)
            }
            return true
        }
    }

    func testTimelapseRowsWrapNamesAndKeepRecordingDateVisible() throws {
        let storyboard = UIStoryboard(name: "Main", bundle: Bundle(for: TimelapseViewController.self))
        let list = try XCTUnwrap(storyboard.instantiateViewController(withIdentifier: "TimelapseViewController") as? TimelapseViewController)
        list.loadViewIfNeeded()
        let table = try XCTUnwrap(list.tableView)
        let name = "ChangeFilament tempTower_220_235_20261211211236.mp4"
        list.files = [Timelapse(name: name, size: "1.8 MB", bytes: 1880784, date: "2026-12-11 21:15:00", url: "/timelapse/example.mp4")]

        let row = IndexPath(row: 0, section: 0)
        let cell = list.tableView(table, cellForRowAt: row)
        list.tableView(table, willDisplay: cell, forRowAt: row)
        let configuration = try XCTUnwrap(cell.contentConfiguration as? UIListContentConfiguration)
        XCTAssertEqual(configuration.text, name)
        XCTAssertEqual(configuration.secondaryText, "2026-12-11 21:15:00\n1.8 MB")
        XCTAssertEqual(configuration.textProperties.numberOfLines, 0)
        XCTAssertEqual(configuration.textProperties.lineBreakMode, .byCharWrapping)
        XCTAssertEqual(configuration.secondaryTextProperties.numberOfLines, 0)
        XCTAssertTrue(configuration.textProperties.adjustsFontForContentSizeCategory)
        XCTAssertTrue(configuration.secondaryTextProperties.adjustsFontForContentSizeCategory)
        XCTAssertTrue(cell.backgroundView is SectionCardRowBackground)

        list.displayFiles(list.files)
        XCTAssertTrue(table.backgroundView?.isHidden == true)
        list.displayFiles([])
        XCTAssertEqual(table.numberOfRows(inSection: 0), 0)
        XCTAssertTrue(table.backgroundView?.isHidden == false)
        list.displayFiles(nil)
        XCTAssertTrue(table.backgroundView?.isHidden == true)
    }

    func testFileDetailsPlainStaticTableCollapsesUntitledHeaderAndFooter() throws {
        let (tabBar, filesVC) = try findTabController(FilesTreeViewController.self)
        host(tabBar, size: CGSize(width: 375, height: 667))

        let file = PrintFile()
        file.display = "benchy.gcode"
        file.name = "benchy.gcode"
        file.type = "machinecode"
        file.origin = "local"
        filesVC.files = [file]
        filesVC.tableView.reloadData()
        filesVC.tableView.selectRow(at: IndexPath(row: 0, section: 0), animated: false, scrollPosition: .none)

        filesVC.performSegue(withIdentifier: "gotoFileDetails", sender: nil)
        let nav = try XCTUnwrap(filesVC.navigationController)
        let vc = try XCTUnwrap(nav.topViewController as? FileDetailsViewController)
        nav.popToRootViewController(animated: false)
        // Size the host tall enough for all 8 static rows to lay out even at AX5 so
        // contentSize.height reflects measured rows rather than off-screen estimates.
        host(vc, size: CGSize(width: 375, height: 1500))
        let table = try XCTUnwrap(vc.tableView)
        table.layoutIfNeeded()

        XCTAssertEqual(table.style, .plain)
        XCTAssertEqual(table.sectionHeaderHeight, 28)
        XCTAssertEqual(table.sectionFooterHeight, 28)
        XCTAssertEqual(table.numberOfSections, 1)
        XCTAssertNil(vc.tableView(table, titleForHeaderInSection: 0))
        XCTAssertNil(vc.tableView(table, titleForFooterInSection: 0))

        let rowsHeight = totalRowsHeight(in: table, section: 0)
        XCTAssertGreaterThan(rowsHeight, 0)
        XCTAssertEqual(table.rectForHeader(inSection: 0).height, 0, accuracy: 0.5)
        XCTAssertEqual(table.rectForFooter(inSection: 0).height, 0, accuracy: 0.5)
        XCTAssertEqual(table.contentSize.height, rowsHeight, accuracy: 0.5)
    }

    func testGroupedNonDynamicStaticTablesKeepNativeSectionSizing() throws {
        let printerDetails = try instantiateStoryboardViewController("PrinterDetailsViewController", as: PrinterDetailsViewController.self)
        host(printerDetails, size: CGSize(width: 375, height: 800))
        applyContentSizeCategory(.large, to: printerDetails)
        let detailsTable = try XCTUnwrap(printerDetails.tableView)
        detailsTable.reloadData()
        detailsTable.layoutIfNeeded()

        XCTAssertFalse(printerDetails.traitCollection.preferredContentSizeCategory.isAccessibilityCategory)
        XCTAssertEqual(detailsTable.style, .grouped)
        XCTAssertEqual(detailsTable.sectionHeaderHeight, 18)
        XCTAssertEqual(detailsTable.sectionFooterHeight, 18)
        XCTAssertGreaterThan(detailsTable.numberOfSections, 0)
        for section in 0..<detailsTable.numberOfSections {
            XCTAssertNil(printerDetails.tableView(detailsTable, titleForFooterInSection: section))
            if section > 0 {
                let expected = printerDetails.sectionHeaderHeight(in: detailsTable, section: section)
                XCTAssertEqual(detailsTable.rectForHeader(inSection: section).height, expected, accuracy: 0.5)
            }
            XCTAssertEqual(detailsTable.rectForFooter(inSection: section).height, 18, accuracy: 0.5)
        }

        // Accessibility sizes must still grow section headers via SettingsDynamicTypeLayout.
        applyContentSizeCategory(.accessibilityExtraExtraExtraLarge, to: printerDetails)
        detailsTable.reloadData()
        detailsTable.layoutIfNeeded()

        XCTAssertTrue(printerDetails.traitCollection.preferredContentSizeCategory.isAccessibilityCategory)
        for section in 0..<detailsTable.numberOfSections {
            let expected = printerDetails.sectionHeaderHeight(in: detailsTable, section: section)
            let actual = detailsTable.rectForHeader(inSection: section).height
            XCTAssertGreaterThan(actual, 18)
            XCTAssertEqual(actual, expected, accuracy: 0.5)
        }

        let appKey = try instantiateStoryboardViewController("AppKeyViewController", as: AppKeyViewController.self)
        host(appKey, size: CGSize(width: 375, height: 800))
        let appKeyTable = try XCTUnwrap(appKey.tableView)
        appKeyTable.layoutIfNeeded()

        XCTAssertEqual(appKeyTable.style, .grouped)
        XCTAssertEqual(appKeyTable.sectionFooterHeight, UITableView.automaticDimension)
        XCTAssertGreaterThan(appKeyTable.numberOfSections, 0)
        for section in 0..<appKeyTable.numberOfSections {
            XCTAssertGreaterThan(appKeyTable.rectForFooter(inSection: section).height, 0)
        }
    }

    func testPrinterDetailsConnectionTitleFitsBelowNavigationBar() throws {
        let (tabs, settings) = try findTabController(SettingsViewController.self)
        let navigation = try XCTUnwrap(settings.navigationController)
        let details = try instantiateStoryboardViewController("PrinterDetailsViewController", as: PrinterDetailsViewController.self)
        let appKey = try instantiateStoryboardViewController("AppKeyViewController", as: AppKeyViewController.self)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previousWindow = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = tabs
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            previousWindow?.makeKey()
        }

        ThemeUIUtils.applyTheme(navigationController: navigation, octoPrintColor: "green")
        for form in [details as BasePrinterDetailsViewController, appKey] {
            navigation.pushViewController(form, animated: false)
            let table = try XCTUnwrap(form.tableView)
            let categories: [UIContentSizeCategory] = [
                .extraSmall, .small, .medium, .large, .extraLarge, .extraExtraLarge, .extraExtraExtraLarge,
                .accessibilityMedium, .accessibilityLarge, .accessibilityExtraLarge,
                .accessibilityExtraExtraLarge, .accessibilityExtraExtraExtraLarge
            ]
            for category in categories {
                applyContentSizeCategory(category, to: form)
                table.reloadData()
                window.layoutIfNeeded()
                table.layoutIfNeeded()

                let header = try XCTUnwrap(table.headerView(forSection: 0))
                let visibleLabel = header.contentView.subviews.compactMap { $0 as? UILabel }.first { !$0.isHidden && $0.text?.isEmpty == false }
                let label = try XCTUnwrap(visibleLabel ?? header.textLabel)
                let settingsHeaderFont = ThemedUITableViewController.sectionHeaderFont(for: form.traitCollection)
                XCTAssertEqual(label.font.pointSize, settingsHeaderFont.pointSize, accuracy: 0.1, category.rawValue)
                let displayedTitle = try XCTUnwrap(label.text)
                let storyboardTitle = try XCTUnwrap(form.tableView(table, titleForHeaderInSection: 0))
                if Locale.preferredLanguages.first?.hasPrefix("lt") == true {
                    XCTAssertEqual(storyboardTitle, "Spausdintuvo prisijungimo informacija (Privaloma)")
                }
                XCTAssertEqual(displayedTitle, storyboardTitle)
                let title = label.convert(label.bounds, to: window)
                let bar = navigation.navigationBar.convert(navigation.navigationBar.bounds, to: window)
                let firstRow = table.convert(table.rectForRow(at: IndexPath(row: 0, section: 0)), to: window)
                XCTAssertGreaterThanOrEqual(title.minY, bar.maxY - 0.5, "\(category.rawValue): \(title), bar \(bar), header \(header.frame), font \(label.font.pointSize)")
                XCTAssertLessThanOrEqual(title.maxY, firstRow.minY + 0.5, category.rawValue)
                XCTAssertEqual(label.numberOfLines, 0)
                XCTAssertLessThanOrEqual(title.maxX, window.bounds.maxX + 0.5)
                let fittedTitle = label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude))
                XCTAssertGreaterThanOrEqual(label.bounds.height + 0.5, fittedTitle.height, category.rawValue)
            }
            navigation.popViewController(animated: false)
        }
    }

    func testPrinterFormsExposeHeaderAndHelpAsSeparateAccessibilityElements() throws {
        let details = try instantiateStoryboardViewController("PrinterDetailsViewController", as: PrinterDetailsViewController.self)
        let appKey = try instantiateStoryboardViewController("AppKeyViewController", as: AppKeyViewController.self)
        let missingLabel = "Missing Cloudflare help label"
        let helpLabel = Bundle.main.localizedString(forKey: "Cloudflare Zero Trust setup help", value: missingLabel, table: nil)
        XCTAssertNotEqual(helpLabel, missingLabel)

        for form in [details as BasePrinterDetailsViewController, appKey] {
            let navigation = UINavigationController(rootViewController: form)
            host(navigation, size: CGSize(width: 375, height: 667))
            let table = try XCTUnwrap(form.tableView)
            for size in [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge] {
                applyContentSizeCategory(size, to: form)
                table.reloadData()
                table.scrollToRow(at: IndexPath(row: 0, section: 2), at: .middle, animated: false)
                table.layoutIfNeeded()

                let header = try XCTUnwrap(table.headerView(forSection: 2))
                let elements = try XCTUnwrap(header.accessibilityElements)
                XCTAssertFalse(header.isAccessibilityElement)
                XCTAssertEqual(elements.count, 2)
                let title = try XCTUnwrap(elements.first as? UILabel)
                let help = try XCTUnwrap(elements.last as? UIButton)
                XCTAssertTrue(title.isAccessibilityElement)
                XCTAssertTrue(title.accessibilityTraits.contains(.header))
                XCTAssertTrue(help.isAccessibilityElement)
                XCTAssertTrue(help.accessibilityTraits.contains(.button))
                XCTAssertEqual(help.accessibilityLabel, helpLabel)
                let actions = help.actions(forTarget: form, forControlEvent: .touchUpInside)
                XCTAssertEqual(actions, [NSStringFromSelector(#selector(BasePrinterDetailsViewController.openSafariOnCloudflareSetup))])
            }
        }
    }

    func testSectionHeaderTypographyMatchesAcrossPanelMoveSettingsAndPrinterForms() throws {
        let panel = try instantiateStoryboardViewController("PrinterSubpanelViewController", as: PrinterSubpanelViewController.self)
        let (moveTabs, moveVC) = try findTabController(MoveViewController.self)
        let appearance = try instantiateStoryboardViewController("AppearanceViewController", as: AppearanceViewController.self)
        let details = try instantiateStoryboardViewController("PrinterDetailsViewController", as: PrinterDetailsViewController.self)

        host(panel, size: CGSize(width: 393, height: 852))
        host(moveTabs, size: CGSize(width: 393, height: 852))
        let move = try XCTUnwrap(moveVC.children.compactMap { $0 as? MoveSubViewController }.first)
        host(appearance, size: CGSize(width: 393, height: 852))
        host(details, size: CGSize(width: 393, height: 852))

        let targets: [(String, UITableViewController, Int)] = [
            ("Panel", panel, 0),
            ("Move", move, 2),
            ("Settings.Appearance", appearance, 0),
            ("Settings.PrinterDetails", details, 0)
        ]

        var standardPointSizes: [CGFloat] = []
        for (name, controller, section) in targets {
            applyContentSizeCategory(.large, to: controller)
            let table = try XCTUnwrap(controller.tableView, name)
            table.reloadData()
            table.layoutIfNeeded()
            let header = try XCTUnwrap(table.headerView(forSection: section), name)
            let customLabel = header.contentView.subviews.compactMap { $0 as? UILabel }.first { !$0.isHidden && $0.text?.isEmpty == false }
            let label = try XCTUnwrap(customLabel ?? header.textLabel, name)
            let expectedTitle = try XCTUnwrap(controller.tableView(table, titleForHeaderInSection: section), name)
            let expectedFont = ThemedUITableViewController.sectionHeaderFont(for: table.traitCollection)

            XCTAssertEqual(label.text, expectedTitle, "\(name) header should preserve natural casing instead of uppercasing")
            XCTAssertEqual(label.font.pointSize, expectedFont.pointSize, accuracy: 0.1, "\(name) header point size should match shared style")
            XCTAssertEqual(label.font.fontDescriptor.symbolicTraits.contains(.traitBold), expectedFont.fontDescriptor.symbolicTraits.contains(.traitBold), name)
            standardPointSizes.append(label.font.pointSize)
        }

        // All four screens must share the exact same header point size at standard Dynamic Type.
        let reference = try XCTUnwrap(standardPointSizes.first)
        for size in standardPointSizes {
            XCTAssertEqual(size, reference, accuracy: 0.1)
        }
    }

    func testScanPopoverReturnsDiscoveredPrinterToBothSetupForms() throws {
        let details = try instantiateStoryboardViewController("PrinterDetailsViewController", as: PrinterDetailsViewController.self)
        let appKey = try instantiateStoryboardViewController("AppKeyViewController", as: AppKeyViewController.self)
        let fixtureName = "OctoPrint discovery fixture"
        let expectedURL = "http://127.0.0.1:5000/octoprint"
        details.loadViewIfNeeded()
        appKey.loadViewIfNeeded()

        for (form, name, hostname) in [
            (details as BasePrinterDetailsViewController, try XCTUnwrap(details.printerNameField), try XCTUnwrap(details.hostnameField)),
            (appKey as BasePrinterDetailsViewController, try XCTUnwrap(appKey.printerNameField), try XCTUnwrap(appKey.hostnameField))
        ] {
            let navigation = UINavigationController(rootViewController: form)
            host(navigation, size: CGSize(width: 375, height: 667))
            applyContentSizeCategory(.accessibilityExtraExtraExtraLarge, to: form)
            form.performSegue(withIdentifier: "goto_scan_installations", sender: nil)
            let scan = try XCTUnwrap(navigation.presentedViewController as? ScanInstallationsViewController)
            let appeared = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                scan.viewIfLoaded?.window != nil && !scan.isBeingPresented
            }, object: nil)
            wait(for: [appeared], timeout: 5)

            let browser = NetServiceBrowser()
            scan.netServiceBrowser(browser, didNotSearch: [:])
            let fixture = DiscoveredOctoPrintFixture(domain: "local.", type: "_octoprint._tcp.", name: fixtureName, port: 5000)
            scan.netServiceBrowser(browser, didFind: fixture, moreComing: false)
            scan.netServiceDidResolveAddress(fixture)
            scan.netServiceDidResolveAddress(fixture)
            scan.view.layoutIfNeeded()

            let rows = scan.content.arrangedSubviews.compactMap { $0 as? UIStackView }
                .flatMap(\.arrangedSubviews).compactMap { $0 as? UIButton }
                .filter { $0.accessibilityLabel == fixtureName }
            XCTAssertEqual(rows.count, 1)
            let row = try XCTUnwrap(rows.first)
            XCTAssertEqual(row.accessibilityValue, expectedURL)
            XCTAssertGreaterThanOrEqual(row.bounds.height, 44)
            let labels = try XCTUnwrap(row.subviews.compactMap { $0 as? UIStackView }.first)
            for label in labels.arrangedSubviews.compactMap({ $0 as? UILabel }) {
                let fit = label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude))
                XCTAssertGreaterThanOrEqual(label.bounds.height + 1, fit.height)
            }

            row.sendActions(for: .primaryActionTriggered)
            let returned = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                name.text == fixtureName && hostname.text == expectedURL
            }, object: nil)
            wait(for: [returned], timeout: 5)
        }
    }

    func testSettingsDynamicTypeFooterPreservesVersionTitle() throws {
        let (tabBar, settings) = try findTabController(SettingsViewController.self)
        XCTAssertTrue(settings is DynamicTypeStaticUITableViewController)
        host(tabBar, size: CGSize(width: 375, height: 800))
        let table = try XCTUnwrap(settings.tableView)
        table.layoutIfNeeded()

        let title = try XCTUnwrap(settings.tableView(table, titleForFooterInSection: 0))
        XCTAssertTrue(title.hasPrefix("OctoPod v"))

        let expected = try XCTUnwrap(SettingsDynamicTypeLayout.height(for: title, width: table.bounds.width, style: .footnote))
        XCTAssertEqual(settings.tableView(table, heightForFooterInSection: 0), expected, accuracy: 0.5)
        XCTAssertEqual(table.rectForFooter(inSection: 0).height, expected, accuracy: 0.5)
    }

    func testSettingsViewportStaysAboveFloatingTabBarAndCanScrollToVersion() throws {
        guard #available(iOS 26.0, *) else { throw XCTSkip("Requires the floating tab bar layout guide") }
        let (tabs, settings) = try findTabController(SettingsViewController.self)
        let root = try XCTUnwrap(settings.parent as? SettingsTabViewController)
        host(tabs, size: CGSize(width: 874, height: 402))
        let table = try XCTUnwrap(settings.tableView)
        let navigation = try XCTUnwrap(root.navigationController)
        XCTAssertTrue(root.contentScrollView(for: .bottom) === table)

        for category in [UIContentSizeCategory.large, .extraExtraExtraLarge, .accessibilityMedium] {
            applyContentSizeCategory(category, to: settings)
            table.reloadData()
            tabs.view.layoutIfNeeded()
            table.layoutIfNeeded()
            let viewport = table.convert(table.bounds, to: tabs.view)
            let bar = navigation.navigationBar.convert(navigation.navigationBar.bounds, to: tabs.view)
            let firstRow = table.convert(table.rectForRow(at: IndexPath(row: 0, section: 0)), to: tabs.view)
            XCTAssertGreaterThanOrEqual(firstRow.minY, bar.maxY - 0.5)
            XCTAssertLessThanOrEqual(viewport.maxY, tabs.contentLayoutGuide.layoutFrame.maxY - 4.5)

            let bottomOffset = table.contentSize.height + table.adjustedContentInset.bottom - table.bounds.height
            table.setContentOffset(CGPoint(x: table.contentOffset.x, y: bottomOffset), animated: false)
            table.layoutIfNeeded()
            let footer = table.convert(table.rectForFooter(inSection: 0), to: tabs.view)
            XCTAssertGreaterThan(footer.height, 0)
            XCTAssertTrue(viewport.insetBy(dx: -0.5, dy: -0.5).contains(footer))
            table.setContentOffset(CGPoint(x: table.contentOffset.x, y: -table.adjustedContentInset.top), animated: false)
        }
    }

    func testTerminalCommandFieldKeepsItsTouchHeight() throws {
        let (tabBar, terminal) = try findTabController(TerminalViewController.self)
        host(tabBar, size: CGSize(width: 375, height: 667))
        terminal.loadViewIfNeeded()
        terminal.view.layoutIfNeeded()

        let field = try XCTUnwrap(terminal.gcodeField)
        XCTAssertGreaterThanOrEqual(field.bounds.height, 44)
        XCTAssertGreaterThanOrEqual(field.frame.minY, terminal.view.safeAreaLayoutGuide.layoutFrame.minY)
    }

    func testTerminalDigitBarUpdatesSendButton() throws {
        let (tabs, terminal) = try findTabController(TerminalViewController.self)
        host(tabs, size: CGSize(width: 375, height: 667))
        let field = try XCTUnwrap(terminal.gcodeField)
        let bar = try XCTUnwrap(field.inputAccessoryView)
        let digits = try XCTUnwrap(bar.subviews.compactMap { $0 as? UIStackView }.first)
        let one = try XCTUnwrap(digits.arrangedSubviews.compactMap { $0 as? UIButton }.first { $0.currentTitle == "1" })
        let send = try XCTUnwrap(terminal.sendGCodeButton)

        XCTAssertFalse(send.isEnabled)
        one.sendActions(for: .touchUpInside)
        XCTAssertEqual(field.text, "1")
        XCTAssertTrue(send.isEnabled)
    }

    func testTerminalFiltersStayAboveFloatingTabBarInLandscape() throws {
        guard #available(iOS 26.0, *) else { throw XCTSkip("Requires the floating tab bar layout guide") }
        let (tabs, terminal) = try findTabController(TerminalViewController.self)
        host(tabs, size: CGSize(width: 874, height: 402))
        let filterButtons: [UIButton] = [terminal.tempFilterButton, terminal.sdFilterButton]
        for button in filterButtons {
            let frame = button.convert(button.bounds, to: tabs.view)
            XCTAssertFalse(frame.isEmpty)
            XCTAssertLessThanOrEqual(frame.maxY, tabs.contentLayoutGuide.layoutFrame.maxY - 4.5)
        }
    }

    func testPopularGCodePopoverUsesModernGuidanceLayoutAndSelectsCommand() throws {
        let (tabs, terminal) = try findTabController(TerminalViewController.self)
        host(tabs, size: CGSize(width: 375, height: 667))
        applyContentSizeCategory(.accessibilityMedium, to: terminal)

        terminal.performSegue(withIdentifier: "gotoPopularGCode", sender: terminal.popularGCodeButton)
        let presented = terminal.presentedViewController ?? terminal.navigationController?.presentedViewController ?? tabs.presentedViewController
        let popular = try XCTUnwrap(presented as? PopularGCodeViewController)
        let appeared = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            popular.viewIfLoaded?.window != nil && !popular.isBeingPresented
        }, object: nil)
        wait(for: [appeared], timeout: 5)
        popular.view.layoutIfNeeded()

        let popover = try XCTUnwrap(popular.popoverPresentationController)
        let anchor = try XCTUnwrap(terminal.popularGCodeButton)
        let source = try XCTUnwrap(anchor.superview)
        XCTAssertTrue(popover.sourceView === source)
        XCTAssertEqual(popover.sourceRect, anchor.convert(anchor.bounds, to: source))
        XCTAssertEqual(popover.permittedArrowDirections, .up)
        XCTAssertEqual(popover.backgroundColor, popular.surfaceColor)
        XCTAssertLessThanOrEqual(popular.preferredContentSize.width, 340)

        let cancel = try XCTUnwrap(popular.footer as? UIButton)
        XCTAssertEqual(cancel.configuration?.title, NSLocalizedString("Cancel", comment: ""))
        XCTAssertGreaterThanOrEqual(cancel.bounds.height, 44)

        let commandsList = try XCTUnwrap(popular.content.arrangedSubviews.last as? UIStackView)
        let choices = commandsList.arrangedSubviews.compactMap { $0 as? UIButton }
        XCTAssertEqual(choices.count, 13)
        let pidButton = try XCTUnwrap(choices.first { $0.accessibilityValue == "M303 E0 S215 C8 U1" })
        XCTAssertGreaterThanOrEqual(pidButton.bounds.height, 44)

        pidButton.sendActions(for: .primaryActionTriggered)
        let returned = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            terminal.gcodeField.text == "M303 E0 S215 C8 U1" && popular.presentingViewController == nil
        }, object: nil)
        wait(for: [returned], timeout: 5)
        XCTAssertTrue(terminal.sendGCodeButton.isEnabled)
    }

    func testPopularGCodeUsesAvailableLandscapeWidthBeforePresenting() throws {
        guard #available(iOS 17, *) else { throw XCTSkip("Requires per-controller trait overrides") }
        let (tabs, terminal) = try findTabController(TerminalViewController.self)
        host(tabs, size: CGSize(width: 667, height: 375))
        terminal.traitOverrides.verticalSizeClass = .compact
        applyContentSizeCategory(.accessibilityExtraExtraExtraLarge, to: terminal)
        terminal.view.layoutIfNeeded()

        let popular = try instantiateStoryboardViewController("PopularGCodeViewController", as: PopularGCodeViewController.self)
        popular.modalPresentationStyle = .popover
        popular.setPresentationAnchor(terminal.popularGCodeButton)
        popular.prepareToPresent(from: terminal)

        let presentation = try XCTUnwrap(popular.popoverPresentationController)
        let source = try XCTUnwrap(presentation.sourceView)
        XCTAssertTrue(presentation.permittedArrowDirections.isEmpty)
        XCTAssertEqual(presentation.sourceRect.midX, source.safeAreaLayoutGuide.layoutFrame.midX, accuracy: 1)
        XCTAssertEqual(presentation.sourceRect.midY, source.safeAreaLayoutGuide.layoutFrame.midY, accuracy: 1)
        XCTAssertGreaterThan(popular.preferredContentSize.width, 340)
        XCTAssertLessThanOrEqual(popular.preferredContentSize.width, source.safeAreaLayoutGuide.layoutFrame.width)
    }

    func testTerminalCommandsHistoryCardUsesModernLayoutAndAutoHidesWhenEmptied() throws {
        let (tabs, terminal) = try findTabController(TerminalViewController.self)
        let historyTerminal = terminal.octoprintClient.terminal
        let previousHistory = historyTerminal.commandsHistory
        defer {
            while !historyTerminal.commandsHistory.isEmpty {
                historyTerminal.removeCommand(position: 0)
            }
            for command in previousHistory.reversed() {
                historyTerminal.addCommand(command: command)
            }
        }
        while !historyTerminal.commandsHistory.isEmpty {
            historyTerminal.removeCommand(position: 0)
        }
        historyTerminal.addCommand(command: "M500")
        historyTerminal.addCommand(command: "M303 E0 S215 C8 U1")

        host(tabs, size: CGSize(width: 375, height: 667))
        XCTAssertTrue(terminal.commandsHistoryView.isHidden)

        XCTAssertTrue(terminal.gcodeField.becomeFirstResponder())
        terminal.view.layoutIfNeeded()
        XCTAssertFalse(terminal.commandsHistoryView.isHidden)
        XCTAssertEqual(terminal.commandsHistoryView.frame.minX, terminal.view.safeAreaLayoutGuide.layoutFrame.minX + 16, accuracy: 0.5)
        XCTAssertEqual(terminal.commandsHistoryView.frame.maxX, terminal.view.safeAreaLayoutGuide.layoutFrame.maxX - 16, accuracy: 0.5)
        XCTAssertGreaterThan(terminal.commandsHistoryView.layer.shadowOpacity, 0)

        let dismiss = try XCTUnwrap(terminal.dismissHistoryButton)
        XCTAssertEqual(dismiss.configuration?.title, NSLocalizedString("Dismiss", comment: ""))
        XCTAssertGreaterThanOrEqual(dismiss.bounds.height, 44)
        XCTAssertEqual(terminal.commandsHistoryTable.backgroundColor, Theme.currentTheme().backgroundColor())

        let firstRowRect = terminal.commandsHistoryTable.rectForRow(at: IndexPath(row: 0, section: 0))
        XCTAssertGreaterThanOrEqual(firstRowRect.height, 44)

        if #available(iOS 17, *) {
            terminal.traitOverrides.verticalSizeClass = .compact
            terminal.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
            terminal.updateTraitsIfNeeded()
            terminal.view.setNeedsLayout()
            terminal.view.layoutIfNeeded()
            XCTAssertTrue(terminal.gcodeField.isFirstResponder)
            XCTAssertTrue(terminal.commandsHistoryView.isHidden)
            XCTAssertFalse(terminal.recentCommandsButton.isHidden)
            XCTAssertGreaterThanOrEqual(terminal.recentCommandsButton.bounds.width, 44)

            terminal.recentCommandsButton.sendActions(for: .touchUpInside)
            terminal.view.layoutIfNeeded()
            XCTAssertFalse(terminal.gcodeField.isFirstResponder)
            XCTAssertFalse(terminal.commandsHistoryView.isHidden)
            XCTAssertNotNil(dismiss.configuration?.image)
            XCTAssertNil(dismiss.title(for: .normal))
            XCTAssertEqual(dismiss.accessibilityLabel, NSLocalizedString("Dismiss", comment: ""))
        }

        terminal.tableView(terminal.commandsHistoryTable, didSelectRowAt: IndexPath(row: 0, section: 0))
        XCTAssertEqual(terminal.gcodeField.text, "M303 E0 S215 C8 U1")
        XCTAssertTrue(terminal.sendGCodeButton.isEnabled)
        XCTAssertTrue(terminal.commandsHistoryView.isHidden)
        XCTAssertTrue(terminal.gcodeField.isFirstResponder)

        if #available(iOS 17, *) {
            terminal.recentCommandsButton.sendActions(for: .touchUpInside)
            XCTAssertFalse(terminal.commandsHistoryView.isHidden)
            XCTAssertFalse(terminal.gcodeField.isFirstResponder)
            terminal.traitOverrides.verticalSizeClass = .regular
            terminal.traitOverrides.preferredContentSizeCategory = .large
            terminal.updateTraitsIfNeeded()
            XCTAssertTrue(terminal.commandsHistoryView.isHidden)
            XCTAssertTrue(terminal.gcodeField.isFirstResponder)
            XCTAssertTrue(terminal.recentCommandsButton.isHidden)
        }
        terminal.gcodeField.sendActions(for: .editingDidBegin)
        terminal.view.layoutIfNeeded()
        XCTAssertFalse(terminal.commandsHistoryView.isHidden)

        terminal.tableView(terminal.commandsHistoryTable, commit: .delete, forRowAt: IndexPath(row: 0, section: 0))
        XCTAssertFalse(terminal.commandsHistoryView.isHidden)
        terminal.tableView(terminal.commandsHistoryTable, commit: .delete, forRowAt: IndexPath(row: 0, section: 0))
        XCTAssertTrue(terminal.commandsHistoryView.isHidden)
    }

    func testTerminalResignsFocusAcrossTabSwitchAndPopularGCode() throws {
        let (tabs, terminal) = try findTabController(TerminalViewController.self)
        let historyTerminal = terminal.octoprintClient.terminal
        let previousHistory = historyTerminal.commandsHistory
        defer {
            while !historyTerminal.commandsHistory.isEmpty {
                historyTerminal.removeCommand(position: 0)
            }
            for command in previousHistory.reversed() {
                historyTerminal.addCommand(command: command)
            }
        }
        while !historyTerminal.commandsHistory.isEmpty {
            historyTerminal.removeCommand(position: 0)
        }
        historyTerminal.addCommand(command: "M500")

        host(tabs, size: CGSize(width: 375, height: 667))
        let terminalTabIndex = tabs.selectedIndex
        XCTAssertTrue(terminal.gcodeField.becomeFirstResponder())
        XCTAssertFalse(terminal.commandsHistoryView.isHidden)

        // Dismissing history keeps the empty field ready to type, and tapping it again reopens history.
        terminal.dismissHistoryButton.sendActions(for: .touchUpInside)
        XCTAssertTrue(terminal.commandsHistoryView.isHidden)
        XCTAssertTrue(terminal.gcodeField.isFirstResponder)
        terminal.gcodeField.sendActions(for: .touchDown)
        XCTAssertFalse(terminal.commandsHistoryView.isHidden)

        // Switching tabs resigns focus so returning to Terminal does not reopen history.
        terminal.dismissHistoryButton.sendActions(for: .touchUpInside)
        tabs.selectedIndex = terminalTabIndex == 0 ? 1 : 0
        tabs.view.layoutIfNeeded()
        XCTAssertFalse(terminal.gcodeField.isFirstResponder)
        tabs.selectedIndex = terminalTabIndex
        tabs.view.layoutIfNeeded()
        XCTAssertFalse(terminal.gcodeField.isFirstResponder)
        XCTAssertTrue(terminal.commandsHistoryView.isHidden)

        // Opening Popular GCode resigns focus so focusing gcodeField afterward reopens history.
        XCTAssertTrue(terminal.gcodeField.becomeFirstResponder())
        terminal.dismissHistoryButton.sendActions(for: .touchUpInside)
        terminal.performSegue(withIdentifier: "gotoPopularGCode", sender: terminal.popularGCodeButton)
        let presented = terminal.presentedViewController ?? terminal.navigationController?.presentedViewController ?? tabs.presentedViewController
        let popular = try XCTUnwrap(presented as? PopularGCodeViewController)
        let appeared = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            popular.viewIfLoaded?.window != nil && !popular.isBeingPresented
        }, object: nil)
        wait(for: [appeared], timeout: 5)
        XCTAssertFalse(terminal.gcodeField.isFirstResponder)
        XCTAssertTrue(terminal.commandsHistoryView.isHidden)

        let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            popular.presentingViewController == nil
        }, object: nil)
        (popular.footer as? UIButton)?.sendActions(for: .touchUpInside)
        wait(for: [dismissed], timeout: 5)

        XCTAssertTrue(terminal.gcodeField.becomeFirstResponder())
        XCTAssertFalse(terminal.commandsHistoryView.isHidden)
    }

    func testMoveKeepsAUsableScrollViewportInLandscape() throws {
        let (tabs, move) = try findTabController(MoveViewController.self)
        host(tabs, size: CGSize(width: 874, height: 360))
        let controls = try XCTUnwrap(move.children.compactMap { $0 as? MoveSubViewController }.first)
        let table = try XCTUnwrap(controls.tableView)
        let viewport = table.convert(table.bounds, to: tabs.view)
        XCTAssertGreaterThan(viewport.height, 100)
        if #available(iOS 26.0, *) {
            XCTAssertLessThanOrEqual(viewport.maxY, tabs.contentLayoutGuide.layoutFrame.maxY - 4.5)
        }
        XCTAssertTrue(table.isScrollEnabled)
    }

    func testFilesKeepLastRowAndAccessibilityMetadataVisible() throws {
        let (tabs, files) = try findTabController(FilesTreeViewController.self)
        host(tabs, size: CGSize(width: 375, height: 667))
        applyContentSizeCategory(.accessibilityExtraExtraExtraLarge, to: files)
        let file = PrintFile()
        file.type = "machinecode"
        file.display = "A long print filename that needs to wrap.gcode"
        file.origin = "local"
        file.date = Date(timeIntervalSinceNow: -604_800)
        file.size = 5_000_000
        files.files = Array(repeating: file, count: 3)

        let table = try XCTUnwrap(files.tableView)
        let lastRow = IndexPath(row: files.files.count - 1, section: 0)
        table.reloadData()
        table.layoutIfNeeded()
        table.scrollToRow(at: lastRow, at: .bottom, animated: false)
        table.layoutIfNeeded()

        let cell = try XCTUnwrap(table.cellForRow(at: lastRow))
        let title = try XCTUnwrap(cell.viewWithTag(100) as? UILabel)
        let origin = try XCTUnwrap(cell.viewWithTag(200) as? UILabel)
        let size = try XCTUnwrap(cell.viewWithTag(202) as? UILabel)
        XCTAssertGreaterThan(title.bounds.height, title.font.lineHeight)
        XCTAssertGreaterThan(size.frame.minY, origin.frame.maxY)
        let viewport = table.convert(table.bounds, to: files.view)
        let row = table.convert(table.rectForRow(at: lastRow), to: files.view)
        XCTAssertLessThanOrEqual(row.maxY, viewport.maxY + 0.5)
        XCTAssertLessThan(viewport.maxY, files.sortByControl.frame.minY)
    }

    func testFileMetadataKeepsItsSpacingWhenRowsAreReconfigured() throws {
        let (tabs, files) = try findTabController(FilesTreeViewController.self)
        let file = PrintFile()
        file.type = "machinecode"
        file.display = "PETG mount_funnel_swivel.gcode"
        file.origin = "local"
        file.date = Date(timeIntervalSinceNow: -47_779_200)
        file.size = 2_900_000
        let folder = PrintFile()
        folder.type = "folder"
        folder.display = "Print files"
        folder.children = [file]
        let subfolder = try instantiateStoryboardViewController("FolderViewController", as: FolderViewController.self)
        subfolder.folder = folder
        subfolder.filesTreeVC = files

        let width: CGFloat = 375
        host(tabs, size: CGSize(width: width, height: 667))
        files.files = [file]
        host(subfolder, size: CGSize(width: width, height: 667))
        let row = IndexPath(row: 0, section: 0)
        for candidate in [files.tableView, subfolder.tableView] {
            let table = try XCTUnwrap(candidate)
            table.reloadData()
            table.layoutIfNeeded()
            let cell = try XCTUnwrap(table.cellForRow(at: row))
            let metadata = try XCTUnwrap(cell.viewWithTag(FileMetadataView.viewTag) as? FileMetadataView)
            let origin = try XCTUnwrap(metadata.viewWithTag(200) as? UILabel)
            let date = try XCTUnwrap(metadata.viewWithTag(201) as? UILabel)
            let size = try XCTUnwrap(metadata.viewWithTag(202) as? UILabel)
            let uploadDate = file.date
            let metadataWidth = metadata.bounds.width
            let sizingHost = UIViewController()
            // Give the reused metadata view an independent fitting height for each configuration.
            metadata.removeFromSuperview()
            metadata.translatesAutoresizingMaskIntoConstraints = true
            sizingHost.view.addSubview(metadata)
            host(sizingHost, size: CGSize(width: width, height: 667))

            // Reconfigure the same view so missing metadata cannot leave stale layout behind.
            for category in [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge, .extraExtraExtraLarge] {
                if #available(iOS 17.0, *) {
                    metadata.traitOverrides.preferredContentSizeCategory = category
                    metadata.updateTraitsIfNeeded()
                } else {
                    applyContentSizeCategory(category, to: sizingHost)
                    sizingHost.view.layoutIfNeeded()
                }
                XCTAssertEqual(metadata.traitCollection.preferredContentSizeCategory, category)
                for (upload, bytes) in [(uploadDate, 2_900_000), (uploadDate, 153_000_000), (uploadDate, nil),
                                       (nil, 2_900_000), (nil, nil), (uploadDate, 2_900_000)] as [(Date?, Int?)] {
                    file.date = upload
                    file.size = bytes
                    metadata.configure(for: file, color: .label)
                    let fittingSize = metadata.systemLayoutSizeFitting(
                        CGSize(width: metadataWidth, height: UIView.layoutFittingCompressedSize.height),
                        withHorizontalFittingPriority: .required,
                        verticalFittingPriority: .fittingSizeLevel
                    )
                    metadata.frame = CGRect(origin: .zero, size: fittingSize)
                    metadata.setNeedsLayout()
                    metadata.layoutIfNeeded()
                    XCTAssertEqual(date.isHidden, upload == nil)
                    XCTAssertEqual(size.isHidden, bytes == nil)
                    if !category.isAccessibilityCategory {
                        if upload != nil {
                            XCTAssertEqual(date.frame.midX, metadata.bounds.midX, accuracy: 0.5)
                        }
                        if bytes != nil {
                            XCTAssertEqual(size.frame.maxX, metadata.bounds.maxX, accuracy: 0.5)
                        }
                    }
                    let visibleLabels = [origin, date, size].filter { !$0.isHidden }
                    for label in visibleLabels {
                        XCTAssertFalse(label.frame.isEmpty, "\(category.rawValue): \(label.text ?? ""), \(label.frame), fitting size \(fittingSize)")
                        XCTAssertTrue(metadata.bounds.insetBy(dx: -0.5, dy: -0.5).contains(label.frame))
                    }
                    for (previous, label) in zip(visibleLabels, visibleLabels.dropFirst()) {
                        if category.isAccessibilityCategory {
                            XCTAssertGreaterThanOrEqual(label.frame.minY, previous.frame.maxY + 1.5)
                        } else {
                            XCTAssertEqual(label.frame.midY, origin.frame.midY, accuracy: 0.5)
                            XCTAssertGreaterThanOrEqual(label.frame.minX, previous.frame.maxX + 4.5)
                        }
                    }
                }
            }
        }
    }

    func testSectionCardAndSelectionStayInsideHorizontalSafeArea() throws {
        let controller = ProgrammaticDynamicTypeTableController(style: .grouped, headerTitle: nil, footerTitle: nil)
        controller.additionalSafeAreaInsets = UIEdgeInsets(top: 0, left: 47, bottom: 0, right: 31)
        host(controller, size: CGSize(width: 700, height: 375))
        let table = controller.tableView!
        table.layoutIfNeeded()
        controller.viewDidLayoutSubviews()

        let cell = try XCTUnwrap(table.cellForRow(at: IndexPath(row: 0, section: 0)))
        try assertCardStaysInsideHorizontalSafeArea(cell, in: table)

        let background = try XCTUnwrap(cell.backgroundView)
        let selection = try XCTUnwrap(cell.selectedBackgroundView)
        let surfaces = try [background, selection].map { try XCTUnwrap($0.subviews.first) }
        let unshiftedFrames = surfaces.map(\.frame)

        // Simulate the horizontal translation UIKit applies to a swiped cell on iOS 18.
        cell.frame.origin.x -= 148
        controller.viewDidLayoutSubviews()
        for background in [background, selection] {
            background.layoutIfNeeded()
        }
        XCTAssertEqual(surfaces.map(\.frame), unshiftedFrames)
    }

    func testPrinterFormCardsStayInsideHorizontalSafeArea() throws {
        let details = try instantiateStoryboardViewController("PrinterDetailsViewController", as: PrinterDetailsViewController.self)
        let appKey = try instantiateStoryboardViewController("AppKeyViewController", as: AppKeyViewController.self)
        for form in [details as BasePrinterDetailsViewController, appKey] {
            form.additionalSafeAreaInsets = UIEdgeInsets(top: 0, left: 47, bottom: 0, right: 31)
            host(form, size: CGSize(width: 700, height: 375))
            let table = try XCTUnwrap(form.tableView)
            table.layoutIfNeeded()
            let cell = try XCTUnwrap(table.cellForRow(at: IndexPath(row: 0, section: 0)))
            try assertCardStaysInsideHorizontalSafeArea(cell, in: table)
        }
    }

    func testFilesAndSubfolderCardsStayInsideHorizontalSafeArea() throws {
        let (tabs, files) = try findTabController(FilesTreeViewController.self)
        let file = PrintFile()
        file.type = "machinecode"
        file.display = "test.gcode"
        let folder = PrintFile()
        folder.type = "folder"
        folder.display = "Subfolder"
        folder.children = [file]
        let row = IndexPath(row: 0, section: 0)

        files.additionalSafeAreaInsets = UIEdgeInsets(top: 0, left: 47, bottom: 0, right: 31)
        host(tabs, size: CGSize(width: 700, height: 375))
        files.files = [folder, file]
        files.tableView.reloadData()
        files.view.layoutIfNeeded()
        files.tableView.layoutIfNeeded()
        try assertCardStaysInsideHorizontalSafeArea(XCTUnwrap(files.tableView.cellForRow(at: row)), in: files.tableView)

        let subfolder = try instantiateStoryboardViewController("FolderViewController", as: FolderViewController.self)
        subfolder.folder = folder
        subfolder.filesTreeVC = files
        subfolder.additionalSafeAreaInsets = files.additionalSafeAreaInsets
        host(subfolder, size: CGSize(width: 700, height: 375))
        subfolder.tableView.layoutIfNeeded()
        subfolder.viewDidLayoutSubviews()
        try assertCardStaysInsideHorizontalSafeArea(XCTUnwrap(subfolder.tableView.cellForRow(at: row)), in: subfolder.tableView)
    }

    func testFolderRowsKeepTheirMinimumHeightAndGrowWithText() throws {
        let (tabs, files) = try findTabController(FilesTreeViewController.self)
        let folder = PrintFile()
        folder.type = "folder"
        folder.display = "Print files"
        let nestedFolder = PrintFile()
        nestedFolder.type = "folder"
        nestedFolder.display = "Calibrations"
        folder.children = [nestedFolder]

        let viewport = CGSize(width: 375, height: 667)
        host(tabs, size: viewport)
        files.files = [folder]
        let subfolder = try instantiateStoryboardViewController("FolderViewController", as: FolderViewController.self)
        subfolder.folder = folder
        subfolder.filesTreeVC = files
        host(subfolder, size: viewport)

        let row = IndexPath(row: 0, section: 0)
        let categories: [UIContentSizeCategory] = [.extraSmall, .large, .extraExtraExtraLarge, .accessibilityLarge]
        for (controller, table) in [(files as UIViewController, files.tableView),
                                    (subfolder as UIViewController, subfolder.tableView)] {
            let table = try XCTUnwrap(table)
            let heights = try categories.map { category in
                applyContentSizeCategory(category, to: controller)
                table.reloadData()
                controller.view.layoutIfNeeded()
                table.layoutIfNeeded()

                let context = "\(type(of: controller)), \(category.rawValue)"
                let cell = try XCTUnwrap(table.cellForRow(at: row), context)
                cell.layoutIfNeeded()
                let title = try XCTUnwrap(cell.viewWithTag(100) as? UILabel, context)
                let frame = title.convert(title.bounds, to: cell.contentView)
                XCTAssertGreaterThanOrEqual(cell.bounds.height, 44 - 0.5, context)
                XCTAssertGreaterThanOrEqual(frame.minY, 10 - 0.5, context)
                XCTAssertGreaterThanOrEqual(cell.contentView.bounds.maxY - frame.maxY, 10 - 0.5, context)
                XCTAssertEqual(frame.height, title.intrinsicContentSize.height, accuracy: 0.5, context)
                return cell.bounds.height
            }
            XCTAssertGreaterThan(heights[2], heights[1])
            XCTAssertGreaterThan(heights[3], heights[2])
        }
    }

    func testFileSymbolsStayCompactAndPreviewsKeepTheirFullWidth() throws {
        let app = try XCTUnwrap(UIApplication.shared.delegate as? AppDelegate)
        let client = FilePreviewFixture(printerManager: try XCTUnwrap(app.printerManager), appConfiguration: app.appConfiguration)
        defer { app.appConfiguration.remove(appConfigurationDelegate: client) }

        let icon = FileThumbnailImageView()
        let file = PrintFile()
        file.type = "machinecode"
        file.thumbnail = .printerReference("/previews/test.png")
        icon.configure(for: file, client: client, tint: .secondaryLabel)
        let documentSymbol = try XCTUnwrap(icon.image)
        XCTAssertTrue(documentSymbol.isSymbolImage)
        XCTAssertLessThan(documentSymbol.size.height, 32)
        XCTAssertEqual(icon.contentMode, .center)

        let preview = UIGraphicsImageRenderer(size: CGSize(width: 96, height: 54)).image { context in
            UIColor.systemOrange.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 96, height: 54))
        }
        let data = try XCTUnwrap(preview.pngData())
        let response = try XCTUnwrap(HTTPURLResponse(url: URL(string: "http://fixture.local/previews/test.png")!,
                                                   statusCode: 200, httpVersion: nil, headerFields: nil))
        try XCTUnwrap(client.completion)(data, nil, response)
        let previewApplied = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in icon.contentMode == .scaleAspectFit },
                                                       object: nil)
        wait(for: [previewApplied], timeout: 5)
        XCTAssertEqual(icon.image?.size, CGSize(width: 48, height: 27))
        XCTAssertEqual(icon.image?.renderingMode, .alwaysOriginal)

        icon.configure(for: file, client: client, tint: .secondaryLabel)
        let pendingPreview = try XCTUnwrap(client.completion)
        icon.configureFolder(tint: .systemBlue)
        let folderSymbol = try XCTUnwrap(icon.image)
        XCTAssertTrue(folderSymbol.isSymbolImage)
        XCTAssertLessThan(folderSymbol.size.height, 32)
        XCTAssertEqual(icon.contentMode, .center)
        XCTAssertEqual(icon.tintColor, .systemBlue)
        pendingPreview(data, nil, response)
        let processed = expectation(description: "Queued preview callback processed")
        DispatchQueue.main.async { processed.fulfill() }
        wait(for: [processed], timeout: 5)
        XCTAssertTrue(icon.image === folderSymbol)
        XCTAssertEqual(icon.contentMode, .center)
    }

    private final class FilePreviewFixture: OctoPrintClient {
        var completion: ((Data?, Error?, HTTPURLResponse) -> Void)?

        override func getThumbnailImage(_ thumbnail: FileThumbnail,
                                        callback: @escaping (Data?, Error?, HTTPURLResponse) -> Void) {
            completion = callback
        }
    }

    private func assertCardStaysInsideHorizontalSafeArea(_ cell: UITableViewCell, in table: UITableView) throws {
        let safeFrame = cell.convert(table.safeAreaLayoutGuide.layoutFrame, from: table)
        XCTAssertGreaterThan(safeFrame.minX, 8)
        XCTAssertLessThan(safeFrame.maxX, cell.bounds.width - 8)
        let backgrounds = table.allowsSelection ? [cell.backgroundView, cell.selectedBackgroundView] : [cell.backgroundView]
        for background in backgrounds {
            let background = try XCTUnwrap(background)
            background.frame = cell.bounds
            background.layoutIfNeeded()
            let surface = try XCTUnwrap(background.subviews.first)
            XCTAssertEqual(surface.frame.minX, safeFrame.minX + 8, accuracy: 0.5)
            XCTAssertEqual(surface.frame.maxX, safeFrame.maxX - 8, accuracy: 0.5)
        }
    }

    // MARK: - Behavioral matrix

    func testPlainAndGroupedStaticTableBehaviorMatrix() {
        let nilFooter = ProgrammaticStaticTableController(style: .plain, sectionFooterHeight: 28, footerTitle: nil)
        host(nilFooter, size: CGSize(width: 320, height: 400))
        nilFooter.tableView.layoutIfNeeded()
        XCTAssertEqual(nilFooter.tableView.rectForFooter(inSection: 0).height, 0, accuracy: 0.5)

        let emptyFooter = ProgrammaticStaticTableController(style: .plain, sectionFooterHeight: 28, footerTitle: "")
        host(emptyFooter, size: CGSize(width: 320, height: 400))
        emptyFooter.tableView.layoutIfNeeded()
        XCTAssertEqual(emptyFooter.tableView.rectForFooter(inSection: 0).height, 0, accuracy: 0.5)

        let titledFooter = ProgrammaticStaticTableController(style: .plain, sectionFooterHeight: 28, footerTitle: "Dynamic footer title")
        host(titledFooter, size: CGSize(width: 320, height: 400))
        titledFooter.tableView.layoutIfNeeded()
        XCTAssertEqual(titledFooter.tableView.rectForFooter(inSection: 0).height, 28, accuracy: 0.5,
                       "A plain static subclass overriding titleForFooterInSection must keep its footer")

        let customViewFooter = CustomFooterViewStaticTableController(style: .plain, sectionFooterHeight: 28)
        host(customViewFooter, size: CGSize(width: 320, height: 400))
        customViewFooter.tableView.layoutIfNeeded()
        XCTAssertEqual(customViewFooter.tableView.rectForFooter(inSection: 0).height, 28, accuracy: 0.5,
                       "A plain static subclass providing viewForFooterInSection without a title must not collapse to 0")

        let grouped18 = ProgrammaticStaticTableController(style: .grouped, sectionFooterHeight: 18, footerTitle: nil)
        host(grouped18, size: CGSize(width: 320, height: 400))
        grouped18.tableView.layoutIfNeeded()
        XCTAssertEqual(grouped18.tableView.rectForRow(at: IndexPath(row: 0, section: 0)).origin.y, 35, accuracy: 0.5,
                       "An untitled grouped static table keeps UIKit's native 35pt top margin (matching OctoEverywhere)")
        XCTAssertEqual(grouped18.tableView.rectForFooter(inSection: 0).height, 18, accuracy: 0.5)

        let grouped1 = ProgrammaticStaticTableController(style: .grouped, sectionFooterHeight: 1, footerTitle: nil)
        host(grouped1, size: CGSize(width: 320, height: 400))
        grouped1.tableView.layoutIfNeeded()
        XCTAssertEqual(grouped1.tableView.rectForFooter(inSection: 0).height, 1, accuracy: 0.5)
    }

    func testDynamicTypeSectionHeightMatrix() throws {
        let plainNil = ProgrammaticDynamicTypeTableController(style: .plain, headerTitle: nil, footerTitle: nil)
        host(plainNil, size: CGSize(width: 320, height: 400))
        XCTAssertEqual(plainNil.tableView(plainNil.tableView, heightForHeaderInSection: 0), 0)
        XCTAssertEqual(plainNil.tableView(plainNil.tableView, heightForFooterInSection: 0), 0)

        let plainEmpty = ProgrammaticDynamicTypeTableController(style: .plain, headerTitle: "", footerTitle: "")
        host(plainEmpty, size: CGSize(width: 320, height: 400))
        XCTAssertEqual(plainEmpty.tableView(plainEmpty.tableView, heightForHeaderInSection: 0), 0)
        XCTAssertEqual(plainEmpty.tableView(plainEmpty.tableView, heightForFooterInSection: 0), 0)

        let plainTitled = ProgrammaticDynamicTypeTableController(style: .plain, headerTitle: "Header Title", footerTitle: "Footer Title")
        host(plainTitled, size: CGSize(width: 320, height: 400))
        let expectedHeader = try XCTUnwrap(SettingsDynamicTypeLayout.height(for: "Header Title", width: 320, style: .footnote))
        let expectedFooter = try XCTUnwrap(SettingsDynamicTypeLayout.height(for: "Footer Title", width: 320, style: .footnote))
        XCTAssertEqual(plainTitled.tableView(plainTitled.tableView, heightForHeaderInSection: 0), expectedHeader, accuracy: 0.5)
        XCTAssertEqual(plainTitled.tableView(plainTitled.tableView, heightForFooterInSection: 0), expectedFooter, accuracy: 0.5)

        let groupedUntitled = ProgrammaticDynamicTypeTableController(style: .grouped, headerTitle: nil, footerTitle: nil)
        host(groupedUntitled, size: CGSize(width: 320, height: 400))
        XCTAssertEqual(groupedUntitled.tableView(groupedUntitled.tableView, heightForHeaderInSection: 0), 18)
        XCTAssertEqual(groupedUntitled.tableView(groupedUntitled.tableView, heightForFooterInSection: 0), 18)
    }

    func testUnifiedControlIconsUseSFSymbols() throws {
        func assertSymbolButton(_ button: UIButton?, name: String) throws {
            let button = try XCTUnwrap(button, name)
            if let config = button.configuration {
                XCTAssertNil(button.image(for: .normal), "\(name) must clear legacy storyboard image when using UIButton.Configuration")
                let image = try XCTUnwrap(config.image, "\(name) missing configuration image")
                XCTAssertTrue(image.isSymbolImage, "\(name) should render an SF Symbol")
            } else {
                let image = try XCTUnwrap(button.image(for: .normal), "\(name) missing normal image")
                XCTAssertTrue(image.isSymbolImage, "\(name) should render an SF Symbol")
            }
        }

        let (panelTabBar, panelVC) = try findTabController(PanelViewController.self)
        host(panelTabBar, size: CGSize(width: 375, height: 812))
        try assertSymbolButton(panelVC.notRefreshingButton, name: "Panel.notRefreshingButton")
        try assertSymbolButton(panelVC.cameraGridButton, name: "Panel.cameraGridButton")

        let subpanel = try instantiateStoryboardViewController("PrinterSubpanelViewController", as: PrinterSubpanelViewController.self)
        host(subpanel, size: CGSize(width: 375, height: 600))
        try assertSymbolButton(subpanel.layerNotificationsButton, name: "PrinterSubpanel.layerNotificationsButton")
        try assertSymbolButton(subpanel.tool0SetTempButton, name: "PrinterSubpanel.tool0SetTempButton")
        try assertSymbolButton(subpanel.bedSetTempButton, name: "PrinterSubpanel.bedSetTempButton")

        let (moveTabBar, moveVC) = try findTabController(MoveViewController.self)
        host(moveTabBar, size: CGSize(width: 375, height: 812))
        let moveSub = try XCTUnwrap(moveVC.children.compactMap { $0 as? MoveSubViewController }.first)
        for (button, name) in [
            (moveSub.goHomeXButton, "Move.goHomeXButton"),
            (moveSub.goHomeYButton, "Move.goHomeYButton"),
            (moveSub.goHomeZButton, "Move.goHomeZButton"),
            (moveSub.goHomeButton, "Move.goHomeButton"),
            (moveSub.blTouchProbeDownButton, "Move.blTouchProbeDownButton"),
            (moveSub.blTouchProbeUpButton, "Move.blTouchProbeUpButton"),
            (moveSub.blTouchSelfTestButton, "Move.blTouchSelfTestButton"),
            (moveSub.blTouchReleaseAlarmButton, "Move.blTouchReleaseAlarmButton"),
            (moveSub.blTouchProbeBedButton, "Move.blTouchProbeBedButton"),
            (moveSub.blTouchSaveSettingsButton, "Move.blTouchSaveSettingsButton")
        ] {
            try assertSymbolButton(button, name: name)
        }
        let allMotors = try XCTUnwrap(moveSub.allMotorsButton, "Move.allMotorsButton")
        XCTAssertNil(allMotors.image(for: .normal), "Move.allMotorsButton should use a text label instead of a duplicate camera-grid icon")
        XCTAssertNil(allMotors.configuration?.image, "Move.allMotorsButton should not show an icon alongside X/Y/Z/E")
        XCTAssertEqual(allMotors.configuration?.title, NSLocalizedString("All", comment: ""))
        XCTAssertEqual(allMotors.accessibilityLabel, NSLocalizedString("Disable all motors", comment: ""))

        // Verify Spanish + XXXL on compact iPhone wraps "Desactivar motor" instead of collapsing X/Y/Z/E/Todos.
        applyContentSizeCategory(.extraExtraExtraLarge, to: moveSub)
        moveSub.disableMotorLabel.text = "Desactivar motor"
        if var config = allMotors.configuration {
            config.title = "Todos"
            allMotors.configuration = config
        }
        for width in [CGFloat(320), CGFloat(375)] {
            moveTabBar.view.window?.frame = CGRect(x: 0, y: 0, width: width, height: 667)
            moveTabBar.view.frame = CGRect(x: 0, y: 0, width: width, height: 667)
            moveSub.tableView.reloadData()
            moveSub.view.setNeedsLayout()
            moveSub.view.layoutIfNeeded()
            let motorCell = try XCTUnwrap(moveSub.disableMotorLabel.superview?.superview as? UITableViewCell)
            motorCell.setNeedsLayout()
            motorCell.layoutIfNeeded()
            let motorButtons = [
                try XCTUnwrap(moveSub.xMotorButton),
                try XCTUnwrap(moveSub.yMotorButton),
                try XCTUnwrap(moveSub.zMotorButton),
                try XCTUnwrap(moveSub.eMotorButton),
                allMotors
            ]
            var previousMaxX = moveSub.disableMotorLabel.frame.maxX
            XCTAssertGreaterThan(moveSub.disableMotorLabel.frame.width, 40, "Disable motor label should stay readable at width \(width)")
            for button in motorButtons {
                XCTAssertGreaterThanOrEqual(
                    button.frame.width + 0.5,
                    button.intrinsicContentSize.width,
                    "Motor button \(button.currentTitle ?? button.configuration?.title ?? "") collapsed at width \(width)"
                )
                XCTAssertGreaterThanOrEqual(button.frame.minX, previousMaxX - 0.5, "Motor buttons overlapped at width \(width)")
                previousMaxX = button.frame.maxX
            }
            XCTAssertLessThanOrEqual(previousMaxX, motorCell.contentView.bounds.width + 0.5, "Motor buttons overflowed cell at width \(width)")
        }

        panelVC.performSegue(withIdentifier: "printers_dashboard", sender: nil)
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        let dashboard = try XCTUnwrap(panelVC.navigationController?.topViewController as? PrintersDashboardViewController)
        dashboard.loadViewIfNeeded()
        dashboard.view.layoutIfNeeded()
        let initialDisplayCameras = dashboard.displayCameras
        try assertSymbolButton(dashboard.toggleDisplayButton, name: "Dashboard.toggleDisplayButton")
        XCTAssertEqual(
            dashboard.toggleDisplayButton.accessibilityLabel,
            initialDisplayCameras
                ? NSLocalizedString("Show printer details", comment: "")
                : NSLocalizedString("Show cameras", comment: "")
        )
        dashboard.toggleCameraOrPanel(dashboard.toggleDisplayButton as Any)
        XCTAssertEqual(
            dashboard.toggleDisplayButton.accessibilityLabel,
            initialDisplayCameras
                ? NSLocalizedString("Show cameras", comment: "")
                : NSLocalizedString("Show printer details", comment: "")
        )

        let (filesTabBar, filesVC) = try findTabController(FilesTreeViewController.self)
        host(filesTabBar, size: CGSize(width: 375, height: 812))
        try assertSymbolButton(filesVC.refreshSDButton, name: "Files.refreshSDButton")

        let psu = try instantiateStoryboardViewController("PSUControlViewController", as: PSUControlViewController.self)
        host(psu, size: CGSize(width: 375, height: 400))
        try assertSymbolButton(psu.powerButton, name: "PSU.powerButton")
    }

    func testTabBarUnselectedColorUsesMutedToneAcrossThemes() {
        let originalTheme = Theme.currentTheme()
        defer { Theme.switchTheme(choice: originalTheme) }

        func relativeLuminance(of color: UIColor, over background: UIColor, traits: UITraitCollection) -> CGFloat {
            let fg = color.resolvedColor(with: traits)
            let bg = background.resolvedColor(with: traits)
            var fr: CGFloat = 0, fgG: CGFloat = 0, fb: CGFloat = 0, fa: CGFloat = 0
            var br: CGFloat = 0, bgG: CGFloat = 0, bb: CGFloat = 0, ba: CGFloat = 0
            fg.getRed(&fr, green: &fgG, blue: &fb, alpha: &fa)
            bg.getRed(&br, green: &bgG, blue: &bb, alpha: &ba)
            let r = fr * fa + br * (1 - fa)
            let g = fgG * fa + bgG * (1 - fa)
            let b = fb * fa + bb * (1 - fa)
            func linear(_ c: CGFloat) -> CGFloat {
                let v = min(max(c, 0), 1)
                return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
        }

        func contrastRatio(_ fg: UIColor, against bg: UIColor, traits: UITraitCollection) -> CGFloat {
            let l1 = relativeLuminance(of: fg, over: bg, traits: traits)
            let l2 = relativeLuminance(of: bg, over: bg, traits: traits)
            return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
        }

        let tabBar = UITabBar(frame: CGRect(x: 0, y: 0, width: 375, height: 49))
        let lightTraits = UITraitCollection(userInterfaceStyle: .light)
        let darkTraits = UITraitCollection(userInterfaceStyle: .dark)
        for theme in [Theme.ThemeChoice.Light, .Dark, .Orange, .OctoPrint, .System] {
            Theme.switchTheme(choice: theme)
            ThemeUIUtils.applyTheme(tabBar: tabBar)
            let expected = theme.tabBarUnselectedColor()
            XCTAssertTrue(ThemeUIUtils.colorTracksAppearance(tabBar.unselectedItemTintColor, like: expected),
                          "unselectedItemTintColor mismatch for \(theme)")
            XCTAssertTrue(ThemeUIUtils.colorTracksAppearance(tabBar.standardAppearance.stackedLayoutAppearance.normal.iconColor, like: expected),
                          "normal iconColor mismatch for \(theme)")
            XCTAssertFalse(ThemeUIUtils.colorTracksAppearance(expected, like: theme.tintColor()),
                           "unselected color must remain distinct from selected tintColor for \(theme)")
            for traits in [lightTraits, darkTraits] {
                let ratio = contrastRatio(expected, against: theme.tabBarColor(), traits: traits)
                XCTAssertGreaterThanOrEqual(ratio, 4.5, "Tab bar unselected contrast \(ratio) below WCAG AA 4.5:1 for \(theme) (\(traits.userInterfaceStyle.rawValue))")
            }
        }
    }

    // MARK: - Helpers

    private func applyContentSizeCategory(_ category: UIContentSizeCategory, to viewController: UIViewController) {
        if #available(iOS 17.0, *) {
            viewController.traitOverrides.preferredContentSizeCategory = category
            viewController.updateTraitsIfNeeded()
        } else {
            let traits = UITraitCollection(preferredContentSizeCategory: category)
            if let parent = viewController.parent {
                parent.setOverrideTraitCollection(traits, forChild: viewController)
            } else if let presentationController = viewController.presentationController {
                presentationController.overrideTraitCollection = traits
            } else {
                XCTFail("Expected \(type(of: viewController)) to have a parent or presentation controller for trait overrides")
            }
        }
    }

    private func host(_ viewController: UIViewController, size: CGSize) {
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        let container = UIViewController()
        container.view.frame = window.bounds
        container.addChild(viewController)
        viewController.view.frame = container.view.bounds
        viewController.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.view.addSubview(viewController.view)
        viewController.didMove(toParent: container)
        window.rootViewController = container
        window.makeKeyAndVisible()
        container.view.setNeedsLayout()
        container.view.layoutIfNeeded()
        hostedWindows.append(window)
    }

    private func presentedViewController(from presenter: UIViewController, tabBar: UITabBarController) -> UIViewController? {
        presenter.presentedViewController
            ?? tabBar.presentedViewController
            ?? tabBar.parent?.presentedViewController
    }

    private func totalRowsHeight(in tableView: UITableView, section: Int) -> CGFloat {
        var total: CGFloat = 0
        for row in 0..<tableView.numberOfRows(inSection: section) {
            total += tableView.rectForRow(at: IndexPath(row: row, section: section)).height
        }
        return total
    }

    private func instantiateStoryboardViewController<VC: UIViewController>(_ identifier: String, as type: VC.Type) throws -> VC {
        let storyboard = UIStoryboard(name: "Main", bundle: Bundle(for: type))
        return try XCTUnwrap(storyboard.instantiateViewController(withIdentifier: identifier) as? VC)
    }

    private func findTabController<VC: UIViewController>(_ type: VC.Type) throws -> (UITabBarController, VC) {
        let storyboard = UIStoryboard(name: "Main", bundle: Bundle(for: type))
        let tabBar = try XCTUnwrap(storyboard.instantiateInitialViewController() as? UITabBarController)
        for (index, child) in (tabBar.viewControllers ?? []).enumerated() {
            if let match = child as? VC {
                tabBar.selectedIndex = index
                return (tabBar, match)
            }
            if let nav = child as? UINavigationController, let root = nav.viewControllers.first as? VC {
                tabBar.selectedIndex = index
                return (tabBar, root)
            }
            if let nav = child as? UINavigationController,
               let settingsTab = nav.viewControllers.first as? SettingsTabViewController {
                settingsTab.loadViewIfNeeded()
                if let match = settingsTab.children.first as? VC {
                    tabBar.selectedIndex = index
                    return (tabBar, match)
                }
            }
        }
        XCTFail("Could not locate \(type) in Main.storyboard tab bar")
        throw NSError(domain: "ThemedStaticSectionSizingTests", code: 1)
    }
}

private class ProgrammaticStaticTableController: ThemedStaticUITableViewController {
    private let configuredFooterHeight: CGFloat
    private let footerTitle: String?

    init(style: UITableView.Style, sectionFooterHeight: CGFloat, footerTitle: String?) {
        self.configuredFooterHeight = sectionFooterHeight
        self.footerTitle = footerTitle
        super.init(style: style)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.sectionHeaderHeight = 28
        tableView.sectionFooterHeight = configuredFooterHeight
    }

    override func numberOfSections(in tableView: UITableView) -> Int {
        return 1
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return 1
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        cell.textLabel?.text = "Row"
        return cell
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        return footerTitle
    }
}

private final class CustomFooterViewStaticTableController: ProgrammaticStaticTableController {
    init(style: UITableView.Style, sectionFooterHeight: CGFloat) {
        super.init(style: style, sectionFooterHeight: sectionFooterHeight, footerTitle: nil)
    }

    override func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
        let view = UIView()
        view.backgroundColor = .clear
        return view
    }
}

private final class ProgrammaticDynamicTypeTableController: DynamicTypeStaticUITableViewController {
    private let headerTitle: String?
    private let footerTitle: String?

    init(style: UITableView.Style, headerTitle: String?, footerTitle: String?) {
        self.headerTitle = headerTitle
        self.footerTitle = footerTitle
        super.init(style: style)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func numberOfSections(in tableView: UITableView) -> Int {
        return 1
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return 1
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        cell.textLabel?.text = "Dynamic Row"
        return cell
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        return headerTitle
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        return footerTitle
    }
}

private final class DiscoveredOctoPrintFixture: NetService {
    override var addresses: [Data]? {
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        return [withUnsafeBytes(of: &address) { Data($0) }]
    }

    override func resolve(withTimeout timeout: TimeInterval) {}

    override func txtRecordData() -> Data? {
        NetService.data(fromTXTRecord: ["path": Data("/octoprint/".utf8)])
    }
}
