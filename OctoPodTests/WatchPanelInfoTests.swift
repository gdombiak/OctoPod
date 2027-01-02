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

    func testJobFieldsOverrideCompletionWhenPrintTimeGeniusIsInstalled() throws {
        let json = """
        {
            "state": "Printing",
            "progress": {"completion": 17.0, "printTime": 210, "printTimeLeft": 790, "printTimeLeftOrigin": "mixed-analysis"}
        }
        """
        let result = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        let fields = WatchPanelInfo.jobFields(fromOctoPrint: result, printTimeGeniusInstalled: true)

        XCTAssertEqual(fields["completion"] as? Double ?? -1, 21.0, accuracy: 0.0001)
        XCTAssertEqual(fields["printTime"] as? Int, 210)
        XCTAssertEqual(fields["printTimeLeft"] as? Int, 790)
    }

    func testJobFieldsOverrideCompletionWhenPrintTimeLeftOriginIsGenius() throws {
        let json = """
        {
            "state": "Printing",
            "progress": {"completion": 17.0, "printTime": 210, "printTimeLeft": 790, "printTimeLeftOrigin": "genius"}
        }
        """
        let result = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        let fields = WatchPanelInfo.jobFields(fromOctoPrint: result, printTimeGeniusInstalled: false)

        XCTAssertEqual(fields["completion"] as? Double ?? -1, 21.0, accuracy: 0.0001)
    }

    func testJobFieldsKeepRawCompletionWhenPrintTimeGeniusCannotComputeProgress() throws {
        let finishedJSON = """
        {
            "state": "Operational",
            "progress": {"completion": 100.0, "printTime": 1000, "printTimeLeft": 0, "printTimeLeftOrigin": "genius"}
        }
        """
        let finished = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(finishedJSON.utf8)) as? [String: Any])
        XCTAssertEqual(
            WatchPanelInfo.jobFields(fromOctoPrint: finished, printTimeGeniusInstalled: true)["completion"] as? Double,
            100.0
        )

        let stabilizingJSON = """
        {
            "state": "Printing",
            "progress": {"completion": 3.5, "printTime": 45, "printTimeLeft": null, "printTimeLeftOrigin": "genius"}
        }
        """
        let stabilizing = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(stabilizingJSON.utf8)) as? [String: Any])
        XCTAssertEqual(
            WatchPanelInfo.jobFields(fromOctoPrint: stabilizing, printTimeGeniusInstalled: true)["completion"] as? Double,
            3.5
        )
    }
}
