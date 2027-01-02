import ClockKit
import ObjectiveC.runtime
import WatchConnectivity
import WatchKit
import XCTest
@testable import OctoPod_Watch_Extension

/// Regression tests covering Watch complication replay and Palette 2 updates
/// across background and job-only refreshes.
final class WatchBackgroundRefreshRegressionTests: XCTestCase {
    private var servers: [WatchLoopbackHTTPServer] = []
    private var originalSession: WCSession?

    override func setUp() {
        super.setUp()
        originalSession = WatchSessionManager.instance.session
        WatchSessionManager.instance.session = nil
    }

    override func tearDown() {
        WatchSessionManager.instance.session = originalSession
        originalSession = nil
        servers.forEach { $0.stop() }
        servers.removeAll()
        super.tearDown()
    }

    func testComplicationControllerInitReplaysJobOnlyBackgroundRefresh() throws {
        let server = try makeJobServer(completion: 10.0)
        installPrinters([printer(named: "Watch A", server: server)])
        waitUntil(timeout: 8) { PanelManager.instance.panelInfo?["completion"] as? Double == 10.0 }

        removeComplicationControllers()
        server.reply = { _, target, _ in
            if target == "/api/job" {
                return WatchLoopbackHTTPResponse(
                    status: 200,
                    body: "{\"state\":\"Printing\",\"progress\":{\"completion\":42.5,\"printTimeLeft\":120}}"
                )
            }
            return WatchLoopbackHTTPResponse(status: 404, body: "")
        }

        let refreshed = expectation(description: "job-only background refresh finished")
        PanelManager.instance.refresh(forceRefresh: true, isBackground: true) { _ in
            refreshed.fulfill()
        }
        wait(for: [refreshed], timeout: 5)

        XCTAssertEqual(PanelManager.instance.latestCompletion, 42.5)
        XCTAssertEqual(
            PanelManager.instance.panelInfo?["completion"] as? Double,
            10.0,
            "A job-only background reply updates complications without refreshing panelInfo"
        )

        let controller = ComplicationController()
        defer { PanelManager.instance.remove(panelManagerDelegate: controller) }
        let snapshot = complicationSnapshot(from: controller)
        XCTAssertEqual(snapshot.printerName, "Watch A")
        XCTAssertEqual(snapshot.state, "Printing")
        XCTAssertEqual(
            snapshot.completion,
            42.5,
            "A ComplicationController created after a job-only background refresh must show the latest completion"
        )
    }

    func testQueuedPalette2PushIsReplacedByNextJobOnlyBackgroundRefresh() throws {
        removeComplicationControllers()
        let server = try makeJobServer(completion: 55.0)
        installPrinters([printer(named: "Palette Watch", server: server)])

        let controller = ComplicationController()
        defer { PanelManager.instance.remove(panelManagerDelegate: controller) }
        controller.updateComplicationsContentType(contentType: "palette2LastPing")
        PanelManager.instance.updateComplications(info: [
            "printer": "Palette Watch",
            "state": "Printing",
            "completion": 40.0,
            "palette2LastPing": "99.0%",
            "palette2LastVariation": "1.2%",
            "palette2MaxVariation": "2.4%"
        ])
        waitUntil { self.complicationSnapshot(from: controller).palette2LastPing == "99.0%" }

        let refreshed = expectation(description: "job-only background refresh finished")
        PanelManager.instance.refresh(forceRefresh: true, isBackground: true) { _ in
            refreshed.fulfill()
        }
        wait(for: [refreshed], timeout: 5)

        let snapshot = complicationSnapshot(from: controller)
        XCTAssertEqual(snapshot.completion, 55.0)
        XCTAssertNil(snapshot.palette2LastPing)
        XCTAssertNil(PanelManager.instance.latestComplication?.palette2LastVariation)
        XCTAssertNil(PanelManager.instance.latestComplication?.palette2MaxVariation)
    }

    func testStatusOnlyPushReplacesPreviousPalette2Push() throws {
        let server = try makeJobServer(completion: 10)
        let printerName = "Palette push printer"
        installPrinters([printer(named: printerName, server: server)])
        removeComplicationControllers()
        let controller = ComplicationController()
        defer { PanelManager.instance.remove(panelManagerDelegate: controller) }

        PanelManager.instance.updateComplications(info: [
            "printer": printerName, "state": "Printing", "completion": 40.0,
            "palette2LastPing": "99.0%", "palette2LastVariation": "1.2%", "palette2MaxVariation": "2.4%"
        ])
        XCTAssertEqual(complicationSnapshot(from: controller).palette2LastPing, "99.0%")

        PanelManager.instance.updateComplications(info: [
            "printer": printerName, "state": "Paused", "completion": 40.0
        ])
        XCTAssertEqual(complicationSnapshot(from: controller).state, "Paused")
        XCTAssertNil(complicationSnapshot(from: controller).palette2LastPing)
        XCTAssertNil(PanelManager.instance.latestComplication?.palette2LastVariation)
        XCTAssertNil(PanelManager.instance.latestComplication?.palette2MaxVariation)
    }

    func testFullPanelReplyWithoutPingStatsClearsPreviousPalette2() throws {
        let server = try makeJobServer(completion: 40.0)
        let printerName = "Phone Palette printer"
        installPrinters([printer(named: printerName, server: server)])
        removeComplicationControllers()

        let controller = ComplicationController()
        defer { PanelManager.instance.remove(panelManagerDelegate: controller) }
        let stub = try PanelInfoSessionStub { message, reply, _ in
            XCTAssertEqual(message["panel_info"] as? String, printerName)
            let isBackground = message["background"] as? Bool == true
            var payload: [String: Any] = [
                "printer": "printing", "state": "Printing", "bedTemp": 60.0,
                "completion": isBackground ? 88.0 : 40.0, "printTimeLeft": isBackground ? 90 : 120
            ]
            if !isBackground {
                payload["palette2LastPing"] = "99.0%"
                payload["palette2LastVariation"] = "1.2%"
                payload["palette2MaxVariation"] = "2.4%"
            }
            // The background payload has the same fields as the real phone reply
            // in testBackgroundPanelInfoSkipsPalette2WhenPriorRequestsConsumeWatchBudget.
            reply?(payload as NSDictionary)
        }
        defer { stub.restore() }

        refreshPanel(isBackground: false)
        XCTAssertEqual(complicationSnapshot(from: controller).palette2LastPing, "99.0%")

        refreshPanel(isBackground: true)
        XCTAssertEqual(PanelManager.instance.panelInfo?["bedTemp"] as? Double, 60.0)
        let snapshot = complicationSnapshot(from: controller)
        XCTAssertEqual(snapshot.completion, 88.0)
        XCTAssertNil(snapshot.palette2LastPing)
        XCTAssertNil(PanelManager.instance.panelInfo?["palette2LastPing"])
        XCTAssertNil(PanelManager.instance.panelInfo?["palette2LastVariation"])
        XCTAssertNil(PanelManager.instance.panelInfo?["palette2MaxVariation"])
    }

    func testBackgroundJobReplyUpdatesComplicationAfterForegroundConnectionError() throws {
        let server = try makeJobServer(completion: 10)
        let printerName = "Watch with intermittent phone connection"
        installPrinters([printer(named: printerName, server: server)])
        removeComplicationControllers()
        let controller = ComplicationController()
        defer { PanelManager.instance.remove(panelManagerDelegate: controller) }

        let jobRequested = expectation(description: "Watch requests the job directly while the phone is unreachable")
        let releaseJobReply = DispatchSemaphore(value: 0)
        defer { releaseJobReply.signal() }
        server.reply = { method, target, _ in
            XCTAssertEqual(method, "GET")
            XCTAssertEqual(target, "/api/job")
            jobRequested.fulfill()
            guard releaseJobReply.wait(timeout: .now() + 5) == .success else { return nil }
            return WatchLoopbackHTTPResponse(
                status: 200,
                body: #"{"state":"Printing","progress":{"completion":70.0,"printTime":360,"printTimeLeft":120}}"#
            )
        }

        let backgroundFinished = expectation(description: "Background reply updates the complication")
        PanelManager.instance.refresh(forceRefresh: true, isBackground: true) { applied in
            XCTAssertTrue(applied)
            backgroundFinished.fulfill()
        }
        wait(for: [jobRequested], timeout: 3)

        // The phone is reachable by the time the user opens Panel, but its request fails first.
        let phoneError = "The request timed out."
        let phone = try PanelInfoSessionStub { message, reply, _ in
            XCTAssertEqual(message["panel_info"] as? String, printerName)
            XCTAssertNil(message["background"])
            reply?(["error": phoneError])
        }
        defer { phone.restore() }
        refreshPanel(isBackground: false)
        XCTAssertEqual(PanelManager.instance.panelInfo?["error"] as? String, phoneError)
        let panelRefresh = PanelManager.instance.lastRefresh
        XCTAssertEqual(complicationSnapshot(from: controller).completion, 10)

        releaseJobReply.signal()
        wait(for: [backgroundFinished], timeout: 5)
        XCTAssertEqual(complicationSnapshot(from: controller).completion, 70)
        XCTAssertEqual(PanelManager.instance.panelInfo?["error"] as? String, phoneError)
        XCTAssertEqual(PanelManager.instance.lastRefresh, panelRefresh)
    }

    func testOlderPartialRefreshCannotClearNewerPanelPings() throws {
        let server = try makeJobServer(completion: 10)
        let printerName = "Watch with overlapping Palette 2 refreshes"
        installPrinters([printer(named: printerName, server: server)])

        let backgroundRequested = expectation(description: "Background request is in flight")
        var sendBackgroundReply: PanelInfoSessionStub.Reply?
        let phone = try PanelInfoSessionStub { message, reply, _ in
            XCTAssertEqual(message["panel_info"] as? String, printerName)
            if message["background"] as? Bool == true {
                sendBackgroundReply = reply
                backgroundRequested.fulfill()
            } else {
                reply?([
                    "printer": "printing", "state": "Pausing", "completion": 43.0,
                    "palette2LastPing": "99.0%", "palette2LastVariation": "1.2%",
                    "palette2MaxVariation": "2.4%"
                ])
            }
        }
        defer { phone.restore() }

        let backgroundFinished = expectation(description: "Older job-only reply updates the complication")
        PanelManager.instance.refresh(forceRefresh: true, isBackground: true) { applied in
            XCTAssertTrue(applied)
            backgroundFinished.fulfill()
        }
        wait(for: [backgroundRequested], timeout: 5)

        refreshPanel(isBackground: false)
        XCTAssertEqual(PanelManager.instance.panelInfo?["palette2LastPing"] as? String, "99.0%")
        let panelRefresh = try XCTUnwrap(PanelManager.instance.lastRefresh)

        try XCTUnwrap(sendBackgroundReply)(["state": "Printing", "completion": 42.0])
        wait(for: [backgroundFinished], timeout: 5)

        XCTAssertEqual(PanelManager.instance.latestCompletion, 42)
        XCTAssertEqual(PanelManager.instance.lastRefresh, panelRefresh)
        XCTAssertEqual(PanelManager.instance.panelInfo?["state"] as? String, "Pausing")
        XCTAssertEqual(PanelManager.instance.panelInfo?["palette2LastPing"] as? String, "99.0%")
        XCTAssertEqual(PanelManager.instance.panelInfo?["palette2LastVariation"] as? String, "1.2%")
        XCTAssertEqual(PanelManager.instance.panelInfo?["palette2MaxVariation"] as? String, "2.4%")
    }

    func testLiveWatchRefreshUpdatesComplicationAfterQueuedPhoneStatusPush() throws {
        let server = try makeJobServer(completion: 10)
        let printerName = "Watch receiving print completion"
        installPrinters([printer(named: printerName, server: server)])
        removeComplicationControllers()
        let controller = ComplicationController()
        defer { PanelManager.instance.remove(panelManagerDelegate: controller) }

        let panelRequested = expectation(description: "Phone has started the foreground request")
        var sendPanelReply: PanelInfoSessionStub.Reply?
        let phone = try PanelInfoSessionStub { message, reply, _ in
            XCTAssertEqual(message["panel_info"] as? String, printerName)
            sendPanelReply = reply
            panelRequested.fulfill()
        }
        defer { phone.restore() }
        let finished = expectation(description: "The foreground reply updates the Panel and complication")
        PanelManager.instance.refresh(forceRefresh: true) { applied in
            XCTAssertTrue(applied)
            finished.fulfill()
        }
        wait(for: [panelRequested], timeout: 5)

        // WatchConnectivity delivers a queued update from before the print finished.
        WatchSessionManager.instance.session(WCSession.default, didReceiveUserInfo: [
            "complications": ["printer": printerName, "state": "Printing", "completion": 85.0]
        ])
        XCTAssertEqual(complicationSnapshot(from: controller).state, "Printing")
        XCTAssertEqual(complicationSnapshot(from: controller).completion, 85)

        try XCTUnwrap(sendPanelReply)(["state": "Operational", "printer": "operational", "completion": 100.0])
        wait(for: [finished], timeout: 5)
        XCTAssertEqual(PanelManager.instance.panelInfo?["state"] as? String, "Operational")
        XCTAssertEqual(PanelManager.instance.panelInfo?["completion"] as? Double, 100)
        XCTAssertEqual(complicationSnapshot(from: controller).state, "Operational")
        XCTAssertEqual(complicationSnapshot(from: controller).completion, 100)
    }

    func testFullPanelRefreshReplacesLatePalette2PushFromPreviousPrint() throws {
        let server = try makeJobServer(completion: 20)
        let printerName = "Watch with Palette 2"
        installPrinters([printer(named: printerName, server: server)])
        removeComplicationControllers()
        let controller = ComplicationController()
        defer { PanelManager.instance.remove(panelManagerDelegate: controller) }

        let phone = try PanelInfoSessionStub { message, reply, _ in
            XCTAssertEqual(message["panel_info"] as? String, printerName)
            let isBackground = message["background"] as? Bool == true
            reply?([
                "state": "Printing", "printer": "printing", "bedTemp": 63.0,
                "completion": isBackground ? 4.0 : 2.0, "printTime": isBackground ? 48 : 24
            ])
        }
        defer { phone.restore() }
        refreshPanel(isBackground: false)
        XCTAssertEqual(complicationSnapshot(from: controller).completion, 2)
        XCTAssertNil(complicationSnapshot(from: controller).palette2LastPing)

        // WatchConnectivity can deliver an older update after the first refresh of the new print.
        WatchSessionManager.instance.session(WCSession.default, didReceiveUserInfo: ["complications": [
            "printer": printerName, "state": "Printing", "completion": 93.0,
            "palette2LastPing": "99.0%", "palette2LastVariation": "1.2%", "palette2MaxVariation": "2.4%"
        ]])
        XCTAssertEqual(complicationSnapshot(from: controller).palette2LastPing, "99.0%")

        refreshPanel(isBackground: true)
        XCTAssertEqual(complicationSnapshot(from: controller).completion, 4)
        XCTAssertNil(complicationSnapshot(from: controller).palette2LastPing)
        XCTAssertEqual(PanelManager.instance.panelInfo?["bedTemp"] as? Double, 63)
        XCTAssertNil(PanelManager.instance.panelInfo?["palette2LastPing"])
        XCTAssertNil(PanelManager.instance.panelInfo?["palette2LastVariation"])
        XCTAssertNil(PanelManager.instance.panelInfo?["palette2MaxVariation"])
    }

    func testDirectJobRefreshClearsPalette2StatsWhenSameFileIsReprinted() throws {
        let server = try makeJobServer(completion: 10)
        let printerName = "Watch with repeated print"
        installPrinters([printer(named: printerName, server: server)])
        removeComplicationControllers()
        let controller = ComplicationController()
        defer { PanelManager.instance.remove(panelManagerDelegate: controller) }

        do {
            let phone = try PanelInfoSessionStub { _, reply, _ in
                reply?([
                    "state": "Printing", "printer": "printing", "completion": 80.0, "printTime": 1_200,
                    "palette2LastPing": "99.0%", "palette2LastVariation": "1.2%", "palette2MaxVariation": "2.4%"
                ])
            }
            defer { phone.restore() }
            refreshPanel(isBackground: false)
            XCTAssertEqual(complicationSnapshot(from: controller).palette2LastPing, "99.0%")
        }

        let lastFullRefresh = try XCTUnwrap(PanelManager.instance.lastRefresh)
        // A new run of the same file can pass the previous run's progress before the Watch polls.
        server.reply = { _, target, _ in
            guard target == "/api/job" else { return WatchLoopbackHTTPResponse(status: 404, body: "") }
            return WatchLoopbackHTTPResponse(
                status: 200,
                body: #"{"state":"Printing","job":{"file":{"name":"part.gcode","path":"part.gcode","origin":"local"}},"progress":{"completion":84.0,"printTime":1300,"printTimeLeft":30}}"#
            )
        }
        refreshPanel(isBackground: true)
        XCTAssertEqual(PanelManager.instance.latestCompletion, 84)
        XCTAssertNil(complicationSnapshot(from: controller).palette2LastPing)
        XCTAssertEqual(PanelManager.instance.panelInfo?["completion"] as? Double, 80)
        XCTAssertEqual(PanelManager.instance.lastRefresh, lastFullRefresh)
        XCTAssertNil(PanelManager.instance.panelInfo?["palette2LastPing"])
        XCTAssertNil(PanelManager.instance.panelInfo?["palette2LastVariation"])
        XCTAssertNil(PanelManager.instance.panelInfo?["palette2MaxVariation"])
    }

    func testBackgroundPanelFetchUsesDirectHTTPWhenPhoneReportsMissingPrinter() throws {
        let server = try makeJobServer(completion: 10)
        let printerName = "Printer not yet synced to iPhone"
        installPrinters([printer(named: printerName, server: server)])

        let phone = try PanelInfoSessionStub { message, reply, _ in
            XCTAssertEqual(message["panel_info"] as? String, printerName)
            XCTAssertEqual(message["background"] as? Bool, true)
            reply?(["errorCode": "printer_not_found", "error": "No printer"])
        }
        defer { phone.restore() }
        server.reply = { _, target, _ in
            guard target == "/api/job" else { return WatchLoopbackHTTPResponse(status: 404, body: "") }
            return WatchLoopbackHTTPResponse(
                status: 200,
                body: #"{"state":"Printing","progress":{"completion":62.5,"printTime":300}}"#
            )
        }

        refreshPanel(isBackground: true)
        XCTAssertEqual(PanelManager.instance.latestCompletion, 62.5)
        XCTAssertEqual(PanelManager.instance.panelInfo?["completion"] as? Double, 10)
    }

    func testDirectHTTPFallbackUsesPrintTimeGeniusFlagAndUpdatesWhenFlagChanges() throws {
        let server = try WatchLoopbackHTTPServer()
        servers.append(server)
        server.reply = { _, target, _ in
            guard target == "/api/job" else { return WatchLoopbackHTTPResponse(status: 404, body: "") }
            return WatchLoopbackHTTPResponse(
                status: 200,
                body: #"{"state":"Printing","progress":{"completion":17.0,"printTime":210,"printTimeLeft":790}}"#
            )
        }

        // First install without printTimeGeniusInstalled (raw OctoPrint completion is preserved).
        installPrinters([printer(named: "Watch PTG", server: server)])
        XCTAssertEqual(PanelManager.instance.panelInfo?["completion"] as? Double ?? -1, 17.0, accuracy: 0.0001)

        // Updating the same printer with printTimeGeniusInstalled = true must not be ignored by samePrinters().
        var updatedPrinter = printer(named: "Watch PTG", server: server)
        updatedPrinter["printTimeGeniusInstalled"] = true
        PrinterManager.instance.updatePrinters(printers: [updatedPrinter])
        waitUntil(timeout: 8) {
            guard let completion = PanelManager.instance.panelInfo?["completion"] as? Double else { return false }
            return abs(completion - 21.0) < 0.0001
        }
        XCTAssertEqual(PanelManager.instance.latestCompletion ?? -1, 21.0, accuracy: 0.0001)
    }

    func testDirectHTTPFallbackUsesGeniusOriginBeforeFlagSync() throws {
        let server = try WatchLoopbackHTTPServer()
        servers.append(server)
        server.reply = { _, target, _ in
            guard target == "/api/job" else { return WatchLoopbackHTTPResponse(status: 404, body: "") }
            return WatchLoopbackHTTPResponse(
                status: 200,
                body: #"{"state":"Printing","progress":{"completion":17.0,"printTime":210,"printTimeLeft":790,"printTimeLeftOrigin":"genius"}}"#
            )
        }

        // Legacy Watch printer record without printTimeGeniusInstalled key still uses genius origin.
        installPrinters([printer(named: "Watch Genius Origin", server: server)])
        XCTAssertEqual(PanelManager.instance.panelInfo?["completion"] as? Double ?? -1, 21.0, accuracy: 0.0001)
    }

    private func refreshPanel(isBackground: Bool) {
        let refreshed = expectation(description: "Watch Panel receives the phone reply")
        PanelManager.instance.refresh(forceRefresh: true, isBackground: isBackground) { applied in
            XCTAssertTrue(applied)
            refreshed.fulfill()
        }
        wait(for: [refreshed], timeout: 5)
    }

    private func makeJobServer(completion: Double, delay: TimeInterval = 0) throws -> WatchLoopbackHTTPServer {
        let server = try WatchLoopbackHTTPServer()
        servers.append(server)
        server.reply = { _, target, _ in
            if delay > 0 {
                Thread.sleep(forTimeInterval: delay)
            }
            if target == "/api/job" {
                return WatchLoopbackHTTPResponse(
                    status: 200,
                    body: "{\"state\":\"Printing\",\"progress\":{\"completion\":\(completion),\"printTimeLeft\":120}}"
                )
            }
            return WatchLoopbackHTTPResponse(status: 404, body: "")
        }
        return server
    }

    private func printer(named name: String, server: WatchLoopbackHTTPServer, isDefault: Bool = true) -> [String: Any] {
        [
            "name": name,
            "hostname": "http://127.0.0.1:\(server.port)",
            "apiKey": "fixture",
            "isDefault": isDefault,
            "position": 0
        ]
    }

    private func installPrinters(_ printers: [[String: Any]]) {
        // Register the Panel listener before publishing the fixture, even on a cold test host.
        let panel = PanelManager.instance
        PrinterManager.instance.updatePrinters(printers: printers)
        OctoPrintClient.instance.configure()
        waitUntil(timeout: 8) {
            panel.panelInfo != nil
        }
        servers.forEach { $0.requests = [] }
    }

    private func removeComplicationControllers() {
        for delegate in PanelManager.instance.delegates {
            if let controller = delegate as? ComplicationController {
                PanelManager.instance.remove(panelManagerDelegate: controller)
            }
        }
    }

    private func complicationSnapshot(from controller: ComplicationController) -> (printerName: String?, state: String?, completion: Double?, palette2LastPing: String?) {
        let mirror = Mirror(reflecting: controller)
        func value<T>(_ label: String) -> T? {
            mirror.children.first { $0.label == label }?.value as? T
        }
        return (
            value("currentPrinterName"),
            value("currentPrinterState"),
            value("completion"),
            value("palette2LastPing")
        )
    }

    private func waitUntil(timeout: TimeInterval = 3, _ condition: @escaping () -> Bool) {
        let done = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
        wait(for: [done], timeout: timeout)
    }
}

// Stub only the phone transport so the real Watch refresh, cache, and complication
// code can run on an unpaired Watch simulator. Restore WCSession before the next test.
private final class PanelInfoSessionStub {
    typealias Reply = @convention(block) (NSDictionary) -> Void
    typealias Failure = @convention(block) (NSError) -> Void

    private let previousSession = WatchSessionManager.instance.session
    private let originals: [(method: Method, implementation: IMP)]

    init(send: @escaping (NSDictionary, Reply?, Failure?) -> Void) throws {
        let session = WCSession.default
        let sessionClass = type(of: session)
        let activation = try XCTUnwrap(class_getInstanceMethod(sessionClass, #selector(getter: WCSession.activationState)))
        let reachability = try XCTUnwrap(class_getInstanceMethod(sessionClass, #selector(getter: WCSession.isReachable)))
        let messaging = try XCTUnwrap(class_getInstanceMethod(sessionClass, #selector(WCSession.sendMessage(_:replyHandler:errorHandler:))))
        let activated: @convention(block) (WCSession) -> Int = { _ in WCSessionActivationState.activated.rawValue }
        let reachable: @convention(block) (WCSession) -> Bool = { _ in true }
        let sendMessage: @convention(block) (WCSession, NSDictionary, Reply?, Failure?) -> Void = { _, message, reply, failure in
            DispatchQueue.main.async {
                send(message, reply, failure)
            }
        }
        originals = [
            (activation, method_setImplementation(activation, imp_implementationWithBlock(activated))),
            (reachability, method_setImplementation(reachability, imp_implementationWithBlock(reachable))),
            (messaging, method_setImplementation(messaging, imp_implementationWithBlock(sendMessage)))
        ]
        WatchSessionManager.instance.session = session
    }

    func restore() {
        WatchSessionManager.instance.session = previousSession
        for (method, implementation) in originals {
            let stub = method_setImplementation(method, implementation)
            imp_removeBlock(stub)
        }
    }
}

final class WatchLoopbackHTTPServer {
    private let listenFD: Int32
    private let lock = NSLock()
    private var stopped = false
    private var recorded: [(method: String, target: String, body: String)] = []
    private var replyHandler: (String, String, String) -> WatchLoopbackHTTPResponse? = { _, _, _ in nil }
    let port: UInt16
    var onRequest: (() -> Void)?
    var reply: (String, String, String) -> WatchLoopbackHTTPResponse? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return replyHandler
        }
        set {
            lock.lock()
            replyHandler = newValue
            lock.unlock()
        }
    }
    var requests: [(method: String, target: String, body: String)] {
        get {
            lock.lock()
            defer { lock.unlock() }
            return recorded
        }
        set {
            lock.lock()
            recorded = newValue
            lock.unlock()
        }
    }

    init() throws {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        if fd < 0 {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout.size(ofValue: yes)))
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout.size(ofValue: yes)))
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if bound != 0 || listen(fd, 16) != 0 {
            close(fd)
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        var resolved = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &resolved) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &length)
            }
        }
        if named != 0 {
            close(fd)
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        listenFD = fd
        port = CFSwapInt16BigToHost(resolved.sin_port)
        Thread.detachNewThread { [weak self] in
            self?.acceptLoop()
        }
    }

    func stop() {
        lock.lock()
        stopped = true
        lock.unlock()
        close(listenFD)
    }

    private func acceptLoop() {
        while true {
            lock.lock()
            let shouldStop = stopped
            lock.unlock()
            if shouldStop { break }
            let client = accept(listenFD, nil, nil)
            if client < 0 { break }
            var yes: Int32 = 1
            setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout.size(ofValue: yes)))
            if let request = readRequest(client) {
                record(request)
                onRequest?()
                lock.lock()
                let handler = replyHandler
                lock.unlock()
                if let response = handler(request.method, request.target, request.body) {
                    write(response, to: client)
                }
            }
            close(client)
        }
    }

    private func record(_ request: (method: String, target: String, body: String)) {
        lock.lock()
        recorded.append(request)
        lock.unlock()
    }

    private func readRequest(_ fd: Int32) -> (method: String, target: String, body: String)? {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while data.range(of: Data("\r\n\r\n".utf8)) == nil {
            let count = buffer.withUnsafeMutableBytes { raw in
                recv(fd, raw.baseAddress!, raw.count, 0)
            }
            if count <= 0 { return nil }
            data.append(contentsOf: buffer.prefix(count))
        }
        guard let headerEnd = data.range(of: Data("\r\n\r\n".utf8)),
              let headerText = String(data: data.subdata(in: 0..<headerEnd.lowerBound), encoding: .utf8) else {
            return nil
        }
        let parts = headerText.components(separatedBy: "\r\n").first?.split(separator: " ").map(String.init) ?? []
        guard parts.count >= 2 else { return nil }
        return (parts[0], parts[1], "")
    }

    private func write(_ response: WatchLoopbackHTTPResponse, to fd: Int32) {
        let text = "HTTP/1.1 \(response.status) OK\r\nContent-Type: application/json\r\nContent-Length: \(response.body.utf8.count)\r\nConnection: close\r\n\r\n\(response.body)"
        let payload = Data(text.utf8)
        payload.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var sent = 0
            while sent < raw.count {
                let count = send(fd, base.advanced(by: sent), raw.count - sent, 0)
                if count <= 0 { break }
                sent += count
            }
        }
    }
}

struct WatchLoopbackHTTPResponse {
    var status: Int
    var body: String
}
