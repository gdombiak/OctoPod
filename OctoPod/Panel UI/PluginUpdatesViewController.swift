import UIKit
import CoreData

final class PluginUpdatesViewController: PanelGuidanceViewController {
    
    lazy var printerManager: PrinterManager = (UIApplication.shared.delegate as! AppDelegate).printerManager!
    lazy var pluginUpdatesManager: PluginUpdatesManager = (UIApplication.shared.delegate as! AppDelegate).pluginUpdatesManager

    var availableUpdates: Array<PluginUpdatesManager.UpdateAvailable>?
    var printerID: NSManagedObjectID?

    @IBOutlet private weak var ignoreButton: UIButton!
    @IBOutlet private weak var remindLaterButton: UIButton!

    private let actions = UIStackView()
    override var maximumWidth: CGFloat { 320 }
    override var footer: UIView? { actions }

    override func viewDidLoad() {
        super.viewDidLoad()

        let title = makeLabel(
            NSLocalizedString("Update Available", comment: "Title for window that alerts user that updates for plugins are available"),
            style: .headline
        )
        title.accessibilityTraits.insert(.header)
        let header = UIStackView(arrangedSubviews: [iconBadge("arrow.down.circle"), title])
        header.alignment = .center
        header.spacing = 10
        content.addArrangedSubview(header)

        for update in availableUpdates ?? [] {
            let name = makeLabel(update.pluginName, style: .body)
            let version = makeLabel(update.version, style: .subheadline)
            version.textColor = theme.primaryContentColor().withAlphaComponent(0.78)

            let row = UIStackView(arrangedSubviews: [name, version])
            row.axis = .vertical
            row.spacing = 2
            row.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12)
            row.isLayoutMarginsRelativeArrangement = true
            row.backgroundColor = theme.backgroundColor()
            row.layer.cornerRadius = 12
            row.layer.cornerCurve = .continuous
            content.addArrangedSubview(row)
        }

        actions.spacing = 8
        actions.addArrangedSubview(ignoreButton)
        actions.addArrangedSubview(remindLaterButton)
        NSLayoutConstraint.activate([
            ignoreButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            remindLaterButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        ])
        updateActionLayout()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if isViewLoaded, previousTraitCollection?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory {
            updateActionLayout()
        }
    }

    private func updateActionLayout() {
        let stackVertically = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        actions.axis = stackVertically ? .vertical : .horizontal
        actions.distribution = stackVertically ? .fill : .fillEqually
        configureAction(ignoreButton, configuration: .plain())
        configureAction(remindLaterButton, configuration: .tinted())
    }

    private func configureAction(_ button: UIButton, configuration: UIButton.Configuration) {
        var configuration = configuration
        configuration.title = button.configuration?.title ?? button.title(for: .normal)
        configuration.baseForegroundColor = theme.primaryContentColor()
        configuration.baseBackgroundColor = theme.tintColor()
        configuration.cornerStyle = .large
        configuration.titleLineBreakMode = .byWordWrapping
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { [weak self] attributes in
            var attributes = attributes
            attributes.font = UIFont.preferredFont(forTextStyle: .headline, compatibleWith: self?.traitCollection)
            return attributes
        }
        button.configuration = configuration
    }

    override func footerHeight(fitting size: CGSize) -> CGFloat {
        let isVertical = actions.axis == .vertical
        let width = isVertical ? size.width : max(1, (size.width - actions.spacing) / 2)
        let buttonSize = CGSize(width: width, height: .greatestFiniteMagnitude)
        let ignoreHeight = max(44, ignoreButton.sizeThatFits(buttonSize).height)
        let remindHeight = max(44, remindLaterButton.sizeThatFits(buttonSize).height)
        return isVertical ? ignoreHeight + actions.spacing + remindHeight : max(ignoreHeight, remindHeight)
    }
    
    @IBAction func dismissClicked(_ sender: Any) {
        // Close window
        self.dismiss(animated: true, completion: nil)
    }
    
    @IBAction func ignoreClicked(_ sender: Any) {
        // Snooze alerts for this specific update and printer
        if let printerID, let updates = availableUpdates,
           let printer = try? printerManager.managedObjectContext.existingObject(with: printerID) as? Printer,
           !printer.isDeleted {
            pluginUpdatesManager.snoozeUpdatesFor(printer: printer, updatesAvailable: updates)
        }
        // Close window
        self.dismiss(animated: true, completion: nil)
    }
}
