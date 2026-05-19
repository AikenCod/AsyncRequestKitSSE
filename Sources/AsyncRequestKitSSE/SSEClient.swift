import AsyncRequestKit
import Foundation

public struct SSERequestContext: Sendable, Equatable {
    public var baseURL: URL
    public var headers: [String: String]
    public var queryItems: [URLQueryItem]

    public init(
        baseURL: URL,
        headers: [String: String] = [:],
        queryItems: [URLQueryItem] = []
    ) {
        self.baseURL = baseURL
        self.headers = headers
        self.queryItems = queryItems
    }
}

public struct SSEClientConfiguration: Sendable {
    public var retryPolicy: RetryPolicy?
    public var timeout: Duration?
    public var validateStatusCode: Bool
    public var interceptors: [any HTTPInterceptor]
    public var interceptorRetryLimit: Int
    public var jsonDecoder: JSONDecoder
    public var jsonEncoder: JSONEncoder

    public init(
        retryPolicy: RetryPolicy? = nil,
        timeout: Duration? = nil,
        validateStatusCode: Bool = true,
        interceptors: [any HTTPInterceptor] = [],
        interceptorRetryLimit: Int = 1,
        jsonDecoder: JSONDecoder = JSONDecoder(),
        jsonEncoder: JSONEncoder = JSONEncoder()
    ) {
        self.retryPolicy = retryPolicy
        self.timeout = timeout
        self.validateStatusCode = validateStatusCode
        self.interceptors = interceptors
        self.interceptorRetryLimit = interceptorRetryLimit
        self.jsonDecoder = jsonDecoder
        self.jsonEncoder = jsonEncoder
    }
}

public struct SSEClient: Sendable {
    public let context: SSERequestContext
    public let configuration: SSEClientConfiguration
    private let transport: HTTPClient.Transport?
    private let session: URLSession

    public init(
        context: SSERequestContext,
        configuration: SSEClientConfiguration = SSEClientConfiguration(),
        transport: HTTPClient.Transport? = nil,
        session: URLSession = .shared
    ) {
        self.context = context
        self.configuration = configuration
        self.transport = transport
        self.session = session
    }

    public func httpClient(additionalHeaders: [String: String] = [:]) -> HTTPClient {
        HTTPClient(
            configuration: HTTPClientConfiguration(
                baseURL: context.baseURL,
                retryPolicy: configuration.retryPolicy,
                timeout: configuration.timeout,
                validateStatusCode: configuration.validateStatusCode,
                defaultHeaders: mergedHeaders(base: context.headers, overlay: additionalHeaders),
                interceptors: configuration.interceptors,
                interceptorRetryLimit: configuration.interceptorRetryLimit
            ),
            transport: transport
        )
    }

    public func resolveURL(path: String) throws -> URL {
        let resolved: URL

        if let url = URL(string: path), url.scheme != nil {
            resolved = url
        } else {
            guard var baseComponents = URLComponents(
                url: context.baseURL,
                resolvingAgainstBaseURL: false
            ) else {
                throw URLError(.badURL)
            }

            let pathParts = path.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
            let rawPath = String(pathParts.first ?? "")
            let rawQuery = pathParts.count > 1 ? String(pathParts[1]) : nil
            let relativeComponents = URLComponents(string: rawQuery.map { rawPath + "?\($0)" } ?? rawPath)

            let normalizedBasePath = baseComponents.percentEncodedPath
            let normalizedPath = rawPath.hasPrefix("/") ? String(rawPath.dropFirst()) : rawPath
            let basePrefix: String

            if normalizedBasePath.isEmpty || normalizedBasePath == "/" {
                basePrefix = "/"
            } else if normalizedBasePath.hasSuffix("/") {
                basePrefix = normalizedBasePath
            } else {
                basePrefix = normalizedBasePath + "/"
            }

            baseComponents.percentEncodedPath = rawPath.isEmpty ? normalizedBasePath : basePrefix + normalizedPath

            var queryItems = baseComponents.queryItems ?? []
            if let relativeQueryItems = relativeComponents?.queryItems, !relativeQueryItems.isEmpty {
                queryItems.append(contentsOf: relativeQueryItems)
            }
            baseComponents.queryItems = queryItems.isEmpty ? nil : queryItems

            guard let url = baseComponents.url else {
                throw URLError(.badURL)
            }
            resolved = url
        }

        return try appendContextQueryItems(to: resolved)
    }

    public func request(
        path: String,
        method: String = "GET",
        headers: [String: String] = [:],
        body: Data? = nil
    ) throws -> URLRequest {
        var request = URLRequest(url: try resolveURL(path: path))
        request.httpMethod = method
        request.allHTTPHeaderFields = mergedHeaders(base: context.headers, overlay: headers)
        request.httpBody = body

        if let timeout = configuration.timeout {
            request.timeoutInterval = timeout.timeInterval
        }

        return request
    }

    public func get<Response: Decodable>(
        _ path: String,
        headers: [String: String] = [:],
        decoder: JSONDecoder? = nil
    ) async throws -> Response {
        let client = httpClient(additionalHeaders: headers)
        return try await client.get(
            try resolveURL(path: path),
            headers: headers,
            decoder: decoder ?? configuration.jsonDecoder
        )
    }

    public func post<Response: Decodable, Body: Encodable>(
        _ path: String,
        body: Body,
        headers: [String: String] = [:],
        encoder: JSONEncoder? = nil,
        decoder: JSONDecoder? = nil
    ) async throws -> Response {
        let client = httpClient(additionalHeaders: headers)
        return try await client.post(
            try resolveURL(path: path),
            body: body,
            headers: headers,
            encoder: encoder ?? configuration.jsonEncoder,
            decoder: decoder ?? configuration.jsonDecoder
        )
    }

    public func stream(
        path: String,
        method: String = "GET",
        headers: [String: String] = [:],
        body: Data? = nil,
        lastEventID: String? = nil
    ) throws -> AsyncThrowingStream<SSEEvent, Error> {
        var streamHeaders = headers
        if streamHeaders["Accept"] == nil {
            streamHeaders["Accept"] = "text/event-stream"
        }
        if let lastEventID {
            streamHeaders["Last-Event-ID"] = lastEventID
        }
        return stream(request: try request(path: path, method: method, headers: streamHeaders, body: body))
    }

    public func stream<Body: Encodable>(
        path: String,
        method: String = "POST",
        body: Body,
        headers: [String: String] = [:],
        encoder: JSONEncoder? = nil,
        lastEventID: String? = nil
    ) throws -> AsyncThrowingStream<SSEEvent, Error> {
        var streamHeaders = headers
        if streamHeaders["Content-Type"] == nil {
            streamHeaders["Content-Type"] = "application/json"
        }
        let requestBody = try (encoder ?? configuration.jsonEncoder).encode(body)
        return try stream(
            path: path,
            method: method,
            headers: streamHeaders,
            body: requestBody,
            lastEventID: lastEventID
        )
    }

    public func stream(request: URLRequest) -> AsyncThrowingStream<SSEEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let (bytes, response) = try await session.bytes(for: applyingContext(to: request))

                    guard let httpResponse = response as? HTTPURLResponse else {
                        throw SSEError.invalidResponse
                    }

                    if configuration.validateStatusCode, !(200...299).contains(httpResponse.statusCode) {
                        throw SSEError.unacceptableStatusCode(httpResponse.statusCode)
                    }

                    var parser = SSEParser()
                    var decoder = SSEEventBlockDecoder()

                    for try await byte in bytes {
                        for block in decoder.push(byte) {
                            if let event = parser.push(eventBlock: block) {
                                continuation.yield(event)
                            }
                        }
                    }

                    for block in decoder.finish() {
                        if let event = parser.push(eventBlock: block) {
                            continuation.yield(event)
                        }
                    }

                    if let trailingEvent = parser.finish() {
                        continuation.yield(trailingEvent)
                    }

                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }

            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    private func applyingContext(to request: URLRequest) -> URLRequest {
        var request = request
        request.url = request.url.flatMap { try? appendContextQueryItems(to: $0) } ?? request.url

        var merged = context.headers
        for (key, value) in request.allHTTPHeaderFields ?? [:] {
            merged[key] = value
        }
        request.allHTTPHeaderFields = merged
        return request
    }

    private func appendContextQueryItems(to url: URL) throws -> URL {
        guard !context.queryItems.isEmpty else {
            return url
        }

        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            throw URLError(.badURL)
        }

        var items = components.queryItems ?? []
        items.append(contentsOf: context.queryItems)
        components.queryItems = items

        guard let resolved = components.url else {
            throw URLError(.badURL)
        }

        return resolved
    }

    private func mergedHeaders(
        base: [String: String],
        overlay: [String: String]
    ) -> [String: String] {
        base.merging(overlay) { _, overlay in overlay }
    }
}

private struct SSEEventBlockDecoder: Sendable {
    private var buffer = Data()

    mutating func push(_ byte: UInt8) -> [String] {
        buffer.append(byte)
        return drainCompletedBlocks()
    }

    mutating func finish() -> [String] {
        defer { buffer.removeAll(keepingCapacity: false) }

        guard !buffer.isEmpty, let block = String(data: buffer, encoding: .utf8) else {
            return []
        }

        return [block]
    }

    private mutating func drainCompletedBlocks() -> [String] {
        var blocks: [String] = []

        while let range = nextSeparatorRange(in: buffer) {
            let eventData = buffer.subdata(in: 0..<range.lowerBound)
            if let block = String(data: eventData, encoding: .utf8) {
                blocks.append(block)
            }
            buffer.removeSubrange(0..<range.upperBound)
        }

        return blocks
    }

    private func nextSeparatorRange(in data: Data) -> Range<Int>? {
        let bytes = Array(data)
        guard !bytes.isEmpty else { return nil }

        var index = 0
        while index < bytes.count {
            switch bytes[index] {
            case 0x0A:
                if index + 1 < bytes.count, bytes[index + 1] == 0x0A {
                    return index..<(index + 2)
                }
            case 0x0D:
                if index + 3 < bytes.count,
                   bytes[index + 1] == 0x0A,
                   bytes[index + 2] == 0x0D,
                   bytes[index + 3] == 0x0A {
                    return index..<(index + 4)
                }
                if index + 1 < bytes.count, bytes[index + 1] == 0x0D {
                    return index..<(index + 2)
                }
            default:
                break
            }

            index += 1
        }

        return nil
    }
}

private extension Duration {
    var timeInterval: TimeInterval {
        let components = self.components
        return TimeInterval(components.seconds) + (TimeInterval(components.attoseconds) / 1_000_000_000_000_000_000)
    }
}
