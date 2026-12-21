import UIKit
import XCTest
@testable import OctoPod

final class PanelLayoutMatrixTests: PrinterManagerTestCase {
    private let storyboard = UIStoryboard(name: "Main", bundle: Bundle(for: PanelViewController.self))
    static let textSizes: [UIContentSizeCategory] = [
        .extraSmall, .small, .medium, .large, .extraLarge, .extraExtraLarge, .extraExtraExtraLarge,
        .accessibilityMedium, .accessibilityLarge, .accessibilityExtraLarge,
        .accessibilityExtraExtraLarge, .accessibilityExtraExtraExtraLarge
    ]

    private struct Layout {
        let name: String
        let device: CGSize
        let popoverWidth: CGFloat
    }

    private let layouts = [
        Layout(name: "compact portrait", device: CGSize(width: 375, height: 667), popoverWidth: 320),
        Layout(name: "side-anchored portrait", device: CGSize(width: 402, height: 874), popoverWidth: 263),
        Layout(name: "compact landscape", device: CGSize(width: 667, height: 375), popoverWidth: 320),
        Layout(name: "iPad portrait", device: CGSize(width: 834, height: 1194), popoverWidth: 340),
        Layout(name: "iPad landscape", device: CGSize(width: 1194, height: 834), popoverWidth: 340)
    ]

    func testPanelPopoversAtEveryTextSize() throws {
        guard #available(iOS 17, *) else { throw XCTSkip("Requires per-controller Dynamic Type overrides") }
        let locale = try XCTUnwrap(Bundle(for: PanelViewController.self).preferredLocalizations.first)
        print("Panel layout matrix localization: \(locale)")
        _ = try insertPrinter(defaultPrinter: true, hostname: "http://test.local")
        _ = try insertPrinter(defaultPrinter: false, hostname: "http://test.local/octoprint/printer/second")
        let tabs = try XCTUnwrap(storyboard.instantiateInitialViewController() as? UITabBarController)
        let navigation = try XCTUnwrap(tabs.viewControllers?.first as? UINavigationController)
        let panel = try XCTUnwrap(navigation.viewControllers.first as? PanelViewController)
        panel.printerManager = printerManager
        panel.loadViewIfNeeded()
        panel.printerSelectButton.title = "Test printer"

        let defaultsName = "OctoPod.PanelLayoutMatrix.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: defaultsName))
        defer { defaults.removePersistentDomain(forName: defaultsName) }
        let client = LayerNotificationFixture(printerManager: printerManager, appConfiguration: AppConfiguration())
        let identifiers = [
            "SetTargetTempViewController", "LayerNotificationsViewController", "PluginUpdatesViewController",
            "NotRefreshingReasonViewController", "SelectDefaultPrinterViewController", "RemindersViewController",
            "TemperatureTip", "SwitchPrintersTip", "ExtrudeSpeedViewController", "FileUploadViewController",
            "ScanInstallationsViewController", "PrinterConnectionTypeViewController", "PopularGCodeViewController"
        ]

        for layout in layouts {
            let window = UIWindow(frame: CGRect(origin: .zero, size: layout.device))
            let host = UIViewController()
            window.rootViewController = host
            window.isHidden = false
            defer { window.isHidden = true }
            for identifier in identifiers {
                for size in Self.textSizes {
                    let popover = try XCTUnwrap(storyboard.instantiateViewController(withIdentifier: identifier) as? PanelGuidanceViewController)
                    switch popover {
                    case let temperature as SetTargetTempViewController:
                        temperature.printerManager = printerManager
                        temperature.targetTempScope = .tool0
                        temperature.temperatureTitle = NSLocalizedString("Extruder", comment: "")
                    case let notifications as LayerNotificationsViewController:
                        notifications.octoprintClient = client
                    case let updates as PluginUpdatesViewController:
                        updates.availableUpdates = (1...6).map { .init(pluginName: "Bed Visualizer \($0)", version: "1.1.5") }
                    case let error as NotRefreshingReasonViewController:
                        error.reason = NSLocalizedString("Could not connect to the server", comment: "")
                    case let printers as SelectDefaultPrinterViewController:
                        printers.panelViewController = panel
                    case let reminders as RemindersViewController:
                        reminders.printerManager = printerManager
                        reminders.defaults = defaults
                    default:
                        break
                    }

                    popover.traitOverrides.preferredContentSizeCategory = size
                    host.addChild(popover)
                    popover.prepareToPresent(from: host)
                    host.view.addSubview(popover.view)
                    popover.didMove(toParent: host)
                    for _ in 0..<3 {
                        let preferred = popover.preferredContentSize
                        let origin = CGPoint(x: host.view.safeAreaInsets.left, y: host.view.safeAreaInsets.top)
                        let bounds = CGSize(width: min(preferred.width, layout.popoverWidth), height: preferred.height)
                        popover.view.frame = CGRect(origin: origin, size: bounds)
                        popover.view.setNeedsLayout()
                        popover.view.layoutIfNeeded()
                    }

                    let context = "\(locale), \(layout.name), \(size.rawValue), \(identifier)"
                    XCTAssertEqual(popover.traitCollection.preferredContentSizeCategory, size, context)
                    XCTAssertGreaterThanOrEqual(popover.scrollView.bounds.height, 44, context)
                    verifyContent(in: popover.content, context: context)
                    if let footer = popover.footer, footer.superview !== popover.content {
                        XCTAssertTrue(popover.view.bounds.insetBy(dx: -1, dy: -1).contains(footer.frame), context)
                        verifyContent(in: footer, context: context)
                    }

                    popover.willMove(toParent: nil)
                    popover.view.removeFromSuperview()
                    popover.removeFromParent()
                }
            }
        }
    }

    func testLocalizedPrinterSetupErrorFitsAtEveryTextSize() throws {
        guard #available(iOS 17, *) else { throw XCTSkip("Requires per-controller Dynamic Type overrides") }
        let locale = try XCTUnwrap(Bundle(for: AppKeyViewController.self).preferredLocalizations.first)
        let message = NSLocalizedString("Invalid printer URL. Enter a valid HTTP or HTTPS address before opening OctoPrint.", comment: "")
        let hostnameRow = IndexPath(row: 1, section: 0)
        let usernameRow = IndexPath(row: 0, section: 1)
        let statusRow = IndexPath(row: 0, section: 4)

        for layout in layouts {
            let form = try XCTUnwrap(storyboard.instantiateViewController(withIdentifier: "AppKeyViewController") as? AppKeyViewController)
            form.printerManager = printerManager
            let window = UIWindow(frame: CGRect(origin: .zero, size: layout.device))
            let navigation = UINavigationController(rootViewController: form)
            window.rootViewController = navigation
            navigation.view.frame = window.bounds
            window.makeKeyAndVisible()
            defer { window.isHidden = true }
            form.loadViewIfNeeded()
            window.layoutIfNeeded()
            let table = try XCTUnwrap(form.tableView)
            let hostname = try XCTUnwrap(form.hostnameField)
            let inlineError = try XCTUnwrap(form.urlErrorMessageLabel)
            XCTAssertFalse(inlineError.isAccessibilityElement)
            XCTAssertEqual(hostname.superview?.accessibilityElements as? [UIView], [hostname])

            for size in Self.textSizes {
                form.traitOverrides.preferredContentSizeCategory = size
                hostname.text = "invalid"
                form.openSafariOnOctoPrint()
                window.layoutIfNeeded()
                table.scrollToRow(at: statusRow, at: .middle, animated: false)
                table.layoutIfNeeded()

                let context = "\(locale), \(layout.name), \(size.rawValue)"
                let label = try XCTUnwrap(form.requestStatusLabel)
                let cell = try XCTUnwrap(table.cellForRow(at: statusRow))
                XCTAssertEqual(label.text, message, context)
                XCTAssertEqual(label.numberOfLines, 0, context)
                XCTAssertTrue(label.adjustsFontForContentSizeCategory, context)
                verifyText(label, context: context)
                let labelFrame = label.convert(label.bounds, to: cell.contentView)
                XCTAssertTrue(cell.contentView.bounds.insetBy(dx: -1, dy: -1).contains(labelFrame), context)

                table.scrollToRow(at: hostnameRow, at: .top, animated: false)
                table.layoutIfNeeded()
                let hostnameCell = try XCTUnwrap(table.cellForRow(at: hostnameRow))
                XCTAssertFalse(inlineError.isHidden, context)
                XCTAssertTrue(inlineError.isAccessibilityElement, context)
                XCTAssertEqual(hostname.superview?.accessibilityElements as? [UIView], [hostname, inlineError], context)
                verifyText(inlineError, context: context)
                let errorFrame = inlineError.convert(inlineError.bounds, to: hostnameCell.contentView)
                let fieldFrame = hostname.convert(hostname.bounds, to: hostnameCell.contentView)
                XCTAssertEqual(errorFrame.minX, fieldFrame.minX, accuracy: 0.5, context)
                XCTAssertGreaterThan(errorFrame.minY, fieldFrame.maxY, context)
                XCTAssertTrue(hostnameCell.contentView.bounds.insetBy(dx: -0.5, dy: -0.5).contains(errorFrame), context)
                let heightWithError = table.rectForRow(at: hostnameRow).height
                hostname.text = "http://octopi.local"
                hostname.sendActions(for: .editingChanged)
                table.layoutIfNeeded()
                XCTAssertTrue(inlineError.isHidden, context)
                XCTAssertFalse(inlineError.isAccessibilityElement, context)
                XCTAssertEqual(hostname.superview?.accessibilityElements as? [UIView], [hostname], context)
                let compactHeight = table.rectForRow(at: hostnameRow).height
                XCTAssertEqual(compactHeight, table.rectForRow(at: usernameRow).height, accuracy: 0.5, context)
                XCTAssertLessThan(compactHeight, heightWithError, context)
            }
        }
    }

    @available(iOS 17, *)
    private func verifyContent(in view: UIView, context: String) {
        guard !view.isHidden, !(view is UITableView) else { return }
        if let button = view as? UIButton {
            XCTAssertGreaterThanOrEqual(button.bounds.height + 1, 44, context)
            if let label = button.titleLabel, label.bounds.width > 1, !(label.text?.isEmpty ?? true) {
                verifyText(label, context: context)
            }
            for row in button.subviews.compactMap({ $0 as? UIStackView }) {
                verifyContent(in: row, context: context)
            }
            return
        }
        if let label = view as? UILabel, !(label.text?.isEmpty ?? true) {
            verifyText(label, context: context)
        }
        if let field = view as? UITextField {
            XCTAssertGreaterThanOrEqual(field.bounds.height + 1, max(field.font?.lineHeight ?? 0, 44), context)
            XCTAssertGreaterThanOrEqual(field.bounds.width + 1, 44, context)
        }
        for subview in view.subviews {
            verifyContent(in: subview, context: context)
        }
    }

    private func verifyText(_ label: UILabel, context: String) {
        let fitting = label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude))
        XCTAssertGreaterThan(label.bounds.width, 1, context)
        XCTAssertGreaterThanOrEqual(label.bounds.height + 1, fitting.height,
                                    "\(context): \(label.text ?? "")")
    }
}

final class LayerNotificationFixture: OctoPrintClient {
    var existingLayers = ["18", "3", "27"]
    var commands: [(layer: String, add: Bool)] = []
    var statusCode = 200
    var holdLayerList = false
    var pendingLayerList: (() -> Void)?
    var holdLayerChanges = false
    var pendingLayerChange: (() -> Void)?

    override func connectToServer(printer: Printer) {}

    private func response(_ code: Int) -> HTTPURLResponse {
        HTTPURLResponse(url: URL(string: "http://test.local/plugin/octopod")!,
                        statusCode: code, httpVersion: nil, headerFields: nil)!
    }

    override func getLayerNotifications(callback: @escaping ([String]?, Error?, HTTPURLResponse) -> Void) {
        if holdLayerList {
            let layers = existingLayers
            let response = response(200)
            pendingLayerList = { callback(layers, nil, response) }
        } else {
            callback(existingLayers, nil, response(200))
        }
    }

    override func layerNotification(layer: String, add: Bool, callback: @escaping (Bool, Error?, HTTPURLResponse) -> Void) {
        commands.append((layer, add))
        let complete = { [weak self] in
            guard let self else { return }
            let succeeded = self.statusCode == 200
            if succeeded {
                if add {
                    self.existingLayers.append(layer)
                } else if let index = self.existingLayers.firstIndex(of: layer) {
                    self.existingLayers.remove(at: index)
                }
            }
            callback(succeeded, nil, self.response(succeeded ? 204 : self.statusCode))
        }
        if holdLayerChanges {
            pendingLayerChange = complete
        } else {
            complete()
        }
    }
}
