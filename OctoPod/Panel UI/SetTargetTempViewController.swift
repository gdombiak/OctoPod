import UIKit

class SetTargetTempViewController: ThemedStaticUITableViewController {
    
    let printerManager: PrinterManager = { return (UIApplication.shared.delegate as! AppDelegate).printerManager! }()
    let appConfiguration: AppConfiguration = { return (UIApplication.shared.delegate as! AppDelegate).appConfiguration }()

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
    
    var targetTempScope: SetTargetTempViewController.TargetScope?

    private static let defaultPopoverWidth: CGFloat = 300
    private static let accessibilityPopoverMaxWidth: CGFloat = 340
    private static let standardActionRowHeight: CGFloat = 35
    private static let accessibilityActionRowHeight: CGFloat = 44
    private static let horizontalFieldWidth: CGFloat = 97

    private var horizontalRow0Constraints: [NSLayoutConstraint] = []
    private var stackedRow0Constraints: [NSLayoutConstraint] = []
    private var isUsingStackedRow0 = false
    private var lastAppliedCategory: UIContentSizeCategory?
    private var originalFieldFont: UIFont?
    private var originalButtonFont: UIFont?

    override func viewDidLoad() {
        super.viewDidLoad()
        configureAdaptiveLayout()
        if #available(iOS 17.0, *) {
            registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: SetTargetTempViewController, _) in
                self.handleContentSizeCategoryChange()
            }
        }
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        switch targetTempScope! {
        case .bed:
            if let printer = printerManager.getDefaultPrinter(), let bedTemps = printer.bedTemps, !bedTemps.isEmpty {
                button1.setTitle("\(bedTemps[0])", for: .normal)
                if bedTemps.count > 1 {
                    button2.setTitle("\(bedTemps[1])", for: .normal)
                    button2.isHidden = false
                } else {
                    button2.isHidden = true
                }
            } else {
                button1.setTitle("60", for: .normal)
                button2.setTitle("80", for: .normal)
            }
        case .chamber:
            button1.setTitle("50", for: .normal)
            button2.setTitle("70", for: .normal)
        default:
            if let printer = printerManager.getDefaultPrinter(), let extruderTemps = printer.extruderTemps, !extruderTemps.isEmpty {
                button1.setTitle("\(extruderTemps[0])", for: .normal)
                if extruderTemps.count > 1 {
                    button2.setTitle("\(extruderTemps[1])", for: .normal)
                    button2.isHidden = false
                } else {
                    button2.isHidden = true
                }
            } else {
                button1.setTitle("210", for: .normal)
                button2.setTitle("235", for: .normal)
            }
        }

        // Only enable buttons if app is not locked
        offButton.isEnabled = !appConfiguration.appLocked()
        button1.isEnabled = !appConfiguration.appLocked()
        button2.isEnabled = !appConfiguration.appLocked()

        // Change colors based on current theme
        let theme = Theme.currentTheme()
        newTemperatureLabel.textColor = theme.labelColor()
        targetTempField.backgroundColor = theme.backgroundColor()
        targetTempField.textColor = theme.textColor()
        // Use separator color for more contrast on the arrow to make it more visible
        self.popoverPresentationController?.backgroundColor = theme.separatorColor()

        applyAdaptiveLayout(refreshRowHeights: false)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let layoutWidth = tableView.bounds.width > 1 ? tableView.bounds.width : targetPopoverWidth()
        let shouldStack = shouldUseStackedRow0(forWidth: layoutWidth)
        if shouldStack != isUsingStackedRow0 || lastAppliedCategory != traitCollection.preferredContentSizeCategory {
            applyAdaptiveLayout(refreshRowHeights: true)
            return
        }
        let wrapWidthChanged = updateLabelWrappingWidth(forWidth: layoutWidth)
        if wrapWidthChanged, view.window != nil {
            UIView.performWithoutAnimation {
                tableView.performBatchUpdates(nil)
            }
        }
        updatePreferredContentSize(forWidth: targetPopoverWidth())
        updateScrollEnabled()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        guard previousTraitCollection?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory else {
            return
        }
        handleContentSizeCategoryChange()
    }

    override func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat {
        if indexPath.section == 0, indexPath.row == 0 {
            return UITableView.automaticDimension
        }
        if traitCollection.preferredContentSizeCategory.isAccessibilityCategory {
            return Self.accessibilityActionRowHeight
        }
        return super.tableView(tableView, heightForRowAt: indexPath)
    }

    override func tableView(_ tableView: UITableView, estimatedHeightForRowAt indexPath: IndexPath) -> CGFloat {
        if indexPath.section == 0, indexPath.row == 0 {
            return UITableView.automaticDimension
        }
        if traitCollection.preferredContentSizeCategory.isAccessibilityCategory {
            return Self.accessibilityActionRowHeight
        }
        return Self.standardActionRowHeight
    }

    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        // Dispose of any resources that can be recreated.
    }

    // MARK: - Adaptive layout

    private func configureAdaptiveLayout() {
        tableView.alwaysBounceVertical = false
        tableView.showsVerticalScrollIndicator = true

        originalFieldFont = targetTempField.font
        originalButtonFont = setButton.titleLabel?.font

        newTemperatureLabel.numberOfLines = 0
        newTemperatureLabel.lineBreakMode = .byWordWrapping
        newTemperatureLabel.adjustsFontForContentSizeCategory = true
        newTemperatureLabel.setContentCompressionResistancePriority(.required, for: .vertical)

        if let row0ContentView = newTemperatureLabel.superview {
            let contentConstraints = row0ContentView.constraints.filter { constraint in
                let first = constraint.firstItem as? UIView
                let second = constraint.secondItem as? UIView
                return first === newTemperatureLabel || second === newTemperatureLabel
                    || first === targetTempField || second === targetTempField
            }
            let fieldWidthConstraints = targetTempField.constraints.filter { $0.firstAttribute == .width }
            let horizontalFieldHeight = targetTempField.heightAnchor.constraint(equalToConstant: 34)
            horizontalFieldHeight.isActive = true
            horizontalRow0Constraints = contentConstraints + fieldWidthConstraints + [horizontalFieldHeight]

            stackedRow0Constraints = [
                newTemperatureLabel.leadingAnchor.constraint(equalTo: row0ContentView.leadingAnchor, constant: 8),
                row0ContentView.trailingAnchor.constraint(equalTo: newTemperatureLabel.trailingAnchor, constant: 8),
                newTemperatureLabel.topAnchor.constraint(equalTo: row0ContentView.topAnchor, constant: 8),
                targetTempField.leadingAnchor.constraint(equalTo: row0ContentView.leadingAnchor, constant: 8),
                row0ContentView.trailingAnchor.constraint(equalTo: targetTempField.trailingAnchor, constant: 8),
                targetTempField.topAnchor.constraint(equalTo: newTemperatureLabel.bottomAnchor, constant: 6),
                row0ContentView.bottomAnchor.constraint(equalTo: targetTempField.bottomAnchor, constant: 6),
                targetTempField.heightAnchor.constraint(greaterThanOrEqualToConstant: 34)
            ]
        }

        // Storyboard authored button1 with a fixed frame tuned for 300pt width.
        // Constrain it so it stays centered and non-overlapping at any popover width.
        if let row1ContentView = button1.superview {
            button1.translatesAutoresizingMaskIntoConstraints = false
            let centerX = button1.centerXAnchor.constraint(equalTo: row1ContentView.centerXAnchor)
            centerX.priority = .defaultHigh
            NSLayoutConstraint.activate([
                centerX,
                button1.topAnchor.constraint(equalTo: row1ContentView.topAnchor, constant: 2),
                row1ContentView.bottomAnchor.constraint(equalTo: button1.bottomAnchor, constant: 3),
                button1.leadingAnchor.constraint(greaterThanOrEqualTo: offButton.trailingAnchor, constant: 8),
                button2.leadingAnchor.constraint(greaterThanOrEqualTo: button1.trailingAnchor, constant: 8)
            ])
        }

        for button in [offButton, button1, button2, setButton] {
            button?.titleLabel?.adjustsFontSizeToFitWidth = true
            button?.titleLabel?.minimumScaleFactor = 0.75
        }
    }

    private func handleContentSizeCategoryChange() {
        guard isViewLoaded, lastAppliedCategory != traitCollection.preferredContentSizeCategory else { return }
        applyAdaptiveLayout(refreshRowHeights: true)
    }

    private func applyAdaptiveLayout(refreshRowHeights: Bool) {
        lastAppliedCategory = traitCollection.preferredContentSizeCategory
        let popoverWidth = targetPopoverWidth()
        let effectiveWidth = tableView.bounds.width > 1 ? min(tableView.bounds.width, popoverWidth) : popoverWidth
        let shouldStack = shouldUseStackedRow0(forWidth: effectiveWidth)

        updateFonts()
        setRow0Stacked(shouldStack)
        updateLabelWrappingWidth(forWidth: effectiveWidth)
        updatePreferredContentSize(forWidth: popoverWidth)

        if refreshRowHeights, view.window != nil {
            UIView.performWithoutAnimation {
                tableView.performBatchUpdates(nil)
                tableView.layoutIfNeeded()
            }
            updatePreferredContentSize(forWidth: popoverWidth)
        }
        updateScrollEnabled()
    }

    private func setRow0Stacked(_ stacked: Bool) {
        guard stacked != isUsingStackedRow0 else { return }
        isUsingStackedRow0 = stacked
        if stacked {
            NSLayoutConstraint.deactivate(horizontalRow0Constraints)
            NSLayoutConstraint.activate(stackedRow0Constraints)
        } else {
            NSLayoutConstraint.deactivate(stackedRow0Constraints)
            NSLayoutConstraint.activate(horizontalRow0Constraints)
        }
    }

    private func updateFonts() {
        let isAccessibility = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        newTemperatureLabel.font = UIFont.preferredFont(forTextStyle: .body, compatibleWith: traitCollection)

        if isAccessibility {
            targetTempField.font = UIFontMetrics(forTextStyle: .body).scaledFont(
                for: originalFieldFont ?? UIFont.systemFont(ofSize: 14),
                maximumPointSize: 22,
                compatibleWith: traitCollection)
            let buttonFont = UIFontMetrics(forTextStyle: .body).scaledFont(
                for: originalButtonFont ?? UIFont.systemFont(ofSize: 15),
                maximumPointSize: 22,
                compatibleWith: traitCollection)
            for button in [offButton, button1, button2, setButton] {
                button?.titleLabel?.font = buttonFont
            }
        } else {
            targetTempField.font = originalFieldFont ?? UIFont.systemFont(ofSize: 14)
            let buttonFont = originalButtonFont ?? UIFont.systemFont(ofSize: 15)
            for button in [offButton, button1, button2, setButton] {
                button?.titleLabel?.font = buttonFont
            }
        }
        targetTempField.invalidateIntrinsicContentSize()
        newTemperatureLabel.invalidateIntrinsicContentSize()
    }

    private func targetPopoverWidth() -> CGFloat {
        guard traitCollection.preferredContentSizeCategory.isAccessibilityCategory else {
            return Self.defaultPopoverWidth
        }
        let containerWidth = presentingViewController?.view.bounds.width
            ?? view.window?.bounds.width
            ?? 375
        let maxWidth = max(Self.defaultPopoverWidth, containerWidth - 24)
        return min(Self.accessibilityPopoverMaxWidth, maxWidth)
    }

    private func shouldUseStackedRow0(forWidth width: CGFloat) -> Bool {
        if traitCollection.preferredContentSizeCategory.isAccessibilityCategory {
            return true
        }
        guard let text = newTemperatureLabel.text, !text.isEmpty else {
            return false
        }
        let font = UIFont.preferredFont(forTextStyle: .body, compatibleWith: traitCollection)
        let horizontalLabelWidth = max(width - 8 - 5 - Self.horizontalFieldWidth - 8, 40)
        let singleLineWidth = ceil((text as NSString).size(withAttributes: [.font: font]).width)
        return singleLineWidth > horizontalLabelWidth
    }

    @discardableResult
    private func updateLabelWrappingWidth(forWidth width: CGFloat) -> Bool {
        let labelWidth = isUsingStackedRow0
            ? max(width - 16, 40)
            : max(width - 8 - 5 - Self.horizontalFieldWidth - 8, 40)
        if abs(newTemperatureLabel.preferredMaxLayoutWidth - labelWidth) > 0.5 {
            newTemperatureLabel.preferredMaxLayoutWidth = labelWidth
            return true
        }
        return false
    }

    private func updatePreferredContentSize(forWidth width: CGFloat) {
        guard let row0ContentView = newTemperatureLabel.superview else { return }
        let savedWrapWidth = newTemperatureLabel.preferredMaxLayoutWidth
        updateLabelWrappingWidth(forWidth: width)
        row0ContentView.setNeedsLayout()
        row0ContentView.layoutIfNeeded()
        let fittedRow0 = ceil(row0ContentView.systemLayoutSizeFitting(
            CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        ).height)
        newTemperatureLabel.preferredMaxLayoutWidth = savedWrapWidth

        let row0Height = max(44, fittedRow0)
        let actionRowHeight = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
            ? Self.accessibilityActionRowHeight
            : Self.standardActionRowHeight
        let targetSize = CGSize(width: width, height: row0Height + actionRowHeight * 2)

        if abs(preferredContentSize.width - targetSize.width) > 0.5
            || abs(preferredContentSize.height - targetSize.height) > 0.5 {
            preferredContentSize = targetSize
        }
    }

    private func updateScrollEnabled() {
        let needsScroll = tableView.contentSize.height > tableView.bounds.height + 0.5
        if tableView.isScrollEnabled != needsScroll {
            tableView.isScrollEnabled = needsScroll
        }
    }

    @IBAction func tempChanged(_ sender: Any) {
        if appConfiguration.appLocked() {
            // Do nothing since app is locked
            return
        }
        if let text = targetTempField.text, let newTemp: Int = Int(text) {
            if targetTempScope! == .bed {
                setButton.isEnabled = newTemp >= 0 && newTemp < 150
            } else {
                setButton.isEnabled = newTemp >= 0 && newTemp < 500
            }
        } else {
            setButton.isEnabled = false
        }
    }
    
    
    @IBAction func setOff(_ sender: Any) {
        targetTempField.text = "0"
        setTargetTemp(sender)
    }
    
    @IBAction func setButton1Temp(_ sender: Any) {
        targetTempField.text = button1.titleLabel?.text
        setTargetTemp(sender)
    }
    
    @IBAction func setButton2Temp(_ sender: Any) {
        targetTempField.text = button2.titleLabel?.text
        setTargetTemp(sender)
    }
    
    @IBAction func setTargetTemp(_ sender: Any) {
        performSegue(withIdentifier: "backFromSetTemperature", sender: self)
    }
}
