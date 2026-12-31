import XCTest
@testable import OctoPod

final class WatchPanelInfoTests: XCTestCase {
    func testRequestsKeepForegroundAndBackgroundWireShapes() {
        let foreground = WatchPanelInfoRequest.payload(printerName: "MK4", isBackground: false)
        let background = WatchPanelInfoRequest.payload(printerName: "MK4", isBackground: true)

        XCTAssertEqual(foreground as NSDictionary, ["panel_info": "MK4"] as NSDictionary)
        XCTAssertEqual(background as NSDictionary, ["panel_info": "MK4", "background": true] as NSDictionary)
    }

    func testMissingPrinterUsesTheWireErrorCode() {
        XCTAssertTrue(WatchPanelInfo.isPrinterNotFound(["errorCode": "printer_not_found", "error": "No printer"]))
        XCTAssertFalse(WatchPanelInfo.isPrinterNotFound(["error": "No printer"]))
        XCTAssertFalse(WatchPanelInfo.isPrinterNotFound(["errorCode": "incorrect_api_key"]))
        XCTAssertFalse(WatchPanelInfo.isPrinterNotFound(["state": "Operational"]))
    }

    func testJobFieldsUseStateAndProgressFromOctoPrint() throws {
        let json = """
        {
            "state": "Printing",
            "job": {"file": {"path": "models/part.gcode", "name": "part.gcode", "origin": "local"}},
            "progress": {"completion": 42.5, "printTime": 600, "printTimeLeft": 90}
        }
        """
        let result = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        let fields = WatchPanelInfo.jobFields(fromOctoPrint: result)

        XCTAssertEqual(fields as NSDictionary, [
            "state": "Printing",
            "completion": 42.5,
            "printTime": 600,
            "printTimeLeft": 90
        ] as NSDictionary)
    }

    func testJobFieldsOmitMissingOrNullFields() throws {
        let json = """
        {
            "state": "Paused",
            "job": {"file": {"name": "part.gcode", "origin": "sdcard"}},
            "progress": {"completion": null, "printTimeLeft": 0}
        }
        """
        let result = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        let fields = WatchPanelInfo.jobFields(fromOctoPrint: result)

        XCTAssertEqual(fields as NSDictionary, [
            "state": "Paused",
            "printTimeLeft": 0
        ] as NSDictionary)
        XCTAssertTrue(WatchPanelInfo.jobFields(fromOctoPrint: [:]).isEmpty)
    }
}
