import UIKit
import CoreData

class PrinterDetailsViewController: BasePrinterDetailsViewController, CloudKitPrinterDelegate, UIPopoverPresentationControllerDelegate {

    override var showsSectionCards: Bool { true }
    
    var updatePrinter: Printer? = nil
    var scannedKey: String?

    @IBOutlet weak var printerNameField: UITextField!
    @IBOutlet weak var apiKeyField: UITextField!
    
    @IBOutlet weak var usernameField: UITextField!
    @IBOutlet weak var passwordField: UITextField!
    
    @IBOutlet weak var headersField: UITextField!
    
    @IBOutlet weak var scanInstallationsButton: UIButton!
    @IBOutlet weak var scanAPIKeyButton: UIButton!
    
    @IBOutlet weak var includeDashboardLabel: UILabel!
    @IBOutlet weak var includeDashboardSwitch: UISwitch!
    @IBOutlet weak var showCameraLabel: UILabel!
    @IBOutlet weak var showCameraSwitch: UISwitch!

    @IBOutlet weak var printerURLLabel: UILabel!
    @IBOutlet weak var shareQRCodeButton: UIButton!
    
    @IBOutlet weak var saveButton: UIBarButtonItem!
    private var lockedSaveButton: UIBarButtonItem!
    
    override func viewDidLoad() {
        super.viewDidLoad()

        let shareSymbol = UIImage.SymbolConfiguration(pointSize: 17, weight: .medium)
        shareQRCodeButton.setImage(UIImage(systemName: "square.and.arrow.up", withConfiguration: shareSymbol), for: .normal)
        shareQRCodeButton.accessibilityLabel = NSLocalizedString("Share", comment: "Share button label")
        
        lockedSaveButton = UIBarButtonItem(image: UIImage(systemName: "lock.fill"), style: .plain, target: nil, action: nil)
        lockedSaveButton.isEnabled = false
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard #available(iOS 26.0, *), let tabs = tabBarController,
              view.isDescendant(of: tabs.view), !tabs.contentLayoutGuide.layoutFrame.isEmpty else { return }

        // Let the last row scroll clear of the floating tab bar.
        let tabContent = tabs.view.convert(tabs.contentLayoutGuide.layoutFrame, to: view)
        let systemBottomInset = view.safeAreaInsets.bottom - additionalSafeAreaInsets.bottom
        let extraBottomInset = max(0, view.bounds.maxY - tabContent.maxY + 5 - systemBottomInset)
        if abs(additionalSafeAreaInsets.bottom - extraBottomInset) > 0.5 {
            additionalSafeAreaInsets.bottom = extraBottomInset
        }
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)

        themeLabels()

        if let selectedPrinter = updatePrinter {
            updateFieldsForPrinter(printer: selectedPrinter)
            // Disable scanning for OctoPrint instances
            scanInstallationsButton.isEnabled = false
            if selectedPrinter.getPrinterConnectionType() == .octoEverywhere ||  selectedPrinter.getPrinterConnectionType() == .obico {
                // Disable editing hostname, username and password
                hostnameField.isEnabled = false
                usernameField.isEnabled = false
                passwordField.isEnabled = false
                headersField.isEnabled = false
            }
        } else {
            // Hide URL error message
            setURLErrorVisible(false)
            // Enable scanning for OctoPrint instances
            scanInstallationsButton.isEnabled = true
            // Calculate printer URL and enable/disable share QR Code button
            updatePrinterURL()
        }

        // Register for keyboard notifications
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardWillShow), name: UIResponder.keyboardWillShowNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardWillHide), name: UIResponder.keyboardWillHideNotification, object: nil)

        // Listen to events when printers get updated from iCloud information
        cloudKitPrinterManager.delegates.append(self)
        
        if appConfiguration.appLocked() {
            // Cannot save printer info if app is locked(read-only mode)
            navigationItem.rightBarButtonItem = lockedSaveButton
        } else {
            navigationItem.rightBarButtonItem = saveButton
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        // Unregister for keyboard notifications
        NotificationCenter.default.removeObserver(self)

        // Stop listening to events when printers get updated from iCloud information
        cloudKitPrinterManager.remove(cloudKitPrinterDelegate: self)
    }
    
    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        // Dispose of any resources that can be recreated.
    }

    @IBAction func cancelChanges(_ sender: Any) {
        goBack()
    }
    
    @IBAction func saveChanges(_ sender: Any) {
        guard let name = printerNameField.text, !name.isEmpty,
              let apiKey = apiKeyField.text, !apiKey.isEmpty else {
            updateSaveButton()
            return
        }
        guard let normalizedHostname = normalizedValidHostname() else {
            setURLErrorVisible(true)
            updateSaveButton()
            return
        }
        hostnameField.text = normalizedHostname
        setURLErrorVisible(false)
        if let printer = updatePrinter {
            updatePrinter(printer: printer, name: name, hostname: normalizedHostname, apiKey: apiKey, username: usernameField.text, password: passwordField.text, headers: headersField.text, includeInDashboard: includeDashboardSwitch.isOn, showCamera: showCameraSwitch.isOn)
        } else {
            // Add new printer (that will become default if it's the first one)
            createPrinter(connectionType: .apiKey, name: name, hostname: normalizedHostname, apiKey: apiKey, username: usernameField.text, password: passwordField.text, headers: headersField.text, position: newPrinterPosition, includeInDashboard: includeDashboardSwitch.isOn, showCamera: showCameraSwitch.isOn)
        }
        goBack()
    }
    
    @IBAction func urlChanged(_ sender: Any) {
        if let inputURL = hostnameField.text {
            hostnameField.text = URLUtils.normalizePrinterHostname(inputURL)
        }
        // Hide or show URL error message
        setURLErrorVisible(!isValidURL())
        updateSaveButton()
    }
    
    @IBAction func sharePrinterURLQRCode(_ sender: Any) {
        if let printerURL = printerURLLabel.text, let image = generateQRCode(from: printerURL) {
            let items = [image]
            let ac = UIActivityViewController(activityItems: items, applicationActivities: nil)

            // iPad needs the code below or otherwise it crashes. VC implemented as popover. Use button as source
            if let popoverController = ac.popoverPresentationController {
                popoverController.sourceView = shareQRCodeButton
                popoverController.sourceRect = shareQRCodeButton.bounds
                popoverController.permittedArrowDirections = .any
            }

            present(ac, animated: true)
        }
    }
    
    @IBAction func fieldChanged(_ sender: Any) {
        if (sender as AnyObject) === hostnameField, !urlErrorMessageLabel.isHidden, isValidURL() {
            setURLErrorVisible(false)
        }
        updateSaveButton()
        updatePrinterURL()
    }
    
    override func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat {
        if indexPath.section == 3 || indexPath.section == 4 {
            return UITableView.automaticDimension
        }
        if indexPath.section == 0 {
            if indexPath.row == 1 && !urlErrorMessageLabel.isHidden {
                return UITableView.automaticDimension
            }
        }
        return 44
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
            self.updatePrinterURL()
        }
    }
    
    @IBAction func unwindScanQRCode(_ sender: UIStoryboardSegue) {
        if let scanner = sender.source as? ScannerViewController {
            self.apiKeyField.text = scanner.scannedQRCode
            scannedKey = scanner.scannedQRCode
            self.updateSaveButton()
        }
    }

    // MARK: - UITableViewDelegate

    override func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        sectionHeaderHeight(in: tableView, section: section)
    }

    // MARK: - Navigation

    // In a storyboard-based application, you will often want to do a little preparation before navigation
    override func prepare(for segue: UIStoryboardSegue, sender: Any?) {
        if segue.identifier == "goto_scan_installations",
           let scanner = segue.destination as? ScanInstallationsViewController {
            scanner.popoverPresentationController?.delegate = self
            scanner.popoverPresentationController?.sourceRect = scanInstallationsButton.bounds
            scanner.prepareToPresent(from: self)
        }
    }
 
    // MARK: - CloudKitPrinterDelegate
    
    func printerUpdated(printerID: NSManagedObjectID) {
        if printerID == updatePrinter?.objectID {
            // Same printer we are editing so update page with latest info
            DispatchQueue.main.async {
                let printer = self.printerManager.safePrivateContext().object(with: printerID) as! Printer
                self.updateFieldsForPrinter(printer: printer)
            }
        }
    }
    
    func printerDeleted(printerID: NSManagedObjectID) {
        if printerID == updatePrinter?.objectID {
            // Same printer we are editing so close window
            DispatchQueue.main.async {
                self.goBack()
            }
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

    fileprivate func updateFieldsForPrinter(printer: Printer) {
        printerNameField.text = printer.name
        hostnameField.text = printer.hostname
        // Hide or show URL error message for the currently stored value
        setURLErrorVisible(!PrinterUtils.isValidURL(inputURL: printer.hostname))
        apiKeyField.text = scannedKey == nil ? printer.apiKey : scannedKey
        usernameField.text = printer.username
        passwordField.text = printer.password
        headersField.text = printer.headers
        includeDashboardSwitch.isOn = printer.includeInDashboard
        showCameraSwitch.isOn = !printer.hideCamera
        updatePrinterURL()
    }
    
    fileprivate func updateSaveButton() {
        if appConfiguration.appLocked() {
            return
        }
        if !(printerNameField.text?.isEmpty ?? true) && !(hostnameField.text?.isEmpty ?? true) && !(apiKeyField.text?.isEmpty ?? true) {
            saveButton.isEnabled = isValidURL()
        } else {
            saveButton.isEnabled = false
        }
    }
    
    fileprivate func updatePrinterURL() {
        let printerName = printerNameField.text ?? ""
        let url = "octopod://\(printerName)"
        shareQRCodeButton.isEnabled = !printerName.isEmpty
        guard printerURLLabel.text != url else { return }

        let fittingSize = CGSize(width: printerURLLabel.bounds.width, height: .greatestFiniteMagnitude)
        let oldHeight = printerURLLabel.sizeThatFits(fittingSize).height
        printerURLLabel.text = url
        if tableView.window != nil, printerURLLabel.sizeThatFits(fittingSize).height != oldHeight {
            UIView.performWithoutAnimation {
                tableView.beginUpdates()
                tableView.endUpdates()
            }
        }
    }
    
    fileprivate func generateQRCode(from string: String) -> UIImage? {
        let data = string.data(using: String.Encoding.ascii)

        if let filter = CIFilter(name: "CIQRCodeGenerator") {
            filter.setValue(data, forKey: "inputMessage")
            let transform = CGAffineTransform(scaleX: 3, y: 3)

            if let output = filter.outputImage?.transformed(by: transform) {
                return UIImage(ciImage: output)
            }
        }
        return nil
    }
    
    fileprivate func isValidURL() -> Bool {
        return normalizedValidHostname() != nil
    }

    fileprivate func normalizedValidHostname() -> String? {
        guard let inputURL = hostnameField.text else {
            return nil
        }
        return PrinterUtils.normalizedValidURL(inputURL: inputURL)
    }

    fileprivate func themeLabels() {
        // Theme labels
        let theme = Theme.currentTheme()
        let tintColor = theme.tintColor()
        let textColor = theme.primaryContentColor()
        let backgroundColor = theme.backgroundColor()
        let placeHolderAttributes: [ NSAttributedString.Key : Any ] = [.foregroundColor: theme.placeholderColor()]
        scanAPIKeyButton.tintColor = tintColor
        scanInstallationsButton.tintColor = tintColor
        shareQRCodeButton.tintColor = tintColor
        includeDashboardLabel.textColor = textColor
        showCameraLabel.textColor = textColor
        printerNameField.backgroundColor = backgroundColor
        printerNameField.attributedPlaceholder = NSAttributedString(string: NSLocalizedString("Printer Name (e.g. MK3)", comment: ""), attributes: placeHolderAttributes)
        printerNameField.textColor = textColor
        hostnameField.backgroundColor = backgroundColor
        hostnameField.attributedPlaceholder = NSAttributedString(string: NSLocalizedString("Hostname (e.g. http://octopi.local)", comment: ""), attributes: placeHolderAttributes)
        hostnameField.textColor = textColor
        apiKeyField.backgroundColor = backgroundColor
        apiKeyField.attributedPlaceholder = NSAttributedString(string: NSLocalizedString("API Key", comment: ""), attributes: placeHolderAttributes)
        apiKeyField.textColor = textColor
        usernameField.backgroundColor = backgroundColor
        usernameField.attributedPlaceholder = NSAttributedString(string: NSLocalizedString("Username", comment: ""), attributes: placeHolderAttributes)
        usernameField.textColor = textColor
        passwordField.backgroundColor = backgroundColor
        passwordField.attributedPlaceholder = NSAttributedString(string: NSLocalizedString("Password", comment: ""), attributes: placeHolderAttributes)
        passwordField.textColor = textColor
        headersField.backgroundColor = backgroundColor
        headersField.attributedPlaceholder = NSAttributedString(string: NSLocalizedString("Headers", comment: ""), attributes: placeHolderAttributes)
        headersField.textColor = textColor
        printerURLLabel.textColor = textColor
    }    
}
