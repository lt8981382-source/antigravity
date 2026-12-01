import Foundation

/// One Server-Sent Event frame.
public struct SSEEvent: Equatable, Sendable {
    public var event: String?
    public var data: String

    public init(event: String? = nil, data: String) {
        self.event = event
        self.data = data
    }
}

/// Incremental SSE decoder. Feed it chunks of text; it returns complete frames.
/// Handles LF and CRLF separators, comments (`:`), multi-line `data:` fields,
/// and frames split across network chunks.
public struct SSEParser: Sendable {
    private var buffer = ""

    public init() {}

    public mutating func feed(_ chunk: String) -> [SSEEvent] {
        buffer += chunk.replacingOccurrences(of: "\r\n", with: "\n")
        var events: [SSEEvent] = []
        while let separator = buffer.range(of: "\n\n") {
            let block = String(buffer[buffer.startIndex..<separator.lowerBound])
            buffer = String(buffer[separator.upperBound...])
            if let event = Self.parse(block: block) {
                events.append(event)
            }
        }
        return events
    }

    /// Returns true if the parser still holds an unterminated frame.
    public var hasPendingData: Bool { !buffer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    public static func parse(block: String) -> SSEEvent? {
        var event: String?
        var dataLines: [String] = []
        for rawLine in block.split(separator: "\n", omittingEmptySubsequences: false) {
            var line = String(rawLine)
            if line.hasSuffix("\r") { line.removeLast() }
            if line.isEmpty || line.hasPrefix(":") { continue }
            if line.hasPrefix("event:") {
                event = String(line.dropFirst("event:".count)).trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("data:") {
                var value = String(line.dropFirst("data:".count))
                if value.hasPrefix(" ") { value.removeFirst() }
                dataLines.append(value)
            }
        }
        if event == nil && dataLines.isEmpty { return nil }
        return SSEEvent(event: event, data: dataLines.joined(separator: "\n"))
    }

    private static func firstSeparator(in text: String) -> Range<String.Index>? {
        let crlf = text.range(of: "\r\n\r\n")
        let lf = text.range(of: "\n\n")
        switch (crlf, lf) {
        case (let a?, let b?):
            return a.lowerBound < b.lowerBound ? a : b
        case (let a?, nil):
            return a
        case (nil, let b?):
            return b
        case (nil, nil):
            return nil
        }
    }
}

/// SSE helpers shared by the gateway and direct-provider clients.
public enum SSE {
    /// Extracts only the `data:` payload from a parsed frame.
    public static func jsonData(from event: SSEEvent) -> Data? {
        event.data.data(using: .utf8)
    }
}
