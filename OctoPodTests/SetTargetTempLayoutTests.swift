import UIKit
import XCTest
@testable import OctoPod

/// Issue 770: SetTargetTempViewController must stay compact at default and standard
/// Dynamic Type sizes while adapting its label, text field, popover size, and
/// scrolling at Accessibility sizes and under constrained vertical space.
final class SetTargetTempLayoutTests: PrinterManagerTestCase {

    private final class TemperatureClient: OctoPrintClient {
        enum Command: Equatable {
            case bed(Int)
            case tool(Int, Int)
            case chamber(Int)
        }

        var commands: [Command] = []

        override func bedTargetTemperature(newTarget: Int, callback: @escaping (Bool, Error?, HTTPURLResponse) -> Void) {
            commands.append(.bed(newTarget))
        }

        override func toolTargetTemperature(toolNumber: Int, newTarget: Int, callback: @escaping (Bool, Error?, HTTPURLResponse) -> Void) {
            commands.append(.tool(toolNumber, newTarget))
        }

        override func chamberTargetTemperature(newTarget: Int, callback: @escaping (Bool, Error?, HTTPURLResponse) -> Void) {
            commands.append(.chamber(newTarget))
        }
    }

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

    func testPanelKeepsTemperatureReadingsInsideTheirRow() throws {
        let storyboard = UIStoryboard(name: "Main", bundle: Bundle(for: PrinterSubpanelViewController.self))
        let panel = try XCTUnwrap(storyboard.instantiateViewController(withIdentifier: "PrinterSubpanelViewController") as? PrinterSubpanelViewController)
        host(panel, size: CGSize(width: 375, height: 667))

        let readings = [try XCTUnwrap(panel.tool0ActualLabel), try XCTUnwrap(panel.bedActualLabel)]
        for label in readings {
            label.text = "21.8 C"
        }
        for category: UIContentSizeCategory in [.large, .accessibilityLarge] {
            applyContentSizeCategory(category, to: panel)
            panel.tableView.reloadData()
            panel.tableView.layoutIfNeeded()

            let content = panel.toolRow0.contentView
            for label in readings {
                let frame = label.convert(label.bounds, to: content)
                XCTAssertGreaterThan(frame.height, 0)
                XCTAssertLessThanOrEqual(frame.maxY, content.bounds.maxY - 2,
                                         "The temperature reading needs space below it at \(category.rawValue)")
            }
        }
    }

    func testPanelSectionHeaderGrowsForAccessibilityText() throws {
        let storyboard = UIStoryboard(name: "Main", bundle: Bundle(for: PrinterSubpanelViewController.self))
        let panel = try XCTUnwrap(storyboard.instantiateViewController(withIdentifier: "PrinterSubpanelViewController") as? PrinterSubpanelViewController)
        host(panel, size: CGSize(width: 375, height: 667))

        applyContentSizeCategory(.large, to: panel)
        let standardHeight = panel.tableView(panel.tableView, heightForHeaderInSection: 0)
        applyContentSizeCategory(.accessibilityExtraLarge, to: panel)
        panel.tableView.reloadData()
        panel.tableView.layoutIfNeeded()

        let header = try XCTUnwrap(panel.tableView.headerView(forSection: 0))
        let title = try XCTUnwrap(header.textLabel)
        XCTAssertGreaterThan(header.bounds.height, standardHeight)
        let titleFrame = title.convert(title.bounds, to: header)
        XCTAssertGreaterThanOrEqual(titleFrame.minY, 0)
        XCTAssertLessThanOrEqual(titleFrame.maxY, header.bounds.height + 0.5)
        XCTAssertGreaterThanOrEqual(titleFrame.height + 0.5, title.font.lineHeight)
    }

    func testTemperatureControlsFitAtStandardAndAccessibilityTextSizes() throws {
        for category: UIContentSizeCategory in [.extraSmall, .large, .extraExtraExtraLarge, .accessibilityMedium, .accessibilityExtraExtraExtraLarge] {
            let vc = try makeTemperaturePopover(scope: .bed)
            host(vc, size: CGSize(width: 375, height: 700))
            applyContentSizeCategory(category, to: vc)
            let size = try fitPopover(vc)
            XCTAssertEqual(size.width, 320, accuracy: 0.5)

            let label = try XCTUnwrap(vc.newTemperatureLabel)
            let fittingLabel = label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude))
            XCTAssertGreaterThanOrEqual(label.bounds.height + 0.5, fittingLabel.height, category.rawValue)

            let field = try XCTUnwrap(vc.targetTempField)
            XCTAssertEqual(field.keyboardType, .numberPad)
            XCTAssertGreaterThanOrEqual(field.bounds.height + 0.5, try XCTUnwrap(field.font).lineHeight)
            for button in [vc.button1, vc.button2, vc.offButton, vc.setButton].compactMap({ $0 }) {
                XCTAssertGreaterThanOrEqual(button.bounds.height + 0.5, 44, category.rawValue)
                XCTAssertTrue(vc.view.bounds.insetBy(dx: -0.5, dy: -0.5).contains(button.convert(button.bounds, to: vc.view)))
                let title = try XCTUnwrap(button.titleLabel)
                let fittingTitle = title.sizeThatFits(CGSize(width: title.bounds.width, height: .greatestFiniteMagnitude))
                XCTAssertGreaterThanOrEqual(title.bounds.height + 0.5, fittingTitle.height, category.rawValue)
            }

            let presets = try XCTUnwrap(vc.button1.superview as? UIStackView)
            XCTAssertEqual(presets.axis, category.isAccessibilityCategory ? .vertical : .horizontal)
            let scroll = try XCTUnwrap(vc.content.superview as? UIScrollView)
            let footer = try XCTUnwrap(vc.footer)
            let window = try XCTUnwrap(vc.view.window)
            let uncompressedHeight = ceil(scroll.contentSize.height + footer.bounds.height + 44)
            let heightLimit = window.safeAreaLayoutGuide.layoutFrame.height - 48
            XCTAssertEqual(size.height, min(uncompressedHeight, heightLimit), accuracy: 2, category.rawValue)
        }
    }

    func testLongLocalizedTextWrapsInNarrowPopover() throws {
        let vc = try makeTemperaturePopover(scope: .tool0)
        vc.temperatureTitle = "Temperatur der ausgewählten Extruderdüse"
        host(vc, size: CGSize(width: 320, height: 667))
        vc.newTemperatureLabel.text = "Neue Zieltemperatur für den ausgewählten Drucker"
        applyContentSizeCategory(.extraExtraExtraLarge, to: vc)
        let size = try fitPopover(vc)

        XCTAssertLessThan(size.width, 320)
        let header = try XCTUnwrap(vc.content.arrangedSubviews.first as? UIStackView)
        let heading = try XCTUnwrap(header.arrangedSubviews.last as? UILabel)
        for label in [heading, try XCTUnwrap(vc.newTemperatureLabel)] {
            XCTAssertGreaterThan(label.bounds.height, label.font.lineHeight)
            let fitted = label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude))
            XCTAssertGreaterThanOrEqual(label.bounds.height + 0.5, fitted.height)
        }
    }

    func testSideAnchoredPopoverFitsLargestStandardPresets() throws {
        let vc = try makeTemperaturePopover(scope: .tool0)
        host(vc, size: CGSize(width: 402, height: 800))
        applyContentSizeCategory(.extraExtraExtraLarge, to: vc)
        let fullSize = try fitPopover(vc)

        vc.view.frame.size.width = 263
        vc.view.layoutIfNeeded()
        vc.view.frame.size.height = vc.preferredContentSize.height
        vc.view.layoutIfNeeded()

        XCTAssertEqual(vc.preferredContentSize.width, fullSize.width)
        let presets = try XCTUnwrap(vc.button1.superview as? UIStackView)
        XCTAssertEqual(presets.axis, .vertical)
        XCTAssertGreaterThan(vc.preferredContentSize.height, fullSize.height)
        for button in [try XCTUnwrap(vc.button1), try XCTUnwrap(vc.button2)] {
            let label = try XCTUnwrap(button.titleLabel)
            XCTAssertGreaterThanOrEqual(label.bounds.width + 0.5, label.intrinsicContentSize.width)
            XCTAssertTrue(vc.scrollView.bounds.contains(button.convert(button.bounds, to: vc.scrollView)))
        }

        vc.view.frame.size.width = fullSize.width
        vc.view.layoutIfNeeded()
        XCTAssertEqual(presets.axis, .horizontal)
        XCTAssertEqual(vc.preferredContentSize.height, fullSize.height, accuracy: 1)
    }

    func testCompactTemperaturePopoverPinsBothActionsWhenInputFits() throws {
        let vc = try makeTemperaturePopover(scope: .tool0)
        host(vc, size: CGSize(width: 375, height: 700))
        applyContentSizeCategory(.large, to: vc)
        let size = try fitPopover(vc)
        vc.view.frame.size = CGSize(width: size.width, height: 160)
        vc.view.layoutIfNeeded()

        let footer = try XCTUnwrap(vc.footer)
        XCTAssertTrue(footer.superview === vc.view)
        XCTAssertTrue(vc.view.bounds.contains(footer.frame))
        XCTAssertGreaterThanOrEqual(vc.scrollView.bounds.height, vc.targetTempField.bounds.height + 12)
    }

    func testConstrainedHeightKeepsTemperatureEntryAndBothActionsReachable() throws {
        let vc = try makeTemperaturePopover(scope: .bed)
        host(vc, size: CGSize(width: 375, height: 700))
        applyContentSizeCategory(.accessibilityMedium, to: vc)
        let fullSize = try fitPopover(vc)
        var configuration = vc.setButton.configuration
        configuration?.title = "Einstellen"
        vc.setButton.configuration = configuration
        vc.targetTempField.text = "63"
        vc.targetTempField.sendActions(for: .editingChanged)
        XCTAssertTrue(vc.targetTempField.becomeFirstResponder())
        vc.view.frame.size = CGSize(width: fullSize.width, height: 140)
        vc.view.layoutIfNeeded()
        vc.view.layoutIfNeeded()

        let scroll = try XCTUnwrap(vc.content.superview as? UIScrollView)
        XCTAssertTrue(vc.footer?.superview === vc.content)
        let fieldRect = vc.targetTempField.convert(vc.targetTempField.bounds, to: scroll)
        XCTAssertTrue(scroll.bounds.insetBy(dx: -0.5, dy: -0.5).contains(fieldRect),
                      "The editing field \(fieldRect) should be visible in \(scroll.bounds)")
        XCTAssertGreaterThan(scroll.contentSize.height, scroll.bounds.height)
        let setTitle = try XCTUnwrap(vc.setButton.titleLabel)
        XCTAssertGreaterThanOrEqual(setTitle.bounds.width + 0.5, setTitle.intrinsicContentSize.width)
        for button in [try XCTUnwrap(vc.button2), try XCTUnwrap(vc.offButton), try XCTUnwrap(vc.setButton)] {
            let buttonRect = button.convert(button.bounds, to: scroll)
            scroll.scrollRectToVisible(buttonRect, animated: false)
            XCTAssertTrue(scroll.bounds.insetBy(dx: -0.5, dy: -0.5).contains(buttonRect))
        }
        XCTAssertEqual(vc.targetTempField.text, "63")
        XCTAssertTrue(vc.setButton.isEnabled)
    }

    func testLiveDynamicTypeChangeWhileOpenUpdatesLayoutAndPreservesInput() throws {
        let vc = try makeTemperaturePopover(scope: .bed)
        host(vc, size: CGSize(width: 375, height: 700))
        applyContentSizeCategory(.large, to: vc)
        let standard = try fitPopover(vc)
        let standardButtonFontSize = try XCTUnwrap(vc.setButton.titleLabel).font.pointSize
        vc.targetTempField.text = "55"
        vc.targetTempField.sendActions(for: .editingChanged)

        applyContentSizeCategory(.accessibilityMedium, to: vc)
        let larger = try fitPopover(vc)
        XCTAssertGreaterThan(larger.height, standard.height)
        XCTAssertEqual(vc.targetTempField.text, "55")
        XCTAssertTrue(vc.setButton.isEnabled)

        applyContentSizeCategory(.large, to: vc)
        let restored = try fitPopover(vc)
        XCTAssertLessThan(restored.height, larger.height)
        XCTAssertEqual(try XCTUnwrap(vc.setButton.titleLabel).font.pointSize, standardButtonFontSize, accuracy: 0.5)
        XCTAssertEqual(vc.targetTempField.text, "55")
        XCTAssertTrue(vc.setButton.isEnabled)
    }

    func testTemperatureSeguesUseTheCorrectHeaterAndTitle() throws {
        let storyboard = UIStoryboard(name: "Main", bundle: Bundle(for: PrinterSubpanelViewController.self))
        let panel = try XCTUnwrap(storyboard.instantiateViewController(withIdentifier: "PrinterSubpanelViewController") as? PrinterSubpanelViewController)
        host(panel, size: CGSize(width: 375, height: 667))
        let targets: [(String, SetTargetTempViewController.TargetScope, UILabel?)] = [
            ("bed", .bed, panel.bedTextLabel),
            ("chamber", .chamber, panel.chamberTitleLabel),
            ("tool0", .tool0, panel.tool0TitleLabel),
            ("tool1", .tool1, panel.tool1TitleLabel),
            ("tool2", .tool2, panel.tool2TitleLabel),
            ("tool3", .tool3, panel.tool3TitleLabel),
            ("tool4", .tool4, panel.tool4TitleLabel)
        ]
        for (identifier, scope, label) in targets {
            let vc = try makeTemperaturePopover(scope: scope)
            let segue = UIStoryboardSegue(identifier: "set_target_temp_" + identifier, source: panel, destination: vc)
            panel.prepare(for: segue, sender: nil)
            XCTAssertEqual(vc.targetTempScope, scope)
            XCTAssertEqual(vc.temperatureTitle, label?.text)
        }
    }

    func testValidationAndPresetsPreservedAcrossScopes() throws {
        // Bed scope: valid range 0..<150.
        let bedVC = try makeTemperaturePopover(scope: .bed)
        host(bedVC, size: CGSize(width: 320, height: 290))
        XCTAssertFalse(bedVC.setButton.isEnabled)

        bedVC.targetTempField.text = "0"
        bedVC.tempChanged(bedVC.targetTempField!)
        XCTAssertTrue(bedVC.setButton.isEnabled)

        bedVC.targetTempField.text = "149"
        bedVC.tempChanged(bedVC.targetTempField!)
        XCTAssertTrue(bedVC.setButton.isEnabled)

        bedVC.targetTempField.text = "150"
        bedVC.tempChanged(bedVC.targetTempField!)
        XCTAssertFalse(bedVC.setButton.isEnabled)

        bedVC.targetTempField.text = "-5"
        bedVC.tempChanged(bedVC.targetTempField!)
        XCTAssertFalse(bedVC.setButton.isEnabled)

        bedVC.targetTempField.text = "abc"
        bedVC.tempChanged(bedVC.targetTempField!)
        XCTAssertFalse(bedVC.setButton.isEnabled)

        // Tool0 scope: valid range 0..<500.
        let toolVC = try makeTemperaturePopover(scope: .tool0)
        host(toolVC, size: CGSize(width: 320, height: 290))

        toolVC.targetTempField.text = "210"
        toolVC.tempChanged(toolVC.targetTempField!)
        XCTAssertTrue(toolVC.setButton.isEnabled)

        toolVC.targetTempField.text = "499"
        toolVC.tempChanged(toolVC.targetTempField!)
        XCTAssertTrue(toolVC.setButton.isEnabled)

        toolVC.targetTempField.text = "500"
        toolVC.tempChanged(toolVC.targetTempField!)
        XCTAssertFalse(toolVC.setButton.isEnabled)

        // Chamber scope: presets are 50 and 70.
        let chamberVC = try makeTemperaturePopover(scope: .chamber)
        host(chamberVC, size: CGSize(width: 320, height: 290))
        XCTAssertTrue(chamberVC.button1.configuration?.title?.contains("50 °C") == true)
        XCTAssertTrue(chamberVC.button2.configuration?.title?.contains("70 °C") == true)
    }

    func testCustomSinglePresetAndLockAtAccessibilitySize() throws {
        let printerID = try insertPrinter(defaultPrinter: true, hostname: "http://printer.local")
        let printer = try XCTUnwrap(printerManager.getDefaultPrinter())
        XCTAssertEqual(printer.objectID, printerID)
        printer.bedTemps = [67]
        try persistentContainer.viewContext.save()
        let vc = try makeTemperaturePopover(scope: .bed)
        vc.printerManager = printerManager
        host(vc, size: CGSize(width: 375, height: 700))
        applyContentSizeCategory(.accessibilityMedium, to: vc)
        try fitPopover(vc)

        XCTAssertTrue(vc.button1.configuration?.title?.contains("67 °C") == true)
        XCTAssertFalse(vc.button1.isHidden)
        XCTAssertTrue(vc.button2.isHidden)
        XCTAssertEqual(vc.button2.bounds.height, 0, accuracy: 0.5)

        let lockKey = "APP_CONFIGURATION_LOCKED"
        let previous = UserDefaults.standard.object(forKey: lockKey)
        defer { UserDefaults.standard.set(previous, forKey: lockKey) }
        UserDefaults.standard.set(true, forKey: lockKey)
        vc.viewWillAppear(false)
        vc.targetTempField.text = "60"
        vc.targetTempField.sendActions(for: .editingChanged)
        XCTAssertFalse(vc.offButton.isEnabled)
        XCTAssertFalse(vc.setButton.isEnabled)
        XCTAssertFalse(vc.button1.isEnabled)
    }

    func testTemperaturePopoverUnwindsToTheCorrectPrinterCommand() throws {
        let appDelegate = try XCTUnwrap(UIApplication.shared.delegate as? AppDelegate)
        let previousPrinterManager = appDelegate.printerManager
        // Storyboard popovers resolve their presets through the app delegate.
        appDelegate.printerManager = printerManager
        defer { appDelegate.printerManager = previousPrinterManager }

        let storyboard = UIStoryboard(name: "Main", bundle: Bundle(for: PanelViewController.self))
        let tabs = try XCTUnwrap(storyboard.instantiateInitialViewController() as? UITabBarController)
        let navigation = try XCTUnwrap(tabs.viewControllers?.first as? UINavigationController)
        let panel = try XCTUnwrap(navigation.viewControllers.first as? PanelViewController)
        let configuration = AppConfiguration()
        let client = TemperatureClient(printerManager: printerManager, appConfiguration: configuration)
        defer { configuration.remove(appConfigurationDelegate: client) }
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
            tabs.dismiss(animated: false)
            window.isHidden = true
            previousWindow?.makeKey()
        }

        panel.loadViewIfNeeded()
        let subpanels = try XCTUnwrap(panel.subpanelsViewController)
        subpanels.loadViewIfNeeded()
        waitUntil { subpanels.currentSubpanelViewController() is PrinterSubpanelViewController }
        let subpanel = try XCTUnwrap(subpanels.currentSubpanelViewController() as? PrinterSubpanelViewController)
        func presentedController() -> UIViewController? {
            subpanel.presentedViewController ?? panel.presentedViewController ?? navigation.presentedViewController ?? tabs.presentedViewController
        }
        func open(_ heater: String) throws -> SetTargetTempViewController {
            subpanel.performSegue(withIdentifier: "set_target_temp_" + heater, sender: nil)
            let vc = try XCTUnwrap(presentedController() as? SetTargetTempViewController)
            waitUntil { vc.viewIfLoaded?.window != nil && !vc.isBeingPresented }
            return vc
        }

        let bed = try open("bed")
        XCTAssertTrue(bed.popoverPresentationController?.permittedArrowDirections.contains(.right) == true)
        applyContentSizeCategory(.large, to: bed)
        bed.targetTempField.text = "63"
        bed.targetTempField.sendActions(for: .editingChanged)
        applyContentSizeCategory(.accessibilityMedium, to: bed)
        XCTAssertTrue(bed.targetTempField.becomeFirstResponder())
        bed.view.layoutIfNeeded()
        XCTAssertTrue(bed.setButton.isEnabled)
        let setRect = bed.setButton.convert(bed.setButton.bounds, to: bed.scrollView)
        if bed.footer?.superview === bed.content {
            bed.scrollView.scrollRectToVisible(setRect, animated: false)
            XCTAssertTrue(bed.scrollView.bounds.insetBy(dx: -0.5, dy: -0.5).contains(setRect))
        } else {
            XCTAssertTrue(bed.view.bounds.contains(bed.setButton.convert(bed.setButton.bounds, to: bed.view)))
        }
        bed.setButton.sendActions(for: .touchUpInside)
        waitUntil { presentedController() == nil }
        XCTAssertEqual(client.commands, [.bed(63)])

        let extruder = try open("tool0")
        XCTAssertTrue(extruder.popoverPresentationController?.permittedArrowDirections.contains(.left) == true)
        extruder.button1.sendActions(for: .touchUpInside)
        waitUntil { presentedController() == nil }
        XCTAssertEqual(client.commands.last, .tool(0, 210))

        let additionalExtruder = try open("tool4")
        additionalExtruder.button2.sendActions(for: .touchUpInside)
        waitUntil { presentedController() == nil }
        XCTAssertEqual(client.commands.last, .tool(4, 235))

        let chamber = try open("chamber")
        chamber.offButton.sendActions(for: .touchUpInside)
        waitUntil { presentedController() == nil }
        XCTAssertEqual(client.commands, [.bed(63), .tool(0, 210), .tool(4, 235), .chamber(0)])
    }

    // MARK: - Helpers

    private func makeTemperaturePopover(scope: SetTargetTempViewController.TargetScope) throws -> SetTargetTempViewController {
        let storyboard = UIStoryboard(name: "Main", bundle: Bundle(for: SetTargetTempViewController.self))
        let vc = try XCTUnwrap(storyboard.instantiateViewController(withIdentifier: "SetTargetTempViewController") as? SetTargetTempViewController)
        vc.targetTempScope = scope
        return vc
    }

    @discardableResult
    private func fitPopover(_ vc: SetTargetTempViewController) throws -> CGSize {
        let presenter = try XCTUnwrap(vc.parent)
        vc.prepareToPresent(from: presenter)
        let size = vc.preferredContentSize
        vc.view.frame = CGRect(origin: CGPoint(x: 0, y: presenter.view.safeAreaInsets.top), size: size)
        vc.view.layoutIfNeeded()
        return size
    }

    private func waitUntil(_ condition: @escaping () -> Bool) {
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
        wait(for: [ready], timeout: 5)
    }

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
                XCTFail("Expected \(type(of: viewController)) to have a parent or presentation controller")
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

}
