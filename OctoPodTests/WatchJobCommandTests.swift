import WatchConnectivity
import XCTest
@testable import OctoPod

final class WatchJobCommandTests: PrinterManagerTestCase {
    func testAmbiguousNameRejectsJobCommandWithoutContactingEitherPrinter() throws {
        let first = try makeServer()
        let second = try makeServer()
        defer {
            first.stop()
            second.stop()
        }
        try addPrinter(named: "Workshop", on: first, isDefault: true)
        try addPrinter(named: "Workshop", on: second)
        let manager = makeWatchSessionManager()

        let reply = send("pause_job", printer: "Workshop", to: manager)

        XCTAssertNotNil(reply["error"])
        XCTAssertTrue(first.requests.isEmpty)
        XCTAssertTrue(second.requests.isEmpty)
    }

    func testUniqueNameRunsEachJobCommandWithoutASharedConnection() throws {
        let selected = try makeServer()
        let requested = try makeServer()
        defer {
            selected.stop()
            requested.stop()
        }
        try addPrinter(named: "Selected on iPhone", on: selected, isDefault: true)
        try addPrinter(named: "Selected on Watch", on: requested)
        let manager = makeWatchSessionManager()
        XCTAssertFalse(manager.octoprintClient.octoPrintRESTClient.isConfigured())

        for command in ["pause_job", "resume_job", "cancel_job"] {
            let reply = send(command, printer: "Selected on Watch", to: manager)
            XCTAssertEqual(reply as? [String: String], ["": ""])
        }

        XCTAssertTrue(selected.requests.isEmpty)
        let requests = requested.requests
        XCTAssertEqual(requests.map(\.method), ["POST", "POST", "POST"])
        XCTAssertEqual(requests.map(\.target), ["/api/job", "/api/job", "/api/job"])
        let bodies = try requests.map { request in
            try XCTUnwrap(JSONSerialization.jsonObject(with: Data(request.body.utf8)) as? [String: String])
        }
        XCTAssertEqual(bodies, [
            ["command": "pause", "action": "pause"],
            ["command": "pause", "action": "resume"],
            ["command": "cancel"]
        ])
    }

    func testPanelInfoMissingPrinterStillRepliesInsteadOfHangingWatchBackgroundRefresh() throws {
        let manager = makeWatchSessionManager()

        let received = expectation(description: "panel_info missing printer reply")
        var result: [String: Any] = [:]
        manager.session(WCSession.default, didReceiveMessage: ["panel_info": "Missing Printer", "background": true]) { reply in
            result = reply
            received.fulfill()
        }

        wait(for: [received], timeout: 2)
        XCTAssertNotNil(result["error"])
        XCTAssertEqual(result["errorCode"] as? String, "printer_not_found")
    }

    func testPanelInfoMidFlightDisconnectStillRepliesInsteadOfHangingWatchBackgroundRefresh() throws {
        let server = try LoopbackHTTPServer()
        defer { server.stop() }
        try addPrinter(named: "Workshop", on: server, isDefault: true)
        let manager = makeWatchSessionManager()
        manager.octoprintClient.octoPrintRESTClient.connectToServer(
            serverURL: "http://127.0.0.1:\(server.port)",
            apiKey: "fixture",
            username: nil,
            password: nil,
            headers: nil,
            preemptive: false
        )

        server.reply = { _, target, _ in
            if target == "/api/job" {
                manager.octoprintClient.disconnectFromServer()
                return LoopbackHTTPResponse(
                    status: 200,
                    body: "{\"state\":\"Printing\",\"progress\":{\"completion\":42.5,\"printTimeLeft\":120}}"
                )
            }
            if target == "/api/printer" {
                return LoopbackHTTPResponse(
                    status: 200,
                    body: "{\"state\":{\"flags\":{\"printing\":true}},\"temperature\":{\"bed\":{\"actual\":60.0},\"tool0\":{\"actual\":210.0}}}"
                )
            }
            return LoopbackHTTPResponse(status: 404, body: "")
        }

        let received = expectation(description: "panel_info reply after background disconnect")
        var result: [String: Any] = [:]
        manager.session(WCSession.default, didReceiveMessage: ["panel_info": "Workshop", "background": true]) { reply in
            result = reply
            received.fulfill()
        }

        wait(for: [received], timeout: 3)
        XCTAssertEqual(result["state"] as? String, "Printing")
        XCTAssertEqual(result["printer"] as? String, "printing")
    }

    func testBackgroundPanelInfoStalledPrinterFailsFastWithinWatchBudget() throws {
        // Default HTTPClient keeps waitsForConnectivity = true for foreground/iOS callers
        let defaultClient = HTTPClient(serverURL: "http://127.0.0.1", apiKey: "fixture", username: nil, password: nil, headers: nil)
        XCTAssertTrue(defaultClient.waitsForConnectivity)

        let stallGate = DispatchSemaphore(value: 0)
        let server = try LoopbackHTTPServer()
        defer {
            stallGate.signal()
            server.stop()
        }
        server.reply = { _, _, _ in
            _ = stallGate.wait(timeout: .now() + 12)
            return nil
        }
        try addPrinter(named: "Stalled", on: server, isDefault: true)
        let manager = makeWatchSessionManager()

        let received = expectation(description: "background panel_info times out inside watch budget")
        var result: [String: Any] = [:]
        let startedAt = Date()
        // Pass NSNumber(value: true) to match WatchConnectivity plist bridging
        manager.session(WCSession.default, didReceiveMessage: ["panel_info": "Stalled", "background": NSNumber(value: true)]) { reply in
            result = reply
            received.fulfill()
        }

        wait(for: [received], timeout: 7)
        let elapsed = Date().timeIntervalSince(startedAt)
        XCTAssertNotNil(result["error"])
        XCTAssertLessThan(elapsed, 7.0)
    }

    func testForegroundPanelInfoSucceedsWithoutBackgroundFlagOrSharedClient() throws {
        let server = try LoopbackHTTPServer()
        defer { server.stop() }
        server.reply = { _, target, _ in
            if target == "/api/job" {
                return LoopbackHTTPResponse(
                    status: 200,
                    body: "{\"state\":\"Operational\",\"progress\":{\"completion\":0,\"printTimeLeft\":0}}"
                )
            }
            if target == "/api/printer" {
                return LoopbackHTTPResponse(
                    status: 200,
                    body: "{\"state\":{\"flags\":{\"operational\":true}},\"temperature\":{\"bed\":{\"actual\":25.0},\"tool0\":{\"actual\":24.5}}}"
                )
            }
            return LoopbackHTTPResponse(status: 404, body: "")
        }
        try addPrinter(named: "Desk", on: server, isDefault: true)
        let manager = makeWatchSessionManager()
        XCTAssertFalse(manager.octoprintClient.octoPrintRESTClient.isConfigured())

        let received = expectation(description: "foreground panel_info reply")
        var result: [String: Any] = [:]
        manager.session(WCSession.default, didReceiveMessage: ["panel_info": "Desk"]) { reply in
            result = reply
            received.fulfill()
        }

        wait(for: [received], timeout: 3)
        XCTAssertEqual(result["state"] as? String, "Operational")
        XCTAssertEqual(result["printer"] as? String, "operational")
        XCTAssertEqual(result["bedTemp"] as? Double, 25.0)
    }

    func testPanelInfoPrefersDefaultPrinterWhenNamesCollide() throws {
        let nonDefaultServer = try LoopbackHTTPServer()
        let defaultServer = try LoopbackHTTPServer()
        defer {
            nonDefaultServer.stop()
            defaultServer.stop()
        }
        nonDefaultServer.reply = { _, target, _ in
            if target == "/api/job" {
                return LoopbackHTTPResponse(status: 200, body: "{\"state\":\"Offline\",\"progress\":{\"completion\":0}}")
            }
            return LoopbackHTTPResponse(status: 200, body: "{\"state\":{\"flags\":{\"operational\":false}}}")
        }
        defaultServer.reply = { _, target, _ in
            if target == "/api/job" {
                return LoopbackHTTPResponse(status: 200, body: "{\"state\":\"Printing\",\"progress\":{\"completion\":67.0,\"printTimeLeft\":300}}")
            }
            if target == "/api/printer" {
                return LoopbackHTTPResponse(status: 200, body: "{\"state\":{\"flags\":{\"printing\":true}},\"temperature\":{\"bed\":{\"actual\":60.0}}}")
            }
            return LoopbackHTTPResponse(status: 404, body: "")
        }

        // Insert the non-default printer first so a naive getPrinterByName would hit the wrong server
        try addPrinter(named: "Workshop", on: nonDefaultServer, isDefault: false)
        try addPrinter(named: "Workshop", on: defaultServer, isDefault: true)
        let manager = makeWatchSessionManager()

        for payload: [String: Any] in [["panel_info": "Workshop"], ["panel_info": "Workshop", "background": true]] {
            let received = expectation(description: "panel_info hits default printer")
            var result: [String: Any] = [:]
            manager.session(WCSession.default, didReceiveMessage: payload) { reply in
                result = reply
                received.fulfill()
            }
            wait(for: [received], timeout: 3)
            XCTAssertEqual(result["state"] as? String, "Printing")
            XCTAssertEqual(result["completion"] as? Double, 67.0)
        }

        XCTAssertTrue(nonDefaultServer.requests.isEmpty)
        XCTAssertFalse(defaultServer.requests.isEmpty)
    }

    private func makeServer() throws -> LoopbackHTTPServer {
        let server = try LoopbackHTTPServer()
        server.reply = { _, _, _ in LoopbackHTTPResponse(status: 204, body: "") }
        return server
    }

    private func addPrinter(named name: String, on server: LoopbackHTTPServer, isDefault: Bool = false) throws {
        let id = try insertPrinter(defaultPrinter: isDefault, hostname: "http://127.0.0.1:\(server.port)")
        let context = persistentContainer.viewContext
        let printer = try XCTUnwrap(context.existingObject(with: id) as? Printer)
        printer.name = name
        printer.apiKey = "fixture"
        try context.save()
    }

    private func makeWatchSessionManager() -> WatchSessionManager {
        let client = OctoPrintClient(printerManager: printerManager, appConfiguration: AppConfiguration())
        return WatchSessionManager(
            printerManager: printerManager,
            cloudKitPrinterManager: CloudKitPrinterManager(printerManager: printerManager),
            octoprintClient: client
        )
    }

    private func send(_ command: String, printer: String, to manager: WatchSessionManager) -> [String: Any] {
        let received = expectation(description: "\(command) reply")
        var result: [String: Any] = [:]
        manager.session(WCSession.default, didReceiveMessage: [command: printer]) { reply in
            result = reply
            received.fulfill()
        }
        wait(for: [received], timeout: 5)
        return result
    }
}
