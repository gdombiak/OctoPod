import UIKit
import SafariServices

class AppKeyViewController: BasePrinterDetailsViewController, UIPopoverPresentationControllerDelegate {

    /// Application Key that was obtained from OctoPrint after user clicked "Request" button
    var appKey: String?

    @IBOutlet weak var printerNameField: UITextField!
    @IBOutlet weak var hostnameField: UITextField!
    @IBOutlet weak var urlErrorMessageLabel: UILabel!
    
    @IBOutlet weak var usernameField: UITextField!
    @IBOutlet weak var passwordField: UITextField!
    
    @IBOutlet weak var headersField: UITextField!
    
    @IBOutlet weak var scanInstallationsButton: UIButton!
    
    @IBOutlet weak var includeDashboardLabel: UILabel!
    @IBOutlet weak var includeDashboardSwitch: UISwitch!
    @IBOutlet weak var showCameraLabel: UILabel!
    @IBOutlet weak var showCameraSwitch: UISwitch!

    @IBOutlet weak var requestStatusLabel: UILabel!
    @IBOutlet weak var requestKeyButton: UIButton!
    
    @IBOutlet weak var saveButton: UIBarButtonItem!
    
    var navigatedToOctoPrintWeb = false
    /// Normalized printer URL used for the active Application Key request so browser, polling, and save stay aligned.
    private var requestedHostname: String?
    /// Incremented whenever a request starts, fails, or its target address changes so stale timers/polls cannot affect a retry.
    private var requestGeneration: UInt = 0

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        
        themeLabels()

        if !navigatedToOctoPrintWeb {
            // Hide URL error message
            urlErrorMessageLabel.isHidden = true
            requestStatusLabel.text = nil
            // Enable scanning for OctoPrint instances
            scanInstallationsButton.isEnabled = true
            
            updateNextButton()
        } else {
            // Reset flag that says that this VC just opened safari and took user to OctoPrint
            navigatedToOctoPrintWeb = false
        }

        // Register for keyboard notifications
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardWillShow), name: UIResponder.keyboardWillShowNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardWillHide), name: UIResponder.keyboardWillHideNotification, object: nil)

    }

    override func viewWillDisappear(_ animated: Bool) {
        // Unregister for keyboard notifications
        NotificationCenter.default.removeObserver(self)
    }
    
    // MARK: - UITableViewDelegate

    override func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat {
        if indexPath.section == 3 {
            return UITableView.automaticDimension
        }
        if indexPath.section == 4 && indexPath.row == 0 {
            // No message to display so hide the request status row.
            return requestStatusLabel.text == nil ? 0 : UITableView.automaticDimension
        }
        return super.tableView(tableView, heightForRowAt: indexPath)
    }
    
    override func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        section == 0 ? connectionHeaderHeight(in: tableView) : UITableView.automaticDimension
    }

    override func tableView(_ tableView: UITableView, willDisplayHeaderView view: UIView, forSection section: Int) {
        super.tableView(tableView, willDisplayHeaderView: view, forSection: section)
        if section == 0 { wrapConnectionHeader(view) }
        // Remove old button from re-used header
        if let lastView = view.subviews.last, lastView.isKind(of: UIButton.self) {
            lastView.removeFromSuperview()
        }

        if (section == 2) {
            let button = UIButton(type: .system)
            button.setImage(UIImage(named: "Help"), for: .normal)
            button.addTarget(self, action: #selector(openSafariOnCloudflareSetup), for: .touchUpInside)
            view.addSubview(button)

            // Place button on far right margin of header
            button.translatesAutoresizingMaskIntoConstraints = false // use autolayout constraints instead
            button.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor).isActive = true
            button.bottomAnchor.constraint(equalTo: view.layoutMarginsGuide.bottomAnchor).isActive = true
        }
    }

    // MARK: - Navigation

    override func prepare(for segue: UIStoryboardSegue, sender: Any?) {
        if segue.identifier == "goto_scan_installations" {
            segue.destination.popoverPresentationController!.delegate = self
            // Make the popover appear at the middle of the button
            segue.destination.popoverPresentationController!.sourceRect = CGRect(x: 0, y: scanInstallationsButton.frame.size.height/2, width: 0, height: 0)
            // Adjust width of popover based on screen size
            segue.destination.preferredContentSize = CGSize(width: tableView.frame.size.width * 0.80, height: 250)
        }
    }

    // MARK: - IB Events

    @IBAction func fieldChanged(_ sender: Any) {
        if (sender as AnyObject) === hostnameField {
            requestGeneration &+= 1
            requestedHostname = nil
            appKey = nil
        } else if (sender as AnyObject) === printerNameField {
            updateApprovedStatusMessage()
        }
        updateNextButton()
        updateSaveButton()
    }

    @IBAction func urlChanged(_ sender: Any) {
        let normalizedHostname = hostnameField.text.map { URLUtils.normalizePrinterHostname($0) }
        if let normalizedHostname {
            hostnameField.text = normalizedHostname
        }
        if (requestedHostname != nil || appKey != nil) && normalizedHostname != requestedHostname {
            requestGeneration &+= 1
            requestedHostname = nil
            appKey = nil
        }
        // Hide or show URL error message
        urlErrorMessageLabel.isHidden = isValidURL()
        // Refresh row height that will handle error message
        tableView.beginUpdates()
        tableView.endUpdates()
        updateNextButton()
        updateSaveButton()
    }
    
    @IBAction func requestAppKeyPressed(_ sender: Any) {
        guard let inputURL = hostnameField.text,
              let normalizedHostname = PrinterUtils.normalizedValidURL(inputURL: inputURL),
              URLUtils.httpBaseURL(from: normalizedHostname) != nil else {
            requestGeneration &+= 1
            requestedHostname = nil
            urlErrorMessageLabel.isHidden = false
            tableView.beginUpdates()
            tableView.endUpdates()
            updateNextButton()
            return
        }
        requestGeneration &+= 1
        let generation = requestGeneration
        requestedHostname = normalizedHostname
        appKey = nil
        hostnameField.text = normalizedHostname
        urlErrorMessageLabel.isHidden = true
        self.displayRequestProgress(message: NSLocalizedString("Contacting OctoPrint.", comment: "")) {
            // Disable request button to prevent multiple requests
            self.requestKeyButton.isEnabled = false
            // Disable changing URL of hostname and reverse proxy user/password while request is pending
            self.hostnameField.isEnabled = false
            self.usernameField.isEnabled = false
            self.passwordField.isEnabled = false
            self.headersField.isEnabled = false
            self.scanInstallationsButton.isEnabled = false
            self.updateSaveButton()
        }
        let restClient = OctoPrintRESTClient()
        restClient.connectToServer(serverURL: normalizedHostname, apiKey: "", username: usernameField.text, password: passwordField.text, headers: headersField.text, preemptive: false)
        restClient.appkeyProbe { [weak self] (supported: Bool, error: Error?, response: HTTPURLResponse) in
            guard let self else { return }
            if supported {
                // Start request for obtaining application key for this OctoPod app
                let deviceType = UIDevice.current.userInterfaceIdiom == .phone ? "iPhone" : "iPad"
                let time = UIUtils.dateToString(date: Date())
                let appIdentifier = "OctoPod \(deviceType) - \(time)"
                restClient.appkeyRequest(app: appIdentifier) { [weak self] (location: String?, error: Error?, response: HTTPURLResponse) in
                    guard let self else { return }
                    if let location = location {
                        DispatchQueue.main.async { [self] in
                            guard self.requestGeneration == generation else { return }
                            self.displayRequestProgress(message: NSLocalizedString("Log into OctoPrint to approve access request.", comment: ""), action: nil)
                            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                                guard let self, self.requestGeneration == generation, self.appKey == nil else { return }
                                self.openSafariOnOctoPrint(urlString: normalizedHostname)
                            }
                            self.pollForDecision(restClient: restClient, location: location, generation: generation)
                        }
                    } else {
                        // Display that there was an error requesting app key
                        self.displayRequestError(message: NSLocalizedString("Error obtaining Application Key.", comment: ""), expectedGeneration: generation)
                    }
                }
            } else {
                // Display that OctoPrint instance does not support Application Key
                let message: String
                if response.statusCode == 404 {
                    message = NSLocalizedString("Application Key not enabled in OctoPrint.", comment: "")
                } else if let error = error {
                    message = error.localizedDescription
                } else {
                    message = NSLocalizedString("Error obtaining Application Key.", comment: "")
                }
                self.displayRequestError(message: message, expectedGeneration: generation)
            }
        }
    }
    
    @IBAction func cancelChanges(_ sender: Any) {
        goBack()
    }
    
    @IBAction func saveChanges(_ sender: Any) {
        guard let apiKey = appKey, !apiKey.isEmpty else {
            updateSaveButton()
            return
        }
        let name = printerNameField.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !name.isEmpty else {
            updateApprovedStatusMessage()
            updateSaveButton()
            return
        }
        guard let normalizedHostname = requestedHostname ?? PrinterUtils.normalizedValidURL(inputURL: hostnameField.text ?? "") else {
            displayRequestError(message: NSLocalizedString("Invalid printer URL. Enter a valid HTTP or HTTPS address before saving.", comment: ""), showURLError: true)
            return
        }
        hostnameField.text = normalizedHostname
        // Add new printer (that will become default if it's the first one)
        createPrinter(connectionType: .applicationKey, name: name, hostname: normalizedHostname, apiKey: apiKey, username: usernameField.text, password: passwordField.text, headers: headersField.text, position: newPrinterPosition, includeInDashboard: includeDashboardSwitch.isOn, showCamera: showCameraSwitch.isOn)
        goBack()
    }
    
    // MARK: - Unwind operations
    
    @IBAction func backFromDiscoverOctoPrintInstances(_ sender: UIStoryboardSegue) {
        if let controller = sender.source as? ScanInstallationsViewController, let selectedService = controller.selectedOctoPrint {
            // Set name based on discovered OctoPrint instance
            self.printerNameField.text = selectedService.name
            // Update hostname based on discovered information
            self.hostnameField.text = selectedService.hostname
            // URL changed from scanning (instead of typing). This will clean up any invalid URL message
            self.urlChanged(self)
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
    
    // MARK: - Private functions

    fileprivate func pollForDecision(restClient: OctoPrintRESTClient, location: String, generation: UInt) {
        // Start polling for user decision
        restClient.appkeyPoll(location: location) { [weak self] (appKey: String?, retry: Bool, error: Error?, response: HTTPURLResponse) in
            guard let self else { return }
            if let appKey = appKey {
                // We are done. User approved and got an app key
                NSLog("Application key obtained: \(appKey)")
                DispatchQueue.main.async {
                    guard self.requestGeneration == generation else { return }
                    self.appKey = appKey
                    self.updateApprovedStatusMessage()
                    // Enable save button when form is ready and app is not locked
                    self.updateSaveButton()
               }
            } else if retry {
                // Keep polling until timeout or user responds. Wait about a second between polls
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                    guard let self, self.requestGeneration == generation else { return }
                    self.pollForDecision(restClient: restClient, location: location, generation: generation)
                }
            } else {
                // We are done. Display that user declined or request timed out
                self.displayRequestError(message: NSLocalizedString("User declined or request timed out.", comment: ""), expectedGeneration: generation)
            }
        }
    }
    
    func openSafariOnOctoPrint(urlString: String? = nil) {
        let candidate = urlString ?? requestedHostname ?? hostnameField.text
        guard let candidate,
              let url = URLUtils.httpBaseURL(from: candidate) else {
            displayRequestError(message: NSLocalizedString("Invalid printer URL. Enter a valid HTTP or HTTPS address before opening OctoPrint.", comment: ""), showURLError: true)
            return
        }
        guard viewIfLoaded?.window != nil else {
            return
        }
        let svc = SFSafariViewController(url: url)
        self.present(svc, animated: true, completion: nil)
        navigatedToOctoPrintWeb = true
    }
    
    fileprivate func updateNextButton() {
        if appConfiguration.appLocked() || appKey != nil || requestedHostname != nil {
            // Cannot request another key when app is locked or a key request is active/approved
            requestKeyButton.isEnabled = false
            return
        }
        if !(printerNameField.text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) && !(hostnameField.text?.isEmpty ?? true) {
            requestKeyButton.isEnabled = isValidURL()
        } else {
            requestKeyButton.isEnabled = false
        }
    }

    private func updateApprovedStatusMessage() {
        guard appKey != nil else { return }
        let hasName = !(printerNameField.text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let message = hasName
            ? NSLocalizedString("Application Key obtained. Click save to finish.", comment: "")
            : NSLocalizedString("Enter a printer name before saving.", comment: "")
        let color = hasName ? UIColor.systemGreen : UIColor.red
        guard requestStatusLabel.text != message || requestStatusLabel.textColor != color else {
            return
        }
        let hadText = requestStatusLabel.text != nil
        requestStatusLabel.text = message
        requestStatusLabel.textColor = color
        if hadText {
            tableView.beginUpdates()
            tableView.endUpdates()
        } else {
            tableView.reloadData()
        }
    }

    fileprivate func updateSaveButton() {
        if appConfiguration.appLocked() {
            saveButton.isEnabled = false
            return
        }
        let hasName = !(printerNameField.text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let hasKey = !(appKey?.isEmpty ?? true)
        let hasHostname = requestedHostname != nil || isValidURL()
        saveButton.isEnabled = hasName && hasKey && hasHostname
    }
    
    fileprivate func isValidURL() -> Bool {
        if let inputURL = hostnameField.text {
            return PrinterUtils.normalizedValidURL(inputURL: inputURL) != nil
        }
        return false
    }

    fileprivate func themeLabels() {
        // Theme labels
        let theme = Theme.currentTheme()
        let tintColor = theme.tintColor()
        let placeHolderAttributes: [ NSAttributedString.Key : Any ] = [.foregroundColor: theme.placeholderColor()]
        scanInstallationsButton.tintColor = tintColor
        requestKeyButton.tintColor = tintColor
        includeDashboardLabel.textColor = theme.primaryContentColor()
        showCameraLabel.textColor = theme.primaryContentColor()
        printerNameField.backgroundColor = theme.backgroundColor()
        printerNameField.attributedPlaceholder = NSAttributedString(string: NSLocalizedString("Printer Name (e.g. MK3)", comment: ""), attributes: placeHolderAttributes)
        printerNameField.textColor = theme.primaryContentColor()
        hostnameField.backgroundColor = theme.backgroundColor()
        hostnameField.attributedPlaceholder = NSAttributedString(string: NSLocalizedString("Hostname (e.g. http://octopi.local)", comment: ""), attributes: placeHolderAttributes)
        hostnameField.textColor = theme.primaryContentColor()
        usernameField.backgroundColor = theme.backgroundColor()
        usernameField.attributedPlaceholder = NSAttributedString(string: NSLocalizedString("Username", comment: ""), attributes: placeHolderAttributes)
        usernameField.textColor = theme.primaryContentColor()
        passwordField.backgroundColor = theme.backgroundColor()
        passwordField.attributedPlaceholder = NSAttributedString(string: NSLocalizedString("Password", comment: ""), attributes: placeHolderAttributes)
        passwordField.textColor = theme.primaryContentColor()
        headersField.backgroundColor = theme.backgroundColor()
        headersField.attributedPlaceholder = NSAttributedString(string: NSLocalizedString("Headers", comment: ""), attributes: placeHolderAttributes)
        headersField.textColor = theme.primaryContentColor()
    }
    
    fileprivate func displayRequestProgress(message: String, action: (() -> Void)?) {
        DispatchQueue.main.async {
            self.requestStatusLabel.text = message
            self.requestStatusLabel.textColor = Theme.currentTheme().textColor()
            self.tableView.reloadData()
            action?()
       }
    }

    fileprivate func displayRequestError(message: String, showURLError: Bool = false, expectedGeneration: UInt? = nil) {
        let updateUI = {
            if let expectedGeneration, self.requestGeneration != expectedGeneration {
                return
            }
            self.requestGeneration &+= 1
            self.requestedHostname = nil
            self.appKey = nil
            self.requestStatusLabel.text = message
            self.requestStatusLabel.textColor = UIColor.red
            self.urlErrorMessageLabel.isHidden = showURLError ? false : self.isValidURL()
            // Enable changing URL of hostname and reverse proxy user/password
            self.hostnameField.isEnabled = true
            self.usernameField.isEnabled = true
            self.passwordField.isEnabled = true
            self.headersField.isEnabled = true
            self.scanInstallationsButton.isEnabled = true
            self.updateNextButton()
            self.updateSaveButton()
            self.tableView.reloadData()
        }
        if Thread.isMainThread {
            updateUI()
        } else {
            DispatchQueue.main.async(execute: updateUI)
        }
    }
}
