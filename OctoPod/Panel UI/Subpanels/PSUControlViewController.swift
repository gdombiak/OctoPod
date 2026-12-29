import UIKit

class PSUControlViewController: ThemedStaticUITableViewController, SubpanelViewController, OctoPrintPluginsDelegate {

    override var showsSectionCards: Bool { true }

    let printerManager: PrinterManager = { return (UIApplication.shared.delegate as! AppDelegate).printerManager! }()
    lazy var octoprintClient: OctoPrintClient = (UIApplication.shared.delegate as! AppDelegate).octoprintClient
    let appConfiguration: AppConfiguration = { return (UIApplication.shared.delegate as! AppDelegate).appConfiguration }()

    @IBOutlet weak var infoLabel: UILabel!
    @IBOutlet weak var powerButton: UIButton!
    @IBOutlet weak var controlPowerLabel: UILabel!
    
    var isPSUOn: Bool = false
    
    override func viewDidLoad() {
        super.viewDidLoad()
        // Clean up message since we do not know PSU state
        controlPowerLabel.text = nil
        applyPowerButtonIcon()
    }

    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        // Dispose of any resources that can be recreated.
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        
        let theme = Theme.currentTheme()
        let labelColor = theme.labelColor()
        infoLabel.textColor = labelColor
        controlPowerLabel.textColor = labelColor
        
        // Listen to changes to OctoPrint Plugin messages
        octoprintClient.add(octoPrintPluginsDelegate: self)
        
        // Enable power button only if app is not locked
        powerButton.isEnabled = !appConfiguration.appLocked()
        applyPowerButtonIcon()

        // Fetch status now and refresh UI. Websockets will eventually send updates
        fetchPSUStatus()
    }
    
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        // Stop listening to changes to OctoPrint Plugin messages
        octoprintClient.remove(octoPrintPluginsDelegate: self)
    }

    // MARK: - SubpanelViewController
    
    func printerSelectedChanged() {
        UIUtils.runOnMain {
            // Assume power is off to be safe
            self.isPSUOn = false
            // Only refresh UI if view controller is being shown
            if let _ = self.parent {
                // Fetch status now and refresh UI. Websockets will eventually send updates
                self.fetchPSUStatus()
            }
        }
    }
    
    // Notification that OctoPrint state has changed. This may include printer status information
    func currentStateUpdated(event: CurrentStateEvent) {
        // Do nothing
    }
    
    // MARK: - OctoPrintPluginsDelegate
    
    func pluginMessage(plugin: String, data: NSDictionary) {
        UIUtils.runOnMain {
            if plugin == "psucontrol" {
                if let on = data["isPSUOn"] as? Bool {
                    self.isPSUOn = on
                    self.refreshButton()
                }
            }
        }
    }
    
    func position() -> Int {
        return 30
    }
    
    // MARK: - Button action

    @IBAction func powerButtonPressed(_ sender: Any) {
        if let printer = printerManager.getDefaultPrinter() {
            // Donate Siri Intentions
            IntentsDonations.donatePSUControlTurnOn(printer: printer)
            IntentsDonations.donatePSUControlTurnOff(printer: printer)
        }

        let changePower = {
            let turningOn = !self.isPSUOn
            self.octoprintClient.turnPSU(on: turningOn) { (requested: Bool, error: Error?, response: HTTPURLResponse) in
                if !requested {
                    let message = turningOn ? NSLocalizedString("Failed turn power on", comment: "") : NSLocalizedString("Failed turn power off", comment: "")
                    self.showAlert(NSLocalizedString("Warning", comment: ""), message: message)
                }
            }}
        
        if isPSUOn {
            showConfirm(message: NSLocalizedString("Confirm turn off PSU", comment: ""), yes: { (UIAlertAction) -> Void in
                changePower()
            }, no: { (UIAlertAction) -> Void in
                // Do nothing
            })
        } else {
            changePower()
        }
    }
    
    // MARK: - Private functions
    
    private func applyPowerButtonIcon() {
        let symbol = UIImage.SymbolConfiguration(pointSize: 64, weight: .regular)
        let symbolName = isPSUOn ? "power.circle.fill" : "power.circle"
        powerButton.setImage(UIImage(systemName: symbolName, withConfiguration: symbol), for: .normal)
        powerButton.tintColor = isPSUOn ? .systemGreen : Theme.currentTheme().secondaryContentColor()
    }

    fileprivate func refreshButton() {
        UIUtils.runOnMain {
            if self.powerButton == nil {
                // UI is not initialized so do nothing
                return
            }
            self.applyPowerButtonIcon()
            self.controlPowerLabel.text =  self.isPSUOn ? NSLocalizedString("Turn Off", comment: "") : NSLocalizedString("Turn On", comment: "")
        }
    }

    /// Records whether the last status apply ran on the main thread. Tests read this after a background callback.
    var lastStatusUpdateWasOnMainThread: Bool?

    fileprivate func fetchPSUStatus() {
        octoprintClient.getPSUState { (isOn: Bool?, error: Error?, response: HTTPURLResponse) in
            UIUtils.runOnMain {
                self.lastStatusUpdateWasOnMainThread = Thread.isMainThread
                if let on = isOn {
                    self.isPSUOn = on
                    self.refreshButton()
                }
            }
        }
    }
    
    fileprivate func showAlert(_ title: String, message: String) {
        UIUtils.showAlert(presenter: self, title: title, message: message, done: nil)
    }

    fileprivate func showConfirm(message: String, yes: @escaping (UIAlertAction) -> Void, no: @escaping (UIAlertAction) -> Void) {
        UIUtils.showConfirm(presenter: self, message: message, yes: yes, no: no)
    }
}
