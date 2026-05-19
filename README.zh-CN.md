# AsyncRequestKitSSE

[English](./README.md) | [简体中文](./README.zh-CN.md)

[![Swift](https://img.shields.io/badge/Swift-6.0-orange.svg)](https://swift.org)
[![Platforms](https://img.shields.io/badge/Platforms-iOS%2016%2B%20%7C%20macOS%2013%2B%20%7C%20tvOS%2016%2B%20%7C%20watchOS%209%2B-blue.svg)](./Package.swift)
[![SPM](https://img.shields.io/badge/SPM-supported-brightgreen.svg)](./Package.swift)
[![License](https://img.shields.io/badge/License-MIT-lightgrey.svg)](./LICENSE)

基于 [AsyncRequestKit](https://github.com/AikenCod/AsyncRequestKit) 构建的 Swift SSE 基础层。

`AsyncRequestKitSSE` 主要面向 AI 聊天这类流式输出场景：
- 带上下文的 SSE client
- 支持 `event` / `id` / `data` / `retry` 的增量 parser
- 暴露 `AsyncThrowingStream<SSEEvent, Error>` 流接口
- 面向 SwiftUI 的文本流 session
- 一个类似 AI 聊天输出的流式 demo

## 当前状态

`AsyncRequestKitSSE` 目前还是早期版本，但核心链路已经可用。

现在更关注把 SSE 基础能力做扎实，后续再根据真实接入场景继续扩展 API。

## 运行要求

- Swift 6

## 平台支持

### Core 产品：`AsyncRequestKitSSE`

- iOS 16+
- macOS 13+
- tvOS 16+
- watchOS 9+

### SwiftUI 产品：`AsyncRequestKitSSESwiftUI`

- iOS 17+
- macOS 14+
- tvOS 17+
- watchOS 10+

## 安装

```swift
dependencies: [
    .package(url: "https://github.com/AikenCod/AsyncRequestKitSSE.git", from: "0.1.0")
]
```

按需添加产品：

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

## 快速开始

### 1. 创建 client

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

### 2. 打开 SSE 流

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

### 3. 接到 SwiftUI

```swift
import AsyncRequestKitSSESwiftUI

@State private var session = SSETextStreamSession()

session.consume(stream)
```

随着 chunk 持续到达，`session.text` 会不断增长，这正是 AI 聊天式输出最常见的 UI 形态。

## 核心类型

### `SSEClient`

`SSEClient` 延续了 `AsyncRequestKit` 风格的请求上下文能力：
- base URL
- 默认 headers
- 共享 query items
- timeout
- status 校验

对于普通 JSON 请求，也保留了 `get` / `post` 这类 helper。

### `SSEEvent`

`SSEEvent` 表示一个解析完成的事件：
- `id`
- `event`
- `data`
- `retry`

### `SSEParser`

`SSEParser` 负责把原始行流增量拼装成 `SSEEvent`，包括多行 `data:` 的处理。

### `SSETextStreamSession`

`SSETextStreamSession` 是面向 SwiftUI 的高层辅助对象：
- 跟踪连接状态
- 追加流式文本
- 保存事件数组
- 暴露 `lastEventID`

它很适合用来驱动“assistant 回复边生成边显示”的消息气泡。

## Demo

仓库里带了一个本地聊天式 demo：

- [AsyncRequestKitSSEDemoApp](./AsyncRequestKitSSEDemoApp)

这个 demo 现在是一个真正的 DeepSeek SSE 流式聊天客户端，API key 从 `DeepSeekLocal.plist` 或 `DEEPSEEK_API_KEY` 环境变量读取。

## 开发

运行测试：

```bash
swift test
```

编译 demo：

```bash
xcodebuild -project AsyncRequestKitSSEDemoApp/AsyncRequestKitSSEDemoApp.xcodeproj -scheme AsyncRequestKitSSEDemoApp -destination 'generic/platform=iOS Simulator' build
```

## License

本项目基于 [MIT License](./LICENSE) 开源。
