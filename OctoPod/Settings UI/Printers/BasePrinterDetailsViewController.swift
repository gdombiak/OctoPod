import UIKit
import SafariServices

class BasePrinterDetailsViewController: ThemedStaticUITableViewController {

    @IBOutlet weak var hostnameField: UITextField!
    @IBOutlet weak var urlErrorMessageLabel: UILabel!
    
    lazy var printerManager: PrinterManager = { return (UIApplication.shared.delegate as! AppDelegate).printerManager! }()
    let appConfiguration: AppConfiguration = { return (UIApplication.shared.delegate as! AppDelegate).appConfiguration }()
    let cloudKitPrinterManager: CloudKitPrinterManager = { return (UIApplication.shared.delegate as! AppDelegate).cloudKitPrinterManager }()
    let watchSessionManager: WatchSessionManager = { return (UIApplication.shared.delegate as! AppDelegate).watchSessionManager }()
    lazy var octoprintClient: OctoPrintClient = { return (UIApplication.shared.delegate as! AppDelegate).octoprintClient }()
    let notificationsManager: NotificationsManager = { return (UIApplication.shared.delegate as! AppDelegate).notificationsManager }()
    
    var newPrinterPosition: Int16!  // Will have a value only when adding a new printer

    override func viewDidLoad() {
        super.viewDidLoad()
        if let urlErrorMessageLabel {
            setURLErrorVisible(!urlErrorMessageLabel.isHidden, updatesTableLayout: false)
        }
    }

    func setURLErrorVisible(_ visible: Bool, updatesTableLayout: Bool = true) {
        let shouldHide = !visible
        let visibilityChanged = urlErrorMessageLabel.isHidden != shouldHide
        urlErrorMessageLabel.isHidden = shouldHide
        urlErrorMessageLabel.isAccessibilityElement = visible
        let elements: [UIView] = visible ? [hostnameField, urlErrorMessageLabel] : [hostnameField]
        hostnameField.superview?.accessibilityElements = elements
        if visibilityChanged && updatesTableLayout {
            tableView.beginUpdates()
            tableView.endUpdates()
        }
    }

    /// Size a titled printer-setup header to its wrapped text. Grouped headers
    /// otherwise stay on one line and clip titles such as HTTP-godkjenning.
    func sectionHeaderHeight(in tableView: UITableView, section: Int) -> CGFloat {
        guard let title = displayedHeaderTitle(self.tableView(tableView, titleForHeaderInSection: section)),
              !title.isEmpty,
              tableView.bounds.width > 1 else {
            return section == 0 ? UITableView.automaticDimension : tableView.sectionHeaderHeight
        }
        let label = UILabel()
        label.numberOfLines = 0
        label.lineBreakMode = .byWordWrapping
        label.font = printerHeaderFont()
        label.text = title
        let textHeight = ceil(label.sizeThatFits(
            CGSize(width: printerHeaderLabelWidth(in: tableView, section: section), height: .greatestFiniteMagnitude)
        ).height)
        let helpHeight = section == additionalHeadersSection ? printerHeaderHelpSize.height : 0
        let insets = printerHeaderInsets(for: section)
        return max(textHeight, helpHeight) + insets.top + insets.bottom
    }

    override func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        guard let title = displayedHeaderTitle(self.tableView(tableView, titleForHeaderInSection: section)),
              !title.isEmpty else {
            return nil
        }
        let header = UITableViewHeaderFooterView()
        header.textLabel?.isHidden = true
        header.detailTextLabel?.isHidden = true
        header.isAccessibilityElement = false
        let label = UILabel()
        label.translatesAutoresizingMaskIntoConstraints = false
        label.text = title
        label.numberOfLines = 0
        label.lineBreakMode = .byWordWrapping
        label.font = printerHeaderFont()
        label.textColor = Theme.currentTheme().tableHeaderFooterTextColor()
        label.isAccessibilityElement = true
        label.accessibilityTraits.insert(.header)
        header.contentView.addSubview(label)
        var accessibilityElements: [UIView] = [label]

        let insets = printerHeaderInsets(for: section)
        var constraints = [
            label.leadingAnchor.constraint(equalTo: header.contentView.layoutMarginsGuide.leadingAnchor),
            label.topAnchor.constraint(equalTo: header.contentView.topAnchor, constant: insets.top),
            label.bottomAnchor.constraint(equalTo: header.contentView.bottomAnchor, constant: -insets.bottom)
        ]
        if section == additionalHeadersSection {
            let button = UIButton(type: .system)
            button.translatesAutoresizingMaskIntoConstraints = false
            button.setImage(printerHeaderHelpImage, for: .normal)
            button.tintColor = Theme.currentTheme().tintColor()
            button.isAccessibilityElement = true
            button.accessibilityLabel = NSLocalizedString("Cloudflare Zero Trust setup help", comment: "VoiceOver label for the Help button next to Additional Headers")
            button.accessibilityTraits.insert(.button)
            button.addTarget(self, action: #selector(openSafariOnCloudflareSetup), for: .touchUpInside)
            header.contentView.addSubview(button)
            accessibilityElements.append(button)
            constraints += [
                button.trailingAnchor.constraint(equalTo: header.contentView.layoutMarginsGuide.trailingAnchor),
                button.centerYAnchor.constraint(equalTo: header.contentView.centerYAnchor),
                label.trailingAnchor.constraint(equalTo: button.leadingAnchor, constant: -printerHeaderHelpSpacing)
            ]
        } else {
            constraints.append(label.trailingAnchor.constraint(equalTo: header.contentView.layoutMarginsGuide.trailingAnchor))
        }
        NSLayoutConstraint.activate(constraints)
        header.accessibilityElements = accessibilityElements
        return header
    }

    private var additionalHeadersSection: Int { 2 }
    private var printerHeaderHelpSpacing: CGFloat { 8 }
    private var printerHeaderHelpImage: UIImage? {
        UIImage(systemName: "questionmark.circle", withConfiguration: UIImage.SymbolConfiguration(pointSize: 20, weight: .regular))
    }
    private var printerHeaderHelpSize: CGSize { printerHeaderHelpImage?.size ?? CGSize(width: 24, height: 24) }

    private func printerHeaderInsets(for section: Int) -> (top: CGFloat, bottom: CGFloat) {
        // Preserve the grouped Settings inset above the first section.
        section == 0 ? (22, 6) : (4, 4)
    }

    private func displayedHeaderTitle(_ title: String?) -> String? {
        title?.uppercased(with: Locale.current)
    }

    private func printerHeaderFont() -> UIFont {
        UIFont.preferredFont(forTextStyle: .footnote, compatibleWith: traitCollection)
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory {
            tableView.reloadData()
        }
    }

    /// Width the wrapping header label actually gets, after margins and the Help button.
    private func printerHeaderLabelWidth(in tableView: UITableView, section: Int) -> CGFloat {
        let margins = tableView.directionalLayoutMargins
        let leading = margins.leading > 0 ? margins.leading : 16
        let trailing = margins.trailing > 0 ? margins.trailing : 16
        var width = tableView.bounds.width - leading - trailing
        if section == additionalHeadersSection {
            width -= printerHeaderHelpSize.width + printerHeaderHelpSpacing
        }
        return max(width, 40)
    }
    
    func createPrinter(connectionType: PrinterConnectionType, name: String, hostname: String, apiKey: String, username: String?, password: String?, headers: String?, position: Int16, includeInDashboard: Bool, showCamera: Bool) {
        if printerManager.addPrinter(connectionType: connectionType, name: name, hostname: hostname, apiKey: apiKey, username: username, password: password, headers: headers, position: position, iCloudUpdate: true) {
            if let printer = printerManager.getPrinterByName(name: name) {
                // Only update printer if dashboard configuration needs update
                if printer.includeInDashboard != includeInDashboard || printer.hideCamera == showCamera {
                    let newObjectContext = printerManager.newPrivateContext()
                    let printerToUpdate = newObjectContext.object(with: printer.objectID) as! Printer
                    // Update flag that tracks if printer should be displayed in dashboard
                    printerToUpdate.includeInDashboard = includeInDashboard
                    // Update flag that tracks if camera subpanel will be displayed for this printer
                    printerToUpdate.hideCamera = !showCamera
                    // Persist updated printer
                    printerManager.updatePrinter(printerToUpdate, context: newObjectContext)
                }
                // Create Siri suggestions (user will need to manually delete recorded Shortcuts)
                IntentsDonations.donatePrinterIntents(printer: printer)
            } else {
                NSLog("Missing newly added printer: \(name)")
            }
            // Push changes to iCloud so other devices of the user get updated (only if iCloud enabled and user is logged in)
            cloudKitPrinterManager.pushChanges(completion: nil)
            // Push changes to Apple Watch
            watchSessionManager.pushPrinters()
        }
    }
    
    func updatePrinter(printer: Printer, name: String, hostname: String, apiKey: String, username: String?, password: String?, headers: String?, includeInDashboard: Bool, showCamera: Bool) {
        let nameChanged = printer.name != name
        // Update existing printer
        printer.name = name
        printer.hostname = hostname
        printer.apiKey = apiKey
        printer.userModified = Date() // Track when settings were modified
        
        printer.username = username
        printer.password = password
        
        printer.headers = headers
        
        printer.includeInDashboard = includeInDashboard
        printer.hideCamera = !showCamera
        
        // Mark that iCloud needs to be updated
        printer.iCloudUpdate = true
        
        printerManager.updatePrinter(printer)
        
        // If default printer was edited then we need to update connections to use new settings
        if printer.defaultPrinter {
            octoprintClient.connectToServer(printer: printer)
        }
        // Recreate Siri suggestions (user will need to manually delete recorded Shortcuts)
        IntentsDonations.deletePrinterIntents(printer: printer)
        IntentsDonations.donatePrinterIntents(printer: printer)
        
        if nameChanged {
            notificationsManager.printerNameChanged(printer: printer)
        }
        
        // Push changes to iCloud so other devices of the user get updated (only if iCloud enabled and user is logged in)
        cloudKitPrinterManager.pushChanges(completion: nil)
        // Push changes to Apple Watch
        watchSessionManager.pushPrinters()
    }
    
    func goBack() {
        // Go back to previous page and execute the unwinsScanQRCode IBAction
        performSegue(withIdentifier: "unwindPrintersUpdated", sender: self)
    }
    
    /// Scroll table up when keyboard appears and restore normal position when keyboard is gone
    /// - Parameters:
    ///     - show: true when keyboard will appear
    ///     - notification: notification sent by NotificationCenter to observer when event happens
    fileprivate func adjustingHeight(show: Bool, notification: Notification) {
        let userInfo = notification.userInfo!
        let keyboardFrame: CGRect = (userInfo[UIResponder.keyboardFrameBeginUserInfoKey] as! NSValue).cgRectValue
        let changeInHeight = (keyboardFrame.height + 40) * (show ? 1 : -1)
        // Set the table content inset to the keyboard height
        tableView.contentInset.bottom = changeInHeight
    }
    
    @objc func keyboardWillShow(notification: Notification) {
        adjustingHeight(show: true, notification: notification)
    }
    
    @objc func keyboardWillHide(notification: Notification) {
        adjustingHeight(show: false, notification: notification)
    }
    
    @objc func openSafariOnCloudflareSetup() {
        // Handle button tap
        let svc = SFSafariViewController(url: URL(string: "https://github.com/gdombiak/OctoPod/wiki/Safely-connect-to-OctoPrint-from-outside-of-your-home-with-Cloudflare-Zero-Trust")!)
        self.present(svc, animated: true)
    }
}
