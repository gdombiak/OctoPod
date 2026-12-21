import UIKit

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
    var symbol = "square.and.pencil"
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
