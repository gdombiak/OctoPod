import UIKit

class PopularGCodeViewController: PanelGuidanceViewController, UIPopoverPresentationControllerDelegate {

    private var commands: [(name: String, code: String, example: String)] = []
    private let commandsList = UIStackView()
    private let cancelButton = UIButton(type: .system)
    private weak var anchorButton: UIButton?

    var headingTitle: String?
    var selected = ""
    override var footer: UIView? { cancelButton }
    override var maximumWidth: CGFloat { usesWidePopover ? 580 : super.maximumWidth }

    private var usesWidePopover: Bool {
        let traits = anchorButton?.traitCollection ?? traitCollection
        return traits.verticalSizeClass == .compact && traits.preferredContentSizeCategory.isAccessibilityCategory
    }

    func setPresentationAnchor(_ button: UIButton) {
        anchorButton = button
        popoverPresentationController?.delegate = self
        updatePopoverAnchor()
    }

    override func viewWillLayoutSubviews() {
        updatePopoverAnchor()
        super.viewWillLayoutSubviews()
    }

    private func updatePopoverAnchor() {
        guard let popover = popoverPresentationController, let anchor = presentationAnchor() else { return }
        if popover.sourceView !== anchor.view { popover.sourceView = anchor.view }
        if popover.sourceRect != anchor.rect { popover.sourceRect = anchor.rect }
        if popover.permittedArrowDirections != anchor.arrows { popover.permittedArrowDirections = anchor.arrows }
    }

    private func presentationAnchor() -> (view: UIView, rect: CGRect, arrows: UIPopoverArrowDirection)? {
        guard let button = anchorButton, let source = button.superview else { return nil }
        let safeArea = source.safeAreaLayoutGuide.layoutFrame
        if usesWidePopover && !safeArea.isEmpty {
            return (source, CGRect(x: safeArea.midX, y: safeArea.midY, width: 1, height: 1), [])
        }
        return (source, button.convert(button.bounds, to: source), .up)
    }

    func adaptivePresentationStyle(for controller: UIPresentationController) -> UIModalPresentationStyle { .none }

    func adaptivePresentationStyle(for controller: UIPresentationController, traitCollection: UITraitCollection) -> UIModalPresentationStyle { .none }

    func popoverPresentationController(_ popoverPresentationController: UIPopoverPresentationController,
                                       willRepositionPopoverTo rect: UnsafeMutablePointer<CGRect>,
                                       in view: AutoreleasingUnsafeMutablePointer<UIView>) {
        guard let anchor = presentationAnchor() else { return }
        rect.pointee = anchor.rect
        view.pointee = anchor.view
        if popoverPresentationController.permittedArrowDirections != anchor.arrows {
            popoverPresentationController.permittedArrowDirections = anchor.arrows
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        commands = [
            (name: NSLocalizedString("Save Settings", comment: "gcode name"), code: "M500", example: "M500"),
            (name: NSLocalizedString("Restore Settings", comment: "gcode name"), code: "M501", example: "M501"),
            (name: NSLocalizedString("Report Settings", comment: "gcode name"), code: "M503", example: "M503"),

            (name: NSLocalizedString("PID Hotend autotune", comment: "gcode name"), code: "M303", example: "M303 E0 S215 C8 U1"),
            (name: NSLocalizedString("Set Hotend PID", comment: "gcode name"), code: "M301", example: "M301 D<value> I<value> P<value>"),
            (name: NSLocalizedString("PID Bed autotune", comment: "gcode name"), code: "M303", example: "M303 E-1 S60 C8 U1"),
            (name: NSLocalizedString("Set Bed PID", comment: "gcode name"), code: "M304", example: "M304 D<value> I<value> P<value>"),

            (name: NSLocalizedString("TMC Debugging", comment: "gcode name"), code: "M122", example: "M122"),
            (name: NSLocalizedString("TMC Motor Current", comment: "gcode name"), code: "M906", example: "M906 X<mA> Y<mA> Z<mA>"),
            (name: NSLocalizedString("TMC Bump Sensitivity", comment: "gcode name"), code: "M914", example: "M914 X<int> Y<int> Z<int>"),

            (name: NSLocalizedString("Endstop States", comment: "gcode name"), code: "M119", example: "M119"),

            (name: NSLocalizedString("Load filament", comment: "gcode name"), code: "M701", example: "M701"),
            (name: NSLocalizedString("Unload filament", comment: "gcode name"), code: "M702", example: "M702")
        ]

        let titleText = headingTitle ?? NSLocalizedString("Popular GCode Commands", comment: "Popular GCode commands popover title")
        let title = makeLabel(titleText, style: .headline)
        title.accessibilityTraits.insert(.header)
        let header = UIStackView(arrangedSubviews: [iconBadge("terminal"), title])
        header.alignment = .center
        header.spacing = 10
        content.addArrangedSubview(header)

        commandsList.axis = .vertical
        commandsList.spacing = 8
        let codeFont = scaledCodeFont()
        for command in commands {
            let button = makeChoiceButton(title: command.name, subtitle: command.example,
                                          subtitleFont: codeFont) { [weak self] in
                guard let self else { return }
                self.selected = command.example
                self.performSegue(withIdentifier: "backFromPopularGCode", sender: self)
            }
            commandsList.addArrangedSubview(button)
        }
        content.addArrangedSubview(commandsList)

        cancelButton.addAction(UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        }, for: .touchUpInside)
        configureCancelButton()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)

        // Clear any previously selected gcode
        selected = ""
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if isViewLoaded, previousTraitCollection?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory {
            configureCancelButton()
            updateSubtitleFonts()
        }
    }

    private func scaledCodeFont() -> UIFont {
        UIFontMetrics(forTextStyle: .footnote).scaledFont(
            for: .monospacedSystemFont(ofSize: 13, weight: .regular),
            compatibleWith: traitCollection
        )
    }

    private func updateSubtitleFonts() {
        let font = scaledCodeFont()
        for case let button as UIButton in commandsList.arrangedSubviews {
            if let stack = button.subviews.compactMap({ $0 as? UIStackView }).first,
               let subtitleLabel = stack.arrangedSubviews.last as? UILabel {
                subtitleLabel.font = font
            }
        }
    }

    private func configureCancelButton() {
        configureActionButton(cancelButton, title: NSLocalizedString("Cancel", comment: ""))
        cancelButton.titleLabel?.adjustsFontForContentSizeCategory = true
    }
}
