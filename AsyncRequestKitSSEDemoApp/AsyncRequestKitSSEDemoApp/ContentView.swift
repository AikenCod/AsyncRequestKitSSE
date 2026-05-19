import AsyncRequestKitSSESwiftUI
import Foundation
import SwiftUI

private struct DeepSeekDebugEvent: Identifiable, Equatable, Sendable {
    let id = UUID()
    let timestamp: Date
    let stage: String
    let detail: String
}

private struct ChatMessage: Identifiable, Equatable, Sendable {
    enum Role: Sendable {
        case user
        case assistant
    }

    let id: UUID
    let role: Role
    let text: String
    let includesInContext: Bool

    init(
        id: UUID = UUID(),
        role: Role,
        text: String,
        includesInContext: Bool = true
    ) {
        self.id = id
        self.role = role
        self.text = text
        self.includesInContext = includesInContext
    }
}

private struct DeepSeekLocalConfiguration: Decodable, Sendable {
    let apiKey: String
    let model: String
    let systemPrompt: String

    enum CodingKeys: String, CodingKey {
        case apiKey = "APIKey"
        case model = "Model"
        case systemPrompt = "SystemPrompt"
    }

    static func load() throws -> DeepSeekLocalConfiguration {
        let environment = ProcessInfo.processInfo.environment
        if let apiKey = environment["DEEPSEEK_API_KEY"], !apiKey.isEmpty {
            return DeepSeekLocalConfiguration(
                apiKey: apiKey,
                model: environment["DEEPSEEK_MODEL"] ?? "deepseek-v4-flash",
                systemPrompt: environment["DEEPSEEK_SYSTEM_PROMPT"] ?? defaultSystemPrompt
            )
        }

        guard let url = Bundle.main.url(forResource: "DeepSeekLocal", withExtension: "plist") else {
            throw DeepSeekDemoError.missingConfiguration
        }

        let data = try Data(contentsOf: url)
        let decoder = PropertyListDecoder()
        var configuration = try decoder.decode(DeepSeekLocalConfiguration.self, from: data)

        if configuration.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            configuration = DeepSeekLocalConfiguration(
                apiKey: configuration.apiKey,
                model: "deepseek-v4-flash",
                systemPrompt: configuration.systemPrompt
            )
        }

        if configuration.apiKey.contains("PASTE_DEEPSEEK_API_KEY_HERE") {
            throw DeepSeekDemoError.placeholderAPIKey
        }

        return configuration
    }

    private static let defaultSystemPrompt =
        "You are a concise, helpful AI assistant inside an iOS demo app. Give direct answers, format clearly when helpful, and avoid unnecessary filler."
}

private enum DeepSeekDemoError: LocalizedError {
    case missingConfiguration
    case placeholderAPIKey

    var errorDescription: String? {
        switch self {
        case .missingConfiguration:
            return "Missing DeepSeekLocal.plist. Copy DeepSeekLocal.plist.example to DeepSeekLocal.plist or set DEEPSEEK_API_KEY in the scheme environment."
        case .placeholderAPIKey:
            return "DeepSeekLocal.plist still contains the placeholder API key."
        }
    }
}

private struct DeepSeekConversationMessage: Encodable, Sendable {
    let role: String
    let content: String
}

private struct DeepSeekThinkingMode: Encodable, Sendable {
    let type: String
}

private struct DeepSeekStreamOptions: Encodable, Sendable {
    let include_usage: Bool
}

private struct DeepSeekChatCompletionRequest: Encodable, Sendable {
    let model: String
    let messages: [DeepSeekConversationMessage]
    let thinking: DeepSeekThinkingMode
    let stream: Bool
    let stream_options: DeepSeekStreamOptions
    let temperature: Double
    let max_tokens: Int
}

private struct DeepSeekChatCompletionFallbackRequest: Encodable, Sendable {
    let model: String
    let messages: [DeepSeekConversationMessage]
    let thinking: DeepSeekThinkingMode
    let temperature: Double
    let max_tokens: Int
}

private struct DeepSeekChatCompletionResponse: Decodable, Sendable {
    struct Choice: Decodable, Sendable {
        struct Message: Decodable, Sendable {
            let content: String?
            let reasoning_content: String?
        }

        let message: Message
    }

    struct Usage: Decodable, Sendable {
        let completion_tokens: Int
        let prompt_tokens: Int
        let total_tokens: Int
    }

    let choices: [Choice]
    let usage: Usage?
}

private struct DeepSeekChatService: Sendable {
    private let configuration: DeepSeekLocalConfiguration
    private let client: SSEClient

    init(configuration: DeepSeekLocalConfiguration) {
        self.configuration = configuration
        self.client = SSEClient(
            context: SSERequestContext(
                baseURL: URL(string: "https://api.deepseek.com")!,
                headers: [
                    "Authorization": "Bearer \(configuration.apiKey)",
                    "Accept": "text/event-stream"
                ]
            ),
            configuration: SSEClientConfiguration(
                timeout: .seconds(90)
            )
        )
    }

    func streamReply(
        history: [ChatMessage],
        prompt: String,
        onDebugEvent: @escaping @Sendable (DeepSeekDebugEvent) -> Void = { _ in }
    ) -> AsyncThrowingStream<SSEEvent, Error> {
        let conversation = makeConversation(history: history, prompt: prompt)
        let request = DeepSeekChatCompletionRequest(
            model: configuration.model,
            messages: conversation,
            thinking: DeepSeekThinkingMode(type: "disabled"),
            stream: true,
            stream_options: DeepSeekStreamOptions(include_usage: true),
            temperature: 0.7,
            max_tokens: 2048
        )

        return AsyncThrowingStream(SSEEvent.self, bufferingPolicy: .unbounded) { continuation in
            let task = Task {
                do {
                    debugLog(
                        "request",
                        detail: "Starting SSE request with model=\(configuration.model), messages=\(conversation.count), promptChars=\(prompt.count)",
                        sink: onDebugEvent
                    )
                    var iterator = try client.stream(
                        path: "/chat/completions",
                        method: "POST",
                        body: request
                    ).makeAsyncIterator()

                    var emittedText = false
                    var emittedReasoning = false
                    var usageSummary: String?
                    var announcedStreaming = false

                    while let event = try await iterator.next() {
                        let trimmed = event.data.trimmingCharacters(in: .whitespacesAndNewlines)
                        debugLog(
                            "sse",
                            detail: "event=\(event.event) bytes=\(event.data.utf8.count) preview=\(trimmed.prefix(120))",
                            sink: onDebugEvent
                        )

                        if trimmed == "[DONE]" {
                            debugLog("done", detail: "Received [DONE] marker", sink: onDebugEvent)
                            if let usageSummary, !usageSummary.isEmpty {
                                continuation.yield(SSEEvent(event: "meta", data: usageSummary))
                            }
                            if !emittedText && !emittedReasoning {
                                debugLog("empty", detail: "Stream finished without visible text", sink: onDebugEvent)
                                continuation.yield(
                                    SSEEvent(
                                        event: "token",
                                        data: "The model finished without any visible text."
                                    )
                                )
                            }
                            continuation.finish()
                            return
                        }

                        guard let chunk = parseStreamChunk(from: event.data, sink: onDebugEvent) else {
                            debugLog("decode", detail: "Failed to decode chunk as DeepSeekStreamChunk", sink: onDebugEvent)
                            continue
                        }

                        if let usage = chunk.usage {
                            usageSummary = "\n\nPrompt \(usage.promptTokens) tokens, completion \(usage.completionTokens), total \(usage.totalTokens)."
                            debugLog(
                                "usage",
                                detail: "prompt=\(usage.promptTokens) completion=\(usage.completionTokens) total=\(usage.totalTokens)",
                                sink: onDebugEvent
                            )
                        }

                        for choice in chunk.choices {
                            if let token = choice.content, !token.isEmpty {
                                emittedText = true
                                if !announcedStreaming {
                                    announcedStreaming = true
                                    continuation.yield(SSEEvent(event: "transport", data: "SSE"))
                                    debugLog("transport", detail: "Using SSE visible tokens", sink: onDebugEvent)
                                }
                                debugLog("token", detail: "content=\(token.debugDescription)", sink: onDebugEvent)
                                continuation.yield(
                                    SSEEvent(
                                        id: event.id,
                                        event: "token",
                                        data: token
                                    )
                                )
                            }

                            if !emittedText,
                               let reasoning = choice.reasoningContent,
                               !reasoning.isEmpty
                            {
                                emittedReasoning = true
                                if !announcedStreaming {
                                    announcedStreaming = true
                                    continuation.yield(SSEEvent(event: "transport", data: "SSE"))
                                    debugLog("transport", detail: "Using SSE reasoning tokens", sink: onDebugEvent)
                                }
                                debugLog("token", detail: "reasoning=\(reasoning.debugDescription)", sink: onDebugEvent)
                                continuation.yield(
                                    SSEEvent(
                                        id: event.id,
                                        event: "token",
                                        data: reasoning
                                    )
                                )
                            }

                            if choice.finishReason != nil, let usageSummary, emittedText {
                                debugLog("finish", detail: "finish_reason=\(choice.finishReason ?? "nil") with emittedText=true", sink: onDebugEvent)
                                continuation.yield(SSEEvent(event: "meta", data: usageSummary))
                                continuation.finish()
                                return
                            }
                        }
                    }

                    if let usageSummary, !usageSummary.isEmpty {
                        continuation.yield(SSEEvent(event: "meta", data: usageSummary))
                    }

                    if !emittedText && !emittedReasoning {
                        debugLog("fallback", detail: "Switching to non-stream fallback request", sink: onDebugEvent)
                        let fallback = try await fallbackReply(conversation: conversation)
                        continuation.yield(SSEEvent(event: "transport", data: "Fallback"))
                        try await replayFallbackText(fallback.text, continuation: continuation)
                        continuation.yield(SSEEvent(event: "meta", data: fallback.usageSummary))
                    }

                    debugLog("finish", detail: "Async stream finished", sink: onDebugEvent)
                    continuation.finish()
                } catch is CancellationError {
                    debugLog("cancel", detail: "Stream task cancelled", sink: onDebugEvent)
                    continuation.finish()
                } catch {
                    debugLog("error", detail: error.localizedDescription, sink: onDebugEvent)
                    continuation.finish(throwing: error)
                }
            }

            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    private func makeConversation(history: [ChatMessage], prompt: String) -> [DeepSeekConversationMessage] {
        var messages = [DeepSeekConversationMessage(role: "system", content: configuration.systemPrompt)]

        for message in history where message.includesInContext {
            messages.append(
                DeepSeekConversationMessage(
                    role: message.role == .user ? "user" : "assistant",
                    content: message.text
                )
            )
        }

        messages.append(DeepSeekConversationMessage(role: "user", content: prompt))
        return messages
    }

    private func fallbackReply(
        conversation: [DeepSeekConversationMessage]
    ) async throws -> (text: String, usageSummary: String) {
        let request = DeepSeekChatCompletionFallbackRequest(
            model: configuration.model,
            messages: conversation,
            thinking: DeepSeekThinkingMode(type: "disabled"),
            temperature: 0.7,
            max_tokens: 2048
        )

        let response: DeepSeekChatCompletionResponse = try await client.post(
            "/chat/completions",
            body: request,
            headers: ["Content-Type": "application/json"]
        )

        let text = response.choices
            .compactMap { choice in
                let content = choice.message.content?.trimmingCharacters(in: .whitespacesAndNewlines)
                if let content, !content.isEmpty {
                    return content
                }

                let reasoning = choice.message.reasoning_content?.trimmingCharacters(in: .whitespacesAndNewlines)
                if let reasoning, !reasoning.isEmpty {
                    return reasoning
                }

                return nil
            }
            .joined(separator: "\n\n")

        let usageSummary: String
        if let usage = response.usage {
            usageSummary = "\n\nPrompt \(usage.prompt_tokens) tokens, completion \(usage.completion_tokens), total \(usage.total_tokens)."
        } else {
            usageSummary = ""
        }

        return (
            text.isEmpty ? "The model returned an empty response." : text,
            usageSummary
        )
    }

    private func parseStreamChunk(
        from raw: String,
        sink: @escaping @Sendable (DeepSeekDebugEvent) -> Void
    ) -> ParsedStreamChunk? {
        let candidates: [(label: String, payload: String)] = [
            ("raw", raw),
            ("trimmed", raw.trimmingCharacters(in: .whitespacesAndNewlines)),
            ("no-newlines", raw.replacingOccurrences(of: "\n", with: "")),
            ("compact-whitespace", raw.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.joined())
        ]

        for candidate in candidates {
            guard let data = candidate.payload.data(using: .utf8) else {
                debugLog("decode", detail: "\(candidate.label): UTF-8 conversion failed", sink: sink)
                continue
            }

            do {
                guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    debugLog("decode", detail: "\(candidate.label): top-level object was not a dictionary", sink: sink)
                    continue
                }

                return parseStreamChunkObject(object)
            } catch {
                debugLog(
                    "decode",
                    detail: "\(candidate.label): \(error.localizedDescription) preview=\(candidate.payload.prefix(220))",
                    sink: sink
                )
            }
        }

        if let regexChunk = parseStreamChunkByPattern(from: raw) {
            debugLog("decode", detail: "regex fallback succeeded", sink: sink)
            return regexChunk
        }

        return nil
    }

    private func parseStreamChunkObject(_ object: [String: Any]) -> ParsedStreamChunk {
        let parsedChoices: [ParsedChoice] = (object["choices"] as? [[String: Any]] ?? []).map { choice in
            let delta = choice["delta"] as? [String: Any] ?? [:]
            return ParsedChoice(
                content: delta["content"] as? String,
                reasoningContent: delta["reasoning_content"] as? String,
                finishReason: choice["finish_reason"] as? String
            )
        }

        let usageDictionary = object["usage"] as? [String: Any]
        let usage: ParsedUsage?
        if
            let usageDictionary,
            let promptTokens = usageDictionary["prompt_tokens"] as? Int,
            let completionTokens = usageDictionary["completion_tokens"] as? Int,
            let totalTokens = usageDictionary["total_tokens"] as? Int
        {
            usage = ParsedUsage(
                promptTokens: promptTokens,
                completionTokens: completionTokens,
                totalTokens: totalTokens
            )
        } else {
            usage = nil
        }

        return ParsedStreamChunk(choices: parsedChoices, usage: usage)
    }

    private func parseStreamChunkByPattern(from raw: String) -> ParsedStreamChunk? {
        let contents = captures(
            pattern: #""content"\s*:\s*"((?:[^"\\]|\\.)*)""#,
            in: raw
        ).compactMap(decodeJSONStringFragment)

        let reasoningContents = captures(
            pattern: #""reasoning_content"\s*:\s*"((?:[^"\\]|\\.)*)""#,
            in: raw
        ).compactMap(decodeJSONStringFragment)

        let finishReasons = captures(
            pattern: #""finish_reason"\s*:\s*"((?:[^"\\]|\\.)*)""#,
            in: raw
        ).compactMap(decodeJSONStringFragment)

        let usage = parseUsageByPattern(from: raw)

        if contents.isEmpty && reasoningContents.isEmpty && finishReasons.isEmpty && usage == nil {
            return nil
        }

        let maxCount = max(contents.count, reasoningContents.count, finishReasons.count, 1)
        let choices = (0..<maxCount).map { index in
            ParsedChoice(
                content: index < contents.count ? contents[index] : nil,
                reasoningContent: index < reasoningContents.count ? reasoningContents[index] : nil,
                finishReason: index < finishReasons.count ? finishReasons[index] : nil
            )
        }

        return ParsedStreamChunk(choices: choices, usage: usage)
    }

    private func parseUsageByPattern(from raw: String) -> ParsedUsage? {
        guard
            let promptTokens = firstIntCapture(pattern: #""prompt_tokens"\s*:\s*(\d+)"#, in: raw),
            let completionTokens = firstIntCapture(pattern: #""completion_tokens"\s*:\s*(\d+)"#, in: raw),
            let totalTokens = firstIntCapture(pattern: #""total_tokens"\s*:\s*(\d+)"#, in: raw)
        else {
            return nil
        }

        return ParsedUsage(
            promptTokens: promptTokens,
            completionTokens: completionTokens,
            totalTokens: totalTokens
        )
    }

    private func captures(pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return []
        }

        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: range).compactMap { match in
            guard
                match.numberOfRanges > 1,
                let captureRange = Range(match.range(at: 1), in: text)
            else {
                return nil
            }

            return String(text[captureRange])
        }
    }

    private func firstIntCapture(pattern: String, in text: String) -> Int? {
        captures(pattern: pattern, in: text).first.flatMap(Int.init)
    }

    private func decodeJSONStringFragment(_ fragment: String) -> String? {
        let wrapped = "\"\(fragment)\""
        guard let data = wrapped.data(using: .utf8) else {
            return nil
        }

        return try? JSONDecoder().decode(String.self, from: data)
    }

    private func replayFallbackText(
        _ text: String,
        continuation: AsyncThrowingStream<SSEEvent, Error>.Continuation
    ) async throws {
        let chunks = stride(from: 0, to: text.count, by: 24).map { start in
            let startIndex = text.index(text.startIndex, offsetBy: start)
            let endIndex = text.index(startIndex, offsetBy: min(24, text.count - start), limitedBy: text.endIndex) ?? text.endIndex
            return String(text[startIndex..<endIndex])
        }

        for chunk in chunks {
            try Task.checkCancellation()
            continuation.yield(SSEEvent(event: "token", data: chunk))
            try await Task.sleep(for: .milliseconds(35))
        }
    }

    private func debugLog(
        _ stage: String,
        detail: String,
        sink: @escaping @Sendable (DeepSeekDebugEvent) -> Void
    ) {
        let event = DeepSeekDebugEvent(timestamp: Date(), stage: stage, detail: detail)
        print("[DeepSeekDemo][\(stage)] \(detail)")
        sink(event)
    }
}

private struct ParsedStreamChunk: Sendable {
    let choices: [ParsedChoice]
    let usage: ParsedUsage?
}

private struct ParsedChoice: Sendable {
    let content: String?
    let reasoningContent: String?
    let finishReason: String?
}

private struct ParsedUsage: Sendable {
    let promptTokens: Int
    let completionTokens: Int
    let totalTokens: Int
}

struct ContentView: View {
    @State private var prompt = ""
    @State private var messages: [ChatMessage] = [
        ChatMessage(
            role: .assistant,
            text: """
            DeepSeek live SSE chat is wired up.

            Put your API key in `DeepSeekLocal.plist` or set `DEEPSEEK_API_KEY` in the scheme environment, then start chatting.
            """,
            includesInContext: false
        )
    ]
    @State private var streamSession = SSETextStreamSession()
    @State private var lastErrorMessage: String?
    @State private var modelLabel = "deepseek-v4-flash"
    @State private var debugEvents: [DeepSeekDebugEvent] = []
    @State private var showsDebugPanel = true

    private var currentAssistantText: String {
        streamSession.events
            .filter { $0.event == "token" }
            .map(\.data)
            .joined()
    }

    private var currentUsageText: String {
        streamSession.events
            .filter { $0.event == "meta" }
            .map(\.data)
            .joined()
    }

    private var currentTransportText: String {
        streamSession.events.last(where: { $0.event == "transport" })?.data ?? "Pending"
    }

    private var rawEventCount: Int {
        streamSession.events.count
    }

    private var tokenEventCount: Int {
        streamSession.events.filter { $0.event == "token" }.count
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 12) {
                            ForEach(messages) { message in
                                messageBubble(message)
                                    .id(message.id)
                            }

                            if isStreaming {
                                streamingBubble
                                    .id("streaming")
                            }
                        }
                        .padding(16)
                    }
                    .background(Color(.systemGroupedBackground))
                    .onChange(of: messages.count) { _, _ in
                        scrollToBottom(using: proxy)
                    }
                    .onChange(of: streamSession.text) { _, _ in
                        scrollToBottom(using: proxy)
                    }
                }

                Divider()

                composer
                    .padding(12)
                    .background(.background)

                if showsDebugPanel {
                    debugPanel
                        .background(Color(.secondarySystemBackground))
                }
            }
            .navigationTitle("DeepSeek SSE Chat")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(statusText)
                            .font(.footnote.weight(.medium))
                        Text(modelLabel)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                ToolbarItem(placement: .topBarTrailing) {
                    HStack {
                        Button(showsDebugPanel ? "Hide Logs" : "Show Logs") {
                            showsDebugPanel.toggle()
                        }

                        if isStreaming {
                            Button("Stop") {
                                cancelStreaming()
                            }
                        } else {
                            Button("Reset") {
                                resetConversation()
                            }
                        }
                    }
                }
            }
        }
        .task {
            do {
                modelLabel = try DeepSeekLocalConfiguration.load().model
            } catch {
                modelLabel = "DeepSeek config needed"
            }
        }
        .onChange(of: streamSession.phase) { _, phase in
            switch phase {
            case .finished:
                finalizeAssistantMessage()
            case .failed(let message):
                finalizeAssistantMessage()
                lastErrorMessage = message
            default:
                break
            }
        }
        .alert("Streaming Failed", isPresented: Binding(
            get: { lastErrorMessage != nil },
            set: { isPresented in
                if !isPresented {
                    lastErrorMessage = nil
                }
            }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(lastErrorMessage ?? "Unknown error")
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .bottom, spacing: 12) {
                TextField("Ask DeepSeek anything", text: $prompt, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...5)

                Button(action: sendPrompt) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 28))
                }
                .disabled(prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isStreaming)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    suggestion("Explain SSE in plain English")
                    suggestion("Write a Swift function to debounce async search")
                    suggestion("Summarize why streaming feels better in chat UIs")
                }
            }
        }
    }

    private func suggestion(_ text: String) -> some View {
        Button(text) {
            prompt = text
            sendPrompt()
        }
        .buttonStyle(.bordered)
        .disabled(isStreaming)
    }

    private func sendPrompt() {
        let submitted = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !submitted.isEmpty else {
            return
        }

        let history = messages
        messages.append(ChatMessage(role: .user, text: submitted))
        prompt = ""
        lastErrorMessage = nil
        debugEvents.removeAll()

        do {
            let configuration = try DeepSeekLocalConfiguration.load()
            modelLabel = configuration.model
            let service = DeepSeekChatService(configuration: configuration)
            streamSession.consume(
                service.streamReply(history: history, prompt: submitted) { event in
                    Task { @MainActor in
                        debugEvents.append(event)
                        if debugEvents.count > 80 {
                            debugEvents.removeFirst(debugEvents.count - 80)
                        }
                    }
                }
            )
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    private func finalizeAssistantMessage() {
        let combined = currentAssistantText + currentUsageText
        let trimmed = combined.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            messages.append(ChatMessage(role: .assistant, text: trimmed))
        }
        streamSession.reset()
    }

    private func cancelStreaming() {
        finalizeAssistantMessage()
        streamSession.cancel()
    }

    private func resetConversation() {
        streamSession.reset()
        prompt = ""
        debugEvents.removeAll()
        messages = [
            ChatMessage(
                role: .assistant,
                text: """
                DeepSeek live SSE chat is wired up.

                Put your API key in `DeepSeekLocal.plist` or set `DEEPSEEK_API_KEY` in the scheme environment, then start chatting.
                """,
                includesInContext: false
            )
        ]
    }

    private func messageBubble(_ message: ChatMessage) -> some View {
        HStack(alignment: .bottom) {
            if message.role == .assistant {
                bubble(text: message.text, role: .assistant)
                Spacer(minLength: 52)
            } else {
                Spacer(minLength: 52)
                bubble(text: message.text, role: .user)
            }
        }
    }

    private var debugPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Debug Log")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(debugEvents.count) entries")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(debugEvents) { event in
                        Text(debugLine(for: event))
                            .font(.system(.caption2, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                }
            }
            .frame(height: 140)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private func debugLine(for event: DeepSeekDebugEvent) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        return "[\(formatter.string(from: event.timestamp))] \(event.stage.uppercased()) \(event.detail)"
    }

    private var streamingBubble: some View {
        HStack(alignment: .bottom) {
            bubble(
                text: currentAssistantText.isEmpty ? "Connecting to DeepSeek..." : currentAssistantText + currentUsageText,
                role: .assistant,
                isStreaming: true,
                footer: "Mode: \(currentTransportText)  Events: \(rawEventCount)  Tokens: \(tokenEventCount)"
            )
            Spacer(minLength: 52)
        }
    }

    private func bubble(
        text: String,
        role: ChatMessage.Role,
        isStreaming: Bool = false,
        footer: String? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(role == .assistant ? "Assistant" : "You")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            Text(text)
                .textSelection(.enabled)

            if isStreaming {
                ProgressView()
                    .controlSize(.small)
            }

            if let footer, !footer.isEmpty {
                Text(footer)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(role == .assistant ? Color(.secondarySystemBackground) : Color.accentColor.opacity(0.14))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var isStreaming: Bool {
        streamSession.phase == .connecting || streamSession.phase == .streaming
    }

    private var statusText: String {
        switch streamSession.phase {
        case .idle:
            return "Idle"
        case .connecting:
            return "Connecting"
        case .streaming:
            return "Streaming"
        case .finished:
            return "Finished"
        case .failed:
            return "Failed"
        }
    }

    private func scrollToBottom(using proxy: ScrollViewProxy) {
        DispatchQueue.main.async {
            withAnimation(.easeOut(duration: 0.2)) {
                if let lastID = messages.last?.id {
                    proxy.scrollTo(lastID, anchor: .bottom)
                }
                proxy.scrollTo("streaming", anchor: .bottom)
            }
        }
    }
}

#Preview {
    ContentView()
}
