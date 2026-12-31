import CoreData
import UIKit
import XCTest
@testable import OctoPod

final class PrinterSubpanelTests: PrinterManagerTestCase {
    private let storyboard = UIStoryboard(name: "Main", bundle: Bundle(for: PanelViewController.self))
    private let commonPages: Set<String> = [
        "PrinterSubpanelViewController", "TempHistoryViewController", "CustomControlsViewController",
        "SystemCommandsViewController"
    ]
    private let pluginPages: Set<String> = [
        "PSUControlViewController", "CancelObjectViewController", "OctorelayViewController",
        "Palette2ViewController", "EnclosureViewController", "FilamentManagerViewController",
        "SpoolManagerViewController", Plugins.TP_LINK_SMARTPLUG, Plugins.WEMO_SWITCH,
        Plugins.DOMOTICZ, Plugins.TASMOTA
    ]

    func testAllPrinterAndPluginSubpanelsOpenInPortraitAndLandscape() throws {
        let id = try insertPrinter(defaultPrinter: true, hostname: "http://fixture.local")
        let printer = try XCTUnwrap(printerManager.getDefaultPrinter())
        printer.octopodPluginInstalled = true
        printer.psuControlInstalled = true
        printer.cancelObjectInstalled = true
        printer.octorelayInstalled = true
        printer.palette2Installed = true
        printer.filamentManagerInstalled = true
        printer.spoolManagerInstalled = true
        printer.setTPLinkSmartplugs(plugs: [.init(ip: "plug.test", label: "TP-Link case fan")])
        printer.setWemoPlugs(plugs: [.init(ip: "wemo.test", label: "Wemo case fan")])
        printer.setDomoticzPlugs(plugs: [.init(ip: "domoticz.test", label: "Domoticz case fan", idx: "1")])
        printer.setTasmotaPlugs(plugs: [.init(ip: "tasmota.test", label: "Tasmota case fan", idx: "1")])
        for (index, kind) in ["regular", "pwm", "temp_hum_control"].enumerated() {
            let output = NSEntityDescription.insertNewObject(forEntityName: "EnclosureOutput", into: persistentContainer.viewContext) as! EnclosureOutput
            output.type = kind
            output.index_id = Int16(index)
            output.label = kind
            output.printer = printer
        }
        try persistentContainer.viewContext.save()

        let configuration = AppConfiguration()
        let fixture = SubpanelFixture(printerManager: printerManager, appConfiguration: configuration)
        defer { configuration.remove(appConfigurationDelegate: fixture) }
        fixture.tempHistory.addTemp(temp: .init(tempTime: Int(Date().timeIntervalSince1970), bedTempActual: 48, tool0TempActual: 205))

        for geometry in [CGSize(width: 375, height: 667), CGSize(width: 667, height: 375)] {
            let subpanels = try XCTUnwrap(storyboard.instantiateViewController(withIdentifier: "SubpanelsViewController") as? SubpanelsViewController)
            subpanels.printerManager = printerManager
            subpanels.octoprintClient = fixture
            if geometry.width > geometry.height {
                subpanels.additionalSafeAreaInsets = .init(top: 0, left: 47, bottom: 0, right: 31)
            }
            subpanels.loadViewIfNeeded()
            defer { fixture.remove(octoPrintSettingsDelegate: subpanels) }
            let pager = try XCTUnwrap(subpanels.children.compactMap { $0 as? UIPageViewController }.first)
            let firstPage = try XCTUnwrap(pager.viewControllers?.first)
            var pages = [firstPage]
            for _ in 1..<subpanels.pageControl.numberOfPages {
                pages.append(try XCTUnwrap(subpanels.pageViewController(pager, viewControllerAfter: try XCTUnwrap(pages.last))))
            }
            XCTAssertEqual(Set(pages.map(pageName)), commonPages.union(pluginPages))
            XCTAssertEqual(pages.count, commonPages.count + pluginPages.count)
            XCTAssertTrue(subpanels.pageViewController(pager, viewControllerBefore: firstPage) === pages.last)
            XCTAssertTrue(subpanels.pageViewController(pager, viewControllerAfter: try XCTUnwrap(pages.last)) === firstPage)
            for page in pages { inject(fixture, into: page) }

            let window = UIWindow(frame: CGRect(origin: .zero, size: geometry))
            window.rootViewController = subpanels
            window.makeKeyAndVisible()
            defer { dismissTestWindow(window) }
            for (index, page) in pages.enumerated() {
                subpanels.pageControl.currentPage = index
                subpanels.pageControl.sendActions(for: .valueChanged)
                XCTAssertTrue(pager.viewControllers?.first === page, pageName(page))
                XCTAssertTrue(subpanels.currentSubpanelViewController() as? UIViewController === page)
                waitForMainQueue()
                window.layoutIfNeeded()
                page.view.layoutIfNeeded()
                waitUntil { page.view.bounds.width > 1 && page.view.bounds.height > 1 }
                XCTAssertGreaterThan(page.view.bounds.width, 1, pageName(page))
                XCTAssertGreaterThan(page.view.bounds.height, 1, pageName(page))
                try verifyPage(page, printerID: id)
                try verifyCardLayout(of: page, context: pageName(page))
                if #available(iOS 17, *) {
                    try verifyDynamicTypeLayout(of: page)
                }
                if let controls = page as? CustomControlsViewController {
                    fixture.hasCustomControls = false
                    controls.refreshControls(try XCTUnwrap(controls.refreshControl))
                    waitUntil { controls.tableView.tableFooterView != nil }
                    if #available(iOS 17, *) {
                        for size in [UIContentSizeCategory.large, .accessibilityLarge] {
                            controls.traitOverrides.preferredContentSizeCategory = size
                            controls.updateTraitsIfNeeded()
                            try verifyCustomControlsHelp(controls)
                        }
                        controls.traitOverrides.remove(UITraitPreferredContentSizeCategory.self)
                    } else {
                        try verifyCustomControlsHelp(controls)
                    }
                    fixture.hasCustomControls = true
                }
            }
        }
    }

    func testNotifyAtLayerOpensFromThePrintingPanelAndSendsAddAndDelete() throws {
        let printerID = try insertPrinter(defaultPrinter: true, hostname: "http://fixture.local")
        let printer = try XCTUnwrap(printerManager.getDefaultPrinter())
        printer.octopodPluginInstalled = true
        try persistentContainer.viewContext.save()

        let configuration = AppConfiguration()
        let client = LayerNotificationFixture(printerManager: printerManager, appConfiguration: configuration)
        client.existingLayers.append("18")
        client.holdLayerList = true
        defer {
            client.disconnectFromServer()
            configuration.remove(appConfigurationDelegate: client)
        }

        let remindersKey = "PANEL_REMINDERS_SHOWN_3_2"
        let previous = UserDefaults.standard.object(forKey: remindersKey)
        UserDefaults.standard.set(true, forKey: remindersKey)
        defer { UserDefaults.standard.set(previous, forKey: remindersKey) }

        let tabs = try XCTUnwrap(storyboard.instantiateInitialViewController() as? UITabBarController)
        let navigation = try XCTUnwrap(tabs.viewControllers?.first as? UINavigationController)
        let panel = try XCTUnwrap(navigation.viewControllers.first as? PanelViewController)
        panel.printerManager = printerManager
        panel.octoprintClient = client
        panel.appConfiguration = configuration
        panel.pluginUpdatesManager = PluginUpdatesManager(printerManager: printerManager, octoprintClient: client, appConfiguration: configuration)

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previousWindow = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = tabs
        window.makeKeyAndVisible()
        defer {
            dismissTestWindow(window)
            previousWindow?.makeKey()
        }
        panel.loadViewIfNeeded()
        let subpanels = try XCTUnwrap(panel.subpanelsViewController)
        subpanels.loadViewIfNeeded()
        if #available(iOS 26.0, *) {
            window.layoutIfNeeded()
            let control = try XCTUnwrap(subpanels.pageControl)
            let viewport = try XCTUnwrap(panel.subpanelsView)
            let original = try XCTUnwrap(tabs.view.constraints.first {
                $0.firstItem === viewport && $0.secondItem === tabs.contentLayoutGuide
            })
            // UIKit can remove the shared constraint when the Panel leaves the tab hierarchy.
            tabs.selectedIndex = 4
            original.isActive = false
            tabs.selectedIndex = 0
            window.layoutIfNeeded()
            XCTAssertTrue(tabs.view.constraints.contains {
                $0.isActive && $0.firstItem === viewport && $0.secondItem === tabs.contentLayoutGuide
            })
            let controlFrame = control.convert(control.bounds, to: tabs.view)
            let viewportFrame = viewport.convert(viewport.bounds, to: tabs.view)
            XCTAssertLessThanOrEqual(controlFrame.maxY, viewportFrame.maxY + 0.5)
            XCTAssertLessThanOrEqual(viewportFrame.maxY, tabs.contentLayoutGuide.layoutFrame.maxY - 4.5)
        }
        let main = try XCTUnwrap(subpanels.currentSubpanelViewController() as? PrinterSubpanelViewController)
        main.printerManager = printerManager
        main.octoprintClient = client
        main.loadViewIfNeeded()
        waitUntil { !main.layerNotificationsButton.isEnabled }

        let printerURL = printerID.uriRepresentation().absoluteString
        let printing = CurrentStateEvent(printerURL: printerURL)
        printing.printing = true
        printing.paused = false
        printing.pausing = false
        main.currentStateUpdated(event: printing)
        waitUntil { main.layerNotificationsButton.isEnabled }
        XCTAssertTrue(main.layerNotificationsButton.isEnabled)

        let idle = CurrentStateEvent(printerURL: printerURL)
        idle.printing = false
        idle.paused = false
        idle.pausing = false
        main.currentStateUpdated(event: idle)
        waitUntil { !main.layerNotificationsButton.isEnabled }
        XCTAssertFalse(main.layerNotificationsButton.isEnabled)

        main.pluginMessage(plugin: Plugins.DISPLAY_LAYER_PROGRESS, data: [
            "currentLayer": "3", "totalLayer": "50", "currentHeightFormatted": "0.6", "totalHeightFormatted": "10"
        ])
        let printingAgain = CurrentStateEvent(printerURL: printerURL)
        printingAgain.printing = true
        printingAgain.paused = false
        printingAgain.pausing = false
        main.currentStateUpdated(event: printingAgain)
        waitUntil { main.layerNotificationsButton.isEnabled && main.layerLabel.text == "3 / 50" }
        XCTAssertTrue(main.layerNotificationsButton.isEnabled)
        XCTAssertEqual(main.layerLabel.text, "3 / 50")
        main.layerNotificationsButton.sendActions(for: .touchUpInside)

        func presented() -> LayerNotificationsViewController? {
            (main.presentedViewController ?? panel.presentedViewController
                ?? navigation.presentedViewController ?? tabs.presentedViewController) as? LayerNotificationsViewController
        }
        waitUntil { presented() != nil && client.pendingLayerList != nil }
        let notification = try XCTUnwrap(presented())
        let done = try XCTUnwrap(notification.footer as? UIButton)
        notification.addLayerTextField.text = "18"
        notification.addLayerTextField.sendActions(for: .editingChanged)
        XCTAssertFalse(notification.addLayerButton.isEnabled)
        notification.addLayerButton.sendActions(for: .touchUpInside)
        XCTAssertTrue(client.commands.isEmpty)
        XCTAssertTrue(done.isEnabled)
        let finishLoading = try XCTUnwrap(client.pendingLayerList)
        client.pendingLayerList = nil
        client.holdLayerList = false
        finishLoading()
        waitUntil { notification.layers == ["3", "18", "18", "27"] }
        XCTAssertTrue(notification.popoverPresentationController?.sourceView === main.layerNotificationsButton)
        notification.view.layoutIfNeeded()
        for control in [notification.addLayerTextField as UIView, notification.addLayerButton as UIView] {
            let frame = control.convert(control.bounds, to: notification.scrollView)
            XCTAssertGreaterThanOrEqual(frame.width, 44)
            XCTAssertGreaterThanOrEqual(frame.height, 44)
            XCTAssertTrue(notification.scrollView.bounds.insetBy(dx: -1, dy: -1).contains(frame))
        }
        XCTAssertFalse(notification.addLayerButton.isEnabled)
        notification.addLayerTextField.text = "garbage"
        notification.addLayerTextField.sendActions(for: .editingChanged)
        XCTAssertFalse(notification.addLayerButton.isEnabled)
        notification.addLayerTextField.text = "018"
        notification.addLayerTextField.sendActions(for: .editingChanged)
        XCTAssertFalse(notification.addLayerButton.isEnabled)
        notification.addLayerButton.sendActions(for: .touchUpInside)
        XCTAssertTrue(client.commands.isEmpty)

        client.holdLayerChanges = true
        notification.addLayerTextField.text = "009"
        notification.addLayerTextField.sendActions(for: .editingChanged)
        XCTAssertTrue(notification.addLayerButton.isEnabled)
        notification.addLayerButton.sendActions(for: .touchUpInside)
        XCTAssertTrue(done.isEnabled)
        XCTAssertFalse(notification.isModalInPresentation)
        XCTAssertEqual(notification.layers, ["3", "9", "18", "18", "27"])

        notification.addLayerTextField.text = "12"
        notification.addLayerTextField.sendActions(for: .editingChanged)
        XCTAssertTrue(notification.addLayerButton.isEnabled)
        notification.addLayerTextField.text = "9"
        notification.addLayerTextField.sendActions(for: .editingChanged)
        notification.addLayerButton.sendActions(for: .touchUpInside)
        XCTAssertFalse(notification.addLayerButton.isEnabled)
        XCTAssertEqual(client.commands.count, 1)
        XCTAssertEqual(client.commands.first?.layer, "9")
        XCTAssertEqual(client.commands.first?.add, true)

        let finish = try XCTUnwrap(client.pendingLayerChange)
        client.pendingLayerChange = nil
        client.holdLayerChanges = false
        finish()
        XCTAssertEqual(notification.layers, ["3", "9", "18", "18", "27"])
        XCTAssertFalse(notification.addLayerButton.isEnabled)

        notification.tableView(notification.tableView, commit: .delete, forRowAt: IndexPath(row: 2, section: 0))
        XCTAssertEqual(notification.layers, ["3", "9", "18", "27"])
        XCTAssertEqual(client.existingLayers.filter { $0 == "18" }.count, 1)
        notification.tableView(notification.tableView, commit: .delete, forRowAt: IndexPath(row: 2, section: 0))
        XCTAssertEqual(notification.layers, ["3", "9", "27"])
        XCTAssertFalse(client.existingLayers.contains("18"))
        XCTAssertEqual(client.commands.last?.layer, "18")
        XCTAssertEqual(client.commands.last?.add, false)

        done.sendActions(for: .touchUpInside)
        waitUntil { notification.presentingViewController == nil }
    }

    func testBackgroundPrinterSelectedChangedAddsPluginPanelsOnMainThread() throws {
        _ = try insertPrinter(defaultPrinter: true, hostname: "http://fixture.local")
        let configuration = AppConfiguration()
        let fixture = SubpanelFixture(printerManager: printerManager, appConfiguration: configuration)
        defer { configuration.remove(appConfigurationDelegate: fixture) }

        let subpanels = try XCTUnwrap(storyboard.instantiateViewController(withIdentifier: "SubpanelsViewController") as? SubpanelsViewController)
        subpanels.printerManager = printerManager
        subpanels.octoprintClient = fixture
        subpanels.loadViewIfNeeded()
        defer { fixture.remove(octoPrintSettingsDelegate: subpanels) }

        XCTAssertFalse(subpanelPages(subpanels).contains("PSUControlViewController"))

        let printer = try XCTUnwrap(printerManager.getDefaultPrinter())
        printer.psuControlInstalled = true
        try persistentContainer.viewContext.save()

        DispatchQueue.global(qos: .userInitiated).async {
            subpanels.printerSelectedChanged()
        }

        waitUntil { self.subpanelPages(subpanels).contains("PSUControlViewController") }
        XCTAssertTrue(subpanelPages(subpanels).contains("PSUControlViewController"))
    }

    func testConcurrentPrinterRefreshAndPluginAvailabilityDoesNotRace() throws {
        let printerID = try insertPrinter(defaultPrinter: true, hostname: "http://fixture.local")
        let printer = try XCTUnwrap(persistentContainer.viewContext.existingObject(with: printerID) as? Printer)
        printer.psuControlInstalled = true
        try persistentContainer.viewContext.save()

        let configuration = AppConfiguration()
        let fixture = SubpanelFixture(printerManager: printerManager, appConfiguration: configuration)
        defer { configuration.remove(appConfigurationDelegate: fixture) }
        let refreshPrinterManager = SubpanelRefreshPrinterManager(
            managedObjectContext: persistentContainer.viewContext,
            persistentContainer: persistentContainer
        )

        let subpanels = try XCTUnwrap(storyboard.instantiateViewController(withIdentifier: "SubpanelsViewController") as? SubpanelsViewController)
        subpanels.printerManager = refreshPrinterManager
        subpanels.octoprintClient = fixture
        subpanels.loadViewIfNeeded()
        defer { fixture.remove(octoPrintSettingsDelegate: subpanels) }

        let finished = expectation(description: "concurrent subpanel refresh finished")
        finished.expectedFulfillmentCount = 2
        let refreshesPerWorker = 200
        DispatchQueue.global(qos: .userInitiated).async {
            for index in 0..<refreshesPerWorker {
                subpanels.printerSelectedChanged()
                subpanels.psuControlAvailabilityChanged(installed: index.isMultiple(of: 2))
            }
            finished.fulfill()
        }
        DispatchQueue.global(qos: .userInitiated).async {
            for index in 0..<refreshesPerWorker {
                subpanels.psuControlAvailabilityChanged(installed: !index.isMultiple(of: 2))
                subpanels.printerSelectedChanged()
            }
            finished.fulfill()
        }

        guard XCTWaiter.wait(for: [finished], timeout: 10) == .completed else {
            XCTFail("Subpanel refresh workers did not finish scheduling updates")
            return
        }

        let applied = expectation(description: "all queued subpanel updates applied")
        let refreshCount = refreshPrinterManager.afterQueuedRefreshes { applied.fulfill() }
        XCTAssertEqual(refreshCount, 2 * refreshesPerWorker)
        wait(for: [applied], timeout: 5)

        let pages = subpanelPages(subpanels)
        XCTAssertEqual(pages.count, subpanels.pageControl.numberOfPages)
        XCTAssertEqual(pages.count, Set(pages).count)
        XCTAssertEqual(Set(pages).subtracting(["PSUControlViewController"]), commonPages)
    }

    func testBackgroundCameraOrientationCallbackUpdatesCameraOnMainThread() throws {
        let camera = CameraOrientationProbe()
        let finished = expectation(description: "camera orientation applied")
        camera.orientationApplied = { finished.fulfill() }

        DispatchQueue.global(qos: .userInitiated).async {
            camera.cameraOrientationChanged(newOrientation: .left)
        }

        guard XCTWaiter.wait(for: [finished], timeout: 5) == .completed else {
            XCTFail("camera orientation callback timed out")
            return
        }
        XCTAssertEqual(camera.appliedOrientation, .left)
        XCTAssertEqual(camera.appliedOnMainThread, true)
    }

    func testBackgroundPSUStatusCallbackUpdatesPowerStateOnMainThread() throws {
        _ = try insertPrinter(defaultPrinter: true, hostname: "http://fixture.local")
        let configuration = AppConfiguration()
        let fixture = SubpanelFixture(printerManager: printerManager, appConfiguration: configuration)
        fixture.callbackOnBackgroundQueue = true
        defer { configuration.remove(appConfigurationDelegate: fixture) }

        let power = try XCTUnwrap(storyboard.instantiateViewController(withIdentifier: "PSUControlViewController") as? PSUControlViewController)
        power.octoprintClient = fixture
        power.loadViewIfNeeded()
        power.viewWillAppear(false)
        defer { power.viewWillDisappear(false) }

        waitUntil { power.isPSUOn }
        XCTAssertTrue(power.isPSUOn)
        XCTAssertEqual(power.lastStatusUpdateWasOnMainThread, true)
        XCTAssertEqual(power.controlPowerLabel.text, NSLocalizedString("Turn Off", comment: ""))
    }

    func testConcurrentTempHistoryReadsAndWritesDoNotRace() {
        let printerHistory = TempHistory()
        let socHistory = SoCTempHistory()
        let finished = expectation(description: "temperature history mutation finished")
        finished.expectedFulfillmentCount = 3

        DispatchQueue.global(qos: .userInitiated).async {
            for index in 0..<1_000 {
                var temp = TempHistory.Temp()
                temp.tempTime = index
                temp.bedTempActual = Double(index)
                printerHistory.addTemp(temp: temp)
                if index.isMultiple(of: 50) {
                    printerHistory.clear()
                }
            }
            finished.fulfill()
        }
        DispatchQueue.global(qos: .userInitiated).async {
            for index in 0..<1_000 {
                var temp = SoCTempHistory.Temp()
                temp.tempTime = index
                temp.tempActual = Double(index)
                socHistory.addTemp(temp: temp)
                if index.isMultiple(of: 50) {
                    socHistory.clear()
                }
            }
            finished.fulfill()
        }
        DispatchQueue.global(qos: .userInitiated).async {
            for _ in 0..<1_000 {
                _ = printerHistory.temps.count
                _ = socHistory.temps.count
            }
            finished.fulfill()
        }

        wait(for: [finished], timeout: 5)
    }

    func testPanelButtonsHaveReadableIconsAndExpandedHitTargets() throws {
        let printerID = try insertPrinter(defaultPrinter: true, hostname: "http://fixture.local")
        let configuration = AppConfiguration()
        let fixture = SubpanelFixture(printerManager: printerManager, appConfiguration: configuration)
        defer { configuration.remove(appConfigurationDelegate: fixture) }

        let subpanels = try XCTUnwrap(storyboard.instantiateViewController(withIdentifier: "SubpanelsViewController") as? SubpanelsViewController)
        subpanels.printerManager = printerManager
        subpanels.octoprintClient = fixture
        subpanels.loadViewIfNeeded()
        defer { fixture.remove(octoPrintSettingsDelegate: subpanels) }

        let pager = try XCTUnwrap(subpanels.children.compactMap { $0 as? UIPageViewController }.first)
        for case let scrollView as UIScrollView in pager.view.subviews {
            XCTAssertFalse(scrollView.delaysContentTouches)
        }

        let main = try XCTUnwrap(subpanels.currentSubpanelViewController() as? PrinterSubpanelViewController)
        main.printerManager = printerManager
        main.octoprintClient = fixture
        main.loadViewIfNeeded()

        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        window.rootViewController = subpanels
        window.makeKeyAndVisible()
        defer { dismissTestWindow(window) }

        let state = CurrentStateEvent(printerURL: printerID.uriRepresentation().absoluteString)
        state.closedOrError = false
        state.printing = true
        state.paused = false
        state.pausing = false
        let file = PrintFile()
        file.name = "test.gcode"
        state.printFile = file
        main.currentStateUpdated(event: state)
        main.pluginMessage(plugin: Plugins.DISPLAY_LAYER_PROGRESS, data: [
            "currentLayer": "5", "totalLayer": "20", "currentHeightFormatted": "1.0", "totalHeightFormatted": "4.0"
        ])
        waitUntil { main.pauseButton.isEnabled && main.layerLabel.text == "5 / 20" }
        window.layoutIfNeeded()
        main.tableView.layoutIfNeeded()

        XCTAssertTrue(main.tableView is PrinterSubpanelTableView)
        XCTAssertFalse(main.tableView.delaysContentTouches)
        XCTAssertLessThan(main.tableView(main.tableView, heightForHeaderInSection: 2), 1)

        // Temperature icons should be legible and clearly larger than the old 15pt pencil glyph.
        for (button, label) in [(main.tool0SetTempButton!, main.tool0TitleLabel!), (main.bedSetTempButton!, main.bedTextLabel!)] {
            let imageSize = try XCTUnwrap(button.image(for: .normal)?.size)
            XCTAssertGreaterThanOrEqual(imageSize.width, 18)
            XCTAssertGreaterThanOrEqual(imageSize.height, 18)
            XCTAssertEqual(button.accessibilityLabel, label.text)
        }

        // Off-center taps near Extruder, Bed, and Layer buttons (and on their labels) hit the buttons.
        let pairs: [(UIButton, UILabel, String)] = [
            (main.tool0SetTempButton, main.tool0TitleLabel, "Extruder"),
            (main.bedSetTempButton, main.bedTextLabel, "Bed"),
            (main.layerNotificationsButton, main.layerTextLabel, "Layer")
        ]
        for (button, label, name) in pairs {
            let buttonFrame = button.convert(button.bounds, to: main.tableView)
            let center = CGPoint(x: buttonFrame.midX, y: buttonFrame.midY)
            let buttonRow = try XCTUnwrap(main.tableView.indexPathForRow(at: center))
            for offset in [CGPoint(x: -16, y: 0), CGPoint(x: 16, y: 0), CGPoint(x: 0, y: -16), CGPoint(x: 0, y: 16)] {
                let sample = CGPoint(x: center.x + offset.x, y: center.y + offset.y)
                let insideButtonRow = main.tableView.indexPathForRow(at: sample) == buttonRow
                XCTAssertEqual(main.tableView.hitTest(sample, with: nil) === button, insideButtonRow, "\(name) offset \(offset)")
            }
            let labelCenter = label.convert(CGPoint(x: label.bounds.midX, y: label.bounds.midY), to: main.tableView)
            XCTAssertTrue(main.tableView.hitTest(labelCenter, with: nil) === button, "\(name) label tap")
        }

        let table = try XCTUnwrap(main.tableView)
        let jobControls = IndexPath(row: 1, section: 0)
        let pause = try XCTUnwrap(main.pauseButton)
        XCTAssertTrue(pause.isEnabled)
        let pauseFrame = pause.convert(pause.bounds, to: table)
        let printedRowPoint = CGPoint(x: pauseFrame.midX, y: table.rectForRow(at: jobControls).maxY + 1)
        XCTAssertEqual(table.indexPathForRow(at: printedRowPoint), IndexPath(row: 2, section: 0))
        XCTAssertFalse(table.hitTest(printedRowPoint, with: nil) === pause)

        table.isUserInteractionEnabled = false
        let bed = try XCTUnwrap(main.bedSetTempButton)
        let bedFrame = bed.convert(bed.bounds, to: table)
        XCTAssertNil(table.hitTest(CGPoint(x: bedFrame.midX, y: bedFrame.midY), with: nil))
        table.isUserInteractionEnabled = true

        // Disabled layer button and hidden extruder rows must not intercept touches.
        state.printing = false
        main.currentStateUpdated(event: state)
        waitUntil { !main.layerNotificationsButton.isEnabled }
        let layerCenter = main.layerNotificationsButton.convert(
            CGPoint(x: main.layerNotificationsButton.bounds.midX, y: main.layerNotificationsButton.bounds.midY),
            to: main.tableView
        )
        XCTAssertFalse(main.tableView.hitTest(layerCenter, with: nil) === main.layerNotificationsButton)
        XCTAssertTrue(main.toolRow1.isHidden)
        let hiddenToolCenter = main.tool1SetTempButton.convert(
            CGPoint(x: main.tool1SetTempButton.bounds.midX, y: main.tool1SetTempButton.bounds.midY),
            to: main.tableView
        )
        XCTAssertFalse(main.tableView.hitTest(hiddenToolCenter, with: nil) === main.tool1SetTempButton)

        // Compact camera overlay buttons expand to at least 44×44 pt hit targets.
        let compact = HitTargetButton(frame: CGRect(x: 0, y: 0, width: 24, height: 24))
        XCTAssertTrue(compact.point(inside: CGPoint(x: -10, y: 12), with: nil))
        XCTAssertTrue(compact.point(inside: CGPoint(x: 33.5, y: 12), with: nil))
        XCTAssertTrue(compact.point(inside: CGPoint(x: 12, y: -10), with: nil))
        XCTAssertTrue(compact.point(inside: CGPoint(x: 12, y: 33.5), with: nil))
        XCTAssertFalse(compact.point(inside: CGPoint(x: -12, y: 12), with: nil))
        XCTAssertFalse(compact.point(inside: CGPoint(x: 35, y: 12), with: nil))
    }

    func testDashboardSelectsPrinterAfterExpandingCameraAndReturning() throws {
        let idA = try insertPrinter(defaultPrinter: true, hostname: "http://printer-a.local")
        let idB = try insertPrinter(defaultPrinter: false, hostname: "http://printer-b.local")
        (try persistentContainer.viewContext.existingObject(with: idA) as? Printer)?.name = "Printer A"
        (try persistentContainer.viewContext.existingObject(with: idB) as? Printer)?.name = "Printer B"
        for printer in printerManager.getPrinters() {
            printer.includeInDashboard = true
            printer.hideCamera = false
            printer.streamUrl = "/webcam/?action=stream"
        }
        try persistentContainer.viewContext.save()

        let configuration = AppConfiguration()
        let previousCameraDefault = configuration.dashboardCameraDefault()
        configuration.dashboardCameraDefault(on: true)
        defer { configuration.dashboardCameraDefault(on: previousCameraDefault) }

        let client = SubpanelFixture(printerManager: printerManager, appConfiguration: configuration)
        let cloudKit = CloudKitPrinterManager(printerManager: printerManager)
        let watch = WatchSessionManager(printerManager: printerManager, cloudKitPrinterManager: cloudKit, octoprintClient: client)
        let defaultManager = DefaultPrinterManager(printerManager: printerManager, octoprintClient: client, watchSessionManager: watch)
        defer {
            client.disconnectFromServer()
            configuration.remove(appConfigurationDelegate: client)
        }

        let tabs = try XCTUnwrap(storyboard.instantiateInitialViewController() as? UITabBarController)
        let navigation = try XCTUnwrap(tabs.viewControllers?.first as? UINavigationController)
        let panel = try XCTUnwrap(navigation.viewControllers.first as? PanelViewController)
        panel.printerManager = printerManager
        panel.octoprintClient = client
        panel.appConfiguration = configuration
        panel.defaultPrinterManager = defaultManager
        panel.pluginUpdatesManager = PluginUpdatesManager(printerManager: printerManager, octoprintClient: client, appConfiguration: configuration)

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previousWindow = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        window.rootViewController = tabs
        window.makeKeyAndVisible()
        var dashboardForCleanup: PrintersDashboardViewController?
        defer {
            dismissTestWindow(window)
            Self.stopCameras(in: dashboardForCleanup)
            previousWindow?.makeKey()
        }
        panel.loadViewIfNeeded()
        panel.camerasViewController?.printerManager = printerManager

        panel.performSegue(withIdentifier: "printers_dashboard", sender: nil)
        waitUntil {
            (navigation.topViewController as? PrintersDashboardViewController)?.cameraEmbeddedViewControllers.count == 2
        }
        let dashboard = try XCTUnwrap(navigation.topViewController as? PrintersDashboardViewController)
        dashboardForCleanup = dashboard
        dashboard.view.layoutIfNeeded()
        dashboard.collectionView.layoutIfNeeded()
        XCTAssertTrue(dashboard.panelViewController === panel)
        XCTAssertEqual(dashboard.cameraEmbeddedViewControllers.count, 2)
        if UIDevice.current.userInterfaceIdiom == .phone {
            let portraitSize = dashboard.collectionView(dashboard.collectionView, layout: dashboard.collectionView.collectionViewLayout, sizeForItemAt: IndexPath(item: 0, section: 0))
            XCTAssertEqual(portraitSize.width, dashboard.collectionView.frame.width - 20, accuracy: 1,
                           "Portrait iPhone dashboard camera cells must use full 1-per-row width regardless of physical UIDevice orientation")
        }

        // Expand second camera via the real storyboard segue, rotate to landscape while expanded, then return.
        let cell = try XCTUnwrap(dashboard.collectionView.cellForItem(at: IndexPath(item: 1, section: 0)) as? PrintersCameraGridViewCell)
        dashboard.expandCameraClicked(cell: cell)
        waitUntil {
            navigation.topViewController is PrinterFullScreenCameraViewController
                && dashboard.cameraEmbeddedViewControllers.isEmpty
        }
        XCTAssertTrue(dashboard.cameraEmbeddedViewControllers.isEmpty)

        // Rotate window to landscape while dashboard is offscreen and verify layout invalidation does not trap.
        window.frame = CGRect(x: 0, y: 0, width: 852, height: 393)
        dashboard.collectionView.collectionViewLayout.invalidateLayout()
        dashboard.view.layoutIfNeeded()

        navigation.popViewController(animated: false)
        waitUntil { navigation.topViewController === dashboard && dashboard.cameraEmbeddedViewControllers.count == 2 }
        tabs.view.setNeedsLayout()
        tabs.view.layoutIfNeeded()
        dashboard.view.setNeedsLayout()
        dashboard.view.layoutIfNeeded()

        XCTAssertTrue(dashboard.panelViewController === panel, "Dashboard must retain its weak Panel reference after expanding camera")
        XCTAssertEqual(dashboard.cameraEmbeddedViewControllers.count, 2)
        if #available(iOS 26.0, *) {
            let sortFrame = dashboard.sortByControl.convert(dashboard.sortByControl.bounds, to: tabs.view)
            let sortAlignmentFrame = dashboard.sortByControl.alignmentRect(forFrame: sortFrame)
            XCTAssertLessThanOrEqual(
                sortAlignmentFrame.maxY,
                tabs.contentLayoutGuide.layoutFrame.maxY - 4.5,
                "Dashboard Sort By control must stay above the floating tab bar in landscape"
            )
            let tabBarFrame = tabs.tabBar.convert(tabs.tabBar.bounds, to: tabs.view)
            XCTAssertLessThan(sortFrame.maxY, tabBarFrame.minY, "Dashboard Sort By control must not overlap the floating tab bar")
        }

        // Switch to card mode and select Printer B.
        if dashboard.displayCameras {
            dashboard.toggleCameraOrPanel(dashboard.toggleDisplayButton as Any)
        }
        let targetIndex = try XCTUnwrap(dashboard.printers.firstIndex { $0.printerName == "Printer B" })
        dashboard.collectionView(dashboard.collectionView, didSelectItemAt: IndexPath(item: targetIndex, section: 0))

        waitUntil { navigation.topViewController === panel }
        XCTAssertEqual(printerManager.getDefaultPrinter()?.name, "Printer B")
    }

    func testDashboardUnwindFromFullScreenCameraAfterLandscapeRotationSelectsPrinterDirectlyToPanel() throws {
        let idA = try insertPrinter(defaultPrinter: true, hostname: "http://printer-a.local")
        let idB = try insertPrinter(defaultPrinter: false, hostname: "http://printer-b.local")
        (try persistentContainer.viewContext.existingObject(with: idA) as? Printer)?.name = "Printer A"
        (try persistentContainer.viewContext.existingObject(with: idB) as? Printer)?.name = "Printer B"
        for printer in printerManager.getPrinters() {
            printer.includeInDashboard = true
            printer.hideCamera = false
            printer.streamUrl = "/webcam/?action=stream"
        }
        try persistentContainer.viewContext.save()

        let configuration = AppConfiguration()
        let previousCameraDefault = configuration.dashboardCameraDefault()
        configuration.dashboardCameraDefault(on: true)
        defer { configuration.dashboardCameraDefault(on: previousCameraDefault) }

        let client = SubpanelFixture(printerManager: printerManager, appConfiguration: configuration)
        let cloudKit = CloudKitPrinterManager(printerManager: printerManager)
        let watch = WatchSessionManager(printerManager: printerManager, cloudKitPrinterManager: cloudKit, octoprintClient: client)
        let defaultManager = DefaultPrinterManager(printerManager: printerManager, octoprintClient: client, watchSessionManager: watch)
        defer {
            client.disconnectFromServer()
            configuration.remove(appConfigurationDelegate: client)
        }

        let tabs = try XCTUnwrap(storyboard.instantiateInitialViewController() as? UITabBarController)
        let navigation = try XCTUnwrap(tabs.viewControllers?.first as? UINavigationController)
        let panel = try XCTUnwrap(navigation.viewControllers.first as? PanelViewController)
        panel.printerManager = printerManager
        panel.octoprintClient = client
        panel.appConfiguration = configuration
        panel.defaultPrinterManager = defaultManager
        panel.pluginUpdatesManager = PluginUpdatesManager(printerManager: printerManager, octoprintClient: client, appConfiguration: configuration)

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previousWindow = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        window.rootViewController = tabs
        window.makeKeyAndVisible()
        var dashboardForCleanup: PrintersDashboardViewController?
        defer {
            dismissTestWindow(window)
            Self.stopCameras(in: dashboardForCleanup)
            previousWindow?.makeKey()
        }
        panel.loadViewIfNeeded()
        panel.camerasViewController?.printerManager = printerManager

        panel.performSegue(withIdentifier: "printers_dashboard", sender: nil)
        waitUntil {
            (navigation.topViewController as? PrintersDashboardViewController)?
                .cameraEmbeddedViewControllers.contains { $0.cameraLabel == "Printer B" } == true
        }
        let dashboard = try XCTUnwrap(navigation.topViewController as? PrintersDashboardViewController)
        dashboardForCleanup = dashboard
        dashboard.view.layoutIfNeeded()
        dashboard.collectionView.layoutIfNeeded()

        // Expand Printer B via the real storyboard segue.
        let indexB = try XCTUnwrap(dashboard.cameraEmbeddedViewControllers.firstIndex { $0.cameraLabel == "Printer B" })
        let cellB = try XCTUnwrap(dashboard.collectionView.cellForItem(at: IndexPath(item: indexB, section: 0)) as? PrintersCameraGridViewCell)
        dashboard.expandCameraClicked(cell: cellB)
        waitUntil {
            (navigation.topViewController as? PrinterFullScreenCameraViewController)?.navigationItem.title == "Printer B"
        }
        let fullScreen = try XCTUnwrap(navigation.topViewController as? PrinterFullScreenCameraViewController)

        // Rotate to landscape while expanded, then trigger the real storyboard unwind segue directly to Panel.
        window.frame = CGRect(x: 0, y: 0, width: 852, height: 393)
        fullScreen.view.layoutIfNeeded()
        dashboard.collectionView.collectionViewLayout.invalidateLayout()
        dashboard.view.layoutIfNeeded()

        fullScreen.performSegue(withIdentifier: "selectedPrinterFromFullScreenWithUnwindSegue", sender: fullScreen)

        waitUntil { navigation.topViewController === panel && navigation.viewControllers.count == 1 }
        XCTAssertEqual(printerManager.getDefaultPrinter()?.name, "Printer B")
        XCTAssertEqual(navigation.viewControllers.count, 1, "Unwind from fullscreen camera should pop directly to Panel in one transition")
    }

    func testCameraGridButtonStaysHiddenInLandscapeWhenSwitchingMultiCameraPrinters() throws {
        guard UIDevice.current.userInterfaceIdiom == .phone else {
            throw XCTSkip("Camera grid button is always shown on iPad")
        }

        let idA = try insertPrinter(defaultPrinter: true, hostname: "http://multi-a.local")
        let idB = try insertPrinter(defaultPrinter: false, hostname: "http://multi-b.local")
        let printerA = try XCTUnwrap(persistentContainer.viewContext.existingObject(with: idA) as? Printer)
        let printerB = try XCTUnwrap(persistentContainer.viewContext.existingObject(with: idB) as? Printer)
        printerA.name = "Multi A"
        printerB.name = "Multi B"
        for printer in [printerA, printerB] {
            printer.hideCamera = false
            for idx in 0..<2 {
                let cam = NSEntityDescription.insertNewObject(forEntityName: "MultiCamera", into: persistentContainer.viewContext) as! MultiCamera
                cam.index_id = Int16(idx)
                cam.name = "Cam \(idx + 1)"
                cam.cameraURL = "/webcam\(idx)/?action=stream"
                cam.cameraOrientation = 0
                cam.streamRatio = "4:3"
                cam.printer = printer
            }
        }
        try persistentContainer.viewContext.save()

        let configuration = AppConfiguration()
        let client = SubpanelFixture(printerManager: printerManager, appConfiguration: configuration)
        let cloudKit = CloudKitPrinterManager(printerManager: printerManager)
        let watch = WatchSessionManager(printerManager: printerManager, cloudKitPrinterManager: cloudKit, octoprintClient: client)
        let defaultManager = DefaultPrinterManager(printerManager: printerManager, octoprintClient: client, watchSessionManager: watch)
        defer {
            client.disconnectFromServer()
            configuration.remove(appConfigurationDelegate: client)
        }

        let tabs = try XCTUnwrap(storyboard.instantiateInitialViewController() as? UITabBarController)
        let navigation = try XCTUnwrap(tabs.viewControllers?.first as? UINavigationController)
        let panel = try XCTUnwrap(navigation.viewControllers.first as? PanelViewController)
        panel.printerManager = printerManager
        panel.octoprintClient = client
        panel.appConfiguration = configuration
        panel.defaultPrinterManager = defaultManager
        panel.pluginUpdatesManager = PluginUpdatesManager(printerManager: printerManager, octoprintClient: client, appConfiguration: configuration)

        // Host Panel in a detached landscape window (bounds width > height) so SceneInterfaceOrientation reports landscape
        // even while physical UIDevice.current.orientation is portrait/unknown/faceUp.
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 852, height: 393))
        window.rootViewController = tabs
        window.makeKeyAndVisible()
        defer {
            dismissTestWindow(window)
        }

        panel.loadViewIfNeeded()
        panel.camerasViewController?.printerManager = printerManager
        window.layoutIfNeeded()
        panel.view.layoutIfNeeded()
        panel.viewWillAppear(false)
        waitUntil { panel.navigationItem.title == "Multi A" }

        XCTAssertTrue(panel.cameraGridButton.isHidden, "Camera grid button must stay hidden in landscape on iPhone")

        // Switch to another multi-camera printer while still in landscape.
        panel.changeDefaultPrinter(printer: printerB)
        waitUntil { panel.navigationItem.title == "Multi B" }
        XCTAssertTrue(panel.cameraGridButton.isHidden, "Switching printers in landscape must not unhide cameraGridButton")

        // Notify camerasChanged while in landscape.
        panel.camerasChanged(camerasURLs: ["/webcam0/?action=stream", "/webcam1/?action=stream"])
        waitForMainQueue()
        XCTAssertTrue(panel.cameraGridButton.isHidden, "camerasChanged in landscape must keep cameraGridButton hidden")

        // Switch window back to portrait and refresh -> button should appear for the multi-camera printer.
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        window.layoutIfNeeded()
        panel.view.layoutIfNeeded()
        panel.camerasChanged(camerasURLs: ["/webcam0/?action=stream", "/webcam1/?action=stream"])
        waitUntil { !panel.cameraGridButton.isHidden }
        XCTAssertFalse(panel.cameraGridButton.isHidden, "Camera grid button should be visible in portrait for a multi-camera printer")
    }

    func testFullScreenCameraShowsPrinterIndicatorAndSyncsNavigationBarColor() throws {
        let previousTheme = Theme.currentTheme()
        Theme.switchTheme(choice: .System)
        defer { Theme.switchTheme(choice: previousTheme) }

        let idA = try insertPrinter(defaultPrinter: true, hostname: "http://printer-a.local")
        let idB = try insertPrinter(defaultPrinter: false, hostname: "http://printer-b.local")
        let printerA = try XCTUnwrap(persistentContainer.viewContext.existingObject(with: idA) as? Printer)
        let printerB = try XCTUnwrap(persistentContainer.viewContext.existingObject(with: idB) as? Printer)
        printerA.name = "Printer A"
        printerA.color = "orange"
        printerB.name = "Printer B"
        printerB.color = "green"
        for printer in [printerA, printerB] {
            printer.includeInDashboard = true
            printer.hideCamera = false
            printer.streamUrl = "/webcam/?action=stream"
        }
        try persistentContainer.viewContext.save()

        let configuration = AppConfiguration()
        let previousCameraDefault = configuration.dashboardCameraDefault()
        configuration.dashboardCameraDefault(on: true)
        defer { configuration.dashboardCameraDefault(on: previousCameraDefault) }

        let client = SubpanelFixture(printerManager: printerManager, appConfiguration: configuration)
        let cloudKit = CloudKitPrinterManager(printerManager: printerManager)
        let watch = WatchSessionManager(printerManager: printerManager, cloudKitPrinterManager: cloudKit, octoprintClient: client)
        let defaultManager = DefaultPrinterManager(printerManager: printerManager, octoprintClient: client, watchSessionManager: watch)
        defer {
            client.disconnectFromServer()
            configuration.remove(appConfigurationDelegate: client)
        }

        let tabs = try XCTUnwrap(storyboard.instantiateInitialViewController() as? UITabBarController)
        let navigation = try XCTUnwrap(tabs.viewControllers?.first as? NavigationController)
        navigation.printerManager = printerManager
        navigation.octoprintClient = client
        navigation.defaultPrinterManager = defaultManager
        let panel = try XCTUnwrap(navigation.viewControllers.first as? PanelViewController)
        panel.printerManager = printerManager
        panel.octoprintClient = client
        panel.appConfiguration = configuration
        panel.defaultPrinterManager = defaultManager
        panel.pluginUpdatesManager = PluginUpdatesManager(printerManager: printerManager, octoprintClient: client, appConfiguration: configuration)

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previousWindow = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        window.rootViewController = tabs
        window.makeKeyAndVisible()
        var dashboardForCleanup: PrintersDashboardViewController?
        defer {
            dismissTestWindow(window)
            Self.stopCameras(in: dashboardForCleanup)
            previousWindow?.makeKey()
        }
        panel.loadViewIfNeeded()
        panel.camerasViewController?.printerManager = printerManager

        let orangeBar = Theme.ThemeChoice.System.navigationTopColor(octoPrintColor: "orange")
        let greenBar = Theme.ThemeChoice.System.navigationTopColor(octoPrintColor: "green")

        panel.performSegue(withIdentifier: "printers_dashboard", sender: nil)
        waitUntil {
            navigation.topViewController is PrintersDashboardViewController
                && navigation.navigationBar.standardAppearance.backgroundColor == orangeBar
                && (navigation.topViewController as? PrintersDashboardViewController)?
                    .cameraEmbeddedViewControllers.contains { $0.cameraLabel == "Printer B" } == true
        }
        let dashboard = try XCTUnwrap(navigation.topViewController as? PrintersDashboardViewController)
        dashboardForCleanup = dashboard
        dashboard.view.layoutIfNeeded()
        dashboard.collectionView.layoutIfNeeded()
        XCTAssertEqual(navigation.navigationBar.standardAppearance.backgroundColor, orangeBar)

        // Expand Printer B -> nav bar turns green and bottom indicator clearly labels Printer 2 / 2 with a printer icon.
        let indexB = try XCTUnwrap(dashboard.cameraEmbeddedViewControllers.firstIndex { $0.cameraLabel == "Printer B" })
        let cellB = try XCTUnwrap(dashboard.collectionView.cellForItem(at: IndexPath(item: indexB, section: 0)) as? PrintersCameraGridViewCell)
        dashboard.expandCameraClicked(cell: cellB)
        waitUntil {
            guard let fullScreen = navigation.topViewController as? PrinterFullScreenCameraViewController else { return false }
            return fullScreen.navigationItem.title == "Printer B"
                && navigation.navigationBar.standardAppearance.backgroundColor == greenBar
        }
        let fullScreen = try XCTUnwrap(navigation.topViewController as? PrinterFullScreenCameraViewController)
        fullScreen.view.layoutIfNeeded()

        XCTAssertEqual(fullScreen.navigationItem.title, "Printer B")
        XCTAssertEqual(navigation.navigationBar.standardAppearance.backgroundColor, greenBar)
        XCTAssertTrue(fullScreen.previousPrinterButton is HitTargetButton)
        XCTAssertTrue(fullScreen.nextPrinterButton is HitTargetButton)
        XCTAssertTrue(fullScreen.previousPrinterButton.point(inside: CGPoint(x: -5, y: 16), with: nil))
        XCTAssertTrue(fullScreen.nextPrinterButton.point(inside: CGPoint(x: 37, y: 16), with: nil))
        XCTAssertEqual(
            fullScreen.printerPositionLabel.accessibilityLabel,
            String(format: NSLocalizedString("Printer %d / %d", comment: ""), 2, 2)
        )
        let attributed = try XCTUnwrap(fullScreen.printerPositionLabel.attributedText)
        XCTAssertTrue(attributed.string.contains(String(format: NSLocalizedString("Printer %d / %d", comment: ""), 2, 2)))
        var hasPrinterIconAttachment = false
        attributed.enumerateAttribute(.attachment, in: NSRange(location: 0, length: attributed.length)) { value, _, _ in
            if let attachment = value as? NSTextAttachment, attachment.image != nil {
                hasPrinterIconAttachment = true
            }
        }
        XCTAssertTrue(hasPrinterIconAttachment, "Bottom printer switcher label should include a printer symbol")

        // Page to Printer A -> nav bar turns orange and label updates to Printer 1 / 2.
        fullScreen.previousPrinterClicked(fullScreen.previousPrinterButton as Any)
        XCTAssertEqual(fullScreen.navigationItem.title, "Printer A")
        XCTAssertEqual(navigation.navigationBar.standardAppearance.backgroundColor, orangeBar)
        XCTAssertEqual(
            fullScreen.printerPositionLabel.accessibilityLabel,
            String(format: NSLocalizedString("Printer %d / %d", comment: ""), 1, 2)
        )

        // Page back to Printer B -> nav bar turns green again.
        fullScreen.nextPrinterClicked(fullScreen.nextPrinterButton as Any)
        XCTAssertEqual(fullScreen.navigationItem.title, "Printer B")
        XCTAssertEqual(navigation.navigationBar.standardAppearance.backgroundColor, greenBar)

        // Foreground refresh / default printer settings update must NOT revert the nav bar back to Printer A (orange).
        panel.appWillEnterForeground()
        navigation.octoPrintColorChanged(color: "orange")
        waitForMainQueue()
        XCTAssertEqual(
            navigation.navigationBar.standardAppearance.backgroundColor,
            greenBar,
            "Returning from background while viewing another printer in fullscreen must keep that printer's nav bar color"
        )

        // Pager label and icon must not clip at Accessibility Extra Large (portrait or landscape).
        if #available(iOS 17, *) {
            fullScreen.traitOverrides.preferredContentSizeCategory = .accessibilityExtraLarge
            defer { fullScreen.traitOverrides.remove(UITraitPreferredContentSizeCategory.self) }
            for frame in [CGRect(x: 0, y: 0, width: 393, height: 852), CGRect(x: 0, y: 0, width: 852, height: 393)] {
                window.frame = frame
                fullScreen.updateTraitsIfNeeded()
                fullScreen.view.setNeedsLayout()
                fullScreen.view.layoutIfNeeded()
                let label = try XCTUnwrap(fullScreen.printerPositionLabel)
                let needed = label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude))
                XCTAssertGreaterThanOrEqual(
                    label.bounds.height + 0.5,
                    needed.height,
                    "Fullscreen printer pager label must not clip vertically at Accessibility Extra Large (\(frame.size))"
                )
                XCTAssertGreaterThanOrEqual(
                    label.frame.minX,
                    fullScreen.previousPrinterButton.frame.maxX + 7.5
                )
            }
            window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
            fullScreen.view.layoutIfNeeded()
        }

        // Navigate Back to Dashboard -> nav bar restores default printer (Printer A, orange).
        navigation.popViewController(animated: false)
        waitUntil {
            navigation.topViewController === dashboard
                && dashboard.cameraEmbeddedViewControllers.contains { $0.cameraLabel == "Printer B" }
        }
        XCTAssertEqual(navigation.navigationBar.standardAppearance.backgroundColor, orangeBar)

        // Expand Printer B again and select it directly to Panel -> Printer B becomes default and nav bar stays green.
        dashboard.view.layoutIfNeeded()
        dashboard.collectionView.layoutIfNeeded()
        let refreshedIndexB = try XCTUnwrap(dashboard.cameraEmbeddedViewControllers.firstIndex { $0.cameraLabel == "Printer B" })
        let refreshedCellB = try XCTUnwrap(dashboard.collectionView.cellForItem(at: IndexPath(item: refreshedIndexB, section: 0)) as? PrintersCameraGridViewCell)
        dashboard.expandCameraClicked(cell: refreshedCellB)
        waitUntil {
            (navigation.topViewController as? PrinterFullScreenCameraViewController)?.navigationItem.title == "Printer B"
                && navigation.navigationBar.standardAppearance.backgroundColor == greenBar
        }
        let fullScreenAgain = try XCTUnwrap(navigation.topViewController as? PrinterFullScreenCameraViewController)
        XCTAssertEqual(navigation.navigationBar.standardAppearance.backgroundColor, greenBar)

        fullScreenAgain.performSegue(withIdentifier: "selectedPrinterFromFullScreenWithUnwindSegue", sender: fullScreenAgain)
        waitUntil { navigation.topViewController === panel && navigation.viewControllers.count == 1 }
        waitForMainQueue()
        XCTAssertEqual(printerManager.getDefaultPrinter()?.name, "Printer B")
        XCTAssertEqual(navigation.navigationBar.standardAppearance.backgroundColor, greenBar)
    }

    func testDisabledActionIconButtonsRenderNeutralGrayInLightAndDark() throws {
        let previousTheme = Theme.currentTheme()
        Theme.switchTheme(choice: .System)
        defer { Theme.switchTheme(choice: previousTheme) }

        let tabs = try XCTUnwrap(storyboard.instantiateInitialViewController() as? UITabBarController)
        let panelNav = try XCTUnwrap(tabs.viewControllers?[0] as? UINavigationController)
        let panel = try XCTUnwrap(panelNav.viewControllers.first as? PanelViewController)
        panel.printerManager = printerManager
        panel.loadViewIfNeeded()
        let subpanels = try XCTUnwrap(panel.subpanelsViewController)
        subpanels.printerManager = printerManager
        subpanels.loadViewIfNeeded()
        let main = try XCTUnwrap(subpanels.currentSubpanelViewController() as? PrinterSubpanelViewController)
        main.loadViewIfNeeded()

        let moveNav = try XCTUnwrap(tabs.viewControllers?[1] as? UINavigationController)
        let move = try XCTUnwrap(moveNav.viewControllers.first as? MoveViewController)
        move.loadViewIfNeeded()
        let moveSub = try XCTUnwrap(move.children.compactMap { $0 as? MoveSubViewController }.first)
        moveSub.loadViewIfNeeded()

        let actionButtons: [UIButton] = [
            main.layerNotificationsButton,
            main.tool0SetTempButton, main.tool1SetTempButton, main.tool2SetTempButton,
            main.tool3SetTempButton, main.tool4SetTempButton, main.chamberSetTempButton, main.bedSetTempButton,
            moveSub.leftButton, moveSub.rightButton, moveSub.backButton, moveSub.frontButton,
            moveSub.upButton, moveSub.downButton,
            moveSub.blTouchProbeDownButton, moveSub.blTouchProbeUpButton, moveSub.blTouchSelfTestButton,
            moveSub.blTouchReleaseAlarmButton, moveSub.blTouchProbeBedButton, moveSub.blTouchSaveSettingsButton
        ].compactMap { $0 }
        XCTAssertEqual(actionButtons.count, 20)

        for button in actionButtons {
            XCTAssertNotNil(button.image(for: .normal))
            XCTAssertNotNil(button.image(for: .disabled))
        }

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previousWindow = scene.windows.first(where: \.isKeyWindow)
        let host = UIWindow(windowScene: scene)
        host.frame = CGRect(x: 0, y: 0, width: 120, height: 120)
        let container = UIViewController()
        host.rootViewController = container
        host.makeKeyAndVisible()
        defer {
            host.isHidden = true
            previousWindow?.makeKey()
        }

        func averageRGBA(of view: UIView, style: UIUserInterfaceStyle) throws -> (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat) {
            host.overrideUserInterfaceStyle = style
            container.overrideUserInterfaceStyle = style
            view.overrideUserInterfaceStyle = style
            container.view.addSubview(view)
            defer { view.removeFromSuperview() }
            if #available(iOS 17, *) {
                view.updateTraitsIfNeeded()
            }
            view.setNeedsLayout()
            view.layoutIfNeeded()
            XCTAssertEqual(view.traitCollection.userInterfaceStyle, style)

            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let rendered = UIGraphicsImageRenderer(size: view.bounds.size, format: format).image { _ in
                view.drawHierarchy(in: view.bounds, afterScreenUpdates: true)
            }
            let cgImage = try XCTUnwrap(rendered.cgImage)
            let width = cgImage.width
            let height = cgImage.height
            var bytes = [UInt8](repeating: 0, count: width * height * 4)
            let context = try XCTUnwrap(CGContext(
                data: &bytes,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

            var sumR: CGFloat = 0, sumG: CGFloat = 0, sumB: CGFloat = 0, sumA: CGFloat = 0, count: CGFloat = 0
            for i in stride(from: 0, to: bytes.count, by: 4) {
                let a = CGFloat(bytes[i + 3]) / 255
                guard a > 0.05 else { continue }
                sumR += CGFloat(bytes[i]) / 255 / a
                sumG += CGFloat(bytes[i + 1]) / 255 / a
                sumB += CGFloat(bytes[i + 2]) / 255 / a
                sumA += a
                count += 1
            }
            XCTAssertGreaterThan(count, 0)
            return (sumR / count, sumG / count, sumB / count, sumA / count)
        }

        func averageRGBA(of button: UIButton, style: UIUserInterfaceStyle, enabled: Bool) throws -> (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat) {
            let sample = UIButton(type: .custom)
            sample.frame = CGRect(x: 0, y: 0, width: 40, height: 40)
            sample.tintColor = Theme.ThemeChoice.System.tintColor()
            ThemeUIUtils.setActionIcon(button.image(for: .normal), on: sample)
            sample.isEnabled = enabled
            return try averageRGBA(of: sample, style: style)
        }

        for sampleButton in [main.tool0SetTempButton!, main.layerNotificationsButton!, moveSub.leftButton!, moveSub.upButton!, moveSub.blTouchProbeDownButton!] {
            let disabledLight = try averageRGBA(of: sampleButton, style: .light, enabled: false)
            let disabledDark = try averageRGBA(of: sampleButton, style: .dark, enabled: false)
            let enabledLight = try averageRGBA(of: sampleButton, style: .light, enabled: true)

            let referenceImageView = UIImageView(frame: CGRect(x: 0, y: 0, width: 40, height: 40))
            referenceImageView.contentMode = .center
            referenceImageView.image = sampleButton.image(for: .disabled)
            let referenceLight = try averageRGBA(of: referenceImageView, style: .light)

            let lightChroma = max(disabledLight.r, disabledLight.g, disabledLight.b) - min(disabledLight.r, disabledLight.g, disabledLight.b)
            let darkChroma = max(disabledDark.r, disabledDark.g, disabledDark.b) - min(disabledDark.r, disabledDark.g, disabledDark.b)
            XCTAssertLessThan(lightChroma, 0.08, "Disabled icon should be neutral gray in Light mode, got \(disabledLight)")
            XCTAssertLessThan(darkChroma, 0.08, "Disabled icon should be neutral gray in Dark mode, got \(disabledDark)")
            XCTAssertGreaterThan(disabledDark.r, disabledLight.r + 0.3, "Disabled icon must adapt dynamically between Light and Dark appearances")
            XCTAssertEqual(disabledLight.a, referenceLight.a, accuracy: 0.03, "Disabled icon must not be double-dimmed compared to its explicit disabled image")
            XCTAssertGreaterThan(enabledLight.b - enabledLight.r, 0.35, "Enabled icon should keep blue tint in Light mode, got \(enabledLight)")
        }
    }

    private func pageName(_ page: UIViewController) -> String {
        (page as? IPPlugViewController)?.ipPlugPlugin ?? String(describing: type(of: page))
    }

    private func subpanelPages(_ subpanels: SubpanelsViewController) -> [String] {
        let pager = subpanels.children.compactMap { $0 as? UIPageViewController }.first
        guard var page = pager?.viewControllers?.first else { return [] }
        var pages = [pageName(page)]
        for _ in 1..<subpanels.pageControl.numberOfPages {
            guard let next = subpanels.pageViewController(pager!, viewControllerAfter: page) else { break }
            pages.append(pageName(next))
            page = next
        }
        return pages
    }

    private func inject(_ client: SubpanelFixture, into page: UIViewController) {
        switch page {
        case let main as PrinterSubpanelViewController:
            main.octoprintClient = client
            main.printerManager = printerManager
        case let history as TempHistoryViewController:
            history.octoprintClient = client
            history.printerManager = printerManager
        case let controls as CustomControlsViewController: controls.octoprintClient = client
        case let commands as SystemCommandsViewController: commands.octoprintClient = client
        case let power as PSUControlViewController: power.octoprintClient = client
        case let cancel as CancelObjectViewController: cancel.octoprintClient = client
        case let relays as OctorelayViewController: relays.octoprintClient = client
        case let palette as Palette2ViewController: palette.octoprintClient = client
        case let filament as FilamentManagerViewController: filament.octoprintClient = client
        case let spools as SpoolManagerViewController: spools.octoprintClient = client
        case let plugs as IPPlugViewController:
            plugs.octoprintClient = client
            plugs.printerManager = printerManager
        case let enclosure as EnclosureViewController:
            enclosure.octoprintClient = client
            enclosure.printerManager = printerManager
        default:
            XCTFail("Uncovered subpanel: \(type(of: page))")
        }
    }

    private func verifyPage(_ page: UIViewController, printerID: NSManagedObjectID) throws {
        switch page {
        case let main as PrinterSubpanelViewController:
            let current = CurrentStateEvent(printerURL: printerID.uriRepresentation().absoluteString)
            current.state = "Operational"
            current.tool0TempActual = 205
            current.bedTempActual = 48
            main.currentStateUpdated(event: current)
            waitUntil { main.tool0ActualLabel.text?.contains("205") == true }
            XCTAssertTrue(main.tool0ActualLabel.text?.contains("205") == true)
        case let history as TempHistoryViewController:
            XCTAssertGreaterThan(history.lineChartView.data?.entryCount ?? 0, 0)
            XCTAssertGreaterThan(history.lineChartView.bounds.height, 0)
        case let power as PSUControlViewController:
            XCTAssertTrue(power.isPSUOn)
            XCTAssertTrue(power.tableView.isScrollEnabled)
        case let palette as Palette2ViewController:
            palette.pluginMessage(plugin: Plugins.PALETTE_2, data: ["command": "p2Connection", "data": true])
            waitUntil { palette.connectionStatusValueLabel.text == NSLocalizedString("Connected", comment: "") }
            XCTAssertEqual(palette.connectionStatusValueLabel.text, NSLocalizedString("Connected", comment: ""))
        case let enclosure as EnclosureViewController:
            XCTAssertEqual(enclosure.tableView.numberOfRows(inSection: 0), 3)
            for (index, cellType) in [EnclosurePWMViewCell.self, EnclosureGPIOViewCell.self, EnclosureTempControlViewCell.self].enumerated() {
                let cell = enclosure.tableView.cellForRow(at: IndexPath(row: index, section: 0))
                XCTAssertTrue(cell?.isKind(of: cellType) == true)
            }
        case let plugs as IPPlugViewController:
            let plug = try XCTUnwrap(plugs.plugs.first, pageName(page))
            plugs.pluginMessage(plugin: plugs.ipPlugPlugin, data: ["ip": plug.ip, "currentState": "on"])
            waitUntil {
                (plugs.tableView.cellForRow(at: IndexPath(row: 0, section: 0)) as? IPPlugTableViewCell)?.isPowerOn == true
            }
            let row = try XCTUnwrap(plugs.tableView.cellForRow(at: IndexPath(row: 0, section: 0)) as? IPPlugTableViewCell)
            XCTAssertEqual(row.titleLabel.text, plug.label)
            XCTAssertEqual(row.isPowerOn, true)
        case let table as UITableViewController:
            waitUntil { table.tableView.numberOfRows(inSection: 0) == 1 }
            XCTAssertEqual(table.tableView.numberOfRows(inSection: 0), 1, pageName(page))
            let row = try XCTUnwrap(table.tableView.cellForRow(at: IndexPath(row: 0, section: 0)), pageName(page))
            XCTAssertGreaterThan(row.bounds.height, 0, pageName(page))
        default:
            XCTFail("Uncovered subpanel: \(type(of: page))")
        }
    }

    private func waitForMainQueue() {
        let nextTurn = expectation(description: "queued UI updates")
        DispatchQueue.main.async { nextTurn.fulfill() }
        wait(for: [nextTurn], timeout: 5)
    }

    private func verifyCustomControlsHelp(_ controls: CustomControlsViewController) throws {
        controls.view.setNeedsLayout()
        controls.view.layoutIfNeeded()
        let footer = try XCTUnwrap(controls.tableView.tableFooterView)
        footer.layoutIfNeeded()
        let background = try XCTUnwrap(footer.subviews.first as? SectionCardRowBackground)
        let surface = try XCTUnwrap(background.subviews.first)
        let buttons = footer.subviews.compactMap { $0 as? UIButton }
        let context = "Custom Controls help, \(controls.traitCollection.preferredContentSizeCategory.rawValue)"
        assertCardMargins(surface, in: footer, context: context)
        XCTAssertEqual(buttons.count, 2, context)
        for button in buttons {
            let cardFrame = surface.convert(surface.bounds, to: footer).insetBy(dx: -0.5, dy: -0.5)
            XCTAssertTrue(cardFrame.contains(button.frame), context)
            let label = try XCTUnwrap(button.titleLabel, context)
            let requiredHeight = label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude)).height
            XCTAssertGreaterThanOrEqual(label.bounds.height + 0.5, requiredHeight, context)
        }
    }

    private func verifyCardLayout(of page: UIViewController, context: String) throws {
        if let history = page as? TempHistoryViewController {
            assertCardMargins(history.lineChartView, in: history.view, context: context)
            XCTAssertEqual(history.lineChartView.layer.cornerRadius, SectionCardRowBackground.cornerRadius, context)
            XCTAssertTrue(history.lineChartView.clipsToBounds, context)
            return
        }
        let controller = try XCTUnwrap(page as? ThemedUITableViewController, context)
        let table = try XCTUnwrap(controller.tableView, context)
        XCTAssertEqual(table.separatorStyle, .none, context)
        XCTAssertEqual(table.backgroundColor?.resolvedColor(with: table.traitCollection),
                       Theme.currentTheme().backgroundColor().resolvedColor(with: table.traitCollection), context)
        let cells = table.visibleCells.filter { cell in
            guard let indexPath = table.indexPath(for: cell) else { return false }
            return cell.bounds.height > 1 && controller.showsCardBackground(at: indexPath)
        }
        XCTAssertFalse(cells.isEmpty, context)
        for cell in cells {
            let background = try XCTUnwrap(cell.backgroundView as? SectionCardRowBackground, context)
            cell.layoutIfNeeded()
            background.layoutIfNeeded()
            let surface = try XCTUnwrap(background.subviews.first, context)
            assertCardMargins(surface, in: table, context: context)
        }
    }

    private func assertCardMargins(_ surface: UIView, in container: UIView, context: String) {
        let safeFrame = container.safeAreaLayoutGuide.layoutFrame
        let frame = surface.convert(surface.bounds, to: container)
        let margin = SectionCardRowBackground.horizontalMargin
        XCTAssertEqual(frame.minX, safeFrame.minX + margin, accuracy: 0.5, context)
        XCTAssertEqual(frame.maxX, safeFrame.maxX - margin, accuracy: 0.5, context)
    }

    @available(iOS 17, *)
    private func verifyDynamicTypeLayout(of page: UIViewController) throws {
        defer { page.traitOverrides.remove(UITraitPreferredContentSizeCategory.self) }
        for size in PanelLayoutMatrixTests.textSizes {
            page.traitOverrides.preferredContentSizeCategory = size
            page.updateTraitsIfNeeded()
            page.view.setNeedsLayout()
            page.view.layoutIfNeeded()
            let context = "\(pageName(page)), \(size.rawValue)"
            XCTAssertEqual(page.traitCollection.preferredContentSizeCategory, size, context)
            try verifyCardLayout(of: page, context: context)
            if let controller = page as? UITableViewController {
                XCTAssertGreaterThan(controller.tableView.bounds.width, 1, context)
                XCTAssertGreaterThan(controller.tableView.bounds.height, 1, context)
                XCTAssertTrue(controller.tableView.visibleCells.contains { $0.bounds.height > 1 }, context)
            }
        }
    }

    private func waitUntil(timeout: TimeInterval = 5, _ condition: @escaping () -> Bool) {
        if condition() { return }
        let done = expectation(description: "condition")
        let timer = Timer(timeInterval: 0.02, repeats: true) { timer in
            if condition() {
                timer.invalidate()
                done.fulfill()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        wait(for: [done], timeout: timeout)
        timer.invalidate()
        XCTAssertTrue(condition())
    }
}

private final class SubpanelRefreshPrinterManager: PrinterManager {
    private let contextsLock = NSLock()
    private var refreshContexts: [NSManagedObjectContext] = []

    override func safePrivateContext() -> NSManagedObjectContext {
        let context = super.safePrivateContext()
        if context.concurrencyType == .privateQueueConcurrencyType {
            contextsLock.withLock { refreshContexts.append(context) }
        }
        return context
    }

    /// Once the workers have returned, each context marker runs after its refresh has enqueued its UI update.
    func afterQueuedRefreshes(_ completion: @escaping () -> Void) -> Int {
        let contexts = contextsLock.withLock { refreshContexts }
        let reads = DispatchGroup()
        for context in contexts {
            reads.enter()
            context.perform { reads.leave() }
        }
        reads.notify(queue: .main, execute: completion)
        return contexts.count
    }
}

private final class CameraOrientationProbe: CameraEmbeddedViewController {
    var appliedOrientation: UIImage.Orientation?
    var appliedOnMainThread: Bool?
    var orientationApplied: (() -> Void)?

    override func setCameraOrientation(newOrientation: UIImage.Orientation) {
        appliedOrientation = newOrientation
        appliedOnMainThread = Thread.isMainThread
        orientationApplied?()
    }
}

private final class SubpanelFixture: OctoPrintClient {
    private let ok = HTTPURLResponse(url: URL(string: "http://fixture.local")!, statusCode: 200, httpVersion: nil, headerFields: nil)!
    var hasCustomControls = true
    var callbackOnBackgroundQueue = false

    override func getPSUState(callback: @escaping (Bool?, Error?, HTTPURLResponse) -> Void) {
        if callbackOnBackgroundQueue {
            DispatchQueue.global(qos: .userInitiated).async {
                callback(true, nil, self.ok)
            }
        } else {
            callback(true, nil, ok)
        }
    }

    override func checkIPPlugStatus(plugin: String, plug: IPPlug, callback: @escaping (Bool, Error?, HTTPURLResponse) -> Void) {
        callback(true, nil, ok)
    }

    override func checkIPPlugStatus(plugin: String, plug: IPPlug, callback: @escaping (NSObject?, Error?, HTTPURLResponse) -> Void) {
        callback(["ip": plug.ip, "currentState": "on"] as NSDictionary, nil, ok)
    }

    override func getCancelObjects(callback: @escaping ([CancelObject]?, Error?, HTTPURLResponse) -> Void) {
        let item = CancelObject.parse(json: ["id": 1, "object": "Calibration cube", "cancelled": false, "active": true, "ignore": false])
        callback(item.map { [$0] }, nil, ok)
    }

    override func getOctorelays(callback: @escaping ([Octorelay]?, Error?, HTTPURLResponse) -> Void) {
        let relay = Octorelay.parse(json: ["id": "1", "name": "Fixture relay", "status": true])
        callback(relay.map { [$0] }, nil, ok)
    }

    override func palette2Status(callback: @escaping (Bool, Error?, HTTPURLResponse) -> Void) {
        callback(true, nil, ok)
    }

    override func refreshEnclosureStatus(callback: @escaping (Bool, Error?, HTTPURLResponse) -> Void) {
        callback(true, nil, ok)
    }

    override func filamentSelections(callback: @escaping (NSObject?, Error?, HTTPURLResponse) -> Void) {
        let spool: [String: Any] = ["id": 1, "name": "Blue", "weight": 1000.0, "used": 50.0,
                                   "profile": ["vendor": "Fixture", "material": "PLA"]]
        callback(["selections": [["tool": 0, "spool": spool]]] as NSDictionary, nil, ok)
    }

    override func filamentSpools(callback: @escaping (NSObject?, Error?, HTTPURLResponse) -> Void) {
        callback(["spools": []] as NSDictionary, nil, ok)
    }

    override func loadSpools(callback: @escaping (NSObject?, Error?, HTTPURLResponse) -> Void) {
        let spool: [String: Any] = ["databaseId": 1, "displayName": "Blue", "material": "PLA", "vendor": "Fixture",
                                   "totalWeight": "1000", "usedWeight": "50"]
        callback(["selectedSpools": [spool], "allSpools": [spool]] as NSDictionary, nil, ok)
    }

    override func customControls(callback: @escaping ([Container]?, Error?, HTTPURLResponse) -> Void) {
        let controls = hasCustomControls ? [Container(path: "/lights", name: "Fixture controls", children: [])] : []
        callback(controls, nil, ok)
    }

    override func systemCommands(callback: @escaping ([SystemCommand]?, Error?, HTTPURLResponse) -> Void) {
        callback([SystemCommand(name: "Fixture command", action: "mock", source: "custom")], nil, ok)
    }
}
