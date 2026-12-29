import UIKit
import CoreData
import Starscream

class PanelViewController: UIViewController, UIPopoverPresentationControllerDelegate, OctoPrintClientDelegate, OctoPrintSettingsDelegate, AppConfigurationDelegate, CameraViewDelegate, DefaultPrinterManagerDelegate, SubpanelsVCDelegate {
    
    private static let CONNECT_CONFIRMATION = "PANEL_CONNECT_CONFIRMATION"
    private static let REMINDERS_SHOWN = "PANEL_REMINDERS_SHOWN_3_2"  // Key that stores if we should show reminders about important new things to users. Key might change per version
    private static let TOOLTIP_SWIPE_PRINTERS = "PANEL_TOOLTIP_SWIPE_PRINTERS"

    lazy var printerManager: PrinterManager = { return (UIApplication.shared.delegate as! AppDelegate).printerManager! }()
    lazy var octoprintClient: OctoPrintClient = { return (UIApplication.shared.delegate as! AppDelegate).octoprintClient }()
    lazy var appConfiguration: AppConfiguration = { return (UIApplication.shared.delegate as! AppDelegate).appConfiguration }()
    lazy var defaultPrinterManager: DefaultPrinterManager = { return (UIApplication.shared.delegate as! AppDelegate).defaultPrinterManager }()
    lazy var pluginUpdatesManager: PluginUpdatesManager = { return (UIApplication.shared.delegate as! AppDelegate).pluginUpdatesManager }()

    var printerConnected: Bool?
    private var listeningToOctoPrintEvents = false
    private var coreDataAppearanceDeferred = false
    private var coreDataAppearanceSetupActive = false
    private var coreDataDidAppearDeferred = false
    private var skipNextAppearanceConnectForPrinterID: NSManagedObjectID?
    private var printerIDBeforeDashboard: NSManagedObjectID?
    private var updateChecksInProgress: Set<NSManagedObjectID> = []
    private var dashboardSuppressedUpdateChecks: Set<NSManagedObjectID> = []
    private var pendingPluginUpdates: [NSManagedObjectID: [PluginUpdatesManager.UpdateAvailable]] = [:]
    private var presentedUpdatePrinterID: NSManagedObjectID?
    private var panelHasAppeared = false
    private var updatePresentationRetryScheduled = false

    @IBOutlet weak var printerSelectButton: UIBarButtonItem!
    @IBOutlet weak var connectButton: UIBarButtonItem!
    @IBOutlet weak var cameraGridButton: UIButton!
    
    @IBOutlet weak var notRefreshingButton: UIButton!
    var notRefreshingReason: String?
    
    var camerasViewController: CamerasViewController?
    var subpanelsViewController: SubpanelsViewController?
    @IBOutlet weak var subpanelsView: UIView!
    private var subpanelsTabBarConstraint: NSLayoutConstraint?
    
    var screenHeight: CGFloat!
    var imageAspectRatio16_9: Bool = false
    var transitioningNewPage: Bool = false
    var camera4_3HeightConstraintPortrait: CGFloat! = 313
    var camera4_3HeightConstraintLandscape: CGFloat! = 330
    var camera16_9HeightConstraintPortrait: CGFloat! = 313
    var cameral16_9HeightConstraintLandscape: CGFloat! = 330

    var uiOrientationBeforeFullScreen: UIInterfaceOrientation?
    @IBOutlet weak var cameraHeightConstraint: NSLayoutConstraint!
    @IBOutlet weak var cameraToSubpanelConstraint: NSLayoutConstraint!
    @IBOutlet weak var cameraToBottomConstraint: NSLayoutConstraint!
    
    /// List of plugin updates that are available. Variable will have value only after we did the check
    var updatesAvailable: Array<PluginUpdatesManager.UpdateAvailable>?
    
    // Gestures to switch between printers
    var swipeLeftGestureRecognizer : UISwipeGestureRecognizer!
    var swipeRightGestureRecognizer : UISwipeGestureRecognizer!
    var swipeDownGestureRecognizer : UISwipeGestureRecognizer!
    var tapGestureRecognizer : UITapGestureRecognizer!
    
    /// Remember if screen turns off when app is idle. This is used when coming back from full screen camera
    var previousIdleTimer = UIApplication.shared.isIdleTimerDisabled

    override func viewDidLoad() {
        super.viewDidLoad()

        // Keep track of children controllers
        trackChildrenControllers()

        UIUtils.reserveCameraControlsHeight(subpanelsView, in: view)
        
        // Add a gesture recognizer to camera view so we can handle taps
        camerasViewController?.embeddedCameraTappedCallback = {(CameraEmbeddedViewController) in
            self.handleEmbeddedCameraTap()
        }
        
        // Listen to event when first image gets loaded so we can adjust UI based on aspect ratio of image
        camerasViewController?.embeddedCameraDelegate = self
        
        // Indicate that we want to instruct users that gestures can be used to manipulate image
        // Messages will not be visible after user used these features
        camerasViewController?.infoGesturesAvailable = true
        
        // Only offer PIP (if supported by device) from main panel window
        camerasViewController?.offerPIP = true
        
        // Allow user to control volume (for HLS only)
        camerasViewController?.muteAvailable = true
        
        // Listen to event when user swiped and changed active subpanel
        subpanelsViewController?.subpanelsVCDelegate = self

        // Listen to events when app goes to background and comes back from background
        NotificationCenter.default.addObserver(self, selector: #selector(appDidEnterBackground), name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(appWillEnterForeground), name: UIApplication.willEnterForegroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(presentPendingPluginUpdates), name: UIApplication.didBecomeActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(coreDataDidBecomeReady), name: AppDelegate.coreDataReadyNotification, object: nil)
        
        // Calculate constraint for subpanel
        calculateCameraHeightConstraints()
        
        
        // Use aspect fit so image keeps aspect ratio
        notRefreshingButton.imageView?.contentMode = .scaleAspectFit
        let alertSymbol = UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        notRefreshingButton.setImage(UIImage(systemName: "exclamationmark.triangle.fill", withConfiguration: alertSymbol), for: .normal)
        notRefreshingButton.tintColor = .systemRed

        let gridSymbol = UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        cameraGridButton.setImage(UIImage(systemName: "square.grid.2x2", withConfiguration: gridSymbol), for: .normal)
        cameraGridButton.tintColor = .white
        cameraGridButton.backgroundColor = UIColor.black.withAlphaComponent(0.45)
        cameraGridButton.layer.cornerRadius = 12
        cameraGridButton.clipsToBounds = true
        cameraGridButton.isHidden = true
        cameraGridButton.accessibilityLabel = NSLocalizedString("Cameras", comment: "Button to open printers camera dashboard")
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

    @objc private func coreDataDidBecomeReady() {
        guard coreDataAppearanceDeferred else {
            return
        }
        coreDataAppearanceDeferred = false
        configureForCoreDataReadyAppearance()
        if coreDataDidAppearDeferred {
            coreDataDidAppearDeferred = false
            configureForCoreDataReadyDidAppear()
        }
    }

    private func configureForCoreDataReadyAppearance() {
        if !coreDataAppearanceSetupActive {
            if !listeningToOctoPrintEvents {
                octoprintClient.add(octoPrintClientDelegate: self)
                listeningToOctoPrintEvents = true
            }
            // Listen to changes to OctoPrint Settings in case the camera orientation has changed
            octoprintClient.add(octoPrintSettingsDelegate: self)
            // Listen to changes when app is locked or unlocked
            appConfiguration.delegates.append(self)
            // Listen to changes to default printer
            defaultPrinterManager.delegates.append(self)
            // Add gestures to capture swipes and taps on navigation bar
            addNavBarGestures()
            coreDataAppearanceSetupActive = true
        }

        // Set background color to the view
        let theme = Theme.currentTheme()
        view.backgroundColor = theme.backgroundColor()

        let skipConnectID = skipNextAppearanceConnectForPrinterID
        skipNextAppearanceConnectForPrinterID = nil
        let shouldConnect = skipConnectID == nil || printerManager.getDefaultPrinter()?.objectID != skipConnectID

        // Show default printer
        showDefaultPrinter(connect: shouldConnect)
        // Configure UI based on app locked state
        configureBasedOnAppLockedState()
        // Enable or disable printer select button depending on number of printers configured
        printerSelectButton.isEnabled = printerManager.getPrinters().count > 1
    }
    
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        panelHasAppeared = false
        coreDataAppearanceDeferred = false
        coreDataDidAppearDeferred = false
        guard (UIApplication.shared.delegate as! AppDelegate).isCoreDataReady else {
            return
        }
        guard coreDataAppearanceSetupActive else {
            return
        }
        // Stop listening to changes to OctoPrint Settings
        octoprintClient.remove(octoPrintSettingsDelegate: self)
        // Stop listening to changes when app is locked or unlocked
        appConfiguration.remove(appConfigurationDelegate: self)
        // Stop listening to changes to default printer
        defaultPrinterManager.remove(defaultPrinterManagerDelegate: self)
        // Remove gestures that capture swipes and taps on navigation bar
        removeNavBarGestures()
        coreDataAppearanceSetupActive = false
    }
    
    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        if #available(iOS 26.0, *), let tabs = tabBarController,
           subpanelsTabBarConstraint?.isActive != true, view.isDescendant(of: tabs.view) {
            let constraint = subpanelsView.bottomAnchor.constraint(
                lessThanOrEqualTo: tabs.contentLayoutGuide.bottomAnchor, constant: -5
            )
            constraint.isActive = true
            subpanelsTabBarConstraint = constraint
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        panelHasAppeared = true
        guard (UIApplication.shared.delegate as! AppDelegate).isCoreDataReady else {
            coreDataDidAppearDeferred = true
            return
        }
        configureForCoreDataReadyDidAppear()
    }

    private func configureForCoreDataReadyDidAppear() {
        if let previousPrinterID = printerIDBeforeDashboard {
            printerIDBeforeDashboard = nil
            if let printer = printerManager.getDefaultPrinter(), printer.objectID != previousPrinterID {
                checkUpdatesFor(printer)
            }
        }

        // Only display reminders and tooltips if at least a printer was configured
        if printerManager.getDefaultPrinter() != nil {
            if !UserDefaults.standard.bool(forKey: PanelViewController.REMINDERS_SHOWN) {
                self.performSegue(withIdentifier: "show_reminders", sender: self)
            } else if printerManager.getPrinters().count > 1 {
                presentToolTip(tooltipKey: PanelViewController.TOOLTIP_SWIPE_PRINTERS, segueIdentifier: "swipe_printers_tooltip")
            }
            checkDisplayPrintStatusOverCamera()
        }
        presentPendingPluginUpdates()
    }
    
    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        // Dispose of any resources that can be recreated.
    }
    
    // MARK: - Connect / Disconnect

    @IBAction func toggleConnection(_ sender: Any) {
        if printerConnected == nil {
            // Do nothing if we do not know the connection status of the printer
            return
        }
        if printerConnected! {
            // Define connect logic that will be reused in 2 places. Variable to prevent copy/paste
            let disconnect = {
                self.octoprintClient.disconnectFromPrinter { (requested: Bool, error: Error?, response: HTTPURLResponse) in
                    if requested {
                        self.subpanelsViewController?.printerSelectedChanged()
                    } else {
                        self.handleConnectionError(error: error, response: response)
                    }
                }
            }
            if appConfiguration.confirmationOnDisconnect() {
                // Prompt for confirmation that we want to disconnect from printer
                showConfirm(message: NSLocalizedString("Confirm disconnect", comment: ""), yes: { (UIAlertAction) -> Void in
                    disconnect()
                }, no: { (UIAlertAction) -> Void in
                    // Do nothing
                })
            } else {
                // Disconnect with no prompt to user
                disconnect()
            }
        } else {
            // Define connect logic that will be reused in 2 places. Variable to prevent copy/paste
            let connect = {
                self.octoprintClient.connectToPrinter { (requested: Bool, error: Error?, response: HTTPURLResponse) in
                    if requested {
                        self.subpanelsViewController?.printerSelectedChanged()
                    } else {
                        self.handleConnectionError(error: error, response: response)
                    }
                }
            }
            let defaults = UserDefaults.standard
            if defaults.bool(forKey: PanelViewController.CONNECT_CONFIRMATION) && !appConfiguration.confirmationOnConnect() {
                // Confirmation was accepted and user does not want to be prompted each time so just connect
                connect()
            } else {
                // Prompt for confirmation so users know that if printing then print will be lost
                showConfirm(message: NSLocalizedString("Confirm connect", comment: ""), yes: { (UIAlertAction) -> Void in
                    // Mark that user accepted. Prompt will not appear again if user does not want a prompt each time (this is default case)
                    defaults.set(true, forKey: PanelViewController.CONNECT_CONFIRMATION)
                    // Connect now
                    connect()
                }, no: { (UIAlertAction) -> Void in
                    // Do nothing
                })
            }
        }
    }
    
    // MARK: - Default printer operations
    
    func changeDefaultPrinter(printer: Printer) {
        // Update printer to be the new selected one (i.e. new default) and connect once.
        // When this controller is active, DefaultPrinterManagerDelegate.defaultPrinterChanged()
        // refreshes the UI; when inactive (e.g., selecting from Dashboard before popping back),
        // skip the redundant connect on the immediate viewWillAppear while the handshake is pending.
        defaultPrinterManager.changeToDefaultPrinter(printer: printer, updateWatch: true, connect: true)
        if !coreDataAppearanceSetupActive {
            skipNextAppearanceConnectForPrinterID = printer.objectID
            refreshNewSelectedPrinter(connect: false)
        }
    }
    
    // MARK: - Navigation
    
    // In a storyboard-based application, you will often want to do a little preparation before navigation
    override func prepare(for segue: UIStoryboardSegue, sender: Any?) {
        if segue.identifier == "select_camera_popover", let controller = segue.destination as? SelectDefaultPrinterViewController {
            controller.popoverPresentationController!.delegate = self
            controller.panelViewController = self
            if let bar = navigationController?.navigationBar {
                bar.layoutIfNeeded()
                controller.popoverPresentationController?.sourceView = bar
                controller.popoverPresentationController?.sourceRect = printerSelectPopoverAnchorRect(in: bar)
            }
            controller.prepareToPresent(from: self)
        } else if segue.identifier == "printers_dashboard", let controller = segue.destination as? PrintersDashboardViewController {
            if (UIApplication.shared.delegate as! AppDelegate).isCoreDataReady {
                printerIDBeforeDashboard = printerManager.getDefaultPrinter()?.objectID
                if let printerID = printerIDBeforeDashboard {
                    pendingPluginUpdates.removeValue(forKey: printerID)
                    if updateChecksInProgress.contains(printerID) {
                        dashboardSuppressedUpdateChecks.insert(printerID)
                    }
                }
            }
            controller.printerManager = printerManager
            controller.appConfiguration = appConfiguration
            controller.panelViewController = self
        } else if segue.identifier == "connection_error_details", let controller = segue.destination as? NotRefreshingReasonViewController {
            controller.reason = notRefreshingReason ?? NSLocalizedString("Unknown", comment: "")
            controller.popoverPresentationController?.delegate = self
            controller.popoverPresentationController?.sourceRect = CGRect(
                x: notRefreshingButton.bounds.midX, y: notRefreshingButton.bounds.minY, width: 1, height: 1
            )
            controller.prepareToPresent(from: self)
        } else if segue.identifier == "show_reminders", let controller = segue.destination as? RemindersViewController {
            controller.popoverPresentationController?.delegate = self
            controller.popoverPresentationController?.sourceView = view
            controller.popoverPresentationController?.sourceRect = reminderAnchorRect
            controller.prepareToPresent(from: self)
        } else if segue.identifier == "updates_available", let controller = segue.destination as? PluginUpdatesViewController {
            controller.availableUpdates = updatesAvailable
            controller.printerID = presentedUpdatePrinterID
            controller.printerManager = printerManager
            controller.pluginUpdatesManager = pluginUpdatesManager
            controller.popoverPresentationController?.delegate = self
            if let bar = navigationController?.navigationBar {
                controller.popoverPresentationController?.sourceView = bar
                controller.popoverPresentationController?.sourceRect = titleAnchorRect(in: bar)
            }
            controller.prepareToPresent(from: self)
        } else if segue.identifier == "swipe_printers_tooltip", let controller = segue.destination as? PanelTipViewController {
            controller.popoverPresentationController?.delegate = self
            controller.symbol = "arrow.left.arrow.right"
            if let navigationBar = navigationController?.navigationBar {
                controller.popoverPresentationController?.sourceView = navigationBar
                controller.popoverPresentationController?.sourceRect = titleAnchorRect(in: navigationBar)
            }
            controller.prepareToPresent(from: self)
        }
    }
    
    // MARK: - Unwind operations

    @IBAction func selectedPrinterFromFullScreen(unwindSegue: UIStoryboardSegue) {
        guard let controller = unwindSegue.source as? PrinterFullScreenCameraViewController,
              let printerURL = controller.printerURL,
              let idURL = URL(string: printerURL),
              let printer = printerManager.getPrinterByObjectURL(url: idURL) else {
            return
        }
        changeDefaultPrinter(printer: printer)
    }

    @IBAction func backFromSetTemperature(_ sender: UIStoryboardSegue) {
        let generator = UINotificationFeedbackGenerator()
        generator.prepare()
        if let controller = sender.source as? SetTargetTempViewController, let text = controller.targetTempField.text, let newTarget: Int = Int(text) {
            switch controller.targetTempScope! {
            case SetTargetTempViewController.TargetScope.bed:
                octoprintClient.bedTargetTemperature(newTarget: newTarget) { (requested: Bool, error: Error?, response: HTTPURLResponse) in
                    if requested {
                        DispatchQueue.main.async {
                            generator.notificationOccurred(.success)
                        }
                    } else {
                        DispatchQueue.main.async {
                            generator.notificationOccurred(.error)
                        }
                        NSLog("Failed to request setting bed's temperature. Response: \(response)")
                    }
                }
                // Donate intent so user can create convenient Siri shortcuts
                if let printer = printerManager.getPrinterByName(name: self.navigationItem.title ?? "_") {
                    IntentsDonations.donateBedTemp(printer: printer, temperature: newTarget)
                }
            case SetTargetTempViewController.TargetScope.tool0:
                octoprintClient.toolTargetTemperature(toolNumber: 0, newTarget: newTarget) { (requested: Bool, error: Error?, response: HTTPURLResponse) in
                    if requested {
                        DispatchQueue.main.async {
                            generator.notificationOccurred(.success)
                        }
                    } else {
                        DispatchQueue.main.async {
                            generator.notificationOccurred(.error)
                        }
                        NSLog("Failed to request setting tool0's temperature. Response: \(response)")
                    }
                }
                // Donate intent so user can create convenient Siri shortcuts
                if let printer = printerManager.getPrinterByName(name: self.navigationItem.title ?? "_") {
                    IntentsDonations.donateToolTemp(printer: printer, tool: 0, temperature: newTarget)
                }
            case SetTargetTempViewController.TargetScope.tool1:
                octoprintClient.toolTargetTemperature(toolNumber: 1, newTarget: newTarget) { (requested: Bool, error: Error?, response: HTTPURLResponse) in
                    if requested {
                        DispatchQueue.main.async {
                            generator.notificationOccurred(.success)
                        }
                    } else {
                        DispatchQueue.main.async {
                            generator.notificationOccurred(.error)
                        }
                        NSLog("Failed to request setting tool1's temperature. Response: \(response)")
                    }
                }
                // Donate intent so user can create convenient Siri shortcuts
                if let printer = printerManager.getPrinterByName(name: self.navigationItem.title ?? "_") {
                    IntentsDonations.donateToolTemp(printer: printer, tool: 1, temperature: newTarget)
                }
            case SetTargetTempViewController.TargetScope.tool2:
                octoprintClient.toolTargetTemperature(toolNumber: 2, newTarget: newTarget) { (requested: Bool, error: Error?, response: HTTPURLResponse) in
                    if requested {
                        DispatchQueue.main.async {
                            generator.notificationOccurred(.success)
                        }
                    } else {
                        DispatchQueue.main.async {
                            generator.notificationOccurred(.error)
                        }
                        NSLog("Failed to request setting tool2's temperature. Response: \(response)")
                    }
                }
                // Donate intent so user can create convenient Siri shortcuts
                if let printer = printerManager.getPrinterByName(name: self.navigationItem.title ?? "_") {
                    IntentsDonations.donateToolTemp(printer: printer, tool: 2, temperature: newTarget)
                }
            case SetTargetTempViewController.TargetScope.tool3:
                octoprintClient.toolTargetTemperature(toolNumber: 3, newTarget: newTarget) { (requested: Bool, error: Error?, response: HTTPURLResponse) in
                    if requested {
                        DispatchQueue.main.async {
                            generator.notificationOccurred(.success)
                        }
                    } else {
                        DispatchQueue.main.async {
                            generator.notificationOccurred(.error)
                        }
                        NSLog("Failed to request setting tool3's temperature. Response: \(response)")
                    }
                }
                // Donate intent so user can create convenient Siri shortcuts
                if let printer = printerManager.getPrinterByName(name: self.navigationItem.title ?? "_") {
                    IntentsDonations.donateToolTemp(printer: printer, tool: 3, temperature: newTarget)
                }
            case SetTargetTempViewController.TargetScope.tool4:
                octoprintClient.toolTargetTemperature(toolNumber: 4, newTarget: newTarget) { (requested: Bool, error: Error?, response: HTTPURLResponse) in
                    if requested {
                        DispatchQueue.main.async {
                            generator.notificationOccurred(.success)
                        }
                    } else {
                        DispatchQueue.main.async {
                            generator.notificationOccurred(.error)
                        }
                        NSLog("Failed to request setting tool4's temperature. Response: \(response)")
                    }
                }
                // Donate intent so user can create convenient Siri shortcuts
                if let printer = printerManager.getPrinterByName(name: self.navigationItem.title ?? "_") {
                    IntentsDonations.donateToolTemp(printer: printer, tool: 4, temperature: newTarget)
                }
            case SetTargetTempViewController.TargetScope.chamber:
                octoprintClient.chamberTargetTemperature(newTarget: newTarget) { (requested: Bool, error: Error?, response: HTTPURLResponse) in
                    if requested {
                        DispatchQueue.main.async {
                            generator.notificationOccurred(.success)
                        }
                    } else {
                        DispatchQueue.main.async {
                            generator.notificationOccurred(.error)
                        }
                        NSLog("Failed to request setting chamber's temperature. Response: \(response)")
                    }
                }
                // Donate intent so user can create convenient Siri shortcuts
                if let printer = printerManager.getPrinterByName(name: self.navigationItem.title ?? "_") {
                    IntentsDonations.donateChamberTemp(printer: printer, temperature: newTarget)
                }
            }
        }
    }

    @IBAction func backFromShowReminders(_ sender: UIStoryboardSegue) {
        markRemindersShown()
    }

    private func markRemindersShown() {
        UserDefaults.standard.set(true, forKey: PanelViewController.REMINDERS_SHOWN)
    }

    // MARK: - UIPopoverPresentationControllerDelegate
    
    func adaptivePresentationStyle(for controller: UIPresentationController) -> UIModalPresentationStyle {
        return UIModalPresentationStyle.none
    }

    // We need to add this so it works on iPhone plus in landscape mode
    func adaptivePresentationStyle(for controller: UIPresentationController, traitCollection: UITraitCollection) -> UIModalPresentationStyle {
        return UIModalPresentationStyle.none
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        if presentationController.presentedViewController is RemindersViewController {
            markRemindersShown()
        }
    }

    func popoverPresentationController(_ popoverPresentationController: UIPopoverPresentationController,
                                       willRepositionPopoverTo rect: UnsafeMutablePointer<CGRect>,
                                       in view: AutoreleasingUnsafeMutablePointer<UIView>) {
        let presented = popoverPresentationController.presentedViewController
        if presented is RemindersViewController {
            view.pointee = self.view
            rect.pointee = reminderAnchorRect
            return
        }
        guard let bar = navigationController?.navigationBar else { return }
        bar.layoutIfNeeded()
        if presented is SelectDefaultPrinterViewController {
            view.pointee = bar
            rect.pointee = printerSelectPopoverAnchorRect(in: bar)
        } else if presented is PluginUpdatesViewController || presented is PanelTipViewController {
            view.pointee = bar
            rect.pointee = titleAnchorRect(in: bar)
        }
    }

    private var reminderAnchorRect: CGRect {
        CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 0, height: 0)
    }

    private func titleAnchorRect(in bar: UINavigationBar) -> CGRect {
        CGRect(x: bar.bounds.midX, y: bar.bounds.maxY - 1, width: 1, height: 1)
    }

    func printerSelectPopoverAnchorRect(in bar: UINavigationBar) -> CGRect {
        let title = printerSelectButton?.title
        if let title, !title.isEmpty, let buttonFrame = findBarButtonFrame(titled: title, in: bar, withinControl: false, relativeTo: bar) {
            return CGRect(x: buttonFrame.midX, y: bar.bounds.maxY - 1, width: 1, height: 1)
        }
        let safeFrame = bar.safeAreaLayoutGuide.layoutFrame.width > 1 ? bar.safeAreaLayoutGuide.layoutFrame : bar.bounds
        let titleWidth = ((title ?? "") as NSString).size(
            withAttributes: [.font: UIFont.preferredFont(forTextStyle: .body, compatibleWith: bar.traitCollection)]
        ).width
        let offset = 16 + max(22, titleWidth / 2)
        let isRTL = bar.effectiveUserInterfaceLayoutDirection == .rightToLeft
        let anchorX = isRTL ? safeFrame.maxX - offset : safeFrame.minX + offset
        return CGRect(x: anchorX, y: bar.bounds.maxY - 1, width: 1, height: 1)
    }

    private func findBarButtonFrame(titled title: String, in view: UIView, withinControl: Bool, relativeTo bar: UINavigationBar) -> CGRect? {
        for subview in view.subviews where !subview.isHidden && subview.alpha > 0.01 && subview.bounds.width > 0 && subview.bounds.height > 0 {
            let isControl = withinControl || (subview is UIControl)
            if let button = subview as? UIButton,
               button.currentTitle == title || button.title(for: .normal) == title || button.configuration?.title == title {
                return button.convert(button.bounds, to: bar)
            }
            if isControl, let label = subview as? UILabel, label.text == title {
                return label.convert(label.bounds, to: bar)
            }
            if let nested = findBarButtonFrame(titled: title, in: subview, withinControl: isControl, relativeTo: bar) {
                return nested
            }
        }
        return nil
    }
    
    // MARK: - OctoPrintClientDelegate
    
    func printerStateUpdated(event: CurrentStateEvent) {
        UIUtils.runOnMain {
            if let closed = event.closedOrError {
                self.updateConnectButton(printerConnected: !closed, assumption: false)
            }
            self.camerasViewController?.currentStateUpdated(event: event)
            self.subpanelsViewController?.currentStateUpdated(event: event)
        }
    }

    func websocketConnected() {
        DispatchQueue.main.async {
            self.notRefreshingReason = nil
            self.notRefreshingButton.isHidden = true
        }
    }

    func websocketConnectionFailed(error: Error) {
        DispatchQueue.main.async {
            self.notRefreshingReason = self.obtainConnectionErrorReason(error: error)
            self.notRefreshingButton.isHidden = false
            
            // Handle special case for Passive Auth Error when using Global API Keys that are being deprecated
            let nsError = error as NSError
            if nsError.domain == "PassiveAuthenticationError" {
                if let printer = self.printerManager.getDefaultPrinter(), printer.getPrinterConnectionType() == .apiKey || nsError.code == 500 {
                    let errorMessage = NSLocalizedString("OctoPrint had an error using Global API Key. Remove and add printer again using 'Application Key' as a workaround", comment: "")
                    self.showAlert(NSLocalizedString("Authentication failed", comment: ""), message: errorMessage)
                }
            }
        }
    }
    
    func notificationAboutToConnectToServer() {
        // Assume printer is not connected
        updateConnectButton(printerConnected: false, assumption: true)
        DispatchQueue.main.async {
            // Clear any error message
            self.notRefreshingReason = nil
            self.notRefreshingButton.isHidden = true
        }
    }

    func handleConnectionError(error: Error?, response: HTTPURLResponse) {
        if let nsError = error as NSError?, let url = response.url {
            let newObjectContext = printerManager.safePrivateContext()
            newObjectContext.perform {
                if let printerHostname = self.printerManager.getDefaultPrinter(context: newObjectContext)?.hostname, let printerURL = URL(string: printerHostname) {
                    if printerURL.host != url.host || printerURL.port != url.port {
                        // Do not show connection error alers of other printers. This might happen when quickly switching between printers
                        return
                    }
                }
                if nsError.code == Int(CFNetworkErrors.cfurlErrorTimedOut.rawValue) && url.host == "octopi.local" {
                    self.showAlert(NSLocalizedString("Connection failed", comment: ""), message: NSLocalizedString("Cannot reach 'octopi.local' over mobile network or service is down", comment: ""))
                } else if nsError.code == Int(CFNetworkErrors.cfurlErrorTimedOut.rawValue) {
                    self.showAlert(NSLocalizedString("Connection failed", comment: ""), message: NSLocalizedString("Service is down or incorrect port", comment: ""))
                } else if nsError.code == Int(CFNetworkErrors.cfurlErrorCancelled.rawValue) {
                    // We ask authentication to be cancelled when when creds are bad
                    self.showAlert(NSLocalizedString("Authentication failed", comment: ""), message: NSLocalizedString("Incorrect authentication credentials", comment: ""))
                } else {
                    self.showAlert(NSLocalizedString("Connection failed", comment: ""), message: "\(nsError.localizedDescription)")
                }
            }
        } else if response.statusCode == 403 {
            self.showAlert(NSLocalizedString("Authentication failed", comment: ""), message: NSLocalizedString("Incorrect API Key", comment: ""))
        } else if response.statusCode == 600 {
            self.showAlert(NSLocalizedString("Connection failed", comment: ""), message: NSLocalizedString("Internal OctoEverywhere error", comment: ""))
        } else if response.statusCode == 601 {
            self.showAlert(NSLocalizedString("Connection failed", comment: ""), message: NSLocalizedString("Printer is not connected to OctoEverywhere", comment: ""))
        } else if response.statusCode == 602 {
            self.showAlert(NSLocalizedString("Connection failed", comment: ""), message: NSLocalizedString("OctoEverywhere's connection to OctoPrint timed out", comment: ""))
        } else if response.statusCode == 603 || response.statusCode == 604 {
            self.showAlert(NSLocalizedString("Connection failed", comment: ""), message: NSLocalizedString("Recreate printer in OctoEverywhere and OctoPod", comment: ""))
        } else if response.statusCode == 605 {
            let moreURL = URL(string: "https://octoeverywhere.com/AppPortal/V1/NoSupporterPerks")!
            self.showAlertMore(NSLocalizedString("Connection failed", comment: ""), message: NSLocalizedString("Account is no longer an OctoEverywhere supporter", comment: ""), moreURL: moreURL)
        }
    }
    
    func tempHistoryChanged() {
        UIUtils.runOnMain {
            self.subpanelsViewController?.tempHistoryChanged()
        }
    }
    
    // MARK: - OctoPrintSettingsDelegate
    
    func cameraOrientationChanged(newOrientation: UIImage.Orientation) {
        DispatchQueue.main.async {
            self.updateForCameraOrientation(orientation: newOrientation)
        }
    }
    
    func cameraPathChanged(streamUrl: String) {
        UIUtils.runOnMain {
            self.camerasViewController?.cameraPathChanged(streamUrl: streamUrl)
        }
    }

    func camerasChanged(camerasURLs: Array<String>) {
        UIUtils.runOnMain {
            self.camerasViewController?.camerasChanged(camerasURLs: camerasURLs)
            if self.subpanelsView?.isHidden == false {
                self.cameraGridButton?.isHidden = !self.showCameraGridButton()
            }
        }
    }

    // MARK: - Orientation change

    // React when device orientation changes
    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        guard (UIApplication.shared.delegate as! AppDelegate).isCoreDataReady else {
            return
        }
        if subpanelsView != nil && subpanelsView.isHidden {
            // Fullscreen camera image/overlay stay as-is. Re-query orientation
            // policy so iPad Split View / Stage Manager can drop the landscape lock.
            // Immediate invalidation may still see the old window mode; the
            // completion re-query runs after destination geometry is committed.
            updateFullscreenInterfaceOrientationSupport()
            coordinator.animate(alongsideTransition: nil) { [weak self] _ in
                self?.updateFullscreenInterfaceOrientationSupport()
            }
            return
        }
        if let printer = printerManager.getDefaultPrinter() {
            // An opaque tab bar can shorten the iPhone's portrait content height.
            let isPortrait = traitCollection.userInterfaceIdiom == .phone ? size.height >= size.width : size.height == screenHeight
            updateForCameraOrientation(orientation: UIImage.Orientation(rawValue: Int(printer.cameraOrientation))!, devicePortrait: isPortrait)
            // Hide/show camera grid button based on destination orientation
            if self.cameraGridButton != nil {
                self.cameraGridButton.isHidden = !self.showCameraGridButton(isPortrait: isPortrait)
            }
            coordinator.animate(alongsideTransition: nil) { [weak self] _ in
                guard let self, self.cameraGridButton != nil else { return }
                self.cameraGridButton.isHidden = !self.showCameraGridButton(isPortrait: isPortrait)
            }
            // Add some delay before calculating if we should render temp info
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                self.checkDisplayPrintStatusOverCamera()
            }
        }
    }
    
    // MARK: - AppConfigurationDelegate
    
    func appLockChanged(locked: Bool) {
        DispatchQueue.main.async {
            self.configureBasedOnAppLockedState()
        }
    }
    
    // MARK: - CameraViewDelegate
    
    func imageAspectRatio(cameraIndex: Int, ratio: CGFloat) {
        let newRatio = ratio < 0.60
        if imageAspectRatio16_9 != newRatio {
            imageAspectRatio16_9 = newRatio
            if !transitioningNewPage {
                if let printer = printerManager.getDefaultPrinter() {
                    // Check if we need to update printer to remember aspect ratio of first camera
                    if cameraIndex == 0 && imageAspectRatio16_9 != printer.firstCameraAspectRatio16_9 {
                        DispatchQueue.global().async {
                            let newObjectContext = self.printerManager.safePrivateContext()
                            newObjectContext.performAndWait {
                                let printerToUpdate = newObjectContext.object(with: printer.objectID) as! Printer
                                // Update aspect ratio of first camera
                                printerToUpdate.firstCameraAspectRatio16_9 = self.imageAspectRatio16_9
                                // Persist updated printer
                                self.printerManager.updatePrinter(printerToUpdate, context: newObjectContext)
                            }
                        }
                    }
                    let orientation = UIImage.Orientation(rawValue: Int(printer.cameraOrientation))!
                    // Add a tiny delay so the UI does not go crazy
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                        self.updateForCameraOrientation(orientation: orientation)
                    }
                }
            }
        }
    }
    
    func startTransitionNewPage() {
        transitioningNewPage = true
    }
    
    func finishedTransitionNewPage() {
        transitioningNewPage = false
        if let printer = printerManager.getDefaultPrinter() {
            let orientation = UIImage.Orientation(rawValue: Int(printer.cameraOrientation))!
            // Add a tiny delay so the UI does not go crazy
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                if self.subpanelsView != nil && self.subpanelsView.isHidden {
                    // Do nothing if camera is in full screen
                    return
                }
                self.updateForCameraOrientation(orientation: orientation)
            }
            if subpanelsView != nil && subpanelsView.isHidden {
                camerasViewController?.setFullscreenPresentation(true)
            }
            self.checkDisplayPrintStatusOverCamera()
        }
    }
    
    // MARK: - SubpanelsVCDelegate
    
    func finishedTransitionSubpanel(index: Int) {
        checkDisplayPrintStatusOverCamera()
    }
    
    func toolLabelVisibilityChanged() {
        checkDisplayPrintStatusOverCamera()
    }
    
    // MARK: - DefaultPrinterManagerDelegate
    
    func defaultPrinterChanged() {
        self.refreshNewSelectedPrinter(connect: false)
    }
    
    // MARK: - Tab selection
    
    func panelTabReselected() {
        guard coreDataAppearanceSetupActive else { return }
        subpanelsViewController?.renderFirstVC()
        checkDisplayPrintStatusOverCamera()
    }
    
    // MARK: - Private - Navigation Bar Gestures

    fileprivate func addNavBarGestures() {
        guard swipeLeftGestureRecognizer == nil else {
            return
        }
        // Add gesture when we swipe from right to left
        swipeLeftGestureRecognizer = UISwipeGestureRecognizer(target: self, action: #selector(navigationBarSwiped(_:)))
        swipeLeftGestureRecognizer.direction = .left
        navigationController?.navigationBar.addGestureRecognizer(swipeLeftGestureRecognizer)
        swipeLeftGestureRecognizer.cancelsTouchesInView = false
        
        // Add gesture when we swipe from left to right
        swipeRightGestureRecognizer = UISwipeGestureRecognizer(target: self, action: #selector(navigationBarSwiped(_:)))
        swipeRightGestureRecognizer.direction = .right
        navigationController?.navigationBar.addGestureRecognizer(swipeRightGestureRecognizer)
        swipeRightGestureRecognizer.cancelsTouchesInView = false
        
        // Add gesture when we swipe down
        swipeDownGestureRecognizer = UISwipeGestureRecognizer(target: self, action: #selector(navigationBarSwipedDown(_:)))
        swipeDownGestureRecognizer.direction = .down
        navigationController?.navigationBar.addGestureRecognizer(swipeDownGestureRecognizer)
        swipeDownGestureRecognizer.cancelsTouchesInView = false

        // Add gesture when we tap on nav bar
        tapGestureRecognizer = UITapGestureRecognizer(target: self, action: #selector(navigationBarTapped(_:)))
        tapGestureRecognizer.numberOfTapsRequired = 1
        tapGestureRecognizer.numberOfTouchesRequired = 1
        navigationController?.navigationBar.addGestureRecognizer(tapGestureRecognizer)
        tapGestureRecognizer.cancelsTouchesInView = false
    }

    fileprivate func removeNavBarGestures() {
        // Remove gesture when we swipe from right to left
        if let swipeLeftGestureRecognizer = swipeLeftGestureRecognizer {
            navigationController?.navigationBar.removeGestureRecognizer(swipeLeftGestureRecognizer)
        }
        
        // Remove gesture when we swipe from left to right
        if let swipeRightGestureRecognizer = swipeRightGestureRecognizer {
            navigationController?.navigationBar.removeGestureRecognizer(swipeRightGestureRecognizer)
        }

        // Remove gesture when we swipe down
        if let swipeDownGestureRecognizer = swipeDownGestureRecognizer {
            navigationController?.navigationBar.removeGestureRecognizer(swipeDownGestureRecognizer)
        }

        // Remove gesture when we tap on nav bar
        if let tapGestureRecognizer = tapGestureRecognizer {
            navigationController?.navigationBar.removeGestureRecognizer(tapGestureRecognizer)
        }
        swipeLeftGestureRecognizer = nil
        swipeRightGestureRecognizer = nil
        swipeDownGestureRecognizer = nil
        tapGestureRecognizer = nil
    }

    @objc fileprivate func navigationBarSwiped(_ gesture: UIGestureRecognizer) {
        // Change default printer
        let direction: DefaultPrinterManager.SwipeDirection = gesture == swipeLeftGestureRecognizer ? .left : .right
        defaultPrinterManager.navigationBarSwiped(direction: direction)
    }
    
    @objc fileprivate func navigationBarSwipedDown(_ gesture: UIGestureRecognizer) {
        if let printer = printerManager.getDefaultPrinter() {
            checkUpdatesFor(printer, ignoreSchedule: true)
        }
    }
    
    @objc fileprivate func navigationBarTapped(_ gesture: UIGestureRecognizer) {
        // Make sure that a button is not tapped.
        let location = gesture.location(in: self.navigationController?.navigationBar)
        let hitView = self.navigationController?.navigationBar.hitTest(location, with: nil)

        guard !(hitView is UIControl) else { return }

        // User clicked on title so open dashboard
        self.performSegue(withIdentifier: "printers_dashboard", sender: self)
    }
    
    // MARK: - Private functions
    
    /// Runs on **main thread**. Enables or disables display of print status overlaid on top of camera view
    fileprivate func checkDisplayPrintStatusOverCamera() {
        if subpanelsView == nil {
            // Do nothing if for whatever reason subpanelsView is nil.
            return
        }
        let printerSubpanelViewController = subpanelsViewController?.currentSubpanelViewController() as? PrinterSubpanelViewController
        camerasViewController?.displayPrintStatus(enabled: subpanelsView.isHidden || printerSubpanelViewController == nil || !printerSubpanelViewController!.tempLabelVisible())
    }
    
    /// Check for plugin updates for specified printer. Printer#pluginsUpdateNextCheck defines when next check is going to happen
    fileprivate func checkUpdatesFor(_ printer: Printer, ignoreSchedule: Bool = false) {
        let printerID = printer.objectID
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in
                guard let self, let selectedPrinter = self.printerManager.getDefaultPrinter(),
                      selectedPrinter.objectID == printerID else { return }
                self.checkUpdatesFor(selectedPrinter, ignoreSchedule: ignoreSchedule)
            }
            return
        }
        // A dashboard return checks only after selecting a different printer and showing its panel.
        guard printerIDBeforeDashboard == nil,
              pendingPluginUpdates[printerID] == nil else { return }
        if ignoreSchedule {
            // An explicit swipe after Back can use a response that is still on its way.
            dashboardSuppressedUpdateChecks.remove(printerID)
        }
        guard updateChecksInProgress.insert(printerID).inserted else { return }
        pluginUpdatesManager.checkUpdatesFor(printer: printer, ignoreSchedule: ignoreSchedule) { [weak self] _, _, updates in
            DispatchQueue.main.async {
                guard let self else { return }
                self.updateChecksInProgress.remove(printerID)
                // A response from before the dashboard opened must not interrupt Back.
                let suppressedByDashboard = self.dashboardSuppressedUpdateChecks.remove(printerID) != nil
                guard !suppressedByDashboard, let updates, !updates.isEmpty else { return }
                self.pendingPluginUpdates[printerID] = updates
                self.presentPendingPluginUpdates()
            }
        }
    }

    @objc private func presentPendingPluginUpdates() {
        guard panelHasAppeared, coreDataAppearanceSetupActive, printerIDBeforeDashboard == nil,
              let window = viewIfLoaded?.window, let navigation = navigationController,
              navigation.navigationBar.window === window, navigation.topViewController === self,
              tabBarController?.selectedViewController === navigation,
              UIApplication.shared.applicationState != .background,
              let printerID = printerManager.getDefaultPrinter()?.objectID,
              let updates = pendingPluginUpdates[printerID] else { return }

        guard presentedViewController == nil, navigation.presentedViewController == nil,
              tabBarController?.presentedViewController == nil,
              window.rootViewController?.presentedViewController == nil else {
            // Popovers can dismiss programmatically without calling a presentation delegate.
            if !updatePresentationRetryScheduled {
                updatePresentationRetryScheduled = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                    self?.updatePresentationRetryScheduled = false
                    self?.presentPendingPluginUpdates()
                }
            }
            return
        }

        pendingPluginUpdates.removeValue(forKey: printerID)
        presentedUpdatePrinterID = printerID
        updatesAvailable = updates
        performSegue(withIdentifier: "updates_available", sender: self)
    }
    
    fileprivate func showDefaultPrinter(connect: Bool = true) {
        let newObjectContext = self.printerManager.safePrivateContext()
        if let printer = printerManager.getDefaultPrinter(context: newObjectContext) {
            var name: String!, color: String?, firstCameraAspectRatio16_9: Bool!, cameraOrientation: Int16!
            newObjectContext.performAndWait {
                name = printer.name
                color = printer.color
                firstCameraAspectRatio16_9 = printer.firstCameraAspectRatio16_9
                cameraOrientation = printer.cameraOrientation
            }
            // Update window title to Camera name
            DispatchQueue.main.async {
                self.navigationItem.title = name
                if let navigationController = self.navigationController as? NavigationController {
                    navigationController.refreshForPrinterColors(color: color)
                }
                // Show camera grid button only if printer has many cameras
                self.cameraGridButton?.isHidden = !self.showCameraGridButton()
            }
            
            // Use last known aspect ratio of first camera of this printer
            // End user will have a better experience with this
            self.imageAspectRatio16_9 = firstCameraAspectRatio16_9
            
            // Update layout depending on camera orientation
            DispatchQueue.main.async { self.updateForCameraOrientation(orientation: UIImage.Orientation(rawValue: Int(cameraOrientation))!) }

            if connect {
                // Ask octoprintClient to connect to OctoPrint server
                octoprintClient.connectToServer(printer: printer)
            }
            
            // Check for plugin updates
            checkUpdatesFor(printer)
        } else {
            DispatchQueue.main.async {
                self.notRefreshingReason = nil
                self.notRefreshingButton.isHidden = true
                self.cameraGridButton.isHidden = true
            }
            // Assume printer is not connected
            updateConnectButton(printerConnected: false, assumption: true)
            // Ask octoprintClient to disconnect from OctoPrint server
            octoprintClient.disconnectFromServer()
        }
    }
    
    override var shouldAutorotate: Bool {
        return true
    }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        return CameraFullscreenSession.supportedInterfaceOrientations(
            userInterfaceIdiom: UIDevice.current.userInterfaceIdiom,
            isFullscreen: subpanelsView?.isHidden == true,
            canEnforceLandscapeSession: CameraFullscreenSession.canEnforceLandscapeSession(in: view.window),
            fallback: super.supportedInterfaceOrientations
        )
    }

    override var preferredInterfaceOrientationForPresentation: UIInterfaceOrientation {
        return CameraFullscreenSession.preferredInterfaceOrientation(
            userInterfaceIdiom: UIDevice.current.userInterfaceIdiom,
            isFullscreen: subpanelsView?.isHidden == true,
            canEnforceLandscapeSession: CameraFullscreenSession.canEnforceLandscapeSession(in: view.window),
            fallback: super.preferredInterfaceOrientationForPresentation
        )
    }

    fileprivate func updateFullscreenInterfaceOrientationSupport() {
        if #available(iOS 16.0, *) {
            var controller: UIViewController? = self
            while let current = controller {
                current.setNeedsUpdateOfSupportedInterfaceOrientations()
                controller = current.parent
            }
        } else {
            UIViewController.attemptRotationToDeviceOrientation()
        }
    }

    fileprivate func snapshotPhysicalOrientationForFullscreenOverlay() {
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        let physicalOrientation = UIDevice.current.orientation
        UIDevice.current.endGeneratingDeviceOrientationNotifications()
        camerasViewController?.currentEmbeddedCamera()?.fullscreenPhysicalOrientationHint = physicalOrientation
    }

    fileprivate func showCameraGridButton(isPortrait: Bool? = nil) -> Bool {
        // Show camera grid button only if printer has many cameras and not in fullscreen camera mode
        guard subpanelsView?.isHidden == false,
              let printer = printerManager.getDefaultPrinter(),
              let cameras = printer.getMultiCameras(),
              cameras.count > 1 && !printer.hideCamera else {
            return false
        }
        // Hide button when in landscape on iPhone. Always show when using iPad.
        if UIDevice.current.userInterfaceIdiom == .pad {
            return true
        }
        if let isPortrait {
            return isPortrait
        }
        if let sceneOrientation = view.window?.windowScene?.interfaceOrientation, sceneOrientation != .unknown {
            return sceneOrientation.isPortrait
        }
        if view.bounds.width > 0 && view.bounds.height > 0 {
            return view.bounds.height >= view.bounds.width
        }
        return SceneInterfaceOrientation.isPortrait(from: view.window)
    }
    
    fileprivate func refreshNewSelectedPrinter(connect: Bool = true) {
        // Connect to new selected printer and update main page
        self.showDefaultPrinter(connect: connect)
        // Update subviews (now that we are connected to new printer)
        self.subpanelsViewController?.printerSelectedChanged()
        self.camerasViewController?.printerSelectedChanged()
        DispatchQueue.main.async { [weak self] in
            self?.presentPendingPluginUpdates()
        }
    }

    fileprivate func updateConnectButton(printerConnected: Bool, assumption: Bool) {
        DispatchQueue.main.async {
            if !printerConnected {
                self.printerConnected = false
                self.connectButton.title = NSLocalizedString("Connect", comment: "")
            } else {
                self.printerConnected = true
                self.connectButton.title = NSLocalizedString("Disconnect", comment: "")
            }
            // Only enable button if we are sure about connection state
            self.connectButton.isEnabled = !assumption && !self.appConfiguration.appLocked()
        }
    }
    
    fileprivate func updateForCameraOrientation(orientation: UIImage.Orientation, devicePortrait: Bool? = nil) {
        if !isViewLoaded || cameraHeightConstraint == nil {
            // Do nothing if the view is not loaded or cameraHeightConstraint is missing.
            return
        }
        let isPortrait = devicePortrait ?? SceneInterfaceOrientation.isPortrait(from: view.window)
        // Check if user decided to hide camera subpanel for this printer 
        if let printer = printerManager.getDefaultPrinter(), printer.hideCamera {
            cameraHeightConstraint.constant = 0
            return
        }
        if orientation == UIImage.Orientation.left || orientation == UIImage.Orientation.leftMirrored || orientation == UIImage.Orientation.rightMirrored || orientation == UIImage.Orientation.right {
            cameraHeightConstraint.constant = 281 + 50
        } else {
            if imageAspectRatio16_9 {
                cameraHeightConstraint.constant = isPortrait ? camera16_9HeightConstraintPortrait! : cameral16_9HeightConstraintLandscape!
            } else {
                cameraHeightConstraint.constant = isPortrait ? camera4_3HeightConstraintPortrait! : camera4_3HeightConstraintLandscape!
            }
        }
    }
    
    @objc func handleEmbeddedCameraTap() {
        if !subpanelsView.isHidden {
            // Hide the navigation bar on this view controller
            self.navigationController?.setNavigationBarHidden(true, animated: false)
            // Hide tab bar (located at the bottom)
            self.tabBarController?.tabBar.isHidden = true
            // Hide bottom panel
            subpanelsView.isHidden = true
            // Hide camera grid button
            cameraGridButton.isHidden = true
            // Switch constraints priority. Height does not matter now. Bottom constraint matters with 0 to safe view
            cameraHeightConstraint.priority = UILayoutPriority(rawValue: 998)       // Ignore height of camera view
            cameraToSubpanelConstraint.priority = UILayoutPriority(rawValue: 998)   // Ignore relationship to subpanel
            cameraToBottomConstraint.priority = UILayoutPriority(rawValue: 999)     // Activate distance to bottom of screen

            snapshotPhysicalOrientationForFullscreenOverlay()
            updateFullscreenInterfaceOrientationSupport()

            let uiOrientation = SceneInterfaceOrientation.current(from: view.window)
            let shouldForceLandscape = CameraFullscreenSession.shouldForceLandscapeGeometry(
                userInterfaceIdiom: UIDevice.current.userInterfaceIdiom,
                isFullscreen: true,
                canEnforceLandscapeSession: CameraFullscreenSession.canEnforceLandscapeSession(in: view.window)
            )
            let currentlyLandscape = uiOrientation == .landscapeLeft || uiOrientation == .landscapeRight
            if shouldForceLandscape && !currentlyLandscape {
                uiOrientationBeforeFullScreen = uiOrientation
                if #available(iOS 16.0, *) {
                    let windowScene = SceneInterfaceOrientation.windowScene(for: view)
                    windowScene?.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight))
                } else {
                    UIDevice.current.setValue(Int(UIInterfaceOrientation.landscapeRight.rawValue), forKey: "orientation")
                    camerasViewController?.currentEmbeddedCamera()?.usedLegacyDeviceOrientationForce = true
                }
            } else {
                uiOrientationBeforeFullScreen = nil
            }
            // Turn off idle timer that turns off display when app is idle. Full screen camera will prevent device from turning screen off
            previousIdleTimer = UIApplication.shared.isIdleTimerDisabled
            UIApplication.shared.isIdleTimerDisabled = true
            camerasViewController?.setFullscreenPresentation(true)
        } else {
            // Show the navigation bar on this view controller
            self.navigationController?.setNavigationBarHidden(false, animated: false)
            // Show tab bar (located at the bottom)
            self.tabBarController?.tabBar.isHidden = false
            // Show bottom panel
            subpanelsView.isHidden = false
            // Show camera grid button only if printer has many cameras
            cameraGridButton.isHidden = !showCameraGridButton()
            // Switch constraints priority. Height matters again. Bottom constraint no longer matters
            cameraHeightConstraint.priority = UILayoutPriority(rawValue: 998)       // Restore preferred camera height
            cameraToSubpanelConstraint.priority = UILayoutPriority(rawValue: 999)  // Activate relationship to subpanel
            cameraToBottomConstraint.priority = UILayoutPriority(rawValue: 997)     // Ignore distance to bottom of screen
            updateFullscreenInterfaceOrientationSupport()
            // Flip orientation if needed
            if let orientation = uiOrientationBeforeFullScreen {
                // When running full screen we are forcing landscape so we go back to portrait when leaving
                if #available(iOS 16.0, *) {
                    let windowScene = SceneInterfaceOrientation.windowScene(for: view)
                    windowScene?.requestGeometryUpdate(.iOS(interfaceOrientations: orientation.isPortrait ? .portrait : .landscape))
                } else {
                    UIDevice.current.setValue(Int(orientation.rawValue), forKey: "orientation")
                }
                uiOrientationBeforeFullScreen = nil
            }
            // Restore idle timer to previous value before going full screen
            UIApplication.shared.isIdleTimerDisabled = previousIdleTimer
            camerasViewController?.setFullscreenPresentation(false)
        }
        // Add some delay before calculating if we should render temp info
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            self.checkDisplayPrintStatusOverCamera()
        }
    }
    
    @objc func appWillEnterForeground() {
        guard (UIApplication.shared.delegate as! AppDelegate).isCoreDataReady else {
            return
        }
        // Show default printer
        showDefaultPrinter()
    }
    
    @objc func appDidEnterBackground() {
        guard (UIApplication.shared.delegate as! AppDelegate).isCoreDataReady else {
            return
        }
        skipNextAppearanceConnectForPrinterID = nil
        // Close websocket connection to stop network traffic
        octoprintClient.disconnectFromServer()
    }
    
    // We are using Container Views so this is how we keep a reference to the contained view controllers
    fileprivate func trackChildrenControllers() {
        guard let subpanelsChild = children.first as? SubpanelsViewController else  {
            fatalError("Check storyboard for missing SubpanelsViewController")
        }
        
        guard let camerasChild = children.last as? CamerasViewController else {
            fatalError("Check storyboard for missing CamerasViewController")
        }
        subpanelsViewController = subpanelsChild
        camerasViewController = camerasChild
    }
    
    fileprivate func configureBasedOnAppLockedState() {
        // Enable connect/disconnect button only if app is not locked
        connectButton.isEnabled = !appConfiguration.appLocked()
    }

    fileprivate func calculateCameraHeightConstraints() {
        let portraitScreen = UIUtils.cameraPortraitScreenDimensions(from: UIScreen.main.bounds)
        screenHeight = portraitScreen.height
        let constraints = UIUtils.calculateCameraHeightConstraints(
            screenHeight: portraitScreen.height,
            portraitWidth: portraitScreen.width,
            idiom: UIDevice.current.userInterfaceIdiom
        )
        
        camera4_3HeightConstraintPortrait = constraints.cameraHeight4_3ConstraintPortrait
        camera4_3HeightConstraintLandscape = constraints.cameraHeight4_3ConstraintLandscape
        camera16_9HeightConstraintPortrait = constraints.camera16_9HeightConstraintPortrait
        cameral16_9HeightConstraintLandscape = constraints.cameral16_9HeightConstraintLandscape
    }
    
    fileprivate func obtainConnectionErrorReason(error: Error) -> String {
        if let nsError = error as NSError? {
            if nsError.code >= -9851 && nsError.code <= -9800 {
                // Some problem with SSL or the certificate
                return NSLocalizedString("Bad Certificate or SSL Problem", comment: "HTTPS failed for some reason. Could be bad certs, hostname does not match, cert expired, etc.") + " (\(nsError.code))"
            } else if nsError.domain == "kCFErrorDomainCFNetwork" && nsError.code == 2 {
                return NSLocalizedString("Server cannot be found", comment: "DNS resolution failed. Cannot resolve hostname")
            } else if nsError.domain == "NSPOSIXErrorDomain" && nsError.code == 61 {
                return NSLocalizedString("Could not connect to the server", comment: "Connection to server failed")
            }
        }
        if let wsError = error as? WSError {
            return wsError.message + " (\(wsError.code))"
        }
        return error.localizedDescription
    }
    
    fileprivate func presentToolTip(tooltipKey: String, segueIdentifier: String) {
        let tooltipShown = UserDefaults.standard.bool(forKey: tooltipKey)
        let viewShown = view.window != nil
        if viewShown && !tooltipShown && self.presentedViewController == nil {
            UserDefaults.standard.set(true, forKey: tooltipKey)
            self.performSegue(withIdentifier: segueIdentifier, sender: self)
        }
    }
    
    fileprivate func showAlert(_ title: String, message: String) {
        UIUtils.showAlert(presenter: self, title: title, message: message, done: nil)
    }
    
    fileprivate func showAlertMore(_ title: String, message: String, moreURL: URL) {
        UIUtils.showAlertLinkMore(presenter: self, title: title, message: message, moreURL: moreURL, done: nil)
    }
    
    fileprivate func showConfirm(message: String, yes: @escaping (UIAlertAction) -> Void, no: @escaping (UIAlertAction) -> Void) {
        UIUtils.showConfirm(presenter: self, message: message, yes: yes, no: no)
    }
}
