import Foundation

public struct SSEParser: Sendable {
    private var eventID: String?
    private var eventName = "message"
    private var dataLines: [String] = []
    private var retry: Duration?

    public init() {}

    public mutating func push(eventBlock: String) -> SSEEvent? {
        let normalized = eventBlock
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        for line in normalized.split(separator: "\n", omittingEmptySubsequences: false) {
            _ = push(line: String(line))
        }

        return flush()
    }

    public mutating func push(line: String) -> SSEEvent? {
        if line.isEmpty {
            return flush()
        }

        if line.hasPrefix(":") {
            return nil
        }

        let field: Substring
        let value: Substring

        if let separator = line.firstIndex(of: ":") {
            field = line[..<separator]
            let rawValue = line[line.index(after: separator)...]
            value = rawValue.first == " " ? rawValue.dropFirst() : rawValue[rawValue.startIndex...]
        } else {
            field = line[...]
            value = ""
        }

        switch field {
        case "event":
            if !value.isEmpty {
                eventName = String(value)
            }
        case "data":
            dataLines.append(String(value))
        case "id":
            if !value.contains("\0") {
                eventID = String(value)
            }
        case "retry":
            if let milliseconds = Int64(value) {
                retry = .milliseconds(milliseconds)
            }
        default:
            break
        }

        return nil
    }

    public mutating func finish() -> SSEEvent? {
        flush()
    }

    private mutating func flush() -> SSEEvent? {
        guard !dataLines.isEmpty || eventID != nil || retry != nil || eventName != "message" else {
            reset()
            return nil
        }

        let event = SSEEvent(
            id: eventID,
            event: eventName,
            data: dataLines.joined(separator: "\n"),
            retry: retry
        )
        reset()
        return event
    }

    private mutating func reset() {
        eventID = nil
        eventName = "message"
        dataLines = []
        retry = nil
    }
}
