import UIKit
import SafariServices  // Used for opening browser in-app

class TerminalViewController: UIViewController, OctoPrintClientDelegate, AppConfigurationDelegate, DefaultPrinterManagerDelegate, UITableViewDelegate, UITableViewDataSource, UIGestureRecognizerDelegate {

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
    @IBOutlet private var commandToSendSpacing: NSLayoutConstraint!
    @IBOutlet weak var tempFilterButton: UIButton!
    @IBOutlet weak var sdFilterButton: UIButton!
    
    // Gestures to switch between printers
    var swipeLeftGestureRecognizer : UISwipeGestureRecognizer?
    var swipeRightGestureRecognizer : UISwipeGestureRecognizer?
    private var dismissEditingTapGestureRecognizer: UITapGestureRecognizer?
    private var restoredSavedFilters = false
    private var coreDataAppearanceDeferred = false
    private var coreDataAppearanceSetupActive = false
    private var filtersTabBarConstraint: NSLayoutConstraint?
    private var historyTabBarConstraint: NSLayoutConstraint?
    private var historyKeyboardBottomConstraint: NSLayoutConstraint?
    private let commandsHistoryCardView = UIView()
    private let commandsHistoryStack = UIStackView()
    private let commandsHistoryHeader = UIStackView()
    private let commandsHistoryBadge = UIView()
    private let commandsHistoryBadgeIcon = UIImageView()
    private let commandsHistoryTitleLabel = UILabel()
    let recentCommandsButton = UIButton(type: .system)
    private var recentCommandsSpacing: NSLayoutConstraint!
    private var commandsHistoryTableHeightConstraint: NSLayoutConstraint?
    private var dismissHistoryTitle: String = ""
    private var isCompactHistoryLayout = false
    private var restoreFocusAfterHistory = false
    private var isRestoringCommandFocus = false

    override func viewDidLoad() {
        super.viewDidLoad()

        terminalTextView.layer.cornerRadius = 12
        terminalTextView.layer.cornerCurve = .continuous
        terminalTextView.clipsToBounds = true

        let metrics = UIFontMetrics(forTextStyle: .footnote)
        terminalTextView.font = metrics.scaledFont(for: .monospacedSystemFont(ofSize: 14, weight: .regular))
        terminalTextView.adjustsFontForContentSizeCategory = true
        terminalTextView.textContainerInset = UIEdgeInsets(top: 10, left: 8, bottom: 10, right: 8)
        let dismissTap = UITapGestureRecognizer(target: self, action: #selector(handleOutsideTap(_:)))
        dismissTap.cancelsTouchesInView = false
        dismissTap.delegate = self
        view.addGestureRecognizer(dismissTap)
        dismissEditingTapGestureRecognizer = dismissTap

        gcodeField.font = metrics.scaledFont(for: .monospacedSystemFont(ofSize: 14, weight: .regular))
        gcodeField.adjustsFontForContentSizeCategory = true
        gcodeField.borderStyle = .none
        gcodeField.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        gcodeField.layer.cornerRadius = 8
        gcodeField.layer.cornerCurve = .continuous
        gcodeField.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 8, height: 1))
        gcodeField.leftViewMode = .always
        gcodeField.inputAccessoryView = makeDigitBar()
        gcodeField.addTarget(self, action: #selector(gcodeFieldTouched(_:)), for: .touchDown)
        gcodeField.addTarget(self, action: #selector(gcodeEditingEnded(_:)), for: .editingDidEnd)

        configureCommandsHistoryCard()
        configureRecentCommandsButton()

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
        if #available(iOS 26.0, *), let tabs = tabBarController, view.isDescendant(of: tabs.view) {
            if filtersTabBarConstraint?.isActive != true {
                let constraint = tempFilterButton.bottomAnchor.constraint(
                    lessThanOrEqualTo: tabs.contentLayoutGuide.bottomAnchor, constant: -5
                )
                constraint.isActive = true
                filtersTabBarConstraint = constraint
            }
            if historyTabBarConstraint == nil {
                let constraint = commandsHistoryView.bottomAnchor.constraint(
                    lessThanOrEqualTo: tabs.contentLayoutGuide.bottomAnchor, constant: -8
                )
                constraint.isActive = !commandsHistoryView.isHidden
                historyTabBarConstraint = constraint
            }
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if !commandsHistoryView.isHidden {
            updateCommandsHistoryLayout()
            commandsHistoryView.layer.shadowPath = UIBezierPath(
                roundedRect: commandsHistoryView.bounds,
                cornerRadius: commandsHistoryCardView.layer.cornerRadius
            ).cgPath
        }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        guard isViewLoaded else { return }
        if let previousTraitCollection, previousTraitCollection.verticalSizeClass != traitCollection.verticalSizeClass {
            if !commandsHistoryView.isHidden {
                dismissCommandsHistory(self)
            }
            updateRecentCommandsButton()
        }
        if previousTraitCollection?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory {
            configureDismissHistoryButton()
            if !commandsHistoryView.isHidden {
                commandsHistoryTable.reloadData()
                updateCommandsHistoryLayout()
            }
        }
        if previousTraitCollection?.userInterfaceStyle != traitCollection.userInterfaceStyle
            || previousTraitCollection?.displayScale != traitCollection.displayScale {
            updateCommandsHistorySurfaceChrome()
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
            octoprintClient.add(octoPrintClientDelegate: self)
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
        commandsHistoryTable.backgroundColor = Theme.currentTheme().backgroundColor()
    }
    
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        // Resign focus when leaving Terminal so switching tabs does not restore the cursor and reopen history.
        gcodeField.endEditing(true)
        showCommandsHistory(show: false)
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
        if traitCollection.verticalSizeClass == .compact || isRestoringCommandFocus {
            showCommandsHistory(show: false)
            return
        }
        openCommandsHistory()
    }

    @objc private func gcodeFieldTouched(_ sender: Any) {
        // If the user dismissed history while the field stayed focused and empty, tapping it again reopens history
        // without interrupting cursor repositioning when text has already been typed.
        if gcodeField.isFirstResponder, (gcodeField.text ?? "").isEmpty, commandsHistoryView.isHidden {
            gcodeEntered(sender)
        }
    }

    @objc private func gcodeEditingEnded(_ sender: Any) {
        showCommandsHistory(show: false)
    }

    @objc private func handleOutsideTap(_ recognizer: UITapGestureRecognizer) {
        if gcodeField.isFirstResponder {
            gcodeField.endEditing(true)
        }
        if !commandsHistoryView.isHidden {
            showCommandsHistory(show: false)
        }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard gestureRecognizer === dismissEditingTapGestureRecognizer else { return true }
        guard gcodeField.isFirstResponder || !commandsHistoryView.isHidden else { return false }
        let ignoredViews: [UIView] = [gcodeField, sendGCodeButton, recentCommandsButton, commandsHistoryView]
        for ignored in ignoredViews where !ignored.isHidden {
            if touch.view?.isDescendant(of: ignored) == true {
                return false
            }
        }
        return true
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
            updateRecentCommandsButton()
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
            gcodeField.endEditing(true)
            showCommandsHistory(show: false)
            if let popular = segue.destination as? PopularGCodeViewController {
                popular.setPresentationAnchor(popularGCodeButton)
                popular.headingTitle = popularGCodeButton.title(for: .normal)
                popular.prepareToPresent(from: self)
            }
        }
    }
    
    // MARK: - Unwind operations

    @IBAction func backFromPopularGCode(_ sender: UIStoryboardSegue) {
        if let controller = sender.source as? PopularGCodeViewController {
            // Replace gcode text with selected from popover
            gcodeField.text = controller.selected
            // Update send button state
            gcodeChanged(self)
            showCommandsHistory(show: false)
        }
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
        let theme = Theme.currentTheme()
        var content = cell.defaultContentConfiguration()
        content.text = octoprintClient.terminal.commandsHistory[indexPath.row]
        content.textProperties.font = historyRowFont()
        content.textProperties.color = theme.primaryContentColor()
        content.textProperties.numberOfLines = 0
        content.textProperties.adjustsFontForContentSizeCategory = true
        content.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 13, leading: 12, bottom: 13, trailing: 12)
        cell.contentConfiguration = content
        return cell
    }
    
    func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        ThemeUIUtils.themeCell(cell: cell)
        cell.backgroundColor = Theme.currentTheme().backgroundColor()
    }
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        // Update gcode to send from history selection
        gcodeField.text = octoprintClient.terminal.commandsHistory[indexPath.row]
        // Hide history of sent commands
        dismissCommandsHistory(self)
        // Update send button state
        gcodeChanged(self)
    }
    
    func tableView(_ tableView: UITableView, canEditRowAt indexPath: IndexPath) -> Bool {
        // Only allow to delete command from history if app is not locked
        return !appConfiguration.appLocked()
    }
    
    func tableView(_ tableView: UITableView, commit editingStyle: UITableViewCell.EditingStyle, forRowAt indexPath: IndexPath) {
        if editingStyle == .delete {
            // Remove command from history
            octoprintClient.terminal.removeCommand(position: indexPath.row)
            if octoprintClient.terminal.commandsHistory.isEmpty {
                dismissCommandsHistory(self)
                commandsHistoryTable.reloadData()
                updateRecentCommandsButton()
            } else {
                commandsHistoryTable.deleteRows(at: [indexPath], with: .automatic)
                updateCommandsHistoryLayout()
            }
        }
    }
    
    @IBAction func dismissCommandsHistory(_ sender: Any) {
        let restoreFocus = restoreFocusAfterHistory
        showCommandsHistory(show: false)
        if restoreFocus && gcodeField.isEnabled {
            isRestoringCommandFocus = true
            gcodeField.becomeFirstResponder()
            isRestoringCommandFocus = false
        }
    }

    @objc private func recentCommandsTapped() {
        guard !recentCommandsButton.isHidden, gcodeField.isEnabled else { return }
        guard commandsHistoryView.isHidden else {
            dismissCommandsHistory(self)
            return
        }
        let wasEditing = gcodeField.isFirstResponder
        if wasEditing, !gcodeField.resignFirstResponder() { return }
        restoreFocusAfterHistory = wasEditing
        openCommandsHistory()
    }

    private func openCommandsHistory() {
        guard !octoprintClient.terminal.commandsHistory.isEmpty else { return }
        showCommandsHistory(show: true)
        commandsHistoryTable.reloadData()
        updateCommandsHistoryLayout()
    }
    
    fileprivate func showCommandsHistory(show: Bool) {
        commandsHistoryTable.isHidden = !show
        dismissHistoryButton.isHidden = !show
        commandsHistoryView.isHidden = !show
        historyKeyboardBottomConstraint?.isActive = show
        historyTabBarConstraint?.isActive = show
        if show {
            view.bringSubviewToFront(commandsHistoryView)
            view.setNeedsLayout()
        } else {
            restoreFocusAfterHistory = false
        }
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
        if !gcodeField.isEnabled {
            showCommandsHistory(show: false)
        }
        updateRecentCommandsButton()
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
        updateCommandsHistorySurfaceChrome()
        commandsHistoryTitleLabel.textColor = textColor
        commandsHistoryBadge.backgroundColor = tintColor.withAlphaComponent(0.13)
        commandsHistoryBadgeIcon.tintColor = tintColor
        commandsHistoryTable.backgroundColor = theme.backgroundColor()
        commandsHistoryTable.separatorColor = theme.separatorColor()
        configureDismissHistoryButton()
        if !commandsHistoryView.isHidden {
            commandsHistoryTable.reloadData()
        }
        popularGCodeButton.tintColor = tintColor
        sendGCodeButton.tintColor = tintColor
        recentCommandsButton.tintColor = tintColor
        
        terminalTextView.backgroundColor = theme.cellBackgroundColor()
        terminalTextView.textColor = textColor
        
        tempFilterButton.tintColor = tintColor
        sdFilterButton.tintColor = tintColor
    }

    private func configureRecentCommandsButton() {
        let image = UIImage(systemName: "clock.arrow.circlepath", withConfiguration: UIImage.SymbolConfiguration(pointSize: 20))
        recentCommandsButton.setImage(image, for: .normal)
        recentCommandsButton.accessibilityLabel = commandsHistoryTitleLabel.text
        recentCommandsButton.accessibilityIdentifier = "TerminalRecentCommands"
        recentCommandsButton.addTarget(self, action: #selector(recentCommandsTapped), for: .touchUpInside)
        recentCommandsButton.isHidden = true
        recentCommandsButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(recentCommandsButton)
        recentCommandsSpacing = recentCommandsButton.leadingAnchor.constraint(equalTo: gcodeField.trailingAnchor, constant: 4)
        NSLayoutConstraint.activate([
            recentCommandsButton.widthAnchor.constraint(equalToConstant: 44),
            recentCommandsButton.heightAnchor.constraint(equalToConstant: 44),
            recentCommandsButton.centerYAnchor.constraint(equalTo: gcodeField.centerYAnchor),
            recentCommandsButton.trailingAnchor.constraint(equalTo: sendGCodeButton.leadingAnchor, constant: -4)
        ])
    }

    private func updateRecentCommandsButton() {
        let show = traitCollection.verticalSizeClass == .compact && gcodeField.isEnabled
            && !octoprintClient.terminal.commandsHistory.isEmpty
        recentCommandsButton.isHidden = !show
        if show {
            commandToSendSpacing.isActive = false
            recentCommandsSpacing.isActive = true
        } else {
            recentCommandsSpacing.isActive = false
            commandToSendSpacing.isActive = true
        }
    }

    private func configureCommandsHistoryCard() {
        dismissHistoryTitle = dismissHistoryButton.title(for: .normal) ?? NSLocalizedString("Dismiss", comment: "")
        dismissHistoryButton.setTitle(nil, for: .normal)

        commandsHistoryView.backgroundColor = .clear
        commandsHistoryView.clipsToBounds = false
        commandsHistoryView.layer.cornerRadius = 14
        commandsHistoryView.layer.cornerCurve = .continuous
        commandsHistoryView.layer.shadowColor = UIColor.black.cgColor
        commandsHistoryView.layer.shadowRadius = 12
        commandsHistoryView.layer.shadowOffset = CGSize(width: 0, height: 6)

        commandsHistoryCardView.translatesAutoresizingMaskIntoConstraints = false
        commandsHistoryCardView.layer.cornerRadius = 14
        commandsHistoryCardView.layer.cornerCurve = .continuous
        commandsHistoryCardView.clipsToBounds = true

        commandsHistoryView.addSubview(commandsHistoryCardView)
        let keyboardBottom = commandsHistoryView.bottomAnchor.constraint(
            lessThanOrEqualTo: view.keyboardLayoutGuide.topAnchor, constant: -8
        )
        historyKeyboardBottomConstraint = keyboardBottom
        NSLayoutConstraint.activate([
            commandsHistoryCardView.leadingAnchor.constraint(equalTo: commandsHistoryView.leadingAnchor),
            commandsHistoryCardView.trailingAnchor.constraint(equalTo: commandsHistoryView.trailingAnchor),
            commandsHistoryCardView.topAnchor.constraint(equalTo: commandsHistoryView.topAnchor),
            commandsHistoryCardView.bottomAnchor.constraint(equalTo: commandsHistoryView.bottomAnchor)
        ])

        commandsHistoryBadge.layer.cornerRadius = 9
        commandsHistoryBadge.layer.cornerCurve = .continuous
        commandsHistoryBadge.isAccessibilityElement = false
        commandsHistoryBadgeIcon.image = UIImage(
            systemName: "clock.arrow.circlepath",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        )
        commandsHistoryBadgeIcon.translatesAutoresizingMaskIntoConstraints = false
        commandsHistoryBadge.addSubview(commandsHistoryBadgeIcon)
        let badgeWidth = commandsHistoryBadge.widthAnchor.constraint(equalToConstant: 32)
        badgeWidth.priority = UILayoutPriority(999)
        NSLayoutConstraint.activate([
            badgeWidth,
            commandsHistoryBadge.heightAnchor.constraint(equalToConstant: 32),
            commandsHistoryBadgeIcon.centerXAnchor.constraint(equalTo: commandsHistoryBadge.centerXAnchor),
            commandsHistoryBadgeIcon.centerYAnchor.constraint(equalTo: commandsHistoryBadge.centerYAnchor)
        ])

        commandsHistoryTitleLabel.text = NSLocalizedString("Recent Commands", comment: "Title of sent GCode commands history card")
        commandsHistoryTitleLabel.font = UIFont.preferredFont(forTextStyle: .headline)
        commandsHistoryTitleLabel.adjustsFontForContentSizeCategory = true
        commandsHistoryTitleLabel.numberOfLines = 0
        commandsHistoryTitleLabel.accessibilityTraits.insert(.header)
        commandsHistoryTitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        commandsHistoryHeader.axis = .horizontal
        commandsHistoryHeader.alignment = .center
        commandsHistoryHeader.spacing = 10
        commandsHistoryHeader.addArrangedSubview(commandsHistoryBadge)
        commandsHistoryHeader.addArrangedSubview(commandsHistoryTitleLabel)

        commandsHistoryTable.alwaysBounceVertical = false
        commandsHistoryTable.contentInsetAdjustmentBehavior = .never
        commandsHistoryTable.sectionHeaderTopPadding = 0
        commandsHistoryTable.sectionHeaderHeight = .leastNormalMagnitude
        commandsHistoryTable.sectionFooterHeight = .leastNormalMagnitude
        commandsHistoryTable.tableFooterView = UIView()
        commandsHistoryTable.rowHeight = UITableView.automaticDimension
        commandsHistoryTable.estimatedRowHeight = 44
        commandsHistoryTable.separatorInset = UIEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)
        commandsHistoryTable.layer.cornerRadius = 12
        commandsHistoryTable.layer.cornerCurve = .continuous
        commandsHistoryTable.clipsToBounds = true
        let tableHeight = commandsHistoryTable.heightAnchor.constraint(equalToConstant: 44)
        tableHeight.priority = .defaultHigh
        tableHeight.isActive = true
        commandsHistoryTableHeightConstraint = tableHeight
        commandsHistoryTable.setContentCompressionResistancePriority(.defaultLow, for: .vertical)

        dismissHistoryButton.backgroundColor = nil
        let dismissMinHeight = dismissHistoryButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        dismissMinHeight.priority = UILayoutPriority(999)
        dismissMinHeight.isActive = true
        let dismissMinWidth = dismissHistoryButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 44)
        dismissMinWidth.priority = UILayoutPriority(999)
        dismissMinWidth.isActive = true

        commandsHistoryStack.axis = .vertical
        commandsHistoryStack.spacing = 10
        commandsHistoryStack.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12)
        commandsHistoryStack.isLayoutMarginsRelativeArrangement = true
        commandsHistoryStack.translatesAutoresizingMaskIntoConstraints = false
        commandsHistoryStack.addArrangedSubview(commandsHistoryHeader)
        commandsHistoryStack.addArrangedSubview(commandsHistoryTable)
        commandsHistoryStack.addArrangedSubview(dismissHistoryButton)

        commandsHistoryCardView.addSubview(commandsHistoryStack)
        NSLayoutConstraint.activate([
            commandsHistoryStack.leadingAnchor.constraint(equalTo: commandsHistoryCardView.leadingAnchor),
            commandsHistoryStack.trailingAnchor.constraint(equalTo: commandsHistoryCardView.trailingAnchor),
            commandsHistoryStack.topAnchor.constraint(equalTo: commandsHistoryCardView.topAnchor),
            commandsHistoryStack.bottomAnchor.constraint(equalTo: commandsHistoryCardView.bottomAnchor)
        ])

        configureDismissHistoryButton()
        updateCommandsHistorySurfaceChrome()
        let theme = Theme.currentTheme()
        commandsHistoryTitleLabel.textColor = theme.primaryContentColor()
        commandsHistoryBadge.backgroundColor = theme.tintColor().withAlphaComponent(0.13)
        commandsHistoryBadgeIcon.tintColor = theme.tintColor()
        commandsHistoryTable.backgroundColor = theme.backgroundColor()
        commandsHistoryTable.separatorColor = theme.separatorColor()
    }

    private func historyRowFont() -> UIFont {
        UIFontMetrics(forTextStyle: .body).scaledFont(
            for: .monospacedSystemFont(ofSize: 15, weight: .regular),
            compatibleWith: traitCollection
        )
    }

    private func configureDismissHistoryButton() {
        let theme = Theme.currentTheme()
        var configuration = UIButton.Configuration.tinted()
        if isCompactHistoryLayout {
            configuration.image = UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 20, weight: .semibold))
        } else {
            configuration.title = dismissHistoryTitle
        }
        dismissHistoryButton.accessibilityLabel = dismissHistoryTitle
        commandsHistoryBadge.isHidden = isCompactHistoryLayout
        configuration.baseForegroundColor = theme.primaryContentColor()
        configuration.baseBackgroundColor = theme.tintColor()
        configuration.cornerStyle = .large
        configuration.titleLineBreakMode = .byWordWrapping
        let font = UIFont.preferredFont(forTextStyle: .headline, compatibleWith: traitCollection)
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = font
            return attributes
        }
        dismissHistoryButton.configuration = configuration
        dismissHistoryButton.titleLabel?.adjustsFontForContentSizeCategory = true
    }

    private func updateCommandsHistorySurfaceChrome() {
        let theme = Theme.currentTheme()
        commandsHistoryCardView.backgroundColor = theme.cellBackgroundColor()
        commandsHistoryCardView.layer.borderColor = theme.separatorColor().cgColor
        commandsHistoryCardView.layer.borderWidth = 1 / max(traitCollection.displayScale, 1)
        let isDark: Bool
        switch theme {
        case .Dark, .Orange:
            isDark = true
        case .Light, .OctoPrint:
            isDark = false
        case .System:
            isDark = traitCollection.userInterfaceStyle == .dark
        }
        commandsHistoryView.layer.shadowOpacity = isDark ? 0.36 : 0.14
    }

    private func updateCommandsHistoryLayout() {
        let count = octoprintClient.terminal.commandsHistory.count
        guard count > 0 else { return }

        let keyboardTop = view.keyboardLayoutGuide.layoutFrame.minY
        let safeArea = view.safeAreaLayoutGuide.layoutFrame
        var bottomLimit = min(keyboardTop, safeArea.maxY)
        if #available(iOS 26.0, *), let tabs = tabBarController, historyTabBarConstraint?.isActive == true {
            bottomLimit = min(bottomLimit, view.convert(tabs.contentLayoutGuide.layoutFrame, from: tabs.view).maxY)
        }
        let availableHeight = bottomLimit - gcodeField.frame.maxY - 14
        if availableHeight > 0 {
            let needsCompactHeader = traitCollection.verticalSizeClass == .compact && traitCollection.preferredContentSizeCategory.isAccessibilityCategory
            setCompactCommandsHistoryLayout(needsCompactHeader || availableHeight < 176)
        }

        let estimatedRowHeight = max(44, ceil(historyRowFont().lineHeight) + 26)
        let measuredContentHeight = commandsHistoryTable.contentSize.height
        let rowsHeight = measuredContentHeight > 1 ? ceil(measuredContentHeight) : CGFloat(count) * estimatedRowHeight
        let maxPreferredTableHeight = max(220, estimatedRowHeight * 4)
        let targetHeight = min(rowsHeight, maxPreferredTableHeight)
        if let heightConstraint = commandsHistoryTableHeightConstraint,
           abs(heightConstraint.constant - targetHeight) > 0.5 {
            heightConstraint.constant = targetHeight
            view.setNeedsLayout()
        }
    }

    private func setCompactCommandsHistoryLayout(_ compact: Bool) {
        guard compact != isCompactHistoryLayout else { return }
        isCompactHistoryLayout = compact
        let dismiss: UIButton = dismissHistoryButton
        dismiss.removeFromSuperview()
        if compact {
            dismiss.setContentHuggingPriority(.required, for: .horizontal)
            dismiss.setContentCompressionResistancePriority(.required, for: .horizontal)
            commandsHistoryHeader.addArrangedSubview(dismiss)
            commandsHistoryStack.spacing = 6
            commandsHistoryStack.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12)
        } else {
            dismiss.setContentHuggingPriority(.defaultLow, for: .horizontal)
            dismiss.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
            commandsHistoryStack.addArrangedSubview(dismiss)
            commandsHistoryStack.spacing = 10
            commandsHistoryStack.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12)
        }
        configureDismissHistoryButton()
    }
    
    fileprivate func showAlert(_ title: String, message: String) {
        UIUtils.showAlert(presenter: self, title: title, message: message, done: nil)
    }
}
