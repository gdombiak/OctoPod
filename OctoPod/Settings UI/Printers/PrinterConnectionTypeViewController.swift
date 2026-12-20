import UIKit

final class PrinterConnectionTypeViewController: PanelGuidanceViewController {
    @IBOutlet private weak var headingLabel: UILabel!
    @IBOutlet private weak var appKeyLabel: UILabel!
    @IBOutlet private weak var appKeyDetailsLabel: UILabel!
    @IBOutlet private weak var globalKeyLabel: UILabel!
    @IBOutlet private weak var globalKeyDetailsLabel: UILabel!
    @IBOutlet private weak var octoeverywhereLabel: UILabel!
    @IBOutlet private weak var octoeverywhereDetailsLabel: UILabel!
    @IBOutlet private weak var tsdLabel: UILabel!
    @IBOutlet private weak var tsdDetailsLabel: UILabel!

    private let cancelButton = UIButton(type: .system)
    override var footer: UIView? { cancelButton }

    override func viewDidLoad() {
        super.viewDidLoad()

        let title = makeLabel(headingLabel.text, style: .headline)
        title.accessibilityTraits.insert(.header)
        let header = UIStackView(arrangedSubviews: [iconBadge("plus"), title])
        header.alignment = .center
        header.spacing = 10
        content.addArrangedSubview(header)

        let choices: [(title: UILabel, detail: UILabel, image: String, segue: String)] = [
            (appKeyLabel, appKeyDetailsLabel, "OctoPrint", "selectedAppKey"),
            (octoeverywhereLabel, octoeverywhereDetailsLabel, "OctoEverywhere", "selectedOctoEverywhere"),
            (tsdLabel, tsdDetailsLabel, "Obico", "selectedTSD"),
            (globalKeyLabel, globalKeyDetailsLabel, "OctoPrint", "selectedGlobalAPI")
        ]
        for choice in choices {
            let segue = choice.segue
            let button = makeChoiceButton(title: choice.title.text ?? "", subtitle: choice.detail.text ?? "",
                                          image: UIImage(named: choice.image)) { [weak self] in
                guard let self else { return }
                self.performSegue(withIdentifier: segue, sender: self)
            }
            content.addArrangedSubview(button)
        }

        cancelButton.addAction(UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        }, for: .touchUpInside)
        configureCancelButton()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if isViewLoaded, previousTraitCollection?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory {
            configureCancelButton()
        }
    }

    private func configureCancelButton() {
        configureActionButton(cancelButton, title: NSLocalizedString("Cancel", comment: ""))
        cancelButton.titleLabel?.adjustsFontForContentSizeCategory = true
    }
}
