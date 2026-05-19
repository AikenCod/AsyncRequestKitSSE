import AsyncRequestKitSSE
import Foundation
import Observation

@available(iOS 17, macOS 14, tvOS 17, watchOS 10, *)
@MainActor
@Observable
public final class SSETextStreamSession {
    public private(set) var phase: SSEStreamPhase = .idle
    public private(set) var text = ""
    public private(set) var events: [SSEEvent] = []
    public private(set) var lastEventID: String?

    private var task: Task<Void, Never>?

    public init() {}

    public var eventsCount: Int {
        events.count
    }

    public func connect(
        client: SSEClient,
        path: String,
        method: String = "GET",
        headers: [String: String] = [:],
        body: Data? = nil,
        lastEventID: String? = nil,
        resetText: Bool = true
    ) throws {
        consume(
            try client.stream(
                path: path,
                method: method,
                headers: headers,
                body: body,
                lastEventID: lastEventID
            ),
            resetText: resetText
        )
    }

    public func consume(
        _ stream: AsyncThrowingStream<SSEEvent, Error>,
        resetText: Bool = true
    ) {
        task?.cancel()

        if resetText {
            text = ""
            events = []
            lastEventID = nil
        }

        phase = .connecting

        task = Task {
            do {
                var sawEvent = false

                for try await event in stream {
                    sawEvent = true
                    phase = .streaming
                    events.append(event)
                    lastEventID = event.id ?? lastEventID

                    if !event.data.isEmpty, !event.isTerminal {
                        text.append(event.data)
                    }
                }

                if !Task.isCancelled {
                    phase = sawEvent ? .finished : .idle
                }
            } catch is CancellationError {
                if !Task.isCancelled {
                    phase = .idle
                }
            } catch {
                if !Task.isCancelled {
                    phase = .failed(error.localizedDescription)
                }
            }
        }
    }

    public func reset() {
        task?.cancel()
        phase = .idle
        text = ""
        events = []
        lastEventID = nil
    }

    public func cancel() {
        task?.cancel()
        phase = .idle
    }
}

@available(iOS 17, macOS 14, tvOS 17, watchOS 10, *)
public enum SSEStreamPhase: Equatable {
    case idle
    case connecting
    case streaming
    case finished
    case failed(String)
}

