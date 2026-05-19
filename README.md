# AsyncRequestKitSSE

[English](./README.md) | [简体中文](./README.zh-CN.md)

[![Swift](https://img.shields.io/badge/Swift-6.0-orange.svg)](https://swift.org)
[![Platforms](https://img.shields.io/badge/Platforms-iOS%2016%2B%20%7C%20macOS%2013%2B%20%7C%20tvOS%2016%2B%20%7C%20watchOS%209%2B-blue.svg)](./Package.swift)
[![SPM](https://img.shields.io/badge/SPM-supported-brightgreen.svg)](./Package.swift)
[![License](https://img.shields.io/badge/License-MIT-lightgrey.svg)](./LICENSE)

SSE primitives for Swift apps, built on top of [AsyncRequestKit](https://github.com/AikenCod/AsyncRequestKit).

`AsyncRequestKitSSE` focuses on AI-chat-style streaming and event-driven UIs:
- request-scoped SSE client with shared base URL, headers, and query items
- incremental SSE parser for `event`, `id`, `data`, and `retry`
- `AsyncThrowingStream<SSEEvent, Error>` transport surface
- SwiftUI-friendly text stream session for token-by-token rendering
- demo chat UI that behaves like a streaming assistant response

## Status

`AsyncRequestKitSSE` is early-stage and intentionally small.

The package already covers the core loop for SSE streaming, but the API can still evolve as real integrations arrive.

## Requirements

- Swift 6

## Platform Support

### Core product: `AsyncRequestKitSSE`

- iOS 16+
- macOS 13+
- tvOS 16+
- watchOS 9+

### SwiftUI product: `AsyncRequestKitSSESwiftUI`

- iOS 17+
- macOS 14+
- tvOS 17+
- watchOS 10+

## Installation

```swift
dependencies: [
    .package(url: "https://github.com/AikenCod/AsyncRequestKitSSE.git", from: "0.1.0")
]
```

Add the products you need:

```swift
.target(
    name: "YourTarget",
    dependencies: [
        .product(name: "AsyncRequestKitSSE", package: "AsyncRequestKitSSE")
    ]
)
```

```swift
.target(
    name: "YourSwiftUITarget",
    dependencies: [
        .product(name: "AsyncRequestKitSSE", package: "AsyncRequestKitSSE"),
        .product(name: "AsyncRequestKitSSESwiftUI", package: "AsyncRequestKitSSE")
    ]
)
```

## Quick Start

### 1. Create a client

```swift
import AsyncRequestKitSSE

let client = SSEClient(
    context: SSERequestContext(
        baseURL: URL(string: "https://api.example.com")!,
        headers: [
            "Authorization": "Bearer token"
        ],
        queryItems: [
            URLQueryItem(name: "model", value: "gpt-4.1")
        ]
    ),
    configuration: SSEClientConfiguration(
        timeout: .seconds(30)
    )
)
```

### 2. Open an SSE stream

```swift
let stream = try client.stream(
    path: "/chat/stream",
    method: "POST",
    body: Data("{\"message\":\"Hello\"}".utf8)
)

for try await event in stream {
    print(event.event, event.data)
}
```

### 3. Use the SwiftUI helper

```swift
import AsyncRequestKitSSESwiftUI

@State private var session = SSETextStreamSession()

session.consume(stream)
```

`session.text` will grow as chunks arrive, which is exactly the interaction shape most AI chat UIs want.

## Core Types

### `SSEClient`

`SSEClient` keeps the request layer close to `AsyncRequestKit` conventions:
- base URL
- default headers
- shared query items
- timeout
- status validation

For normal JSON requests, it can still hand out an `HTTPClient`-backed flow through helper methods such as `get` and `post`.

### `SSEEvent`

`SSEEvent` models one parsed event:
- `id`
- `event`
- `data`
- `retry`

### `SSEParser`

`SSEParser` incrementally assembles raw lines into `SSEEvent` values, including multiline `data:` payloads.

### `SSETextStreamSession`

`SSETextStreamSession` is the high-level SwiftUI-facing helper:
- tracks connection phase
- accumulates streamed text
- stores parsed events
- exposes `lastEventID`

It is ideal for assistant-message bubbles that expand while the model is still generating.

## Demo

The repository includes a local chat-style demo:

- [AsyncRequestKitSSEDemoApp](./AsyncRequestKitSSEDemoApp)

The demo is now a real DeepSeek streaming chat client over SSE. It reads the API key from `DeepSeekLocal.plist` or the `DEEPSEEK_API_KEY` environment variable.

## Development

Run tests:

```bash
swift test
```

Build the demo:

```bash
xcodebuild -project AsyncRequestKitSSEDemoApp/AsyncRequestKitSSEDemoApp.xcodeproj -scheme AsyncRequestKitSSEDemoApp -destination 'generic/platform=iOS Simulator' build
```

## License

Released under the [MIT License](./LICENSE).
