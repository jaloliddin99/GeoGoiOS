import Foundation

struct SipHeader {
    let name: String
    let value: String

    init(_ name: String, _ value: String) {
        self.name = name
        self.value = value
    }
}

/// One SIP message (RFC 3261), as carried by one WebSocket text frame (RFC 7118). Only what a
/// single-account phone needs: no multipart bodies, no header folding on output.
///
/// `description` deliberately leaves the content out: a message carries the Authorization header and
/// the one-time dial URI, neither of which may reach a log.
///
/// "\r\n" is ONE `Character` in Swift, so lines are only ever looked for in the UTF-8 bytes.
struct SipMessage: CustomStringConvertible {
    /// Request method, or nil for a response.
    let method: String?
    let requestUri: String?
    /// Response status, or 0 for a request.
    let status: Int
    let reason: String
    let fields: [SipHeader]
    let body: String

    private init(method: String?, requestUri: String?, status: Int, reason: String, fields: [SipHeader], body: String) {
        self.method = method
        self.requestUri = requestUri
        self.status = status
        self.reason = reason
        self.fields = fields
        self.body = body
    }

    static func request(_ method: String, _ uri: String, _ headers: [SipHeader], body: String = "") -> SipMessage {
        SipMessage(method: method, requestUri: uri, status: 0, reason: "", fields: headers, body: body)
    }

    static func response(_ status: Int, _ reason: String, _ headers: [SipHeader], body: String = "") -> SipMessage {
        SipMessage(method: nil, requestUri: nil, status: status, reason: reason, fields: headers, body: body)
    }

    var isRequest: Bool { method != nil }

    func header(_ name: String) -> String? {
        fields.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.value
    }

    func headers(_ name: String) -> [String] {
        fields.filter { $0.name.caseInsensitiveCompare(name) == .orderedSame }.map { $0.value }
    }

    var callId: String { header("Call-ID") ?? "" }
    var cseqNumber: Int { cseqParts.first.flatMap { Int($0) } ?? -1 }
    var cseqMethod: String { cseqParts.count > 1 ? cseqParts[1] : "" }
    var branch: String? { header("Via").flatMap { SipMessage.param($0, "branch") } }
    var fromTag: String? { header("From").flatMap { SipMessage.param($0, "tag") } }
    var toTag: String? { header("To").flatMap { SipMessage.param($0, "tag") } }
    var hasBody: Bool { !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private var cseqParts: [String] {
        (header("CSeq") ?? "").split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
    }

    var description: String {
        if let method { return "SIP \(method)" }
        return "SIP \(status) (\(cseqMethod))"
    }

    func encode() -> String {
        var text = ""
        if let method {
            text += "\(method) \(requestUri ?? "") SIP/2.0\r\n"
        } else {
            text += "SIP/2.0 \(status) \(reason)\r\n"
        }
        for header in fields {
            text += "\(header.name): \(header.value)\r\n"
        }
        text += "Content-Length: \(body.utf8.count)\r\n\r\n"
        return text + body
    }

    // MARK: - Parsing

    private static let compact = [
        "v": "Via", "f": "From", "t": "To", "i": "Call-ID", "m": "Contact",
        "l": "Content-Length", "c": "Content-Type", "k": "Supported", "s": "Subject"
    ]

    /// Headers where a comma separates values that mean the same as repeated headers.
    private static let listed: Set<String> = ["via", "route", "record-route", "contact"]

    /// Nil for a keep-alive (empty or CRLF only) and for anything that is not SIP.
    static func parse(_ text: String) -> SipMessage? {
        let cr = UInt8(ascii: "\r"), lf = UInt8(ascii: "\n")
        let bytes = Array(text.utf8)
        var at = 0
        while at < bytes.count, bytes[at] == cr || bytes[at] == lf { at += 1 }

        var lines: [String] = []
        var lineStart = at
        var bodyStart = bytes.count
        while at < bytes.count {
            guard bytes[at] == cr, at + 1 < bytes.count, bytes[at + 1] == lf else {
                at += 1
                continue
            }
            if at == lineStart {
                bodyStart = at + 2
                lineStart = bytes.count
                break
            }
            append(String(decoding: bytes[lineStart..<at], as: UTF8.self), to: &lines)
            at += 2
            lineStart = at
        }
        if lineStart < bytes.count {
            append(String(decoding: bytes[lineStart...], as: UTF8.self), to: &lines)
        }
        guard let firstLine = lines.first else { return nil }
        let body = String(decoding: bytes[bodyStart...], as: UTF8.self)

        var headers: [SipHeader] = []
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":"), colon != line.startIndex else { continue }
            let raw = line[..<colon].trimmingCharacters(in: .whitespaces)
            let name = compact[raw.lowercased()] ?? raw
            if name.lowercased() == "content-length" { continue }
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if listed.contains(name.lowercased()) {
                for part in splitList(value) { headers.append(SipHeader(name, part)) }
            } else {
                headers.append(SipHeader(name, value))
            }
        }

        let first = firstLine.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
        guard first.count >= 2 else { return nil }
        if first[0] == "SIP/2.0" {
            guard let status = Int(first[1]), (100...699).contains(status) else { return nil }
            return response(status, first.count > 2 ? first[2] : "", headers, body: body)
        }
        guard first.count == 3, first[2] == "SIP/2.0" else { return nil }
        return request(first[0], first[1], headers, body: body)
    }

    /// A line that starts with a space continues the header above it.
    private static func append(_ line: String, to lines: inout [String]) {
        if lines.count > 1, line.hasPrefix(" ") || line.hasPrefix("\t") {
            lines[lines.count - 1] += " " + line.trimmingCharacters(in: .whitespaces)
        } else {
            lines.append(line)
        }
    }

    /// A `;name=value` parameter outside the `<…>` part; "" for a bare flag, nil if absent.
    static func param(_ value: String, _ name: String) -> String? {
        var tail = value[...]
        if value.contains("<") {
            guard let end = value.lastIndex(of: ">") else { return nil }
            tail = value[value.index(after: end)...]
        }
        for part in tail.split(separator: ";", omittingEmptySubsequences: false).dropFirst() {
            let pair = part.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            let key = pair[0].trimmingCharacters(in: .whitespaces)
            if key.caseInsensitiveCompare(name) == .orderedSame {
                return pair.count > 1 ? pair[1].trimmingCharacters(in: .whitespaces) : ""
            }
        }
        return nil
    }

    /// The URI of a name-addr or addr-spec: what is inside `<…>`, or everything before `;`.
    static func uriOf(_ value: String) -> String {
        if let open = value.firstIndex(of: "<") {
            let rest = value[value.index(after: open)...]
            return String(rest.prefix { $0 != ">" })
        }
        return value.prefix { $0 != ";" }.trimmingCharacters(in: .whitespaces)
    }

    private static func splitList(_ value: String) -> [String] {
        var parts: [String] = []
        var part = ""
        var depth = 0
        var quoted = false
        for character in value {
            if character == "\"" {
                quoted.toggle()
            } else if !quoted {
                if character == "<" { depth += 1 }
                if character == ">" { depth -= 1 }
                if character == ",", depth == 0 {
                    parts.append(part)
                    part = ""
                    continue
                }
            }
            part.append(character)
        }
        parts.append(part)
        return parts.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}
