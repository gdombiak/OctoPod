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
            SetTargetTempViewController.self,
            PSUControlViewController.self,
            FileDetailsViewController.self,
            FileUploadViewController.self,
            AppKeyViewController.self,
            AddOctoEverywherePrinterViewController.self,
            AddTSDPrinterViewController.self,
            PrinterConnectionTypeTableViewController.self
        ]
        for type in plainStaticTypes {
            XCTAssertEqual(class_getMethodImplementation(type, headerSelector), uiKitHeaderIMP,
                           "\(type) should inherit UIKit's native heightForHeaderInSection:")
            XCTAssertEqual(class_getMethodImplementation(type, footerSelector), uiKitFooterIMP,
                           "\(type) should inherit UIKit's native heightForFooterInSection:")
        }

        // Subclasses that override only heightForHeaderInSection keep UIKit's native footer.
        for type in [ExtrudeSpeedViewController.self, PrinterDetailsViewController.self] as [ThemedStaticUITableViewController.Type] {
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

    func testSetTargetTempPlainStaticTableHasNoPhantomFooter() throws {
        let panel = try instantiateStoryboardViewController("PrinterSubpanelViewController", as: PrinterSubpanelViewController.self)
        host(panel, size: CGSize(width: 375, height: 667))

        panel.performSegue(withIdentifier: "set_target_temp_bed", sender: nil)
        let vc = try XCTUnwrap((panel.presentedViewController ?? panel.parent?.presentedViewController) as? SetTargetTempViewController)
        (panel.parent ?? panel).dismiss(animated: false)
        host(vc, size: CGSize(width: 300, height: 115))
        let table = try XCTUnwrap(vc.tableView)

        XCTAssertEqual(table.style, .plain)
        XCTAssertEqual(table.sectionHeaderHeight, 28)
        XCTAssertEqual(table.sectionFooterHeight, 28)
        XCTAssertEqual(table.numberOfSections, 1)
        XCTAssertNil(vc.tableView(table, titleForHeaderInSection: 0))
        XCTAssertNil(vc.tableView(table, titleForFooterInSection: 0))

        table.layoutIfNeeded()

        let currentRowsHeight = totalRowsHeight(in: table, section: 0)
        XCTAssertGreaterThan(currentRowsHeight, 0)
        XCTAssertEqual(table.rectForHeader(inSection: 0).height, 0, accuracy: 0.5)
        XCTAssertEqual(table.rectForFooter(inSection: 0).height, 0, accuracy: 0.5)
        XCTAssertEqual(table.contentSize.height, currentRowsHeight, accuracy: 0.5,
                       "SetTargetTempViewController must not be inflated by a phantom footer at any Dynamic Type size")

        applyContentSizeCategory(.large, to: vc)
        table.reloadData()
        table.layoutIfNeeded()

        let defaultRowsHeight = totalRowsHeight(in: table, section: 0)
        XCTAssertEqual(defaultRowsHeight, 114, accuracy: 0.5)
        XCTAssertEqual(table.rectForHeader(inSection: 0).height, 0, accuracy: 0.5)
        XCTAssertEqual(table.rectForFooter(inSection: 0).height, 0, accuracy: 0.5)
        XCTAssertEqual(table.contentSize.height, defaultRowsHeight, accuracy: 0.5,
                       "SetTargetTempViewController must not be inflated from 114pt to 142pt by a phantom footer")
    }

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

    func testFileUploadPopoverContentSizeHasNoPhantomFooter() throws {
        // 1. At the simulator's ambient Dynamic Type size (including accessibility sizes),
        // verify the 1pt storyboard footer collapses to 0 and does not inflate table contentSize.
        let (ambientTabBar, ambientFilesVC) = try findTabController(FilesTreeViewController.self)
        host(ambientTabBar, size: CGSize(width: 375, height: 667))

        ambientFilesVC.performSegue(withIdentifier: "gotoUploadLocation", sender: nil)
        let ambientVC = try XCTUnwrap(presentedViewController(from: ambientFilesVC, tabBar: ambientTabBar) as? FileUploadViewController)

        // Before viewDidAppear runs, preferredContentSize comes from Main.storyboard (89pt).
        XCTAssertEqual(ambientVC.preferredContentSize.height, 89, accuracy: 0.01)

        if let coordinator = ambientVC.transitionCoordinator {
            let appeared = expectation(description: "FileUploadViewController popover presentation finished")
            coordinator.animate(alongsideTransition: nil) { _ in
                appeared.fulfill()
            }
            wait(for: [appeared], timeout: 2)
        }

        let ambientTable = try XCTUnwrap(ambientVC.tableView)
        ambientTable.layoutIfNeeded()

        XCTAssertEqual(ambientTable.style, .plain)
        XCTAssertEqual(ambientTable.sectionHeaderHeight, 20)
        XCTAssertEqual(ambientTable.sectionFooterHeight, 1)
        XCTAssertEqual(ambientTable.numberOfSections, 1)
        XCTAssertNil(ambientVC.tableView(ambientTable, titleForHeaderInSection: 0))
        XCTAssertNil(ambientVC.tableView(ambientTable, titleForFooterInSection: 0))

        let ambientHeaderRect = ambientTable.rectForHeader(inSection: 0)
        let ambientFooterRect = ambientTable.rectForFooter(inSection: 0)
        let ambientRowsHeight = totalRowsHeight(in: ambientTable, section: 0)

        XCTAssertGreaterThan(ambientRowsHeight, 0)
        XCTAssertEqual(ambientHeaderRect.height, 0, accuracy: 0.01)
        XCTAssertEqual(ambientFooterRect.height, 0, accuracy: 0.01)
        XCTAssertEqual(ambientTable.contentSize.height, ambientRowsHeight, accuracy: 0.01)

        // 2. At default (.large) text size, both rows fit inside the initial 89pt popover so
        // viewDidAppear's preferredContentSize.height reflects the settled rows with no 1pt footer.
        if !ambientVC.traitCollection.preferredContentSizeCategory.isAccessibilityCategory {
            XCTAssertEqual(ambientVC.preferredContentSize.height, ambientTable.contentSize.height, accuracy: 0.01)
            XCTAssertEqual(ambientVC.preferredContentSize.height, ambientRowsHeight, accuracy: 0.01)
        } else {
            let (defaultTabBar, defaultFilesVC) = try findTabController(FilesTreeViewController.self)
            host(defaultTabBar, size: CGSize(width: 375, height: 667))
            applyContentSizeCategory(.large, to: defaultTabBar)

            defaultFilesVC.performSegue(withIdentifier: "gotoUploadLocation", sender: nil)
            let defaultVC = try XCTUnwrap(presentedViewController(from: defaultFilesVC, tabBar: defaultTabBar) as? FileUploadViewController)
            applyContentSizeCategory(.large, to: defaultVC)
            if let coordinator = defaultVC.transitionCoordinator {
                let appeared = expectation(description: "Default-size FileUploadViewController popover presentation finished")
                coordinator.animate(alongsideTransition: nil) { _ in
                    appeared.fulfill()
                }
                wait(for: [appeared], timeout: 2)
            }

            let defaultTable = try XCTUnwrap(defaultVC.tableView)
            defaultTable.layoutIfNeeded()
            let defaultRowsHeight = totalRowsHeight(in: defaultTable, section: 0)
            XCTAssertEqual(defaultTable.rectForHeader(inSection: 0).height, 0, accuracy: 0.01)
            XCTAssertEqual(defaultTable.rectForFooter(inSection: 0).height, 0, accuracy: 0.01)
            XCTAssertEqual(defaultTable.contentSize.height, defaultRowsHeight, accuracy: 0.01)
            XCTAssertEqual(defaultVC.preferredContentSize.height, defaultTable.contentSize.height, accuracy: 0.01)
            XCTAssertEqual(defaultVC.preferredContentSize.height, defaultRowsHeight, accuracy: 0.01)
        }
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
            XCTAssertEqual(detailsTable.rectForHeader(inSection: section).height, detailsTable.sectionHeaderHeight, accuracy: 0.5)
            XCTAssertEqual(detailsTable.rectForFooter(inSection: section).height, 18, accuracy: 0.5)
        }

        // Accessibility sizes must still grow section headers via SettingsDynamicTypeLayout.
        applyContentSizeCategory(.accessibilityExtraExtraExtraLarge, to: printerDetails)
        detailsTable.reloadData()
        detailsTable.layoutIfNeeded()

        XCTAssertTrue(printerDetails.traitCollection.preferredContentSizeCategory.isAccessibilityCategory)
        for section in 0..<detailsTable.numberOfSections {
            let title = try XCTUnwrap(printerDetails.tableView(detailsTable, titleForHeaderInSection: section))
            let expected = try XCTUnwrap(SettingsDynamicTypeLayout.height(
                for: title,
                width: detailsTable.bounds.width,
                style: .footnote))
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
