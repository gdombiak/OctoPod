import UIKit
import XCTest
@testable import OctoPod

final class PanelGuidanceTests: XCTestCase {

    func testFirstRunShowsPluginInstallAndAppleTVWhenPluginIsMissing() throws {
        try withDefaults { defaults in
            let messages = RemindersViewController.messages(pluginInstalled: false, defaults: defaults)
            XCTAssertEqual(messages.map(\.icon), ["bell.badge", "appletv"])
            XCTAssertEqual(messages.first?.url?.absoluteString, "https://plugins.octoprint.org/plugins/octopod/")
            XCTAssertNil(messages.last?.url)
            XCTAssertEqual(messages.last?.text, NSLocalizedString("OctoPod is also available on Apple TV.", comment: ""))

            XCTAssertEqual(RemindersViewController.messages(pluginInstalled: true, defaults: defaults).map(\.icon), ["appletv"])
        }
    }

    func testUpgradePreservesWhichRemindersAreEligible() throws {
        try withDefaults { defaults in
            defaults.set(true, forKey: "PANEL_REMINDERS_SHOWN_3_0")
            XCTAssertEqual(RemindersViewController.messages(pluginInstalled: true, defaults: defaults).map(\.icon), ["arrow.down.circle", "appletv"])
            defaults.set(true, forKey: "PANEL_REMINDERS_SHOWN_3_12")
            XCTAssertEqual(RemindersViewController.messages(pluginInstalled: true, defaults: defaults).map(\.icon), ["arrow.down.circle"])
            defaults.set(true, forKey: "PANEL_REMINDERS_SHOWN_3_2")
            XCTAssertTrue(RemindersViewController.messages(pluginInstalled: true, defaults: defaults).isEmpty)
        }
    }

    func testSpeedPopoverKeepsDefaultAndCustomSpeedActions() throws {
        let storyboard = UIStoryboard(name: "Main", bundle: Bundle(for: ExtrudeSpeedViewController.self))
        let defaultSpeed = try XCTUnwrap(storyboard.instantiateViewController(withIdentifier: "ExtrudeSpeedViewController") as? ExtrudeSpeedViewController)
        defaultSpeed.loadViewIfNeeded()
        var submitted: [Int?] = []
        defaultSpeed.onCompletion = { submitted.append($0) }

        XCTAssertTrue(defaultSpeed.defaultButton.accessibilityTraits.contains(.selected))
        XCTAssertEqual(defaultSpeed.defaultButton.configuration?.background.strokeWidth, 2)
        XCTAssertFalse(defaultSpeed.defaultButton.isSelected)
        defaultSpeed.proceedButton.sendActions(for: .touchUpInside)
        defaultSpeed.proceedButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(submitted, [nil])
        XCTAssertFalse(defaultSpeed.proceedButton.isEnabled)

        let speed = try XCTUnwrap(storyboard.instantiateViewController(withIdentifier: "ExtrudeSpeedViewController") as? ExtrudeSpeedViewController)
        speed.loadViewIfNeeded()
        speed.onCompletion = { submitted.append($0) }
        speed.customButton.sendActions(for: .touchUpInside)
        XCTAssertTrue(speed.customButton.accessibilityTraits.contains(.selected))
        XCTAssertFalse(speed.defaultButton.accessibilityTraits.contains(.selected))
        XCTAssertEqual(speed.defaultButton.configuration?.background.strokeWidth, 0)
        XCTAssertEqual(speed.customButton.configuration?.background.strokeWidth, 2)
        XCTAssertEqual(speed.customButton.configuration?.background.backgroundColor, speed.theme.backgroundColor())
        XCTAssertEqual(speed.customButton.configuration?.baseForegroundColor, speed.theme.primaryContentColor())
        XCTAssertFalse(speed.proceedButton.isEnabled)
        speed.customSpeedField.text = "abc"
        speed.customSpeedField.sendActions(for: .editingChanged)
        XCTAssertFalse(speed.proceedButton.isEnabled)
        speed.proceedButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(submitted, [nil])
        speed.customSpeedField.text = "4000"
        speed.customSpeedField.sendActions(for: .editingChanged)
        XCTAssertEqual(speed.customSpeedField.text, "3000")
        XCTAssertTrue(speed.proceedButton.isEnabled)
        speed.proceedButton.sendActions(for: .touchUpInside)
        speed.proceedButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(submitted, [nil, 3000])

        speed.defaultButton.sendActions(for: .touchUpInside)
        XCTAssertTrue(speed.defaultButton.accessibilityTraits.contains(.selected))
        XCTAssertEqual(speed.customSpeedField.text, "3000")
    }

    func testSpeedPopoverScrollsProceedInAConstrainedViewport() throws {
        let storyboard = UIStoryboard(name: "Main", bundle: Bundle(for: ExtrudeSpeedViewController.self))
        let speed = try XCTUnwrap(storyboard.instantiateViewController(withIdentifier: "ExtrudeSpeedViewController") as? ExtrudeSpeedViewController)
        speed.loadViewIfNeeded()
        speed.view.frame = CGRect(x: 0, y: 0, width: 260, height: 120)
        speed.view.layoutIfNeeded()

        XCTAssertTrue(speed.proceedButton.superview === speed.content)
        XCTAssertGreaterThan(speed.scrollView.contentSize.height, speed.scrollView.bounds.height)
    }

    func testSpeedPopoverPinsProceedWhenOnlyTheInputFitsInTheBody() throws {
        let speed = ExtrudeSpeedViewController()
        speed.loadViewIfNeeded()
        speed.view.frame = CGRect(x: 0, y: 0, width: 340, height: 160)
        speed.view.layoutIfNeeded()

        XCTAssertTrue(speed.proceedButton.superview === speed.view)
        XCTAssertTrue(speed.view.bounds.contains(speed.proceedButton.frame))
        XCTAssertGreaterThanOrEqual(speed.scrollView.bounds.height, speed.customSpeedField.bounds.height + 12)
    }

    func testSpeedSelectionUsesNeutralFillInDarkAndOrangeThemes() throws {
        let originalTheme = Theme.currentTheme()
        defer { Theme.switchTheme(choice: originalTheme) }
        let storyboard = UIStoryboard(name: "Main", bundle: Bundle(for: ExtrudeSpeedViewController.self))

        for theme in [Theme.ThemeChoice.Dark, .Orange] {
            Theme.switchTheme(choice: theme)
            let speed = try XCTUnwrap(storyboard.instantiateViewController(withIdentifier: "ExtrudeSpeedViewController") as? ExtrudeSpeedViewController)
            speed.loadViewIfNeeded()
            for button in [speed.defaultButton, speed.customButton] {
                button.sendActions(for: .touchUpInside)
                let configuration = try XCTUnwrap(button.configuration)
                XCTAssertTrue(button.accessibilityTraits.contains(.selected))
                XCTAssertFalse(button.isSelected)
                XCTAssertEqual(configuration.background.strokeColor, theme.tintColor())
                XCTAssertEqual(configuration.background.strokeWidth, 2)
                XCTAssertEqual(configuration.background.backgroundColor, theme.backgroundColor())
                XCTAssertEqual(configuration.baseForegroundColor, theme.primaryContentColor())
            }
        }
    }

    func testStoryboardTipsFitTheirTextAtLargerSizes() throws {
        guard #available(iOS 17, *) else {
            throw XCTSkip("This test uses per-controller Dynamic Type overrides")
        }
        let storyboard = UIStoryboard(name: "Main", bundle: Bundle(for: PanelTipViewController.self))
        let presenter = UIViewController()
        presenter.view.frame = CGRect(x: 0, y: 0, width: 320, height: 500)

        for identifier in ["TemperatureTip", "SwitchPrintersTip"] {
            let normal = try XCTUnwrap(storyboard.instantiateViewController(withIdentifier: identifier) as? PanelTipViewController)
            let larger = try XCTUnwrap(storyboard.instantiateViewController(withIdentifier: identifier) as? PanelTipViewController)
            normal.traitOverrides.preferredContentSizeCategory = .large
            larger.traitOverrides.preferredContentSizeCategory = .accessibilityMedium
            normal.prepareToPresent(from: presenter)
            larger.prepareToPresent(from: presenter)

            XCTAssertLessThan(larger.preferredContentSize.width, presenter.view.bounds.width)
            XCTAssertGreaterThan(larger.preferredContentSize.height, normal.preferredContentSize.height)

            larger.view.frame.size = larger.preferredContentSize
            larger.view.layoutIfNeeded()
            let row = try XCTUnwrap(larger.content.arrangedSubviews.first as? UIStackView)
            let label = try XCTUnwrap(row.arrangedSubviews.compactMap { $0 as? UILabel }.first)
            let close = try XCTUnwrap(row.arrangedSubviews.compactMap { $0 as? UIButton }.first)
            XCTAssertFalse(label.text?.isEmpty ?? true)
            XCTAssertGreaterThanOrEqual(label.bounds.height, label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude)).height)
            XCTAssertGreaterThanOrEqual(close.bounds.width, 44)
        }
    }

    func testConnectionErrorOpensFromItsButtonAndCanBeDismissed() throws {
        let storyboard = UIStoryboard(name: "Main", bundle: Bundle(for: PanelViewController.self))
        let tabs = try XCTUnwrap(storyboard.instantiateInitialViewController() as? UITabBarController)
        let navigation = try XCTUnwrap(tabs.viewControllers?.first as? UINavigationController)
        let panel = try XCTUnwrap(navigation.viewControllers.first as? PanelViewController)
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
        window.layoutIfNeeded()

        let reason = "Could not connect to the server"
        panel.notRefreshingReason = reason
        panel.notRefreshingButton.isHidden = false
        panel.notRefreshingButton.sendActions(for: .touchUpInside)

        let presented = panel.presentedViewController ?? navigation.presentedViewController ?? tabs.presentedViewController
        let details = try XCTUnwrap(presented as? NotRefreshingReasonViewController)
        let appeared = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            details.viewIfLoaded?.window != nil && !details.isBeingPresented
        }, object: nil)
        wait(for: [appeared], timeout: 5)
        XCTAssertTrue(details.popoverPresentationController?.sourceView === panel.notRefreshingButton)
        let message = try XCTUnwrap(details.content.arrangedSubviews.last as? UILabel)
        XCTAssertEqual(message.text, reason)
        let dismiss = try XCTUnwrap(details.footer as? UIButton)
        XCTAssertEqual(dismiss.configuration?.title, NSLocalizedString("Dismiss", comment: ""))
        XCTAssertGreaterThanOrEqual(dismiss.bounds.height, 44)
        XCTAssertLessThanOrEqual(details.preferredContentSize.width, 340)

        if #available(iOS 17, *) {
            details.traitOverrides.preferredContentSizeCategory = .large
            details.updateTraitsIfNeeded()
            let initialTextSize = message.font.pointSize
            details.traitOverrides.preferredContentSizeCategory = .accessibilityMedium
            details.updateTraitsIfNeeded()
            details.view.layoutIfNeeded()
            XCTAssertGreaterThan(message.font.pointSize, initialTextSize)
            XCTAssertGreaterThanOrEqual(dismiss.bounds.height, 44)
        }

        let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            details.presentingViewController == nil
        }, object: nil)
        dismiss.sendActions(for: .primaryActionTriggered)
        wait(for: [dismissed], timeout: 5)
        XCTAssertNil(panel.presentedViewController ?? navigation.presentedViewController ?? tabs.presentedViewController)
    }

    func testPluginUpdatePopoverFitsOneUpdateAndRemindLaterDismisses() throws {
        let storyboard = UIStoryboard(name: "Main", bundle: Bundle(for: PanelViewController.self))
        let tabs = try XCTUnwrap(storyboard.instantiateInitialViewController() as? UITabBarController)
        let navigation = try XCTUnwrap(tabs.viewControllers?.first as? UINavigationController)
        let panel = try XCTUnwrap(navigation.viewControllers.first as? PanelViewController)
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
        window.layoutIfNeeded()

        panel.updatesAvailable = [.init(pluginName: "Bed Visualizer", version: "1.1.5")]
        panel.performSegue(withIdentifier: "updates_available", sender: panel)
        let presented = panel.presentedViewController ?? navigation.presentedViewController ?? tabs.presentedViewController
        let updates = try XCTUnwrap(presented as? PluginUpdatesViewController)
        let appeared = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            updates.viewIfLoaded?.window != nil && !updates.isBeingPresented
        }, object: nil)
        wait(for: [appeared], timeout: 5)
        updates.view.layoutIfNeeded()

        let popover = try XCTUnwrap(updates.popoverPresentationController)
        let bar = navigation.navigationBar
        XCTAssertTrue(popover.sourceView === bar)
        XCTAssertEqual(popover.sourceRect.maxY, bar.bounds.maxY, accuracy: 0.5)
        let oneUpdate = try XCTUnwrap(updates.content.arrangedSubviews.last as? UIStackView)
        XCTAssertEqual(oneUpdate.arrangedSubviews.compactMap { ($0 as? UILabel)?.text }, ["Bed Visualizer", "1.1.5"])

        let actions = try XCTUnwrap(updates.footer as? UIStackView)
        let buttons = actions.arrangedSubviews.compactMap { $0 as? UIButton }
        XCTAssertEqual(buttons.count, 2)
        for button in buttons {
            XCTAssertGreaterThanOrEqual(button.bounds.height, 44)
            XCTAssertTrue(updates.view.bounds.contains(button.convert(button.bounds, to: updates.view)))
        }
        XCTAssertLessThan(actions.frame.minY - updates.content.convert(updates.content.bounds, to: updates.view).maxY, 24)
        let ignore = try XCTUnwrap(buttons.first)
        XCTAssertTrue(ignore.actions(forTarget: updates, forControlEvent: .touchUpInside)?.contains("ignoreClicked:") == true)

        let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            updates.presentingViewController == nil
        }, object: nil)
        try XCTUnwrap(buttons.last).sendActions(for: .touchUpInside)
        wait(for: [dismissed], timeout: 5)
    }

    func testLongPluginUpdateListScrollsAtLargerTextSizes() throws {
        guard #available(iOS 17, *) else {
            throw XCTSkip("This test uses per-controller Dynamic Type overrides")
        }
        let storyboard = UIStoryboard(name: "Main", bundle: Bundle(for: PluginUpdatesViewController.self))
        let updates = try XCTUnwrap(storyboard.instantiateViewController(withIdentifier: "PluginUpdatesViewController") as? PluginUpdatesViewController)
        updates.availableUpdates = (1...10).map {
            .init(pluginName: "Plugin \($0) with a longer display name", version: "1.1.5-rc.1")
        }
        let presenter = UIViewController()
        presenter.view.frame = CGRect(x: 0, y: 0, width: 320, height: 475)
        updates.traitOverrides.preferredContentSizeCategory = .accessibilityMedium
        updates.prepareToPresent(from: presenter)
        updates.view.frame.size = updates.preferredContentSize
        updates.view.layoutIfNeeded()

        let scrollView = try XCTUnwrap(updates.content.superview as? UIScrollView)
        XCTAssertEqual(updates.content.arrangedSubviews.count, 11)
        XCTAssertGreaterThan(scrollView.contentSize.height, scrollView.bounds.height)
        XCTAssertLessThan(updates.preferredContentSize.height, presenter.view.bounds.height)
        let footer = try XCTUnwrap(updates.footer as? UIStackView)
        XCTAssertEqual(footer.axis, .vertical)
        let buttons = footer.arrangedSubviews.compactMap { $0 as? UIButton }
        XCTAssertEqual(buttons.count, 2)
        for button in buttons {
            XCTAssertGreaterThanOrEqual(button.bounds.height, 44)
            XCTAssertTrue(updates.view.bounds.contains(button.convert(button.bounds, to: updates.view)))
            XCTAssertFalse(button.configuration?.title?.isEmpty ?? true)
        }

        let titles = buttons.map { $0.configuration?.title }
        updates.traitOverrides.preferredContentSizeCategory = .large
        updates.updateTraitsIfNeeded()
        XCTAssertEqual(footer.axis, .horizontal)
        XCTAssertEqual(buttons.map { $0.configuration?.title }, titles)
        updates.traitOverrides.preferredContentSizeCategory = .accessibilityMedium
        updates.updateTraitsIfNeeded()
        XCTAssertEqual(footer.axis, .vertical)
        XCTAssertEqual(buttons.map { $0.configuration?.title }, titles)
    }

    private func withDefaults(_ test: (UserDefaults) -> Void) throws {
        let suite = "PanelGuidanceTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        test(defaults)
    }
}
