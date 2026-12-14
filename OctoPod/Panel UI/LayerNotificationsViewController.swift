import UIKit

final class LayerNotificationsViewController: PanelGuidanceViewController, UITableViewDataSource, UITableViewDelegate {

    lazy var octoprintClient: OctoPrintClient = (UIApplication.shared.delegate as! AppDelegate).octoprintClient
    
    let tableView = UITableView(frame: .zero, style: .plain)
    let addLayerTextField = UITextField()
    let addLayerButton = UIButton(type: .system)

    private(set) var layers: [String] = []
    private let doneButton = UIButton(type: .system)
    private var listHeight: NSLayoutConstraint!
    private var hasLoadedLayers = false

    private var layerToAdd: String? {
        guard hasLoadedLayers, let number = addLayerTextField.text.flatMap(Int.init),
              !layers.contains(where: { Int($0) == number }) else { return nil }
        return String(number)
    }

    override var maximumWidth: CGFloat { 320 }
    override var footer: UIView? { doneButton }
    override var minimumPinnedBodyHeight: CGFloat { 131 }

    override func viewDidLoad() {
        super.viewDidLoad()


        let title = makeLabel(NSLocalizedString("Notify at Layer", comment: "Title of layer notifications popover"), style: .headline)
        title.accessibilityTraits.insert(.header)
        let header = UIStackView(arrangedSubviews: [iconBadge("bell"), title])
        header.alignment = .center
        header.spacing = 10
        content.addArrangedSubview(header)

        let fieldLabel = makeLabel(NSLocalizedString("Layer", comment: "Number of the layer to notify at"), style: .subheadline)
        fieldLabel.isAccessibilityElement = false
        addLayerTextField.accessibilityLabel = fieldLabel.text
        addLayerTextField.accessibilityIdentifier = "layerNotificationNumber"
        addLayerTextField.borderStyle = .none
        addLayerTextField.keyboardType = .numberPad
        addLayerTextField.autocorrectionType = .no
        addLayerTextField.spellCheckingType = .no
        addLayerTextField.smartDashesType = .no
        addLayerTextField.smartInsertDeleteType = .no
        addLayerTextField.smartQuotesType = .no
        addLayerTextField.textColor = theme.primaryContentColor()
        addLayerTextField.adjustsFontForContentSizeCategory = true
        addLayerTextField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addLayerTextField.addTarget(self, action: #selector(newLayerChanged(_:)), for: .editingChanged)
        let fieldSurface = UIStackView(arrangedSubviews: [addLayerTextField])
        fieldSurface.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 10, bottom: 0, trailing: 10)
        fieldSurface.isLayoutMarginsRelativeArrangement = true
        fieldSurface.backgroundColor = theme.cellBackgroundColor()
        fieldSurface.layer.cornerRadius = 8
        fieldSurface.layer.cornerCurve = .continuous
        let entry = UIStackView(arrangedSubviews: [fieldSurface, addLayerButton])
        entry.spacing = 8
        entry.alignment = .center

        let card = UIStackView(arrangedSubviews: [fieldLabel, entry])
        card.axis = .vertical
        card.spacing = 4
        card.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 8)
        card.isLayoutMarginsRelativeArrangement = true
        card.backgroundColor = theme.backgroundColor()
        card.layer.cornerRadius = 12
        card.layer.cornerCurve = .continuous
        content.addArrangedSubview(card)

        let controls: [UIView] = [addLayerTextField, addLayerButton]
        for control in controls {
            control.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        }
        addLayerButton.setContentHuggingPriority(.required, for: .horizontal)
        addLayerButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        var add = UIButton.Configuration.tinted()
        add.image = UIImage(systemName: "plus")
        add.baseBackgroundColor = theme.tintColor()
        add.baseForegroundColor = theme.primaryContentColor()
        addLayerButton.configuration = add
        addLayerButton.accessibilityLabel = NSLocalizedString("Add Layer", comment: "Accessibility label for adding a layer notification")
        addLayerButton.addTarget(self, action: #selector(addLayerClicked(_:)), for: .touchUpInside)

        doneButton.addTarget(self, action: #selector(dismissPopover), for: .touchUpInside)
        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "layer")
        tableView.alwaysBounceVertical = false
        tableView.contentInsetAdjustmentBehavior = .never
        ThemeUIUtils.applyTheme(table: tableView, staticCells: false)
        tableView.sectionHeaderTopPadding = 0
        tableView.sectionHeaderHeight = .leastNormalMagnitude
        tableView.sectionFooterHeight = .leastNormalMagnitude
        tableView.backgroundColor = theme.backgroundColor()
        tableView.layer.cornerRadius = 12
        tableView.layer.cornerCurve = .continuous
        content.addArrangedSubview(tableView)
        listHeight = tableView.heightAnchor.constraint(equalToConstant: 0)
        listHeight.isActive = true
        updateTypography()
        updateList()
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        refreshLayerNotifications()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if listHeight != nil, previousTraitCollection?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory {
            updateTypography()
            updateList()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        keepVisibleWhileEditing(addLayerTextField)
    }

    private func updateTypography() {
        addLayerTextField.font = UIFont.preferredFont(forTextStyle: .title3, compatibleWith: traitCollection)
        let body = UIFont.preferredFont(forTextStyle: .body, compatibleWith: traitCollection)
        tableView.rowHeight = max(44, ceil(body.lineHeight) + 16)
        configureActionButton(doneButton, title: NSLocalizedString("Done", comment: ""))
    }

    private func updateList() {
        listHeight.constant = CGFloat(min(layers.count, 4)) * tableView.rowHeight
        tableView.isHidden = layers.isEmpty
        tableView.isScrollEnabled = layers.count > 4
        tableView.reloadData()
        enableOrDisableAddButton()
        view.setNeedsLayout()
    }

    @objc private func dismissPopover() {
        dismiss(animated: true)
    }

    // MARK: - Table view data source

    func numberOfSections(in tableView: UITableView) -> Int {
        return 1
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return layers.count
    }
    
    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "layer", for: indexPath)

        // Configure the cell...
        cell.textLabel?.text = layers[indexPath.row]
        cell.textLabel?.font = UIFont.preferredFont(forTextStyle: .body, compatibleWith: traitCollection)
        cell.selectionStyle = .none

        return cell
    }
    
    // MARK: - UITableViewDelegate
    
    func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        ThemeUIUtils.themeCell(cell: cell)
    }

    func tableView(_ tableView: UITableView, commit editingStyle: UITableViewCell.EditingStyle, forRowAt indexPath: IndexPath) {
        if editingStyle == .delete {
            let layerToDelete = layers[indexPath.row]
            // Assume operation was successful
            layers.remove(at: indexPath.row)
            // Refresh UI table
            updateList()

            // Delete layer notification by letting OctoPod plugin for OctoPrint know
            self.octoprintClient.layerNotification(layer: layerToDelete, add: false) { (requested: Bool, error: Error?, response: HTTPURLResponse) in
                guard !requested else { return }
                DispatchQueue.main.async {
                    // Show alert in case of error and refetch layers from plugin
                    self.showAlert(NSLocalizedString("Warning", comment: ""), message: String(format: NSLocalizedString("Failed to delete layer notification", comment: ""), response.statusCode))
                    // Refresh list of layer notifications with existing ones on the server
                    self.refreshLayerNotifications()
                }
            }
        }
    }

    func tableView(_ tableView: UITableView, editingStyleForRowAt indexPath: IndexPath) -> UITableViewCell.EditingStyle {
        return tableView.isEditing ? .none : .delete
    }
    
    // MARK: Button actions

    @objc private func addLayerClicked(_ sender: Any) {
        if let newLayer = layerToAdd {
            // Assume operation was successful
            layers.append(newLayer)
            layers = sortedLayers(input: layers)
            // Refresh UI table
            updateList()

            // Add layer notification by letting OctoPod plugin for OctoPrint know
            self.octoprintClient.layerNotification(layer: newLayer, add: true) { (requested: Bool, error: Error?, response: HTTPURLResponse) in
                guard !requested else { return }
                DispatchQueue.main.async {
                    // Show alert in case of error and refetch layers from plugin
                    self.showAlert(NSLocalizedString("Warning", comment: ""), message: String(format: NSLocalizedString("Failed to add new layer notification", comment: ""), response.statusCode))
                    // Refresh list of layer notifications with existing ones on the server
                    self.refreshLayerNotifications()
                }
            }

            // Reset layer number and disable add button
            addLayerTextField.text = nil
            addLayerButton.isEnabled = false
        }
    }
    
    @objc private func newLayerChanged(_ sender: Any) {
        enableOrDisableAddButton()
    }
    
    // MARK: Private functions
    
    private func refreshLayerNotifications() {
        hasLoadedLayers = false
        enableOrDisableAddButton()
        octoprintClient.getLayerNotifications(callback: { (existingLayers: Array<String>?, error: Error?, response: HTTPURLResponse) in
            DispatchQueue.main.async {
                self.layers = self.sortedLayers(input: existingLayers ?? [])
                self.hasLoadedLayers = error == nil && response.statusCode == 200 && existingLayers != nil
                self.updateList()
                if let error {
                    self.showAlert(NSLocalizedString("Warning", comment: ""), message: error.localizedDescription)
                } else if !self.hasLoadedLayers {
                    self.showAlert(NSLocalizedString("Warning", comment: ""), message: String(format: NSLocalizedString("Failed to get list of layer notifications", comment: ""), response.statusCode))
                }
            }
        })
    }
    
    fileprivate func sortedLayers(input: [String]) -> [String] {
        input.sorted { left, right in
            (Int(left) ?? Int.max) < (Int(right) ?? Int.max)
        }
    }
    
    fileprivate func showAlert(_ title: String, message: String) {
        UIUtils.showAlert(presenter: self, title: title, message: message, done: nil)
    }

    fileprivate func enableOrDisableAddButton() {
        addLayerButton.isEnabled = layerToAdd != nil
    }
}
