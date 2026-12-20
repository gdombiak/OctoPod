import UIKit
import SafariServices  // Used for opening browser in-app

class TerminalViewController: UIViewController, OctoPrintClientDelegate, AppConfigurationDelegate, DefaultPrinterManagerDelegate, UITableViewDelegate, UITableViewDataSource, UIPopoverPresentationControllerDelegate {

    private static let TERMINAL_SUPPRESS_TEMP = "TERMINAL_SUPPRESS_TEMP"
    private static let TERMINAL_SUPPRESS_SD = "TERMINAL_SUPPRESS_SD"

    lazy var printerManager: PrinterManager = { return (UIApplication.shared.delegate as! AppDelegate).printerManager! }()
    lazy var octoprintClient: OctoPrintClient = { return (UIApplication.shared.delegate as! AppDelegate).octoprintClient }()
    lazy var appConfiguration: AppConfiguration = { return (UIApplication.shared.delegate as! AppDelegate).appConfiguration }()
    lazy var defaultPrinterManager: DefaultPrinterManager = { return (UIApplication.shared.delegate as! AppDelegate).defaultPrinterManager }()

    @IBOutlet weak var refreshEnabledTextLabel: UILabel!
    @IBOutlet weak var gcodeTextLabel: UILabel!
    @IBOutlet weak var commandsHistoryView: UIView!
    @IBOutlet weak var commandsHistoryTable: UITableView!
    @IBOutlet weak var dismissHistoryButton: UIButton!
    @IBOutlet weak var popularGCodeButton: UIButton!
    
    @IBOutlet weak var terminalTextView: UITextView!
    @IBOutlet weak var refreshSwitch: UISwitch!
    @IBOutlet weak var gcodeField: UITextField!
    @IBOutlet weak var sendGCodeButton: UIButton!
    @IBOutlet weak var tempFilterButton: UIButton!
    @IBOutlet weak var sdFilterButton: UIButton!
    
    // Gestures to switch between printers
    var swipeLeftGestureRecognizer : UISwipeGestureRecognizer?
    var swipeRightGestureRecognizer : UISwipeGestureRecognizer?
    private var restoredSavedFilters = false
    private var coreDataAppearanceDeferred = false
    private var coreDataAppearanceSetupActive = false
    private var filtersTabBarConstraint: NSLayoutConstraint?

    override func viewDidLoad() {
        super.viewDidLoad()
      
        let surfaces: [UIView] = [terminalTextView, commandsHistoryView]
        for surface in surfaces {
            surface.layer.cornerRadius = 12
            surface.layer.cornerCurve = .continuous
            surface.clipsToBounds = true
        }
        let metrics = UIFontMetrics(forTextStyle: .footnote)
        terminalTextView.font = metrics.scaledFont(for: .monospacedSystemFont(ofSize: 14, weight: .regular))
        terminalTextView.adjustsFontForContentSizeCategory = true
        terminalTextView.textContainerInset = UIEdgeInsets(top: 10, left: 8, bottom: 10, right: 8)
        gcodeField.font = metrics.scaledFont(for: .monospacedSystemFont(ofSize: 14, weight: .regular))
        gcodeField.adjustsFontForContentSizeCategory = true
        gcodeField.borderStyle = .none
        gcodeField.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        gcodeField.layer.cornerRadius = 8
        gcodeField.layer.cornerCurve = .continuous
        gcodeField.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 8, height: 1))
        gcodeField.leftViewMode = .always
        gcodeField.inputAccessoryView = makeDigitBar()

        NotificationCenter.default.addObserver(self, selector: #selector(coreDataDidBecomeReady), name: AppDelegate.coreDataReadyNotification, object: nil)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        guard (UIApplication.shared.delegate as! AppDelegate).isCoreDataReady else {
            coreDataAppearanceDeferred = true
            return
        }
        configureForCoreDataReadyAppearance()
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        if #available(iOS 26.0, *), let tabs = tabBarController,
           filtersTabBarConstraint?.isActive != true, view.isDescendant(of: tabs.view) {
            let constraint = tempFilterButton.bottomAnchor.constraint(
                lessThanOrEqualTo: tabs.contentLayoutGuide.bottomAnchor, constant: -5
            )
            constraint.isActive = true
            filtersTabBarConstraint = constraint
        }
    }

    @objc private func coreDataDidBecomeReady() {
        guard coreDataAppearanceDeferred else {
            return
        }
        coreDataAppearanceDeferred = false
        configureForCoreDataReadyAppearance()
    }

    private func configureForCoreDataReadyAppearance() {
        if !restoredSavedFilters {
            restoredSavedFilters = true
            if UserDefaults.standard.bool(forKey: TerminalViewController.TERMINAL_SUPPRESS_TEMP) {
                toggleTemperatureFilter(self)
            }
            if UserDefaults.standard.bool(forKey: TerminalViewController.TERMINAL_SUPPRESS_SD) {
                toggleSDFilter(self)
            }
        }
        
        themeLabels()

        refreshNewSelectedPrinter()
        
        // Configure UI based on app locked state
        configureBasedOnAppLockedState()

        if !coreDataAppearanceSetupActive {
            // Listen to events coming from OctoPrintClient
            octoprintClient.delegates.append(self)
            // Listen to changes when app is locked or unlocked
            appConfiguration.delegates.append(self)
            // Listen to changes to default printer
            defaultPrinterManager.delegates.append(self)
            // Add gestures to capture swipes and taps on navigation bar
            addNavBarGestures()
            coreDataAppearanceSetupActive = true
        }

        // Hide commands history table
        showCommandsHistory(show: false)
        // Apply theme to commands history table
        ThemeUIUtils.applyTheme(table: commandsHistoryTable, staticCells: false)
    }
    
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        coreDataAppearanceDeferred = false
        guard (UIApplication.shared.delegate as! AppDelegate).isCoreDataReady else {
            return
        }
        guard coreDataAppearanceSetupActive else {
            return
        }
        
        // Stop listening to events coming from OctoPrintClient
        octoprintClient.remove(octoPrintClientDelegate: self)
        // Stop listening to changes when app is locked or unlocked
        appConfiguration.remove(appConfigurationDelegate: self)
        // Stop listening to changes to default printer
        defaultPrinterManager.remove(defaultPrinterManagerDelegate: self)
        // Remove gestures that capture swipes and taps on navigation bar
        removeNavBarGestures()
        coreDataAppearanceSetupActive = false
    }

    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        // Dispose of any resources that can be recreated.
    }
    
    // MARK: - GCode operations

    @IBAction func gcodeEntered(_ sender: Any) {
        // User clicked on gcode field so display commands history if there is something in the history
        let hide = octoprintClient.terminal.commandsHistory.isEmpty
        showCommandsHistory(show: !hide)
        if !hide {
            commandsHistoryTable.reloadData()
        }
    }
    
    @IBAction func gcodeChanged(_ sender: Any) {
        var buttonEnabled = false
        if let text = gcodeField.text {
            buttonEnabled = !text.isEmpty
        }
        sendGCodeButton.isEnabled = buttonEnabled
    }
    
    @IBAction func sendGCode(_ sender: Any) {
        if let text = gcodeField.text {
            // We are done editing the field so hide the keyboard
            gcodeField.endEditing(true)
            // Hide history of sent commands
            showCommandsHistory(show: false)

            // Format the command by uppercasing the tokens except possible label values
            let commandTokens = text.split(separator: " ")

            // Convert to uppercase any words without = or the key part before = and leave the rest as is
            let commandAry : [String] = commandTokens.map {
                if $0.contains("=") {
                    var tokens = $0.components(separatedBy: "=")
                    tokens[0] = tokens[0].uppercased()
                    return tokens.joined(separator: "=")
                } else {
                    return $0.uppercased()
                }
            }
            // Send command to OctoPrint
            let command = commandAry.joined(separator: " ")
            octoprintClient.sendCommand(gcode: command) { (requested: Bool, error: Error?, response: HTTPURLResponse) in
                if !requested {
                    // Handle error
                    var message = NSLocalizedString("Failed to send GCode command", comment: "")
                    if response.statusCode == 409 {
                        message = NSLocalizedString("Printer not operational", comment: "")
                    }
                    self.showAlert(NSLocalizedString("Warning", comment: ""), message: message)
                } else {
                    // Command successfully requested
                    DispatchQueue.main.async {
                        // Clean up entered command so new one can be entered
                        self.gcodeField.text = nil
                        // Disable send button
                        self.gcodeChanged(self)
                    }
                }
            }
            // Add new command to the history of sent commands
            octoprintClient.terminal.addCommand(command: command)
        }
    }

    @IBAction func toggleTemperatureFilter(_ sender: Any) {
        if let index = octoprintClient.terminal.filters.firstIndex(of: Terminal.Filter.temperature) {
            // Remove temperature filter
            octoprintClient.terminal.filters.remove(at: index)
            // Update button label
            tempFilterButton.setTitle(NSLocalizedString("Suppress temp", comment: "Suppress temp messages in the terminal"), for: .normal)
            // Remember setting in case app gets killed or phone restarted
            UserDefaults.standard.set(false, forKey: TerminalViewController.TERMINAL_SUPPRESS_TEMP)
        } else {
            // Add temperature filter
            octoprintClient.terminal.filters.append(Terminal.Filter.temperature)
            // Update button label
            tempFilterButton.setTitle(NSLocalizedString("Include temp", comment: "Include temp messages in the terminal"), for: .normal)
            // Remember setting in case app gets killed or phone restarted
            UserDefaults.standard.set(true, forKey: TerminalViewController.TERMINAL_SUPPRESS_TEMP)
        }
        self.updateTerminalLogs()
    }
    
    @IBAction func toggleSDFilter(_ sender: Any) {
        if let index = octoprintClient.terminal.filters.firstIndex(of: Terminal.Filter.sd) {
            // Remove temperature filter
            octoprintClient.terminal.filters.remove(at: index)
            // Update button label
            sdFilterButton.setTitle(NSLocalizedString("Suppress SD", comment: "Suppress SD messages in the terminal"), for: .normal)
            // Remember setting in case app gets killed or phone restarted
            UserDefaults.standard.set(false, forKey: TerminalViewController.TERMINAL_SUPPRESS_SD)
        } else {
            // Add temperature filter
            octoprintClient.terminal.filters.append(Terminal.Filter.sd)
            // Update button label
            sdFilterButton.setTitle(NSLocalizedString("Include SD", comment: "Include SD messages in the terminal"), for: .normal)
            // Remember setting in case app gets killed or phone restarted
            UserDefaults.standard.set(true, forKey: TerminalViewController.TERMINAL_SUPPRESS_SD)
        }
        self.updateTerminalLogs()
    }
    
    // MARK: - Navigation
    
    // In a storyboard-based application, you will often want to do a little preparation before navigation
    override func prepare(for segue: UIStoryboardSegue, sender: Any?) {
        if segue.identifier == "gotoPopularGCode" {
            segue.destination.popoverPresentationController!.delegate = self
            // Make the popover appear at the middle of the button
            segue.destination.popoverPresentationController!.sourceRect = CGRect(x: popularGCodeButton.frame.size.width/2, y: popularGCodeButton.frame.size.height/2 , width: 0, height: 0)
        }
    }
    
    // MARK: - Unwind operations

    @IBAction func backFromPopularGCode(_ sender: UIStoryboardSegue) {
        if let controller = sender.source as? PopularGCodeViewController {
            // Replace gcode text with selected from popover
            gcodeField.text = controller.selected
            // Enable send button
            sendGCodeButton.isEnabled = true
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
    
    // MARK: - Commands History
    
    func numberOfSections(in tableView: UITableView) -> Int {
        return commandsHistoryTable.isHidden ? 0 : 1
    }
    
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return octoprintClient.terminal.commandsHistory.count
    }
    
    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "sent_command", for: indexPath)
        
        // Configure the cell...
        cell.textLabel?.text = octoprintClient.terminal.commandsHistory[indexPath.row]
        
        return cell
    }
    
    func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        ThemeUIUtils.themeCell(cell: cell)
    }
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        // Update gcode to send from history selection
        gcodeField.text = octoprintClient.terminal.commandsHistory[indexPath.row]
        // Hide history of sent commands
        showCommandsHistory(show: false)
        // Enable send button
        sendGCodeButton.isEnabled = true
    }
    
    func tableView(_ tableView: UITableView, canEditRowAt indexPath: IndexPath) -> Bool {
        // Only allow to delete command from history if app is not locked
        return !appConfiguration.appLocked()
    }
    
    func tableView(_ tableView: UITableView, commit editingStyle: UITableViewCell.EditingStyle, forRowAt indexPath: IndexPath) {
        if editingStyle == .delete {
            // Remove command from history
            octoprintClient.terminal.removeCommand(position: indexPath.row)
            // Refresh table UI
            commandsHistoryTable.reloadData()
        }
    }
    
    @IBAction func dismissCommandsHistory(_ sender: Any) {
        showCommandsHistory(show: false)
    }
    
    fileprivate func showCommandsHistory(show: Bool) {
        commandsHistoryTable.isHidden = !show
        dismissHistoryButton.isHidden = !show
        commandsHistoryView.isHidden = !show
    }
    
    // MARK: - OctoPrint Web operations
    
    @IBAction func openOctoPrintWeb(_ sender: Any) {
        guard let printer = printerManager.getDefaultPrinter() else {
            return
        }
        guard let url = URLUtils.httpBaseURL(from: printer.hostname) else {
            showAlert(
                NSLocalizedString("Warning", comment: ""),
                message: NSLocalizedString("Invalid printer URL. Update the printer address in Settings.", comment: "")
            )
            return
        }
        let svc = SFSafariViewController(url: url)
        self.present(svc, animated: true, completion: nil)
    }
    
    // MARK: - Refresh switch operations
    
    @IBAction func refreshChanged(_ sender: Any) {
        if refreshSwitch.isOn {
            // Update terminal now so UI has latest instead of waiting for new update from OctoPrint to update UI
            updateTerminalLogs()
        }
        tempFilterButton.isEnabled = refreshSwitch.isOn
        sdFilterButton.isEnabled = refreshSwitch.isOn
    }
    
    // MARK: - OctoPrintClientDelegate
    
    func printerStateUpdated(event: CurrentStateEvent) {
        if let _ = event.logs {
            DispatchQueue.main.async {
                self.updateTerminalLogs()
            }
        }
    }

    // MARK: - AppConfigurationDelegate
    
    func appLockChanged(locked: Bool) {
        DispatchQueue.main.async {
            self.configureBasedOnAppLockedState()
        }
    }
    
    // MARK: - DefaultPrinterManagerDelegate
    
    func defaultPrinterChanged() {
        DispatchQueue.main.async {
            self.refreshNewSelectedPrinter()
        }
    }
    
    // MARK: - Keyboard Actions
    
    @IBAction func gcodeSendTriggeredFromKeyboard(_ sender: Any) {
        sendGCode(sender)
    }
    
    // MARK: - Private - Navigation Bar Gestures

    fileprivate func addNavBarGestures() {
        guard swipeLeftGestureRecognizer == nil else {
            return
        }
        // Add gesture when we swipe from right to left
        swipeLeftGestureRecognizer = UISwipeGestureRecognizer(target: self, action: #selector(navigationBarSwiped(_:)))
        swipeLeftGestureRecognizer!.direction = .left
        navigationController?.navigationBar.addGestureRecognizer(swipeLeftGestureRecognizer!)
        swipeLeftGestureRecognizer!.cancelsTouchesInView = false
        
        // Add gesture when we swipe from left to right
        swipeRightGestureRecognizer = UISwipeGestureRecognizer(target: self, action: #selector(navigationBarSwiped(_:)))
        swipeRightGestureRecognizer!.direction = .right
        navigationController?.navigationBar.addGestureRecognizer(swipeRightGestureRecognizer!)
        swipeRightGestureRecognizer!.cancelsTouchesInView = false
    }

    fileprivate func removeNavBarGestures() {
        if let swipeLeftGestureRecognizer = swipeLeftGestureRecognizer {
            // Remove gesture when we swipe from right to left
            navigationController?.navigationBar.removeGestureRecognizer(swipeLeftGestureRecognizer)
        }
        
        if let swipeRightGestureRecognizer = swipeRightGestureRecognizer {
            // Remove gesture when we swipe from left to right
            navigationController?.navigationBar.removeGestureRecognizer(swipeRightGestureRecognizer)
        }
        swipeLeftGestureRecognizer = nil
        swipeRightGestureRecognizer = nil
    }

    @objc fileprivate func navigationBarSwiped(_ gesture: UIGestureRecognizer) {
        // Change default printer
        let direction: DefaultPrinterManager.SwipeDirection = gesture == swipeLeftGestureRecognizer ? .left : .right
        defaultPrinterManager.navigationBarSwiped(direction: direction)
    }

    // MARK: - Private functions

    fileprivate func configureBasedOnAppLockedState() {
        // Enable sending gcode commands only if app is not locked
        gcodeField.isEnabled = !appConfiguration.appLocked()
    }
    
    private func makeDigitBar() -> UIView {
        let bar = UIInputView(frame: CGRect(x: 0, y: 0, width: 0, height: 44), inputViewStyle: .default)
        let digits = UIStackView()
        digits.distribution = .fillEqually
        digits.semanticContentAttribute = .forceLeftToRight
        digits.translatesAutoresizingMaskIntoConstraints = false
        let digitFont = UIFont.monospacedDigitSystemFont(ofSize: 17, weight: .medium)
        for digit in "1234567890" {
            let title = String(digit)
            let button = UIButton(type: .system)
            button.setTitle(title, for: .normal)
            button.titleLabel?.font = UIFontMetrics(forTextStyle: .body).scaledFont(for: digitFont, maximumPointSize: 24)
            button.titleLabel?.adjustsFontForContentSizeCategory = true
            button.addAction(UIAction { [weak self] _ in
                guard let field = self?.gcodeField, field.isEnabled else { return }
                field.insertText(title)
            }, for: .touchUpInside)
            digits.addArrangedSubview(button)
        }
        bar.addSubview(digits)
        NSLayoutConstraint.activate([
            digits.leadingAnchor.constraint(equalTo: bar.safeAreaLayoutGuide.leadingAnchor, constant: 8),
            digits.trailingAnchor.constraint(equalTo: bar.safeAreaLayoutGuide.trailingAnchor, constant: -8),
            digits.topAnchor.constraint(equalTo: bar.topAnchor),
            digits.bottomAnchor.constraint(equalTo: bar.bottomAnchor)
        ])
        return bar
    }
    
    // Make sure to call this function from main thread
    fileprivate func updateTerminalLogs() {
        if refreshSwitch.isOn {
            let terminal = octoprintClient.terminal
            let log = terminal.filters.isEmpty ? terminal.logs : terminal.filteredLog
            let logsText = log.joined(separator: "\n")
            terminalTextView.text = logsText
            // If text is not empty then scroll to bottom (this prevents an app crash with NSBigMutableString)
            if terminalTextView.text.count > 1 {
                // Keep scrolling to the bottom
                let bottom = NSMakeRange(terminalTextView.text.count - 1, 1)
                terminalTextView.scrollRangeToVisible(bottom)
            }
        }
    }

    fileprivate func refreshNewSelectedPrinter() {
        if let printer = printerManager.getDefaultPrinter() {
            // Update window title to Camera name
            navigationItem.title = printer.name
        } else {
            navigationItem.title = NSLocalizedString("Terminal", comment: "")
        }
        updateTerminalLogs()
    }

    fileprivate func themeLabels() {
        let theme = Theme.currentTheme()
        let textLabelColor = theme.secondaryContentColor()
        let textColor = theme.primaryContentColor()
        let tintColor = theme.tintColor()

        view.backgroundColor = theme.backgroundColor()
        
        refreshEnabledTextLabel.textColor = textLabelColor
        gcodeTextLabel.textColor = textLabelColor
        gcodeField.textColor = textColor
        gcodeField.backgroundColor = theme.cellBackgroundColor()
        if let placeholder = gcodeField.placeholder {
            gcodeField.attributedPlaceholder = NSAttributedString(string: placeholder, attributes: [
                .foregroundColor: theme.placeholderColor()
            ])
        }
        gcodeField.inputAccessoryView?.backgroundColor = theme.backgroundColor()
        gcodeField.inputAccessoryView?.tintColor = textColor
        commandsHistoryView.backgroundColor = theme.cellBackgroundColor()
        popularGCodeButton.tintColor = tintColor
        sendGCodeButton.tintColor = tintColor
        
        terminalTextView.backgroundColor = theme.cellBackgroundColor()
        terminalTextView.textColor = textColor
        
        tempFilterButton.tintColor = tintColor
        sdFilterButton.tintColor = tintColor
    }
    
    fileprivate func showAlert(_ title: String, message: String) {
        UIUtils.showAlert(presenter: self, title: title, message: message, done: nil)
    }
}
