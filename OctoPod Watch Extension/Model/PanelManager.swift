import Foundation
import UIKit

class PanelManager: PrinterManagerDelegate {
    
    static let instance = PanelManager()

    var delegates: Array<PanelManagerDelegate> = Array()
    
    private(set) var printerName: String? // Name of the printer whose information we last refreshed
    private(set) var panelInfo: [String : Any]? // Keep track of current (last known) panel information
    private(set) var lastRefresh: Date? // Date when panel information was last fetched
    private(set) var latestCompletion: Double? // Latest accepted job completion (including job-only background replies)
    private(set) var latestComplication: (
        printerName: String,
        state: String,
        completion: Double,
        palette2LastPing: String?,
        palette2LastVariation: String?,
        palette2MaxVariation: String?
    )?
    private var refreshGate = WatchPanelRefreshGate()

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
                        switch action {
                        case .ignore:
                            done?(false)
                        case .updateComplicationsOnly:
                            guard let state = normalizedState else {
                                done?(false)
                                return
                            }
                            let effectiveReply = self.mergingPreservedPalette2IfNeeded(
                                reply: reply,
                                printerName: currentPrinterName,
                                preserveMissingPalette2: isBackground || isPartial
                            )
                            let completion = effectiveReply["completion"] as? Double ?? 0
                            let palette2LastPing = effectiveReply["palette2LastPing"] as? String
                            let palette2LastVariation = effectiveReply["palette2LastVariation"] as? String
                            let palette2MaxVariation = effectiveReply["palette2MaxVariation"] as? String
                            self.latestCompletion = completion
                            self.latestComplication = (
                                printerName: currentPrinterName,
                                state: state,
                                completion: completion,
                                palette2LastPing: palette2LastPing,
                                palette2LastVariation: palette2LastVariation,
                                palette2MaxVariation: palette2MaxVariation
                            )
                            for delegate in self.delegates {
                                delegate.updateComplications(
                                    printerName: currentPrinterName,
                                    printerState: state,
                                    completion: completion,
                                    palette2LastPing: palette2LastPing,
                                    palette2LastVariation: palette2LastVariation,
                                    palette2MaxVariation: palette2MaxVariation
                                )
                            }
                            done?(true)
                        case .updatePanel:
                            let effectiveReply = self.mergingPreservedPalette2IfNeeded(
                                reply: reply,
                                printerName: currentPrinterName,
                                preserveMissingPalette2: isBackground || isPartial
                            )
                            self.printerName = currentPrinterName
                            self.panelInfo = effectiveReply
                            self.lastRefresh = Date()

                            // Notify panel listeners that we have new panel information
                            for delegate in self.delegates {
                                delegate.panelInfoUpdate(printerName: currentPrinterName, panelInfo: effectiveReply)
                            }

                            // Update complications only if this reply actually won the complication gate
                            // (i.e. no newer reply/push with a usable complication state has applied).
                            if self.refreshGate.didApplyComplications(generation: generation),
                               let state = normalizedState {
                                let completion = effectiveReply["completion"] as? Double ?? 0
                                let palette2LastPing = effectiveReply["palette2LastPing"] as? String
                                let palette2LastVariation = effectiveReply["palette2LastVariation"] as? String
                                let palette2MaxVariation = effectiveReply["palette2MaxVariation"] as? String
                                self.latestCompletion = completion
                                self.latestComplication = (
                                    printerName: currentPrinterName,
                                    state: state,
                                    completion: completion,
                                    palette2LastPing: palette2LastPing,
                                    palette2LastVariation: palette2LastVariation,
                                    palette2MaxVariation: palette2MaxVariation
                                )
                                for delegate in self.delegates {
                                    delegate.updateComplications(
                                        printerName: currentPrinterName,
                                        printerState: state,
                                        completion: completion,
                                        palette2LastPing: palette2LastPing,
                                        palette2LastVariation: palette2LastVariation,
                                        palette2MaxVariation: palette2MaxVariation
                                    )
                                }
                            }
                            done?(true)
                        }
                    }
                }
            } else {
                self.printerName = nil
                self.panelInfo = nil
                self.lastRefresh = nil
                self.latestCompletion = nil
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
            if let printerName = info["printer"] as? String, let state = info["state"] as? String, let completion = info["completion"] as? Double {
                // Retrieve Palette 2 information if available
                let palette2LastPing: String? = info["palette2LastPing"] as? String
                let palette2LastVariation: String? = info["palette2LastVariation"] as? String
                let palette2MaxVariation: String? = info["palette2MaxVariation"] as? String
                if let defaultPrinter = PrinterManager.instance.defaultPrinter(),
                   PrinterManager.instance.name(printer: defaultPrinter) == printerName {
                    self.latestCompletion = completion
                    self.latestComplication = (
                        printerName: printerName,
                        state: state,
                        completion: completion,
                        palette2LastPing: palette2LastPing,
                        palette2LastVariation: palette2LastVariation,
                        palette2MaxVariation: palette2MaxVariation
                    )
                }
                for delegate in self.delegates {
                    delegate.updateComplications(printerName: printerName, printerState: state, completion: completion, palette2LastPing: palette2LastPing, palette2LastVariation: palette2LastVariation, palette2MaxVariation: palette2MaxVariation)
                }
            }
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
            self.latestCompletion = nil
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
            self.latestCompletion = nil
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

    private func mergingPreservedPalette2IfNeeded(
        reply: [String: Any],
        printerName: String,
        preserveMissingPalette2: Bool
    ) -> [String: Any] {
        guard preserveMissingPalette2,
              reply["error"] == nil,
              reply["palette2Cleared"] as? Bool != true,
              reply["palette2LastPing"] == nil,
              reply["palette2LastVariation"] == nil,
              reply["palette2MaxVariation"] == nil,
              let previous = latestComplication,
              previous.printerName == printerName else {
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
