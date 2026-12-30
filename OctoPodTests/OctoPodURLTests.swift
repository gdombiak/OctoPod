import CryptoKit
import Network
import SafariServices
import UIKit
import XCTest
@testable import OctoPod

final class OctoPodURLTests: XCTestCase {
    func testValidURLs() {
        [
            "http://octopi.local", "https://octopi.local",
            "http://www.hola.com", "http://www.hola.com:89", "http://www.hola.com/", "http://www.hola.com:89/", "http://www.hola.com/chau", "http://www.hola.com:89/chau",
            "http://192.168.1.1", "http://192.168.1.1:89", "http://192.168.1.1/", "http://192.168.1.1:89/", "http://192.168.1.1/chau", "http://192.168.1.1:89/chau", "http://192.168.1.1/chau/", "http://192.168.1.1:89/chau/",
            "http://[2001:db8:3c4d:0015:0000:0000:1a2f:1a2b]:89/chau/"
        ].forEach {
            XCTAssertTrue(PrinterUtils.isValidURL(inputURL: $0), "Expected valid URL: \($0)")
            XCTAssertNotNil(WebSocketClient.endpointURL(for: $0), "Expected valid WebSocket URL for: \($0)")
        }
        [
            "qweqwe", "www.google.com", "http://http://www.google.com", "http://www.goo gle.com",
            "", "   ", "http://", "https:///", "http:///octoprint", "/relative/path",
            "ftp://octopi.local", "httpx://octopi.local", "javascript:alert(1)",
            "http://octopi.local:abc", "http://octopi.local:99999", "http://octopi.local:65536", "http://octopi.local:0",
            "http://octopi.local:99999999999999999999", "http://[::1]:99999999999999999999/octo",
            "http://[", "http://[::1",
            "https://octopi.local/octoprint?token=abc", "https://octopi.local/octoprint?token=abc/",
            "https://octopi.local/octoprint#frag", "https://octopi.local?", "https://octopi.local#"
        ].forEach {
            XCTAssertFalse(PrinterUtils.isValidURL(inputURL: $0), "Expected invalid URL: \($0)")
        }
    }

    func testWebSocketEndpointURLConstruction() {
        XCTAssertEqual(
            WebSocketClient.endpointURL(for: "http://octopi.local")?.absoluteString,
            "http://octopi.local/sockjs/websocket"
        )
        XCTAssertEqual(
            WebSocketClient.endpointURL(for: "  https://proxy.example.com:8443/octoprint/ \n")?.absoluteString,
            "https://proxy.example.com:8443/octoprint/sockjs/websocket"
        )
        XCTAssertEqual(
            WebSocketClient.endpointURL(for: "https://proxy.example.com/printers/mk4")?.absoluteString,
            "https://proxy.example.com/printers/mk4/sockjs/websocket"
        )
        XCTAssertEqual(
            WebSocketClient.endpointURL(for: "http://[2001:db8:3c4d:0015:0000:0000:1a2f:1a2b]:89/chau/")?.absoluteString,
            "http://[2001:db8:3c4d:0015:0000:0000:1a2f:1a2b]:89/chau/sockjs/websocket"
        )

        [
            "", " \n ", "octopi.local", "/octoprint", "ftp://octopi.local", "ws://octopi.local",
            "http://", "http:///path", "http://octopi.local:abc", "http://octopi.local:99999",
            "http://octopi.local:99999999999999999999", "http://[::1]:99999999999999999999/octo",
            "http://[", "http://www.goo gle.com", "http://http://octopi.local",
            "https://proxy.example.com/octoprint?token=abc", "https://proxy.example.com/octoprint#top"
        ].forEach {
            XCTAssertNil(WebSocketClient.endpointURL(for: $0), "Expected nil WebSocket URL for: \($0)")
        }
    }

    func testNormalizedPrinterHostnamePreservesBareHostPortsAndSubpathsAndDoesNotMutateQueries() {
        XCTAssertEqual(PrinterUtils.normalizedValidURL(inputURL: "octopi.local"), "http://octopi.local")
        XCTAssertEqual(PrinterUtils.normalizedValidURL(inputURL: "  octopi.local:5000/octoprint/ \n"), "http://octopi.local:5000/octoprint")
        XCTAssertEqual(PrinterUtils.normalizedValidURL(inputURL: "https://proxy.example.com:8443/printers/mk4/"), "https://proxy.example.com:8443/printers/mk4")
        XCTAssertEqual(PrinterUtils.normalizedValidURL(inputURL: "  192.168.1.50:8080/  "), "http://192.168.1.50:8080")

        // Trailing slashes inside query values must not be altered when normalizing.
        XCTAssertEqual(
            URLUtils.stripTrailingSlashes(from: "https://host/octoprint?token=abc/"),
            "https://host/octoprint?token=abc/"
        )

        XCTAssertNil(PrinterUtils.normalizedValidURL(inputURL: "   "))
        XCTAssertNil(PrinterUtils.normalizedValidURL(inputURL: "http://octopi.local:abc"))
        XCTAssertNil(PrinterUtils.normalizedValidURL(inputURL: "http://["))
        XCTAssertNil(PrinterUtils.normalizedValidURL(inputURL: "ftp://octopi.local"))
        XCTAssertNil(PrinterUtils.normalizedValidURL(inputURL: "http://"))
        XCTAssertNil(PrinterUtils.normalizedValidURL(inputURL: "https://host/octoprint?token=abc"))
        XCTAssertNil(PrinterUtils.normalizedValidURL(inputURL: "https://host/octoprint#frag"))
    }

    func testHTTPBaseURLForSafari() {
        XCTAssertEqual(
            URLUtils.httpBaseURL(from: "  https://proxy.example.com:8443/octoprint/ \n")?.absoluteString,
            "https://proxy.example.com:8443/octoprint/"
        )
        XCTAssertEqual(
            URLUtils.httpBaseURL(from: "http://192.168.1.10:5000/printers/mk4")?.absoluteString,
            "http://192.168.1.10:5000/printers/mk4"
        )

        [
            "", "   ", "/relative", "octopi.local", "ftp://octopi.local",
            "javascript:alert(1)", "http://", "http:///octoprint", "http://[", "http://octopi.local:abc",
            "http://octopi.local:99999999999999999999", "http://[::1]:99999999999999999999/octo",
            "https://host/octoprint?token=abc", "https://host/octoprint#section"
        ].forEach {
            XCTAssertNil(URLUtils.httpBaseURL(from: $0), "Expected nil Safari URL for: \($0)")
        }
    }

    func testHTTPClientRejectsInvalidSavedBaseURLsAndPreservesReverseProxyAndRequestQueries() {
        for rejectedBase in [
            "https://host/octoprint?token=abc",
            "https://host/octoprint#frag",
            "http://octopi.local:99999999999999999999",
            "http://[",
            "ftp://octopi.local",
            "octopi.local",
            "http://"
        ] {
            let client = HTTPClient(serverURL: rejectedBase, apiKey: "asd", username: nil, password: nil, headers: nil)
            XCTAssertNil(client.buildURL("/plugin/softwareupdate/check"), "Expected nil REST URL for base: \(rejectedBase)")

            let done = expectation(description: "invalid base GET error callback for \(rejectedBase)")
            client.get("/plugin/softwareupdate/check") { result, error, response in
                XCTAssertNil(result)
                XCTAssertNotNil(error)
                XCTAssertEqual(response.statusCode, 400)
                done.fulfill()
            }
            wait(for: [done], timeout: 5.0)
        }

        let proxyClient = HTTPClient(serverURL: "  https://proxy.example.com:8443/octoprint/ \n", apiKey: "asd", username: nil, password: nil, headers: nil)
        XCTAssertEqual(
            proxyClient.buildURL("/plugin/softwareupdate/check")?.absoluteString,
            "https://proxy.example.com:8443/octoprint/plugin/softwareupdate/check"
        )
        XCTAssertEqual(
            proxyClient.buildURL("/api/files?recursive=true")?.absoluteString,
            "https://proxy.example.com:8443/octoprint/api/files?recursive=true"
        )
    }

    func testDownloadDeliversOneResultAfterURLSessionCompletes() throws {
        let client = HTTPClient(serverURL: "http://test.local", apiKey: "", username: nil, password: nil, headers: nil)
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let task = session.downloadTask(with: try XCTUnwrap(URL(string: "http://test.local/timelapse.mp4")))
        let sample = Data([1, 2, 3])
        let location = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try sample.write(to: location)
        defer { try? FileManager.default.removeItem(at: location) }

        var results: [Data?] = []
        let delegate = WrappedDownloadTaskDelegate(httpClient: client, progress: { _, _ in }) { data, error in
            XCTAssertNil(error)
            results.append(data)
        }
        delegate.urlSession(session, downloadTask: task, didFinishDownloadingTo: location)
        XCTAssertTrue(results.isEmpty)
        delegate.urlSession(session, task: task, didCompleteWithError: nil)
        XCTAssertEqual(results, [sample])

        var errorCount = 0
        let failingDelegate = WrappedDownloadTaskDelegate(httpClient: client, progress: { _, _ in }) { data, error in
            XCTAssertNil(data)
            XCTAssertEqual((error as? URLError)?.code, .networkConnectionLost)
            errorCount += 1
        }
        failingDelegate.urlSession(session, task: task, didCompleteWithError: URLError(.networkConnectionLost))
        XCTAssertEqual(errorCount, 1)
    }

    func testTimelapseDeleteRecognizesSuccessAndReportsRejectedDeletes() {
        let client = OctoPrintRESTClient()
        let recording = Timelapse(name: "test.mp4", size: "1 MB", bytes: 1_000_000, date: "", url: "/downloads/timelapse/test.mp4")
        let cases: [(statusCode: Int, error: URLError?, deleted: Bool)] = [
            (200, nil, true), (204, nil, true), (403, nil, false), (500, nil, false),
            (200, URLError(.networkConnectionLost), false)
        ]

        for result in cases {
            client.httpClient = TimelapseDeleteHTTPClient(statusCode: result.statusCode, error: result.error)
            var callbackCount = 0
            client.deleteTimelapse(timelapse: recording) { deleted, error, response in
                callbackCount += 1
                XCTAssertEqual(deleted, result.deleted)
                XCTAssertEqual(response.statusCode, result.statusCode)
                let expectedError: URLError.Code? = result.error?.code ?? (result.deleted ? nil : .badServerResponse)
                XCTAssertEqual((error as? URLError)?.code, expectedError)
                if expectedError == .badServerResponse {
                    XCTAssertEqual(error?.localizedDescription, NSLocalizedString("Failed to delete file", comment: ""))
                }
            }
            XCTAssertEqual(callbackCount, 1)
        }
    }

    func testTimelapseRequestsFinishWhenDisconnected() {
        let client = OctoPrintRESTClient()
        let recording = Timelapse(name: "test.mp4", size: "1 MB", bytes: 1_000_000, date: "", url: "/downloads/timelapse/test.mp4")
        let connectionMessage = NSLocalizedString("Could not connect to the server", comment: "")

        var listCount = 0
        client.timelapses { recordings, error, response in
            listCount += 1
            XCTAssertNil(recordings)
            XCTAssertEqual((error as? URLError)?.code, .notConnectedToInternet)
            XCTAssertEqual(error?.localizedDescription, connectionMessage)
            XCTAssertEqual(response.statusCode, 503)
        }
        XCTAssertEqual(listCount, 1)

        var deleteCount = 0
        client.deleteTimelapse(timelapse: recording) { deleted, error, response in
            deleteCount += 1
            XCTAssertFalse(deleted)
            XCTAssertEqual((error as? URLError)?.code, .notConnectedToInternet)
            XCTAssertEqual(error?.localizedDescription, connectionMessage)
            XCTAssertEqual(response.statusCode, 503)
        }
        XCTAssertEqual(deleteCount, 1)

        var downloadCount = 0
        client.downloadTimelapse(timelapse: recording, progress: { _, _ in XCTFail("No download was started") }) { data, error in
            downloadCount += 1
            XCTAssertNil(data)
            XCTAssertEqual((error as? URLError)?.code, .notConnectedToInternet)
            XCTAssertEqual(error?.localizedDescription, connectionMessage)
        }
        XCTAssertEqual(downloadCount, 1)
    }

    func testUploadsFinishWhenDisconnected() {
        let client = OctoPrintRESTClient()
        var responses: [String] = []
        let callback: (Bool, Error?, HTTPURLResponse) -> Void = { uploaded, error, response in
            XCTAssertFalse(uploaded)
            XCTAssertEqual((error as? URLError)?.code, .notConnectedToInternet)
            XCTAssertEqual(response.statusCode, 503)
            if let path = response.url?.path {
                responses.append(path)
            }
        }

        client.uploadFileToOctoPrint(path: "Folder", filename: "test.gcode", fileContent: Data(), callback: callback)
        client.uploadFileToSDCard(filename: "test.gcode", fileContent: Data(), callback: callback)
        XCTAssertEqual(responses, ["/api/files/local", "/api/files/sdcard"])
    }

    private final class TimelapseDeleteHTTPClient: HTTPClient {
        let statusCode: Int
        let error: URLError?

        init(statusCode: Int, error: URLError?) {
            self.statusCode = statusCode
            self.error = error
            super.init(serverURL: "http://test.local", apiKey: "", username: nil, password: nil, headers: nil)
        }

        override func delete(_ service: String, callback: @escaping (Bool, Error?, HTTPURLResponse) -> Void) {
            XCTAssertEqual(service, "/api/timelapse/test.mp4")
            let response = HTTPURLResponse(url: buildURL(service)!, statusCode: statusCode, httpVersion: nil, headerFields: nil)!
            callback(statusCode == 204, error, response)
        }
    }

    func testAllHTTPClientEntryPointsInvokeCallbackOnceForInvalidBaseURLs() {
        let payload = ["command": "test"] as NSDictionary

        for invalidBase in ["http://[", "https://host/octoprint?token=abc"] {
            let client = HTTPClient(serverURL: invalidBase, apiKey: "asd", username: nil, password: nil, headers: nil)

            var getCount = 0
            client.get("/api/printer") { result, error, response in
                getCount += 1
                XCTAssertNil(result)
                XCTAssertEqual((error as NSError?)?.code, 400)
                XCTAssertEqual(response.statusCode, 400)
            }
            XCTAssertEqual(getCount, 1, "GET must complete once for \(invalidBase)")

            var downloadCount = 0
            client.download("/downloads/test.gcode", progress: { _, _ in }) { data, error in
                downloadCount += 1
                XCTAssertNil(data)
                XCTAssertEqual((error as NSError?)?.code, 400)
            }
            XCTAssertEqual(downloadCount, 1, "download must complete once for \(invalidBase)")

            var deleteCount = 0
            client.delete("/api/files/local/test.gcode") { requested, error, response in
                deleteCount += 1
                XCTAssertFalse(requested)
                XCTAssertEqual((error as NSError?)?.code, 400)
                XCTAssertEqual(response.statusCode, 400)
            }
            XCTAssertEqual(deleteCount, 1, "DELETE must complete once for \(invalidBase)")

            var postBoolCount = 0
            client.post("/api/job") { requested, error, response in
                postBoolCount += 1
                XCTAssertFalse(requested)
                XCTAssertEqual((error as NSError?)?.code, 400)
                XCTAssertEqual(response.statusCode, 400)
            }
            XCTAssertEqual(postBoolCount, 1, "POST (Bool) must complete once for \(invalidBase)")

            var postJSONCount = 0
            client.post("/api/job", json: payload, expected: 204) { result, error, response in
                postJSONCount += 1
                XCTAssertNil(result)
                XCTAssertEqual((error as NSError?)?.code, 400)
                XCTAssertEqual(response.statusCode, 400)
            }
            XCTAssertEqual(postJSONCount, 1, "POST (JSON) must complete once for \(invalidBase)")

            var patchCount = 0
            client.patch("/api/printerprofiles/default", json: payload, expected: 200) { result, error, response in
                patchCount += 1
                XCTAssertNil(result)
                XCTAssertEqual((error as NSError?)?.code, 400)
                XCTAssertEqual(response.statusCode, 400)
            }
            XCTAssertEqual(patchCount, 1, "PATCH must complete once for \(invalidBase)")

            var putCount = 0
            client.put("/api/settings", json: payload, expected: 200) { result, error, response in
                putCount += 1
                XCTAssertNil(result)
                XCTAssertEqual((error as NSError?)?.code, 400)
                XCTAssertEqual(response.statusCode, 400)
            }
            XCTAssertEqual(putCount, 1, "PUT must complete once for \(invalidBase)")

            var uploadCount = 0
            client.upload("/api/files/local", parameters: nil, filename: "test.gcode", fileContent: Data("G28".utf8), expected: 201) { uploaded, error, response in
                uploadCount += 1
                XCTAssertFalse(uploaded)
                XCTAssertEqual((error as NSError?)?.code, 400)
                XCTAssertEqual(response.statusCode, 400)
            }
            XCTAssertEqual(uploadCount, 1, "upload must complete once for \(invalidBase)")

            var getRedirectCount = 0
            client.get("/api/plugin/octolightHA", redirects: .follow) { result, error, response in
                getRedirectCount += 1
                XCTAssertNil(result)
                XCTAssertEqual((error as NSError?)?.code, 400)
                XCTAssertEqual(response.statusCode, 400)
            }
            XCTAssertEqual(getRedirectCount, 1, "GET (redirects) must complete once for \(invalidBase)")

            var postRedirectCount = 0
            client.post("/api/plugin/octolightHA", json: payload, redirects: .refuseMethodChange) { result, error, response in
                postRedirectCount += 1
                XCTAssertNil(result)
                XCTAssertEqual((error as NSError?)?.code, 400)
                XCTAssertEqual(response.statusCode, 400)
            }
            XCTAssertEqual(postRedirectCount, 1, "POST (redirects) must complete once for \(invalidBase)")
        }
    }

    func testHTTPClientURLs() {
        let client = HTTPClient(serverURL: "http://octopi.local", apiKey: "asd", username: nil, password: nil, headers: nil)
        XCTAssertNotNil(client.buildURL("/plugin/asd"))
        XCTAssertNotNil(client.buildURL("/plugin/prusaslicerthumbnails/thumbnail/E_PLA affe-c.png?20210812223724"))
        XCTAssertNotNil(client.buildURL("/plugin/prusaslicerthumbnails/thumbnail/E_PLA hundepaar.png?20210812220714"))
        XCTAssertNotNil(client.buildURL("/plugin/prusaslicerthumbnails/thumbnail/CE5_cube (1).gcode?20210812220714"))
        let url = client.buildURL("/plugin/prusaslicerthumbnails/thumbnail/CE5_cube >(1).gcode?20210812220714")
        XCTAssertNotNil(client.buildURL("/plugin/prusaslicerthumbnails/thumbnail/CE5_cube #(1).gcode?20210812220714"))
        XCTAssertNotNil(client.buildURL("/plugin/prusaslicerthumbnails/thumbnail/CE5_cube $(1).gcode?20210812220714"))
        XCTAssertNotNil(client.buildURL("/plugin/prusaslicerthumbnails/thumbnail/CE5_cube ?(1).gcode?20210812220714"))
        XCTAssertEqual(url?.absoluteString, "http://octopi.local/plugin/prusaslicerthumbnails/thumbnail/CE5_cube%20%3E(1).gcode?20210812220714")
        XCTAssertEqual(url?.path, "/plugin/prusaslicerthumbnails/thumbnail/CE5_cube >(1).gcode")
        XCTAssertEqual(url?.query, "20210812220714")

        let questionMarkURL = client.buildURL("/plugin/prusaslicerthumbnails/thumbnail/CE5_cube ?(1).gcode?20210812220714")
        XCTAssertEqual(questionMarkURL?.absoluteString, "http://octopi.local/plugin/prusaslicerthumbnails/thumbnail/CE5_cube%20?(1).gcode?20210812220714")
        XCTAssertEqual(questionMarkURL?.path, "/plugin/prusaslicerthumbnails/thumbnail/CE5_cube ")
        XCTAssertEqual(questionMarkURL?.query, "(1).gcode?20210812220714")

        let absoluteURL = client.buildURL("http://octopi.local/plugin/prusaslicerthumbnails/thumbnail/CE5_cube >(1).gcode?20210812220714")
        XCTAssertEqual(absoluteURL?.absoluteString, "http://octopi.local/plugin/prusaslicerthumbnails/thumbnail/CE5_cube%20%3E(1).gcode?20210812220714")
        XCTAssertEqual(absoluteURL?.path, "/plugin/prusaslicerthumbnails/thumbnail/CE5_cube >(1).gcode")
        XCTAssertEqual(absoluteURL?.query, "20210812220714")
    }

    func testPrintFileAcceptsNativeAndPluginThumbnails() {
        let file = PrintFile()
        let reference = "http://octopi.local/downloads/thumbs/local/a%20b.gcode?_cb=123"
        file.parse(json: ["refs": ["thumbnail": reference]])
        XCTAssertEqual(file.thumbnail, .printerReference(reference))

        let pluginPath = "/plugin/prusaslicerthumbnails/thumbnail/a%20b.png"
        file.parse(json: ["thumbnail": pluginPath, "refs": ["thumbnail": reference]])
        XCTAssertEqual(file.thumbnail, .pluginPath("/plugin/prusaslicerthumbnails/thumbnail/a b.png"))

        file.parse(json: ["refs": ["download": "http://octopi.local/downloads/files/local/a.gcode"]])
        XCTAssertNil(file.thumbnail)
    }

    func testPrinterReferencesPreserveEncodingAndStayOnThePrinterOrigin() {
        let client = HTTPClient(serverURL: "https://octopi.local/octoprint", apiKey: "test", username: nil, password: nil, headers: nil)
        let relative = "downloads/thumbs/local/a%20%3F%23%25.gcode?size=32x32&_cb=123"
        let resolved = "https://octopi.local/octoprint/" + relative
        XCTAssertEqual(client.printerReferenceURL(relative)?.absoluteString, resolved)
        XCTAssertEqual(client.printerReferenceURL(resolved)?.absoluteString, resolved)
        XCTAssertEqual(client.printerReferenceURL("/octoprint/" + relative)?.absoluteString, resolved)
        XCTAssertNotNil(client.printerReferenceURL("https://OCTOPI.local:443/octoprint/" + relative))
        XCTAssertNil(client.printerReferenceURL("https://another-printer.local/" + relative))
        XCTAssertNil(client.printerReferenceURL("//another-printer.local/" + relative))
        XCTAssertNil(client.printerReferenceURL("http://octopi.local/" + relative))
        XCTAssertNil(client.printerReferenceURL("https://octopi.local:8443/" + relative))
    }

    func testThumbnailRequestsUsePrinterBoundPathsWithReverseProxyEncoding() {
        let client = OctoPrintRESTClient()
        let http = PrinterThumbnailHTTPClient(serverURL: "https://octopi.local/octoprint", apiKey: "", username: nil, password: nil, headers: nil)
        client.httpClient = http

        let legacy = FileThumbnail.pluginPath("plugin/prusaslicerthumbnails/thumbnail/a b.gcode?123")
        let native = FileThumbnail.printerReference("downloads/thumbs/local/a%20b.gcode?size=32x32")
        for thumbnail in [legacy, native] {
            client.getThumbnailImage(thumbnail) { _, _, _ in }
        }

        XCTAssertEqual(http.printerURLs.map(\.absoluteString), [
            "https://octopi.local/octoprint/plugin/prusaslicerthumbnails/thumbnail/a%20b.gcode?123",
            "https://octopi.local/octoprint/downloads/thumbs/local/a%20b.gcode?size=32x32"
        ])
    }

    private final class PrinterThumbnailHTTPClient: HTTPClient {
        var printerURLs: [URL] = []

        override func getData(_ service: String, callback: @escaping (Data?, Error?, HTTPURLResponse) -> Void) {
            XCTFail("Thumbnail requests must use the printer-bound methods")
        }

        override func getData(fromPrinterPath path: String, callback: @escaping (Data?, Error?, HTTPURLResponse) -> Void) {
            if let url = buildURL(path) { printerURLs.append(url) }
        }

        override func getData(fromPrinterReference path: String, callback: @escaping (Data?, Error?, HTTPURLResponse) -> Void) {
            if let url = printerReferenceURL(path) { printerURLs.append(url) }
        }
    }

    func testNestedFileKeepsItsEncodedNativeThumbnailReference() throws {
        let reference = "http://octopi.local/downloads/thumbs/local/test%20sub_folder/a%20%23b.gcode?_cb=123"
        let folder = PrintFile()
        folder.parse(json: [
            "name": "test sub_folder",
            "type": "folder",
            "children": [[
                "name": "a #b.gcode",
                "type": "machinecode",
                "path": "test sub_folder/a #b.gcode",
                "refs": ["thumbnail": reference]
            ]]
        ])

        let file = try XCTUnwrap(folder.children?.first)
        XCTAssertEqual(file.path, "test sub_folder/a #b.gcode")
        XCTAssertEqual(file.thumbnail, .printerReference(reference))
        let client = HTTPClient(serverURL: "http://octopi.local", apiKey: "test", username: nil, password: nil, headers: nil)
        XCTAssertEqual(client.printerReferenceURL(reference)?.absoluteString, reference)
    }
}

// MARK: - #765: WebSocket Safe Endpoint Construction & Malformed Default Printer Recovery

final class WebSocketAndLaunchURLRegressionTests: PrinterManagerTestCase {
    private final class ConnectionErrorSpy: OctoPrintClientDelegate {
        var failedErrors: [Error] = []
        var connectedHandler: (() -> Void)?

        func printerStateUpdated(event: CurrentStateEvent) {}

        func websocketConnected() {
            connectedHandler?()
        }

        func websocketConnectionFailed(error: Error) {
            failedErrors.append(error)
        }
    }

    /// Minimal localhost HTTP/WebSocket responder for proving active-socket reuse vs replacement.
    private final class LoopbackWebSocketServer {
        private let listener: NWListener
        private let queue = DispatchQueue(label: "org.OctoPodTests.LoopbackWebSocketServer")
        private var connections: [NWConnection] = []
        private var recordedUpgradeHeaders: [[String: String]] = []
        private(set) var port: UInt16 = 0

        var upgradeHeaders: [[String: String]] {
            queue.sync { recordedUpgradeHeaders }
        }

        init() throws {
            let params = NWParameters.tcp
            params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)
            listener = try NWListener(using: params)

            let ready = DispatchSemaphore(value: 0)
            var startupError: Error?
            listener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    self?.port = self?.listener.port?.rawValue ?? 0
                    ready.signal()
                case .failed(let error):
                    startupError = error
                    ready.signal()
                default:
                    break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                self?.accept(connection)
            }
            listener.start(queue: queue)
            guard ready.wait(timeout: .now() + 5) == .success else {
                throw NSError(domain: "LoopbackWebSocketServer", code: 1)
            }
            if let startupError {
                throw startupError
            }
        }

        func stop() {
            listener.cancel()
            queue.sync {
                for connection in connections {
                    connection.cancel()
                }
                connections.removeAll()
            }
        }

        private func accept(_ connection: NWConnection) {
            connections.append(connection)
            connection.start(queue: queue)
            receiveRequest(on: connection, buffer: Data())
        }

        private func receiveRequest(on connection: NWConnection, buffer: Data) {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, isComplete, _ in
                guard let self else { return }
                var combined = buffer
                if let data {
                    combined.append(data)
                }
                if let text = String(data: combined, encoding: .utf8),
                   let headerEnd = text.range(of: "\r\n\r\n") {
                    let headersText = String(text[..<headerEnd.lowerBound])
                    let lines = headersText.components(separatedBy: "\r\n")
                    let wsKey = lines.first { $0.lowercased().hasPrefix("sec-websocket-key:") }?
                        .split(separator: ":", maxSplits: 1)
                        .last?
                        .trimmingCharacters(in: .whitespaces)
                    if let wsKey {
                        var parsedHeaders: [String: String] = [:]
                        for line in lines.dropFirst() {
                            let parts = line.split(separator: ":", maxSplits: 1)
                            if parts.count == 2 {
                                let name = parts[0].trimmingCharacters(in: .whitespaces).lowercased()
                                let value = parts[1].trimmingCharacters(in: .whitespaces)
                                parsedHeaders[name] = value
                            }
                        }
                        self.recordedUpgradeHeaders.append(parsedHeaders)
                        let acceptInput = Data((wsKey + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").utf8)
                        let acceptHash = Data(Insecure.SHA1.hash(data: acceptInput)).base64EncodedString()
                        let response = "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: \(acceptHash)\r\n\r\n"
                        connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in })
                    } else {
                        let body = "{}"
                        let response = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
                        connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in
                            connection.cancel()
                        })
                    }
                } else if !isComplete {
                    self.receiveRequest(on: connection, buffer: combined)
                }
            }
        }
    }

    func testWebSocketClientInitializerFailsSafelyAndPreservesReverseProxySubpath() {
        let appConfiguration = AppConfiguration()

        XCTAssertNil(WebSocketClient(
            appConfiguration: appConfiguration,
            printerURL: "x-coredata://test/Printer/1",
            hostname: "http://[",
            apiKey: "key",
            username: nil,
            password: nil,
            headers: nil,
            sharedNozzle: false
        ))
        XCTAssertNil(WebSocketClient(
            appConfiguration: appConfiguration,
            printerURL: "x-coredata://test/Printer/2",
            hostname: "http://octopi.local:abc",
            apiKey: "key",
            username: nil,
            password: nil,
            headers: nil,
            sharedNozzle: false
        ))
        XCTAssertNil(WebSocketClient(
            appConfiguration: appConfiguration,
            printerURL: "x-coredata://test/Printer/3",
            hostname: "https://proxy.example.com/octoprint?token=abc",
            apiKey: "key",
            username: nil,
            password: nil,
            headers: nil,
            sharedNozzle: false
        ))

        let client = WebSocketClient(
            appConfiguration: appConfiguration,
            printerURL: "x-coredata://test/Printer/4",
            hostname: "  https://proxy.example.com:8443/octoprint/ \n",
            apiKey: "key",
            username: nil,
            password: nil,
            headers: nil,
            sharedNozzle: false
        )
        defer { client?.closeConnection() }
        XCTAssertEqual(client?.endpointURL.absoluteString, "https://proxy.example.com:8443/octoprint/sockjs/websocket")
    }

    func testOctoPrintClientReportsMalformedSavedURLDirectlyViaConnectionErrorCallback() throws {
        let appConfiguration = AppConfiguration()
        let client = OctoPrintClient(printerManager: printerManager, appConfiguration: appConfiguration)
        defer {
            client.disconnectFromServer()
            appConfiguration.remove(appConfigurationDelegate: client)
        }
        let spy = ConnectionErrorSpy()
        client.remove(octoPrintClientDelegate: appConfiguration)
        client.add(octoPrintClientDelegate: spy)

        let printerID = try insertPrinter(defaultPrinter: true, hostname: "http://octopi.local:abc")
        let printer = try XCTUnwrap(persistentContainer.viewContext.existingObject(with: printerID) as? Printer)
        printer.apiKey = "test-api-key"
        try persistentContainer.viewContext.save()

        client.connectToServer(printer: printer)

        XCTAssertNil(client.webSocketClient)
        XCTAssertEqual(spy.failedErrors.count, 1)
        let nsError = try XCTUnwrap(spy.failedErrors.first as NSError?)
        XCTAssertEqual(nsError.domain, NSURLErrorDomain)
        XCTAssertEqual(nsError.code, NSURLErrorBadURL)
    }

    func testPluginUpdatesCheckRejectsSavedQueryBaseURLWithoutSendingRequest() throws {
        let appConfiguration = AppConfiguration()
        let client = OctoPrintClient(printerManager: printerManager, appConfiguration: appConfiguration)
        let pluginUpdatesManager = PluginUpdatesManager(
            printerManager: printerManager,
            octoprintClient: client,
            appConfiguration: appConfiguration
        )
        defer {
            client.disconnectFromServer()
            appConfiguration.remove(appConfigurationDelegate: client)
        }

        let printerID = try insertPrinter(defaultPrinter: true, hostname: "https://host/octoprint?token=abc")
        let printer = try XCTUnwrap(persistentContainer.viewContext.existingObject(with: printerID) as? Printer)
        printer.apiKey = "test-api-key"
        printer.pluginsUpdateNextCheck = nil
        try persistentContainer.viewContext.save()

        client.connectToServer(printer: printer)

        let checked = expectation(description: "plugin updates check rejected invalid saved base URL")
        pluginUpdatesManager.checkUpdatesFor(printer: printer) { error, response, updates in
            XCTAssertNotNil(error)
            XCTAssertEqual(response.statusCode, 400)
            XCTAssertNil(updates)
            checked.fulfill()
        }
        wait(for: [checked], timeout: 5.0)
    }

    func testActiveSocketReusesSamePrinterAndReplacesOnHeaderChangeOrDistinctPrinterRecord() throws {
        let server = try LoopbackWebSocketServer()
        defer { server.stop() }

        let appConfiguration = AppConfiguration()
        let client = OctoPrintClient(printerManager: printerManager, appConfiguration: appConfiguration)
        defer {
            client.disconnectFromServer()
            appConfiguration.remove(appConfigurationDelegate: client)
        }
        let spy = ConnectionErrorSpy()
        let firstConnected = expectation(description: "first websocket became active")
        spy.connectedHandler = {
            spy.connectedHandler = nil
            firstConnected.fulfill()
        }
        client.remove(octoPrintClientDelegate: appConfiguration)
        client.add(octoPrintClientDelegate: spy)

        // Legacy trailing-slash printer address with custom header.
        let firstID = try insertPrinter(defaultPrinter: true, hostname: "http://127.0.0.1:\(server.port)/octoprint/")
        let firstPrinter = try XCTUnwrap(persistentContainer.viewContext.existingObject(with: firstID) as? Printer)
        firstPrinter.apiKey = "key-1"
        firstPrinter.headers = "X-Proxy-Token: initial-token"

        let secondID = try insertPrinter(defaultPrinter: false, hostname: "http://127.0.0.1:\(server.port)/octoprint")
        let secondPrinter = try XCTUnwrap(persistentContainer.viewContext.existingObject(with: secondID) as? Printer)
        secondPrinter.apiKey = "key-1"
        secondPrinter.headers = "X-Proxy-Token: rotated-token"
        try persistentContainer.viewContext.save()

        client.connectToServer(printer: firstPrinter)
        let firstSocket = try XCTUnwrap(client.webSocketClient)
        XCTAssertEqual(
            firstSocket.endpointURL.absoluteString,
            "http://127.0.0.1:\(server.port)/octoprint/sockjs/websocket"
        )
        wait(for: [firstConnected], timeout: 5.0)
        XCTAssertEqual(server.upgradeHeaders.count, 1)
        XCTAssertEqual(server.upgradeHeaders.last?["x-proxy-token"], "initial-token")

        // Prove the first socket is active and reused when reconnecting to the same legacy trailing-slash printer with unchanged settings.
        let firstURI = firstID.uriRepresentation().absoluteString
        let secondURI = secondID.uriRepresentation().absoluteString
        XCTAssertTrue(firstSocket.isConnected(printerURL: firstURI, hostname: firstPrinter.hostname, apiKey: firstPrinter.apiKey, username: firstPrinter.username, password: firstPrinter.password, headers: firstPrinter.headers))

        client.connectToServer(printer: firstPrinter)
        XCTAssertTrue(client.webSocketClient === firstSocket)
        XCTAssertEqual(server.upgradeHeaders.count, 1)

        // Changing a custom header on the same legacy trailing-slash printer must open a new socket with the new header.
        firstPrinter.headers = "X-Proxy-Token: rotated-token"
        try persistentContainer.viewContext.save()
        XCTAssertFalse(firstSocket.isConnected(printerURL: firstURI, hostname: firstPrinter.hostname, apiKey: firstPrinter.apiKey, username: firstPrinter.username, password: firstPrinter.password, headers: firstPrinter.headers))

        let updatedConnected = expectation(description: "updated websocket connected with new custom header")
        spy.connectedHandler = {
            spy.connectedHandler = nil
            updatedConnected.fulfill()
        }
        client.connectToServer(printer: firstPrinter)
        let updatedSocket = try XCTUnwrap(client.webSocketClient)
        XCTAssertFalse(updatedSocket === firstSocket)
        wait(for: [updatedConnected], timeout: 5.0)
        XCTAssertEqual(server.upgradeHeaders.count, 2)
        XCTAssertEqual(server.upgradeHeaders.last?["x-proxy-token"], "rotated-token")

        // Switching to a different printer record (even with matching settings and address differing only by trailing slash) must still open a new socket.
        XCTAssertFalse(updatedSocket.isConnected(printerURL: secondURI, hostname: secondPrinter.hostname, apiKey: secondPrinter.apiKey, username: secondPrinter.username, password: secondPrinter.password, headers: secondPrinter.headers))
        let secondConnected = expectation(description: "second printer websocket connected")
        spy.connectedHandler = {
            spy.connectedHandler = nil
            secondConnected.fulfill()
        }
        client.connectToServer(printer: secondPrinter)
        let secondSocket = try XCTUnwrap(client.webSocketClient)
        XCTAssertFalse(secondSocket === updatedSocket)
        wait(for: [secondConnected], timeout: 5.0)
        XCTAssertEqual(server.upgradeHeaders.count, 3)
        XCTAssertTrue(spy.failedErrors.isEmpty)
    }

    func testLaunchingAndSelectingMalformedDefaultPrinterLeavesSettingsAccessible() throws {
        let appConfiguration = AppConfiguration()
        let octoPrintClient = OctoPrintClient(printerManager: printerManager, appConfiguration: appConfiguration)
        let cloudKitPrinterManager = CloudKitPrinterManager(printerManager: printerManager)
        let defaultPrinterManager = DefaultPrinterManager(
            printerManager: printerManager,
            octoprintClient: octoPrintClient,
            watchSessionManager: WatchSessionManager(
                printerManager: printerManager,
                cloudKitPrinterManager: cloudKitPrinterManager,
                octoprintClient: octoPrintClient
            )
        )
        let pluginUpdatesManager = PluginUpdatesManager(
            printerManager: printerManager,
            octoprintClient: octoPrintClient,
            appConfiguration: appConfiguration
        )
        defer {
            octoPrintClient.disconnectFromServer()
            appConfiguration.remove(appConfigurationDelegate: octoPrintClient)
        }

        let malformedDefaultID = try insertPrinter(defaultPrinter: true, hostname: "http://[")
        let malformedDefault = try XCTUnwrap(persistentContainer.viewContext.existingObject(with: malformedDefaultID) as? Printer)
        malformedDefault.name = "Broken Default"
        malformedDefault.apiKey = "key1"
        malformedDefault.pluginsUpdateNextCheck = Date().addingTimeInterval(3600)

        let secondMalformedID = try insertPrinter(defaultPrinter: false, hostname: "http://octopi.local:badport")
        let secondMalformed = try XCTUnwrap(persistentContainer.viewContext.existingObject(with: secondMalformedID) as? Printer)
        secondMalformed.name = "Broken Second"
        secondMalformed.apiKey = "key2"
        secondMalformed.pluginsUpdateNextCheck = Date().addingTimeInterval(3600)
        try persistentContainer.viewContext.save()

        let storyboard = UIStoryboard(name: "Main", bundle: Bundle(for: PanelViewController.self))
        let tabBarController = try XCTUnwrap(storyboard.instantiateInitialViewController() as? UITabBarController)
        let navControllers = try XCTUnwrap(tabBarController.viewControllers as? [UINavigationController])
        let panelVC = try XCTUnwrap(navControllers.first?.viewControllers.first as? PanelViewController)
        let settingsTabIndex = try XCTUnwrap(navControllers.firstIndex { $0.viewControllers.first is SettingsTabViewController })

        panelVC.printerManager = printerManager
        panelVC.octoprintClient = octoPrintClient
        panelVC.appConfiguration = appConfiguration
        panelVC.defaultPrinterManager = defaultPrinterManager
        panelVC.pluginUpdatesManager = pluginUpdatesManager

        // Drive real UIKit appearance lifecycle through the window without calling viewWillAppear directly.
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window.rootViewController = tabBarController
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        waitUntilConnectionErrorVisible(panelVC)

        XCTAssertNil(octoPrintClient.webSocketClient)
        XCTAssertFalse(panelVC.notRefreshingButton.isHidden)
        XCTAssertNotNil(panelVC.notRefreshingReason)

        // Switch to another malformed printer while running.
        // Clear the first printer's error UI so the wait cannot pass on stale state.
        panelVC.notRefreshingButton.isHidden = true
        panelVC.notRefreshingReason = nil
        panelVC.changeDefaultPrinter(printer: secondMalformed)
        waitUntilConnectionErrorVisible(panelVC)

        XCTAssertEqual(printerManager.getDefaultPrinter()?.objectID, secondMalformedID)
        XCTAssertNil(octoPrintClient.webSocketClient)
        XCTAssertFalse(panelVC.notRefreshingButton.isHidden)
        XCTAssertNotNil(panelVC.notRefreshingReason)

        // Verify Settings remains accessible so the user can edit or replace the malformed printer.
        tabBarController.selectedIndex = settingsTabIndex
        let selectedNav = try XCTUnwrap(tabBarController.selectedViewController as? UINavigationController)
        let settingsTab = try XCTUnwrap(selectedNav.viewControllers.first as? SettingsTabViewController)
        XCTAssertEqual(tabBarController.selectedIndex, settingsTabIndex)
        waitUntil { settingsTab.children.first is SettingsViewController }
        let settingsVC = try XCTUnwrap(settingsTab.children.first as? SettingsViewController)
        waitUntil { settingsVC.viewIfLoaded?.window != nil }
        XCTAssertNotNil(settingsVC.view)
    }

    private func waitUntilConnectionErrorVisible(_ panelVC: PanelViewController) {
        waitForCondition {
            panelVC.notRefreshingButton?.isHidden == false && panelVC.notRefreshingReason != nil
        }
    }

    private func waitUntil(_ condition: @escaping () -> Bool) {
        waitForCondition(condition)
    }
}

private func waitForCondition(timeout: TimeInterval = 5, _ condition: @escaping () -> Bool) {
    if condition() { return }
    let done = XCTestExpectation(description: "condition")
    let timer = Timer(timeInterval: 0.02, repeats: true) { timer in
        if condition() {
            timer.invalidate()
            done.fulfill()
        }
    }
    RunLoop.main.add(timer, forMode: .common)
    let result = XCTWaiter.wait(for: [done], timeout: timeout)
    timer.invalidate()
    XCTAssertEqual(result, .completed)
    XCTAssertTrue(condition())
}

// MARK: - #766: Printer Details Validation on Change and Save

final class PrinterDetailsValidationRegressionTests: PrinterManagerTestCase {
    private final class UnwindHostViewController: UIViewController {
        var unwindCount = 0

        @IBAction func unwindPrintersUpdated(_ segue: UIStoryboardSegue) {
            unwindCount += 1
        }
    }

    private func makeNavigationHost(pushing vc: PrinterDetailsViewController) -> (window: UIWindow, host: UnwindHostViewController, nav: UINavigationController) {
        let host = UnwindHostViewController()
        let nav = UINavigationController(rootViewController: host)
        nav.pushViewController(vc, animated: false)

        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window.rootViewController = nav
        window.makeKeyAndVisible()
        waitUntil { vc.viewIfLoaded?.window != nil }
        return (window, host, nav)
    }

    private func instantiatePrinterDetailsVC(octoPrintClient: OctoPrintClient) throws -> PrinterDetailsViewController {
        let storyboard = UIStoryboard(name: "Main", bundle: Bundle(for: PrinterDetailsViewController.self))
        let vc = try XCTUnwrap(storyboard.instantiateViewController(withIdentifier: "PrinterDetailsViewController") as? PrinterDetailsViewController)
        vc.printerManager = printerManager
        vc.octoprintClient = octoPrintClient
        return vc
    }

    func testHostnameFieldWiresEditingChangedAndBlocksSaveWithoutLeavingField() throws {
        let appConfiguration = AppConfiguration()
        let octoPrintClient = OctoPrintClient(printerManager: printerManager, appConfiguration: appConfiguration)
        defer {
            octoPrintClient.disconnectFromServer()
            appConfiguration.remove(appConfigurationDelegate: octoPrintClient)
        }

        let printerID = try insertPrinter(defaultPrinter: true, hostname: "http://octopi.local")
        let printer = try XCTUnwrap(persistentContainer.viewContext.existingObject(with: printerID) as? Printer)
        printer.name = "MK4"
        printer.apiKey = "valid-key"
        try persistentContainer.viewContext.save()

        let vc = try instantiatePrinterDetailsVC(octoPrintClient: octoPrintClient)
        vc.updatePrinter = printer

        let (window, host, nav) = makeNavigationHost(pushing: vc)
        defer { window.isHidden = true }

        // Confirm storyboard wires editingChanged to fieldChanged: on hostnameField.
        let editingChangedActions = vc.hostnameField.actions(forTarget: vc, forControlEvent: .editingChanged) ?? []
        XCTAssertTrue(editingChangedActions.contains("fieldChanged:"))

        // Editing another field enables Save while the address is valid.
        vc.printerNameField.text = "MK4 Updated"
        vc.fieldChanged(vc.printerNameField!)
        XCTAssertTrue(vc.saveButton.isEnabled)

        // Now edit hostname to a malformed address without ending editing.
        vc.hostnameField.text = "http://octopi.local:badport"
        vc.hostnameField.sendActions(for: .editingChanged)
        XCTAssertFalse(vc.saveButton.isEnabled)

        // Even if Save is invoked directly while still focused, editor stays open and shows URL error.
        vc.saveChanges(vc.saveButton!)
        waitUntil { !vc.urlErrorMessageLabel.isHidden }
        XCTAssertEqual(host.unwindCount, 0)
        XCTAssertTrue(nav.topViewController === vc)
        XCTAssertFalse(vc.urlErrorMessageLabel.isHidden)
        XCTAssertFalse(vc.saveButton.isEnabled)
        XCTAssertEqual(try fetchPrinterState(id: printerID).hostname, "http://octopi.local")
    }

    func testSavingNewAndExistingPrintersPersistsNormalizedBareHostnameAndFixesInvalidSavedAddress() throws {
        let appConfiguration = AppConfiguration()
        let octoPrintClient = OctoPrintClient(printerManager: printerManager, appConfiguration: appConfiguration)
        defer {
            octoPrintClient.disconnectFromServer()
            appConfiguration.remove(appConfigurationDelegate: octoPrintClient)
        }

        // 1. Existing printer with an already-saved malformed address can be corrected and saved via real unwind segue.
        let brokenID = try insertPrinter(defaultPrinter: true, hostname: "http://[")
        let brokenPrinter = try XCTUnwrap(persistentContainer.viewContext.existingObject(with: brokenID) as? Printer)
        brokenPrinter.name = "Broken"
        brokenPrinter.apiKey = "api-key-1"
        try persistentContainer.viewContext.save()

        let editVC = try instantiatePrinterDetailsVC(octoPrintClient: octoPrintClient)
        editVC.updatePrinter = brokenPrinter

        let (editWindow, editHost, editNav) = makeNavigationHost(pushing: editVC)
        defer { editWindow.isHidden = true }

        XCTAssertFalse(editVC.urlErrorMessageLabel.isHidden)
        XCTAssertTrue(editVC.urlErrorMessageLabel.isAccessibilityElement)
        XCTAssertEqual(editVC.hostnameField.superview?.accessibilityElements as? [UIView],
                       [editVC.hostnameField, editVC.urlErrorMessageLabel])

        // Correct with a bare hostname + port + reverse-proxy path + whitespace, tap Save without leaving field.
        editVC.hostnameField.text = "  octopi.local:5000/octoprint/ \n"
        editVC.hostnameField.sendActions(for: .editingChanged)
        XCTAssertTrue(editVC.saveButton.isEnabled)
        XCTAssertTrue(editVC.urlErrorMessageLabel.isHidden)
        XCTAssertFalse(editVC.urlErrorMessageLabel.isAccessibilityElement)
        XCTAssertEqual(editVC.hostnameField.superview?.accessibilityElements as? [UIView], [editVC.hostnameField])

        editVC.saveChanges(editVC.saveButton!)
        waitUntil { editHost.unwindCount == 1 }
        XCTAssertEqual(editHost.unwindCount, 1)
        XCTAssertTrue(editNav.topViewController === editHost)
        XCTAssertEqual(editVC.hostnameField.text, "http://octopi.local:5000/octoprint")
        XCTAssertEqual(try fetchPrinterState(id: brokenID).hostname, "http://octopi.local:5000/octoprint")

        // 2. Adding a new printer with bare hostname persists the normalized value.
        let addVC = try instantiatePrinterDetailsVC(octoPrintClient: octoPrintClient)
        addVC.newPrinterPosition = 1
        let (addWindow, addHost, addNav) = makeNavigationHost(pushing: addVC)
        defer { addWindow.isHidden = true }

        addVC.printerNameField.text = "Prusa Mini"
        addVC.apiKeyField.text = "api-key-2"
        addVC.hostnameField.text = "  mini.local/printer/  "
        addVC.hostnameField.sendActions(for: .editingChanged)
        XCTAssertTrue(addVC.saveButton.isEnabled)

        addVC.saveChanges(addVC.saveButton!)
        waitUntil { addHost.unwindCount == 1 }
        XCTAssertEqual(addHost.unwindCount, 1)
        XCTAssertTrue(addNav.topViewController === addHost)
        let addedID = try freshPrinterID(named: "Prusa Mini")
        XCTAssertEqual(try fetchPrinterState(id: addedID).hostname, "http://mini.local/printer")
    }

    private func waitUntil(_ condition: @escaping () -> Bool) {
        waitForCondition(condition)
    }
}

// MARK: - #767: Guarded Safari Actions in Terminal and Application Key Setup

final class SafariActionsRegressionTests: PrinterManagerTestCase {
    private func waitForPresentation(on viewController: UIViewController, timeout: TimeInterval = 5) -> UIViewController? {
        waitForCondition(timeout: timeout) { viewController.presentedViewController != nil }
        return viewController.presentedViewController
    }

    private func dismissPresented(on viewController: UIViewController) {
        guard let presented = viewController.presentedViewController else {
            return
        }
        let dismissed = expectation(description: "dismissed presented view controller")
        presented.dismiss(animated: false) {
            dismissed.fulfill()
        }
        wait(for: [dismissed], timeout: 5.0)
    }

    func testTerminalOpenOctoPrintWebRejectsInvalidURLAndPresentsSafariForValidReverseProxyURL() throws {
        let appConfiguration = AppConfiguration()
        let octoPrintClient = OctoPrintClient(printerManager: printerManager, appConfiguration: appConfiguration)
        defer {
            octoPrintClient.disconnectFromServer()
            appConfiguration.remove(appConfigurationDelegate: octoPrintClient)
        }

        let storyboard = UIStoryboard(name: "Main", bundle: Bundle(for: TerminalViewController.self))
        let tabBarController = try XCTUnwrap(storyboard.instantiateInitialViewController() as? UITabBarController)
        let navControllers = try XCTUnwrap(tabBarController.viewControllers as? [UINavigationController])
        let terminalVC = try XCTUnwrap(navControllers.compactMap { $0.viewControllers.first as? TerminalViewController }.first)
        terminalVC.printerManager = printerManager
        terminalVC.octoprintClient = octoPrintClient
        terminalVC.appConfiguration = appConfiguration

        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window.rootViewController = UINavigationController(rootViewController: terminalVC)
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        waitUntil { terminalVC.viewIfLoaded?.window != nil }

        // Invalid saved URL -> no crash, no Safari, actionable alert shown.
        let badID = try insertPrinter(defaultPrinter: true, hostname: "ftp://octopi.local")
        terminalVC.openOctoPrintWeb(terminalVC)
        let alert = try XCTUnwrap(waitForPresentation(on: terminalVC) as? UIAlertController)
        XCTAssertFalse(alert.message?.isEmpty ?? true)
        dismissPresented(on: terminalVC)

        // Valid URL with port and reverse-proxy subpath -> presents SFSafariViewController cleanly.
        let printer = try XCTUnwrap(persistentContainer.viewContext.existingObject(with: badID) as? Printer)
        printer.hostname = "https://proxy.example.com:8443/octoprint"
        try persistentContainer.viewContext.save()

        terminalVC.openOctoPrintWeb(terminalVC)
        let safariVC = waitForPresentation(on: terminalVC)
        XCTAssertTrue(safariVC is SFSafariViewController)
        dismissPresented(on: terminalVC)
    }

    func testAppKeyOpenSafariGuardsInvalidInputAndUpdatesNavigationStateOnlyWhenPresented() throws {
        let appConfiguration = AppConfiguration()
        let octoPrintClient = OctoPrintClient(printerManager: printerManager, appConfiguration: appConfiguration)
        defer {
            octoPrintClient.disconnectFromServer()
            appConfiguration.remove(appConfigurationDelegate: octoPrintClient)
        }

        let storyboard = UIStoryboard(name: "Main", bundle: Bundle(for: AppKeyViewController.self))
        let vc = try XCTUnwrap(storyboard.instantiateViewController(withIdentifier: "AppKeyViewController") as? AppKeyViewController)
        vc.printerManager = printerManager
        vc.octoprintClient = octoPrintClient

        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window.rootViewController = UINavigationController(rootViewController: vc)
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        waitUntil { vc.viewIfLoaded?.window != nil }

        // Simulate fields locked during request, then invalid hostname when opening Safari.
        vc.hostnameField.isEnabled = false
        for invalid in ["http://[", "/relative/path", "octopi.local", "ftp://octopi.local", "http://", "https://host/octoprint?token=abc"] {
            vc.hostnameField.text = invalid
            vc.openSafariOnOctoPrint()
            XCTAssertNil(vc.presentedViewController, "Safari should not open for \(invalid)")
            XCTAssertFalse(vc.navigatedToOctoPrintWeb, "Navigation state must not update for \(invalid)")
            XCTAssertFalse(vc.urlErrorMessageLabel.isHidden)
            XCTAssertFalse(vc.requestStatusLabel.text?.isEmpty ?? true)
            XCTAssertTrue(vc.hostnameField.isEnabled, "Screen must remain usable after invalid URL error")
            XCTAssertFalse(vc.requestKeyButton.isEnabled, "Request button stays disabled while URL is invalid")
        }

        // Valid URL with reverse-proxy base path -> presents real SFSafariViewController and updates navigation state.
        vc.openSafariOnOctoPrint(urlString: "https://proxy.example.com:8443/octoprint")
        let safariVC = waitForPresentation(on: vc)
        XCTAssertTrue(safariVC is SFSafariViewController)
        XCTAssertTrue(vc.navigatedToOctoPrintWeb)
        dismissPresented(on: vc)
    }

    func testAppKeyMissingNameOnSavePreservesApprovedKeyAndBoundAddress() throws {
        final class UnwindHostViewController: UIViewController {
            var unwindCount = 0

            @IBAction func unwindPrintersUpdated(_ segue: UIStoryboardSegue) {
                unwindCount += 1
            }
        }

        final class LoopbackAppKeyServer {
            private let listener: NWListener
            private let queue = DispatchQueue(label: "org.OctoPodTests.LoopbackAppKeyServer")
            private var connections: [NWConnection] = []
            private(set) var port: UInt16 = 0
            private let issuedKey: String

            init(issuedKey: String) throws {
                self.issuedKey = issuedKey
                let params = NWParameters.tcp
                params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)
                listener = try NWListener(using: params)

                let ready = DispatchSemaphore(value: 0)
                var startupError: Error?
                listener.stateUpdateHandler = { [weak self] state in
                    switch state {
                    case .ready:
                        self?.port = self?.listener.port?.rawValue ?? 0
                        ready.signal()
                    case .failed(let error):
                        startupError = error
                        ready.signal()
                    default:
                        break
                    }
                }
                listener.newConnectionHandler = { [weak self] connection in
                    self?.accept(connection)
                }
                listener.start(queue: queue)
                guard ready.wait(timeout: .now() + 5) == .success else {
                    throw NSError(domain: "LoopbackAppKeyServer", code: 1)
                }
                if let startupError {
                    throw startupError
                }
            }

            func stop() {
                listener.cancel()
                queue.sync {
                    for connection in connections {
                        connection.cancel()
                    }
                    connections.removeAll()
                }
            }

            private func accept(_ connection: NWConnection) {
                connections.append(connection)
                connection.start(queue: queue)
                receive(on: connection, buffer: Data())
            }

            private func receive(on connection: NWConnection, buffer: Data) {
                connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, isComplete, _ in
                    guard let self else { return }
                    var combined = buffer
                    if let data {
                        combined.append(data)
                    }
                    if let text = String(data: combined, encoding: .utf8),
                       let headerEnd = text.range(of: "\r\n\r\n") {
                        let firstLine = String(text[..<headerEnd.lowerBound]).components(separatedBy: "\r\n").first ?? ""
                        let target = firstLine.split(separator: " ").dropFirst().first.map(String.init) ?? ""
                        let response: String
                        if target.hasSuffix("/plugin/appkeys/probe") {
                            response = "HTTP/1.1 204 No Content\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                        } else if target.hasSuffix("/plugin/appkeys/request") {
                            let body = "{}"
                            response = "HTTP/1.1 201 Created\r\nLocation: /plugin/appkeys/decision/1\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
                        } else if target.hasSuffix("/plugin/appkeys/decision/1") {
                            let body = "{\"api_key\":\"\(self.issuedKey)\"}"
                            response = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
                        } else {
                            response = "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                        }
                        connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in
                            connection.cancel()
                        })
                    } else if !isComplete {
                        self.receive(on: connection, buffer: combined)
                    }
                }
            }
        }

        let issuedKey = "approved-app-key-987"
        let server = try LoopbackAppKeyServer(issuedKey: issuedKey)
        defer { server.stop() }

        let appConfiguration = AppConfiguration()
        let octoPrintClient = OctoPrintClient(printerManager: printerManager, appConfiguration: appConfiguration)
        defer {
            octoPrintClient.disconnectFromServer()
            appConfiguration.remove(appConfigurationDelegate: octoPrintClient)
        }

        let storyboard = UIStoryboard(name: "Main", bundle: Bundle(for: AppKeyViewController.self))
        let vc = try XCTUnwrap(storyboard.instantiateViewController(withIdentifier: "AppKeyViewController") as? AppKeyViewController)
        vc.printerManager = printerManager
        vc.octoprintClient = octoPrintClient
        vc.newPrinterPosition = 0

        let host = UnwindHostViewController()
        let nav = UINavigationController(rootViewController: host)
        nav.pushViewController(vc, animated: false)

        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window.rootViewController = nav
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        waitUntil { vc.viewIfLoaded?.window != nil }

        let expectedHostname = "http://127.0.0.1:\(server.port)/octoprint"
        vc.printerNameField.text = "MK4"
        vc.hostnameField.text = "  \(expectedHostname)/  "
        vc.fieldChanged(vc.hostnameField!)
        XCTAssertTrue(vc.requestKeyButton.isEnabled)

        // Focus hostname field, start Request, then resign first responder without changing the address
        // (matching tapping Request while editing hostname, which fires editingDidEnd -> urlChanged).
        XCTAssertTrue(vc.hostnameField.becomeFirstResponder())
        XCTAssertTrue(vc.hostnameField.isFirstResponder)
        vc.requestAppKeyPressed(vc.requestKeyButton!)
        XCTAssertTrue(vc.hostnameField.resignFirstResponder())
        XCTAssertFalse(vc.hostnameField.isFirstResponder)

        let approvalDeadline = Date().addingTimeInterval(5.0)
        while vc.appKey == nil && Date() < approvalDeadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        let approvalMessage = NSLocalizedString("Application Key obtained. Click save to finish.", comment: "")
        let missingNameMessage = NSLocalizedString("Enter a printer name before saving.", comment: "")

        XCTAssertEqual(vc.appKey, issuedKey)
        XCTAssertEqual(vc.requestStatusLabel.text, approvalMessage)
        XCTAssertEqual(vc.requestStatusLabel.textColor, UIColor.systemGreen)
        XCTAssertTrue(vc.saveButton.isEnabled)
        XCTAssertFalse(vc.hostnameField.isEnabled)

        // Clearing the printer name (whitespace-only and blank) via editingChanged disables Save and updates the status immediately.
        for blankName in ["   ", ""] {
            vc.printerNameField.text = blankName
            vc.printerNameField.sendActions(for: .editingChanged)
            XCTAssertFalse(vc.saveButton.isEnabled)
            XCTAssertEqual(vc.requestStatusLabel.text, missingNameMessage)
            XCTAssertEqual(vc.requestStatusLabel.textColor, UIColor.red)
            XCTAssertEqual(vc.appKey, issuedKey, "Approved key must be preserved while correcting name")
            XCTAssertFalse(vc.hostnameField.isEnabled, "Connection fields must remain locked after key approval")
            XCTAssertFalse(vc.usernameField.isEnabled)
            XCTAssertFalse(vc.passwordField.isEnabled)
            XCTAssertFalse(vc.headersField.isEnabled)
            XCTAssertFalse(vc.scanInstallationsButton.isEnabled)
            XCTAssertFalse(vc.requestKeyButton.isEnabled)
            XCTAssertTrue(vc.urlErrorMessageLabel.isHidden, "Missing name must not show a URL error")
        }

        // Restoring a valid name via editingChanged restores the approval message and re-enables Save without requesting another key.
        vc.printerNameField.text = "MK4 Proxy"
        vc.printerNameField.sendActions(for: .editingChanged)
        XCTAssertEqual(vc.requestStatusLabel.text, approvalMessage)
        XCTAssertEqual(vc.requestStatusLabel.textColor, UIColor.systemGreen)
        XCTAssertTrue(vc.saveButton.isEnabled)
        XCTAssertFalse(vc.hostnameField.isEnabled)
        XCTAssertFalse(vc.requestKeyButton.isEnabled)

        vc.saveChanges(vc.saveButton!)
        waitUntil { host.unwindCount == 1 }
        XCTAssertEqual(host.unwindCount, 1)
        XCTAssertTrue(nav.topViewController === host)

        let savedID = try freshPrinterID(named: "MK4 Proxy")
        let savedPrinter = try XCTUnwrap(persistentContainer.viewContext.existingObject(with: savedID) as? Printer)
        XCTAssertEqual(savedPrinter.hostname, expectedHostname)
        XCTAssertEqual(savedPrinter.apiKey, issuedKey)
    }

    func testAppKeyFastDeclineAndSameAddressRetryDoNotFireStaleSafariTimer() throws {
        enum DecisionMode {
            case decline
            case pending
            case approve(String)
        }

        final class UnwindHostViewController: UIViewController {
            var unwindCount = 0

            @IBAction func unwindPrintersUpdated(_ segue: UIStoryboardSegue) {
                unwindCount += 1
            }
        }

        final class ScriptedAppKeyServer {
            private let listener: NWListener
            private let queue = DispatchQueue(label: "org.OctoPodTests.ScriptedAppKeyServer")
            private var connections: [NWConnection] = []
            private var nextDecisionID = 0
            private var modesByDecisionID: [Int: DecisionMode] = [:]
            private(set) var port: UInt16 = 0

            init() throws {
                let params = NWParameters.tcp
                params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)
                listener = try NWListener(using: params)

                let ready = DispatchSemaphore(value: 0)
                var startupError: Error?
                listener.stateUpdateHandler = { [weak self] state in
                    switch state {
                    case .ready:
                        self?.port = self?.listener.port?.rawValue ?? 0
                        ready.signal()
                    case .failed(let error):
                        startupError = error
                        ready.signal()
                    default:
                        break
                    }
                }
                listener.newConnectionHandler = { [weak self] connection in
                    self?.accept(connection)
                }
                listener.start(queue: queue)
                guard ready.wait(timeout: .now() + 5) == .success else {
                    throw NSError(domain: "ScriptedAppKeyServer", code: 1)
                }
                if let startupError {
                    throw startupError
                }
            }

            func setMode(_ mode: DecisionMode, forDecision id: Int) {
                queue.sync {
                    modesByDecisionID[id] = mode
                }
            }

            func stop() {
                listener.cancel()
                queue.sync {
                    for connection in connections {
                        connection.cancel()
                    }
                    connections.removeAll()
                }
            }

            private func accept(_ connection: NWConnection) {
                connections.append(connection)
                connection.start(queue: queue)
                receive(on: connection, buffer: Data())
            }

            private func receive(on connection: NWConnection, buffer: Data) {
                connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, isComplete, _ in
                    guard let self else { return }
                    var combined = buffer
                    if let data {
                        combined.append(data)
                    }
                    if let text = String(data: combined, encoding: .utf8),
                       let headerEnd = text.range(of: "\r\n\r\n") {
                        let firstLine = String(text[..<headerEnd.lowerBound]).components(separatedBy: "\r\n").first ?? ""
                        let target = firstLine.split(separator: " ").dropFirst().first.map(String.init) ?? ""
                        let response: String
                        if target.hasSuffix("/plugin/appkeys/probe") {
                            response = "HTTP/1.1 204 No Content\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                        } else if target.hasSuffix("/plugin/appkeys/request") {
                            self.nextDecisionID += 1
                            let id = self.nextDecisionID
                            let body = "{}"
                            response = "HTTP/1.1 201 Created\r\nLocation: /plugin/appkeys/decision/\(id)\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
                        } else if let range = target.range(of: "/plugin/appkeys/decision/"),
                                  let id = Int(target[range.upperBound...]) {
                            switch self.modesByDecisionID[id] ?? .decline {
                            case .decline:
                                response = "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                            case .pending:
                                response = "HTTP/1.1 202 Accepted\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                            case .approve(let key):
                                let body = "{\"api_key\":\"\(key)\"}"
                                response = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
                            }
                        } else {
                            response = "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                        }
                        connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in
                            connection.cancel()
                        })
                    } else if !isComplete {
                        self.receive(on: connection, buffer: combined)
                    }
                }
            }
        }

        let server = try ScriptedAppKeyServer()
        defer { server.stop() }
        // Request 1 declines immediately; Request 2 declines immediately; Request 3 stays pending until Safari opens, then approves.
        server.setMode(.decline, forDecision: 1)
        server.setMode(.decline, forDecision: 2)
        server.setMode(.pending, forDecision: 3)

        let appConfiguration = AppConfiguration()
        let octoPrintClient = OctoPrintClient(printerManager: printerManager, appConfiguration: appConfiguration)
        defer {
            octoPrintClient.disconnectFromServer()
            appConfiguration.remove(appConfigurationDelegate: octoPrintClient)
        }

        let storyboard = UIStoryboard(name: "Main", bundle: Bundle(for: AppKeyViewController.self))
        let vc = try XCTUnwrap(storyboard.instantiateViewController(withIdentifier: "AppKeyViewController") as? AppKeyViewController)
        vc.printerManager = printerManager
        vc.octoprintClient = octoPrintClient
        vc.newPrinterPosition = 0

        let host = UnwindHostViewController()
        let nav = UINavigationController(rootViewController: host)
        nav.pushViewController(vc, animated: false)

        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window.rootViewController = nav
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        waitUntil { vc.viewIfLoaded?.window != nil }

        let printerURL = "http://127.0.0.1:\(server.port)/octoprint"
        let declinedMessage = NSLocalizedString("User declined or request timed out.", comment: "")
        vc.printerNameField.text = "Retry Printer"
        vc.hostnameField.text = printerURL
        vc.fieldChanged(vc.hostnameField!)

        // 1. Fast decline alone must NOT open Safari when its 2-second timer elapses.
        vc.requestAppKeyPressed(vc.requestKeyButton!)
        let decline1Deadline = Date().addingTimeInterval(3.0)
        while vc.requestStatusLabel.text != declinedMessage && Date() < decline1Deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        XCTAssertEqual(vc.requestStatusLabel.text, declinedMessage)
        XCTAssertTrue(vc.hostnameField.isEnabled)
        XCTAssertTrue(vc.requestKeyButton.isEnabled)
        XCTAssertFalse(vc.saveButton.isEnabled)

        RunLoop.main.run(until: Date().addingTimeInterval(2.3))
        XCTAssertNil(vc.presentedViewController, "Declined request must not open Safari after 2s")
        XCTAssertFalse(vc.navigatedToOctoPrintWeb)

        // 2. Fast decline followed by a same-address retry must ignore the declined request's stale 2s timer
        // and only open Safari when the retry's own timer fires.
        vc.requestAppKeyPressed(vc.requestKeyButton!)
        let decline2Deadline = Date().addingTimeInterval(3.0)
        while vc.requestStatusLabel.text != declinedMessage && Date() < decline2Deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        XCTAssertEqual(vc.requestStatusLabel.text, declinedMessage)

        // Wait 1.0s so Request 2's stale timer lands at +1.0s while Request 3's timer lands at +2.0s.
        RunLoop.main.run(until: Date().addingTimeInterval(1.0))
        vc.requestAppKeyPressed(vc.requestKeyButton!)

        // 1.3s after starting Request 3: Request 2's 2s timer has already fired, Request 3's has not.
        RunLoop.main.run(until: Date().addingTimeInterval(1.3))
        XCTAssertNil(vc.presentedViewController, "Stale timer from declined request must not open Safari during same-address retry")
        XCTAssertFalse(vc.navigatedToOctoPrintWeb)

        // Now wait for Request 3's own 2s timer to present Safari.
        let safariVC = waitForPresentation(on: vc, timeout: 2.0)
        XCTAssertTrue(safariVC is SFSafariViewController)
        XCTAssertTrue(vc.navigatedToOctoPrintWeb)
        dismissPresented(on: vc)

        // Approve Request 3 and verify Save persists the retry key against the same address.
        let retryKey = "retry-approved-key-456"
        server.setMode(.approve(retryKey), forDecision: 3)
        let approvalDeadline = Date().addingTimeInterval(3.0)
        while vc.appKey == nil && Date() < approvalDeadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        XCTAssertEqual(vc.appKey, retryKey)
        XCTAssertTrue(vc.saveButton.isEnabled)

        vc.saveChanges(vc.saveButton!)
        waitUntil { host.unwindCount == 1 }
        XCTAssertEqual(host.unwindCount, 1)
        let savedID = try freshPrinterID(named: "Retry Printer")
        let savedPrinter = try XCTUnwrap(persistentContainer.viewContext.existingObject(with: savedID) as? Printer)
        XCTAssertEqual(savedPrinter.hostname, printerURL)
        XCTAssertEqual(savedPrinter.apiKey, retryKey)
    }

    private func waitUntil(_ condition: @escaping () -> Bool) {
        waitForCondition(condition)
    }
}
