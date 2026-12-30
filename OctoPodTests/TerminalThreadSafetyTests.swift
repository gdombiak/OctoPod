import WatchConnectivity
import XCTest
@testable import OctoPod

final class TerminalThreadSafetyTests: PrinterManagerTestCase {
    func testPassiveLoginClearDoesNotRaceTerminalScreenReads() {
        let terminal = Terminal()
        terminal.filters = [.temperature]
        seedLogs(on: terminal, lines: ["Recv: Error:Printer halted", "Recv: T:210"])

        let writerFinished = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            for index in 0..<4_000 {
                let event = CurrentStateEvent(printerURL: "http://[")
                event.logs = ["Recv: live \(index)", "Recv: T:\(index)"]
                terminal.currentStateUpdated(event: event)
                if index.isMultiple(of: 2) {
                    terminal.websocketConnected()
                } else {
                    terminal.websocketNewConnection()
                }
            }
            writerFinished.signal()
        }

        let deadline = Date().addingTimeInterval(10)
        while writerFinished.wait(timeout: .now()) == .timedOut {
            _ = terminal.logs.joined(separator: "\n")
            _ = terminal.filteredLog.joined(separator: "\n")
            _ = terminal.filters.isEmpty
            if Date() > deadline {
                XCTFail("Terminal writer did not finish while the screen was reading logs")
                return
            }
        }

        terminal.websocketConnected()
        XCTAssertTrue(terminal.logs.isEmpty)
        XCTAssertTrue(terminal.filteredLog.isEmpty)
    }

    func testQueuedCurrentConnectionLogsSurviveSuccessfulReconnectAndAppearOnTerminalScreen() throws {
        let appConfiguration = AppConfiguration()
        let client = HeldLoginClient(printerManager: printerManager, appConfiguration: appConfiguration)
        defer {
            client.disconnectFromServer()
            appConfiguration.remove(appConfigurationDelegate: client)
        }
        seedLogs(on: client.terminal, lines: ["Recv: previous session"])

        let terminalVC = try showTerminal(client: client, appConfiguration: appConfiguration)
        XCTAssertEqual(terminalVC.terminalTextView.text, "Recv: previous session")

        client.websocketConnected()
        DispatchQueue.main.async {
            let event = CurrentStateEvent(printerURL: "http://[")
            event.logs = ["Recv: current session"]
            client.currentStateUpdated(event: event)
        }

        let loginFinished = DispatchSemaphore(value: 0)
        client.loginFinished = { loginFinished.signal() }
        client.finishLogin()
        XCTAssertEqual(loginFinished.wait(timeout: .now() + 5), .success)
        drainMainQueue()
        drainMainQueue()

        XCTAssertEqual(
            client.terminal.logs,
            ["Recv: current session"],
            "A current-connection log batch queued across a successful reconnect must remain after the synchronous login reset"
        )
        XCTAssertEqual(
            terminalVC.terminalTextView.text,
            "Recv: current session",
            "The Terminal screen must show the current-connection logs after a successful reconnect"
        )
    }

    func testFailedPassiveLoginKeepsPreviousOutputAndDiagnosticsReceivedDuringLogin() {
        let appConfiguration = AppConfiguration()
        let client = HeldLoginClient(printerManager: printerManager, appConfiguration: appConfiguration)
        defer {
            client.disconnectFromServer()
            appConfiguration.remove(appConfigurationDelegate: client)
        }
        client.terminal.filters = [.temperature]
        seedLogs(on: client.terminal, lines: ["Recv: Error:Printer halted"])

        client.websocketConnected()
        DispatchQueue.main.async {
            let event = CurrentStateEvent(printerURL: "http://[")
            event.logs = ["Recv: Error:Login rejected"]
            client.currentStateUpdated(event: event)
        }

        let loginFinished = DispatchSemaphore(value: 0)
        client.loginFinished = { loginFinished.signal() }
        client.finishLogin(statusCode: 401)
        XCTAssertEqual(loginFinished.wait(timeout: .now() + 5), .success)
        drainMainQueue()

        XCTAssertEqual(client.terminal.logs, ["Recv: Error:Printer halted", "Recv: Error:Login rejected"])
        XCTAssertEqual(client.terminal.filteredLog, ["Recv: Error:Printer halted", "Recv: Error:Login rejected"])
    }

    func testWatchPrinterSwitchClearsPreviousPrinterOutputSafely() throws {
        let firstID = try insertPrinter(defaultPrinter: true, hostname: "http://[")
        let secondID = try insertPrinter(defaultPrinter: false, hostname: "http://[")
        let firstPrinter = try XCTUnwrap(persistentContainer.viewContext.existingObject(with: firstID) as? Printer)
        let secondPrinter = try XCTUnwrap(persistentContainer.viewContext.existingObject(with: secondID) as? Printer)
        firstPrinter.name = "Printer A"
        secondPrinter.name = "Printer B"
        try persistentContainer.viewContext.save()

        let appConfiguration = AppConfiguration()
        let client = OctoPrintClient(printerManager: printerManager, appConfiguration: appConfiguration)
        let watch = WatchSessionManager(
            printerManager: printerManager,
            cloudKitPrinterManager: CloudKitPrinterManager(printerManager: printerManager),
            octoprintClient: client
        )
        let defaultPrinterManager = DefaultPrinterManager(
            printerManager: printerManager,
            octoprintClient: client,
            watchSessionManager: watch
        )
        defer {
            client.disconnectFromServer()
            appConfiguration.remove(appConfigurationDelegate: client)
        }
        _ = defaultPrinterManager

        seedLogs(on: client.terminal, lines: ["Recv: printer A output"])
        XCTAssertEqual(client.terminal.logs, ["Recv: printer A output"])

        let switched = expectation(description: "Watch printer switch finished")
        DispatchQueue.global(qos: .userInitiated).async {
            watch.session(WCSession.default, didReceiveApplicationContext: ["selected_printer": "Printer B"])
            switched.fulfill()
        }
        wait(for: [switched], timeout: 5)
        drainMainQueue()

        XCTAssertEqual(printerManager.getDefaultPrinter()?.name, "Printer B")
        XCTAssertTrue(
            client.terminal.logs.isEmpty,
            "Switching printers from the Apple Watch path must clear the previous printer's Terminal output"
        )
        XCTAssertTrue(client.terminal.filteredLog.isEmpty)
    }

    func testConnectToServerFromBackgroundQueueClearsPreviousPrinterOutput() throws {
        let printerID = try insertPrinter(defaultPrinter: true, hostname: "http://[")
        let printer = try XCTUnwrap(persistentContainer.viewContext.existingObject(with: printerID) as? Printer)
        let appConfiguration = AppConfiguration()
        let client = OctoPrintClient(printerManager: printerManager, appConfiguration: appConfiguration)
        defer {
            client.disconnectFromServer()
            appConfiguration.remove(appConfigurationDelegate: client)
        }
        seedLogs(on: client.terminal, lines: ["Recv: previous printer"])

        let finished = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            client.connectToServer(printer: printer)
            finished.signal()
        }

        let deadline = Date().addingTimeInterval(5)
        while finished.wait(timeout: .now()) == .timedOut {
            _ = client.terminal.logs.joined(separator: "\n")
            if Date() > deadline {
                XCTFail("Background printer connection did not finish")
                return
            }
        }
        drainMainQueue()

        XCTAssertTrue(client.terminal.logs.isEmpty)
        XCTAssertTrue(client.terminal.filteredLog.isEmpty)
    }

    func testRawFilteredOutputFilterTogglesAndRetentionStayCorrect() {
        let terminal = Terminal()
        let mixed = [
            "Recv: ok",
            "Recv: T:210",
            "Send: M105",
            "Recv: SD printing byte 1/2",
            "Recv: Error:Printer halted"
        ]
        seedLogs(on: terminal, lines: mixed)
        XCTAssertEqual(terminal.logs, mixed)
        XCTAssertTrue(terminal.filteredLog.isEmpty)

        terminal.filters = [.temperature]
        XCTAssertEqual(terminal.filteredLog, ["Recv: ok", "Recv: SD printing byte 1/2", "Recv: Error:Printer halted"])

        terminal.filters = [.temperature, .sd]
        XCTAssertEqual(terminal.filteredLog, ["Recv: ok", "Recv: Error:Printer halted"])

        terminal.filters = []
        XCTAssertTrue(terminal.filteredLog.isEmpty)
        XCTAssertEqual(terminal.logs, mixed)

        var firstBatch: [String] = []
        for index in 0..<200 {
            firstBatch.append("Recv: line \(index)")
        }
        terminal.websocketNewConnection()
        let firstEvent = CurrentStateEvent(printerURL: "http://[")
        firstEvent.logs = firstBatch
        terminal.currentStateUpdated(event: firstEvent)
        XCTAssertEqual(terminal.logs.count, 200)

        let overflowEvent = CurrentStateEvent(printerURL: "http://[")
        overflowEvent.logs = ["Recv: line 200", "Recv: line 201", "Recv: line 202", "Recv: line 203", "Recv: line 204"]
        terminal.currentStateUpdated(event: overflowEvent)
        XCTAssertEqual(terminal.logs.count, 200)
        XCTAssertEqual(terminal.logs.first, "Recv: line 5")
        XCTAssertEqual(terminal.logs.last, "Recv: line 204")

        terminal.filters = [.temperature]
        XCTAssertEqual(terminal.filteredLog.count, 200)
        XCTAssertEqual(terminal.filteredLog.first, "Recv: line 5")
    }

    private func showTerminal(client: OctoPrintClient, appConfiguration: AppConfiguration) throws -> TerminalViewController {
        let storyboard = UIStoryboard(name: "Main", bundle: Bundle(for: TerminalViewController.self))
        let tabs = try XCTUnwrap(storyboard.instantiateInitialViewController() as? UITabBarController)
        let terminalVC = try XCTUnwrap(tabs.viewControllers?.compactMap { $0 as? UINavigationController }
            .flatMap(\.viewControllers)
            .compactMap { $0 as? TerminalViewController }
            .first)
        terminalVC.octoprintClient = client
        terminalVC.appConfiguration = appConfiguration
        terminalVC.printerManager = printerManager

        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window.rootViewController = tabs
        window.makeKeyAndVisible()
        terminalVC.loadViewIfNeeded()
        terminalVC.viewWillAppear(false)
        terminalVC.refreshSwitch.isOn = true
        terminalVC.printerStateUpdated(event: {
            let event = CurrentStateEvent(printerURL: "http://[")
            event.logs = client.terminal.logs
            return event
        }())
        drainMainQueue()
        return terminalVC
    }

    private func seedLogs(on terminal: Terminal, lines: [String]) {
        let event = CurrentStateEvent(printerURL: "http://[")
        event.logs = lines
        terminal.currentStateUpdated(event: event)
        XCTAssertEqual(terminal.logs, lines)
    }

    private func drainMainQueue() {
        let drained = expectation(description: "main queue drained")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 5)
    }
}

private final class HeldLoginClient: OctoPrintClient {
    var loginFinished: (() -> Void)?
    private var pendingLogin: ((NSObject?, Error?, HTTPURLResponse) -> Void)?

    override func passiveLogin(callback: @escaping (NSObject?, Error?, HTTPURLResponse) -> Void) {
        pendingLogin = callback
    }

    func finishLogin(statusCode: Int = 200) {
        let callback = pendingLogin
        pendingLogin = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let json: NSDictionary? = statusCode == 200 ? ["name": "octopod", "session": "session-1"] : nil
            let response = HTTPURLResponse(
                url: URL(string: "http://fixture.local/api/login")!,
                statusCode: statusCode,
                httpVersion: nil,
                headerFields: nil
            )!
            callback?(json, nil, response)
            self.loginFinished?()
        }
    }
}
