import UIKit

class SetTargetTempViewController: PanelGuidanceViewController {

    lazy var printerManager: PrinterManager = (UIApplication.shared.delegate as! AppDelegate).printerManager!
    let appConfiguration: AppConfiguration = (UIApplication.shared.delegate as! AppDelegate).appConfiguration

    enum TargetScope {
        case bed
        case tool0
        case tool1
        case tool2
        case tool3
        case tool4
        case chamber
    }

    @IBOutlet weak var newTemperatureLabel: UILabel!
    @IBOutlet weak var targetTempField: UITextField!
    @IBOutlet weak var offButton: UIButton!
    @IBOutlet weak var setButton: UIButton!
    @IBOutlet weak var button1: UIButton!
    @IBOutlet weak var button2: UIButton!

    var targetTempScope: TargetScope?
    var temperatureTitle: String?

    private let presets = UIStackView()
    private let actions = UIStackView()
    private var presetTemperatures: [Int] = []
    private var offTitle: String?
    private var setTitle: String?

    override var maximumWidth: CGFloat { 320 }
    override var footer: UIView? { actions }
    override var minimumPinnedBodyHeight: CGFloat {
        // The presets can scroll while the input and Set stay above the number pad.
        max(44, targetTempField.font?.lineHeight ?? 0) + 12
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        offTitle = offButton.title(for: .normal)
        setTitle = setButton.title(for: .normal)

        let heading = makeLabel(temperatureTitle ?? newTemperatureLabel.text, style: .headline)
        heading.accessibilityTraits.insert(.header)
        let thermometer = UIImage(systemName: "thermometer.medium") == nil ? "thermometer" : "thermometer.medium"
        let header = UIStackView(arrangedSubviews: [iconBadge(thermometer), heading])
        header.alignment = .center
        header.spacing = 10
        content.addArrangedSubview(header)

        configureTemperatureField()
        presets.spacing = 8
        presets.distribution = .fillEqually
        presets.addArrangedSubview(button1)
        presets.addArrangedSubview(button2)
        content.addArrangedSubview(presets)

        actions.spacing = 8
        actions.distribution = .fillEqually
        actions.addArrangedSubview(offButton)
        actions.addArrangedSubview(setButton)
        for button in [button1, button2, offButton, setButton].compactMap({ $0 }) {
            let minimumHeight = button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
            // A printer can have one preset. Let the stack collapse the hidden slot.
            minimumHeight.priority = .defaultHigh
            minimumHeight.isActive = true
        }

        updatePresets()
        updateControlAppearance()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        updatePresets()
        updateControlAppearance()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if isViewLoaded, !actions.arrangedSubviews.isEmpty,
           previousTraitCollection?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory {
            updateControlAppearance()
        }
    }

    override func viewWillLayoutSubviews() {
        let width = guidanceContentWidth
        if width > 1 {
            updatePresetAxis(for: width)
        }
        super.viewWillLayoutSubviews()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        keepVisibleWhileEditing(targetTempField, alongside: actions)
    }

    private func configureTemperatureField() {
        newTemperatureLabel.font = UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: traitCollection)
        newTemperatureLabel.adjustsFontForContentSizeCategory = true
        newTemperatureLabel.numberOfLines = 0
        newTemperatureLabel.textColor = theme.primaryContentColor()
        newTemperatureLabel.isAccessibilityElement = false

        targetTempField.borderStyle = .none
        targetTempField.textColor = theme.primaryContentColor()
        targetTempField.font = UIFont.preferredFont(forTextStyle: .title2, compatibleWith: traitCollection)
        targetTempField.adjustsFontForContentSizeCategory = true
        targetTempField.accessibilityLabel = newTemperatureLabel.text
        targetTempField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        targetTempField.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true

        let unit = makeLabel("°C", style: .body)
        unit.setContentHuggingPriority(.required, for: .horizontal)
        unit.setContentCompressionResistancePriority(.required, for: .horizontal)
        let entry = UIStackView(arrangedSubviews: [targetTempField, unit])
        entry.alignment = .center
        entry.spacing = 8
        entry.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 10, bottom: 0, trailing: 10)
        entry.isLayoutMarginsRelativeArrangement = true
        entry.backgroundColor = theme.cellBackgroundColor()
        entry.layer.cornerRadius = 8
        entry.layer.cornerCurve = .continuous

        let card = UIStackView(arrangedSubviews: [newTemperatureLabel, entry])
        card.axis = .vertical
        card.spacing = 6
        card.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12)
        card.isLayoutMarginsRelativeArrangement = true
        card.backgroundColor = theme.backgroundColor()
        card.layer.cornerRadius = 12
        card.layer.cornerCurve = .continuous
        content.addArrangedSubview(card)
    }

    private func updatePresets() {
        let printer = printerManager.getDefaultPrinter()
        let configured: [Int]?
        let defaults: [Int]
        switch targetTempScope {
        case .bed:
            configured = printer?.bedTemps
            defaults = [60, 80]
        case .chamber:
            configured = nil
            defaults = [50, 70]
        default:
            configured = printer?.extruderTemps
            defaults = [210, 235]
        }
        if let configured, !configured.isEmpty {
            presetTemperatures = Array(configured.prefix(2))
        } else {
            presetTemperatures = defaults
        }
    }

    private func updateControlAppearance() {
        let locked = appConfiguration.appLocked()
        let accessibilitySize = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        presets.axis = accessibilitySize ? .vertical : .horizontal
        actions.axis = accessibilitySize ? .vertical : .horizontal

        var presetStyle = UIButton.Configuration.filled()
        presetStyle.contentInsets.leading = 12
        presetStyle.contentInsets.trailing = 12
        for (index, button) in [button1!, button2!].enumerated() {
            button.isEnabled = !locked
            button.isHidden = !presetTemperatures.indices.contains(index)
            if !button.isHidden {
                let temperature = presetTemperatures[index]
                let title = [setTitle, "\(temperature) °C"].compactMap { $0 }.joined(separator: " ")
                configure(button, title: title, style: presetStyle, background: theme.backgroundColor())
            }
        }

        configure(offButton, title: offTitle, style: .plain(), background: nil)
        configure(setButton, title: setTitle, style: .tinted(), background: theme.tintColor())
        offButton.isEnabled = !locked
        tempChanged(targetTempField)
    }

    private func updatePresetAxis(for width: CGFloat) {
        let configurations = [button1, button2].compactMap { button in
            button?.isHidden == false ? button?.configuration : nil
        }
        let font = UIFont.preferredFont(forTextStyle: .headline, compatibleWith: traitCollection)
        let columnWidth = (width - presets.spacing) / 2
        let needsMoreWidth = configurations.count > 1 && configurations.contains { configuration in
            let titleWidth = ((configuration.title ?? "") as NSString).size(withAttributes: [.font: font]).width
            let insets = configuration.contentInsets
            return ceil(titleWidth) + insets.leading + insets.trailing > columnWidth
        }
        presets.axis = traitCollection.preferredContentSizeCategory.isAccessibilityCategory || needsMoreWidth ? .vertical : .horizontal
    }

    private func configure(_ button: UIButton, title: String?, style: UIButton.Configuration, background: UIColor?) {
        var configuration = style
        configuration.title = title
        configuration.baseForegroundColor = theme.primaryContentColor()
        configuration.baseBackgroundColor = background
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

    override func footerHeight(fitting size: CGSize) -> CGFloat {
        let stacked = actions.axis == .vertical
        let width = stacked ? size.width : (size.width - actions.spacing) / 2
        let buttonSize = CGSize(width: max(1, width), height: .greatestFiniteMagnitude)
        let offHeight = max(44, offButton.sizeThatFits(buttonSize).height)
        let setHeight = max(44, setButton.sizeThatFits(buttonSize).height)
        return stacked ? max(offHeight, setHeight) * 2 + actions.spacing : max(offHeight, setHeight)
    }

    @IBAction func tempChanged(_ field: UITextField) {
        guard !appConfiguration.appLocked(), let text = field.text, let newTemp = Int(text) else {
            setButton.isEnabled = false
            return
        }
        let upperLimit = targetTempScope == .bed ? 150 : 500
        setButton.isEnabled = newTemp >= 0 && newTemp < upperLimit
    }

    @IBAction func setOff(_ sender: Any) {
        targetTempField.text = "0"
        setTargetTemp(sender)
    }

    @IBAction func setButton1Temp(_ sender: Any) {
        applyPreset(at: 0, sender: sender)
    }

    @IBAction func setButton2Temp(_ sender: Any) {
        applyPreset(at: 1, sender: sender)
    }

    private func applyPreset(at index: Int, sender: Any) {
        guard presetTemperatures.indices.contains(index) else { return }
        targetTempField.text = String(presetTemperatures[index])
        setTargetTemp(sender)
    }

    @IBAction func setTargetTemp(_ sender: Any) {
        performSegue(withIdentifier: "backFromSetTemperature", sender: self)
    }
}
