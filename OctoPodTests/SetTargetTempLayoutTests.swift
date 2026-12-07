import UIKit
import XCTest
@testable import OctoPod

/// Issue 770: SetTargetTempViewController must stay compact at default and standard
/// Dynamic Type sizes while adapting its label, text field, popover size, and
/// scrolling at Accessibility sizes and under constrained vertical space.
final class SetTargetTempLayoutTests: XCTestCase {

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

    func testDefaultAndLargestStandardTextSizesStayCompactAndUnclipped() throws {
        for category in [UIContentSizeCategory.large, .extraExtraExtraLarge] {
            let vc = try makeTemperaturePopover(scope: .bed)
            vc.newTemperatureLabel.text = "New temperature"
            host(vc, size: CGSize(width: 300, height: 115))
            applyContentSizeCategory(category, to: vc)
            vc.view.setNeedsLayout()
            vc.view.layoutIfNeeded()

            let table = try XCTUnwrap(vc.tableView)
            let targetSize = vc.preferredContentSize
            XCTAssertEqual(targetSize.width, 300, accuracy: 0.5, "Standard size \(category.rawValue) should keep 300pt width")
            XCTAssertEqual(targetSize.height, 114, accuracy: 1.0, "Standard size \(category.rawValue) should stay compact")

            resizeHost(of: vc, to: targetSize)
            table.layoutIfNeeded()

            XCTAssertEqual(table.rectForFooter(inSection: 0).height, 0, accuracy: 0.5)
            XCTAssertEqual(table.contentSize.height, 114, accuracy: 1.0)
            XCTAssertFalse(table.isScrollEnabled, "Unconstrained standard popover should not scroll")

            // Label and text field remain side-by-side without truncation.
            let labelFrame = vc.newTemperatureLabel.convert(vc.newTemperatureLabel.bounds, to: table)
            let fieldFrame = vc.targetTempField.convert(vc.targetTempField.bounds, to: table)
            XCTAssertGreaterThanOrEqual(fieldFrame.minX, labelFrame.maxX - 0.5)

            let text = try XCTUnwrap(vc.newTemperatureLabel.text)
            let singleLineWidth = ceil((text as NSString).size(withAttributes: [.font: vc.newTemperatureLabel.font!]).width)
            XCTAssertGreaterThanOrEqual(vc.newTemperatureLabel.bounds.width, singleLineWidth - 1.0,
                                        "Label should fit without truncating at \(category.rawValue)")

            let setFrame = vc.setButton.convert(vc.setButton.bounds, to: table)
            XCTAssertLessThanOrEqual(setFrame.maxY, table.bounds.maxY + 0.5)
        }
    }

    func testLongLocalizedLabelStacksWhenNeededAtStandardSizesAndKeepsSetReachable() throws {
        let frenchLabel = "Nouvelle température"

        // At default (.large), the French label still fits side-by-side cleanly.
        let defaultVC = try makeTemperaturePopover(scope: .bed)
        defaultVC.newTemperatureLabel.text = frenchLabel
        host(defaultVC, size: CGSize(width: 300, height: 115))
        applyContentSizeCategory(.large, to: defaultVC)
        defaultVC.view.setNeedsLayout()
        defaultVC.view.layoutIfNeeded()

        let defaultTable = try XCTUnwrap(defaultVC.tableView)
        let defaultSize = defaultVC.preferredContentSize
        resizeHost(of: defaultVC, to: defaultSize)
        defaultTable.layoutIfNeeded()

        XCTAssertEqual(defaultSize.width, 300, accuracy: 0.5)
        XCTAssertEqual(defaultTable.rectForFooter(inSection: 0).height, 0, accuracy: 0.5)
        XCTAssertEqual(defaultTable.contentSize.height, defaultSize.height, accuracy: 1.0)
        XCTAssertFalse(defaultTable.isScrollEnabled)
        let defaultSetFrame = defaultVC.setButton.convert(defaultVC.setButton.bounds, to: defaultTable)
        XCTAssertLessThanOrEqual(defaultSetFrame.maxY, defaultTable.bounds.maxY + 0.5)

        // At XXXL, "Nouvelle température" exceeds horizontal label space beside the 97pt field,
        // so it must stack instead of truncating while growing the popover and keeping Set reachable.
        let xxxlVC = try makeTemperaturePopover(scope: .bed)
        xxxlVC.newTemperatureLabel.text = frenchLabel
        host(xxxlVC, size: CGSize(width: 300, height: 115))
        applyContentSizeCategory(.extraExtraExtraLarge, to: xxxlVC)
        xxxlVC.view.setNeedsLayout()
        xxxlVC.view.layoutIfNeeded()

        let xxxlTable = try XCTUnwrap(xxxlVC.tableView)
        let xxxlSize = xxxlVC.preferredContentSize
        XCTAssertEqual(xxxlSize.width, 300, accuracy: 0.5)
        XCTAssertGreaterThan(xxxlSize.height, 115, "Stacked long label at XXXL must grow popover beyond 115pt")

        resizeHost(of: xxxlVC, to: xxxlSize)
        xxxlTable.layoutIfNeeded()

        XCTAssertEqual(xxxlTable.rectForHeader(inSection: 0).height, 0, accuracy: 0.5)
        XCTAssertEqual(xxxlTable.rectForFooter(inSection: 0).height, 0, accuracy: 0.5)
        XCTAssertEqual(xxxlTable.contentSize.height, xxxlSize.height, accuracy: 1.5)
        XCTAssertFalse(xxxlTable.isScrollEnabled)

        let labelFrame = xxxlVC.newTemperatureLabel.convert(xxxlVC.newTemperatureLabel.bounds, to: xxxlTable)
        let fieldFrame = xxxlVC.targetTempField.convert(xxxlVC.targetTempField.bounds, to: xxxlTable)
        XCTAssertGreaterThanOrEqual(fieldFrame.minY, labelFrame.maxY - 1.0,
                                    "Long label that overflows horizontally at XXXL should stack above the field")

        let fittedLabelSize = xxxlVC.newTemperatureLabel.sizeThatFits(
            CGSize(width: xxxlVC.newTemperatureLabel.bounds.width, height: .greatestFiniteMagnitude))
        XCTAssertGreaterThanOrEqual(xxxlVC.newTemperatureLabel.bounds.height, fittedLabelSize.height - 0.5,
                                    "Stacked French label should fit completely without truncation")

        let xxxlSetFrame = xxxlVC.setButton.convert(xxxlVC.setButton.bounds, to: xxxlTable)
        XCTAssertGreaterThanOrEqual(xxxlSetFrame.minY, 0)
        XCTAssertLessThanOrEqual(xxxlSetFrame.maxY, xxxlTable.bounds.maxY + 0.5)
    }

    func testAccessibilitySizesStackLabelGrowPopoverAndKeepSetUnclipped() throws {
        for category in [UIContentSizeCategory.accessibilityLarge, .accessibilityExtraExtraExtraLarge] {
            let vc = try makeTemperaturePopover(scope: .tool0)
            host(vc, size: CGSize(width: 340, height: 260))
            applyContentSizeCategory(category, to: vc)
            vc.view.setNeedsLayout()
            vc.view.layoutIfNeeded()

            let table = try XCTUnwrap(vc.tableView)
            let targetSize = vc.preferredContentSize
            XCTAssertGreaterThan(targetSize.height, 140, "Popover must grow beyond fixed 115pt at \(category.rawValue)")
            XCTAssertGreaterThanOrEqual(targetSize.width, 300)

            resizeHost(of: vc, to: targetSize)
            table.layoutIfNeeded()

            XCTAssertEqual(table.rectForHeader(inSection: 0).height, 0, accuracy: 0.5)
            XCTAssertEqual(table.rectForFooter(inSection: 0).height, 0, accuracy: 0.5)
            XCTAssertEqual(table.contentSize.height, targetSize.height, accuracy: 2.0)
            XCTAssertFalse(table.isScrollEnabled, "Popover hosted at its preferredContentSize should not need scrolling")

            // Stacked row 0: field is below the wrapped label.
            XCTAssertEqual(vc.newTemperatureLabel.numberOfLines, 0)
            let labelFrame = vc.newTemperatureLabel.convert(vc.newTemperatureLabel.bounds, to: table)
            let fieldFrame = vc.targetTempField.convert(vc.targetTempField.bounds, to: table)
            XCTAssertGreaterThanOrEqual(fieldFrame.minY, labelFrame.maxY - 1.0,
                                        "Field should stack beneath label at \(category.rawValue)")

            // Label height accommodates full wrapped text with no vertical clipping.
            let text = try XCTUnwrap(vc.newTemperatureLabel.text)
            let wrappedRect = (text as NSString).boundingRect(
                with: CGSize(width: vc.newTemperatureLabel.bounds.width, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: vc.newTemperatureLabel.font!],
                context: nil)
            XCTAssertGreaterThanOrEqual(vc.newTemperatureLabel.bounds.height, ceil(wrappedRect.height) - 1.0,
                                        "Full wrapped label should fit without clipping at \(category.rawValue)")

            // Preset buttons stay ordered and non-overlapping at wider accessibility width.
            let offFrame = vc.offButton.convert(vc.offButton.bounds, to: table)
            let b1Frame = vc.button1.convert(vc.button1.bounds, to: table)
            let b2Frame = vc.button2.convert(vc.button2.bounds, to: table)
            XCTAssertLessThan(offFrame.maxX, b1Frame.minX)
            if !vc.button2.isHidden {
                XCTAssertLessThan(b1Frame.maxX, b2Frame.minX)
            }

            // Set button is fully inside the popover bounds.
            let setFrame = vc.setButton.convert(vc.setButton.bounds, to: table)
            XCTAssertGreaterThanOrEqual(setFrame.minY, 0)
            XCTAssertLessThanOrEqual(setFrame.maxY, table.bounds.maxY + 0.5,
                                     "Set button must not clip at \(category.rawValue)")
        }
    }

    func testConstrainedHeightEnablesScrollingSoSetRemainsReachable() throws {
        let vc = try makeTemperaturePopover(scope: .bed)
        host(vc, size: CGSize(width: 340, height: 260))
        applyContentSizeCategory(.accessibilityExtraExtraExtraLarge, to: vc)
        vc.view.setNeedsLayout()
        vc.view.layoutIfNeeded()

        let table = try XCTUnwrap(vc.tableView)
        let fullSize = vc.preferredContentSize
        XCTAssertGreaterThan(fullSize.height, 140)

        // Simulate space constrained by the number pad keyboard or a compact height.
        let constrainedSize = CGSize(width: fullSize.width, height: 120)
        resizeHost(of: vc, to: constrainedSize)
        table.layoutIfNeeded()

        XCTAssertTrue(table.isScrollEnabled, "Scrolling must activate when content exceeds available popover height")
        table.scrollToRow(at: IndexPath(row: 2, section: 0), at: .bottom, animated: false)
        table.layoutIfNeeded()

        let visibleRect = CGRect(origin: table.contentOffset, size: table.bounds.size)
        let setFrame = vc.setButton.convert(vc.setButton.bounds, to: table)
        XCTAssertTrue(visibleRect.contains(setFrame.insetBy(dx: 0, dy: 0.5)),
                      "Scrolling must bring Set completely into the visible popover area")

        // Expanding back to full height disables unnecessary scrolling.
        resizeHost(of: vc, to: fullSize)
        table.layoutIfNeeded()
        XCTAssertFalse(table.isScrollEnabled)
    }

    func testLiveDynamicTypeChangeWhileOpenUpdatesLayoutAndPreservesInput() throws {
        let vc = try makeTemperaturePopover(scope: .bed)
        vc.newTemperatureLabel.text = "New temperature"
        host(vc, size: CGSize(width: 300, height: 115))
        applyContentSizeCategory(.large, to: vc)
        vc.view.setNeedsLayout()
        vc.view.layoutIfNeeded()

        let table = try XCTUnwrap(vc.tableView)
        let initialSize = vc.preferredContentSize
        XCTAssertEqual(initialSize.height, 114, accuracy: 1.0)

        // Simulate user typing a valid bed temperature while the popover is open.
        vc.targetTempField.text = "55"
        vc.tempChanged(vc.targetTempField!)
        XCTAssertTrue(vc.setButton.isEnabled)

        // Switch live to AX5 while open.
        applyContentSizeCategory(.accessibilityExtraExtraExtraLarge, to: vc)
        vc.view.setNeedsLayout()
        vc.view.layoutIfNeeded()

        let axSize = vc.preferredContentSize
        XCTAssertGreaterThan(axSize.height, initialSize.height + 40)
        XCTAssertEqual(vc.targetTempField.text, "55")
        XCTAssertTrue(vc.setButton.isEnabled)

        resizeHost(of: vc, to: axSize)
        table.layoutIfNeeded()
        let axLabelFrame = vc.newTemperatureLabel.convert(vc.newTemperatureLabel.bounds, to: table)
        let axFieldFrame = vc.targetTempField.convert(vc.targetTempField.bounds, to: table)
        XCTAssertGreaterThanOrEqual(axFieldFrame.minY, axLabelFrame.maxY - 1.0)

        // Switch live back to default (.large) while open.
        applyContentSizeCategory(.large, to: vc)
        vc.view.setNeedsLayout()
        vc.view.layoutIfNeeded()

        let restoredSize = vc.preferredContentSize
        XCTAssertEqual(restoredSize.width, 300, accuracy: 0.5)
        XCTAssertEqual(restoredSize.height, 114, accuracy: 1.0)
        XCTAssertEqual(vc.targetTempField.text, "55")
        XCTAssertTrue(vc.setButton.isEnabled)
    }

    func testValidationAndPresetsPreservedAcrossScopes() throws {
        // Bed scope: valid range 0..<150.
        let bedVC = try makeTemperaturePopover(scope: .bed)
        host(bedVC, size: CGSize(width: 300, height: 115))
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
        host(toolVC, size: CGSize(width: 300, height: 115))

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
        host(chamberVC, size: CGSize(width: 300, height: 115))
        XCTAssertEqual(chamberVC.button1.title(for: .normal), "50")
        XCTAssertEqual(chamberVC.button2.title(for: .normal), "70")
    }

    // MARK: - Helpers

    private func makeTemperaturePopover(scope: SetTargetTempViewController.TargetScope) throws -> SetTargetTempViewController {
        let storyboard = UIStoryboard(name: "Main", bundle: Bundle(for: PrinterSubpanelViewController.self))
        let panel = try XCTUnwrap(storyboard.instantiateViewController(withIdentifier: "PrinterSubpanelViewController") as? PrinterSubpanelViewController)
        host(panel, size: CGSize(width: 375, height: 667))

        let segueID: String
        switch scope {
        case .bed: segueID = "set_target_temp_bed"
        case .chamber: segueID = "set_target_temp_chamber"
        default: segueID = "set_target_temp_tool0"
        }
        panel.performSegue(withIdentifier: segueID, sender: nil)
        let vc = try XCTUnwrap((panel.presentedViewController ?? panel.parent?.presentedViewController) as? SetTargetTempViewController)
        (panel.parent ?? panel).dismiss(animated: false)
        vc.targetTempScope = scope
        return vc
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

    private func resizeHost(of viewController: UIViewController, to size: CGSize) {
        guard let window = viewController.view.window, let root = window.rootViewController else { return }
        window.frame = CGRect(origin: .zero, size: size)
        root.view.frame = window.bounds
        viewController.view.frame = root.view.bounds
        root.view.setNeedsLayout()
        root.view.layoutIfNeeded()
    }
}
