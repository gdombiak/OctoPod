import CoreData
import Foundation
import UIKit

class ViewService: ObservableObject, OctoPrintClientDelegate, OctoPrintPluginsDelegate, OctoPrintSettingsDelegate {
    @Published var printerStatus: String = "--"
    @Published var printingFile: String = "--"
    @Published var progress: String = "--%"
    @Published var printTime: String = "--"
    @Published var printTimeLeft: String = "--"
    @Published var printEstimatedCompletion: String = "--"
    @Published var timeToFilamentRows: [TimeToFilamentRow] = []
    @Published var tool0Actual: String = "--C"
    @Published var tool0Target: String = "--C"
    @Published var bedActual: String = "--C"
    @Published var bedTarget: String = "--C"
    @Published var currentHeight: String?
    @Published var layer: String?

    @Published var printing: Bool?  // This could represent that printer is printing or printer is uploading file to SD Card. IOW, this means if printer is busy
    @Published var paused: Bool?
    @Published var pausing: Bool?
    @Published var cancelling: Bool?
    @Published var lastKnownPrintFile: PrintFile?

    @Published private(set) var octoLightInstalled = false
    @Published private(set) var octolightHALightOn: Bool?
    @Published private(set) var lightToggleInProgress = false

    private var timeToFilament = TimeToFilamentPanelState()

    let tvPrinterManager: TVPrinterManager
    var octoPrintClient: OctoPrintClient!
    /// One service per TV printer connection. It is not the phone's shared service.
    private var octoLightHAService: OctoLightHAService!
    private var printerID: NSManagedObjectID?
    private var lightStateRevision: UInt = 0
    private var lightStateReadRevision: UInt?
    private var refreshAfterFailedLightRead = false
    
    init(tvPrinterManager: TVPrinterManager) {
        self.tvPrinterManager = tvPrinterManager
        let printerManager: PrinterManager = { return (UIApplication.shared.delegate as! AppDelegate).printerManager! }()
        let appConfiguration: AppConfiguration = { return (UIApplication.shared.delegate as! AppDelegate).appConfiguration }()

        self.octoPrintClient = OctoPrintClient(printerManager: printerManager, appConfiguration: appConfiguration)
        self.octoLightHAService = OctoLightHAService(client: octoPrintClient)
        self.clearValues()

        // Listen to events coming from OctoPrintClient
        octoPrintClient.add(octoPrintClientDelegate: self)

        // Listen to changes to OctoPrint Plugin messages
        octoPrintClient.add(octoPrintPluginsDelegate: self)

        // Listen to changes to OctoPrint Settings (for camera events)
        octoPrintClient.add(octoPrintSettingsDelegate: self)
    }
    
    func clearValues() {
        printerStatus = "--"
        printingFile = "--"
        progress = "--%"
        printTime = "--"
        printTimeLeft = "--"
        printEstimatedCompletion = "--"
        tool0Actual = "--C"
        tool0Target = "--C"
        bedActual = "--C"
        bedTarget = "--C"
        currentHeight = nil
        layer = nil
        timeToFilament.clearContents()
        timeToFilamentRows = []
        
        printing = nil
        paused = nil
        pausing = nil
        cancelling = nil
        lastKnownPrintFile = nil
    }
    
    // MARK: - Connection handling

    func connectToServer(printer: Printer) {
        printerID = printer.objectID
        let url = printer.objectID.uriRepresentation().absoluteString
        timeToFilament.noteSelectedPrinter(url)
        refreshTimeToFilamentRows()

        octoPrintClient.connectToServer(printer: printer)
        if let lines = octoPrintClient.cachedTimeToFilamentLines(printerURL: url) {
            timeToFilament.apply(lines: lines, printerURL: url)
            refreshTimeToFilamentRows()
        }
        reloadLightAvailability()
    }

    func disconnectFromServer() {
        octoPrintClient.disconnectFromServer()
        timeToFilament.noteSelectedPrinter(nil)
        refreshTimeToFilamentRows()
        lightStateRevision &+= 1
        printerID = nil
        octoLightInstalled = false
        octolightHALightOn = nil
    }

    // MARK: - File operations

    /// Prints the specified file
    func printFile(origin: String, path: String, callback: @escaping (Bool, Error?, HTTPURLResponse) -> Void) {
        octoPrintClient.printFile(origin: origin, path: path, callback: callback)
    }
    
    // MARK: - Job operations

    func currentJobInfo(callback: @escaping (NSObject?, Error?, HTTPURLResponse) -> Void) {
        octoPrintClient.currentJobInfo(callback: callback)
    }
    
    func pauseCurrentJob(callback: @escaping (Bool, Error?, HTTPURLResponse) -> Void) {
        octoPrintClient.pauseCurrentJob(callback: callback)
    }

    func resumeCurrentJob(callback: @escaping (Bool, Error?, HTTPURLResponse) -> Void) {
        octoPrintClient.resumeCurrentJob(callback: callback)
    }
    
    func cancelCurrentJob(callback: @escaping (Bool, Error?, HTTPURLResponse) -> Void) {
        octoPrintClient.cancelCurrentJob(callback: callback)
    }
    
    // There needs to be an active job that has been paused in order to be able to restart
    func restartCurrentJob(callback: @escaping (Bool, Error?, HTTPURLResponse) -> Void) {
        octoPrintClient.restartCurrentJob(callback: callback)
    }
    
    // MARK: - Octolight HA Plugin operations
    
    private func reloadLightAvailability() {
        guard let printerID else { return }
        let context = tvPrinterManager.printerManager.newPrivateContext()
        let installed = context.performAndWait {
            let printer = (try? context.existingObject(with: printerID)) as? Printer
            return printer?.octolightHAInstalled == true
        }
        guard installed != octoLightInstalled else { return }

        lightStateRevision &+= 1
        octoLightInstalled = installed
        if installed {
            fetchLightState()
        } else {
            octolightHALightOn = nil
        }
    }

    func refreshLightStateForDetails() {
        if lightStateReadRevision == lightStateRevision {
            // Opening details can coincide with the connection's initial read.
            // Reuse that result if it succeeds, or give details its own read if it fails.
            refreshAfterFailedLightRead = true
        } else {
            fetchLightState()
        }
    }

    private func fetchLightState() {
        guard octoLightInstalled, !lightToggleInProgress, lightStateReadRevision != lightStateRevision else { return }
        let revision = lightStateRevision
        lightStateReadRevision = revision
        refreshAfterFailedLightRead = false
        octoLightHAService.readState { [weak self] result in
            DispatchQueue.main.async {
                guard let self, self.lightStateRevision == revision else { return }
                self.lightStateReadRevision = nil
                if case .updated(let isOn) = result {
                    self.octolightHALightOn = isOn
                } else if self.refreshAfterFailedLightRead {
                    self.fetchLightState()
                }
            }
        }
    }

    func toggleOctoLightHA() {
        guard octoLightInstalled, !lightToggleInProgress else { return }
        lightToggleInProgress = true
        lightStateRevision &+= 1
        let revision = lightStateRevision
        octoLightHAService.toggleUntilFinished { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                self.lightToggleInProgress = false
                if self.lightStateRevision == revision, case .updated(let isOn) = result {
                    self.octolightHALightOn = isOn
                } else {
                    self.fetchLightState()
                }
            }
        }
    }

    // MARK: - OctoPrintClientDelegate
    
    func notificationAboutToConnectToServer() {
        UIUtils.runOnMain {
            self.clearValues()
        }
    }
    
    func printerStateUpdated(event: CurrentStateEvent) {
        // Update properties from event. This will fire event that will refresh UI
        DispatchQueue.main.async {
            if let state = event.state {
                self.printerStatus = state
            }

            if let printFile = event.printFile, let printFileName = printFile.name {
                self.printingFile = printFileName
            }

            if let progress = event.progressCompletion {
                let progressText = String(format: "%.1f", progress)
                self.progress = "\(progressText)%"
            }

            if let seconds = event.progressPrintTime {
                self.printTime = self.secondsToPrintTime(seconds: seconds)
            }

            if let seconds = event.progressPrintTimeLeft {
                self.printTimeLeft = UIUtils.secondsToTimeLeft(seconds: seconds, includesApproximationPhrase: false, ifZero: "")
                self.printEstimatedCompletion = UIUtils.secondsToETA(seconds: seconds)
            } else if event.progressPrintTime != nil {
                self.printTimeLeft = NSLocalizedString("Still stabilizing", comment: "Print time is being calculated")
                self.printEstimatedCompletion = ""
            }

            self.timeToFilament.apply(event: event)
            self.refreshTimeToFilamentRows()

            if let tool0Actual = event.tool0TempActual {
                self.tool0Actual = "\(String(format: "%.1f", tool0Actual)) C"
            }
            if let tool0Target = event.tool0TempTarget {
                self.tool0Target = "\(String(format: "%.0f", tool0Target)) C"
            }

            if let bedActual = event.bedTempActual {
                self.bedActual = "\(String(format: "%.1f", bedActual)) C"
            }
            if let bedTarget = event.bedTempTarget {
                self.bedTarget = "\(String(format: "%.0f", bedTarget)) C"
            }
            self.printing = event.printing
            self.pausing = event.pausing
            self.paused = event.paused
            self.cancelling = event.cancelling

            self.lastKnownPrintFile = event.printFile
        }
    }
    
    func handleConnectionError(error: Error?, response: HTTPURLResponse) {
        // TODO Update (new) variable for error message
    }
    
    func websocketConnected() {
        // TODO Clean up (new) variable for error message
    }

    func websocketConnectionFailed(error: Error) {
        guard let connection = octoPrintClient.captureOctoLightConnection()?.connectionChangeCounter else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, let printerID = self.printerID,
                  self.octoPrintClient.captureOctoLightConnection()?.connectionChangeCounter == connection else { return }
            self.tvPrinterManager.printerConnectionFailed(printerID)
        }
    }
    
    // MARK: - OctoPrintPluginsDelegate
    
    func pluginMessage(plugin: String, data: NSDictionary) {
        if plugin == Plugins.DISPLAY_LAYER_PROGRESS {
            if let totalLayer = data["totalLayer"] as? String, let currentLayer = data["currentLayer"] as? String, let currentHeight = data["currentHeightFormatted"] as? String, let totalHeight = data["totalHeightFormatted"] as? String {
                // Refresh UI
                DispatchQueue.main.async {
                    self.currentHeight = "\(currentHeight) / \(totalHeight)"
                    self.layer = "\(currentLayer) / \(totalLayer)"
                }
            }
        }
    }

    // MARK: - OctoPrintSettingsDelegate

    func octolightHAAvailabilityChanged(installed: Bool) {
        DispatchQueue.main.async { [weak self] in
            self?.reloadLightAvailability()
        }
    }
    
    func cameraOrientationChanged(newOrientation: UIImage.Orientation) {
        UIUtils.runOnMain {
            if let printerID = self.printerID {
                self.tvPrinterManager.cameraChanged(printerID: printerID)
            }
        }
    }
    
    func cameraPathChanged(streamUrl: String) {
        UIUtils.runOnMain {
            if let printerID = self.printerID {
                self.tvPrinterManager.cameraChanged(printerID: printerID)
            }
        }
    }
    
    func camerasChanged(camerasURLs: Array<String>) {
        UIUtils.runOnMain {
            if let printerID = self.printerID {
                self.tvPrinterManager.cameraChanged(printerID: printerID)
            }
        }
    }

    func timeToFilamentLinesChanged(_ lines: [TimeToFilamentDisplayLine], printerURL: String) {
        // The client already accepted this delivery. `lines` is that captured list. Apply on the
        // next turn from the cache, so a printer switch or hostname edit cannot paint it.
        _ = lines
        DispatchQueue.main.async {
            let current = self.octoPrintClient.timeToFilamentService.linesIfCurrent(printerURL: printerURL)
            self.timeToFilament.applyDeliveredLines(printerURL: printerURL, selectedPrinterURL: self.timeToFilament.selectedPrinterURL, currentLines: current)
            self.refreshTimeToFilamentRows()
        }
    }

    private func refreshTimeToFilamentRows() {
        let rows = timeToFilament.rows(includesApproximationPhrase: false)
        if rows != timeToFilamentRows {
            timeToFilamentRows = rows
        }
    }

    // MARK: - Private functions

    /// Converts number of seconds into a string that represents time (e.g. 23h 10m)
    func secondsToPrintTime(seconds: Int) -> String {
        let duration = TimeInterval(seconds)
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .brief
        formatter.allowedUnits = [ .day, .hour, .minute, .second ]
        formatter.zeroFormattingBehavior = [ .default ]
        return formatter.string(from: duration)!
    }
}
