import UIKit

class PrinterFullScreenCameraViewController: UIViewController, PrinterObserverDelegate, CameraViewDelegate {

    lazy var printerManager: PrinterManager = { return (UIApplication.shared.delegate as! AppDelegate).printerManager! }()

    @IBOutlet weak var nextPrinterButton: UIButton!
    @IBOutlet weak var previousPrinterButton: UIButton!
    @IBOutlet weak var printerPositionLabel: UILabel!
    var camerasViewController: CamerasViewController?

    var printerURL: String!
    var printerObserver: PrinterObserver!
    private var currentPositionText: String?

    var displayedPrinter: Printer? {
        guard let printerURL, let idURL = URL(string: printerURL) else {
            return nil
        }
        return printerManager.getPrinterByObjectURL(url: idURL)
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        guard let camerasChild = children.last as? CamerasViewController else {
            fatalError("Check storyboard for missing CamerasViewController")
        }
        camerasChild.printerManager = printerManager
        camerasViewController = camerasChild
        
        // Create printer observer that will listen to OctoPrint events
        printerObserver = PrinterObserver(delegate: self, row: 0, printerIndex: 0, printerManager: printerManager)
        
        // Add a gesture recognizer to camera view so we can handle taps
        camerasViewController?.embeddedCameraTappedCallback = {(CameraEmbeddedViewController) in
            DispatchQueue.main.async {
                self.performSegue(withIdentifier: "selectedPrinterFromFullScreenWithUnwindSegue", sender: self)
            }
        }
        // Only offer PIP (if supported by device) from main panel window
        camerasViewController?.offerPIP = false
        
        // Listen to event when new camera is selected so we can overlay print progres information
        camerasViewController?.embeddedCameraDelegate = self

        applyPagerButtonIcons(tint: Theme.currentTheme().tintColor())
        previousPrinterButton.accessibilityLabel = NSLocalizedString("Previous printer", comment: "VoiceOver label for switching to previous printer camera")
        nextPrinterButton.accessibilityLabel = NSLocalizedString("Next printer", comment: "VoiceOver label for switching to next printer camera")

        printerPositionLabel.font = currentPositionFont()
        printerPositionLabel.adjustsFontForContentSizeCategory = true
        printerPositionLabel.adjustsFontSizeToFitWidth = true
        printerPositionLabel.minimumScaleFactor = 0.75
        printerPositionLabel.textAlignment = .center
        printerPositionLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        printerPositionLabel.setContentHuggingPriority(.required, for: .vertical)
        NSLayoutConstraint.activate([
            printerPositionLabel.leadingAnchor.constraint(greaterThanOrEqualTo: previousPrinterButton.trailingAnchor, constant: 8),
            printerPositionLabel.trailingAnchor.constraint(lessThanOrEqualTo: nextPrinterButton.leadingAnchor, constant: -8)
        ])
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        guard isViewLoaded,
              previousTraitCollection?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory else {
            return
        }
        printerPositionLabel.font = currentPositionFont()
        if let currentPositionText {
            updatePrinterPositionLabel(text: currentPositionText)
        }
        view.setNeedsLayout()
    }
    

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        
        // Theme background color
        let currentTheme = Theme.currentTheme()
        view.backgroundColor = currentTheme.backgroundColor()
        printerPositionLabel.textColor = currentTheme.textColor()
        previousPrinterButton.tintColor = currentTheme.tintColor()
        nextPrinterButton.tintColor = currentTheme.tintColor()
        applyPagerButtonIcons(tint: currentTheme.tintColor())

        // Hide tab bar (located at the bottom)
        self.tabBarController?.tabBar.isHidden = true

        refreshDisplayForCurrentPrinter()
        // Display print status to provide more useful information
        camerasViewController?.displayPrintStatus(enabled: true)
    }
    
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)

        // Stop listening to OctoPrint events
        printerObserver.disconnectFromServer()

        // Restore navigation bar color for the active default printer when leaving full screen
        if isMovingFromParent, let navController = navigationController as? NavigationController {
            navController.refreshForPrinterColors(color: printerManager.getDefaultPrinter()?.color)
        }

        // Show tab bar (located at the bottom)
        self.tabBarController?.tabBar.isHidden = false
    }
    
    // MARK: - Button operations

    @IBAction func nextPrinterClicked(_ sender: Any) {
        let printersToShow = filterPrintersToShow()
        let printerIndex: Int? = indexOfCurrentPrinter(printersToShow)

        if let index = printerIndex, index + 1 < printersToShow.count {
            // Get next printer
            let newPrinter = printersToShow[index + 1]
            // Update printer to show
            printerURL = newPrinter.objectID.uriRepresentation().absoluteString
            // Refresh UI
            refreshDisplayForCurrentPrinter()
            // Indicate camerasVC that we have a new printer
            camerasViewController?.printerSelectedChanged()
            // Display print status to provide more useful information
            camerasViewController?.displayPrintStatus(enabled: true)
        }
    }

    @IBAction func previousPrinterClicked(_ sender: Any) {
        let printersToShow = filterPrintersToShow()
        let printerIndex: Int? = indexOfCurrentPrinter(printersToShow)

        if let index = printerIndex, index > 0 {
            // Get previous printer
            let newPrinter = printersToShow[index - 1]
            // Update printer to show
            printerURL = newPrinter.objectID.uriRepresentation().absoluteString
            // Refresh UI
            refreshDisplayForCurrentPrinter()
            // Indicate camerasVC that we have a new printer
            camerasViewController?.printerSelectedChanged()
            // Display print status to provide more useful information
            camerasViewController?.displayPrintStatus(enabled: true)
        }
    }

    // MARK: - PrinterObserverDelegate
    
    func currentStateUpdated(row: Int, event: CurrentStateEvent) {
        DispatchQueue.main.async {
            self.camerasViewController?.currentStateUpdated(event: event)
        }
    }
    
    // MARK: - CameraViewDelegate
    
    func finishedTransitionNewPage() {
        // Display print status to provide more useful information
        camerasViewController?.displayPrintStatus(enabled: false)
        camerasViewController?.displayPrintStatus(enabled: true)
    }

    // MARK: - Private functions
    
    fileprivate func filterPrintersToShow() -> [Printer] {
        return printerManager.getPrinters().filter { printer in
            return printer.includeInDashboard && !printer.hideCamera
        }
    }
    
    fileprivate func indexOfCurrentPrinter(_ printersToShow: [Printer]) -> Array<Printer>.Index? {
        return printersToShow.firstIndex { printer in
            return printerURL == printer.objectID.uriRepresentation().absoluteString
        }
    }
    
    fileprivate func refreshDisplayForCurrentPrinter() {
        let printersToShow = filterPrintersToShow()
        let printerIndex: Int? = indexOfCurrentPrinter(printersToShow)

        // Check if we have next and previous printers
        if let printerIndex = printerIndex {
            previousPrinterButton.isHidden = printerIndex == 0 // hide if first printer
            nextPrinterButton.isHidden = printerIndex == (printersToShow.count - 1) // hide if last printer
            let positionText = String(
                format: NSLocalizedString("Printer %d / %d", comment: "Position indicator for paging through printers in full screen camera view"),
                printerIndex + 1,
                printersToShow.count
            )
            updatePrinterPositionLabel(text: positionText)
        } else {
            previousPrinterButton.isHidden = true
            nextPrinterButton.isHidden = true
            currentPositionText = nil
            printerPositionLabel.attributedText = nil
            printerPositionLabel.text = ""
            printerPositionLabel.accessibilityLabel = nil
        }

        // Display cameras for this printer
        camerasViewController?.showPrinter = printerURL

        // Stop listening to OctoPrint events (if we are switching printers)
        printerObserver.disconnectFromServer()
        
        // Update window title, navigation bar color, and start listening to OctoPrint events
        if let idURL = URL(string: printerURL), let printer = printerManager.getPrinterByObjectURL(url: idURL) {
            self.navigationItem.title = printer.name
            if let navController = self.navigationController as? NavigationController {
                navController.refreshForPrinterColors(color: printer.color)
            }
            self.printerObserver.connectToServer(printer: printer)
        }
    }

    private func applyPagerButtonIcons(tint: UIColor) {
        let navSymbol = UIImage.SymbolConfiguration(pointSize: 26, weight: .medium)
            .applying(UIImage.SymbolConfiguration(hierarchicalColor: tint))
        previousPrinterButton.setImage(UIImage(systemName: "chevron.left.circle.fill", withConfiguration: navSymbol), for: .normal)
        nextPrinterButton.setImage(UIImage(systemName: "chevron.right.circle.fill", withConfiguration: navSymbol), for: .normal)
    }

    private func currentPositionFont() -> UIFont {
        return UIFontMetrics(forTextStyle: .subheadline).scaledFont(
            for: .systemFont(ofSize: 15, weight: .medium),
            maximumPointSize: 22,
            compatibleWith: traitCollection
        )
    }

    private func updatePrinterPositionLabel(text: String) {
        currentPositionText = text
        let font = currentPositionFont()
        printerPositionLabel.font = font
        let color = Theme.currentTheme().textColor()
        let result = NSMutableAttributedString()
        let symbolConfig = UIImage.SymbolConfiguration(pointSize: font.pointSize, weight: .medium, scale: .medium)
        if let icon = UIImage(systemName: "printer", withConfiguration: symbolConfig)?
            .withRenderingMode(.alwaysTemplate) {
            let attachment = NSTextAttachment()
            attachment.image = icon
            result.append(NSAttributedString(attachment: attachment))
            result.append(NSAttributedString(string: " "))
        }
        result.append(NSAttributedString(string: text))
        result.addAttributes([
            .font: font,
            .foregroundColor: color
        ], range: NSRange(location: 0, length: result.length))
        printerPositionLabel.attributedText = result
        printerPositionLabel.accessibilityLabel = text
    }
}
