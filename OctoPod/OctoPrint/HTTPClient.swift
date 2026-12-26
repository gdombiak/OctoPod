import Foundation
import UIKit   // Used for network indicator in the UI

// Basic HTTP Client that offers support for basic HTTP verbs.
// Authentication (user/password) is supported in case a reverse proxy
// is configured properly in front of the OctoPrint server.
// Requests will include the 'X-Api-Key' header that will be processed by
// the OctoPrint server.
class HTTPClient: NSObject, URLSessionTaskDelegate {
    var serverURL: String!
    var apiKey: String!
    var username: String?
    var password: String?
    var headers: [String:String]?
    var preemptive: Bool! // Use HTTP Basic preemptive authentication or wait for WWW-Authenticate Response Header
    
    var timeoutIntervalForRequest = 10.0
    var timeoutIntervalForResource = 16.0
    var waitsForConnectivity = true

    var preRequest: (() -> Void)?
    var postRequest: (() -> Void)?

    init(serverURL: String, apiKey: String, username: String?, password: String?, headers: String?, preemptive: Bool = false) {
        super.init()
        let trimmed = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        self.serverURL = URLUtils.stripTrailingSlashes(from: trimmed) // Fix in case stored printer has invalid URL due to a bug that is now fixed
        self.apiKey = apiKey
        self.username = username
        self.password = password
        self.headers = URLUtils.parseHeaders(headers: headers)
        self.preemptive = preemptive
    }
    
    // MARK: HTTP operations (GET/POST/PUT/DELETE)

    func get(_ service: String, callback: @escaping (NSObject?, Error?, HTTPURLResponse) -> Void) {
        getData(service) { (data: Data?, error: Error?, response: HTTPURLResponse) in
            if let data = data {
                // Parse string into JSON object
                let result = String(data: data, encoding: String.Encoding.utf8)!
                do {
                    let json = try JSONSerialization.jsonObject(with: result.data(using: String.Encoding.utf8)!, options: [.mutableLeaves, .mutableContainers]) as? NSObject
                    callback(json, nil, response)
                }
                catch let err as NSError {
                    callback(nil, err, response)
                }
            } else {
                callback(nil, error, response)
            }
        }
    }

    func getData(_ service: String, callback: @escaping (Data?, Error?, HTTPURLResponse) -> Void) {
        getData(from: buildURL(service), delegate: self, callback: callback)
    }

    func getData(fromPrinterReference reference: String, callback: @escaping (Data?, Error?, HTTPURLResponse) -> Void) {
        getData(from: printerReferenceURL(reference), delegate: PrinterReferenceTaskDelegate(client: self), callback: callback)
    }

    func getData(fromPrinterPath path: String, callback: @escaping (Data?, Error?, HTTPURLResponse) -> Void) {
        let url = buildURL(path).flatMap { isPrinterReference($0) ? $0 : nil }
        getData(from: url, delegate: PrinterReferenceTaskDelegate(client: self), callback: callback)
    }

    private func getData(from url: URL?, delegate: URLSessionTaskDelegate, callback: @escaping (Data?, Error?, HTTPURLResponse) -> Void) {
        if let url {
            // Get session with the provided configuration
            let session = Foundation.URLSession(configuration: getConfiguration(), delegate: delegate, delegateQueue: nil)

            // Create background task that will perform the HTTP request
            var request = URLRequest(url: url)
            // Add API Key header
            addApiKey(&request)
            let task = session.dataTask(with: request, completionHandler: { (data: Data?, response: URLResponse?, error: Error?) -> Void in
                self.postRequest?()
                if let httpRes = response as? HTTPURLResponse {
                    if error != nil {
                        callback(nil, error, httpRes)
                    } else {
                        if httpRes.statusCode == 200 {
                            callback( data!, nil, httpRes)
                        } else {
                            callback(nil, nil, httpRes)
                        }
                    }
                } else {
                    callback(nil, error, HTTPURLResponse(url: url, statusCode: (error! as NSError).code, httpVersion: nil, headerFields: nil)!)
                }
            })
            self.preRequest?()
            task.resume()
            session.finishTasksAndInvalidate()
        } else {
            let failure = invalidURLFailure(method: "GET")
            callback(nil, failure.error, failure.response)
        }
    }
    
    func download(_ service: String, progress: @escaping (Int64, Int64) -> Void, completion: @escaping (Data?, Error?) -> Void) {
        if let url: URL = buildURL(service) {
            // Get session with the provided configuration
            let delegate = WrappedDownloadTaskDelegate(httpClient: self, progress: progress, completion: completion)
            let configuration = getConfiguration()
            // Increate timeouts
            configuration.timeoutIntervalForResource = 90
            let session = Foundation.URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
            
            // Create background task that will perform the HTTP request
            var request = URLRequest(url: url)
            // Add API Key header
            addApiKey(&request)
            let task = session.downloadTask(with: request)
            self.preRequest?()
            task.resume()
            session.finishTasksAndInvalidate()
        } else {
            let failure = invalidURLFailure(method: "GET")
            completion(nil, failure.error)
        }
    }
    
    func delete(_ service: String, callback: @escaping (Bool, Error?, HTTPURLResponse) -> Void) {
        if let url: URL = buildURL(service) {
            // Get session with the provided configuration
            let session = Foundation.URLSession(configuration: getConfiguration(), delegate: self, delegateQueue: nil)
            
            // Create background task that will perform the HTTP request
            var request = URLRequest(url: url)
            request.httpMethod = "DELETE"
            // Add API Key header
            addApiKey(&request)
            let task = session.dataTask(with: request, completionHandler: { (data: Data?, response: URLResponse?, error: Error?) -> Void in
                self.postRequest?()
                if let httpRes = response as? HTTPURLResponse {
                    callback(httpRes.statusCode == 204, error, httpRes)
                } else {
                    callback(false, error, HTTPURLResponse(url: url, statusCode: (error! as NSError).code, httpVersion: nil, headerFields: nil)!)
                }
            })
            self.preRequest?()
            task.resume()
            session.finishTasksAndInvalidate()
        } else {
            let failure = invalidURLFailure(method: "DELETE")
            callback(false, failure.error, failure.response)
        }
    }

    func post(_ service: String, callback: @escaping (Bool, Error?, HTTPURLResponse) -> Void) {
        if let url: URL = buildURL(service) {
            // Get session with the provided configuration
            let session = Foundation.URLSession(configuration: getConfiguration(), delegate: self, delegateQueue: nil)
            
            // Create background task that will perform the HTTP request
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            // Add API Key header
            addApiKey(&request)
            let task = session.dataTask(with: request, completionHandler: { (data: Data?, response: URLResponse?, error: Error?) -> Void in
                self.postRequest?()
                if let httpRes = response as? HTTPURLResponse {
                    callback(httpRes.statusCode == 204, error, httpRes)
                } else {
                    callback(false, error, HTTPURLResponse(url: url, statusCode: (error! as NSError).code, httpVersion: nil, headerFields: nil)!)
                }
            })
            self.preRequest?()
            task.resume()
            session.finishTasksAndInvalidate()
        } else {
            let failure = invalidURLFailure(method: "POST")
            callback(false, failure.error, failure.response)
        }
    }
    
    func post(_ service: String, json: NSObject, expected: Int, callback: @escaping (NSObject?, Error?, HTTPURLResponse) -> Void) {
        if let url: URL = buildURL(service) {
            requestWithBody(url, verb: "POST", expected: expected, json: json, callback: callback)
        } else {
            let failure = invalidURLFailure(method: "POST")
            callback(nil, failure.error, failure.response)
        }
    }
    
    func patch(_ service: String, json: NSObject, expected: Int, callback: @escaping (NSObject?, Error?, HTTPURLResponse) -> Void) {
        if let url: URL = buildURL(service) {
            requestWithBody(url, verb: "PATCH", expected: expected, json: json, callback: callback)
        } else {
            let failure = invalidURLFailure(method: "PATCH")
            callback(nil, failure.error, failure.response)
        }
    }
    
    func put(_ service: String, json: NSObject, expected: Int, callback: @escaping (NSObject?, Error?, HTTPURLResponse) -> Void) {
        if let url: URL = buildURL(service) {
            requestWithBody(url, verb: "PUT", expected: expected, json: json, callback: callback)
        } else {
            let failure = invalidURLFailure(method: "PUT")
            callback(nil, failure.error, failure.response)
        }
    }
    
    func upload(_ service: String, parameters: [String: String]?, filename: String, fileContent: Data, expected: Int, callback: @escaping (Bool, Error?, HTTPURLResponse) -> Void) {
        if let url: URL = buildURL(service) {
            // Get session with the provided configuration
            let session = Foundation.URLSession(configuration: getConfiguration(), delegate: self, delegateQueue: nil)
            
            // Create background task that will perform the HTTP request
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            // Set multipart boundary
            let boundary = "Boundary-\(UUID().uuidString)"
            request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
            // Add API Key header
            addApiKey(&request)
            // Create multipart that includes file
            request.httpBody = createMultiPartBody(parameters: parameters, boundary: boundary, data: fileContent, mimeType: "application/octet-stream", filename: filename)
            // Send request
            let task = session.dataTask(with: request, completionHandler: { (data: Data?, response: URLResponse?, error: Error?) -> Void in
                self.postRequest?()
                if let httpRes = response as? HTTPURLResponse {
                    callback(httpRes.statusCode == 201, error, httpRes)
                } else {
                    callback(false, error, HTTPURLResponse(url: url, statusCode: (error! as NSError).code, httpVersion: nil, headerFields: nil)!)
                }
            })
            self.preRequest?()
            task.resume()
            session.finishTasksAndInvalidate()
        } else {
            let failure = invalidURLFailure(method: "POST")
            callback(false, failure.error, failure.response)
        }
    }
    
    /// GET that returns parsed JSON for any HTTP status.
    /// A non-JSON or empty body is a nil result with no error, so a status such as 405 is distinct from a transport failure.
    func get(_ service: String, redirects: HTTPRedirectPolicy, callback: @escaping (NSObject?, Error?, HTTPURLResponse) -> Void) {
        perform(service, method: "GET", json: nil, redirects: redirects, callback: callback)
    }

    /// POST that returns parsed JSON for any HTTP status.
    /// A non-JSON or empty body is a nil result with no error.
    func post(_ service: String, json: NSObject, redirects: HTTPRedirectPolicy, callback: @escaping (NSObject?, Error?, HTTPURLResponse) -> Void) {
        perform(service, method: "POST", json: json, redirects: redirects, callback: callback)
    }

    private func perform(_ service: String, method: String, json: NSObject?, redirects: HTTPRedirectPolicy, callback: @escaping (NSObject?, Error?, HTTPURLResponse) -> Void) {
        guard let url = buildURL(service) else {
            let failure = invalidURLFailure(method: method)
            callback(nil, failure.error, failure.response)
            return
        }

        let redirectDelegate: HTTPRedirectTaskDelegate?
        let sessionDelegate: URLSessionTaskDelegate
        if redirects == .refuseMethodChange {
            let delegate = HTTPRedirectTaskDelegate(httpClient: self)
            redirectDelegate = delegate
            sessionDelegate = delegate
        } else {
            redirectDelegate = nil
            sessionDelegate = self
        }
        let session = Foundation.URLSession(configuration: getConfiguration(), delegate: sessionDelegate, delegateQueue: nil)
        var request = URLRequest(url: url)
        request.httpMethod = method
        addApiKey(&request)
        if let json = json {
            do {
                request.httpBody = try JSONSerialization.data(withJSONObject: json, options: [])
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.setValue("application/json", forHTTPHeaderField: "Accept")
            } catch {
                callback(nil, error, HTTPURLResponse(url: url, statusCode: 400, httpVersion: nil, headerFields: nil)!)
                return
            }
        }

        let task = session.dataTask(with: request, completionHandler: { (data: Data?, response: URLResponse?, error: Error?) -> Void in
            self.postRequest?()
            guard let httpRes = response as? HTTPURLResponse else {
                callback(nil, error, HTTPURLResponse(url: url, statusCode: (error! as NSError).code, httpVersion: nil, headerFields: nil)!)
                return
            }
            if redirectDelegate?.refusedMethodChangingRedirect == true {
                callback(nil, HTTPClientError.methodChangingRedirect, httpRes)
                return
            }
            if let error = error {
                callback(nil, error, httpRes)
                return
            }
            callback(HTTPClient.jsonObject(from: data), nil, httpRes)
        })
        self.preRequest?()
        task.resume()
        session.finishTasksAndInvalidate()
    }

    private static func jsonObject(from data: Data?) -> NSObject? {
        guard let data = data, !data.isEmpty else { return nil }
        return try? JSONSerialization.jsonObject(with: data, options: [.mutableLeaves, .mutableContainers]) as? NSObject
    }

    // MARK: Private functions

    private func invalidURLFailure(method: String) -> (error: NSError, response: HTTPURLResponse) {
        NSLog("\(method) ignored. Invalid URL.")
        return (
            NSError(domain: "", code: 400, userInfo: nil),
            HTTPURLResponse(url: URL(string: "/")!, statusCode: 400, httpVersion: nil, headerFields: nil)!
        )
    }
    
    fileprivate func requestWithBody(_ url: URL, verb: String, expected: Int, json: NSObject?, callback: @escaping (NSObject?, Error?, HTTPURLResponse) -> Void) {
        
        // Get session with the provided configuration
        let session = Foundation.URLSession(configuration: getConfiguration(), delegate: self, delegateQueue: nil)
        
        var request = URLRequest(url: url)
        // Add API Key header
        addApiKey(&request)
        request.httpMethod = verb
        var err: NSError?
        do {
            if let data = json {
                let postBody = try JSONSerialization.data(withJSONObject: data, options:JSONSerialization.WritingOptions(rawValue: 0))
                request.httpBody = postBody
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.setValue("application/json", forHTTPHeaderField: "Accept")
            }
            
            // Create background task that will perform the HTTP request
            let task = session.dataTask(with: request, completionHandler: { (data: Data?, response: URLResponse?, error: Error?) -> Void in
                self.postRequest?()
                if let httpRes = response as? HTTPURLResponse {
                    if error != nil {
                        callback(nil, error, httpRes)
                    } else {
                        if httpRes.statusCode == expected {
                            if expected == 204 {
                                // No content so nothing to parse
                                callback(nil, nil, httpRes)
                                return
                            }
                            // Parse string into JSON object
                            let result = String(data: data!, encoding: String.Encoding.utf8)!
                            do {
                                let json = try JSONSerialization.jsonObject(with: result.data(using: String.Encoding.utf8)!, options: [.mutableLeaves, .mutableContainers]) as? NSObject
                                callback(json, nil, httpRes)
                            } catch let err as NSError {
                                callback(nil, err, httpRes)
                            }
                            
                        } else {
                            callback(nil, nil, httpRes)
                        }
                    }
                } else {
                    callback(nil, error, HTTPURLResponse(url: url, statusCode: (error! as NSError).code, httpVersion: nil, headerFields: nil)!)
                }
            }) 
            self.preRequest?()
            task.resume()
            session.finishTasksAndInvalidate()
        } catch let error as NSError {
            err = error
            // Fail to convert NSObject into JSON
            callback(nil, err, HTTPURLResponse(url: url, statusCode: 400, httpVersion: nil, headerFields: nil)!)
        }
    }

    fileprivate func createMultiPartBody(parameters: [String: String]?,
                                boundary: String,
                                data: Data,
                                mimeType: String,
                                filename: String) -> Data {
        var body = Data()
        
        let boundaryPrefix = "--\(boundary)\r\n"
        
        if let params = parameters {
            for (key, value) in params {
                body.append(Data(boundaryPrefix.utf8))
                body.append(Data("Content-Disposition: form-data; name=\"\(key)\"\r\n\r\n".utf8))
                body.append(Data("\(value)\r\n".utf8))
            }
        }
        
        body.append(Data(boundaryPrefix.utf8))
        body.append(Data("Content-Disposition: form-data; name=\"file\"; filename=\"\(filename)\"\r\n".utf8))
        body.append(Data("Content-Type: \(mimeType)\r\n\r\n".utf8))
        body.append(data)
        body.append(Data("\r\n".utf8))
        body.append(Data("--".appending(boundary.appending("--")).utf8))
        
        return body
    }
    
    class func authBasicHeader(username: String, password: String) -> String {
        let userPasswordString = username + ":" + password
        let userPasswordData = userPasswordString.data(using: String.Encoding.utf8)
        let base64EncodedCredential = userPasswordData!.base64EncodedString(options: [])
        return "Basic \(base64EncodedCredential)"
    }
    
    fileprivate func getConfiguration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.default
        if let username = username, let password = password, preemptive {
            config.httpAdditionalHeaders = ["Authorization" : HTTPClient.authBasicHeader(username: username, password: password)]
        }
        if let headers = headers {
            if config.httpAdditionalHeaders == nil {
                config.httpAdditionalHeaders = headers
            } else {
                config.httpAdditionalHeaders = config.httpAdditionalHeaders?.merging(headers, uniquingKeysWith: { (first, _) in first })
            }
        }
        // Timeout to start transmitting
        config.timeoutIntervalForRequest = timeoutIntervalForRequest
        // Timeout to receive data
        config.timeoutIntervalForResource = timeoutIntervalForResource
        // iOS 14 might prompt user to allow connectivity to local network so we need to wait
        config.waitsForConnectivity = waitsForConnectivity
        return config
    }
    
    fileprivate func addApiKey(_ request: inout URLRequest) {
        if !apiKey.isEmpty {
            request.addValue(apiKey, forHTTPHeaderField: "X-Api-Key")
        }
    }
    
    func buildURL(_ service: String) -> URL? {
        guard let serverURL, URLUtils.httpBaseURL(from: serverURL) != nil else {
            return nil
        }
        var serviceToAnalyze = service
        let urlFragment: String
        // No need to encode serverURL
        if service.starts(with: serverURL) {
            serviceToAnalyze = String(service.dropFirst(serverURL.count))
        }
        // Split into path and query params
        let parts = serviceToAnalyze.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: true).map(String.init)
        // Escape path and query params
        let path = parts[0].addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? parts[0]
        if parts.count > 1 {
            // We have query params
            let queryString = parts[1].addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? parts[1]
            urlFragment = "\(path)?\(queryString)"
        } else {
            urlFragment = path
        }
        return URL(string: serverURL + urlFragment)
    }

    /// File references are already URL-encoded. Keep escaped filename characters and the query intact.
    func printerReferenceURL(_ reference: String) -> URL? {
        guard !reference.isEmpty, let serverURL, URLUtils.httpBaseURL(from: serverURL) != nil,
              let base = URL(string: serverURL + "/"),
              let url = URL(string: reference, relativeTo: base)?.absoluteURL,
              isPrinterReference(url) else { return nil }
        return url
    }

    fileprivate func isPrinterReference(_ url: URL) -> Bool {
        guard let serverURL, let base = URLUtils.httpBaseURL(from: serverURL),
              let scheme = base.scheme?.lowercased(),
              url.scheme?.lowercased() == scheme,
              url.host?.lowercased() == base.host?.lowercased(),
              url.user == nil, url.password == nil, url.fragment == nil else { return false }
        let defaultPort = scheme == "https" ? 443 : 80
        return (url.port ?? defaultPort) == (base.port ?? defaultPort)
    }

    // MARK: URLSessionDelegate

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge, completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        
        if challenge.previousFailureCount > 0 {
            NSLog("Alert Please check the credential")
            completionHandler(Foundation.URLSession.AuthChallengeDisposition.cancelAuthenticationChallenge, nil)
        } else {
            let credential = URLCredential(user: self.username ?? "", password: self.password ?? "", persistence: .forSession)
            completionHandler(Foundation.URLSession.AuthChallengeDisposition.useCredential, credential)
        }
    }
}

enum HTTPRedirectPolicy {
    /// URLSession's default. A 301, 302, or 303 on POST becomes a GET and drops the body.
    case follow
    /// Follow a redirect that keeps the HTTP method. Refuse one that would change it.
    case refuseMethodChange
}

enum HTTPClientError: Error, Equatable, LocalizedError {
    case methodChangingRedirect

    var errorDescription: String? {
        switch self {
        case .methodChangingRedirect:
            return NSLocalizedString("The request was redirected to a different HTTP method, so its outcome is unknown.", comment: "A redirect would have changed the HTTP method")
        }
    }
}

/// Used only by requests that pass `HTTPRedirectPolicy.refuseMethodChange`. Other requests keep URLSession's default redirects.
private final class HTTPRedirectTaskDelegate: NSObject, URLSessionTaskDelegate {
    private let httpClient: HTTPClient
    private let lock = NSLock()
    private var refused = false

    var refusedMethodChangingRedirect: Bool {
        lock.lock()
        defer { lock.unlock() }
        return refused
    }

    init(httpClient: HTTPClient) {
        self.httpClient = httpClient
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        let originalMethod = task.originalRequest?.httpMethod ?? "GET"
        let redirectedMethod = request.httpMethod ?? "GET"
        if originalMethod != redirectedMethod {
            lock.lock()
            refused = true
            lock.unlock()
            NSLog("Refusing HTTP redirect from \(originalMethod) to \(redirectedMethod).")
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge, completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        httpClient.urlSession(session, task: task, didReceive: challenge, completionHandler: completionHandler)
    }
}

private final class PrinterReferenceTaskDelegate: NSObject, URLSessionTaskDelegate {
    private let client: HTTPClient

    init(client: HTTPClient) {
        self.client = client
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        // These GETs carry the printer's API key and any configured HTTP credentials.
        if let url = request.url, client.isPrinterReference(url) {
            completionHandler(request)
        } else {
            completionHandler(nil)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        client.urlSession(session, task: task, didReceive: challenge, completionHandler: completionHandler)
    }
}

final class WrappedDownloadTaskDelegate: NSObject, URLSessionDownloadDelegate {
    
    private let progress: (Int64, Int64) -> Void
    private let completion: (Data?, Error?) -> Void
    private let httpClient: HTTPClient
    private var downloadedFile: Result<Data, Error>?
    
    init(httpClient: HTTPClient, progress: @escaping (Int64, Int64) -> Void, completion: @escaping (Data?, Error?) -> Void) {
        self.progress = progress
        self.completion = completion
        self.httpClient = httpClient
    }
    
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        if let response = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(response.statusCode) {
            downloadedFile = .failure(URLError(.badServerResponse))
        } else {
            downloadedFile = Result { try Data(contentsOf: location) }
        }
    }
    
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            completion(nil, error)
        } else {
            switch downloadedFile {
            case .success(let data): completion(data, nil)
            case .failure(let error): completion(nil, error)
            case nil: completion(nil, URLError(.cannotDecodeContentData))
            }
        }
    }
    
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        progress(totalBytesWritten, totalBytesExpectedToWrite)
    }
    
    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge, completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        httpClient.urlSession(session, task: task, didReceive: challenge, completionHandler: completionHandler)
    }
}
