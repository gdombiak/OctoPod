import XCTest
@testable import OctoPod

final class OctoPrintClientStateTests: PrinterManagerTestCase {
    func testConcurrentPrinterStateReplacement() {
        let appConfiguration = AppConfiguration()
        let client = OctoPrintClient(printerManager: printerManager, appConfiguration: appConfiguration)
        defer { appConfiguration.remove(appConfigurationDelegate: client) }
        client.remove(octoPrintClientDelegate: appConfiguration)

        // Keep the update path focused on the cache, without temperature, log, or printer lookups.
        let printerURL = "http://["
        XCTAssertNil(URL(string: printerURL))

        let replaceState = {
            for _ in 0..<100_000 {
                client.currentStateUpdated(event: CurrentStateEvent(printerURL: printerURL))
                withExtendedLifetime(client.lastKnownState) {}
            }
        }

        let started = DispatchSemaphore(value: 0)
        let finished = expectation(description: "background state updates finished")
        DispatchQueue.global(qos: .userInitiated).async {
            started.signal()
            replaceState()
            finished.fulfill()
        }
        XCTAssertEqual(started.wait(timeout: .now() + 5), .success)
        replaceState()
        wait(for: [finished], timeout: 5)

        XCTAssertEqual(client.lastKnownState?.printerURL, printerURL)
    }

    func testConcurrentDelegateMutationAndNotification() {
        let appConfiguration = AppConfiguration()
        let client = OctoPrintClient(printerManager: printerManager, appConfiguration: appConfiguration)
        defer { appConfiguration.remove(appConfigurationDelegate: client) }
        client.remove(octoPrintClientDelegate: appConfiguration)

        final class ClientDelegate: OctoPrintClientDelegate {
            func printerStateUpdated(event: CurrentStateEvent) {}
        }
        final class SettingsDelegate: OctoPrintSettingsDelegate {}
        final class PluginsDelegate: OctoPrintPluginsDelegate {
            func pluginMessage(plugin: String, data: NSDictionary) {}
        }

        // Keep currentStateUpdated off the PrintTimeGenius Core Data lookup.
        let printerURL = "http://["
        XCTAssertNil(URL(string: printerURL))
        let event = CurrentStateEvent(printerURL: printerURL)
        let pluginData = NSDictionary()
        let iterations = 8_000

        let started = DispatchSemaphore(value: 0)
        let finished = expectation(description: "delegate mutation and notification finished")
        finished.expectedFulfillmentCount = 3

        DispatchQueue.global(qos: .userInitiated).async {
            started.signal()
            started.signal()
            for _ in 0..<iterations {
                let clientDelegate = ClientDelegate()
                let settingsDelegate = SettingsDelegate()
                let pluginsDelegate = PluginsDelegate()
                client.add(octoPrintClientDelegate: clientDelegate)
                client.add(octoPrintSettingsDelegate: settingsDelegate)
                client.add(octoPrintPluginsDelegate: pluginsDelegate)
                client.remove(octoPrintClientDelegate: clientDelegate)
                client.remove(octoPrintSettingsDelegate: settingsDelegate)
                client.remove(octoPrintPluginsDelegate: pluginsDelegate)
            }
            finished.fulfill()
        }

        DispatchQueue.global(qos: .userInitiated).async {
            started.wait()
            for _ in 0..<iterations {
                client.currentStateUpdated(event: event)
                client.pluginMessage(plugin: "psucontrol", data: pluginData)
                for delegate in client.octoPrintSettingsDelegates {
                    delegate.sdSupportChanged(sdSupport: true)
                }
            }
            finished.fulfill()
        }

        DispatchQueue.global(qos: .userInitiated).async {
            started.wait()
            for _ in 0..<iterations {
                client.currentStateUpdated(event: event)
                client.pluginMessage(plugin: "psucontrol", data: pluginData)
                for delegate in client.octoPrintSettingsDelegates {
                    delegate.cameraPathChanged(streamUrl: "/webcam/?action=stream")
                }
            }
            finished.fulfill()
        }

        wait(for: [finished], timeout: 20)
    }

    func testRemovingLastDelegateReferenceDoesNotDeadlockIfDeinitUnregisters() {
        let appConfiguration = AppConfiguration()
        let client = OctoPrintClient(printerManager: printerManager, appConfiguration: appConfiguration)
        defer { appConfiguration.remove(appConfigurationDelegate: client) }

        final class PluginsDelegate: OctoPrintPluginsDelegate {
            weak var client: OctoPrintClient?
            var deallocated: (() -> Void)?
            func pluginMessage(plugin: String, data: NSDictionary) {}
            deinit {
                client?.remove(octoPrintPluginsDelegate: self)
                deallocated?()
            }
        }

        let deallocated = expectation(description: "delegate deallocated")
        var delegate: PluginsDelegate? = PluginsDelegate()
        delegate?.client = client
        delegate?.deallocated = { deallocated.fulfill() }
        client.add(octoPrintPluginsDelegate: delegate!)
        weak var observedDelegate = delegate

        DispatchQueue.global(qos: .userInitiated).async {
            guard let registered = delegate else {
                return
            }
            delegate = nil
            client.remove(octoPrintPluginsDelegate: registered)
        }

        guard XCTWaiter.wait(for: [deallocated], timeout: 2) == .completed else {
            XCTFail("delegate deallocation timed out")
            return
        }
        XCTAssertNil(observedDelegate)
        XCTAssertTrue(client.octoPrintPluginsDelegates.isEmpty)
    }

    func testPluginCallbackCanUnregisterWithoutDeadlocking() {
        let appConfiguration = AppConfiguration()
        let client = OctoPrintClient(printerManager: printerManager, appConfiguration: appConfiguration)
        defer { appConfiguration.remove(appConfigurationDelegate: client) }

        final class PluginsDelegate: OctoPrintPluginsDelegate {
            weak var client: OctoPrintClient?
            var unregisteredDuringCallback = false
            var callbackRanOnMainThread = true
            var callbackFinished: (() -> Void)?
            func pluginMessage(plugin: String, data: NSDictionary) {
                callbackRanOnMainThread = Thread.isMainThread
                client?.remove(octoPrintPluginsDelegate: self)
                unregisteredDuringCallback = true
                callbackFinished?()
            }
        }

        let delegate = PluginsDelegate()
        delegate.client = client
        client.add(octoPrintPluginsDelegate: delegate)

        let finished = expectation(description: "plugin callback finished")
        delegate.callbackFinished = { finished.fulfill() }
        DispatchQueue.global(qos: .userInitiated).async {
            client.pluginMessage(plugin: "psucontrol", data: NSDictionary())
        }

        guard XCTWaiter.wait(for: [finished], timeout: 2) == .completed else {
            XCTFail("plugin callback timed out")
            return
        }
        XCTAssertTrue(delegate.unregisteredDuringCallback)
        XCTAssertFalse(delegate.callbackRanOnMainThread)
        XCTAssertTrue(client.octoPrintPluginsDelegates.isEmpty)
    }

    func testBackgroundPrinterStateNotificationRunsOnCallingThread() {
        let appConfiguration = AppConfiguration()
        let client = OctoPrintClient(printerManager: printerManager, appConfiguration: appConfiguration)
        defer { appConfiguration.remove(appConfigurationDelegate: client) }
        client.remove(octoPrintClientDelegate: appConfiguration)

        final class ClientDelegate: OctoPrintClientDelegate {
            var notifiedOnMainThread = true
            var callbackFinished: (() -> Void)?
            func printerStateUpdated(event: CurrentStateEvent) {
                notifiedOnMainThread = Thread.isMainThread
                callbackFinished?()
            }
        }

        let delegate = ClientDelegate()
        client.add(octoPrintClientDelegate: delegate)

        let printerURL = "http://["
        XCTAssertNil(URL(string: printerURL))
        let finished = expectation(description: "printer state notification finished")
        delegate.callbackFinished = { finished.fulfill() }

        DispatchQueue.global(qos: .userInitiated).async {
            client.currentStateUpdated(event: CurrentStateEvent(printerURL: printerURL))
        }

        guard XCTWaiter.wait(for: [finished], timeout: 2) == .completed else {
            XCTFail("printer state notification timed out")
            return
        }
        XCTAssertFalse(delegate.notifiedOnMainThread)
    }
}
