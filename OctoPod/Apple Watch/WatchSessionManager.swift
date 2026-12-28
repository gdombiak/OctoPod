import Foundation
import UIKit
import WatchConnectivity

class WatchSessionManager: NSObject, WCSessionDelegate, CloudKitPrinterDelegate, OctoPrintSettingsDelegate {

    var printerManager: PrinterManager
    var octoprintClient: OctoPrintClient
    var defaultPrinterManager: DefaultPrinterManager!
    var session: WCSession?
    
    private var lastPushComplicationUpdate: Date?
    private var lastPushedCompletion: Double?
    
    init(printerManager: PrinterManager, cloudKitPrinterManager: CloudKitPrinterManager, octoprintClient: OctoPrintClient) {
        self.printerManager = printerManager
        self.octoprintClient = octoprintClient
        super.init()
        
        // Listen to changes to OctoPrint Settings
        octoprintClient.octoPrintSettingsDelegates.append(self)

        // Listen to iCloud changes. Printers may be modified from iPad and
        // when iPhone gets notified then we will reach and push to Apple Watch
        cloudKitPrinterManager.delegates.append(self)
    }

    func start() {
        if (WCSession.isSupported()) {
            session = WCSession.default
            
            session!.delegate = self
            session!.activate()
        } else {
            NSLog("WatchConnectivity is not supported on this device")
        }
    }
    
    // MARK: - Push information to Apple Watch

    /// Send printers information to Apple Watch
    func pushPrinters() {
        do {
            try getSession()?.updateApplicationContext(encodePrinters())
        }
        catch {
            NSLog("Failed to push printers as ApplicationContext. Error: \(error)")
        }
    }
    
    /// Send updated complication information to Apple Watch. Push is only done when printer changed state. Complications are also
    /// updated with a background refresh from the Apple Watch or when user opens Apple Watch app which results in fetching latest
    /// data.
    /// Push will be done only if Apple Watch has a complication installed. It will first be attempted via #transferCurrentComplicationUserInfo
    /// if there is still budget. If not the same information will be sent via updateApplicationContext as a fallback mechanism
    func updateComplications(
        printerName: String,
        printerState: String,
        completion: Double?,
        useBudget: Bool,
        isBackground: Bool = false,
        done: (() -> Void)? = nil
    ) {
        guard let session = getSession(), session.activationState == .activated else {
            done?()
            return
        }
        guard session.isComplicationEnabled else {
            NSLog("Complication not installed on Apple Watch")
            done?()
            return
        }
        buildComplicationPayload(printerName: printerName, printerState: printerState, completion: completion, isBackground: isBackground) { complicationRequest in
            defer {
                done?()
            }
            guard session.isComplicationEnabled else {
                NSLog("Complication not installed on Apple Watch")
                return
            }
            if useBudget && session.remainingComplicationUserInfoTransfers > 0 {
                // We can update complications using high priority #transferCurrentComplicationUserInfo
                session.transferCurrentComplicationUserInfo(complicationRequest)
                // Remember last time we requested to update complication
                self.lastPushComplicationUpdate = Date()
                self.lastPushedCompletion = completion
            } else {
                if useBudget {
                    NSLog("Out of budget so updating complications via #updateApplicationContext")
                } else {
                    NSLog("Requested to send complication update as low priority to not consume budget")
                }
                // We are out of budget so attempt updating complications this other way
                do {
                    try session.updateApplicationContext(complicationRequest)
                    // Remember last time we requested to update complication
                    self.lastPushComplicationUpdate = Date()
                    self.lastPushedCompletion = completion
                }
                catch {
                    NSLog("Failed to request WatchOS app to update context \(complicationRequest). Error: \(error)")
                }
            }
        }
    }

    /// Builds the Watch complication payload for `printerName`, fetching Palette 2 ping history
    /// on a dedicated REST client when the plugin is installed so background disconnects on the
    /// shared iPhone client cannot drop the push. When `isBackground` is true, bounds HTTP
    /// timeouts and disables `waitsForConnectivity` so iOS background execution finishes cleanly.
    internal func buildComplicationPayload(
        printerName: String,
        printerState: String,
        completion: Double?,
        isBackground: Bool = false,
        ready: @escaping ([String : Any]) -> Void
    ) {
        var info = ["printer": printerName, "state": printerState, "completion": completion ?? 0.0] as [String : Any]
        guard let lookup = makeDedicatedRESTClient(printerName: printerName, isBackground: isBackground), lookup.palette2PluginInstalled else {
            ready(["complications": info])
            return
        }
        if isBackground {
            lookup.restClient.timeoutIntervalForRequest = 3
            lookup.restClient.timeoutIntervalForResource = 5
        }
        // Gather Palette 2 ping stats using the dedicated client
        lookup.restClient.palette2PingHistory(plugin: Plugins.PALETTE_2) { (lastPing: (number: String, percent: String, variance: String)?, pingStats: (max: String, average: String, min: String)?, error: Error?, response: HTTPURLResponse) in
            if let lastPing = lastPing, let pingStats = pingStats {
                info["palette2LastPing"] = lastPing.percent
                info["palette2LastVariation"] = lastPing.variance
                info["palette2MaxVariation"] = pingStats.max
            }
            // Send data to Apple Watch with updated data including Palette 2 pings information
            ready(["complications": info])
        }
    }
    
    /// Printer is printing and made more progress so check if it is time to request complications to be updated. There is a daily budget on
    /// the Apple Watch for updating complications so we need to be carefull frequency for updating things. Not updating enough is also bad
    /// since users will find complications useless
    func optionalUpdateComplications(
        printerName: String,
        printerState: String,
        completion: Double,
        forceUpdate: Bool,
        isBackground: Bool = false,
        done: (() -> Void)? = nil
    ) {
        if let session = getSession(), session.activationState == .activated, session.isComplicationEnabled {
            if forceUpdate {
                // Check if progress is bigger by 10%
                if completion - (lastPushedCompletion ?? 0) > 10 {
                    // Request to update complications and use #transferCurrentComplicationUserInfo budget
                    updateComplications(printerName: printerName, printerState: printerState, completion: completion, useBudget: true, isBackground: isBackground, done: done)
                    return
                }
            } else {
                if let lastPushedDate = lastPushComplicationUpdate, let lastPushedCompletion = lastPushedCompletion {
                    let elapsedSeconds = Date().timeIntervalSince(lastPushedDate)
                    // Check if progress is bigger by 10% and it has been at least 10 minutes since last update (or we started a new print)
                    if (completion - lastPushedCompletion > 10 && elapsedSeconds >= 600) || completion < lastPushedCompletion {
                        // Request to update complications but without consuming #transferCurrentComplicationUserInfo budget
                        // since frequency of this type of updates could be high
                        updateComplications(printerName: printerName, printerState: printerState, completion: completion, useBudget: false, isBackground: isBackground, done: done)
                        return
                    }
                } else {
                    // No complication update has been sent yet (that we tracked) so start counting from this point
                    self.lastPushComplicationUpdate = Date()
                    self.lastPushedCompletion = completion
                }
            }
        }
        done?()
    }
    
    /// Tell the Apple Watch to use the specified content type when rendering complications. Dependeing on
    /// the complication, the content may not be rendered or may replace another text or may be appended
    /// - parameter contentType: Possible values are: defaultText, palette2LastPing, palette2LastVariation, palette2MaxVariation
    func updateComplicationsContentType(contentType: ComplicationContentType.Choice) {
        if let session = getSession(), session.activationState == .activated {
            let contentTypeRequest = ["complications:content_type" : "\(contentType)"]
            do {
                try session.updateApplicationContext(contentTypeRequest)
            }
            catch {
                NSLog("Failed to request WatchOS app to update context \(contentTypeRequest). Error: \(error)")
            }
        }
    }

    // MARK: - WCSessionDelegate
    
    /** Called when the session has completed activation. If session state is WCSessionActivationStateNotActivated there will be an error with more details. */
    public func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        
    }
    
    
    /** Called when the session can no longer be used to modify or add any new transfers and, all interactive messages will be cancelled, but delegate callbacks for background transfers can still occur. This will happen when the selected watch is being changed. */
    public func sessionDidBecomeInactive(_ session: WCSession) {
        
    }
    
    
    /** Called when all delegate callbacks for the previously selected watch has occurred. The session can be re-activated for the now selected watch using activateSession. */
    public func sessionDidDeactivate(_ session: WCSession) {
        
    }
    
    /** Called on the delegate of the receiver when the sender sends a message that expects a reply. Will be called on startup if the incoming message caused the receiver to launch. */
    public func session(_ session: WCSession, didReceiveMessage message: [String : Any], replyHandler: @escaping ([String : Any]) -> Void) {
        if message["printers"] != nil {
            replyHandler(encodePrinters())
        } else if let printerName = message["panel_info"] as? String {
            let isBackground = (message["background"] as? Bool)
                ?? (message["background"] as? NSNumber)?.boolValue
                ?? false
            panel_info(printerName: printerName, isBackground: isBackground, replyHandler: replyHandler)
        } else if let camera = message["camera_take"] as? Dictionary<String, Any> {
            camera_take(replyHandler, camera: camera)
        } else if let printerName = message["pause_job"] as? String {
            pause_job(printerName: printerName, replyHandler: replyHandler)
        } else if let printerName = message["resume_job"] as? String {
            resume_job(printerName: printerName, replyHandler: replyHandler)
        } else if let printerName = message["cancel_job"] as? String {
            cancel_job(printerName: printerName, replyHandler: replyHandler)
        } else {
            // Unkown request was received
            let reply = ["unknown" : ""]
            replyHandler(reply)
            NSLog("Unknown request for a response was received: \(message)")
        }
    }
    
    /** Called on the delegate of the receiver. Will be called on startup if an applicationContext is available. */
    public func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String : Any]) {
        if applicationContext["selected_printer"] != nil {
            // Apple Watch marked a printer as the new selected on
            changeDefaultPrinter(printerName: applicationContext["selected_printer"] as! String)
        }
    }

    // MARK: - CloudKitPrinterDelegate
    
    func printersUpdated() {
        pushPrinters()
    }
    
    // MARK: - OctoPrintSettingsDelegate
    
    func cameraOrientationChanged(newOrientation: UIImage.Orientation) {
        pushPrinters()
    }
    
    func cameraPathChanged(streamUrl: String) {
        pushPrinters()
    }
    
    func camerasChanged(camerasURLs: Array<String>) {
        pushPrinters()
    }

    // MARK: - Commands private functions
    
    fileprivate func changeDefaultPrinter(printerName: String) {
        if let printer = printerManager.getPrinterByName(name: printerName) {
            defaultPrinterManager.changeToDefaultPrinter(printer: printer, updateWatch: false, connect: true)
            // If not running in foreground then disconnect websocket
            // For some reason even if app is in background websocket remains open
            // and received data which potentially consumes cellular data
            DispatchQueue.main.async {
                if UIApplication.shared.applicationState != .active {
                    self.octoprintClient.disconnectFromServer()
                }
            }
        }
    }

    fileprivate func panel_info(printerName: String, isBackground: Bool = false, replyHandler: @escaping ([String : Any]) -> Void) {
        // iOS app and Apple Watch may be working on different printers.
        // No need to force synch for this operation. If we do then a user that quickly
        // switches between printers from the iOS app may end up with the wrong printer since
        // the Apple Watch might be slow at getting the notification and it will ask for panel information
        // of a no longer selected printer and we do not want to revert it back to the old one. To prevent
        // all this problem we allow out-of-sync-selected printer for this operation only

        let backgroundBudget: TimeInterval = 6
        let backgroundMinimumStep: TimeInterval = 1.5
        let startedAt = isBackground ? Date() : nil

        guard let lookup = makeDedicatedRESTClient(printerName: printerName, isBackground: isBackground) else {
            replyHandler([
                "error": NSLocalizedString("No printer", comment: ""),
                "errorCode": "printer_not_found"
            ])
            return
        }

        let printerURL = lookup.printerURL
        let restClient = lookup.restClient
        let sharedNozzle = lookup.sharedNozzle
        let palette2PluginInstalled = lookup.palette2PluginInstalled

        let applyRemainingBudget: () -> Bool = {
            guard let startedAt else {
                return true
            }
            let elapsed = max(0, Date().timeIntervalSince(startedAt))
            let remaining = backgroundBudget - elapsed
            guard remaining >= backgroundMinimumStep else {
                return false
            }
            restClient.timeoutIntervalForRequest = min(3, remaining)
            restClient.timeoutIntervalForResource = min(4, remaining)
            return true
        }

        guard applyRemainingBudget() else {
            replyHandler(["error": NSLocalizedString("Connection failed", comment: "")])
            return
        }

        // Execute request
        restClient.currentJobInfo { (result: NSObject?, error: Error?, response :HTTPURLResponse) in
            if let error = error {
                replyHandler(["error": error.localizedDescription])
            } else if let result = result as? Dictionary<String, Any> {
                var reply: [String : Any] = [:]
                if let state = result["state"] as? String {
                    reply["state"] = state
                }
                if let progress = result["progress"] as? Dictionary<String, Any> {
                    if let completion = progress["completion"] as? Double {
                        reply["completion"] = completion
                    }
                    if let printTimeLeft = progress["printTimeLeft"] as? Int {
                        reply["printTimeLeft"] = printTimeLeft
                    } else if let _ = progress["printTime"] as? Int {
                        reply["printTimeLeft"] = NSLocalizedString("Still stabilizing", comment: "Print time is being calculated")
                    }
                }

                guard applyRemainingBudget() else {
                    if !palette2PluginInstalled {
                        reply["palette2Cleared"] = true
                    }
                    replyHandler(reply)
                    return
                }

                // Gather now info about printer (paused/printing/temps)
                restClient.printerState { (result: NSObject?, error: Error?, response: HTTPURLResponse) in
                    if let json = result as? NSDictionary {
                        let event = CurrentStateEvent(printerURL: printerURL)
                        if let state = json["state"] as? NSDictionary {
                            event.parseState(state: state)

                            if event.paused == true {
                                reply["printer"] = "paused"
                            } else if event.printing  == true {
                                reply["printer"] = "printing"
                            } else if event.operational == true {
                                reply["printer"] = "operational"
                            }                            
                        }
                        if let temps = json["temperature"] as? NSDictionary {
                            event.parseTemps(temp: temps, sharedNozzle: sharedNozzle)

                            if let bedTemp = event.bedTempActual {
                                reply["bedTemp"] = bedTemp
                            }
                            if let toolTemp = event.tool0TempActual {
                                reply["tool0Temp"] = toolTemp
                            }
                            if let toolTemp = event.tool1TempActual {
                                reply["tool1Temp"] = toolTemp
                            }
                            if let toolTemp = event.tool2TempActual {
                                reply["tool2Temp"] = toolTemp
                            }
                            if let toolTemp = event.tool3TempActual {
                                reply["tool3Temp"] = toolTemp
                            }
                            if let toolTemp = event.tool4TempActual {
                                reply["tool4Temp"] = toolTemp
                            }
                            if let chamberTemp = event.chamberTempActual {
                                reply["chamberTemp"] = chamberTemp
                            }
                        }
                    }
                    
                    // Gather now Palette 2 pings stats
                    if palette2PluginInstalled && applyRemainingBudget() {
                        restClient.palette2PingHistory(plugin: Plugins.PALETTE_2) { (lastPing: (number: String, percent: String, variance: String)?, pingStats: (max: String, average: String, min: String)?, error: Error?, response: HTTPURLResponse) in
                            if let lastPing = lastPing, let pingStats = pingStats {
                                reply["palette2LastPing"] = lastPing.percent
                                reply["palette2LastVariation"] = lastPing.variance
                                reply["palette2MaxVariation"] = pingStats.max
                            } else if error == nil && response.statusCode == 200 {
                                reply["palette2Cleared"] = true
                            }
                            // Send reply back to Apple Watch with results
                            replyHandler(reply)
                        }
                        
                    } else {
                        if !palette2PluginInstalled {
                            reply["palette2Cleared"] = true
                        }
                        // Send reply back to Apple Watch with results
                        replyHandler(reply)
                    }
                }
            } else {
                if response.statusCode == 403 {
                    // Bad API Keys
                    replyHandler(["error": NSLocalizedString("Incorrect API Key", comment: "")])
                } else {
                    let message = String(format: NSLocalizedString("HTTP Request error", comment: "HTTP Request error info"), response.statusCode)
                    replyHandler(["error": message])
                }
            }
        }
    }
    
    fileprivate func camera_take(_ replyHandler: @escaping ([String : Any]) -> Void, camera: Dictionary<String, Any>) {
        if let url = camera["url"] as? String, let cameraId = camera["cameraId"] as? String {
            if let cameraURL = URL(string: url) {
                let screenWidth = camera["width"] as! Int
                let username = camera["username"] as? String
                let password = camera["password"] as? String
                let headers = camera["headers"] as? String
                let preemptive = camera["preemptive"] as! Bool
                var imageOrientation = UIImage.Orientation.up
                if let orientation = camera["orientation"] as? Int {
                    imageOrientation = UIImage.Orientation(rawValue: orientation)!
                }

                let completion = { (image: UIImage?, errorMessage: String?) in
                    if let image = image {
                        var newImage: UIImage = image
                        DispatchQueue.main.async {
                            // Resize image to save space
                            if let resizedImage = image.resizeWithWidth(width: CGFloat(screenWidth - 10)) {
                                newImage = resizedImage
                            } else {
                                NSLog("Failed to reduce image size")
                            }
                            // Save image to file with quality 80% to further reduce size. (Eg: 300KB -> 48K)
                            if let data = newImage.jpegData(compressionQuality: 0.80) {
                                if let fileURL = self.session?.watchDirectoryURL?.appendingPathComponent(UUID().uuidString) {
                                    do {
                                        try data.write(to: fileURL)
                                        // cameraId is an opaque string. Older watches send the index ("0").
                                        // Newer watches send a per-request token. Echo it unchanged.
                                        self.session?.transferFile(fileURL, metadata: ["cameraId": cameraId])
                                        // Send back confirmation that image file was created (DO WE NEED THIS)
                                        replyHandler(["done": ""])
                                    }
                                    catch {
                                        NSLog("Failed to save JPEG file. Error: \(error)")
                                        let message = NSLocalizedString("Failed to save JPEG file", comment: "")
                                        replyHandler(["error": message, "retry": true])
                                    }
                                    
                                } else {
                                    NSLog("WARNING - watchDirectoryURL seems to be NIL")
                                    let message = NSLocalizedString("Failed to save JPEG file", comment: "")
                                    replyHandler(["error": message, "retry": true])
                                }
                            } else {
                                let message = NSLocalizedString("Failed to save JPEG file", comment: "")
                                replyHandler(["error": message, "retry": true])
                            }
                        }
                    } else if let errorMessage = errorMessage {
                        // No image so reply is an error
                        replyHandler(["error": errorMessage])
                    }
                }
                
                CameraUtils.shared.renderImage(cameraURL: cameraURL, imageOrientation: imageOrientation, username: username, password: password, headers: headers, preemptive: preemptive, timeoutInterval: nil, completion: completion)
            } else {
                NSLog("Invalid camera URL: \(url)")
                let message = NSLocalizedString("Invalid camera URL", comment: "")
                replyHandler(["error": message])
            }
        }
    }
    
    fileprivate func pause_job(printerName: String, replyHandler: @escaping ([String : Any]) -> Void) {
        performJobCommand(printerName: printerName, replyHandler: replyHandler) { client, callback in
            client.pauseCurrentJob(callback: callback)
        }
    }

    fileprivate func resume_job(printerName: String, replyHandler: @escaping ([String : Any]) -> Void) {
        performJobCommand(printerName: printerName, replyHandler: replyHandler) { client, callback in
            client.resumeCurrentJob(callback: callback)
        }
    }

    fileprivate func cancel_job(printerName: String, replyHandler: @escaping ([String : Any]) -> Void) {
        performJobCommand(printerName: printerName, replyHandler: replyHandler) { client, callback in
            client.cancelCurrentJob(callback: callback)
        }
    }

    private func performJobCommand(
        printerName: String,
        replyHandler: @escaping ([String: Any]) -> Void,
        command: (OctoPrintRESTClient, @escaping (Bool, Error?, HTTPURLResponse) -> Void) -> Void
    ) {
        // Watch requests carry a display name. An ambiguous name must never run a job command.
        let context = printerManager.safePrivateContext()
        let client = context.performAndWait { () -> OctoPrintRESTClient? in
            let matches = printerManager.getPrinters(context: context).filter { $0.name == printerName }
            guard matches.count == 1, let printer = matches.first else { return nil }
            // The app's shared client can disconnect in the background or switch printers.
            return makeRESTClient(for: printer)
        }
        guard let client else {
            replyHandler(["error": NSLocalizedString("No printer", comment: "")])
            return
        }
        command(client) { requested, error, response in
            if requested {
                replyHandler(["": ""])
            } else {
                replyHandler(["error": error?.localizedDescription ?? "HTTP \(response.statusCode)"])
            }
        }
    }

    // MARK: - Private functions
    
    fileprivate func getSession() -> WCSession? {
        if let session = session {
            // Check that Apple Watch is paired and app is installed
            if !session.isPaired {
                print("Apple Watch is not paired")
            } else if !session.isWatchAppInstalled {
                print("WatchKit app is not installed")
            } else {
                return session
            }
        }
        return nil
    }
    
    private func makeDedicatedRESTClient(
        printerName: String,
        isBackground: Bool = false
    ) -> (printerURL: String, restClient: OctoPrintRESTClient, sharedNozzle: Bool, palette2PluginInstalled: Bool)? {
        let context = printerManager.safePrivateContext()
        return context.performAndWait {
            // Prefer the iPhone's selected printer when names collide, while always building a
            // dedicated REST client immune to background disconnects on the shared iPhone client.
            let printer: Printer?
            if let defaultPrinter = printerManager.getDefaultPrinter(context: context), defaultPrinter.name == printerName {
                printer = defaultPrinter
            } else {
                printer = printerManager.getPrinterByName(context: context, name: printerName)
            }
            guard let printer else {
                return nil
            }
            let client = makeRESTClient(for: printer)
            if isBackground {
                client.waitsForConnectivity = false
            }
            return (
                printerURL: printer.objectID.uriRepresentation().absoluteString,
                restClient: client,
                sharedNozzle: printer.sharedNozzle,
                palette2PluginInstalled: printer.palette2Installed
            )
        }
    }

    private func makeRESTClient(for printer: Printer) -> OctoPrintRESTClient {
        let client = OctoPrintRESTClient()
        client.connectToServer(serverURL: printer.hostname, apiKey: printer.apiKey, username: printer.username, password: printer.password, headers: printer.headers, preemptive: printer.preemptiveAuthentication())
        return client
    }
    
    fileprivate func encodePrinters() -> [String: [[String : Any]]] {
        var printers: [[String : Any]] = []
        let newObjectContext = printerManager.safePrivateContext()
        newObjectContext.performAndWait {
            for printer in printerManager.getPrinters(context: newObjectContext) {
                var printerDic = ["position": printer.position, "name": printer.name, "hostname": printer.hostname, "apiKey": printer.apiKey, "isDefault": printer.defaultPrinter, "preemptive": printer.preemptiveAuthentication()] as [String : Any]
                if let username = printer.username {
                    printerDic["username"] = username
                }
                if let password = printer.password {
                    printerDic["password"] = password
                }
                if let cameras = printer.getMultiCameras(), !cameras.isEmpty {
                    // MultiCam plugin is installed so show all cameras
                    var camerasArray: Array<Dictionary<String, Any>> = []
                    for multiCamera in cameras {
                        var cameraURL: String
                        var cameraOrientation: Int
                        let url = multiCamera.cameraURL
                        if url == printer.getStreamPath() {
                            // This is camera hosted by OctoPrint so respect orientation
                            cameraURL = CameraUtils.shared.absoluteURL(hostname: printer.hostname, streamUrl: url)
                            cameraOrientation = Int(printer.cameraOrientation)
                        } else {
                            if url.starts(with: "/") {
                                // Another camera hosted by OctoPrint so build absolute URL
                                cameraURL = CameraUtils.shared.absoluteURL(hostname: printer.hostname, streamUrl: url)
                            } else {
                                // Use absolute URL to render camera
                                cameraURL = url
                            }
                            cameraOrientation = Int(multiCamera.cameraOrientation) // Respect orientation defined by MultiCamera plugin
                        }
                        let cameraDic = ["url" : cameraURL, "orientation": cameraOrientation] as [String : Any]
                        camerasArray.append(cameraDic)
                    }
                    printerDic["cameras"] = camerasArray
                } else {
                    // MultiCam plugin is not installed so just show default camera
                    let cameraURL = CameraUtils.shared.absoluteURL(hostname: printer.hostname, streamUrl: printer.getStreamPath())
                    let cameraOrientation = Int(printer.cameraOrientation)
                    let cameraDic = ["url" : cameraURL, "orientation": cameraOrientation] as [String : Any]
                    printerDic["cameras"] = [cameraDic]
                }
                printers.append(printerDic)
            }
        }

//        NSLog("Encoded printers: \(["printers" : printers])")
        
        return ["printers" : printers]
    }    
}
