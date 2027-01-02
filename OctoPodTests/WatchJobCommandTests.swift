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

        wait(for: [received], timeout: 5)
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

        let stallGate = StallGate()
        let server = try LoopbackHTTPServer()
        defer {
            stallGate.releaseAll()
            server.stop()
        }
        server.reply = { _, _, _ in
            stallGate.waitUntilReleased()
            return nil
        }
        try addPrinter(named: "Stalled", on: server, isDefault: true)
        let manager = makeInspectingWatchSessionManager()

        let received = expectation(description: "background panel_info times out inside watch budget")
        var result: [String: Any] = [:]
        // Pass NSNumber(value: true) to match WatchConnectivity plist bridging
        manager.session(WCSession.default, didReceiveMessage: ["panel_info": "Stalled", "background": NSNumber(value: true)]) { reply in
            result = reply
            received.fulfill()
        }

        wait(for: [received], timeout: 25)
        // Assert the watch background client budget directly and confirm the client timed out
        // while the mock server was still holding the socket open (immune to host VM pauses).
        XCTAssertFalse(stallGate.didRelease)
        let restClient = try XCTUnwrap(manager.lastClient)
        XCTAssertFalse(restClient.waitsForConnectivity)
        XCTAssertGreaterThan(restClient.timeoutIntervalForRequest, 0)
        XCTAssertLessThanOrEqual(restClient.timeoutIntervalForRequest, 3.0)
        XCTAssertGreaterThan(restClient.timeoutIntervalForResource, 0)
        XCTAssertLessThanOrEqual(restClient.timeoutIntervalForResource, 4.0)
        XCTAssertNotNil(result["error"])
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

    func testBackgroundPanelInfoIncludesPalette2WithoutSharedConnection() throws {
        let server = try LoopbackHTTPServer()
        defer { server.stop() }
        server.reply = { _, target, _ in
            switch target {
            case "/api/job":
                return LoopbackHTTPResponse(status: 200, body: #"{"state":"Printing","progress":{"completion":55}}"#)
            case "/api/printer":
                return LoopbackHTTPResponse(status: 200, body: #"{"state":{"flags":{"printing":true}}}"#)
            case "/api/plugin/palette2":
                return LoopbackHTTPResponse(status: 200, body: #"{"data":[{"number":1,"percent":99.5},{"number":2,"percent":99.8}]}"#)
            default:
                return LoopbackHTTPResponse(status: 404, body: "")
            }
        }
        try addPrinter(named: "Desk", on: server, isDefault: true, palette2Installed: true)
        let manager = makeWatchSessionManager()
        XCTAssertFalse(manager.octoprintClient.octoPrintRESTClient.isConfigured())

        let received = expectation(description: "Background panel reply includes current Palette 2 stats")
        manager.session(WCSession.default, didReceiveMessage: ["panel_info": "Desk", "background": true]) { reply in
            XCTAssertEqual(reply["printer"] as? String, "printing")
            XCTAssertEqual(reply["palette2LastPing"] as? String, "99.80%")
            XCTAssertEqual(reply["palette2LastVariation"] as? String, "0.30%")
            XCTAssertEqual(reply["palette2MaxVariation"] as? String, "0.30%")
            received.fulfill()
        }
        wait(for: [received], timeout: 3)
        XCTAssertEqual(server.requests.map(\.target), ["/api/job", "/api/printer", "/api/plugin/palette2"])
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

    func testBuildComplicationPayloadFetchesPalette2WithDedicatedClientWhenSharedClientConfiguredOrDisconnected() throws {
        let dedicatedServer = try LoopbackHTTPServer()
        let sharedServer = try LoopbackHTTPServer()
        defer {
            dedicatedServer.stop()
            sharedServer.stop()
        }
        try addPrinter(named: "Workshop", on: dedicatedServer, isDefault: true, palette2Installed: true)
        let manager = makeWatchSessionManager()
        // Keep the shared client configured to a distinct endpoint so accidental reuse of
        // octoprintClient.octoPrintRESTClient fails immediately instead of hitting dedicatedServer.
        manager.octoprintClient.octoPrintRESTClient.connectToServer(
            serverURL: "http://127.0.0.1:\(sharedServer.port)",
            apiKey: "shared-fixture",
            username: nil,
            password: nil,
            headers: nil,
            preemptive: false
        )
        XCTAssertTrue(manager.octoprintClient.octoPrintRESTClient.isConfigured())

        dedicatedServer.reply = { _, target, _ in
            if target == "/api/plugin/palette2" {
                manager.octoprintClient.disconnectFromServer()
                return LoopbackHTTPResponse(
                    status: 200,
                    body: "{\"data\":[{\"number\":1,\"percent\":99.5},{\"number\":2,\"percent\":99.8}]}"
                )
            }
            return LoopbackHTTPResponse(status: 404, body: "")
        }

        let built = expectation(description: "complication payload built with Palette 2 stats")
        var payload: [String: Any] = [:]
        manager.buildComplicationPayload(printerName: "Workshop", printerState: "Printing", completion: 55.0) { result in
            payload = result
            built.fulfill()
        }

        wait(for: [built], timeout: 3)
        XCTAssertTrue(sharedServer.requests.isEmpty)
        XCTAssertFalse(dedicatedServer.requests.isEmpty)
        let info = try XCTUnwrap(payload["complications"] as? [String: Any])
        XCTAssertEqual(info["printer"] as? String, "Workshop")
        XCTAssertEqual(info["state"] as? String, "Printing")
        XCTAssertEqual(info["completion"] as? Double, 55.0)
        XCTAssertEqual(info["palette2LastPing"] as? String, "99.80%")
        XCTAssertEqual(info["palette2LastVariation"] as? String, "0.30%")
        XCTAssertEqual(info["palette2MaxVariation"] as? String, "0.30%")
    }

    func testBuildComplicationPayloadPrefersDefaultPrinterOnNameCollisionAndSkipsHTTPWithoutPalette2() throws {
        let nonDefaultServer = try LoopbackHTTPServer()
        let defaultServer = try LoopbackHTTPServer()
        let plainServer = try LoopbackHTTPServer()
        defer {
            nonDefaultServer.stop()
            defaultServer.stop()
            plainServer.stop()
        }
        nonDefaultServer.reply = { _, _, _ in
            LoopbackHTTPResponse(status: 200, body: "{\"data\":[{\"number\":1,\"percent\":90.0},{\"number\":2,\"percent\":95.0}]}")
        }
        defaultServer.reply = { _, _, _ in
            LoopbackHTTPResponse(status: 200, body: "{\"data\":[{\"number\":1,\"percent\":99.0},{\"number\":2,\"percent\":99.5}]}")
        }

        try addPrinter(named: "Workshop", on: nonDefaultServer, isDefault: false, palette2Installed: true)
        try addPrinter(named: "Workshop", on: defaultServer, isDefault: true, palette2Installed: true)
        try addPrinter(named: "Plain", on: plainServer, isDefault: false, palette2Installed: false)
        let manager = makeWatchSessionManager()

        let collided = expectation(description: "colliding printer name hits default printer")
        var collidedPayload: [String: Any] = [:]
        manager.buildComplicationPayload(printerName: "Workshop", printerState: "Printing", completion: 40.0) { result in
            collidedPayload = result
            collided.fulfill()
        }
        wait(for: [collided], timeout: 3)
        let collidedInfo = try XCTUnwrap(collidedPayload["complications"] as? [String: Any])
        XCTAssertEqual(collidedInfo["palette2LastPing"] as? String, "99.50%")
        XCTAssertTrue(nonDefaultServer.requests.isEmpty)
        XCTAssertFalse(defaultServer.requests.isEmpty)

        // Printer without Palette 2 skips HTTP completely and delivers base complication payload
        let plain = expectation(description: "non-Palette 2 printer delivers immediately")
        var plainPayload: [String: Any] = [:]
        manager.buildComplicationPayload(printerName: "Plain", printerState: "Operational", completion: nil) { result in
            plainPayload = result
            plain.fulfill()
        }
        wait(for: [plain], timeout: 5)
        let plainInfo = try XCTUnwrap(plainPayload["complications"] as? [String: Any])
        XCTAssertEqual(plainInfo["printer"] as? String, "Plain")
        XCTAssertEqual(plainInfo["completion"] as? Double, 0.0)
        XCTAssertNil(plainInfo["palette2LastPing"])
        XCTAssertTrue(plainServer.requests.isEmpty)
    }

    func testBackgroundRefresherWaitsForAsyncPalette2ComplicationPushBeforeCompleting() throws {
        final class CapturingWatchSessionManager: WatchSessionManager {
            var capturedPayloads: [[String: Any]] = []

            override func updateComplications(
                printerName: String,
                printerState: String,
                completion: Double?,
                useBudget: Bool,
                isBackground: Bool = false,
                done: (() -> Void)? = nil
            ) {
                buildComplicationPayload(
                    printerName: printerName,
                    printerState: printerState,
                    completion: completion,
                    isBackground: isBackground
                ) { payload in
                    self.capturedPayloads.append(payload)
                    done?()
                }
            }
        }

        let server = try LoopbackHTTPServer()
        let palette2Entered = expectation(description: "Palette 2 request reached server")
        let palette2Gate = DispatchSemaphore(value: 0)
        defer {
            palette2Gate.signal()
            server.stop()
        }
        server.reply = { _, target, _ in
            if target == "/api/plugin/palette2" {
                palette2Entered.fulfill()
                _ = palette2Gate.wait(timeout: .now() + 3)
                return LoopbackHTTPResponse(
                    status: 200,
                    body: "{\"data\":[{\"number\":1,\"percent\":99.2},{\"number\":2,\"percent\":99.7}]}"
                )
            }
            return LoopbackHTTPResponse(status: 404, body: "")
        }

        let id = try insertPrinter(defaultPrinter: true, hostname: "http://127.0.0.1:\(server.port)")
        let context = persistentContainer.viewContext
        let printer = try XCTUnwrap(context.existingObject(with: id) as? Printer)
        printer.name = "Workshop"
        printer.apiKey = "fixture"
        printer.palette2Installed = true
        printer.octopodPluginInstalled = true
        try context.save()
        let printerURI = printer.objectID.uriRepresentation().absoluteString

        let client = OctoPrintClient(printerManager: printerManager, appConfiguration: AppConfiguration())
        let watchManager = CapturingWatchSessionManager(
            printerManager: printerManager,
            cloudKitPrinterManager: CloudKitPrinterManager(printerManager: printerManager),
            octoprintClient: client
        )
        let refresher = BackgroundRefresher(
            octoPrintClient: client,
            printerManager: printerManager,
            watchSessionManager: watchManager
        )

        let refreshCompleted = expectation(description: "BackgroundRefresher completionHandler invoked")
        var fetchResult: UIBackgroundFetchResult?
        var payloadCountAtCompletion = 0

        refresher.refresh(
            printerID: printerURI,
            printerState: "Printing",
            progressCompletion: 30.0,
            mediaURL: nil,
            test: false,
            forceComplicationUpdate: true
        ) { result in
            payloadCountAtCompletion = watchManager.capturedPayloads.count
            fetchResult = result
            refreshCompleted.fulfill()
        }

        // Palette 2 request is in flight -> BackgroundRefresher must NOT have completed yet
        wait(for: [palette2Entered], timeout: 5)
        XCTAssertNil(fetchResult)
        XCTAssertEqual(watchManager.capturedPayloads.count, 0)

        // Release Palette 2 response -> payload is captured BEFORE completionHandler(.newData) runs
        palette2Gate.signal()
        wait(for: [refreshCompleted], timeout: 3)
        XCTAssertEqual(fetchResult, .newData)
        XCTAssertEqual(payloadCountAtCompletion, 1)
        let info = try XCTUnwrap(watchManager.capturedPayloads.first?["complications"] as? [String: Any])
        XCTAssertEqual(info["palette2LastPing"] as? String, "99.70%")
    }

    func testBackgroundComplicationPayloadStalledPalette2TimesOutFastAndStillDeliversBaseStatus() throws {
        let stallGate = StallGate()
        let server = try LoopbackHTTPServer()
        defer {
            stallGate.releaseAll()
            server.stop()
        }
        server.reply = { _, _, _ in
            stallGate.waitUntilReleased()
            return nil
        }
        try addPrinter(named: "StalledPalette", on: server, isDefault: true, palette2Installed: true)
        let manager = makeInspectingWatchSessionManager()

        let ready = expectation(description: "Stalled background Palette 2 fetch times out fast")
        var payload: [String: Any] = [:]
        manager.buildComplicationPayload(
            printerName: "StalledPalette",
            printerState: "Printing",
            completion: 75.0,
            isBackground: true
        ) { result in
            payload = result
            ready.fulfill()
        }

        wait(for: [ready], timeout: 25)
        XCTAssertFalse(stallGate.didRelease)
        let restClient = try XCTUnwrap(manager.lastClient)
        XCTAssertFalse(restClient.waitsForConnectivity)
        XCTAssertEqual(restClient.timeoutIntervalForRequest, 3.0)
        XCTAssertEqual(restClient.timeoutIntervalForResource, 5.0)
        let info = try XCTUnwrap(payload["complications"] as? [String: Any])
        XCTAssertEqual(info["printer"] as? String, "StalledPalette")
        XCTAssertEqual(info["state"] as? String, "Printing")
        XCTAssertEqual(info["completion"] as? Double, 75.0)
        XCTAssertNil(info["palette2LastPing"])
    }

    func testForegroundRemoteNotificationKeepsForegroundPalette2Timeout() throws {
        XCTAssertFalse(BackgroundRefresher.isBackgroundExecution(applicationState: .active))
        XCTAssertFalse(BackgroundRefresher.isBackgroundExecution(applicationState: .inactive))
        XCTAssertTrue(BackgroundRefresher.isBackgroundExecution(applicationState: .background))

        final class CapturingWatchSessionManager: WatchSessionManager {
            var capturedPayloads: [[String: Any]] = []

            override func updateComplications(
                printerName: String,
                printerState: String,
                completion: Double?,
                useBudget: Bool,
                isBackground: Bool = false,
                done: (() -> Void)? = nil
            ) {
                buildComplicationPayload(
                    printerName: printerName,
                    printerState: printerState,
                    completion: completion,
                    isBackground: isBackground
                ) { payload in
                    self.capturedPayloads.append(payload)
                    done?()
                }
            }
        }

        let server = try LoopbackHTTPServer()
        defer { server.stop() }
        // 3.5s delay exceeds the 3s background request timeout, so this only succeeds
        // when foreground notifications preserve foreground HTTP timeouts.
        server.reply = { _, target, _ in
            if target == "/api/plugin/palette2" {
                Thread.sleep(forTimeInterval: 3.5)
                return LoopbackHTTPResponse(
                    status: 200,
                    body: "{\"data\":[{\"number\":1,\"percent\":98.5},{\"number\":2,\"percent\":99.0}]}"
                )
            }
            return LoopbackHTTPResponse(status: 404, body: "")
        }

        let id = try insertPrinter(defaultPrinter: true, hostname: "http://127.0.0.1:\(server.port)")
        let context = persistentContainer.viewContext
        let printer = try XCTUnwrap(context.existingObject(with: id) as? Printer)
        printer.name = "ForegroundPalette"
        printer.apiKey = "fixture"
        printer.palette2Installed = true
        printer.octopodPluginInstalled = true
        try context.save()
        let printerURI = printer.objectID.uriRepresentation().absoluteString

        let client = OctoPrintClient(printerManager: printerManager, appConfiguration: AppConfiguration())
        let watchManager = CapturingWatchSessionManager(
            printerManager: printerManager,
            cloudKitPrinterManager: CloudKitPrinterManager(printerManager: printerManager),
            octoprintClient: client
        )
        let refresher = BackgroundRefresher(
            octoPrintClient: client,
            printerManager: printerManager,
            watchSessionManager: watchManager
        )

        let completed = expectation(description: "Foreground remote notification preserves Palette 2 stats")
        var fetchResult: UIBackgroundFetchResult?
        refresher.refresh(
            printerID: printerURI,
            printerState: "Printing",
            progressCompletion: 45.0,
            mediaURL: nil,
            test: false,
            forceComplicationUpdate: true,
            isBackground: false
        ) { result in
            fetchResult = result
            completed.fulfill()
        }

        wait(for: [completed], timeout: 15)
        XCTAssertEqual(fetchResult, .newData)
        let info = try XCTUnwrap(watchManager.capturedPayloads.first?["complications"] as? [String: Any])
        XCTAssertEqual(info["palette2LastPing"] as? String, "99.00%")
    }

    func testPeriodicBackgroundFetchWaitsForAsyncPalette2PushAndSkipPathsCompleteOnce() throws {
        final class CapturingWatchSessionManager: WatchSessionManager {
            var capturedPayloads: [[String: Any]] = []

            override func updateComplications(
                printerName: String,
                printerState: String,
                completion: Double?,
                useBudget: Bool,
                isBackground: Bool = false,
                done: (() -> Void)? = nil
            ) {
                buildComplicationPayload(
                    printerName: printerName,
                    printerState: printerState,
                    completion: completion,
                    isBackground: isBackground
                ) { payload in
                    self.capturedPayloads.append(payload)
                    done?()
                }
            }
        }

        let server = try LoopbackHTTPServer()
        let palette2Entered = expectation(description: "Periodic fetch reached Palette 2")
        let palette2Gate = DispatchSemaphore(value: 0)
        defer {
            palette2Gate.signal()
            server.stop()
        }
        server.reply = { _, target, _ in
            if target == "/api/job" {
                return LoopbackHTTPResponse(
                    status: 200,
                    body: "{\"state\":\"Printing\",\"progress\":{\"completion\":40.0,\"printTimeLeft\":600}}"
                )
            }
            if target == "/api/plugin/palette2" {
                palette2Entered.fulfill()
                _ = palette2Gate.wait(timeout: .now() + 3)
                return LoopbackHTTPResponse(
                    status: 200,
                    body: "{\"data\":[{\"number\":1,\"percent\":99.0},{\"number\":2,\"percent\":99.4}]}"
                )
            }
            return LoopbackHTTPResponse(status: 404, body: "")
        }

        let id = try insertPrinter(defaultPrinter: true, hostname: "http://127.0.0.1:\(server.port)")
        let context = persistentContainer.viewContext
        let printer = try XCTUnwrap(context.existingObject(with: id) as? Printer)
        printer.name = "PeriodicPalette"
        printer.apiKey = "fixture"
        printer.palette2Installed = true
        printer.octopodPluginInstalled = false
        try context.save()
        let printerURI = printer.objectID.uriRepresentation().absoluteString

        let client = OctoPrintClient(printerManager: printerManager, appConfiguration: AppConfiguration())
        let watchManager = CapturingWatchSessionManager(
            printerManager: printerManager,
            cloudKitPrinterManager: CloudKitPrinterManager(printerManager: printerManager),
            octoprintClient: client
        )
        let refresher = BackgroundRefresher(
            octoPrintClient: client,
            printerManager: printerManager,
            watchSessionManager: watchManager
        )

        let fetchDone = expectation(description: "Periodic background fetch completed")
        var fetchResult: UIBackgroundFetchResult?
        var payloadCountAtCompletion = 0
        refresher.refresh { result in
            payloadCountAtCompletion = watchManager.capturedPayloads.count
            fetchResult = result
            fetchDone.fulfill()
        }

        wait(for: [palette2Entered], timeout: 3)
        XCTAssertNil(fetchResult)
        XCTAssertEqual(watchManager.capturedPayloads.count, 0)

        palette2Gate.signal()
        wait(for: [fetchDone], timeout: 3)
        XCTAssertEqual(fetchResult, .newData)
        XCTAssertEqual(payloadCountAtCompletion, 1)

        // Non-Watch state ("Connecting") and unchanged non-Printing state must still invoke completionHandler once
        let nonWatchDone = expectation(description: "Non-Watch state still invokes completionHandler")
        var nonWatchCalls = 0
        refresher.refresh(
            printerID: printerURI,
            printerState: "Connecting",
            progressCompletion: nil,
            mediaURL: nil,
            test: false,
            forceComplicationUpdate: false,
            isBackground: true
        ) { result in
            XCTAssertEqual(result, .newData)
            nonWatchCalls += 1
            nonWatchDone.fulfill()
        }
        wait(for: [nonWatchDone], timeout: 5)
        XCTAssertEqual(nonWatchCalls, 1)

        let unchangedDone = expectation(description: "Unchanged non-Printing state still invokes completionHandler")
        var unchangedCalls = 0
        refresher.refresh(
            printerID: printerURI,
            printerState: "Connecting",
            progressCompletion: nil,
            mediaURL: nil,
            test: false,
            forceComplicationUpdate: false,
            isBackground: true
        ) { result in
            XCTAssertEqual(result, .newData)
            unchangedCalls += 1
            unchangedDone.fulfill()
        }
        wait(for: [unchangedDone], timeout: 5)
        XCTAssertEqual(unchangedCalls, 1)
    }

    func testBackgroundPanelInfoSkipsPalette2WhenPriorRequestsConsumeWatchBudget() throws {
        let server = try LoopbackHTTPServer()
        defer { server.stop() }
        var palette2Requested = false
        server.reply = { _, target, _ in
            if target == "/api/job" {
                Thread.sleep(forTimeInterval: 2.4)
                return LoopbackHTTPResponse(
                    status: 200,
                    body: #"{"state":"Printing","job":{"file":{"name":"part.gcode","path":"models/part.gcode","origin":"local"}},"progress":{"completion":88.0,"printTime":600,"printTimeLeft":90}}"#
                )
            }
            if target == "/api/printer" {
                Thread.sleep(forTimeInterval: 2.3)
                return LoopbackHTTPResponse(
                    status: 200,
                    body: "{\"state\":{\"flags\":{\"printing\":true}},\"temperature\":{\"bed\":{\"actual\":60.0}}}"
                )
            }
            if target == "/api/plugin/palette2" {
                palette2Requested = true
                return LoopbackHTTPResponse(
                    status: 200,
                    body: "{\"data\":[{\"number\":1,\"percent\":99.0},{\"number\":2,\"percent\":99.5}]}"
                )
            }
            return LoopbackHTTPResponse(status: 404, body: "")
        }

        try addPrinter(named: "SlowPalette", on: server, isDefault: true, palette2Installed: true)
        let manager = makeWatchSessionManager()

        let received = expectation(description: "panel_info skips Palette 2 when remaining budget < 1.5s")
        var result: [String: Any] = [:]
        manager.session(WCSession.default, didReceiveMessage: ["panel_info": "SlowPalette", "background": true]) { reply in
            result = reply
            received.fulfill()
        }

        wait(for: [received], timeout: 15)
        XCTAssertFalse(palette2Requested)
        XCTAssertEqual(result["state"] as? String, "Printing")
        XCTAssertEqual(result["completion"] as? Double, 88.0)
        XCTAssertEqual(result["printTime"] as? Int, 600)
        XCTAssertEqual(result["printTimeLeft"] as? Int, 90)
        XCTAssertEqual(result["printer"] as? String, "printing")
        XCTAssertNil(result["palette2LastPing"])
    }

    func testPeriodicBackgroundFetchUsesDedicatedClientWhenSharedClientConfiguredOrDisconnected() throws {
        let dedicatedServer = try LoopbackHTTPServer()
        let sharedServer = try LoopbackHTTPServer()
        defer {
            dedicatedServer.stop()
            sharedServer.stop()
        }

        let id = try insertPrinter(defaultPrinter: true, hostname: "http://127.0.0.1:\(dedicatedServer.port)")
        let context = persistentContainer.viewContext
        let printer = try XCTUnwrap(context.existingObject(with: id) as? Printer)
        printer.name = "DedicatedPeriodic"
        printer.apiKey = "fixture"
        printer.octopodPluginInstalled = false
        printer.palette2Installed = false
        try context.save()

        let client = OctoPrintClient(printerManager: printerManager, appConfiguration: AppConfiguration())
        // Configure the shared client to a distinct endpoint so accidental reuse fails immediately.
        client.octoPrintRESTClient.connectToServer(
            serverURL: "http://127.0.0.1:\(sharedServer.port)",
            apiKey: "shared-fixture",
            username: nil,
            password: nil,
            headers: nil,
            preemptive: false
        )
        XCTAssertTrue(client.octoPrintRESTClient.isConfigured())

        dedicatedServer.reply = { _, target, _ in
            if target == "/api/job" {
                client.disconnectFromServer()
                return LoopbackHTTPResponse(
                    status: 200,
                    body: "{\"state\":\"Operational\",\"progress\":{\"completion\":0}}"
                )
            }
            return LoopbackHTTPResponse(status: 404, body: "")
        }

        let watchManager = WatchSessionManager(
            printerManager: printerManager,
            cloudKitPrinterManager: CloudKitPrinterManager(printerManager: printerManager),
            octoprintClient: client
        )
        let refresher = BackgroundRefresher(
            octoPrintClient: client,
            printerManager: printerManager,
            watchSessionManager: watchManager
        )

        let completed = expectation(description: "Periodic fetch completes via dedicated client")
        var fetchResult: UIBackgroundFetchResult?
        refresher.refresh { result in
            fetchResult = result
            completed.fulfill()
        }

        wait(for: [completed], timeout: 3)
        XCTAssertEqual(fetchResult, .newData)
        XCTAssertTrue(sharedServer.requests.isEmpty)
        XCTAssertEqual(dedicatedServer.requests.map(\.target), ["/api/job"])
    }

    func testPeriodicBackgroundFetchStalledPrinterFailsFastWithinBackgroundBudget() throws {
        let stallGate = StallGate()
        let server = try LoopbackHTTPServer()
        defer {
            stallGate.releaseAll()
            server.stop()
        }
        server.reply = { _, _, _ in
            stallGate.waitUntilReleased()
            return nil
        }

        let id = try insertPrinter(defaultPrinter: true, hostname: "http://127.0.0.1:\(server.port)")
        let context = persistentContainer.viewContext
        let printer = try XCTUnwrap(context.existingObject(with: id) as? Printer)
        printer.name = "StalledPeriodic"
        printer.apiKey = "fixture"
        printer.octopodPluginInstalled = false
        try context.save()

        let client = OctoPrintClient(printerManager: printerManager, appConfiguration: AppConfiguration())
        let watchManager = WatchSessionManager(
            printerManager: printerManager,
            cloudKitPrinterManager: CloudKitPrinterManager(printerManager: printerManager),
            octoprintClient: client
        )
        let refresher = InspectingBackgroundRefresher(
            octoPrintClient: client,
            printerManager: printerManager,
            watchSessionManager: watchManager
        )

        let completed = expectation(description: "Stalled periodic fetch fails within background timeout")
        var fetchResult: UIBackgroundFetchResult?
        refresher.refresh { result in
            fetchResult = result
            completed.fulfill()
        }

        wait(for: [completed], timeout: 25)
        XCTAssertFalse(stallGate.didRelease)
        let restClient = try XCTUnwrap(refresher.lastClient)
        XCTAssertFalse(restClient.waitsForConnectivity)
        XCTAssertEqual(restClient.timeoutIntervalForRequest, 5.0)
        XCTAssertEqual(restClient.timeoutIntervalForResource, 8.0)
        XCTAssertEqual(fetchResult, .failed)
    }

    func testPanelInfoUsesPrintTimeGeniusProgressAndEncodesFlagForWatch() throws {
        let server = try LoopbackHTTPServer()
        defer { server.stop() }
        server.reply = { _, target, _ in
            switch target {
            case "/api/job":
                return LoopbackHTTPResponse(
                    status: 200,
                    body: #"{"state":"Printing","progress":{"completion":17.0,"printTime":210,"printTimeLeft":790}}"#
                )
            case "/api/printer":
                return LoopbackHTTPResponse(
                    status: 200,
                    body: #"{"state":{"flags":{"printing":true}}}"#
                )
            default:
                return LoopbackHTTPResponse(status: 404, body: "")
            }
        }

        try addPrinter(named: "MK3", on: server, isDefault: true, printTimeGeniusInstalled: true)
        let manager = makeWatchSessionManager()

        for payload: [String: Any] in [["panel_info": "MK3"], ["panel_info": "MK3", "background": true]] {
            let received = expectation(description: "panel_info uses PrintTimeGenius completion")
            var result: [String: Any] = [:]
            manager.session(WCSession.default, didReceiveMessage: payload) { reply in
                result = reply
                received.fulfill()
            }
            wait(for: [received], timeout: 5)
            XCTAssertEqual(result["completion"] as? Double ?? -1, 21.0, accuracy: 0.0001)
            XCTAssertEqual(result["printer"] as? String, "printing")
        }

        let printersReply = expectation(description: "printers reply includes printTimeGeniusInstalled")
        var encoded: [[String: Any]] = []
        manager.session(WCSession.default, didReceiveMessage: ["printers": ""]) { reply in
            encoded = reply["printers"] as? [[String: Any]] ?? []
            printersReply.fulfill()
        }
        wait(for: [printersReply], timeout: 5)
        XCTAssertEqual(encoded.first?["printTimeGeniusInstalled"] as? Bool, true)
    }

    func testPeriodicBackgroundFetchUsesPrintTimeGeniusCompletion() throws {
        final class CapturingWatchSessionManager: WatchSessionManager {
            var capturedCompletions: [Double?] = []

            override func updateComplications(
                printerName: String,
                printerState: String,
                completion: Double?,
                useBudget: Bool,
                isBackground: Bool = false,
                done: (() -> Void)? = nil
            ) {
                capturedCompletions.append(completion)
                done?()
            }
        }

        let server = try LoopbackHTTPServer()
        defer { server.stop() }
        server.reply = { _, target, _ in
            if target == "/api/job" {
                return LoopbackHTTPResponse(
                    status: 200,
                    body: #"{"state":"Printing","progress":{"completion":17.0,"printTime":210,"printTimeLeft":790}}"#
                )
            }
            return LoopbackHTTPResponse(status: 404, body: "")
        }

        try addPrinter(named: "MK3", on: server, isDefault: true, printTimeGeniusInstalled: true)
        let client = OctoPrintClient(printerManager: printerManager, appConfiguration: AppConfiguration())
        let watchManager = CapturingWatchSessionManager(
            printerManager: printerManager,
            cloudKitPrinterManager: CloudKitPrinterManager(printerManager: printerManager),
            octoprintClient: client
        )
        let refresher = BackgroundRefresher(
            octoPrintClient: client,
            printerManager: printerManager,
            watchSessionManager: watchManager
        )

        let completed = expectation(description: "Periodic fetch applies PrintTimeGenius completion")
        refresher.refresh { result in
            XCTAssertEqual(result, .newData)
            completed.fulfill()
        }
        wait(for: [completed], timeout: 5)
        XCTAssertEqual(watchManager.capturedCompletions.count, 1)
        XCTAssertEqual(watchManager.capturedCompletions.first.flatMap { $0 } ?? -1, 21.0, accuracy: 0.0001)
    }

    private func makeServer() throws -> LoopbackHTTPServer {
        let server = try LoopbackHTTPServer()
        server.reply = { _, _, _ in LoopbackHTTPResponse(status: 204, body: "") }
        return server
    }

    private func addPrinter(named name: String, on server: LoopbackHTTPServer, isDefault: Bool = false, palette2Installed: Bool = false, printTimeGeniusInstalled: Bool = false) throws {
        let id = try insertPrinter(defaultPrinter: isDefault, hostname: "http://127.0.0.1:\(server.port)")
        let context = persistentContainer.viewContext
        let printer = try XCTUnwrap(context.existingObject(with: id) as? Printer)
        printer.name = name
        printer.apiKey = "fixture"
        printer.palette2Installed = palette2Installed
        printer.printTimeGeniusInstalled = printTimeGeniusInstalled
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

    private func makeInspectingWatchSessionManager() -> InspectingWatchSessionManager {
        let client = OctoPrintClient(printerManager: printerManager, appConfiguration: AppConfiguration())
        return InspectingWatchSessionManager(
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

private final class InspectingWatchSessionManager: WatchSessionManager {
    private let lock = NSLock()
    private var clients: [OctoPrintRESTClient] = []

    var lastClient: OctoPrintRESTClient? {
        lock.lock()
        defer { lock.unlock() }
        return clients.last
    }

    override func makeRESTClient(for printer: Printer) -> OctoPrintRESTClient {
        let client = super.makeRESTClient(for: printer)
        lock.lock()
        clients.append(client)
        lock.unlock()
        return client
    }
}

private final class InspectingBackgroundRefresher: BackgroundRefresher {
    private let lock = NSLock()
    private var clients: [OctoPrintRESTClient] = []

    var lastClient: OctoPrintRESTClient? {
        lock.lock()
        defer { lock.unlock() }
        return clients.last
    }

    override func makeRESTClient(for printer: Printer) -> OctoPrintRESTClient {
        let client = super.makeRESTClient(for: printer)
        lock.lock()
        clients.append(client)
        lock.unlock()
        return client
    }
}

/// Holds mock HTTP handler threads open until the test releases them in `defer`,
/// proving URLSession timed out on its own rather than observing a server close.
private final class StallGate {
    private let condition = NSCondition()
    private var released = false

    var didRelease: Bool {
        condition.lock()
        defer { condition.unlock() }
        return released
    }

    func waitUntilReleased() {
        condition.lock()
        while !released {
            condition.wait()
        }
        condition.unlock()
    }

    func releaseAll() {
        condition.lock()
        released = true
        condition.broadcast()
        condition.unlock()
    }
}
