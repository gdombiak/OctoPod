import UIKit

class PanelGuidanceViewController: UIViewController {

    let content = UIStackView()
    let theme = Theme.currentTheme()
    var maximumWidth: CGFloat { 340 }
    var footer: UIView? { nil }
    var surfaceColor: UIColor { theme.cellBackgroundColor() }
    var minimumPinnedBodyHeight: CGFloat { 36 }

    func maximumHeight(in availableSize: CGSize) -> CGFloat {
        max(1, availableSize.height - 48)
    }

    let scrollView = UIScrollView()
    private let insets = NSDirectionalEdgeInsets(top: 16, leading: 16, bottom: 16, trailing: 16)
    private let footerSpacing: CGFloat = 12
    private var pinnedFooterConstraints: [NSLayoutConstraint] = []
    private var scrollBottomConstraint: NSLayoutConstraint!
    private var editingViewportSize: CGSize?

    var guidanceContentWidth: CGFloat {
        view.safeAreaLayoutGuide.layoutFrame.width - insets.leading - insets.trailing
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        ThemeUIUtils.applyInterfaceStyle(to: self)
        view.backgroundColor = surfaceColor
        view.tintColor = theme.tintColor()

        content.axis = .vertical
        content.spacing = 10
        content.translatesAutoresizingMaskIntoConstraints = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(content)
        view.addSubview(scrollView)

        let safeArea = view.safeAreaLayoutGuide
        scrollBottomConstraint = scrollView.bottomAnchor.constraint(equalTo: safeArea.bottomAnchor, constant: -insets.bottom)
        let contentGuide = scrollView.contentLayoutGuide
        let frameGuide = scrollView.frameLayoutGuide
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: safeArea.leadingAnchor, constant: insets.leading),
            scrollView.trailingAnchor.constraint(equalTo: safeArea.trailingAnchor, constant: -insets.trailing),
            scrollView.topAnchor.constraint(equalTo: safeArea.topAnchor, constant: insets.top),
            content.leadingAnchor.constraint(equalTo: contentGuide.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: contentGuide.trailingAnchor),
            content.topAnchor.constraint(equalTo: contentGuide.topAnchor),
            content.bottomAnchor.constraint(equalTo: contentGuide.bottomAnchor),
            content.widthAnchor.constraint(equalTo: frameGuide.widthAnchor)
        ])

        if let footer {
            footer.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(footer)
            pinnedFooterConstraints = [
                footer.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor),
                footer.trailingAnchor.constraint(equalTo: scrollView.trailingAnchor),
                footer.topAnchor.constraint(equalTo: scrollView.bottomAnchor, constant: footerSpacing),
                footer.bottomAnchor.constraint(equalTo: safeArea.bottomAnchor, constant: -insets.bottom)
            ]
            NSLayoutConstraint.activate(pinnedFooterConstraints)
            footer.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        } else {
            scrollBottomConstraint.isActive = true
        }
    }

    func setFooterScrollsWithContent(_ scrolls: Bool) {
        guard let footer, (footer.superview === content) != scrolls else { return }
        if scrolls {
            NSLayoutConstraint.deactivate(pinnedFooterConstraints)
            content.addArrangedSubview(footer)
            scrollBottomConstraint.isActive = true
        } else {
            scrollBottomConstraint.isActive = false
            footer.removeFromSuperview()
            view.addSubview(footer)
            NSLayoutConstraint.activate(pinnedFooterConstraints)
        }
    }

    func keepVisibleWhileEditing(_ field: UITextField, alongside action: UIView? = nil) {
        guard field.isFirstResponder else {
            editingViewportSize = nil
            return
        }
        guard editingViewportSize != scrollView.bounds.size else { return }
        editingViewportSize = scrollView.bounds.size
        scrollView.layoutIfNeeded()
        let fieldRect = field.convert(field.bounds, to: scrollView).insetBy(dx: 0, dy: -6)
        if let action, action.superview === content {
            let editingRect = fieldRect.union(action.convert(action.bounds, to: scrollView))
            if editingRect.height <= scrollView.bounds.height {
                scrollView.scrollRectToVisible(editingRect, animated: false)
                return
            }
        }
        scrollView.scrollRectToVisible(fieldRect, animated: false)
    }

    func prepareToPresent(from presenter: UIViewController) {
        loadViewIfNeeded()
        popoverPresentationController?.backgroundColor = surfaceColor
        updatePreferredSize(in: presenter.view.window?.safeAreaLayoutGuide.layoutFrame.size ?? presenter.view.bounds.size)
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        let width = guidanceContentWidth
        guard footer != nil, width > 1 else { return }
        let fitting = CGSize(width: width, height: .greatestFiniteMagnitude)
        let pinnedHeight = footerHeight(fitting: fitting) + footerSpacing
            + insets.top + insets.bottom + minimumPinnedBodyHeight
        setFooterScrollsWithContent(view.safeAreaLayoutGuide.layoutFrame.height < pinnedHeight)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if let window = view.window {
            updatePreferredSize(in: window.safeAreaLayoutGuide.layoutFrame.size, laidOutContentWidth: scrollView.bounds.width)
        }
    }

    private func updatePreferredSize(in availableSize: CGSize, laidOutContentWidth: CGFloat = 0) {
        let width = min(maximumWidth, max(1, availableSize.width - 32))
        let idealContentWidth = max(1, width - insets.leading - insets.trailing)
        let contentWidth = laidOutContentWidth > 1 ? min(idealContentWidth, laidOutContentWidth) : idealContentWidth
        let fittingSize = CGSize(width: contentWidth, height: UIView.layoutFittingCompressedSize.height)
        let contentHeight = content.systemLayoutSizeFitting(
            fittingSize, withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel
        ).height
        let footerSpace = footer?.superview === view ? footerHeight(fitting: fittingSize) + footerSpacing : 0
        let height = ceil(contentHeight + insets.top + insets.bottom + footerSpace)
        let size = CGSize(width: width, height: min(height, maximumHeight(in: availableSize)))
        if preferredContentSize != size {
            preferredContentSize = size
        }
    }

    func footerHeight(fitting size: CGSize) -> CGFloat {
        max(44, footer?.sizeThatFits(size).height ?? 0)
    }

    func makeLabel(_ text: String?, style: UIFont.TextStyle) -> UILabel {
        let label = UILabel()
        label.text = text
        label.textColor = theme.primaryContentColor()
        label.font = UIFont.preferredFont(forTextStyle: style, compatibleWith: traitCollection)
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 0
        return label
    }

    func configureActionButton(_ button: UIButton, title: String, image: UIImage? = nil,
                               style: UIButton.Configuration = .tinted()) {
        var configuration = style
        configuration.title = title
        configuration.image = image
        configuration.imagePadding = 10
        configuration.baseForegroundColor = theme.primaryContentColor()
        configuration.baseBackgroundColor = theme.tintColor()
        configuration.cornerStyle = .large
        configuration.titleLineBreakMode = .byWordWrapping
        let font = UIFont.preferredFont(forTextStyle: .headline, compatibleWith: traitCollection)
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = font
            return attributes
        }
        button.configuration = configuration
    }

    func iconBadge(_ name: String) -> UIView {
        let badge = UIView()
        badge.backgroundColor = theme.tintColor().withAlphaComponent(0.13)
        badge.layer.cornerRadius = 10
        badge.layer.cornerCurve = .continuous
        badge.isAccessibilityElement = false

        let image = UIImageView(image: UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold)))
        image.translatesAutoresizingMaskIntoConstraints = false
        image.tintColor = theme.tintColor()
        badge.addSubview(image)
        NSLayoutConstraint.activate([
            badge.widthAnchor.constraint(equalToConstant: 36),
            badge.heightAnchor.constraint(equalToConstant: 36),
            image.centerXAnchor.constraint(equalTo: badge.centerXAnchor),
            image.centerYAnchor.constraint(equalTo: badge.centerYAnchor)
        ])
        return badge
    }
}

final class RemindersViewController: PanelGuidanceViewController {

    @IBOutlet private weak var dismissButton: UIButton!
    lazy var printerManager: PrinterManager? = (UIApplication.shared.delegate as? AppDelegate)?.printerManager
    var defaults = UserDefaults.standard
    override var maximumWidth: CGFloat { 380 }
    override var footer: UIView? { dismissButton }
    override var surfaceColor: UIColor { theme.backgroundColor() }

    override func viewDidLoad() {
        super.viewDidLoad()
        let title = makeLabel(NSLocalizedString("Reminders", comment: ""), style: .title2)
        title.accessibilityTraits.insert(.header)
        let header = UIStackView(arrangedSubviews: [iconBadge("bell"), title])
        header.alignment = .center
        header.spacing = 12
        content.addArrangedSubview(header)
        content.setCustomSpacing(14, after: header)

        if let printer = printerManager?.getDefaultPrinter() {
            for message in Self.messages(pluginInstalled: printer.octopodPluginInstalled, defaults: defaults) {
                content.addArrangedSubview(makeCard(for: message))
            }
        }

        var configuration = UIButton.Configuration.tinted()
        configuration.title = dismissButton.title(for: .normal)
        configuration.baseForegroundColor = theme.primaryContentColor()
        configuration.baseBackgroundColor = theme.tintColor()
        configuration.cornerStyle = .large
        configuration.titleLineBreakMode = .byWordWrapping
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { [weak self] attributes in
            var attributes = attributes
            attributes.font = UIFont.preferredFont(forTextStyle: .headline, compatibleWith: self?.traitCollection)
            return attributes
        }
        dismissButton.configuration = configuration
    }

    private func makeCard(for message: ReminderMessage) -> UIView {
        let label = makeLabel(message.text, style: .subheadline)
        let row = UIStackView(arrangedSubviews: [iconBadge(message.icon), label])
        row.alignment = .center
        row.spacing = 12
        row.translatesAutoresizingMaskIntoConstraints = false
        row.isUserInteractionEnabled = false

        let card: UIView
        if let url = message.url {
            let link = UIButton(type: .custom)
            link.accessibilityLabel = message.text
            link.accessibilityTraits = [.link]
            link.addAction(UIAction { _ in UIApplication.shared.open(url) }, for: .touchUpInside)
            let disclosure = UIImageView(image: UIImage(systemName: "arrow.up.right", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)))
            disclosure.tintColor = theme.tintColor()
            disclosure.setContentHuggingPriority(.required, for: .horizontal)
            disclosure.setContentCompressionResistancePriority(.required, for: .horizontal)
            row.addArrangedSubview(disclosure)
            card = link
        } else {
            card = UIView()
        }

        card.backgroundColor = theme.cellBackgroundColor()
        card.layer.cornerRadius = 14
        card.layer.cornerCurve = .continuous
        card.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12),
            row.topAnchor.constraint(equalTo: card.topAnchor, constant: 12),
            row.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -12)
        ])
        return card
    }

    static func messages(pluginInstalled: Bool, defaults: UserDefaults) -> [ReminderMessage] {
        let pluginURL = URL(string: "https://plugins.octoprint.org/plugins/octopod/")
        let remindersShown = defaults.bool(forKey: "PANEL_REMINDERS_SHOWN_3_2")
        let upgrading = defaults.bool(forKey: "PANEL_REMINDERS_SHOWN_2_3") || defaults.bool(forKey: "PANEL_REMINDERS_SHOWN_3_0")
        var messages: [ReminderMessage] = []
        if !pluginInstalled {
            messages.append(ReminderMessage(
                text: NSLocalizedString("Install OctoPod plugin for OctoPrint to receive immediate push notifications with camera snapshots", comment: ""),
                icon: "bell.badge", url: pluginURL
            ))
        } else if upgrading && !remindersShown {
            messages.append(ReminderMessage(
                text: NSLocalizedString("Update OctoPod plugin for OctoPrint to receive notifications at specified layers", comment: ""),
                icon: "arrow.down.circle", url: pluginURL
            ))
        }
        if !remindersShown && !defaults.bool(forKey: "PANEL_REMINDERS_SHOWN_3_12") {
            messages.append(ReminderMessage(
                text: NSLocalizedString("OctoPod is also available on Apple TV.", comment: "Panel reminder"),
                icon: "appletv", url: nil
            ))
        }
        return messages
    }
}

struct ReminderMessage {
    let text: String
    let icon: String
    let url: URL?
}

final class PanelTipViewController: PanelGuidanceViewController {

    @IBOutlet private weak var tipLabel: UILabel!
    var symbol = "pencil"
    private let row = UIStackView()

    override func viewDidLoad() {
        super.viewDidLoad()
        let label = makeLabel(tipLabel.text, style: .subheadline)
        tipLabel.removeFromSuperview()

        let close = UIButton(type: .close)
        close.widthAnchor.constraint(equalToConstant: 44).isActive = true
        close.heightAnchor.constraint(equalToConstant: 44).isActive = true
        close.addAction(UIAction { [weak self] _ in self?.dismiss(animated: true) }, for: .touchUpInside)
        [iconBadge(symbol), label, close].forEach(row.addArrangedSubview)
        row.alignment = traitCollection.preferredContentSizeCategory.isAccessibilityCategory ? .top : .center
        row.spacing = 8
        content.addArrangedSubview(row)
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        row.alignment = traitCollection.preferredContentSizeCategory.isAccessibilityCategory ? .top : .center
    }
}
