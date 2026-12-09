import UIKit

final class NotRefreshingReasonViewController: PanelGuidanceViewController {

    @IBOutlet private weak var headingLabel: UILabel!

    var reason: String?

    private let dismissButton = UIButton(type: .system)
    override var footer: UIView? { dismissButton }

    override func viewDidLoad() {
        super.viewDidLoad()

        let heading = makeLabel(headingLabel.text, style: .headline)
        headingLabel.removeFromSuperview()
        heading.accessibilityTraits.insert(.header)

        let header = UIStackView(arrangedSubviews: [iconBadge("info.circle"), heading])
        header.alignment = .center
        header.spacing = 10
        content.addArrangedSubview(header)
        content.addArrangedSubview(makeLabel(reason, style: .body))

        configureDismissButton(dismissButton, title: NSLocalizedString("Dismiss", comment: ""))
        dismissButton.addTarget(self, action: #selector(dismissTapped), for: .primaryActionTriggered)
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if isViewLoaded, previousTraitCollection?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory {
            configureDismissButton(dismissButton, title: NSLocalizedString("Dismiss", comment: ""))
        }
    }

    @objc private func dismissTapped() {
        dismiss(animated: true)
    }
}
