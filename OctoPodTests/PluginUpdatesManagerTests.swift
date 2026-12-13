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
            let footer = try XCTUnwrap(updates.footer as? UIStackView)
            let remindLater = try XCTUnwrap(footer.arrangedSubviews.last as? UIButton)
            remindLater.sendActions(for: .touchUpInside)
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

    func testPrinterPickerFitsBothPrintersAndKeepsItsActions() throws {
        let activeID = try insertPrinter(defaultPrinter: true, hostname: "http://ender.local")
        let alternateID = try insertPrinter(defaultPrinter: false, hostname: "http://mbp.local:5150")
        let active = try XCTUnwrap(persistentContainer.viewContext.existingObject(with: activeID) as? Printer)
        let alternate = try XCTUnwrap(persistentContainer.viewContext.existingObject(with: alternateID) as? Printer)
        active.name = "Ender 3"
        alternate.name = "MBP 16"
        active.pluginsUpdateNextCheck = Date.distantFuture
        alternate.pluginsUpdateNextCheck = Date.distantFuture
        try persistentContainer.viewContext.save()

        try withUpdatePanel { panel, navigation, tabs, client in
            func openPicker() throws -> SelectDefaultPrinterViewController {
                panel.performSegue(withIdentifier: "select_camera_popover", sender: panel.printerSelectButton)
                let picker = try XCTUnwrap(
                    (panel.presentedViewController ?? navigation.presentedViewController ?? tabs.presentedViewController)
                    as? SelectDefaultPrinterViewController
                )
                waitUntil { picker.viewIfLoaded?.window != nil && !picker.isBeingPresented }
                picker.view.layoutIfNeeded()
                return picker
            }

            waitUntil { panel.printerSelectButton?.isEnabled == true }
            let picker = try openPicker()
            let rows = picker.content.arrangedSubviews.compactMap { $0 as? UIButton }
            XCTAssertEqual(Set(rows.compactMap(\.accessibilityLabel)), Set(["Ender 3", "MBP 16"]))
            let selected = try XCTUnwrap(rows.first(where: { $0.accessibilityTraits.contains(.selected) }))
            XCTAssertEqual(selected.accessibilityLabel, "Ender 3")
            XCTAssertEqual(selected.accessibilityValue, active.hostname)
            XCTAssertEqual(rows.filter { $0.accessibilityTraits.contains(.selected) }.count, 1)
            for row in rows {
                XCTAssertGreaterThanOrEqual(row.bounds.height, 44)
            }
            let dashboard = try XCTUnwrap(picker.footer as? UIButton)
            XCTAssertGreaterThanOrEqual(dashboard.bounds.height, 44)
            XCTAssertLessThan(dashboard.frame.minY - picker.content.convert(picker.content.bounds, to: picker.view).maxY, 24)

            if #available(iOS 17, *) {
                for category: UIContentSizeCategory in [.extraExtraExtraLarge, .accessibilityMedium] {
                    picker.traitOverrides.preferredContentSizeCategory = category
                    picker.updateTraitsIfNeeded()
                    picker.view.layoutIfNeeded()
                    for row in rows {
                        let content = try XCTUnwrap(row.subviews.compactMap { $0 as? UIStackView }.last)
                        let labels = try XCTUnwrap(content.arrangedSubviews.first as? UIStackView)
                        for label in labels.arrangedSubviews.compactMap({ $0 as? UILabel }) {
                            let fitting = label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude))
                            XCTAssertGreaterThanOrEqual(label.bounds.height + 0.5, fitting.height)
                        }
                    }
                    XCTAssertGreaterThanOrEqual(dashboard.bounds.height, 44)
                    XCTAssertTrue(picker.view.bounds.contains(dashboard.convert(dashboard.bounds, to: picker.view)))
                }
            }

            dashboard.sendActions(for: .touchUpInside)
            waitUntil {
                navigation.topViewController is PrintersDashboardViewController && navigation.transitionCoordinator == nil
            }
            XCTAssertEqual(printerManager.getDefaultPrinter()?.objectID, activeID)
            navigation.popViewController(animated: false)
            waitUntil { navigation.visibleViewController === panel && panel.swipeDownGestureRecognizer != nil }

            let reopened = try openPicker()
            let other = try XCTUnwrap(reopened.content.arrangedSubviews.compactMap { $0 as? UIButton }.first {
                $0.accessibilityLabel == "MBP 16"
            })
            other.sendActions(for: .primaryActionTriggered)
            waitUntil { reopened.presentingViewController == nil }
            XCTAssertEqual(printerManager.getDefaultPrinter()?.objectID, alternateID)
            XCTAssertEqual(client.checkPluginUpdatesCallCount, 0)
        }
    }

    func testPrinterPickerShowsTwoPrintersAndDashboardWithoutScrollingInLandscape() throws {
        let activeID = try insertPrinter(defaultPrinter: true, hostname: "http://ender.example.invalid")
        let alternateID = try insertPrinter(defaultPrinter: false, hostname: "http://192.0.2.10:5150")
        let active = try XCTUnwrap(persistentContainer.viewContext.existingObject(with: activeID) as? Printer)
        let alternate = try XCTUnwrap(persistentContainer.viewContext.existingObject(with: alternateID) as? Printer)
        active.name = "Ender 3"
        alternate.name = "MBP 16"
        active.pluginsUpdateNextCheck = Date.distantFuture
        alternate.pluginsUpdateNextCheck = Date.distantFuture
        try persistentContainer.viewContext.save()

        try withUpdatePanel { panel, navigation, tabs, _ in
            waitUntil { panel.viewIfLoaded?.window != nil && panel.printerSelectButton?.isEnabled == true }
            let window = try XCTUnwrap(panel.view.window)
            let originalFrame = window.frame
            let rotatedScene: Bool
            if #available(iOS 16.0, *), UIDevice.current.userInterfaceIdiom == .phone, let scene = window.windowScene {
                scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeLeft))
                waitUntil { window.bounds.width > window.bounds.height }
                rotatedScene = true
            } else {
                window.frame = CGRect(
                    x: 0, y: 0,
                    width: max(originalFrame.width, originalFrame.height),
                    height: min(originalFrame.width, originalFrame.height)
                )
                rotatedScene = false
            }
            defer {
                if rotatedScene, #available(iOS 16.0, *), let scene = window.windowScene {
                    scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait))
                    waitUntil { window.bounds.height > window.bounds.width }
                } else {
                    window.frame = originalFrame
                    window.layoutIfNeeded()
                }
            }
            window.layoutIfNeeded()
            navigation.navigationBar.layoutIfNeeded()

            panel.performSegue(withIdentifier: "select_camera_popover", sender: panel.printerSelectButton)
            let picker = try XCTUnwrap(
                (panel.presentedViewController ?? navigation.presentedViewController ?? tabs.presentedViewController)
                as? SelectDefaultPrinterViewController
            )
            waitUntil { picker.viewIfLoaded?.window != nil && !picker.isBeingPresented }
            picker.view.layoutIfNeeded()

            let navBarInWindow = navigation.navigationBar.convert(navigation.navigationBar.bounds, to: window)
            let pickerInWindow = picker.view.convert(picker.view.bounds, to: window)
            let popover = try XCTUnwrap(picker.popoverPresentationController)
            XCTAssertEqual(popover.arrowDirection, .up)
            XCTAssertGreaterThanOrEqual(pickerInWindow.minY, navBarInWindow.maxY - 1,
                                        "Landscape popover must stay below the navigation bar")
            XCTAssertLessThan(pickerInWindow.minX, window.bounds.midX,
                              "Landscape popover must stay anchored on the leading side under Printers")

            let rows = picker.content.arrangedSubviews.compactMap { $0 as? UIButton }
            XCTAssertEqual(rows.count, 2)
            for row in rows {
                let rowInScroll = row.convert(row.bounds, to: picker.scrollView)
                XCTAssertTrue(picker.scrollView.bounds.insetBy(dx: -1, dy: -1).contains(rowInScroll),
                              "Both printer rows must be fully visible without scrolling in landscape")
            }
            XCTAssertLessThanOrEqual(picker.scrollView.contentSize.height, picker.scrollView.bounds.height + 1,
                                     "Two-printer picker should fit without scrolling in landscape")

            let dashboard = try XCTUnwrap(picker.footer as? UIButton)
            XCTAssertGreaterThanOrEqual(dashboard.bounds.height, 44)
            XCTAssertTrue(picker.view.bounds.contains(dashboard.convert(dashboard.bounds, to: picker.view)))
        }
    }

    func testPanelGuidanceUsesResizingAnchorsAndRecordsInteractiveReminderDismissal() throws {
        try withUpdatePanel { panel, navigation, tabs, _ in
            waitUntil { panel.viewIfLoaded?.window != nil && panel.transitionCoordinator == nil }
            func presented() -> UIViewController? {
                panel.presentedViewController ?? navigation.presentedViewController ?? tabs.presentedViewController
            }

            let reminderKey = "PANEL_REMINDERS_SHOWN_3_2"
            UserDefaults.standard.set(false, forKey: reminderKey)
            panel.performSegue(withIdentifier: "show_reminders", sender: nil)
            let reminder = try XCTUnwrap(presented() as? RemindersViewController)
            waitUntil { !reminder.isBeingPresented }
            let reminderPopover = try XCTUnwrap(reminder.popoverPresentationController)
            XCTAssertTrue(reminderPopover.sourceView === panel.view)
            XCTAssertEqual(reminderPopover.sourceRect.midX, panel.view.bounds.midX)
            XCTAssertEqual(reminderPopover.sourceRect.midY, panel.view.bounds.midY)
            var sourceRect = CGRect.zero
            var sourceView = UIView()
            panel.popoverPresentationController(reminderPopover, willRepositionPopoverTo: &sourceRect, in: &sourceView)
            XCTAssertTrue(sourceView === panel.view)
            XCTAssertEqual(sourceRect, reminderPopover.sourceRect)
            XCTAssertFalse(UserDefaults.standard.bool(forKey: reminderKey))
            panel.presentationControllerDidDismiss(reminderPopover)
            XCTAssertTrue(UserDefaults.standard.bool(forKey: reminderKey))
            reminder.dismiss(animated: false)
            waitUntil { presented() == nil }

            panel.performSegue(withIdentifier: "swipe_printers_tooltip", sender: nil)
            let tip = try XCTUnwrap(presented() as? PanelTipViewController)
            let tipPopover = try XCTUnwrap(tip.popoverPresentationController)
            XCTAssertTrue(tipPopover.sourceView === navigation.navigationBar)
            XCTAssertEqual(tipPopover.permittedArrowDirections, .up)
            panel.popoverPresentationController(tipPopover, willRepositionPopoverTo: &sourceRect, in: &sourceView)
            XCTAssertTrue(sourceView === navigation.navigationBar)
            XCTAssertEqual(sourceRect.midY, navigation.navigationBar.bounds.maxY - 0.5)
        }
    }

    func testLongPrinterListStaysBelowNavigationBarAndTruncatesLongURLs() throws {
        let printers: [(String, String, Bool)] = [
            ("Printer 1", "https://printer-one.example.invalid:5577", false),
            ("Local Printer", "http://printer-local.example.invalid", false),
            ("Workshop MK3", "https://workshop-mk3.example.invalid:5567", false),
            ("Lab Pi", "http://lab-pi.example.invalid", false),
            ("Virtual Printer", "http://192.0.2.10:5150", true),
            ("Tunnel Printer A", "https://0123456789abcdef.tunnels.example.invalid", false),
            ("Tunnel Printer B", "https://app-example-0123456789abcdef0123456789abcdef.example.invalid", false),
        ] + (8...20).map { index in
            ("Bench Printer \(index)", "https://bench-\(index).example.invalid", false)
        }
        for (name, hostname, isDefault) in printers {
            let id = try insertPrinter(defaultPrinter: isDefault, hostname: hostname)
            let printer = try XCTUnwrap(persistentContainer.viewContext.object(with: id) as? Printer)
            printer.name = name
            printer.pluginsUpdateNextCheck = Date.distantFuture
        }
        try persistentContainer.viewContext.save()

        try withUpdatePanel { panel, navigation, tabs, _ in
            waitUntil { panel.printerSelectButton?.isEnabled == true }
            panel.performSegue(withIdentifier: "select_camera_popover", sender: panel.printerSelectButton)
            let picker = try XCTUnwrap(
                (panel.presentedViewController ?? navigation.presentedViewController ?? tabs.presentedViewController)
                as? SelectDefaultPrinterViewController
            )
            waitUntil { picker.viewIfLoaded?.window != nil && !picker.isBeingPresented }
            picker.view.layoutIfNeeded()

            let window = try XCTUnwrap(picker.view.window)
            let navBarInWindow = navigation.navigationBar.convert(navigation.navigationBar.bounds, to: window)
            let pickerInWindow = picker.view.convert(picker.view.bounds, to: window)
            let popover = try XCTUnwrap(picker.popoverPresentationController)
            XCTAssertEqual(popover.arrowDirection, .up)
            XCTAssertGreaterThanOrEqual(pickerInWindow.minY, navBarInWindow.maxY - 1,
                                        "Long printer popover must stay below the navigation bar")

            // Verify dynamic anchor tracks localized title widths and respects horizontal safe-area insets.
            let bar = navigation.navigationBar
            let originalTitle = panel.printerSelectButton.title
            defer {
                panel.printerSelectButton.title = originalTitle
                bar.layoutIfNeeded()
            }
            panel.printerSelectButton.title = "打印机"
            bar.layoutIfNeeded()
            let shortAnchor = panel.printerSelectPopoverAnchorRect(in: bar)
            panel.printerSelectButton.title = "Spausdintuvai"
            bar.layoutIfNeeded()
            let longAnchor = panel.printerSelectPopoverAnchorRect(in: bar)
            XCTAssertGreaterThan(longAnchor.midX, shortAnchor.midX,
                                 "Anchor X should shift with longer localized button titles")
            XCTAssertGreaterThanOrEqual(shortAnchor.midX, bar.safeAreaLayoutGuide.layoutFrame.minX)

            XCTAssertGreaterThan(picker.scrollView.contentSize.height, picker.scrollView.bounds.height,
                                 "20-printer popover should scroll cleanly inside its capped height on both iPhone and iPad")

            let dashboard = try XCTUnwrap(picker.footer as? UIButton)
            XCTAssertGreaterThanOrEqual(dashboard.bounds.height, 44)
            XCTAssertTrue(picker.view.bounds.contains(dashboard.convert(dashboard.bounds, to: picker.view)))

            let rows = picker.content.arrangedSubviews.compactMap { $0 as? UIButton }
            XCTAssertEqual(rows.count, printers.count)
            for row in rows {
                let container = try XCTUnwrap(row.subviews.compactMap { $0 as? UIStackView }.last)
                let labels = try XCTUnwrap(container.arrangedSubviews.first as? UIStackView)
                let address = try XCTUnwrap(labels.arrangedSubviews.last as? UILabel)
                XCTAssertEqual(address.numberOfLines, 1)
                XCTAssertEqual(address.lineBreakMode, .byTruncatingMiddle)
                XCTAssertLessThanOrEqual(address.bounds.height, address.font.lineHeight * 1.35)
            }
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
