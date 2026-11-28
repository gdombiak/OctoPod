import XCTest
import CoreData
@testable import OctoPod

final class PluginUpdatesManagerTests: PrinterManagerTestCase {
    private final class SpyPluginUpdatesOctoPrintClient: OctoPrintClient {
        var checkPluginUpdatesCallCount = 0
        var stubbedResult: NSObject? = ["status": "current"] as NSDictionary
        var stubbedError: Error?
        var stubbedStatusCode = 200

        override func checkPluginUpdates(callback: @escaping (_ json: NSObject?, _ error: Error?, _ response: HTTPURLResponse) -> Void) {
            checkPluginUpdatesCallCount += 1
            let url = URL(string: "http://printer.local/plugin/softwareupdate/check")!
            let response = HTTPURLResponse(url: url, statusCode: stubbedStatusCode, httpVersion: nil, headerFields: nil)!
            callback(stubbedResult, stubbedError, response)
        }
    }

    func testShouldCheckForUpdatesWhenNextCheckIsNil() {
        let now = Date(timeIntervalSinceReferenceDate: 1_000_000)
        XCTAssertTrue(PluginUpdatesManager.shouldCheckForUpdates(nextCheck: nil, now: now))
    }

    func testShouldCheckForUpdatesWhenNextCheckIsInThePast() {
        let now = Date(timeIntervalSinceReferenceDate: 1_000_000)
        let past = Date(timeIntervalSinceReferenceDate: 999_999.5)
        XCTAssertTrue(PluginUpdatesManager.shouldCheckForUpdates(nextCheck: past, now: now))
    }

    func testShouldCheckForUpdatesWhenNextCheckEqualsNow() {
        let now = Date(timeIntervalSinceReferenceDate: 1_000_000)
        XCTAssertTrue(PluginUpdatesManager.shouldCheckForUpdates(nextCheck: now, now: now))
    }

    func testShouldCheckForUpdatesWhenNextCheckIsInTheFuture() {
        let now = Date(timeIntervalSinceReferenceDate: 1_000_000)
        let future = Date(timeIntervalSinceReferenceDate: 1_000_000.5)
        XCTAssertFalse(PluginUpdatesManager.shouldCheckForUpdates(nextCheck: future, now: now))
    }

    func testCheckUpdatesForPerformsNetworkCheckWhenNextCheckIsNil() throws {
        let printerID = try insertPrinter(defaultPrinter: true, hostname: "http://printer.local")
        let printer = try XCTUnwrap(persistentContainer.viewContext.existingObject(with: printerID) as? Printer)
        XCTAssertNil(printer.pluginsUpdateNextCheck)

        let appConfiguration = AppConfiguration()
        let spyClient = SpyPluginUpdatesOctoPrintClient(printerManager: printerManager, appConfiguration: appConfiguration)
        defer { appConfiguration.remove(appConfigurationDelegate: spyClient) }

        let updatesManager = PluginUpdatesManager(printerManager: printerManager, octoprintClient: spyClient, appConfiguration: appConfiguration)

        var receivedStatusCode: Int?
        var receivedUpdates: [PluginUpdatesManager.UpdateAvailable]?
        var receivedError: Error?
        let beforeCheck = Date()

        updatesManager.checkUpdatesFor(printer: printer) { error, response, updatesAvailable in
            receivedError = error
            receivedStatusCode = response.statusCode
            receivedUpdates = updatesAvailable
        }

        XCTAssertEqual(spyClient.checkPluginUpdatesCallCount, 1)
        XCTAssertNil(receivedError)
        XCTAssertEqual(receivedStatusCode, 200)
        XCTAssertEqual(receivedUpdates, [])

        let savedNextCheck = try fetchPluginsUpdateNextCheck(id: printerID)
        XCTAssertNotNil(savedNextCheck)
        if let savedNextCheck {
            XCTAssertGreaterThan(savedNextCheck.timeIntervalSinceReferenceDate, beforeCheck.timeIntervalSinceReferenceDate)
        }
    }

    func testCheckUpdatesForPerformsNetworkCheckWhenNextCheckIsInThePast() throws {
        let printerID = try insertPrinter(defaultPrinter: true, hostname: "http://printer.local")
        let printer = try XCTUnwrap(persistentContainer.viewContext.existingObject(with: printerID) as? Printer)
        printer.pluginsUpdateNextCheck = Date(timeIntervalSinceNow: -60)
        try persistentContainer.viewContext.save()

        let appConfiguration = AppConfiguration()
        let spyClient = SpyPluginUpdatesOctoPrintClient(printerManager: printerManager, appConfiguration: appConfiguration)
        defer { appConfiguration.remove(appConfigurationDelegate: spyClient) }

        let updatesManager = PluginUpdatesManager(printerManager: printerManager, octoprintClient: spyClient, appConfiguration: appConfiguration)

        var receivedStatusCode: Int?
        updatesManager.checkUpdatesFor(printer: printer) { _, response, _ in
            receivedStatusCode = response.statusCode
        }

        XCTAssertEqual(spyClient.checkPluginUpdatesCallCount, 1)
        XCTAssertEqual(receivedStatusCode, 200)
    }

    func testCheckUpdatesForSkipsNetworkCheckAndReturns304WhenNextCheckIsInTheFuture() throws {
        let printerID = try insertPrinter(defaultPrinter: true, hostname: "http://printer.local")
        let printer = try XCTUnwrap(persistentContainer.viewContext.existingObject(with: printerID) as? Printer)
        printer.pluginsUpdateNextCheck = Date(timeIntervalSinceNow: 3600)
        try persistentContainer.viewContext.save()

        let appConfiguration = AppConfiguration()
        let spyClient = SpyPluginUpdatesOctoPrintClient(printerManager: printerManager, appConfiguration: appConfiguration)
        defer { appConfiguration.remove(appConfigurationDelegate: spyClient) }

        let updatesManager = PluginUpdatesManager(printerManager: printerManager, octoprintClient: spyClient, appConfiguration: appConfiguration)

        var receivedError: Error?
        var receivedStatusCode: Int?
        var receivedUpdates: [PluginUpdatesManager.UpdateAvailable]?
        var callbackInvoked = false

        updatesManager.checkUpdatesFor(printer: printer) { error, response, updatesAvailable in
            callbackInvoked = true
            receivedError = error
            receivedStatusCode = response.statusCode
            receivedUpdates = updatesAvailable
        }

        XCTAssertTrue(callbackInvoked)
        XCTAssertEqual(spyClient.checkPluginUpdatesCallCount, 0)
        XCTAssertNil(receivedError)
        XCTAssertEqual(receivedStatusCode, 304)
        XCTAssertNil(receivedUpdates)
    }

    private func fetchPluginsUpdateNextCheck(id: NSManagedObjectID) throws -> Date? {
        let context = printerManager.newPrivateContext(writer: "test.fetchPluginsUpdateNextCheck")
        var result: Date?
        var caughtError: Error?
        context.performAndWait {
            do {
                let printer = try context.existingObject(with: id) as! Printer
                result = printer.pluginsUpdateNextCheck
            } catch {
                caughtError = error
            }
        }
        if let caughtError { throw caughtError }
        return result
    }
}
