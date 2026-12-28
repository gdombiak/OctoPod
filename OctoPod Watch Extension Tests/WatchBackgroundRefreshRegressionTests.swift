import ClockKit
import ObjectiveC.runtime
import WatchConnectivity
import WatchKit
import XCTest
@testable import OctoPod_Watch_Extension

/// Regression tests covering Watch complication replay and Palette 2 preservation
/// across background and job-only refreshes.
final class WatchBackgroundRefreshRegressionTests: XCTestCase {
    private var servers: [WatchLoopbackHTTPServer] = []

    override func tearDown() {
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

    func testJobOnlyBackgroundRefreshKeepsPreviousPalette2ComplicationStats() throws {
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
        XCTAssertEqual(
            snapshot.palette2LastPing,
            "99.0%",
            "A background job reply without Palette 2 keys must keep the last known ping stats"
        )
    }

    func testComplicationKeepsPalette2WhenPhoneReturnsFullPanelWithoutPingStats() throws {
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
        XCTAssertEqual(snapshot.palette2LastPing, "99.0%", "A skipped Palette 2 fetch should keep the last known ping")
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
        PrinterManager.instance.updatePrinters(printers: printers)
        OctoPrintClient.instance.configure()
        waitUntil(timeout: 8) {
            PanelManager.instance.latestCompletion != nil || PanelManager.instance.panelInfo != nil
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
