import Foundation

public struct SSEEvent: Sendable, Equatable {
    public let id: String?
    public let event: String
    public let data: String
    public let retry: Duration?

    public init(
        id: String? = nil,
        event: String = "message",
        data: String,
        retry: Duration? = nil
    ) {
        self.id = id
        self.event = event
        self.data = data
        self.retry = retry
    }

    public var isTerminal: Bool {
        event == "done"
    }
}

public enum SSEError: LocalizedError, Sendable, Equatable {
    case invalidResponse
    case unacceptableStatusCode(Int)

    public var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return "The SSE endpoint did not return an HTTP response."
        case .unacceptableStatusCode(let statusCode):
            return "The SSE endpoint returned status code \(statusCode)."
        }
    }
}

