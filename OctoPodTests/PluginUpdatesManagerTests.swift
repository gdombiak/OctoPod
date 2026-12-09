import XCTest
import CoreData
import UIKit
@testable import OctoPod

final class PluginUpdatesManagerTests: PrinterManagerTestCase {
    private final class SpyPluginUpdatesOctoPrintClient: OctoPrintClient {
        var checkPluginUpdatesCallCount = 0
        var stubbedResult: NSObject? = ["status": "current"] as NSDictionary
        var stubbedError: Error?
        var stubbedStatusCode = 200
        var holdResponses = false
        var respondInBackground = false
        var pendingResponses: [() -> Void] = []

        override func connectToServer(printer: Printer) {}

        override func checkPluginUpdates(callback: @escaping (_ json: NSObject?, _ error: Error?, _ response: HTTPURLResponse) -> Void) {
            checkPluginUpdatesCallCount += 1
            let url = URL(string: "http://printer.local/plugin/softwareupdate/check")!
            let response = HTTPURLResponse(url: url, statusCode: stubbedStatusCode, httpVersion: nil, headerFields: nil)!
            let complete = { [stubbedResult, stubbedError] in callback(stubbedResult, stubbedError, response) }
            if holdResponses {
                pendingResponses.append(complete)
            } else if respondInBackground {
                DispatchQueue.global().async { complete() }
            } else {
                complete()
            }
        }
    }

    func testShouldCheckForUpdatesWhenNextCheckIsNil() {
        let now = Date(timeIntervalSinceReferenceDate: 1_000_000)
        XCTAssertTrue(PluginUpdatesManager.shouldCheckForUpdates(nextCheck: nil, now: now))
    }

    func testShouldCheckForUpdatesWhenNextCheckIsInThePast() {
        let now = Date(timeIntervalSinceReferenceDate: 1_000_000)
        let past = Date(timeIntervalSinceReferenceDate: 999_999.5)
        XCTAssertTrue(PluginUpdatesManager.shouldCheckForUpdates(nextCheck: past, now: now))
    }

    func testShouldCheckForUpdatesWhenNextCheckEqualsNow() {
        let now = Date(timeIntervalSinceReferenceDate: 1_000_000)
        XCTAssertTrue(PluginUpdatesManager.shouldCheckForUpdates(nextCheck: now, now: now))
    }

    func testShouldCheckForUpdatesWhenNextCheckIsInTheFuture() {
        let now = Date(timeIntervalSinceReferenceDate: 1_000_000)
        let future = Date(timeIntervalSinceReferenceDate: 1_000_000.5)
        XCTAssertFalse(PluginUpdatesManager.shouldCheckForUpdates(nextCheck: future, now: now))
    }

    func testCheckUpdatesForPerformsNetworkCheckWhenNextCheckIsNil() throws {
        let printerID = try insertPrinter(defaultPrinter: true, hostname: "http://printer.local")
        let printer = try XCTUnwrap(persistentContainer.viewContext.existingObject(with: printerID) as? Printer)
        XCTAssertNil(printer.pluginsUpdateNextCheck)

        let appConfiguration = AppConfiguration()
        let spyClient = SpyPluginUpdatesOctoPrintClient(printerManager: printerManager, appConfiguration: appConfiguration)
        defer { appConfiguration.remove(appConfigurationDelegate: spyClient) }

        let updatesManager = PluginUpdatesManager(printerManager: printerManager, octoprintClient: spyClient, appConfiguration: appConfiguration)

        var receivedStatusCode: Int?
        var receivedUpdates: [PluginUpdatesManager.UpdateAvailable]?
        var receivedError: Error?
        let beforeCheck = Date()

        updatesManager.checkUpdatesFor(printer: printer) { error, response, updatesAvailable in
            receivedError = error
            receivedStatusCode = response.statusCode
            receivedUpdates = updatesAvailable
        }

        XCTAssertEqual(spyClient.checkPluginUpdatesCallCount, 1)
        XCTAssertNil(receivedError)
        XCTAssertEqual(receivedStatusCode, 200)
        XCTAssertEqual(receivedUpdates, [])

        let savedNextCheck = try fetchPluginsUpdateNextCheck(id: printerID)
        XCTAssertNotNil(savedNextCheck)
        if let savedNextCheck {
            XCTAssertGreaterThan(savedNextCheck.timeIntervalSinceReferenceDate, beforeCheck.timeIntervalSinceReferenceDate)
        }
    }

    func testCheckUpdatesForPerformsNetworkCheckWhenNextCheckIsInThePast() throws {
        let printerID = try insertPrinter(defaultPrinter: true, hostname: "http://printer.local")
        let printer = try XCTUnwrap(persistentContainer.viewContext.existingObject(with: printerID) as? Printer)
        printer.pluginsUpdateNextCheck = Date(timeIntervalSinceNow: -60)
        try persistentContainer.viewContext.save()

        let appConfiguration = AppConfiguration()
        let spyClient = SpyPluginUpdatesOctoPrintClient(printerManager: printerManager, appConfiguration: appConfiguration)
        defer { appConfiguration.remove(appConfigurationDelegate: spyClient) }

        let updatesManager = PluginUpdatesManager(printerManager: printerManager, octoprintClient: spyClient, appConfiguration: appConfiguration)

        var receivedStatusCode: Int?
        updatesManager.checkUpdatesFor(printer: printer) { _, response, _ in
            receivedStatusCode = response.statusCode
        }

        XCTAssertEqual(spyClient.checkPluginUpdatesCallCount, 1)
        XCTAssertEqual(receivedStatusCode, 200)
    }

    func testCheckUpdatesForSkipsNetworkCheckAndReturns304WhenNextCheckIsInTheFuture() throws {
        let printerID = try insertPrinter(defaultPrinter: true, hostname: "http://printer.local")
        let printer = try XCTUnwrap(persistentContainer.viewContext.existingObject(with: printerID) as? Printer)
        printer.pluginsUpdateNextCheck = Date(timeIntervalSinceNow: 3600)
        try persistentContainer.viewContext.save()

        let appConfiguration = AppConfiguration()
        let spyClient = SpyPluginUpdatesOctoPrintClient(printerManager: printerManager, appConfiguration: appConfiguration)
        defer { appConfiguration.remove(appConfigurationDelegate: spyClient) }

        let updatesManager = PluginUpdatesManager(printerManager: printerManager, octoprintClient: spyClient, appConfiguration: appConfiguration)

        var receivedError: Error?
        var receivedStatusCode: Int?
        var receivedUpdates: [PluginUpdatesManager.UpdateAvailable]?
        var callbackInvoked = false

        updatesManager.checkUpdatesFor(printer: printer) { error, response, updatesAvailable in
            callbackInvoked = true
            receivedError = error
            receivedStatusCode = response.statusCode
            receivedUpdates = updatesAvailable
        }

        XCTAssertTrue(callbackInvoked)
        XCTAssertEqual(spyClient.checkPluginUpdatesCallCount, 0)
        XCTAssertNil(receivedError)
        XCTAssertEqual(receivedStatusCode, 304)
        XCTAssertNil(receivedUpdates)
    }

    func testDashboardBackSuppressesUpdatesForUnchangedPrinter() throws {
        let initialPrinterID = try insertPrinter(defaultPrinter: true, hostname: "http://printer-a.local")
        let otherPrinterID = try insertPrinter(defaultPrinter: false, hostname: "http://printer-b.local")
        let otherPrinter = try XCTUnwrap(persistentContainer.viewContext.existingObject(with: otherPrinterID) as? Printer)
        try withUpdatePanel(holdInitialResponse: true) { panel, navigation, tabs, client in
            func openDashboard() {
                panel.performSegue(withIdentifier: "printers_dashboard", sender: panel)
                waitUntil {
                    navigation.topViewController is PrintersDashboardViewController && navigation.transitionCoordinator == nil
                }
            }

            waitUntil { client.checkPluginUpdatesCallCount == 1 }
            let initialResponse = try XCTUnwrap(client.pendingResponses.first)

            openDashboard()
            navigation.popViewController(animated: false)
            waitUntil {
                navigation.visibleViewController === panel && navigation.transitionCoordinator == nil && panel.swipeDownGestureRecognizer != nil
            }
            drainMainQueue()
            XCTAssertEqual(printerManager.getDefaultPrinter()?.objectID, initialPrinterID)
            XCTAssertEqual(client.checkPluginUpdatesCallCount, 1)
            initialResponse()
            drainMainQueue()
            XCTAssertNil(tabs.presentedViewController ?? navigation.presentedViewController ?? panel.presentedViewController)
            XCTAssertNil(panel.updatesAvailable)

            // The deliberate swipe still checks immediately and can show an update.
            client.holdResponses = false
            try swipeToCheckForUpdates(on: panel)
            XCTAssertEqual(client.checkPluginUpdatesCallCount, 2)
            let updates = try waitForUpdates(on: panel, navigation: navigation, tabs: tabs)
            XCTAssertEqual(updates.availableUpdates?.first?.pluginName, "Bed Visualizer")
            updates.dismiss(animated: false)
            waitUntil { updates.presentingViewController == nil }

            // Selecting a different printer still checks once, after the panel reappears.
            client.stubbedResult = ["status": "current"] as NSDictionary
            openDashboard()
            panel.changeDefaultPrinter(printer: otherPrinter)
            XCTAssertEqual(client.checkPluginUpdatesCallCount, 2)
            navigation.popViewController(animated: false)
            XCTAssertEqual(printerManager.getDefaultPrinter()?.objectID, otherPrinterID)
            waitUntil { client.checkPluginUpdatesCallCount >= 3 }
            drainMainQueue()
            XCTAssertEqual(client.checkPluginUpdatesCallCount, 3)
        }
    }

    func testSwipeAfterDashboardBackShowsTheInFlightUpdateWithoutAnotherRequest() throws {
        _ = try insertPrinter(defaultPrinter: true, hostname: "http://printer-a.local")
        try withUpdatePanel(holdInitialResponse: true) { panel, navigation, tabs, client in
            waitUntil { client.checkPluginUpdatesCallCount == 1 && panel.swipeDownGestureRecognizer != nil }
            let initialResponse = try XCTUnwrap(client.pendingResponses.first)

            panel.performSegue(withIdentifier: "printers_dashboard", sender: panel)
            waitUntil {
                navigation.topViewController is PrintersDashboardViewController && navigation.transitionCoordinator == nil
            }
            navigation.popViewController(animated: false)
            waitUntil {
                navigation.visibleViewController === panel && navigation.transitionCoordinator == nil && panel.swipeDownGestureRecognizer != nil
            }
            XCTAssertNil(panel.updatesAvailable)

            try swipeToCheckForUpdates(on: panel)
            try swipeToCheckForUpdates(on: panel)
            XCTAssertEqual(client.checkPluginUpdatesCallCount, 1)
            initialResponse()
            let updates = try waitForUpdates(on: panel, navigation: navigation, tabs: tabs)
            XCTAssertEqual(updates.availableUpdates?.first?.pluginName, "Bed Visualizer")
            XCTAssertEqual(client.checkPluginUpdatesCallCount, 1)
        }
    }

    func testRemindLaterDoesNotRepeatWhenReturningFromMove() throws {
        let printerID = try insertPrinter(defaultPrinter: true, hostname: "http://printer-a.local")
        let printer = try XCTUnwrap(persistentContainer.viewContext.existingObject(with: printerID) as? Printer)
        let nextCheckBeforeSwipe = Date().addingTimeInterval(3600)
        printer.pluginsUpdateNextCheck = nextCheckBeforeSwipe
        try persistentContainer.viewContext.save()

        try withUpdatePanel { panel, navigation, tabs, client in
            waitUntil { panel.swipeDownGestureRecognizer != nil }
            XCTAssertEqual(client.checkPluginUpdatesCallCount, 0)
            client.respondInBackground = true
            try swipeToCheckForUpdates(on: panel)
            let updates = try waitForUpdates(on: panel, navigation: navigation, tabs: tabs)
            let completedCheck = try XCTUnwrap(fetchPluginsUpdateNextCheck(id: printerID))
            XCTAssertNotEqual(completedCheck, nextCheckBeforeSwipe)
            updates.dismissClicked(updates)
            waitUntil { updates.presentingViewController == nil }

            let moveNavigation = try XCTUnwrap(tabs.viewControllers?.compactMap { $0 as? UINavigationController }.first {
                $0.viewControllers.first is MoveViewController
            })
            let move = try XCTUnwrap(moveNavigation.viewControllers.first as? MoveViewController)
            move.printerManager = printerManager
            move.octoprintClient = client
            move.defaultPrinterManager = panel.defaultPrinterManager
            tabs.selectedViewController = moveNavigation
            waitUntil { panel.swipeDownGestureRecognizer == nil }
            tabs.selectedViewController = navigation
            waitUntil { panel.swipeDownGestureRecognizer != nil }
            drainMainQueue()
            XCTAssertEqual(printer.pluginsUpdateNextCheck, completedCheck)
            XCTAssertEqual(client.checkPluginUpdatesCallCount, 1)
            XCTAssertNil(tabs.presentedViewController ?? navigation.presentedViewController ?? panel.presentedViewController)
        }
    }

    func testInFlightUpdateWaitsForPanelAndDoesNotStartAnotherCheck() throws {
        _ = try insertPrinter(defaultPrinter: true, hostname: "http://printer-a.local")
        try withUpdatePanel(holdInitialResponse: true) { panel, navigation, tabs, client in
            waitUntil { client.checkPluginUpdatesCallCount == 1 && panel.swipeDownGestureRecognizer != nil }
            let response = try XCTUnwrap(client.pendingResponses.first)
            try swipeToCheckForUpdates(on: panel)
            XCTAssertEqual(client.checkPluginUpdatesCallCount, 1)

            let moveNavigation = try XCTUnwrap(tabs.viewControllers?.compactMap { $0 as? UINavigationController }.first {
                $0.viewControllers.first is MoveViewController
            })
            let move = try XCTUnwrap(moveNavigation.viewControllers.first as? MoveViewController)
            move.printerManager = printerManager
            move.octoprintClient = client
            move.defaultPrinterManager = panel.defaultPrinterManager
            tabs.selectedViewController = moveNavigation
            waitUntil { panel.swipeDownGestureRecognizer == nil }
            response()
            drainMainQueue()
            XCTAssertNil(tabs.presentedViewController ?? moveNavigation.presentedViewController ?? panel.presentedViewController)

            tabs.selectedViewController = navigation
            let updates = try waitForUpdates(on: panel, navigation: navigation, tabs: tabs)
            XCTAssertEqual(updates.availableUpdates?.first?.pluginName, "Bed Visualizer")
            XCTAssertEqual(client.checkPluginUpdatesCallCount, 1)
        }
    }

    func testInFlightUpdateWaitsUntilAnotherDialogIsDismissed() throws {
        _ = try insertPrinter(defaultPrinter: true, hostname: "http://printer-a.local")
        try withUpdatePanel(holdInitialResponse: true) { panel, navigation, tabs, client in
            waitUntil { client.checkPluginUpdatesCallCount == 1 && panel.swipeDownGestureRecognizer != nil }
            let response = try XCTUnwrap(client.pendingResponses.first)
            let alert = UIAlertController(title: "Connection error details", message: nil, preferredStyle: .alert)
            panel.present(alert, animated: false)
            waitUntil { alert.viewIfLoaded?.window != nil && !alert.isBeingPresented }

            response()
            drainMainQueue()
            XCTAssertTrue(alert.viewIfLoaded?.window != nil)
            XCTAssertNil(alert.presentedViewController)
            alert.dismiss(animated: false)

            let updates = try waitForUpdates(on: panel, navigation: navigation, tabs: tabs)
            XCTAssertEqual(updates.availableUpdates?.first?.pluginName, "Bed Visualizer")
            XCTAssertEqual(client.checkPluginUpdatesCallCount, 1)
        }
    }

    private func withUpdatePanel(
        holdInitialResponse: Bool = false,
        _ test: (PanelViewController, UINavigationController, UITabBarController, SpyPluginUpdatesOctoPrintClient) throws -> Void
    ) throws {
        let configuration = AppConfiguration()
        let client = SpyPluginUpdatesOctoPrintClient(printerManager: printerManager, appConfiguration: configuration)
        defer {
            client.pendingResponses.removeAll()
            configuration.remove(appConfigurationDelegate: client)
        }
        client.holdResponses = holdInitialResponse
        client.stubbedResult = [
            "status": "updateAvailable",
            "information": ["bedvisualizer": [
                "displayName": "Bed Visualizer",
                "information": ["remote": ["name": "1.1.5"]],
                "updateAvailable": true
            ]]
        ] as NSDictionary

        let hintKeys = ["PANEL_REMINDERS_SHOWN_3_2", "PANEL_TOOLTIP_SWIPE_PRINTERS"]
        let previousHints = hintKeys.map { UserDefaults.standard.object(forKey: $0) }
        hintKeys.forEach { UserDefaults.standard.set(true, forKey: $0) }
        defer {
            for (key, value) in zip(hintKeys, previousHints) {
                UserDefaults.standard.set(value, forKey: key)
            }
        }

        let storyboard = UIStoryboard(name: "Main", bundle: Bundle(for: PanelViewController.self))
        let tabs = try XCTUnwrap(storyboard.instantiateInitialViewController() as? UITabBarController)
        let navigation = try XCTUnwrap(tabs.viewControllers?.first as? UINavigationController)
        let panel = try XCTUnwrap(navigation.viewControllers.first as? PanelViewController)
        panel.printerManager = printerManager
        panel.octoprintClient = client
        panel.appConfiguration = configuration
        let cloudKit = CloudKitPrinterManager(printerManager: printerManager)
        let watch = WatchSessionManager(printerManager: printerManager, cloudKitPrinterManager: cloudKit, octoprintClient: client)
        panel.defaultPrinterManager = DefaultPrinterManager(printerManager: printerManager, octoprintClient: client, watchSessionManager: watch)
        panel.pluginUpdatesManager = PluginUpdatesManager(printerManager: printerManager, octoprintClient: client, appConfiguration: configuration)

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previousWindow = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = tabs
        window.makeKeyAndVisible()
        defer {
            tabs.dismiss(animated: false)
            window.isHidden = true
            previousWindow?.makeKey()
        }

        try test(panel, navigation, tabs, client)
    }

    private func swipeToCheckForUpdates(on panel: PanelViewController) throws {
        let swipe = try XCTUnwrap(panel.swipeDownGestureRecognizer)
        panel.perform(NSSelectorFromString("navigationBarSwipedDown:"), with: swipe)
    }

    private func waitForUpdates(on panel: PanelViewController, navigation: UINavigationController, tabs: UITabBarController) throws -> PluginUpdatesViewController {
        func presentedUpdates() -> PluginUpdatesViewController? {
            (panel.presentedViewController ?? navigation.presentedViewController ?? tabs.presentedViewController) as? PluginUpdatesViewController
        }
        waitUntil {
            guard let updates = presentedUpdates() else { return false }
            return updates.viewIfLoaded?.window != nil && !updates.isBeingPresented
        }
        return try XCTUnwrap(presentedUpdates())
    }

    private func waitUntil(_ condition: @escaping () -> Bool) {
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
        wait(for: [ready], timeout: 5)
    }

    private func drainMainQueue() {
        let drained = expectation(description: "queued popover presentations")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 2)
    }

    private func fetchPluginsUpdateNextCheck(id: NSManagedObjectID) throws -> Date? {
        let context = printerManager.newPrivateContext(writer: "test.fetchPluginsUpdateNextCheck")
        var result: Date?
        var caughtError: Error?
        context.performAndWait {
            do {
                let printer = try context.existingObject(with: id) as! Printer
                result = printer.pluginsUpdateNextCheck
            } catch {
                caughtError = error
            }
        }
        if let caughtError { throw caughtError }
        return result
    }
}
