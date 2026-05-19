import Testing
@testable import AsyncRequestKitSSE
import Foundation

struct AsyncRequestKitSSETests {
    @Test("SSEParser assembles multiline events")
    func parserAssemblesMultilineEvents() {
        var parser = SSEParser()

        #expect(parser.push(line: ": keep-alive") == nil)
        #expect(parser.push(line: "id: evt-1") == nil)
        #expect(parser.push(line: "event: token") == nil)
        #expect(parser.push(line: "retry: 250") == nil)
        #expect(parser.push(line: "data: Hello") == nil)

        let event = parser.push(line: "data: world")
        #expect(event == nil)

        let flushed = parser.push(line: "")
        #expect(flushed == SSEEvent(
            id: "evt-1",
            event: "token",
            data: "Hello\nworld",
            retry: .milliseconds(250)
        ))
    }

    @Test("SSEParser flushes trailing events at finish")
    func parserFlushesTrailingEventsAtFinish() {
        var parser = SSEParser()
        _ = parser.push(line: "data: tail")

        #expect(parser.finish() == SSEEvent(data: "tail"))
        #expect(parser.finish() == nil)
    }

    @Test("SSEParser parses whole event blocks with CRLF")
    func parserParsesWholeEventBlocksWithCRLF() {
        var parser = SSEParser()

        let event = parser.push(eventBlock: "id: evt-2\r\nevent: token\r\ndata: hello\r\ndata: world")

        #expect(event == SSEEvent(
            id: "evt-2",
            event: "token",
            data: "hello\nworld"
        ))
    }

    @Test("SSEClient resolves URLs with shared query items")
    func clientResolvesURLsWithQueryItems() throws {
        let client = SSEClient(
            context: SSERequestContext(
                baseURL: URL(string: "https://example.com/api")!,
                headers: ["Authorization": "Bearer token"],
                queryItems: [URLQueryItem(name: "locale", value: "en-US")]
            )
        )

        let request = try client.request(
            path: "/chat/stream",
            method: "POST",
            headers: ["Accept": "text/event-stream"]
        )

        #expect(request.url?.absoluteString == "https://example.com/api/chat/stream?locale=en-US")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer token")
        #expect(request.value(forHTTPHeaderField: "Accept") == "text/event-stream")
    }

    @Test("SSEClient preserves relative-path query items")
    func clientPreservesRelativePathQueryItems() throws {
        let client = SSEClient(
            context: SSERequestContext(
                baseURL: URL(string: "https://example.com/api")!,
                queryItems: [URLQueryItem(name: "locale", value: "en-US")]
            )
        )

        let resolved = try client.resolveURL(path: "/chat/stream?since=123&topic=demo")

        #expect(resolved.absoluteString == "https://example.com/api/chat/stream?since=123&topic=demo&locale=en-US")
    }
}
