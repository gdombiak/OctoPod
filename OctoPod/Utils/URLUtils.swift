import Foundation

class URLUtils {
    static func parseHeaders(headers: String?) -> [String:String]? {
        if let headers = headers, !headers.isEmpty {
            var parsedHeaders: [String:String] = [:]
            let headerPairs = headers.components(separatedBy: ",")
            for headerPair in headerPairs {
                let sanitizedHeaderPair = headerPair.trimmingCharacters(in: .whitespacesAndNewlines)
                let headerParts = sanitizedHeaderPair.contains(":") ? sanitizedHeaderPair.components(separatedBy: ":") : sanitizedHeaderPair.components(separatedBy: "=")
                if headerParts.count > 1 {
                    let headerKey = headerParts[0].trimmingCharacters(in: .whitespacesAndNewlines)
                    let headerValue = headerParts[1].trimmingCharacters(in: .whitespacesAndNewlines)
                    parsedHeaders[headerKey] = headerValue
                }
            }
            return parsedHeaders
        }
        return nil
    }

    /// Trims surrounding whitespace/newlines, prepends `http://` for bare hostnames,
    /// and removes trailing path slashes while leaving scheme separators intact.
    static func normalizePrinterHostname(_ input: String) -> String {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return ""
        }
        let lowercased = trimmed.lowercased()
        let withScheme: String
        if trimmed.contains("://") || lowercased.hasPrefix("http:") || lowercased.hasPrefix("https:") {
            withScheme = trimmed
        } else {
            withScheme = "http://" + trimmed
        }
        return stripTrailingSlashes(from: withScheme)
    }

    static func stripTrailingSlashes(from urlString: String) -> String {
        guard !urlString.contains("?"), !urlString.contains("#") else {
            return urlString
        }
        var result = urlString
        while result.hasSuffix("/") {
            let lowercased = result.lowercased()
            if lowercased == "http://" || lowercased == "https://" || result.hasSuffix("://") {
                break
            }
            result.removeLast()
        }
        return result
    }

    /// Parses and validates an absolute HTTP(S) base URL with a non-empty host,
    /// preserving port and reverse-proxy base path while rejecting queries and fragments.
    static func httpBaseURL(from input: String) -> URL? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host,
              !host.isEmpty,
              components.query == nil,
              components.fragment == nil else {
            return nil
        }
        let lowerHost = host.lowercased()
        if (lowerHost == "http" || lowerHost == "https") && components.path.hasPrefix("//") {
            return nil
        }
        if components.rangeOfPort != nil {
            guard let port = components.port, (1...65535).contains(port) else {
                return nil
            }
        }
        guard let url = components.url,
              let urlScheme = url.scheme?.lowercased(),
              urlScheme == "http" || urlScheme == "https",
              let urlHost = url.host,
              !urlHost.isEmpty else {
            return nil
        }
        return url
    }

    /// Builds the OctoPrint SockJS WebSocket endpoint URL from a saved printer address,
    /// preserving valid ports and reverse-proxy base paths.
    static func webSocketURL(from input: String) -> URL? {
        guard let baseURL = httpBaseURL(from: input),
              var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            return nil
        }
        var basePath = components.percentEncodedPath
        while basePath.hasSuffix("/") {
            basePath.removeLast()
        }
        components.percentEncodedPath = basePath + "/sockjs/websocket"
        return components.url
    }
}
