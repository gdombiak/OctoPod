import UIKit

// OctoPrint does not report current fan speed, extruder flow rate or feed rate so we
// initially assume 100% and then just leave last value set by user. Display
// value will go back to 100% if app is terminated
class MoveSubViewController: ThemedStaticUITableViewController, PrinterProfilesDelegate, OctoPrintClientDelegate, AppConfigurationDelegate, DefaultPrinterManagerDelegate, UIPopoverPresentationControllerDelegate {

    let printerManager: PrinterManager = { return (UIApplication.shared.delegate as! AppDelegate).printerManager! }()
    let octoprintClient: OctoPrintClient = { return (UIApplication.shared.delegate as! AppDelegate).octoprintClient }()
    let appConfiguration: AppConfiguration = { return (UIApplication.shared.delegate as! AppDelegate).appConfiguration }()
    let defaultPrinterManager: DefaultPrinterManager = { return (UIApplication.shared.delegate as! AppDelegate).defaultPrinterManager }()

    @IBOutlet weak var flowRateTextLabel: UILabel!
    @IBOutlet weak var fanTextLabel: UILabel!
    @IBOutlet weak var disableMotorLabel: UILabel!
    @IBOutlet weak var feedRateTextLabel: UILabel!
    
    @IBOutlet weak var xyStepSegmentedControl: UISegmentedControl!
    @IBOutlet weak var zStepSegmentedControl: UISegmentedControl!
    @IBOutlet weak var eStepSegmentedControl: UISegmentedControl!
    
    @IBOutlet weak var backButton: UIButton!
    @IBOutlet weak var frontButton: UIButton!
    @IBOutlet weak var leftButton: UIButton!
    @IBOutlet weak var rightButton: UIButton!
    @IBOutlet weak var frontLeadingConstraint: NSLayoutConstraint!
    @IBOutlet weak var backLeadingConstraint: NSLayoutConstraint!
    @IBOutlet weak var rightLeadingConstraint: NSLayoutConstraint!
    
    @IBOutlet weak var upButton: UIButton!
    @IBOutlet weak var downButton: UIButton!
    @IBOutlet weak var downLeadingConstraint: NSLayoutConstraint!
    
    @IBOutlet weak var goHomeXButton: UIButton!
    @IBOutlet weak var goHomeYButton: UIButton!
    @IBOutlet weak var goHomeZButton: UIButton!
    @IBOutlet weak var goHomeButton: UIButton!
    
    @IBOutlet weak var selectExtruderCell: UITableViewCell!
    @IBOutlet weak var selectExtruderLabel: UILabel!
    @IBOutlet weak var selectExtruderSegmentedControl: UISegmentedControl!
    
    @IBOutlet weak var retractButton: UIButton!
    @IBOutlet weak var extrudeButton: UIButton!
    @IBOutlet weak var flowRateLabel: UILabel!
    @IBOutlet weak var flowRateField: UITextField!
    @IBOutlet weak var flowRateSlider: UISlider!
    
    @IBOutlet weak var fanSpeedLabel: UILabel!
    @IBOutlet weak var fanSpeedField: UITextField!
    @IBOutlet weak var fanSpeedSlider: UISlider!
    @IBOutlet weak var xMotorButton: UIButton!
    @IBOutlet weak var yMotorButton: UIButton!
    @IBOutlet weak var zMotorButton: UIButton!
    @IBOutlet weak var eMotorButton: UIButton!
    @IBOutlet weak var allMotorsButton: UIButton!
    @IBOutlet weak var feedRateField: UITextField!
    @IBOutlet weak var feedRateLabel: UILabel!
    @IBOutlet weak var feedRateSlider: UISlider!
    
    @IBOutlet weak var blTouchProbeUpButton: UIButton!
    @IBOutlet weak var blTouchProbeDownButton: UIButton!
    @IBOutlet weak var blTouchSelfTestButton: UIButton!
    @IBOutlet weak var blTouchReleaseAlarmButton: UIButton!
    @IBOutlet weak var blTouchProbeBedButton: UIButton!
    @IBOutlet weak var blTouchSaveSettingsButton: UIButton!

    // Track if axis are inverted
    var invertedX = false
    var invertedY = false
    var invertedZ = false
    
    var selectExtruderCellHeight = CGFloat(0)  // By default hide this cell
    var blTouchCellHeight = CGFloat(0)  // By default hide this cell

    override var showsSectionCards: Bool { true }

    override func showsCardBackground(at indexPath: IndexPath) -> Bool {
        tableView(tableView, heightForRowAt: indexPath) != 0
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        let directions: [(UIButton, String)] = [
            (leftButton, "arrow.left.circle"), (rightButton, "arrow.right.circle"),
            (backButton, "arrow.up.circle"), (frontButton, "arrow.down.circle"),
            (upButton, "arrow.up"), (downButton, "arrow.down")
        ]
        let symbol = UIImage.SymbolConfiguration(pointSize: 26, weight: .medium)
        for (button, name) in directions {
            if let image = UIImage(systemName: name, withConfiguration: symbol) {
                ThemeUIUtils.setActionIcon(image, on: button)
            }
        }
        configureMoveActionIcons()
        
        // Add a 'Cancel' and 'Apply' button on the keyboard
        // When pressed executed the specified selector
        addKeyboardButtons(field: flowRateField, slider: flowRateSlider, cancelSelector: #selector(MoveSubViewController.closeFlowKeyboard), applySelector: #selector(MoveSubViewController.applyFlowKeyboard))

        addKeyboardButtons(field: fanSpeedField, slider: fanSpeedSlider, cancelSelector: #selector(MoveSubViewController.closeFanKeyboard), applySelector: #selector(MoveSubViewController.applyFanKeyboard))

        addKeyboardButtons(field: feedRateField, slider: feedRateSlider, cancelSelector: #selector(MoveSubViewController.closeFeedKeyboard), applySelector: #selector(MoveSubViewController.applyFeedKeyboard))

        // Adjust space between move buttons depending on screen size
        let devicePortrait = SceneInterfaceOrientation.isPortrait(from: view.window)
        let screenHeight = devicePortrait ? UIScreen.main.bounds.height : UIScreen.main.bounds.width
        if screenHeight <= 568 {
            // iPhone 5, 5s, 5c, SE (and older models)
            frontLeadingConstraint.constant = 5
            backLeadingConstraint.constant = 5
            rightLeadingConstraint.constant = 5
            downLeadingConstraint.constant = 5
        } else {
            // Bigger screens so we can have more space between buttons
            frontLeadingConstraint.constant = 10
            backLeadingConstraint.constant = 15
            rightLeadingConstraint.constant = 10
            downLeadingConstraint.constant = 10
        }
        
        // Set default values
        self.flowRateField.text = "100"
        self.flowRateSlider.value = 100
        self.fanSpeedField.text = "0"
        self.fanSpeedSlider.value = 0
        self.feedRateField.text = "100"
        self.feedRateSlider.value = 100
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        
        // Listen to PrintProfile events
        octoprintClient.add(printerProfilesDelegate: self)
        // Listen to events coming from OctoPrintClient
        octoprintClient.add(octoPrintClientDelegate: self)
        // Listen to changes when app is locked or unlocked
        appConfiguration.delegates.append(self)
        // Listen to changes to default printer
        defaultPrinterManager.delegates.append(self)

        refreshNewSelectedPrinter()

        themeLabels()
    }
    
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        
        // Stop listening to PrintProfile events
        octoprintClient.remove(printerProfilesDelegate: self)
        // Stop listening to changes from OctoPrintClient
        octoprintClient.remove(octoPrintClientDelegate: self)
        // Stop listening to changes when app is locked or unlocked
        appConfiguration.remove(appConfigurationDelegate: self)
        // Stop listening to changes to default printer
        defaultPrinterManager.remove(defaultPrinterManagerDelegate: self)
    }

    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        // Dispose of any resources that can be recreated.
    }

    // MARK: - XY Operations

    @IBAction func goBack(_ sender: Any) {
        if let selected = xyStepSegmentedControl.titleForSegment(at: xyStepSegmentedControl.selectedSegmentIndex) {
            let delta = (selected as NSString).floatValue * (invertedY ? -1 : 1)
            let generator = prepareGenerator(delta)
            octoprintClient.move(y: delta) { (requested: Bool, error: Error?, response: HTTPURLResponse) in
                if requested {
                    DispatchQueue.main.async {
                        generator.impactOccurred()
                    }
                } else {
                    // Handle error
                    NSLog("Error moving Y axis. HTTP status code \(response.statusCode)")
                    self.showAlert(message: NSLocalizedString("Failed to request moving back", comment: ""))
                }
            }
        }
    }
    
    @IBAction func goFront(_ sender: Any) {
        if let selected = xyStepSegmentedControl.titleForSegment(at: xyStepSegmentedControl.selectedSegmentIndex) {
            let delta = (selected as NSString).floatValue * (invertedY ? 1 : -1)
            let generator = prepareGenerator(delta)
            octoprintClient.move(y: delta) { (requested: Bool, error: Error?, response: HTTPURLResponse) in
                if requested {
                    DispatchQueue.main.async {
                        generator.impactOccurred()
                    }
                } else {
                    // Handle error
                    NSLog("Error moving Y axis. HTTP status code \(response.statusCode)")
                    self.showAlert(message: NSLocalizedString("Failed to request moving front", comment: ""))
                }
            }
        }
    }
    
    @IBAction func goLeft(_ sender: Any) {
        if let selected = xyStepSegmentedControl.titleForSegment(at: xyStepSegmentedControl.selectedSegmentIndex) {
            let delta = Float(selected)! * (invertedX ? 1 : -1)
            let generator = prepareGenerator(delta)
            octoprintClient.move(x: delta) { (requested: Bool, error: Error?, response: HTTPURLResponse) in
                if requested {
                    DispatchQueue.main.async {
                        generator.impactOccurred()
                    }
                } else {
                    // Handle error
                    NSLog("Error moving X axis. HTTP status code \(response.statusCode)")
                    self.showAlert(message: NSLocalizedString("Failed to request moving left", comment: ""))
                }
            }
        }
    }
    
    @IBAction func goRight(_ sender: Any) {
        if let selected = xyStepSegmentedControl.titleForSegment(at: xyStepSegmentedControl.selectedSegmentIndex) {
            let delta = Float(selected)! * (invertedX ? -1 : 1)
            let generator = prepareGenerator(delta)
            octoprintClient.move(x: delta) { (requested: Bool, error: Error?, response: HTTPURLResponse) in
                if requested {
                    DispatchQueue.main.async {
                        generator.impactOccurred()
                    }
                } else {
                    // Handle error
                    NSLog("Error moving X axis. HTTP status code \(response.statusCode)")
                    self.showAlert(message: NSLocalizedString("Failed to request moving right", comment: ""))
                }
            }
        }
    }
    
    // MARK: - Z Operations

    @IBAction func goUp(_ sender: Any) {
        if let selected = zStepSegmentedControl.titleForSegment(at: zStepSegmentedControl.selectedSegmentIndex) {
            let delta = Float(selected)! * (invertedZ ? -1 : 1)
            let generator = prepareGenerator(delta)
            octoprintClient.move(z: delta) { (requested: Bool, error: Error?, response: HTTPURLResponse) in
                if requested {
                    DispatchQueue.main.async {
                        generator.impactOccurred()
                    }
                } else {
                    // Handle error
                    NSLog("Error moving Z axis. HTTP status code \(response.statusCode)")
                    self.showAlert(message: NSLocalizedString("Failed to request moving up", comment: ""))
                }
            }
        }
    }
    
    @IBAction func goDown(_ sender: Any) {
        if let selected = zStepSegmentedControl.titleForSegment(at: zStepSegmentedControl.selectedSegmentIndex) {
            let delta = Float(selected)! * (invertedZ ? 1 : -1)
            let generator = prepareGenerator(delta)
            octoprintClient.move(z: delta) { (requested: Bool, error: Error?, response: HTTPURLResponse) in
                if requested {
                    DispatchQueue.main.async {
                            generator.impactOccurred()
                    }
                } else {
                    // Handle error
                    NSLog("Error moving Z axis. HTTP status code \(response.statusCode)")
                    self.showAlert(message: NSLocalizedString("Failed to request moving down", comment: ""))
                }
            }
        }
    }
    
    @IBAction func goHome(_ sender: Any) {
        let generator = UINotificationFeedbackGenerator()
        generator.prepare()
        octoprintClient.home(axes: ["x", "y", "z"]) { (requested: Bool, error: Error?, response: HTTPURLResponse) in
            if requested {
                DispatchQueue.main.async {
                    generator.notificationOccurred(.success)
                }
            } else {
                // Handle error
                NSLog("Error going home. HTTP status code \(response.statusCode)")
                self.showAlert(message: NSLocalizedString("Failed to request to go home", comment: ""))
            }
        }
    }

    @IBAction func goHomeX(_ sender: Any) {
        let generator = UINotificationFeedbackGenerator()
        generator.prepare()
        octoprintClient.home(axes: ["x"]) { (requested: Bool, error: Error?, response: HTTPURLResponse) in
            if requested {
                DispatchQueue.main.async {
                    generator.notificationOccurred(.success)
                }
            } else {
                // Handle error
                NSLog("Error going home X. HTTP status code \(response.statusCode)")
                self.showAlert(message: NSLocalizedString("Failed to request to go home X", comment: ""))
            }
        }
    }
    
    @IBAction func goHomeY(_ sender: Any) {
        let generator = UINotificationFeedbackGenerator()
        generator.prepare()
        octoprintClient.home(axes: ["y"]) { (requested: Bool, error: Error?, response: HTTPURLResponse) in
            if requested {
                DispatchQueue.main.async {
                    generator.notificationOccurred(.success)
                }
            } else {
                // Handle error
                NSLog("Error going home Y. HTTP status code \(response.statusCode)")
                self.showAlert(message: NSLocalizedString("Failed to request to go home Y", comment: ""))
            }
        }
    }
    
    @IBAction func goHomeZ(_ sender: Any) {
        let generator = UINotificationFeedbackGenerator()
        generator.prepare()
        octoprintClient.home(axes: ["z"]) { (requested: Bool, error: Error?, response: HTTPURLResponse) in
            if requested {
                DispatchQueue.main.async {
                    generator.notificationOccurred(.success)
                }
            } else {
                // Handle error
                NSLog("Error going home Z. HTTP status code \(response.statusCode)")
                self.showAlert(message: NSLocalizedString("Failed to request to go home Z", comment: ""))
            }
        }
    }
    

    // MARK: - E Operations

    @IBAction func retract(_ sender: Any) {
        if let selected = eStepSegmentedControl.titleForSegment(at: eStepSegmentedControl.selectedSegmentIndex), let delta = Int(selected) {
            if octoprintClient.isEqualOrNewerThan(major: 1, minor: 3, patch: 10) == true && appConfiguration.promptSpeedExtrudeRetract() {
                // OctoPrint supports custom speed so prompt user for speed
                self.performSegue(withIdentifier: "retract_speed", sender: sender)
            } else {
                // OctoPrint version is not known or is old so use default speed. Or user disabled prompt for speed
                extrudeSpeed(delta: (delta * -1), speed: nil)
            }
        }
    }
    
    @IBAction func extrude(_ sender: Any) {
        if let selected = eStepSegmentedControl.titleForSegment(at: eStepSegmentedControl.selectedSegmentIndex), let delta = Int(selected) {
            if octoprintClient.isEqualOrNewerThan(major: 1, minor: 3, patch: 10) == true && appConfiguration.promptSpeedExtrudeRetract() {
                // OctoPrint supports custom speed so prompt user for speed
                self.performSegue(withIdentifier: "extrude_speed", sender: sender)                
            } else {
                // OctoPrint version is not known or is old so use default speed. Or user disabled prompt for speed
                extrudeSpeed(delta: delta, speed: nil)
            }
        }
    }
    
    @IBAction func flowRateChanging(_ sender: UISlider) {
        // Update label with value of slider
        flowRateField.text = "\(String(format: "%.0f", sender.value))"
    }
    
    @IBAction func flowRateKeyboardChanged(_ sender: Any) {
        if let text = flowRateField.text {
            if let value = Int(text) {
                // Make sure that value does not go over limit
                if value > Int(flowRateSlider.maximumValue) {
                    flowRateField.text = "\(String(format: "%.0f", flowRateSlider.maximumValue))"
                }
                // We do not validate min value as user is still typing ...
            }
        }
    }
    
    @objc func closeFlowKeyboard() {
        flowRateField.resignFirstResponder()
        // User cancelled so apply value from slider
        flowRateField.text = "\(String(format: "%.0f", flowRateSlider.value))"
    }

    @objc func applyFlowKeyboard() {
        flowRateField.resignFirstResponder()
        if let text = flowRateField.text {
            if let value = Int(text) {
                // Validate value is within range. We validated max so we now validate min
                if value < Int(flowRateSlider.minimumValue) {
                    // Update field with min value of slider
                    flowRateField.text = "\(String(format: "%.0f", flowRateSlider.minimumValue))"
                    // Update slider with "entered" value
                    flowRateSlider.value = flowRateSlider.minimumValue
                } else {
                    // Update slider with entered value
                    flowRateSlider.value = Float(value)
                }
                // Simulate that user moved the slider so we execute the action
                flowRateChanged(flowRateSlider)
            }
        }
    }

    @IBAction func flowRateChanged(_ sender: UISlider) {
        // Ask OctoPrint to set new flow rate for extruder
        let newFlowRate = Int(String(format: "%.0f", sender.value))!
        let generator = UINotificationFeedbackGenerator()
        generator.prepare()
        octoprintClient.toolFlowRate(toolNumber: 0, newFlowRate: newFlowRate, callback: { (requested: Bool, error: Error?, response: HTTPURLResponse) in
            if requested {
                DispatchQueue.main.async {
                    generator.notificationOccurred(.success)
                }
            } else {
                // Handle error
                NSLog("Error setting new flow rate. HTTP status code \(response.statusCode)")
                self.showAlert(message: NSLocalizedString("Failed to set new flow rate", comment: ""))
            }
        })
    }
    
    // MARK: - Fan and Motors Operations
    
    @IBAction func fanSpeedChanging(_ sender: UISlider) {
        // Update label with value of slider
        fanSpeedField.text = "\(String(format: "%.0f", sender.value))"
    }
    
    @IBAction func fanSpeedChanged(_ sender: UISlider) {
        // Ask OctoPrint to set new fan speed
        let newSpeed = Int(String(format: "%.0f", sender.value))!
        let generator = UINotificationFeedbackGenerator()
        generator.prepare()
        octoprintClient.fanSpeed(speed: newSpeed, callback: { (requested: Bool, error: Error?, response: HTTPURLResponse) in
            if requested {
                DispatchQueue.main.async {
                    generator.notificationOccurred(.success)
                }
            } else {
                // Handle error
                NSLog("Error setting new fan speed. HTTP status code \(response.statusCode)")
                self.showAlert(message: NSLocalizedString("Failed to set new fan speed", comment: ""))
            }
        })
    }
    
    @IBAction func fanSpeedKeyboardChanged(_ sender: Any) {
        if let text = fanSpeedField.text {
            if let value = Int(text) {
                // Make sure that value does not go over limit
                if value > Int(fanSpeedSlider.maximumValue) {
                    fanSpeedField.text = "\(String(format: "%.0f", fanSpeedSlider.maximumValue))"
                }
                // We do not validate min value as user is still typing ...
            }
        }
    }
    
    @objc func closeFanKeyboard() {
        fanSpeedField.resignFirstResponder()
        // User cancelled so apply value from slider
        fanSpeedField.text = "\(String(format: "%.0f", fanSpeedSlider.value))"
    }
    
    @objc func applyFanKeyboard() {
        fanSpeedField.resignFirstResponder()
        if let text = fanSpeedField.text {
            if let value = Int(text) {
                // Validate value is within range. We validated max so we now validate min
                if value < Int(fanSpeedSlider.minimumValue) {
                    // Update field with min value of slider
                    fanSpeedField.text = "\(String(format: "%.0f", fanSpeedSlider.minimumValue))"
                    // Update slider with "entered" value
                    fanSpeedSlider.value = fanSpeedSlider.minimumValue
                } else {
                    // Update slider with entered value
                    fanSpeedSlider.value = Float(value)
                }
                // Simulate that user moved the slider so we execute the action
                fanSpeedChanged(fanSpeedSlider)
            }
        }
    }
    
    @IBAction func disableMotorX(_ sender: Any) {
        disableMotor(axis: .X)
    }
    
    @IBAction func disableMotorY(_ sender: Any) {
        disableMotor(axis: .Y)
    }
    
    @IBAction func disableMotorZ(_ sender: Any) {
        disableMotor(axis: .Z)
    }
    
    @IBAction func disableMotorE(_ sender: Any) {
        disableMotor(axis: .E)
    }
    
    @IBAction func disableAllMotors(_ sender: Any) {
        disableMotor(axis: .ALL)
    }
    
    @IBAction func feedRateChanging(_ sender: UISlider) {
        // Update label with value of slider
        feedRateField.text = "\(String(format: "%.0f", sender.value))"
    }
    
    @IBAction func feedRateChanged(_ sender: UISlider) {
        // Ask OctoPrint to set new fan speed
        let newRate = Int(String(format: "%.0f", sender.value))!
        let generator = UINotificationFeedbackGenerator()
        generator.prepare()
        octoprintClient.feedRate(factor: newRate, callback: { (requested: Bool, error: Error?, response: HTTPURLResponse) in
            if requested {
                DispatchQueue.main.async {
                    generator.notificationOccurred(.success)
                }
            } else {
                // Handle error
                NSLog("Error setting new feed rate. HTTP status code \(response.statusCode)")
                self.showAlert(message: NSLocalizedString("Failed to set new feed rate", comment: ""))
            }
        })
    }
    
    @IBAction func feedRateKeyboardChanged(_ sender: Any) {
        if let text = feedRateField.text {
            if let value = Int(text) {
                // Make sure that value does not go over limit
                if value > Int(feedRateSlider.maximumValue) {
                    feedRateField.text = "\(String(format: "%.0f", feedRateSlider.maximumValue))"
                }
                // We do not validate min value as user is still typing ...
            }
        }
    }

    @objc func closeFeedKeyboard() {
        feedRateField.resignFirstResponder()
        // User cancelled so apply value from slider
        feedRateField.text = "\(String(format: "%.0f", feedRateSlider.value))"
    }
    
    @objc func applyFeedKeyboard() {
        feedRateField.resignFirstResponder()
        if let text = feedRateField.text {
            if let value = Int(text) {
                // Validate value is within range. We validated max so we now validate min
                if value < Int(feedRateSlider.minimumValue) {
                    // Update field with min value of slider
                    feedRateField.text = "\(String(format: "%.0f", feedRateSlider.minimumValue))"
                    // Update slider with "entered" value
                    feedRateSlider.value = feedRateSlider.minimumValue
                } else {
                    // Update slider with entered value
                    feedRateSlider.value = Float(value)
                }
                // Simulate that user moved the slider so we execute the action
                feedRateChanged(feedRateSlider)
            }
        }
    }
    
    // MARK: - BL Touch Operations

    @IBAction func blTouchProbeDown(_ sender: Any) {
        if let printer = printerManager.getDefaultPrinter(), let blTouch = printer.blTouch {
            sendGCode(gcode: blTouch.cmdProbeDown, commandDescription: "BL Touch to probe down")
        }
    }
    
    @IBAction func blTouchProbeUp(_ sender: Any) {
        if let printer = printerManager.getDefaultPrinter(), let blTouch = printer.blTouch {
            sendGCode(gcode: blTouch.cmdProbeUp, commandDescription: "BL Touch to probe up")
        }
    }
    
    @IBAction func blTouchSelfTest(_ sender: Any) {
        if let printer = printerManager.getDefaultPrinter(), let blTouch = printer.blTouch {
            sendGCode(gcode: blTouch.cmdSelfTest, commandDescription: "BL Touch to self test")
        }
    }
    
    @IBAction func blTouchReleaseAlarm(_ sender: Any) {
        if let printer = printerManager.getDefaultPrinter(), let blTouch = printer.blTouch {
            sendGCode(gcode: blTouch.cmdReleaseAlarm, commandDescription: "BL Touch to release alarm")
        }
    }
    
    @IBAction func blTouchProbeBed(_ sender: Any) {
        if let printer = printerManager.getDefaultPrinter(), let blTouch = printer.blTouch {
            sendGCode(gcode: blTouch.cmdProbeBed, commandDescription: "BL Touch to probe the bed")
        }
    }
    
    @IBAction func blTouchSaveSettings(_ sender: Any) {
        if let printer = printerManager.getDefaultPrinter(), let blTouch = printer.blTouch {
            sendGCode(gcode: blTouch.cmdSaveSettings, commandDescription: "Save Settings")
        }
    }
    
    // MARK: - Table view operations
    
    
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        if section == 5 {
            // Only show BL Touch section if printer has BL Touch plugin installed
            if blTouchCellHeight == 0 {
                // Hide header for BL Touch Section
                return nil
            }
        }
        return super.tableView(tableView, titleForHeaderInSection: section)
    }
    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        guard isViewLoaded,
              previousTraitCollection?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory else {
            return
        }
        for section in 0..<tableView.numberOfSections {
            tableView.headerView(forSection: section)?.textLabel?.font = sectionHeaderFont(for: tableView.traitCollection)
        }
        if tableView.window != nil {
            UIView.performWithoutAnimation {
                tableView.performBatchUpdates(nil)
            }
        }
    }

    override func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        return sectionHeaderHeight(for: self.tableView(tableView, titleForHeaderInSection: section), in: tableView)
    }
    
    override func tableView(_ tableView: UITableView, heightForFooterInSection section: Int) -> CGFloat {
        return 1
    }
    
    override func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat {
        if indexPath.section < 2 {
            return 60
        } else if indexPath.section == 2 {
            return 40
        } else if indexPath.section == 3 {
            if indexPath.row == 0 {
                return selectExtruderCellHeight
            }
        } else if indexPath.section == 5 {
            // Show BL Touch buttons only if printer has BL Touch plugin installed
            return blTouchCellHeight
        }
        return UITableView.automaticDimension
    }
    
    // MARK: - Navigation
    
    // In a storyboard-based application, you will often want to do a little preparation before navigation
    override func prepare(for segue: UIStoryboardSegue, sender: Any?) {
        if segue.identifier == "retract_speed", let controller = segue.destination as? ExtrudeSpeedViewController {
            controller.popoverPresentationController!.delegate = self
            controller.popoverPresentationController?.sourceRect = .null
            // Refresh based on new default printer
            controller.onCompletion = { (speed: Int?) in
                if let selected = self.eStepSegmentedControl.titleForSegment(at: self.eStepSegmentedControl.selectedSegmentIndex), let delta = Int(selected) {
                    self.extrudeSpeed(delta: (delta * -1), speed: speed)
                }
            }
            controller.prepareToPresent(from: self)
        }
        
        if segue.identifier == "extrude_speed", let controller = segue.destination as? ExtrudeSpeedViewController {
            controller.popoverPresentationController!.delegate = self
            controller.popoverPresentationController?.sourceRect = .null
            controller.onCompletion = { (speed: Int?) in
                if let selected = self.eStepSegmentedControl.titleForSegment(at: self.eStepSegmentedControl.selectedSegmentIndex), let delta = Int(selected) {
                    self.extrudeSpeed(delta: delta, speed: speed)
                }
            }
            controller.prepareToPresent(from: self)
        }
    }
    
    // MARK: - PrinterProfilesDelegate
    
    func axisDirectionChanged(axis: axis, inverted: Bool) {
        UIUtils.runOnMain {
            switch axis {
            case .X:
                self.invertedX = inverted
            case .Y:
                self.invertedY = inverted
            case .Z:
                self.invertedZ = inverted
            case .E, .ALL:
                // Do nothing
                break
            }
        }
    }
    
    func toolsChanged(toolsNumber: Int16, sharedNozzle: Bool) {
        DispatchQueue.main.async {
            self.refreshNewSelectedPrinter()
        }
    }
    
    // MARKL - OctoPrintClientDelegate
    
    func printerStateUpdated(event: CurrentStateEvent) {
        DispatchQueue.main.async {
            self.enableButtons(enable: !self.appConfiguration.appLocked()) // Enable/disable buttons based on app locked status and printer status
        }
    }
    
    // MARK: - AppConfigurationDelegate
    
    func appLockChanged(locked: Bool) {
        DispatchQueue.main.async {
            self.enableButtons(enable: !locked) // Enable/disable buttons based on app locked status
        }
    }

    // MARK: - DefaultPrinterManagerDelegate
    
    func defaultPrinterChanged() {
        DispatchQueue.main.async {
            self.refreshNewSelectedPrinter()
        }
    }
    
    // MARK: - UIPopoverPresentationControllerDelegate
    
    func adaptivePresentationStyle(for controller: UIPresentationController) -> UIModalPresentationStyle {
        return UIModalPresentationStyle.none
    }
    
    // We need to add this so it works on iPhone plus in landscape mode
    func adaptivePresentationStyle(for controller: UIPresentationController, traitCollection: UITraitCollection) -> UIModalPresentationStyle {
        return UIModalPresentationStyle.none
    }
    
    // MARK: - Private fuctions
    
    fileprivate func enableButtons(enable: Bool) {
        let printerOperational = PrinterUtils.isOperational(event: octoprintClient.lastKnownState)
        let printerPrinting = PrinterUtils.isPrinting(event: octoprintClient.lastKnownState)
        
        backButton.isEnabled = enable && printerOperational && !printerPrinting
        frontButton.isEnabled = enable && printerOperational && !printerPrinting
        leftButton.isEnabled = enable && printerOperational && !printerPrinting
        rightButton.isEnabled = enable && printerOperational && !printerPrinting
        
        upButton.isEnabled = enable && printerOperational && !printerPrinting
        downButton.isEnabled = enable && printerOperational && !printerPrinting
        
        goHomeXButton.isEnabled = enable && printerOperational && !printerPrinting
        goHomeYButton.isEnabled = enable && printerOperational && !printerPrinting
        goHomeZButton.isEnabled = enable && printerOperational && !printerPrinting
        goHomeButton.isEnabled = enable && printerOperational && !printerPrinting

        retractButton.isEnabled = enable && printerOperational && !printerPrinting
        extrudeButton.isEnabled = enable && printerOperational && !printerPrinting
        flowRateSlider.isEnabled = enable && printerOperational
        flowRateField.isEnabled = enable && printerOperational
        
        fanSpeedSlider.isEnabled = enable && printerOperational
        fanSpeedField.isEnabled = enable && printerOperational
        xMotorButton.isEnabled = enable && printerOperational && !printerPrinting
        yMotorButton.isEnabled = enable && printerOperational && !printerPrinting
        zMotorButton.isEnabled = enable && printerOperational && !printerPrinting
        eMotorButton.isEnabled = enable && printerOperational && !printerPrinting
        allMotorsButton.isEnabled = enable && printerOperational && !printerPrinting
        feedRateSlider.isEnabled = enable && printerOperational
        feedRateField.isEnabled = enable && printerOperational
        
        blTouchProbeUpButton.isEnabled = enable && printerOperational && !printerPrinting
        blTouchProbeDownButton.isEnabled = enable && printerOperational && !printerPrinting
        blTouchSelfTestButton.isEnabled = enable && printerOperational && !printerPrinting
        blTouchReleaseAlarmButton.isEnabled = enable && printerOperational && !printerPrinting
        blTouchProbeBedButton.isEnabled = enable && printerOperational && !printerPrinting
        blTouchSaveSettingsButton.isEnabled = enable && printerOperational && !printerPrinting
    }
    
    fileprivate func disableMotor(axis: axis) {
        let generator = UINotificationFeedbackGenerator()
        generator.prepare()
        octoprintClient.disableMotor(axis: axis, callback: { (requested: Bool, error: Error?, response: HTTPURLResponse) in
            if requested {
                DispatchQueue.main.async {
                    generator.notificationOccurred(.success)
                }
            } else {
                // Handle error
                NSLog("Error disabling \(axis) motor. HTTP status code \(response.statusCode)")
                self.showAlert(message: String(format: NSLocalizedString("Failed to disable motor", comment: ""), "\(axis)"))
            }
        })
    }
    
    fileprivate func sendGCode(gcode: String, commandDescription: String) {
        let generator = UINotificationFeedbackGenerator()
        generator.prepare()
        octoprintClient.sendCommand(gcode: gcode) { (requested: Bool, error: Error?, response: HTTPURLResponse) in
            if requested {
                DispatchQueue.main.async {
                    generator.notificationOccurred(.success)
                }
            } else {
                // Handle error
                NSLog("Error asking \(commandDescription). HTTP status code \(response.statusCode)")
                self.showAlert(message: NSLocalizedString("Failed to request to execute command", comment: ""))
            }
        }
    }
    
    /// Create and return a prepared UIImpactFeedbackGenerator that will vibrate depending on the intensity of the move
    fileprivate func prepareGenerator(_ delta: Float) -> UIImpactFeedbackGenerator {
        let generator: UIImpactFeedbackGenerator!
        if abs(delta) <= 5 {
            generator = UIImpactFeedbackGenerator(style: .light)
        } else if abs(delta) < 20 {
            generator = UIImpactFeedbackGenerator(style: .medium)
        } else {
            generator = UIImpactFeedbackGenerator(style: .heavy)
        }
        generator.prepare()
        return generator
    }
    
    fileprivate func extrudeSpeed(delta: Int, speed: Int?) {
        let toolNumber = selectExtruderSegmentedControl.selectedSegmentIndex
        let generator = prepareGenerator(Float(delta))
        octoprintClient.extrude(toolNumber: toolNumber, delta: delta, speed: speed, callback: { (requested: Bool, error: Error?, response: HTTPURLResponse) in
            if requested {
                DispatchQueue.main.async {
                    generator.impactOccurred()
                }
            } else {
                // Handle error
                NSLog("Error moving E axis. HTTP status code \(response.statusCode)")
                let message = delta > 0 ? NSLocalizedString("Failed to request to extrude", comment: "") : NSLocalizedString("Failed to request to retract", comment: "")
                self.showAlert(message: message)
            }
        })
    }
    
    fileprivate func refreshNewSelectedPrinter() {
        if let printer = printerManager.getDefaultPrinter() {
            enableButtons(enable: !appConfiguration.appLocked()) // Enable/disable buttons based on app locked status
            // Remember if axis are inverted
            invertedX = printer.invertX
            invertedY = printer.invertY
            invertedZ = printer.invertZ
            
            // Hide or show the row that let's user select extruder to operate on
            let oldHeight = selectExtruderCellHeight
            selectExtruderCellHeight = printer.toolsNumber > 1 ? UITableView.automaticDimension : 0
            // Reconfigure selectExtruderSegmentedControl based on number of tools if needed
            if printer.toolsNumber > 1 && selectExtruderSegmentedControl.numberOfSegments != printer.toolsNumber {
                selectExtruderSegmentedControl.removeAllSegments()
                for index in 1...printer.toolsNumber {
                    let segmentIndex = Int(index - 1)
                    selectExtruderSegmentedControl.insertSegment(withTitle: "\(index)", at: segmentIndex, animated: false)
                    selectExtruderSegmentedControl.setWidth(35, forSegmentAt: segmentIndex)
                }
            }
            selectExtruderSegmentedControl.selectedSegmentIndex = 0  // Always select first element that is tool 0
            
            // Check if we should show BL Touch cell or not (depends if BL Touch plugin is installed)
            let oldBLTouchCellHeight = blTouchCellHeight
            if let _ = printer.blTouch {
                blTouchCellHeight = 44  // Show cell
            } else {
                blTouchCellHeight = 0  // Hide cell
            }
            
            if oldHeight != selectExtruderCellHeight || oldBLTouchCellHeight != blTouchCellHeight {
                tableView.reloadData()  // Repaint table only if cell height has changed
            }
            
        } else {
            enableButtons(enable: false)
        }
    }

    fileprivate func themeLabels() {
        let theme = Theme.currentTheme()
        let textLabelColor = theme.secondaryContentColor()
        let textColor = theme.primaryContentColor()
        let tintColor = theme.tintColor()
        
        flowRateTextLabel.textColor = textLabelColor
        fanTextLabel.textColor = textLabelColor
        disableMotorLabel.textColor = textLabelColor
        feedRateTextLabel.textColor = textLabelColor
        
        flowRateField.backgroundColor = theme.backgroundColor()
        flowRateField.textColor = textColor
        flowRateLabel.textColor = textColor
        
        fanSpeedField.backgroundColor = theme.backgroundColor()
        fanSpeedField.textColor = textColor
        fanSpeedLabel.textColor = textColor

        feedRateField.backgroundColor = theme.backgroundColor()
        feedRateField.textColor = textColor
        feedRateLabel.textColor = textColor
        
        xyStepSegmentedControl.setTitleTextAttributes([NSAttributedString.Key.foregroundColor: textColor], for: .selected)
        xyStepSegmentedControl.setTitleTextAttributes([NSAttributedString.Key.foregroundColor: textColor], for: .normal)
        zStepSegmentedControl.setTitleTextAttributes([NSAttributedString.Key.foregroundColor: textColor], for: .selected)
        zStepSegmentedControl.setTitleTextAttributes([NSAttributedString.Key.foregroundColor: textColor], for: .normal)
        eStepSegmentedControl.setTitleTextAttributes([NSAttributedString.Key.foregroundColor: textColor], for: .selected)
        eStepSegmentedControl.setTitleTextAttributes([NSAttributedString.Key.foregroundColor: textColor], for: .normal)
        
        selectExtruderLabel.textColor = textLabelColor
        selectExtruderSegmentedControl.setTitleTextAttributes([NSAttributedString.Key.foregroundColor: textColor], for: .selected)
        selectExtruderSegmentedControl.setTitleTextAttributes([NSAttributedString.Key.foregroundColor: textColor], for: .normal)

        retractButton.tintColor = tintColor
        extrudeButton.tintColor = tintColor
        
        flowRateSlider.tintColor = tintColor
        fanSpeedSlider.tintColor = tintColor
        feedRateSlider.tintColor = tintColor
        
        xMotorButton.tintColor = tintColor
        yMotorButton.tintColor = tintColor
        zMotorButton.tintColor = tintColor
        eMotorButton.tintColor = tintColor
        for button in [goHomeXButton, goHomeYButton, goHomeZButton, goHomeButton, allMotorsButton] {
            button?.tintColor = tintColor
            if var config = button?.configuration {
                config.baseForegroundColor = tintColor
                button?.configuration = config
            }
        }
        for button in [
            leftButton, rightButton, backButton, frontButton, upButton, downButton,
            blTouchProbeDownButton, blTouchProbeUpButton, blTouchSelfTestButton,
            blTouchReleaseAlarmButton, blTouchProbeBedButton, blTouchSaveSettingsButton
        ] {
            button?.tintColor = tintColor
        }
        for field in [flowRateField, fanSpeedField, feedRateField] {
            field?.layer.cornerRadius = 7
            field?.layer.cornerCurve = .continuous
            field?.clipsToBounds = true
        }
    }

    private func configureMoveActionIcons() {
        let homeSymbol = UIImage.SymbolConfiguration(pointSize: 16, weight: .medium)
        let homeImage = UIImage(systemName: "house", withConfiguration: homeSymbol)
        let homeButtons: [(UIButton?, String, String)] = [
            (goHomeXButton, "X", NSLocalizedString("Home X", comment: "VoiceOver label for homing X axis")),
            (goHomeYButton, "Y", NSLocalizedString("Home Y", comment: "VoiceOver label for homing Y axis")),
            (goHomeZButton, "Z", NSLocalizedString("Home Z", comment: "VoiceOver label for homing Z axis")),
            (goHomeButton, "XYZ", NSLocalizedString("Home X Y Z", comment: "VoiceOver label for homing X, Y, and Z axes"))
        ]
        let labelFont = UIFont.systemFont(ofSize: 15, weight: .semibold)
        for (button, title, accessibility) in homeButtons {
            guard let button else { continue }
            button.setImage(nil, for: .normal)
            button.setTitle(nil, for: .normal)
            var config = UIButton.Configuration.plain()
            config.image = homeImage
            config.title = title
            config.imagePadding = 3
            config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 2, bottom: 6, trailing: 2)
            config.background = UIBackgroundConfiguration.clear()
            config.baseBackgroundColor = .clear
            config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var outgoing = incoming
                outgoing.font = labelFont
                return outgoing
            }
            button.configuration = config
            button.accessibilityLabel = accessibility
        }

        if let allMotorsButton {
            allMotorsButton.setImage(nil, for: .normal)
            allMotorsButton.setTitle(nil, for: .normal)
            let motorFont = xMotorButton?.titleLabel?.font ?? UIFont.systemFont(ofSize: 15)
            var config = UIButton.Configuration.plain()
            config.title = NSLocalizedString("All", comment: "Button to disable all printer motors")
            config.titleLineBreakMode = .byClipping
            config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 2, bottom: 6, trailing: 2)
            config.background = UIBackgroundConfiguration.clear()
            config.baseBackgroundColor = .clear
            config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var outgoing = incoming
                outgoing.font = motorFont
                return outgoing
            }
            allMotorsButton.configuration = config
            allMotorsButton.accessibilityLabel = NSLocalizedString("Disable all motors", comment: "VoiceOver label for disabling all printer motors")
        }
        disableMotorLabel?.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        disableMotorLabel?.setContentHuggingPriority(.defaultLow, for: .horizontal)
        for button in [xMotorButton, yMotorButton, zMotorButton, eMotorButton, allMotorsButton] {
            button?.setContentCompressionResistancePriority(.required, for: .horizontal)
            button?.setContentHuggingPriority(.required, for: .horizontal)
        }

        let actionSymbol = UIImage.SymbolConfiguration(pointSize: 19, weight: .medium)
        let blTouchIcons: [(UIButton?, String, String)] = [
            (blTouchProbeDownButton, "arrow.down.to.line", NSLocalizedString("Deploy probe", comment: "VoiceOver label for BLTouch probe down")),
            (blTouchProbeUpButton, "arrow.up.to.line", NSLocalizedString("Stow probe", comment: "VoiceOver label for BLTouch probe up")),
            (blTouchSelfTestButton, "checkmark.circle", NSLocalizedString("BLTouch self-test", comment: "VoiceOver label for BLTouch self test")),
            (blTouchReleaseAlarmButton, "bell.slash", NSLocalizedString("Release BLTouch alarm", comment: "VoiceOver label for releasing BLTouch alarm")),
            (blTouchProbeBedButton, "square.grid.3x3", NSLocalizedString("Probe bed", comment: "VoiceOver label for BLTouch bed leveling probe")),
            (blTouchSaveSettingsButton, "square.and.arrow.down", NSLocalizedString("Save BLTouch settings", comment: "VoiceOver label for saving BLTouch settings"))
        ]
        for (button, name, accessibility) in blTouchIcons {
            if let button, let image = UIImage(systemName: name, withConfiguration: actionSymbol) {
                ThemeUIUtils.setActionIcon(image, on: button)
            }
            button?.accessibilityLabel = accessibility
        }
    }
    
    fileprivate func addKeyboardButtons(field: UITextField, slider: UISlider, cancelSelector: Selector, applySelector: Selector) {
        let numberToolbar: UIToolbar = UIToolbar()
        numberToolbar.items=[
            UIBarButtonItem(title: NSLocalizedString("Cancel", comment: ""), style: UIBarButtonItem.Style.plain, target: self, action: cancelSelector),
            UIBarButtonItem(barButtonSystemItem: UIBarButtonItem.SystemItem.flexibleSpace, target: self, action: nil),
            UIBarButtonItem(title: NSLocalizedString("Apply", comment: ""), style: UIBarButtonItem.Style.plain, target: self, action: applySelector)
        ]
        numberToolbar.sizeToFit()
        ThemeUIUtils.styleToolbar(numberToolbar)
        field.inputAccessoryView = numberToolbar
        
        // Make sure that field has same value as slider
        field.text = "\(String(format: "%.0f", slider.value))"
    }

    fileprivate func showAlert(message: String) {
        UIUtils.showAlert(presenter: self, title: NSLocalizedString("Warning", comment: ""), message: message, done: nil)
    }
}
