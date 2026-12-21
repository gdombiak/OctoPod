import UIKit

final class ExtrudeSpeedViewController: PanelGuidanceViewController {

    let defaultButton = UIButton(type: .system)
    let customButton = UIButton(type: .system)
    let customSpeedField = UITextField()
    let proceedButton = UIButton(type: .system)
    var onCompletion: ((Int?) -> Void)?

    private let speedChoices = UIStackView()
    private var usesCustomSpeed = false

    override var footer: UIView? { proceedButton }
    override var minimumPinnedBodyHeight: CGFloat {
        // The heading and speed choices can scroll while the number pad is open.
        // Keep Proceed pinned whenever the scroll view can still show the input.
        max(44, customSpeedField.font?.lineHeight ?? 0) + 12
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        let heading = makeLabel(NSLocalizedString("Speed", comment: "Extrude or retract speed"), style: .headline)
        heading.accessibilityTraits.insert(.header)
        let header = UIStackView(arrangedSubviews: [iconBadge("speedometer"), heading])
        header.alignment = .center
        header.spacing = 10
        content.addArrangedSubview(header)

        speedChoices.distribution = .fillEqually
        speedChoices.spacing = 8
        for button in [defaultButton, customButton] {
            speedChoices.addArrangedSubview(button)
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        }
        content.addArrangedSubview(speedChoices)

        let fieldLabel = makeLabel(NSLocalizedString("Speed value", comment: "Custom extrusion speed"), style: .subheadline)
        fieldLabel.isAccessibilityElement = false
        customSpeedField.accessibilityLabel = fieldLabel.text
        customSpeedField.font = .preferredFont(forTextStyle: .title2)
        customSpeedField.adjustsFontForContentSizeCategory = true
        customSpeedField.textColor = theme.primaryContentColor()
        customSpeedField.borderStyle = .none
        customSpeedField.keyboardType = .numberPad
        customSpeedField.autocorrectionType = .no
        customSpeedField.spellCheckingType = .no
        customSpeedField.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true

        let fieldSurface = UIStackView(arrangedSubviews: [customSpeedField])
        fieldSurface.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 10, bottom: 0, trailing: 10)
        fieldSurface.isLayoutMarginsRelativeArrangement = true
        fieldSurface.backgroundColor = theme.cellBackgroundColor()
        fieldSurface.layer.cornerRadius = 8
        fieldSurface.layer.cornerCurve = .continuous

        let fieldCard = UIStackView(arrangedSubviews: [fieldLabel, fieldSurface])
        fieldCard.axis = .vertical
        fieldCard.spacing = 6
        fieldCard.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12)
        fieldCard.isLayoutMarginsRelativeArrangement = true
        fieldCard.backgroundColor = theme.backgroundColor()
        fieldCard.layer.cornerRadius = 12
        fieldCard.layer.cornerCurve = .continuous
        content.addArrangedSubview(fieldCard)

        defaultButton.addTarget(self, action: #selector(selectDefaultSpeed), for: .touchUpInside)
        customButton.addTarget(self, action: #selector(selectCustomSpeed), for: .touchUpInside)
        customSpeedField.addTarget(self, action: #selector(beginEditingCustomSpeed), for: .editingDidBegin)
        customSpeedField.addTarget(self, action: #selector(customSpeedChanged), for: .editingChanged)
        proceedButton.addTarget(self, action: #selector(proceed), for: .touchUpInside)
        updateAppearance()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if isViewLoaded, previousTraitCollection?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory {
            updateAppearance()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        keepVisibleWhileEditing(customSpeedField, alongside: proceedButton)
    }

    private func updateAppearance() {
        speedChoices.axis = traitCollection.preferredContentSizeCategory.isAccessibilityCategory ? .vertical : .horizontal
        configureActionButton(defaultButton, title: NSLocalizedString("Default", comment: "Default extrusion speed"), style: .plain())
        configureActionButton(customButton, title: NSLocalizedString("Custom", comment: "Custom extrusion speed"), style: .plain())
        configureActionButton(proceedButton, title: NSLocalizedString("Proceed", comment: "Confirm extrusion speed"))
        updateSelection()
    }

    private func updateSelection() {
        for (button, isSelected) in [(defaultButton, !usesCustomSpeed), (customButton, usesCustomSpeed)] {
            guard var configuration = button.configuration else { continue }
            configuration.background.backgroundColor = theme.backgroundColor()
            configuration.background.strokeColor = theme.tintColor()
            configuration.background.strokeWidth = isSelected ? 2 : 0
            button.configuration = configuration
            if isSelected {
                button.accessibilityTraits.insert(.selected)
            } else {
                button.accessibilityTraits.remove(.selected)
            }
        }
        proceedButton.isEnabled = !usesCustomSpeed || Int(customSpeedField.text ?? "") != nil
    }

    @objc private func selectDefaultSpeed() {
        usesCustomSpeed = false
        customSpeedField.resignFirstResponder()
        updateSelection()
    }

    @objc private func selectCustomSpeed() {
        beginEditingCustomSpeed()
        customSpeedField.becomeFirstResponder()
    }

    @objc private func beginEditingCustomSpeed() {
        usesCustomSpeed = true
        updateSelection()
    }

    @objc private func customSpeedChanged() {
        if let text = customSpeedField.text, let speed = Int(text) {
            let boundedSpeed = min(3000, max(0, speed))
            if speed != boundedSpeed {
                customSpeedField.text = String(boundedSpeed)
            }
        }
        updateSelection()
    }

    @objc private func proceed() {
        let speed = usesCustomSpeed ? Int(customSpeedField.text ?? "") : nil
        guard !usesCustomSpeed || speed != nil, let completion = onCompletion else { return }
        onCompletion = nil
        proceedButton.isEnabled = false
        completion(speed)
        dismiss(animated: true)
    }
}
