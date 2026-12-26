import Foundation

/// An HTTP/1.1 request read off a socket, enough for the servers of the app: the method, the path, the
/// headers (names in lowercase) and the body, which `Content-Length` says the size of.
public struct HTTPRequest: Equatable {
    public let method: String
    public let path: String
    public let headers: [String: String]
    public let body: Data

    public init(method: String, path: String, headers: [String: String], body: Data = Data()) {
        self.method = method
        self.path = path
        self.headers = headers
        self.body = body
    }

    /// Requests larger than this are refused. A presentation is sent whole (up to 3 MB of page,
    /// escaped in the JSON), like the 8 MB of the Compose server.
    static let maxSize = 8 * 1024 * 1024

    public enum Parse: Equatable {
        /// More bytes are needed.
        case incomplete
        case request(HTTPRequest)
        case invalid
    }

    public static func parse(_ data: Data) -> Parse {
        let separator = Data("\r\n\r\n".utf8)
        guard let headEnd = data.range(of: separator) else {
            return data.count > maxSize ? .invalid : .incomplete
        }
        guard let head = String(data: data[data.startIndex..<headEnd.lowerBound], encoding: .utf8) else {
            return .invalid
        }

        var lines = head.components(separatedBy: "\r\n")
        let requestLine = lines.removeFirst().split(separator: " ")
        guard requestLine.count >= 2 else { return .invalid }

        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            headers[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }

        let length = headers["content-length"].flatMap(Int.init) ?? 0
        guard length >= 0, length <= maxSize else { return .invalid }
        let bodyStart = headEnd.upperBound
        guard data.distance(from: bodyStart, to: data.endIndex) >= length else { return .incomplete }

        let path = String(requestLine[1]).split(separator: "?", maxSplits: 1).first.map(String.init) ?? ""
        return .request(HTTPRequest(
            method: String(requestLine[0]).uppercased(),
            path: path,
            headers: headers,
            body: data[bodyStart..<data.index(bodyStart, offsetBy: length)]
        ))
    }
}

/// The bytes of an HTTP/1.1 answer that closes the connection.
public func httpResponse(status: Int, body: Data? = nil, contentType: String = "application/json", headers: [String: String] = [:]) -> Data {
    let reason = switch status {
    case 200: "OK"
    case 202: "Accepted"
    case 400: "Bad Request"
    case 401: "Unauthorized"
    case 403: "Forbidden"
    case 404: "Not Found"
    case 405: "Method Not Allowed"
    case 503: "Service Unavailable"
    default: "Error"
    }
    var head = "HTTP/1.1 \(status) \(reason)\r\nConnection: close\r\nContent-Length: \(body?.count ?? 0)\r\n"
    if body != nil { head += "Content-Type: \(contentType)\r\n" }
    for (name, value) in headers.sorted(by: { $0.key < $1.key }) { head += "\(name): \(value)\r\n" }
    head += "\r\n"
    return Data(head.utf8) + (body ?? Data())
}
