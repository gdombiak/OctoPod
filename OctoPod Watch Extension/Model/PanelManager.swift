import Foundation
import UIKit

class PanelManager: PrinterManagerDelegate {
    
    static let instance = PanelManager()

    var delegates: Array<PanelManagerDelegate> = Array()
    
    private(set) var printerName: String? // Name of the printer whose information we last refreshed
    private(set) var panelInfo: [String : Any]? // Keep track of current (last known) panel information
    private(set) var lastRefresh: Date? // Date when panel information was last fetched
    var latestCompletion: Double? { latestComplication?.completion }
    private(set) var latestComplication: ComplicationSnapshot?
    private var refreshGate = WatchPanelRefreshGate()

    struct ComplicationSnapshot {
        let printerName: String
        let state: String
        let completion: Double
        let palette2LastPing: String?
        let palette2LastVariation: String?
        let palette2MaxVariation: String?
        private let jobFilePath: String?
        private let jobFileOrigin: String?
        private let printTime: Int?
        private let reportedCompletion: Double?

        fileprivate init(printerName: String, state: String, info: [String: Any], previous: Self?) {
            self.printerName = printerName
            self.state = state
            completion = info["completion"] as? Double ?? 0
            palette2LastPing = info["palette2LastPing"] as? String
            palette2LastVariation = info["palette2LastVariation"] as? String
            palette2MaxVariation = info["palette2MaxVariation"] as? String

            // Some replies, including phone pushes, omit job metadata. Keep the last observed
            // values only while the available data is consistent with the same active print.
            let continuing = previous?.printerName == printerName && previous?.isContinuingPrint(state: state, info: info) == true
            jobFilePath = info["jobFilePath"] as? String ?? (continuing ? previous?.jobFilePath : nil)
            jobFileOrigin = info["jobFileOrigin"] as? String ?? (continuing ? previous?.jobFileOrigin : nil)
            printTime = info["printTime"] as? Int ?? (continuing ? previous?.printTime : nil)
            reportedCompletion = info["completion"] as? Double ?? (continuing ? previous?.reportedCompletion : nil)
        }

        fileprivate func isContinuingPrint(state: String?, info: [String: Any]) -> Bool {
            guard self.state == "Printing" || self.state == "Paused",
                  state == "Printing" || state == "Paused" else {
                return false
            }
            if let jobFilePath, let path = info["jobFilePath"] as? String, jobFilePath != path {
                return false
            }
            if let jobFileOrigin, let origin = info["jobFileOrigin"] as? String, jobFileOrigin != origin {
                return false
            }
            if let printTime, let elapsed = info["printTime"] as? Int {
                return elapsed >= printTime
            }
            // Older phone replies omit elapsed time, so use a progress reset when available.
            if let reportedCompletion, let current = info["completion"] as? Double {
                return current >= reportedCompletion
            }
            return true
        }
    }

    init() {
        // Listen to changes to selected or list of printers
        PrinterManager.instance.delegates.append(self)
    }

    // MARK: - Refresh operations

    /// Fetch current job information and then update complications and main panel window. Job information will be first attempted
    /// to be loaded via iOS app and direct HTTP request as a fallback mechanism. When going via iOS app more information is included
    /// like printer state and Palette 2 ping statistics. This method is called when 1. a new printer has been selected, 2. main Panel window
    /// refreshes data, 3. printers data has changed (like name)
    func refresh(forceRefresh: Bool, isBackground: Bool = false, shouldContinue: @escaping () -> Bool = { true }, done: ((Bool) -> Void)?) {
        runOnMain {
            if let printer = PrinterManager.instance.defaultPrinter() {
                if !forceRefresh {
                    // If not forced to refresh then check that we have all required data and it is not "stale"
                    if let _ = PanelManager.instance.printerName, let _ = PanelManager.instance.panelInfo, let lastRefresh = PanelManager.instance.lastRefresh {
                        if WatchPanelCache.isFresh(lastRefresh: lastRefresh, now: Date()) {
                            done?(false)
                            return
                        }
                    }
                }
                let currentPrinterName = PrinterManager.instance.name(printer: printer)
                self.printerName = currentPrinterName
                let generation = self.refreshGate.beginRefresh()
                // There is a default printer so fetch panel information
                OctoPrintClient.instance.currentJobInfo(isBackground: isBackground, shouldContinue: shouldContinue) { (reply: [String : Any]) in
                    // Serialize gate check, cache mutation, and delegate notification on main
                    // alongside WatchBackgroundRefreshCoordinator completion and complication pushes.
                    self.runOnMain {
                        guard let currentPrinter = PrinterManager.instance.defaultPrinter(),
                              currentPrinterName == PrinterManager.instance.name(printer: currentPrinter) else {
                            done?(false)
                            return
                        }
                        let isError = reply["error"] != nil
                        let isPartial = reply["printer"] == nil
                        let normalizedState = isError ? nil : (reply["state"] as? String).flatMap(WatchComplicationState.normalizedState(from:))
                        let action = self.refreshGate.action(
                            generation: generation,
                            isBackground: isBackground,
                            isError: isError,
                            isPartial: isPartial,
                            isActive: shouldContinue(),
                            hasComplicationState: normalizedState != nil
                        )
                        guard action != .ignore else {
                            done?(false)
                            return
                        }
                        let effectiveReply = self.mergingPreservedPalette2IfNeeded(
                            reply: reply,
                            printerName: currentPrinterName,
                            state: normalizedState,
                            preserveMissingPalette2: isBackground || isPartial
                        )
                        if action == .updatePanel {
                            self.printerName = currentPrinterName
                            self.panelInfo = effectiveReply
                            self.lastRefresh = Date()
                            for delegate in self.delegates {
                                delegate.panelInfoUpdate(printerName: currentPrinterName, panelInfo: effectiveReply)
                            }
                        }
                        if self.refreshGate.didApplyComplications(generation: generation),
                           let state = normalizedState {
                            self.publishComplication(printerName: currentPrinterName, state: state, info: effectiveReply, remember: true)
                        }
                        done?(true)
                    }
                }
            } else {
                self.printerName = nil
                self.panelInfo = nil
                self.lastRefresh = nil
                self.latestComplication = nil
                self.refreshGate.invalidate()
                done?(false)
            }
        }
    }
    
    /// Update complications with new updated data. This is requested when iOS app deteced that printer changed state. ComplicationController
    /// also has a background refresh task that updates complications information. Complications are also updated from Apple Watch when it detects
    /// 1. a new printer has been selected, 2. main Panel window refreshed data, 3. printers data has changed (like name). See refresh(:) above
    func updateComplications(info: [String : Any]) {
        runOnMain {
            guard let printerName = info["printer"] as? String,
                  let state = info["state"] as? String,
                  info["completion"] as? Double != nil else {
                return
            }
            let isSelectedPrinter = PrinterManager.instance.defaultPrinter().map {
                PrinterManager.instance.name(printer: $0) == printerName
            } ?? false
            // WatchConnectivity can deliver queued status after a refresh starts. Keep its
            // arrival separate from refresh ordering so the live reply can update the complication.
            self.publishComplication(printerName: printerName, state: state, info: info, remember: isSelectedPrinter)
        }
    }

    func updateComplicationsContentType(contentType: String) {
        runOnMain {
            for delegate in self.delegates {
                delegate.updateComplicationsContentType(contentType: contentType)
            }
        }
    }
    
    // MARK: - Delegates operations
    
    func remove(panelManagerDelegate toRemove: PanelManagerDelegate) {
        delegates = delegates.filter({ (delegate) -> Bool in
            return delegate !== toRemove
        })
    }
    
    // MARK: - PrinterManagerDelegate
    
    // Notification that list of printers has changed. Could be that new
    // ones were added, or updated or deleted. Change was pushed from iOS app
    // to the Apple Watch
    func printersChanged() {
        runOnMain {
            // Clear known last state
            self.printerName = nil
            self.panelInfo = nil
            self.lastRefresh = nil
            self.latestComplication = nil
            self.refreshGate.invalidate()

            // Fetch state
            self.refresh(forceRefresh: true, done: nil)
        }
    }
    
    // Notification that selected printer has changed due to a remote change
    // Remote change could be from iPhone or iPad. Local changes do not trigger
    // this notification
    func defaultPrinterChanged(newDefault: [String: Any]?) {
        runOnMain {
            // Clear known last state
            self.printerName = nil
            self.panelInfo = nil
            self.lastRefresh = nil
            self.latestComplication = nil
            self.refreshGate.invalidate()

            // Fetch state
            self.refresh(forceRefresh: true, done: nil)
        }
    }
    
    // Notification that an image has been received from a received file
    // If image is nil then that means that there was an error reading
    // the file to get the image
    func imageReceived(image: UIImage?, cameraId: String) {
        // Do nothing
    }

    private func publishComplication(printerName: String, state: String, info: [String: Any], remember: Bool) {
        let snapshot = ComplicationSnapshot(printerName: printerName, state: state, info: info, previous: latestComplication)
        if remember {
            latestComplication = snapshot
        }
        for delegate in delegates {
            delegate.updateComplications(
                printerName: snapshot.printerName,
                printerState: snapshot.state,
                completion: snapshot.completion,
                palette2LastPing: snapshot.palette2LastPing,
                palette2LastVariation: snapshot.palette2LastVariation,
                palette2MaxVariation: snapshot.palette2MaxVariation
            )
        }
    }

    private func mergingPreservedPalette2IfNeeded(
        reply: [String: Any],
        printerName: String,
        state: String?,
        preserveMissingPalette2: Bool
    ) -> [String: Any] {
        guard preserveMissingPalette2,
              reply["error"] == nil,
              reply["palette2Cleared"] as? Bool != true,
              reply["palette2LastPing"] == nil,
              reply["palette2LastVariation"] == nil,
              reply["palette2MaxVariation"] == nil,
              let previous = latestComplication,
              previous.printerName == printerName,
              previous.isContinuingPrint(state: state, info: reply) else {
            return reply
        }
        var merged = reply
        if let ping = previous.palette2LastPing {
            merged["palette2LastPing"] = ping
        }
        if let variation = previous.palette2LastVariation {
            merged["palette2LastVariation"] = variation
        }
        if let maxVariation = previous.palette2MaxVariation {
            merged["palette2MaxVariation"] = maxVariation
        }
        return merged
    }

    private func runOnMain(_ work: @escaping () -> Void) {
        if Thread.isMainThread {
            work()
        } else {
            DispatchQueue.main.async(execute: work)
        }
    }
}
