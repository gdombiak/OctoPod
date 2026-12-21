import UIKit
import StoreKit  // Import for rating app

class PrinterSubpanelViewController: ThemedStaticUITableViewController, UIPopoverPresentationControllerDelegate, SubpanelViewController, OctoPrintPluginsDelegate, OctoPrintSettingsDelegate {
    
    private static let RATE_APP = "PANEL_RATE_APP"
    private static let TOOLTIP_PRINT_INFO = "PANEL_TOOLTIP_PRINT_INFO"
    private static let TOOLTIP_TEMP_TOOL = "PANEL_TOOLTIP_TEMP_TOOL"
    private static let TOOLTIP_TEMP_BED = "PANEL_TOOLTIP_TEMP_BED"

    enum buttonsScope {
        case all
        case all_except_connect
    }
    
    lazy var octoprintClient: OctoPrintClient = (UIApplication.shared.delegate as! AppDelegate).octoprintClient
    let appConfiguration: AppConfiguration = { return (UIApplication.shared.delegate as! AppDelegate).appConfiguration }()
    lazy var printerManager: PrinterManager = (UIApplication.shared.delegate as! AppDelegate).printerManager!

    @IBOutlet weak var printedTextLabel: UILabel!
    @IBOutlet weak var printTimeTextLabel: UILabel!
    @IBOutlet weak var printTimeLeftTextLabel: UILabel!
    @IBOutlet weak var printEstimatedCompletionTextLabel: UILabel!
    @IBOutlet weak var printerStatusTextLabel: UILabel!
    @IBOutlet weak var tool0TitleLabel: UILabel!
    @IBOutlet weak var bedTextLabel: UILabel!

    @IBOutlet weak var printerStatusLabel: UILabel!
    
    @IBOutlet weak var currentPrintDetailsRow: UITableViewCell!
    @IBOutlet weak var currentPrintActionsRow: UITableViewCell!
    @IBOutlet weak var printingFileLabel: UILabel!
    @IBOutlet weak var printButton: UIButton!
    @IBOutlet weak var restartButton: UIButton!
    @IBOutlet weak var pauseButton: UIButton!
    @IBOutlet weak var cancelButton: UIButton!
    @IBOutlet weak var resumeButton: UIButton!
    
    @IBOutlet weak var progressView: UIProgressView!
    @IBOutlet weak var progressLabel: UILabel!
    @IBOutlet weak var printTimeLabel: UILabel!
    @IBOutlet weak var printTimeLeftLabel: UILabel!
    @IBOutlet weak var printEstimatedCompletionLabel: UILabel!

    var timeToFilament = TimeToFilamentPanelState()
    private var timeToFilamentRowsView: TimeToFilamentRowsView?
    private var timeToFilamentTopConstraint: NSLayoutConstraint?
    private var appliedPrintTimeLeftRowHeight: CGFloat = -1
    private var isUpdatingTimeToFilamentRowHeight = false
    /// Times beginUpdates ran because the filament block's height changed. Countdown ticks that keep the same height do not increment it.
    private(set) var timeToFilamentHeightRefreshCount = 0
    
    @IBOutlet weak var currentHeightRow: UITableViewCell!
    @IBOutlet weak var currentHeightTextLabel: UILabel!
    @IBOutlet weak var currentHeightLabel: UILabel!
    @IBOutlet weak var layerInfoRow: UITableViewCell!
    @IBOutlet weak var layerTextLabel: UILabel!
    @IBOutlet weak var layerNotificationsButton: UIButton!
    @IBOutlet weak var layerLabel: UILabel!
    
    @IBOutlet weak var toolRow0: UITableViewCell!
    @IBOutlet weak var tool0SetTempButton: UIButton!
    @IBOutlet weak var tool0ActualLabel: UILabel!
    @IBOutlet weak var tool0TargetLabel: UILabel!
    @IBOutlet weak var tool0SplitLabel: UILabel!
    
    @IBOutlet weak var toolRow1: UITableViewCell!
    @IBOutlet weak var tool1TitleLabel: UILabel!
    @IBOutlet weak var tool1TitleConstraint: NSLayoutConstraint!
    @IBOutlet weak var tool1SetTempButton: UIButton!
    @IBOutlet weak var tool1ActualLabel: UILabel!
    @IBOutlet weak var tool1TargetLabel: UILabel!
    @IBOutlet weak var tool1SplitLabel: UILabel!
    @IBOutlet weak var chamberTitleLabel: UILabel!
    @IBOutlet weak var chamberSetTempButton: UIButton!
    @IBOutlet weak var chamberActualLabel: UILabel!
    @IBOutlet weak var chamberTargetLabel: UILabel!
    @IBOutlet weak var chamberSplitLabel: UILabel!

    @IBOutlet weak var toolRow2: UITableViewCell!
    @IBOutlet weak var tool2TitleLabel: UILabel!
    @IBOutlet weak var tool2TitleConstraint: NSLayoutConstraint!
    @IBOutlet weak var tool2SetTempButton: UIButton!
    @IBOutlet weak var tool2ActualLabel: UILabel!
    @IBOutlet weak var tool2TargetLabel: UILabel!
    @IBOutlet weak var tool2SplitLabel: UILabel!
    @IBOutlet weak var tool3TitleLabel: UILabel!
    @IBOutlet weak var tool3SetTempButton: UIButton!
    @IBOutlet weak var tool3ActualLabel: UILabel!
    @IBOutlet weak var tool3TargetLabel: UILabel!
    @IBOutlet weak var tool3SplitLabel: UILabel!

    @IBOutlet weak var toolRow3: UITableViewCell!
    @IBOutlet weak var tool4TitleLabel: UILabel!
    @IBOutlet weak var tool4TitleConstraint: NSLayoutConstraint!
    @IBOutlet weak var tool4SetTempButton: UIButton!
    @IBOutlet weak var tool4ActualLabel: UILabel!
    @IBOutlet weak var tool4TargetLabel: UILabel!
    @IBOutlet weak var tool4SplitLabel: UILabel!

    @IBOutlet weak var bedSetTempButton: UIButton!
    @IBOutlet weak var bedActualLabel: UILabel!
    @IBOutlet weak var bedTargetLabel: UILabel!
    @IBOutlet weak var bedSplitLabel: UILabel!
    
    var lastKnownPrintFile: PrintFile?
    private var enclosureInputs: Array<EnclosureInputData> = []

    private var tool0ActualLabelIsVisibile = true
    private var temperatureTipAvailable = false
    
    override var showsSectionCards: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()

        // We used a new XIB (View file) for this cell so register with the table so we can dequeue it later
        tableView.register(UINib(nibName: "EnclosureInputTempCellView", bundle: nil), forCellReuseIdentifier: "SensorDataCell")

        progressView.layer.cornerRadius = 4
        progressView.clipsToBounds = true
        printingFileLabel.font = .preferredFont(forTextStyle: .headline)
        printerStatusLabel.font = .preferredFont(forTextStyle: .headline)
        layerNotificationsButton.accessibilityLabel = NSLocalizedString("Notify at Layer", comment: "Title of layer notifications popover")
        let iconConfig = UIImage.SymbolConfiguration(pointSize: 18, weight: .medium)
        if let bellImage = UIImage(systemName: "bell", withConfiguration: iconConfig) {
            ThemeUIUtils.setActionIcon(bellImage, on: layerNotificationsButton)
        }

        if let editImage = UIImage(systemName: "square.and.pencil", withConfiguration: iconConfig) {
            for button in temperatureButtons {
                ThemeUIUtils.setActionIcon(editImage, on: button)
            }
        }
        
        // Deliver taps to row buttons without waiting on the scroll view delay timer.
        tableView.delaysContentTouches = false
        configureExpandedHitTargets()

        // Change color of Cancel button when enabled or disabled
        cancelButton.setTitleColor(UIColor.red, for: .normal)
        cancelButton.setTitleColor(UIColor(red: 167/255, green: 88/255, blue: 88/255, alpha: 1.0), for: .disabled)

        installTimeToFilamentRows()
        clearValues()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        guard isViewLoaded,
              traitCollection.preferredContentSizeCategory != previousTraitCollection?.preferredContentSizeCategory else {
            return
        }
        timeToFilamentRowsView?.applyFonts(compatibleWith: traitCollection)
        updateTimeToFilamentRowHeightIfNeeded()
        for section in 0..<tableView.numberOfSections {
            tableView.headerView(forSection: section)?.textLabel?.font = sectionHeaderFont(for: tableView.traitCollection)
        }
        if tableView.window != nil {
            UIView.performWithoutAnimation {
                tableView.performBatchUpdates(nil)
            }
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateTimeToFilamentRowHeightIfNeeded()
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        themeLabels()
        
        // The panel is not a settings delegate until it appears, so a response
        // that arrived earlier is already in the client cache.
        applyCachedTimeToFilamentLines()
        renderTimeToFilament()

        // Listen to changes to OctoPrint Plugin messages
        octoprintClient.octoPrintPluginsDelegates.append(self)

        // Listen to changes to OctoPrint Settings
        octoprintClient.octoPrintSettingsDelegates.append(self)

        checkTempLabelVisibility()
        
        getEnclosureInputsFromPrinter()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        showTemperatureTipIfVisible()
    }
    
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        
        // Stop listening to changes to OctoPrint Plugin messages
        octoprintClient.remove(octoPrintPluginsDelegate: self)

        // Stop listening to changes to OctoPrint Settings
        octoprintClient.remove(octoPrintSettingsDelegate: self)
    }

    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        // Dispose of any resources that can be recreated.
    }
    
    // MARK: - Table data source
    
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        if section == 2 {
            // Return number of sensors defined in Enclosure plugin (aka inputs)
            return enclosureInputs.count
        }
        return super.tableView(tableView, numberOfRowsInSection: section)
    }
    
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if indexPath.section == 2 {
            let cell = tableView.dequeueReusableCell(withIdentifier: "SensorDataCell", for: indexPath) as! EnclosureTempViewCell
            // Check for weird case when enclosureInputs is still empty
            if enclosureInputs.count > indexPath.row {
                let input = enclosureInputs[indexPath.row]
                let tempUnit = input.celsius ? "C" : "F"
                cell.sensorLabel.text = input.label
                cell.temperatureLabel.text = input.temperature >= 0 ? "\(String(format: "%.1f", input.temperature)) \(tempUnit)" : "-- \(tempUnit)"
                cell.humidityLabel.text = input.humidity >= 0 ? "\(String(format: "%.1f", input.humidity)) %" : "-- %"

            } else {
                cell.sensorLabel.text = ""
                cell.temperatureLabel.text = ""
                cell.humidityLabel.text = ""
            }
            return cell
        }
        return super.tableView(tableView, cellForRowAt: indexPath)
    }
    

    // MARK: - Table view operations

    override func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        guard let title = self.tableView(tableView, titleForHeaderInSection: section), !title.isEmpty else {
            return .leastNonzeroMagnitude
        }
        let font = sectionHeaderFont(for: tableView.traitCollection)
        let width = max(tableView.safeAreaLayoutGuide.layoutFrame.width - 40, 40)
        let textHeight = (title.localizedUppercase as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font],
            context: nil
        ).height
        return max(36, ceil(textHeight) + 18)
    }
    
    override func tableView(_ tableView: UITableView, heightForFooterInSection section: Int) -> CGFloat {
        return 1
    }
    
    override func showsCardBackground(at indexPath: IndexPath) -> Bool {
        // UIKit can still report an estimated rect for a collapsed storyboard row.
        !isCollapsedRow(at: indexPath)
    }

    private func isCollapsedRow(at indexPath: IndexPath) -> Bool {
        switch (indexPath.section, indexPath.row) {
        case (0, 0), (0, 1): return printingFileLabel.text?.isEmpty != false
        case (0, 6): return currentHeightRow.isHidden
        case (0, 7): return layerInfoRow.isHidden
        case (1, 2): return toolRow1.isHidden
        case (1, 3): return toolRow2.isHidden
        case (1, 4): return toolRow3.isHidden
        default: return false
        }
    }

    override func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat {
        if isCollapsedRow(at: indexPath) { return 0 }
        if indexPath.section == 2 {
            return UITableView.automaticDimension
        }
        if indexPath.section == 0, indexPath.row == 4, let height = printTimeLeftRowHeight() {
            return height
        }
        return super.tableView(tableView, heightForRowAt: indexPath)
    }
    
    override func tableView(_ tableView: UITableView, indentationLevelForRowAt indexPath: IndexPath) -> Int {
         if indexPath.section == 2 {
            let newIndexPath = IndexPath(row: 0, section: indexPath.section)
            return super.tableView(tableView, indentationLevelForRowAt: newIndexPath)
        }
        return super.tableView(tableView, indentationLevelForRowAt: indexPath)

    }
    
    override func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        super.tableView(tableView, willDisplay: cell, forRowAt: indexPath)
        let theme = Theme.currentTheme()
        if indexPath.section == 2 {
            let cell = cell as! EnclosureTempViewCell
            let valueColor = theme.primaryContentColor()
            cell.sensorLabel.textColor = theme.secondaryContentColor()
            cell.temperatureLabel.textColor = valueColor
            cell.humidityLabel.textColor = valueColor
        }
    }

    override func tableView(_ tableView: UITableView, willDisplayHeaderView view: UIView, forSection section: Int) {
        super.tableView(tableView, willDisplayHeaderView: view, forSection: section)
        if let header = view as? UITableViewHeaderFooterView {
            header.textLabel?.font = sectionHeaderFont(for: tableView.traitCollection)
            header.textLabel?.numberOfLines = 0
        }
    }

    private func sectionHeaderFont(for traits: UITraitCollection) -> UIFont {
        UIFontMetrics(forTextStyle: .subheadline).scaledFont(
            for: .systemFont(ofSize: 14, weight: .semibold), maximumPointSize: 24, compatibleWith: traits
        )
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        // If no enclosure inputs then hide the Enclosures section
        if (section == 2) {
            if (enclosureInputs.count == 0) {
                return nil
            }
        }
        return super.tableView(tableView, titleForHeaderInSection: section)
    }

    // MARK: - UIScrollViewDelegate

    override func scrollViewDidScroll(_ scrollView: UIScrollView) {
        checkTempLabelVisibility()
    }

    override func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate {
            showTemperatureTipIfVisible()
        }
    }

    override func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        showTemperatureTipIfVisible()
    }
    
    // MARK: - OctoPrintPluginsDelegate
     
    func pluginMessage(plugin: String, data: NSDictionary) {
        if plugin == Plugins.DISPLAY_LAYER_PROGRESS {
            self.updateLayerPlugin(plugin, data: data)
        } else if plugin == Plugins.ENCLOSURE {
            self.updateEnclosurePlugin(plugin, data: data)
        }
    }
    
    // MARK: - OctoPrintSettingsDelegate
    
    func enclosureInputsChanged() {
        DispatchQueue.main.async {
            self.getEnclosureInputsFromPrinter()
            self.tableView.reloadData()
        }
    }

    // MARK: - Navigation

    // In a storyboard-based application, you will often want to do a little preparation before navigation
    override func prepare(for segue: UIStoryboardSegue, sender: Any?) {
        if let temperature = segue.destination as? SetTargetTempViewController {
            let target: (scope: SetTargetTempViewController.TargetScope, title: UILabel?, button: UIButton)
            switch segue.identifier {
            case "set_target_temp_bed":
                target = (.bed, bedTextLabel, bedSetTempButton)
            case "set_target_temp_chamber":
                target = (.chamber, chamberTitleLabel, chamberSetTempButton)
            case "set_target_temp_tool0":
                target = (.tool0, tool0TitleLabel, tool0SetTempButton)
            case "set_target_temp_tool1":
                target = (.tool1, tool1TitleLabel, tool1SetTempButton)
            case "set_target_temp_tool2":
                target = (.tool2, tool2TitleLabel, tool2SetTempButton)
            case "set_target_temp_tool3":
                target = (.tool3, tool3TitleLabel, tool3SetTempButton)
            case "set_target_temp_tool4":
                target = (.tool4, tool4TitleLabel, tool4SetTempButton)
            default:
                return
            }

            temperature.targetTempScope = target.scope
            temperature.temperatureTitle = target.title?.text
            temperature.popoverPresentationController?.delegate = self
            temperature.popoverPresentationController?.sourceRect = CGRect(x: target.button.bounds.midX, y: 0, width: 0, height: 0)
            temperature.prepareToPresent(from: self)
        } else if segue.identifier == "bed_tooltip", let controller = segue.destination as? PanelTipViewController {
            controller.popoverPresentationController?.delegate = self
            controller.prepareToPresent(from: self)
            // Make the popover appear at the middle of the button
            segue.destination.popoverPresentationController!.sourceRect = CGRect(x: bedSetTempButton.frame.size.width/2, y: 0 , width: 0, height: 0)
        } else if segue.identifier == "tool0_tooltip", let controller = segue.destination as? PanelTipViewController {
            controller.popoverPresentationController?.delegate = self
            controller.prepareToPresent(from: self)
            // Make the popover appear at the middle of the button
            segue.destination.popoverPresentationController!.sourceRect = CGRect(x: tool0SetTempButton.frame.size.width/2, y: 0 , width: 0, height: 0)
        } else if segue.identifier == "chamber_tooltip", let controller = segue.destination as? PanelTipViewController {
            controller.popoverPresentationController?.delegate = self
            controller.prepareToPresent(from: self)
            // Make the popover appear at the middle of the button
            segue.destination.popoverPresentationController!.sourceRect = CGRect(x: chamberSetTempButton.frame.size.width/2, y: 0 , width: 0, height: 0)
        } else if let notifications = segue.destination as? LayerNotificationsViewController {
            notifications.octoprintClient = octoprintClient
            notifications.popoverPresentationController?.delegate = self
            notifications.prepareToPresent(from: self)
        }
    }
    
    override func shouldPerformSegue(withIdentifier identifier: String, sender: Any?) -> Bool {
        if identifier == "layer_notifications" {
            if let printer = self.printerManager.getDefaultPrinter() {
                let allowSegue = printer.octopodPluginInstalled
                if !allowSegue {
                    self.showAlert(NSLocalizedString("Alert", comment: ""), message: NSLocalizedString("Install OctoPod plugin for OctoPrint to receive layer notifications", comment: ""))
                }
                return allowSegue
            }
        }
        // Allow any other segue to execute
        return true
    }
    
    // MARK: - SubpanelViewController

    func printerSelectedChanged() {
        clearValues()
        DispatchQueue.main.async {
            self.getEnclosureInputsFromPrinter()
            self.tableView.reloadData()
        }
    }
    
    func currentStateUpdated(event: CurrentStateEvent) {
        // Check if we should prompt user to rate app
        checkRateApp(event: event)
        
        DispatchQueue.main.async {
            var reloadTable = false
            
            if let state = event.state {
                self.printerStatusLabel.text = state
            }
            
            if let printFile = event.printFile {
                if self.printingFileLabel.text != printFile.name {
                    self.printingFileLabel.text = printFile.name
                    reloadTable = true
                }
            } else {
                // Hide print job information (and action buttons) only if not printing and there is no print info available
                // Printing and no info available may happen when receiving PrinterStateChanged events
                if self.printingFileLabel.text != "" && event.printing != true {
                    self.printingFileLabel.text = ""
                    reloadTable = true
                }
            }
            self.lastKnownPrintFile = event.printFile
            self.refrechCurrentPrintButtons(event: event)

            if let progress = event.progressCompletion {
                let progressText = String(format: "%.1f", progress)
                self.progressLabel.text = "\(progressText)%"
                self.progressView.setProgress(Float(progressText)! / 100, animated: true) // Convert Float from String to prevent weird behaviors
            }
            
            if let seconds = event.progressPrintTime {
                self.printTimeLabel.text = UIUtils.secondsToPrintTime(seconds: seconds)
            }

            if let seconds = event.progressPrintTimeLeft {
                self.printTimeLeftLabel.text = UIUtils.secondsToTimeLeft(seconds: seconds, includesApproximationPhrase: true, ifZero: "")
                self.printEstimatedCompletionLabel.text = UIUtils.secondsToETA(seconds: seconds)
            } else if event.progressPrintTime != nil {
                self.printTimeLeftLabel.text = NSLocalizedString("Still stabilizing", comment: "Print time is being calculated")
                self.printEstimatedCompletionLabel.text = ""
            }

            self.timeToFilament.noteSelectedPrinter(self.selectedPrinterURL())
            self.timeToFilament.apply(event: event)
            self.renderTimeToFilament()
            
            if let printing = event.printing, let paused = event.paused, let pausing = event.pausing {
                self.layerNotificationsButton.isEnabled = (printing || paused || pausing)  // Cell will be hidden unless DisplayLayerProgress plugin is installed
            }

            if let tool0Actual = event.tool0TempActual {
                self.tool0ActualLabel.text = "\(String(format: "%.1f", tool0Actual)) C"
                self.tool0SplitLabel.isHidden = false
            }
            if let tool0Target = event.tool0TempTarget {
                self.tool0TargetLabel.text = "\(String(format: "%.0f", tool0Target)) C"
                self.tool0SplitLabel.isHidden = false
            }

            if let toolActual = event.tool1TempActual {
                self.tool1ActualLabel.text = "\(String(format: "%.1f", toolActual)) C"
                self.state(view: self.tool1ActualLabel, enable: true)
                self.state(view: self.tool1SplitLabel, enable: true)
                self.state(view: self.tool1TitleLabel, enable: true)
                self.tool1TitleConstraint?.isActive = true
                self.tool1SetTempButton.isEnabled = true
                self.toolRow1.isHidden = false
            }
            if let toolTarget = event.tool1TempTarget {
                self.tool1TargetLabel.text = "\(String(format: "%.0f", toolTarget)) C"
                self.state(view: self.tool1TargetLabel, enable: true)
                self.toolRow1.isHidden = false
            }
            
            if let chamberActual = event.chamberTempActual {
                self.chamberActualLabel.text = "\(String(format: "%.1f", chamberActual)) C"
                self.state(view: self.chamberActualLabel, enable: true)
                self.state(view: self.chamberSplitLabel, enable: true)
                self.state(view: self.chamberTitleLabel, enable: true)
                self.chamberSetTempButton.isEnabled = true
                self.toolRow1.isHidden = false
            }
            if let chamberTarget = event.chamberTempTarget {
                self.chamberTargetLabel.text = "\(String(format: "%.0f", chamberTarget)) C"
                self.state(view: self.chamberTargetLabel, enable: true)
                self.toolRow1.isHidden = false
            }
            
            if let toolActual = event.tool2TempActual {
                self.tool2ActualLabel.text = "\(String(format: "%.1f", toolActual)) C"
                self.state(view: self.tool2ActualLabel, enable: true)
                self.state(view: self.tool2SplitLabel, enable: true)
                self.state(view: self.tool2TitleLabel, enable: true)
                self.tool2TitleConstraint?.isActive = true
                self.tool2SetTempButton.isEnabled = true
                self.toolRow2.isHidden = false
            }
            if let toolTarget = event.tool2TempTarget {
                self.tool2TargetLabel.text = "\(String(format: "%.0f", toolTarget)) C"
                self.state(view: self.tool2TargetLabel, enable: true)
                self.toolRow2.isHidden = false
            }
            
            if let toolActual = event.tool3TempActual {
                self.tool3ActualLabel.text = "\(String(format: "%.1f", toolActual)) C"
                self.state(view: self.tool3ActualLabel, enable: true)
                self.state(view: self.tool3SplitLabel, enable: true)
                self.state(view: self.tool3TitleLabel, enable: true)
                self.tool3SetTempButton.isEnabled = true
                self.toolRow2.isHidden = false
            }
            if let toolTarget = event.tool3TempTarget {
                self.tool3TargetLabel.text = "\(String(format: "%.0f", toolTarget)) C"
                self.state(view: self.tool3TargetLabel, enable: true)
                self.toolRow2.isHidden = false
            }
            
            if let toolActual = event.tool4TempActual {
                self.tool4ActualLabel.text = "\(String(format: "%.1f", toolActual)) C"
                self.state(view: self.tool4ActualLabel, enable: true)
                self.state(view: self.tool4SplitLabel, enable: true)
                self.state(view: self.tool4TitleLabel, enable: true)
                self.tool4TitleConstraint?.isActive = true
                self.tool4SetTempButton.isEnabled = true
                self.toolRow3.isHidden = false
            }
            if let toolTarget = event.tool4TempTarget {
                self.tool4TargetLabel.text = "\(String(format: "%.0f", toolTarget)) C"
                self.state(view: self.tool4TargetLabel, enable: true)
                self.toolRow3.isHidden = false
            }
            
            if let bedActual = event.bedTempActual {
                self.bedActualLabel.text = "\(String(format: "%.1f", bedActual)) C"
                self.bedSplitLabel.isHidden = false
            }
            if let bedTarget = event.bedTempTarget {
                self.bedTargetLabel.text = "\(String(format: "%.0f", bedTarget)) C"
                self.bedSplitLabel.isHidden = false
            }
            
            if let disconnected = event.closedOrError {
                self.temperatureTipAvailable = !disconnected
                self.bedSetTempButton.isEnabled = !disconnected
                self.tool0SetTempButton.isEnabled = !disconnected
                if disconnected {
                    self.tool1SetTempButton.isEnabled = false
                    self.chamberSetTempButton.isEnabled = false
                    self.tool2SetTempButton.isEnabled = false
                    self.tool3SetTempButton.isEnabled = false
                    self.tool4SetTempButton.isEnabled = false
                }
            }
            
            if reloadTable && self.view.window != nil {
                // Force to recalculate rows height since cells may be visible
                self.tableView.reloadData()
                self.checkTempLabelVisibility()
            }
            self.showTemperatureTipIfVisible()
        }
    }
    
    func position() -> Int {
        return 0
    }

    // MARK: - UIPopoverPresentationControllerDelegate
    
    func adaptivePresentationStyle(for controller: UIPresentationController) -> UIModalPresentationStyle {
        return UIModalPresentationStyle.none
    }
    
    // We need to add this so it works on iPhone plus in landscape mode
    func adaptivePresentationStyle(for controller: UIPresentationController, traitCollection: UITraitCollection) -> UIModalPresentationStyle {
        return UIModalPresentationStyle.none
    }

    // MARK: - Print Action Buttons

    @IBAction func restartJob(_ sender: Any) {
        showConfirm(message: NSLocalizedString("Do you want to restart print job from the beginning?", comment: ""), yes: { (UIAlertAction) in
            let generator = UINotificationFeedbackGenerator()
            generator.prepare()
            self.octoprintClient.restartCurrentJob { (requested: Bool, error: Error?, response: HTTPURLResponse) in
                if requested {
                    DispatchQueue.main.async {
                        generator.notificationOccurred(.success)
                    }
                } else {
                    NSLog("Error requesting to restart current job: \(String(describing: error?.localizedDescription)). Http response: \(response.statusCode)")
                    self.showAlert(NSLocalizedString("Job", comment: ""), message: NSLocalizedString("Notify failed restart job", comment: ""))
                }
            }
        }, no: { (UIAlertAction) -> Void in
            // Do nothing
        })
        if let printer = printerManager.getDefaultPrinter() {
            IntentsDonations.donateRestartJob(printer: printer)
        }
    }
    
    @IBAction func pauseJob(_ sender: Any) {
        let action = {
            let generator = UINotificationFeedbackGenerator()
            generator.prepare()
            self.octoprintClient.pauseCurrentJob { (requested: Bool, error: Error?, response: HTTPURLResponse) in
                if requested {
                    DispatchQueue.main.async {
                        generator.notificationOccurred(.success)
                    }
                } else {
                    NSLog("Error requesting to pause current job: \(String(describing: error?.localizedDescription)). Http response: \(response.statusCode)")
                    self.showAlert(NSLocalizedString("Job", comment: ""), message: NSLocalizedString("Notify failed pause job", comment: ""))
                }
            }
            if let printer = self.printerManager.getDefaultPrinter() {
                IntentsDonations.donatePauseJob(printer: printer)
            }
        }
        if appConfiguration.confirmationPausePrint() {
            showConfirm(message: NSLocalizedString("Do you want to pause print?", comment: "")) { (UIAlertAction) in
                action()
            } no: { (UIAlertAction) in
                // Do nothing
            }
        } else {
            action()
        }
    }
    
    @IBAction func cancelJob(_ sender: Any) {
        showConfirm(message: NSLocalizedString("Do you want to cancel job?", comment: ""), yes: { (UIAlertAction) in
            let generator = UINotificationFeedbackGenerator()
            generator.prepare()
            self.octoprintClient.cancelCurrentJob { (requested: Bool, error: Error?, response: HTTPURLResponse) in
                if requested {
                    DispatchQueue.main.async {
                        generator.notificationOccurred(.success)
                    }
                } else {
                    NSLog("Error requesting to cancel current job: \(String(describing: error?.localizedDescription)). Http response: \(response.statusCode)")
                    self.showAlert(NSLocalizedString("Job", comment: ""), message: NSLocalizedString("Notify failed cancel job", comment: ""))
                }
            }
        }, no: { (UIAlertAction) -> Void in
            // Do nothing
        })
        if let printer = printerManager.getDefaultPrinter() {
            IntentsDonations.donateCancelJob(printer: printer)
        }
    }
    
    @IBAction func printJob(_ sender: Any) {
        if let lastFile = lastKnownPrintFile {
            let action = {
                let generator = UINotificationFeedbackGenerator()
                generator.prepare()
                self.octoprintClient.printFile(origin: lastFile.origin!, path: lastFile.path!) { (requested: Bool, error: Error?, response: HTTPURLResponse) in
                    if requested {
                        DispatchQueue.main.async {
                            generator.notificationOccurred(.success)
                        }
                    } else {
                        NSLog("Error requesting to reprint file: \(String(describing: error?.localizedDescription)). Http response: \(response.statusCode)")
                        self.showAlert(NSLocalizedString("Job", comment: ""), message: NSLocalizedString("Notify failed print job again", comment: ""))
                    }
                }
            }
            if appConfiguration.confirmationStartPrint() {
                showConfirm(message: NSLocalizedString("Do you want to print this file?", comment: "")) { (UIAlertAction) in
                    action()
                } no: { (UIAlertAction) in
                    // Do nothing
                }
            } else {
                action()
            }
        }
    }
    
    @IBAction func resumeJob(_ sender: Any) {
        let action = {
            let generator = UINotificationFeedbackGenerator()
            generator.prepare()
            self.octoprintClient.resumeCurrentJob { (requested: Bool, error: Error?, response: HTTPURLResponse) in
                if requested {
                    DispatchQueue.main.async {
                        generator.notificationOccurred(.success)
                    }
                } else {
                    NSLog("Error requesting to resume current job: \(String(describing: error?.localizedDescription)). Http response: \(response.statusCode)")
                    self.showAlert(NSLocalizedString("Job", comment: ""), message: NSLocalizedString("Notify failed resume job", comment: ""))
                }
            }
            if let printer = self.printerManager.getDefaultPrinter() {
                IntentsDonations.donateResumeJob(printer: printer)
            }
        }
        if appConfiguration.confirmationResumePrint() {
            showConfirm(message: NSLocalizedString("Do you want to resume printing?", comment: "")) { (UIAlertAction) in
                action()
            } no: { (UIAlertAction) in
                // Do nothing
            }
        } else {
            action()
        }
    }

    // MARK: - Rate app - Private functions

    // Ask user to rate app. We will ask a maximum of 3 times and only after a job is 100% done.
    // We will ask when job #2, #7 or #13 are done. Only for iOS 10.3 or newer installations
    fileprivate func checkRateApp(event: CurrentStateEvent) {
        let firstAsk = 1
        let secondAsk = 6
        let thirdAsk = 12
        if let progress = event.progressCompletion {
            // Ask users to rate the app only when print job was completed (and after X number of jobs were done)
            if progress == 100 && progressView.progress < 1 {
                let defaults = UserDefaults.standard
                let counter = defaults.integer(forKey: PrinterSubpanelViewController.RATE_APP)
                if counter > thirdAsk {
                    // Stop asking user to rate app
                    return
                }
                if counter == firstAsk || counter == secondAsk || counter == thirdAsk {
                    // Prompt user to rate the app
                    // Wait 2 seconds before prompting so UI can refresh progress
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                        if let windowScene = SceneInterfaceOrientation.windowScene(for: self.view) {
                            SKStoreReviewController.requestReview(in: windowScene)
                        }
                    }
                }
                // Increment count
                defaults.set(counter + 1, forKey: PrinterSubpanelViewController.RATE_APP)
            }
        }
    }
    
    // MARK: - Private functions
    
    fileprivate func refrechCurrentPrintButtons(event: CurrentStateEvent) {
        if let pausing = event.pausing, pausing {
            // We are pausing so show Print (disabled), Pause (disabled) and Cancel (disabled)
            self.printButton.isHidden = false
            self.printButton.isEnabled = false
            self.pauseButton.isHidden = false
            self.pauseButton.isEnabled = false
            self.cancelButton.isHidden = false
            self.cancelButton.isEnabled = false

            self.restartButton.isHidden = true
            self.resumeButton.isHidden = true
        } else if let cancelling = event.cancelling, cancelling {
            // We are cancelling so show Print (disabled), Pause (disabled) and Cancel (disabled)
            self.printButton.isHidden = false
            self.printButton.isEnabled = false
            self.pauseButton.isHidden = false
            self.pauseButton.isEnabled = false
            self.cancelButton.isHidden = false
            self.cancelButton.isEnabled = false

            self.restartButton.isHidden = true
            self.resumeButton.isHidden = true
        } else if let paused = event.paused, paused {
            // We are paused so offer Restart, Resume and Cancel
            self.restartButton.isHidden = false
            self.restartButton.isEnabled = !appConfiguration.appLocked()
            self.resumeButton.isHidden = false
            self.resumeButton.isEnabled = !appConfiguration.appLocked()
            self.cancelButton.isHidden = false
            self.cancelButton.isEnabled = !appConfiguration.appLocked()

            self.pauseButton.isHidden = true
            self.printButton.isHidden = true
        } else if let printing = event.printing, printing {
            // We are printing so show Print (disabled), Pause and Cancel
            self.printButton.isHidden = false
            self.printButton.isEnabled = false
            self.pauseButton.isHidden = false
            self.pauseButton.isEnabled = !appConfiguration.appLocked()
            self.cancelButton.isHidden = false
            self.cancelButton.isEnabled = !appConfiguration.appLocked()

            self.restartButton.isHidden = true
            self.resumeButton.isHidden = true
        } else if let printFile = event.printFile {
            // We are not printing so show Print (disabled?), Pause (disabled) and Cancel (disabled)
            self.printButton.isHidden = false
            self.printButton.isEnabled = printFile.name != nil && !appConfiguration.appLocked()
            self.pauseButton.isHidden = false
            self.pauseButton.isEnabled = false
            self.cancelButton.isHidden = false
            self.cancelButton.isEnabled = false

            self.restartButton.isHidden = true
            self.resumeButton.isHidden = true
        }
    }
    
    fileprivate func updateLayerPlugin(_ plugin: String, data: NSDictionary) {
        if plugin == Plugins.DISPLAY_LAYER_PROGRESS {
            if let totalLayer = data["totalLayer"] as? String, let currentLayer = data["currentLayer"] as? String, let currentHeight = data["currentHeightFormatted"] as? String, let totalHeight = data["totalHeightFormatted"] as? String {
                // Refresh UI
                DispatchQueue.main.async {
                    if self.currentHeightRow.isHidden || self.layerInfoRow.isHidden {
                        self.layerInfoRow.isHidden = false
                        self.currentHeightRow.isHidden = false
                        // Force to recalculate rows height since cell is no longer hidden
                        self.tableView.reloadData()
                    }
                    self.currentHeightLabel.text = "\(currentHeight) / \(totalHeight)"
                    self.layerLabel.text = "\(currentLayer) / \(totalLayer)"
                }
            }
        } else {
            NSLog("Unknown layer info plugin: \(plugin)")
        }
    }
    
    fileprivate func updateEnclosurePlugin(_ plugin: String, data: NSDictionary) {
        if let sensorsData = data["sensor_data"] as? NSArray {
            var changedData = false
            for case let sensorData as NSDictionary in sensorsData {
                if let index_id = sensorData["index_id"] as? Int16, let temperature = sensorData["temperature"] as? Double, let humidity = sensorData["humidity"] as? Double {
                    if let inputData = enclosureInputs.first(where: {$0.index == index_id}) {
                        inputData.set(temperature: temperature, humidity: humidity)
                        changedData = true
                    }
                } else {
                    NSLog("Enclosure plugin - Sensor Data with unknown format: \(sensorData)")
                }
            }
            if changedData {
                DispatchQueue.main.async {
                    self.tableView.reloadData()
                }
            }
        }
    }
        
    fileprivate func getEnclosureInputsFromPrinter() {
        if let printer = printerManager.getDefaultPrinter(), let inputs = printer.enclosureInputs {
            // Store existing inputs of the selected printer (store as Array)
            var newInputs = Array<EnclosureInputData>()
            for enclosureInput in inputs {
                if enclosureInput.type == "temperature_sensor" {
                    newInputs.append(EnclosureInputData(index: enclosureInput.index_id, label: enclosureInput.label, temperature: -1, celsius: !enclosureInput.use_fahrenheit, humidity: -1))
                }
            }
            // Sort array by label for convenience/consistency
            newInputs.sort {
                return $0.label < $1.label
            }
            enclosureInputs = newInputs
        } else {
            enclosureInputs = []
        }
    }
    
    private func showTemperatureTipIfVisible() {
        guard temperatureTipAvailable, let window = viewIfLoaded?.window,
              let navigation = navigationController,
              let panel = navigation.topViewController as? PanelViewController,
              panel.subpanelsView.isHidden == false,
              let current = panel.subpanelsViewController?.currentSubpanelViewController() as? PrinterSubpanelViewController,
              current === self,
              navigation.tabBarController?.selectedViewController === navigation,
              navigation.tabBarController?.presentedViewController == nil,
              navigation.presentedViewController == nil, panel.presentedViewController == nil,
              presentedViewController == nil, !tableView.isDragging, !tableView.isDecelerating else { return }

        let viewport = tableView.bounds.inset(by: tableView.adjustedContentInset)
        let tips: [(key: String, segue: String, button: UIButton)] = [
            (Self.TOOLTIP_TEMP_BED, "bed_tooltip", bedSetTempButton),
            (Self.TOOLTIP_TEMP_TOOL, "tool0_tooltip", tool0SetTempButton)
        ]
        for tip in tips {
            guard !UserDefaults.standard.bool(forKey: tip.key),
                  tip.button.isEnabled, !tip.button.isHidden, tip.button.window === window,
                  viewport.contains(tip.button.convert(tip.button.bounds, to: tableView)) else { continue }
            UserDefaults.standard.set(true, forKey: tip.key)
            performSegue(withIdentifier: tip.segue, sender: self)
            return
        }
    }
    
    fileprivate func clearValues() {
        DispatchQueue.main.async {
            self.temperatureTipAvailable = false
            self.printerStatusLabel.text = NSLocalizedString("Offline", comment: "Printer is Offline")
            
            self.printingFileLabel.text = ""

            self.printButton.isHidden = false
            self.printButton.isEnabled = false
            self.restartButton.isHidden = true
            self.pauseButton.isHidden = true
            self.cancelButton.isHidden = true
            self.resumeButton.isHidden = true

            self.progressView.setProgress(0, animated: false)
            self.progressLabel.text = "0%"
            self.printTimeLabel.text = ""
            self.printTimeLeftLabel.text = ""
            self.printEstimatedCompletionLabel.text = ""
            self.timeToFilament.clearContents()
            self.applyCachedTimeToFilamentLines()
            self.renderTimeToFilament()
            
            self.currentHeightRow.isHidden = true   // Hide layer cell until we receive info that needs to be displayed. Comes from plugins, not OctoPrint itself
            self.currentHeightLabel.text = ""
            self.layerInfoRow.isHidden = true   // Hide layer cell until we receive info that needs to be displayed. Comes from plugins, not OctoPrint itself
            self.layerNotificationsButton.isEnabled = false  // Disable layer notifications button until print job is running
            self.layerLabel.text = ""
            
            self.tool0ActualLabel.text = " " // Use empty space to position Extruder label in a good place
            self.tool0TargetLabel.text = ""
            self.tool0SplitLabel.isHidden = true
            // Hide 2nd,3rd,4th,5th extruders and chamber row unless printer reports info
            self.toolRow1.isHidden = true
            self.toolRow2.isHidden = true
            self.toolRow3.isHidden = true
            // Disable tool1 info
            self.state(view: self.tool1ActualLabel, enable: false)
            self.state(view: self.tool1TargetLabel, enable: false)
            self.state(view: self.tool1SplitLabel, enable: false)
            self.state(view: self.tool1TitleLabel, enable: false)
            self.tool1TitleConstraint?.isActive = false
            self.tool1SetTempButton.isEnabled = false
            // Disable chamber info
            self.state(view: self.chamberActualLabel, enable: false)
            self.state(view: self.chamberTargetLabel, enable: false)
            self.state(view: self.chamberSplitLabel, enable: false)
            self.state(view: self.chamberTitleLabel, enable: false)
            self.chamberSetTempButton.isEnabled = false
            // Disable tool2 info
            self.state(view: self.tool2ActualLabel, enable: false)
            self.state(view: self.tool2TargetLabel, enable: false)
            self.state(view: self.tool2SplitLabel, enable: false)
            self.state(view: self.tool2TitleLabel, enable: false)
            self.tool2TitleConstraint?.isActive = false
            self.tool2SetTempButton.isEnabled = false
            // Disable tool3 info
            self.state(view: self.tool3ActualLabel, enable: false)
            self.state(view: self.tool3TargetLabel, enable: false)
            self.state(view: self.tool3SplitLabel, enable: false)
            self.state(view: self.tool3TitleLabel, enable: false)
            self.tool3SetTempButton.isEnabled = false
            // Disable tool4 info
            self.state(view: self.tool4ActualLabel, enable: false)
            self.state(view: self.tool4TargetLabel, enable: false)
            self.state(view: self.tool4SplitLabel, enable: false)
            self.state(view: self.tool4TitleLabel, enable: false)
            self.tool4TitleConstraint?.isActive = false
            self.tool4SetTempButton.isEnabled = false

            self.bedActualLabel.text = "            " // Use empty spaces to position Bed label in a good place
            self.bedTargetLabel.text = "        " // Use empty spaces to position Bed label in a good place
            self.bedSplitLabel.isHidden = true
            
            // Disable these buttons
            self.bedSetTempButton.isEnabled = false
            self.tool0SetTempButton.isEnabled = false
            
            // Force to recalculate rows height since cells may not be visible
            self.tableView.reloadData()
            self.checkTempLabelVisibility()
        }
    }
    
    fileprivate func state(view: UILabel, enable: Bool) {
        view.isEnabled = enable
        view.alpha = enable ? 1.0 : 0.6
    }
    
    /// Call from **main thread**. Alert if visibility of tool0ActualLabel has changed
    fileprivate func checkTempLabelVisibility() {
        let currentVisiblity = tempLabelVisible()
        if tool0ActualLabelIsVisibile != currentVisiblity {
            tool0ActualLabelIsVisibile = currentVisiblity
            // Alert listeners about change in visibility
            if let parentVC = parent?.parent as? SubpanelsViewController {
                parentVC.toolLabelVisibilityChanged()
            }
        }
    }

    /// Call from **main thread**. Returns true if actual temperature of tool 0
    /// is fully visible in the UI
    func tempLabelVisible() -> Bool {
        let rowOrigin = toolRow0.frame.origin
        let labelFrame = tool0ActualLabel.frame
        let labelOrigin = labelFrame.origin
        let thePosition: CGRect =  CGRect(x: rowOrigin.x + labelOrigin.x, y: rowOrigin.y + labelOrigin.y, width: labelFrame.width, height: labelFrame.height)

        return tableView.bounds.contains(thePosition)
    }
    
    func timeToFilamentLinesChanged(_ lines: [TimeToFilamentDisplayLine], printerURL: String) {
        // The client already accepted this delivery. `lines` is that captured list. Apply on the
        // next turn from the cache, so a printer switch or hostname edit cannot paint it.
        _ = lines
        DispatchQueue.main.async {
            let current = self.octoprintClient.timeToFilamentService.linesIfCurrent(printerURL: printerURL)
            self.timeToFilament.applyDeliveredLines(printerURL: printerURL, selectedPrinterURL: self.selectedPrinterURL(), currentLines: current)
            self.renderTimeToFilament()
        }
    }

    private func selectedPrinterURL() -> String? {
        printerManager.getDefaultPrinter()?.objectID.uriRepresentation().absoluteString
    }

    /// Labels for the selected printer. Matches stay until a current message replaces them.
    private func applyCachedTimeToFilamentLines() {
        timeToFilament.noteSelectedPrinter(selectedPrinterURL())
        if let url = timeToFilament.selectedPrinterURL,
           let lines = octoprintClient.cachedTimeToFilamentLines(printerURL: url) {
            timeToFilament.apply(lines: lines, printerURL: url)
        }
    }

    private func installTimeToFilamentRows() {
        guard let titleLabel = printTimeLeftTextLabel, let valueLabel = printTimeLeftLabel, let content = titleLabel.superview else {
            return
        }
        let bottom = content.constraints.first { constraint in
            constraint.firstAttribute == .bottom && constraint.secondItem as AnyObject === titleLabel
        }
        guard let bottom = bottom else {
            return
        }
        bottom.isActive = false
        let rowsView = TimeToFilamentRowsView()
        rowsView.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(rowsView)
        let top = rowsView.topAnchor.constraint(equalTo: titleLabel.bottomAnchor)
        timeToFilamentTopConstraint = top
        NSLayoutConstraint.activate([
            top,
            rowsView.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            rowsView.trailingAnchor.constraint(equalTo: valueLabel.trailingAnchor),
            content.bottomAnchor.constraint(equalTo: rowsView.bottomAnchor, constant: bottom.constant)
        ])
        timeToFilamentRowsView = rowsView
    }

    func renderTimeToFilament() {
        let rows = timeToFilament.rows(includesApproximationPhrase: true)
        let theme = Theme.currentTheme()
        timeToFilamentRowsView?.labelColor = theme.secondaryContentColor()
        timeToFilamentRowsView?.valueColor = theme.primaryContentColor()
        timeToFilamentRowsView?.rows = rows
        let gap: CGFloat = rows.isEmpty ? 0 : 12
        if timeToFilamentTopConstraint?.constant != gap {
            timeToFilamentTopConstraint?.constant = gap
        }
        updateTimeToFilamentRowHeightIfNeeded()
    }

    /// Asks the table to resize the Print Time Left cell when wrapped text needs a different height.
    /// A countdown that still fits the current lines does not reload or animate the table.
    private func updateTimeToFilamentRowHeightIfNeeded() {
        guard !isUpdatingTimeToFilamentRowHeight, let height = printTimeLeftRowHeight() else {
            return
        }
        guard abs(height - appliedPrintTimeLeftRowHeight) > 1 else {
            return
        }
        appliedPrintTimeLeftRowHeight = height
        guard view.window != nil else {
            return
        }
        if let cell = printTimeLeftTextLabel.superview?.superview as? UITableViewCell,
           abs(cell.bounds.height - height) <= 1 {
            return
        }
        isUpdatingTimeToFilamentRowHeight = true
        timeToFilamentHeightRefreshCount += 1
        UIView.performWithoutAnimation {
            tableView.beginUpdates()
            tableView.endUpdates()
        }
        isUpdatingTimeToFilamentRowHeight = false
    }

    /// Print Time Left is the fifth static cell. Its storyboard height is the title line.
    /// The filament block below that title has to be included or wrapped text is clipped.
    private func printTimeLeftRowHeight() -> CGFloat? {
        guard let title = printTimeLeftTextLabel, let rowsView = timeToFilamentRowsView else {
            return nil
        }
        let width = currentTimeToFilamentWidth()
        guard width > 1 else {
            return nil
        }
        rowsView.layout(fittingWidth: width)
        let titleHeight = ceil(title.intrinsicContentSize.height)
        let gap = timeToFilamentTopConstraint?.constant ?? 0
        return ceil(6.5 + titleHeight + gap + rowsView.requiredHeight(for: width) + 6)
    }

    private func currentTimeToFilamentWidth() -> CGFloat {
        guard tableView.bounds.width > 1, let content = printTimeLeftTextLabel.superview else {
            return 0
        }
        if let rowsView = timeToFilamentRowsView,
           rowsView.bounds.width > 1,
           abs(content.bounds.width - tableView.bounds.width) < 1 {
            return rowsView.bounds.width
        }
        let margins = content.directionalLayoutMargins
        return max(tableView.bounds.width - margins.leading - margins.trailing, 1)
    }

    private var temperatureControls: [(button: UIButton, label: UILabel)] {
        [(tool0SetTempButton, tool0TitleLabel), (tool1SetTempButton, tool1TitleLabel),
         (tool2SetTempButton, tool2TitleLabel), (tool3SetTempButton, tool3TitleLabel),
         (tool4SetTempButton, tool4TitleLabel), (chamberSetTempButton, chamberTitleLabel),
         (bedSetTempButton, bedTextLabel)]
    }

    private var temperatureButtons: [UIButton] {
        temperatureControls.map(\.button)
    }

    private func configureExpandedHitTargets() {
        for (button, label) in temperatureControls {
            button.accessibilityLabel = label.text
        }
        guard let hitTable = tableView as? PrinterSubpanelTableView else { return }
        hitTable.expandedHitTargets = temperatureControls.map {
            .init(button: $0.button, associatedLabel: $0.label)
        } + [
            .init(button: layerNotificationsButton, associatedLabel: layerTextLabel),
            .init(button: printButton, associatedLabel: nil),
            .init(button: restartButton, associatedLabel: nil),
            .init(button: pauseButton, associatedLabel: nil),
            .init(button: cancelButton, associatedLabel: nil),
            .init(button: resumeButton, associatedLabel: nil)
        ]
    }

    fileprivate func themeLabels() {
        let theme = Theme.currentTheme()
        let textLabelColor = theme.secondaryContentColor()
        let textColor = theme.primaryContentColor()
        let tintColor = theme.tintColor()

        printedTextLabel.textColor = textLabelColor
        printTimeTextLabel.textColor = textLabelColor
        printTimeLeftTextLabel.textColor = textLabelColor
        printEstimatedCompletionTextLabel.textColor = textLabelColor
        timeToFilamentRowsView?.labelColor = textLabelColor
        timeToFilamentRowsView?.valueColor = textColor
        printerStatusTextLabel.textColor = textLabelColor
        currentHeightTextLabel.textColor = textLabelColor
        layerTextLabel.textColor = textLabelColor
        tool0TitleLabel.textColor = textLabelColor
        tool0SplitLabel.textColor = textLabelColor
        bedTextLabel.textColor = textLabelColor
        bedSplitLabel.textColor = textLabelColor
        tool1TitleLabel.textColor = textLabelColor
        tool1SplitLabel.textColor = textLabelColor
        chamberTitleLabel.textColor = textLabelColor
        chamberSplitLabel.textColor = textLabelColor
        tool2TitleLabel.textColor = textLabelColor
        tool2SplitLabel.textColor = textLabelColor
        tool3TitleLabel.textColor = textLabelColor
        tool3SplitLabel.textColor = textLabelColor
        tool4TitleLabel.textColor = textLabelColor
        tool4SplitLabel.textColor = textLabelColor

        printerStatusLabel.textColor = textColor
        printingFileLabel.textColor = textColor
        progressLabel.textColor = textColor
        printTimeLabel.textColor = textColor
        printTimeLeftLabel.textColor = textColor
        printEstimatedCompletionLabel.textColor = textColor
        currentHeightLabel.textColor = textColor
        layerLabel.textColor = textColor
        tool0ActualLabel.textColor = textColor
        tool0TargetLabel.textColor = textColor
        tool1ActualLabel.textColor = textColor
        tool1TargetLabel.textColor = textColor
        chamberActualLabel.textColor = textColor
        chamberTargetLabel.textColor = textColor
        tool2ActualLabel.textColor = textColor
        tool2TargetLabel.textColor = textColor
        tool3ActualLabel.textColor = textColor
        tool3TargetLabel.textColor = textColor
        tool4ActualLabel.textColor = textColor
        tool4TargetLabel.textColor = textColor
        bedActualLabel.textColor = textColor
        bedTargetLabel.textColor = textColor

        progressView.progressTintColor = tintColor
        progressView.trackTintColor = tintColor.withAlphaComponent(0.16)
        layerNotificationsButton.tintColor = tintColor
        for button in temperatureButtons {
            button.tintColor = tintColor
        }
        
        printButton.tintColor = tintColor
        restartButton.tintColor = tintColor
        pauseButton.tintColor = tintColor
        cancelButton.tintColor = tintColor
        resumeButton.tintColor = tintColor
    }
    
    fileprivate func showAlert(_ title: String, message: String) {
        UIUtils.showAlert(presenter: self, title: title, message: message, done: nil)
    }
    
    fileprivate func showConfirm(message: String, yes: @escaping (UIAlertAction) -> Void, no: @escaping (UIAlertAction) -> Void) {
        UIUtils.showConfirm(presenter: self, message: message, yes: yes, no: no)
    }
}

private class EnclosureInputData {
    var index: Int16
    var label: String
    var temperature: Double
    var celsius: Bool
    var humidity: Double
    
    init(index: Int16, label: String, temperature: Double, celsius: Bool, humidity: Double) {
        self.index = index
        self.label = label
        self.temperature = temperature
        self.celsius = celsius
        self.humidity = humidity
    }
    
    func set(temperature: Double, humidity: Double) {
        self.temperature = temperature
        self.humidity = humidity
    }
}

/// Expands compact buttons within their table row and routes taps on paired
/// labels to the temperature or layer popover.
final class PrinterSubpanelTableView: UITableView {
    struct HitTarget {
        weak var button: UIButton?
        weak var associatedLabel: UILabel?
    }

    var expandedHitTargets: [HitTarget] = []

    override func touchesShouldCancel(in view: UIView) -> Bool {
        if view is UIButton {
            return true
        }
        return super.touchesShouldCancel(in: view)
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        guard let hit, !(hit is UIControl),
              let indexPath = indexPathForRow(at: point), let cell = cellForRow(at: indexPath),
              hit.isDescendant(of: cell) else {
            return hit
        }
        var bestButton: UIButton?
        var bestDistance = CGFloat.greatestFiniteMagnitude
        for target in expandedHitTargets {
            guard let button = target.button, button.isDescendant(of: cell), isInteractive(button) else { continue }
            let buttonFrame = button.convert(button.bounds, to: self)
            guard buttonFrame.width > 0, buttonFrame.height > 0 else { continue }
            var hitRect = expandedRect(around: buttonFrame, minimumSize: CGSize(width: 44, height: 44))
            if let label = target.associatedLabel, !label.isHidden, label.alpha > 0.01, label.window === window {
                let labelFrame = label.convert(label.bounds, to: self)
                if labelFrame.width > 0, labelFrame.height > 0 {
                    let combined = buttonFrame.union(labelFrame)
                    hitRect = hitRect.union(expandedRect(around: combined, minimumSize: CGSize(width: 44, height: 44)))
                }
            }
            guard hitRect.contains(point) else { continue }
            let center = CGPoint(x: buttonFrame.midX, y: buttonFrame.midY)
            let distance = hypot(point.x - center.x, point.y - center.y)
            if distance < bestDistance {
                bestDistance = distance
                bestButton = button
            }
        }
        return bestButton ?? hit
    }

    private func isInteractive(_ button: UIButton) -> Bool {
        guard !button.isHidden, button.isEnabled, button.isUserInteractionEnabled,
              button.alpha > 0.01, button.window != nil else { return false }
        var current: UIView? = button.superview
        while let view = current, view !== self {
            if view.isHidden || !view.isUserInteractionEnabled || view.alpha <= 0.01
                || view.bounds.height <= 1 || view.bounds.width <= 1 {
                return false
            }
            current = view.superview
        }
        return current === self
    }

    private func expandedRect(around rect: CGRect, minimumSize: CGSize) -> CGRect {
        let extraWidth = max(0, minimumSize.width - rect.width)
        let extraHeight = max(0, minimumSize.height - rect.height)
        return rect.insetBy(dx: -extraWidth / 2, dy: -extraHeight / 2)
    }
}
