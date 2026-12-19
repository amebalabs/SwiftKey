import AppKit
import BobukCore
import Foundation
import SwiftUI
import SwiftKeyCore
import XCTest
@testable import SwiftKeyLauncher

final class OpenAIChattaTests: XCTestCase {
    func testEndpointScopesCredentialsAndBuildsMultiTurnRequest() throws {
        let local = try OpenAIChatEndpoint(" http://LOCALHOST:11434/v1/ ")
        XCTAssertEqual(local.completionsURL.absoluteString, "http://localhost:11434/v1/chat/completions")
        XCTAssertEqual(local.credential, try OpenAIChatEndpoint("http://localhost:11434/v1/chat/completions").credential)
        XCTAssertNotEqual(local.credential, try OpenAIChatEndpoint("http://localhost:11434/other/v1").credential)
        XCTAssertNotEqual(local.credential, try OpenAIChatEndpoint("https://provider.example/v1").credential)
        XCTAssertEqual(try OpenAIChatEndpoint("http://[::1]:8080/v1").completionsURL.absoluteString,
                       "http://[::1]:8080/v1/chat/completions")
        let lan = try OpenAIChatEndpoint("http://192.168.10.20:9998/v1")
        XCTAssertEqual(lan.completionsURL.absoluteString, "http://192.168.10.20:9998/v1/chat/completions")
        XCTAssertNotEqual(lan.credential, try OpenAIChatEndpoint("https://192.168.10.20:9998/v1").credential)
        for address in ["10.0.0.5", "172.16.0.1", "172.31.0.1", "[fd00::1]"] {
            XCTAssertNoThrow(try OpenAIChatEndpoint("http://\(address)/v1"))
        }
        for invalid in ["http://provider.example/v1", "http://172.32.0.1/v1", "https://key@provider.example/v1",
                        "https://provider.example/v1?key=x", "https://provider.example/v1#key", "/v1"] {
            XCTAssertThrowsError(try OpenAIChatEndpoint(invalid))
        }

        let messages: [OpenAIChatClient.Message] = [
            .init(role: .user, content: "Remember the number"),
            .init(role: .assistant, content: "Seven"),
            .init(role: .user, content: "What was it?"),
        ]
        let request = try OpenAIChatClient.request(endpoint: local, model: " model-id ", key: "test-key", messages: messages)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-key")
        let data = try XCTUnwrap(request.httpBody)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(body["model"] as? String, "model-id")
        XCTAssertEqual(body["stream"] as? Bool, true)
        XCTAssertEqual(body["messages"] as? [[String: String]], messages.map { ["role": $0.role.rawValue, "content": $0.content] })
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("test-key"))
        let anonymous = try OpenAIChatClient.request(endpoint: local, model: "model-id", key: nil, messages: messages)
        XCTAssertNil(anonymous.value(forHTTPHeaderField: "Authorization"))
        let hosted = try OpenAIChatClient.request(endpoint: OpenAIChatEndpoint("https://provider.example/v1"),
                                                  model: "model-id", key: "hosted-key", messages: messages)
        XCTAssertEqual(hosted.value(forHTTPHeaderField: "Authorization"), "Bearer hosted-key")
        XCTAssertThrowsError(try OpenAIChatClient.request(endpoint: local, model: "model-id", key: "x\r\ny", messages: messages))
    }

    /// Plain HTTP only on this Mac and the local network: loopback, private, link-local and `.local`.
    func testLocalAddressRangesAndHTTPSForExternalHosts() throws {
        let bonjour = try OpenAIChatEndpoint("http://studio.local:11434/v1")
        XCTAssertEqual(bonjour.completionsURL.absoluteString, "http://studio.local:11434/v1/chat/completions")
        XCTAssertEqual(try OpenAIChatEndpoint("http://Studio.LOCAL:11434/v1/").credential, bonjour.credential)
        let local = ["studio.local", "my-mac.local",
                     "169.254.0.0", "169.254.0.1", "169.254.255.255",
                     "[fe80::]", "[fe80::1]", "[febf:ffff:ffff:ffff:ffff:ffff:ffff:ffff]",
                     "[fc00::]", "[fdff:ffff:ffff:ffff:ffff:ffff:ffff:ffff]", "[::1]", "127.0.0.1",
                     "10.0.0.0", "10.255.255.255", "172.16.0.0", "172.31.255.255", "192.168.0.0", "192.168.255.255"]
        for host in local {
            XCTAssertNoThrow(try OpenAIChatEndpoint("http://\(host):8080/v1"), host)
        }
        let external = ["local", ".local", "studio.local.example.com", "studiolocal", "local.example",
                        "169.253.255.255", "169.255.0.0", "168.254.1.1",
                        "[fe7f:ffff:ffff:ffff:ffff:ffff:ffff:ffff]", "[fec0::]", "[ff02::1]", "[2001:db8::1]",
                        "[fbff:ffff:ffff:ffff:ffff:ffff:ffff:ffff]", "[fe00::]",
                        "9.255.255.255", "11.0.0.0", "172.15.255.255", "172.32.0.0", "192.167.255.255", "192.169.0.0",
                        "8.8.8.8", "provider.example"]
        for host in external {
            XCTAssertThrowsError(try OpenAIChatEndpoint("http://\(host)/v1"), host)
            XCTAssertNoThrow(try OpenAIChatEndpoint("https://\(host.hasPrefix(".") ? "x" + host : host)/v1"), host)
        }
        XCTAssertTrue(OpenAIChatEndpoint.isLocalAddress("fe80::1"))
        XCTAssertFalse(OpenAIChatEndpoint.isLocalAddress("fec0::1"))
    }

    @MainActor
    func testReadsStreamingAndJSONReplies() async throws {
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        var chunks: [String] = []
        let stream = try await complete("stream", using: session) { chunks.append($0) }
        XCTAssertEqual(stream, "Hello, world")
        XCTAssertEqual(chunks, ["Hello", ", world"])
        let json = try await complete("json", using: session) { _ in XCTFail("Unexpected stream chunk") }
        XCTAssertEqual(json, "JSON reply")
    }

    func testRejectsRedirectsAndIncompleteStreams() async throws {
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        OpenAIChatStub.reset()
        for (route, message) in [("redirect", OpenAIChatError.httpStatus(307).errorDescription),
                                 ("truncated", OpenAIChatError.interruptedStream.errorDescription),
                                 ("auth", OpenAIChatError.httpStatus(401).errorDescription)] {
            do {
                _ = try await complete(route, using: session) { _ in }
                XCTFail("Unexpected success for \(route)")
            } catch {
                XCTAssertEqual((error as? OpenAIChatError)?.errorDescription, message)
            }
        }
        // The redirect is never followed: nothing reaches the other host.
        XCTAssertFalse(OpenAIChatStub.requests.contains { $0.url.host == "other.example" })
        XCTAssertTrue(OpenAIChatStub.requests.contains { $0.url.path == "/redirect/chat/completions" })
    }

    /// The production composer and reply path against the mock provider: streamed and completed
    /// replies as Markdown, raw copy, ↑/↓ recall, and the three network diagnostics.
    @MainActor
    func testSessionRepliesAsMarkdownRecallsPromptsAndExplainsNetworkErrors() async throws {
        OpenAIChatStub.reset()
        let urlSession = mockProviderSession()
        defer { urlSession.invalidateAndCancel() }
        let credentials = FlakyOpenAICredentials()
        let chat = OpenAIChatSession(credentials: credentials, urlSession: urlSession)
        let gated = ChattaSettings.OpenAICompatible(baseURL: "https://provider.example/gated/v1", model: "test-model")
        try credentials.setKey("gated-key", for: OpenAIChatEndpoint(gated.baseURL))
        XCTAssertFalse(chat.recallPreviousPrompt())

        // Streaming: the shared reply shows "…" and the streaming line, then the Markdown so far.
        chat.draft = "Show me *markdown*"
        chat.send(gated)
        XCTAssertEqual(chat.draft, "")
        XCTAssertEqual(chat.transcript, [.init(role: .user, text: "Show me *markdown*"),
                                         .init(role: .assistant, text: "", streaming: true)])
        let waiting = transcriptReply(try XCTUnwrap(chat.transcript.last))
        XCTAssertEqual(waiting.markdown, "")
        XCTAssertEqual(waiting.status, "Generating with test-model…")
        await waitUntil { chat.partialReply == OpenAIChatStub.streamedMarkdown[0] }
        let streaming = try XCTUnwrap(chat.transcript.last)
        XCTAssertTrue(streaming.streaming)
        let live = transcriptReply(streaming)
        XCTAssertEqual(live.markdown, OpenAIChatStub.streamedMarkdown[0])
        XCTAssertEqual(live.status, "Generating with test-model…")
        assertFormatted(live.markdown, blocks: [.paragraph("Here is **bold** text:")], bold: ["bold"])
        OpenAIChatStub.openGate()
        await chat.waitForReply()
        XCTAssertNil(chat.error)
        XCTAssertNil(chat.pendingPrompt)
        let streamed = OpenAIChatStub.streamedMarkdown.joined()
        XCTAssertEqual(chat.transcript.last, .init(role: .assistant, text: streamed))
        let finished = transcriptReply(try XCTUnwrap(chat.transcript.last))
        XCTAssertEqual(finished.markdown, streamed)
        XCTAssertNil(finished.status)
        assertFormatted(streamed, blocks: [.paragraph("Here is **bold** text:"), .bullet("one"), .bullet("two"),
                                           .code(language: "swift", code: "let x = 1")], bold: ["bold"])
        XCTAssertEqual(OpenAIChatStub.requests.last?.authorization, "Bearer gated-key")

        // A completed (non-streaming) reply, sent with the earlier turns.
        let completed = ChattaSettings.OpenAICompatible(baseURL: "https://provider.example/completed/v1", model: "test-model")
        chat.draft = "Second prompt"
        chat.send(completed)
        await chat.waitForReply()
        XCTAssertNil(chat.error)
        XCTAssertEqual(chat.transcript.count, 4)
        let reply = transcriptReply(try XCTUnwrap(chat.transcript.last))
        XCTAssertEqual(reply.markdown, OpenAIChatStub.completedMarkdown)
        XCTAssertNil(reply.status)
        assertFormatted(reply.markdown, blocks: [.heading(level: 1, text: "Done"),
                                                 .paragraph("A *completed* reply with `code`.")])
        let sent = try XCTUnwrap(OpenAIChatStub.requests.last?.body)
        let sentMessages = try XCTUnwrap((JSONSerialization.jsonObject(with: sent) as? [String: Any])?["messages"] as? [[String: String]])
        XCTAssertEqual(sentMessages.map { $0["content"] ?? "" }, ["Show me *markdown*", streamed, "Second prompt"])
        // No key for this endpoint: none is sent, not even the other endpoint's.
        XCTAssertNil(OpenAIChatStub.requests.last?.authorization)

        // Double-click and Copy Markdown put the exact raw Markdown on the pasteboard as plain text.
        let pasteboard = NSPasteboard(name: .init("ting-test-openai-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        for (text, trigger) in [(streamed, ChatReplyCopyTrigger.doubleClick), (streamed, .copyMarkdown),
                                (OpenAIChatStub.completedMarkdown, .doubleClick),
                                (OpenAIChatStub.completedMarkdown, .copyMarkdown)] {
            pasteboard.clearContents()
            pasteboard.setString("stale", forType: .string)
            let turn = try XCTUnwrap(chat.transcript.last { $0.text == text })
            XCTAssertTrue(transcriptReply(turn, pasteboard: pasteboard).view.copy(trigger))
            XCTAssertEqual(pasteboard.string(forType: .string), text)
            XCTAssertTrue(Set(pasteboard.types ?? []).isSubset(of: [.string, .init("NSStringPboardType")]))
        }

        // ↑/↓ recall, as in the ACP chat.
        XCTAssertEqual(chat.history.entries, ["Show me *markdown*", "Second prompt"])
        chat.draft = "typing"
        XCTAssertFalse(chat.recallPreviousPrompt())
        XCTAssertEqual(chat.draft, "typing")
        XCTAssertFalse(chat.recallNextPrompt())
        XCTAssertEqual(chat.draft, "typing")
        chat.draft = "  "
        XCTAssertTrue(chat.recallPreviousPrompt())
        XCTAssertEqual(chat.draft, "Second prompt")
        XCTAssertTrue(chat.recallPreviousPrompt())
        XCTAssertEqual(chat.draft, "Show me *markdown*")
        XCTAssertFalse(chat.recallPreviousPrompt())
        XCTAssertEqual(chat.draft, "Show me *markdown*")
        XCTAssertTrue(chat.recallNextPrompt())
        XCTAssertEqual(chat.draft, "Second prompt")
        XCTAssertTrue(chat.recallNextPrompt())
        XCTAssertEqual(chat.draft, "  ")
        XCTAssertFalse(chat.recallNextPrompt())

        // Network errors: three different diagnostics in the transcript, and the prompt back in the composer.
        let failures: [(String, String)] = [
            ("https://provider.example/refused/v1",
             "provider.example refused the connection. Check that the model server is running and listens on that port. (URLError -1004)"),
            ("https://provider.example/timeout/v1",
             "provider.example did not answer in time. Check that the server is up and reachable, then send again. (URLError -1001)"),
            ("http://studio.local:11434/denied/v1",
             "SwiftKey may not reach studio.local:11434 on your local network. Allow SwiftKey in System Settings › Privacy & Security › Local Network, then send again. (URLError -1009)"),
        ]
        var shown: [String] = []
        for (baseURL, message) in failures {
            chat.draft = "Ping \(baseURL)"
            chat.send(.init(baseURL: baseURL, model: "test-model"))
            await chat.waitForReply()
            XCTAssertEqual(chat.error, message)
            XCTAssertEqual(chat.draft, "Ping \(baseURL)")
            XCTAssertEqual(chat.transcript.count, 4)
            shown.append(chat.error ?? "")
        }
        XCTAssertEqual(Set(shown).count, 3)
    }

    /// Save Connection: keys belong to one endpoint, and a failed step changes nothing.
    @MainActor
    func testSaveConnectionScopesKeysToEndpointsAndRollsBackFailures() async throws {
        _ = NSApplication.shared
        OpenAIChatStub.reset()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ting-openai-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
            try? FileManager.default.removeItem(at: dir)
        }
        let configURL = dir.appendingPathComponent("config.json")
        let urlSession = mockProviderSession()
        defer { urlSession.invalidateAndCancel() }
        let credentials = FlakyOpenAICredentials()
        let model = AppModel(presentsWindows: false, store: ConfigStore(url: configURL),
                             openAIChat: OpenAIChatSession(credentials: credentials, urlSession: urlSession))
        model.reload()
        let chat = model.chatta.openAIChat
        XCTAssertIdentical(chat.credentials, credentials)
        func account(_ url: String) throws -> String { try OpenAIChatEndpoint(url).credentialAccount }
        func onDisk() -> ChattaSettings.OpenAICompatible? {
            guard case .success(let config) = ConfigStore(url: configURL).load() else { return nil }
            return config.chatta.openAICompatible
        }
        func send() async throws -> String? {
            chat.draft = "hello"
            chat.send(model.config.chatta.openAICompatible)
            await chat.waitForReply()
            XCTAssertNil(chat.error)
            return OpenAIChatStub.requests.last?.authorization
        }

        // First save, then the same endpoint spelled differently with a blank key: the key stays.
        let a = "http://localhost:11434/v1"
        try model.saveOpenAIConnection(baseURL: " http://LOCALHOST:11434/v1/ ", model: "m1", apiKey: " key-a ")
        XCTAssertEqual(model.config.chatta.openAICompatible, .init(baseURL: a, model: "m1"))
        XCTAssertEqual(credentials.keys, [try account(a): "key-a"])
        try model.saveOpenAIConnection(baseURL: "http://localhost:11434/v1/chat/completions", model: "m2", apiKey: "")
        XCTAssertEqual(onDisk(), .init(baseURL: a, model: "m2"))
        XCTAssertEqual(credentials.keys, [try account(a): "key-a"])
        XCTAssertTrue(try model.openAIConnectionHasKey())

        // Another endpoint with a new key: the old key goes, the new endpoint uses only its own.
        let b = "https://provider.example/b/v1"
        try model.saveOpenAIConnection(baseURL: b, model: "m", apiKey: "key-b")
        XCTAssertEqual(credentials.keys, [try account(b): "key-b"])
        let sent1 = try await send()
        XCTAssertEqual(sent1, "Bearer key-b")

        // Another endpoint with a blank key field: its own saved key, never the previous one.
        let c = "https://provider.example/c/v1"
        credentials.keys[try account(c)] = "key-c"
        try model.saveOpenAIConnection(baseURL: c, model: "m", apiKey: "")
        XCTAssertEqual(credentials.keys, [try account(c): "key-c"])
        let sent2 = try await send()
        XCTAssertEqual(sent2, "Bearer key-c")
        let d = "https://provider.example/d/v1"
        try model.saveOpenAIConnection(baseURL: d, model: "m", apiKey: "")
        XCTAssertEqual(credentials.keys, [:])
        XCTAssertFalse(try model.openAIConnectionHasKey())
        let anonymous = try await send()
        XCTAssertNil(anonymous)

        // From C with its key, every failed save leaves C usable and E's own key in place.
        try model.saveOpenAIConnection(baseURL: c, model: "m", apiKey: "key-c")
        let e = "https://provider.example/e/v1"
        credentials.keys[try account(e)] = "key-e-old"
        let before = credentials.keys
        let connectionC = ChattaSettings.OpenAICompatible(baseURL: c, model: "m")
        func assertUnchanged(file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertEqual(model.config.chatta.openAICompatible, connectionC, file: file, line: line)
            XCTAssertEqual(onDisk(), connectionC, file: file, line: line)
            XCTAssertEqual(model.chatta.openAIConnection, connectionC, file: file, line: line)
            XCTAssertEqual(credentials.keys, before, file: file, line: line)
        }

        // The config cannot be written (its folder is read-only).
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir.path)
        XCTAssertThrowsError(try model.saveOpenAIConnection(baseURL: e, model: "m", apiKey: "key-e-new")) {
            XCTAssertTrue($0.localizedDescription.hasPrefix("Cannot save"), $0.localizedDescription)
        }
        assertUnchanged()
        XCTAssertThrowsError(try model.saveOpenAIConnection(baseURL: e, model: "m", apiKey: ""))
        assertUnchanged()
        XCTAssertThrowsError(try model.saveOpenAIConnection(baseURL: c, model: "m-next", apiKey: "key-c-new"))
        assertUnchanged()
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)

        // The new key cannot be written.
        credentials.failWrites = true
        XCTAssertThrowsError(try model.saveOpenAIConnection(baseURL: e, model: "m", apiKey: "key-e-new"))
        assertUnchanged()
        credentials.failWrites = false

        // The old key cannot be removed.
        credentials.failRemovals = true
        XCTAssertThrowsError(try model.saveOpenAIConnection(baseURL: e, model: "m", apiKey: "key-e-new"))
        assertUnchanged()
        XCTAssertThrowsError(try model.saveOpenAIConnection(baseURL: e, model: "m", apiKey: ""))
        assertUnchanged()
        credentials.failRemovals = false
        let sent3 = try await send()
        XCTAssertEqual(sent3, "Bearer key-c")
        XCTAssertEqual(OpenAIChatStub.requests.last?.url.absoluteString, "https://provider.example/c/v1/chat/completions")
    }

    private func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [OpenAIChatStub.self]
        return URLSession(configuration: configuration)
    }

    private func complete(
        _ route: String, using session: URLSession, onText: @MainActor (String) -> Void
    ) async throws -> String {
        let endpoint = try OpenAIChatEndpoint("https://provider.example/\(route)")
        let request = try OpenAIChatClient.request(endpoint: endpoint, model: "test", key: "test-key", messages: [])
        return try await OpenAIChatClient.complete(request, using: session, onText: onText)
    }
}

/// The mock provider: a reply per first path component of the URL, and a log of what it received.
final class OpenAIChatStub: URLProtocol {
    struct Received: Sendable {
        let url: URL
        let authorization: String?
        let body: Data?
    }

    static let streamedMarkdown = ["Here is **bold** text:\n\n", "- one\n- two\n\n```swift\nlet x = 1\n```\n"]
    static let completedMarkdown = "# Done\n\nA *completed* reply with `code`.\n"

    private static let lock = NSLock()
    nonisolated(unsafe) private static var received: [Received] = []
    nonisolated(unsafe) private static var gate = DispatchSemaphore(value: 0)

    static var requests: [Received] { lock.withLock { received } }

    static func reset() {
        lock.withLock {
            received = []
            gate = DispatchSemaphore(value: 0)
        }
    }

    /// Lets the `gated` reply send the rest of its stream.
    static func openGate() { lock.withLock { gate }.signal() }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    static func dataLine(_ delta: String, finish: String? = nil) -> String {
        let choice: [String: Any] = ["delta": ["content": delta], "finish_reason": finish ?? NSNull()]
        let json = try! JSONSerialization.data(withJSONObject: ["choices": [choice]])
        return "data: " + String(decoding: json, as: UTF8.self) + "\n\n"
    }

    override func startLoading() {
        guard let url = request.url else { return }
        let body = request.httpBody ?? request.httpBodyStream.map { stream -> Data in
            stream.open()
            defer { stream.close() }
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                guard count > 0 else { break }
                data.append(buffer, count: count)
            }
            return data
        }
        Self.lock.withLock {
            Self.received.append(.init(url: url, authorization: request.value(forHTTPHeaderField: "Authorization"), body: body))
        }
        let route = url.pathComponents.dropFirst().first
        switch route {
        case "redirect":
            let target = URL(string: "https://other.example/json/chat/completions")!
            let response = HTTPURLResponse(url: url, statusCode: 307, httpVersion: nil,
                                           headerFields: ["Location": target.absoluteString])!
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: target), redirectResponse: response)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
            return
        case "refused":
            client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
            return
        case "timeout":
            client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
            return
        case "denied":
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        case "gated":
            send(status: 200, streaming: true, body: Self.dataLine(Self.streamedMarkdown[0]), finish: false)
            let gate = Self.lock.withLock { Self.gate }
            let client = client
            DispatchQueue.global().async { [self] in
                _ = gate.wait(timeout: .now() + 10)
                let rest = Self.dataLine(Self.streamedMarkdown[1], finish: "stop") + "data: [DONE]\n\n"
                client?.urlProtocol(self, didLoad: Data(rest.utf8))
                client?.urlProtocolDidFinishLoading(self)
            }
            return
        default:
            break
        }

        let streamStart = #"data: {"choices":[{"delta":{"content":"Hello"},"finish_reason":null}]}"# + "\r\n\r\n"
        let streamEnd = #"data: {"choices":[{"delta":{"content":", world"},"finish_reason":"stop"}]}"# + "\n\ndata: [DONE]\n\n"
        switch route {
        case "stream": send(status: 200, streaming: true, body: streamStart + streamEnd)
        case "truncated": send(status: 200, streaming: true, body: streamStart)
        case "auth": send(status: 401, streaming: false, body: "{}")
        case "completed":
            let json = try! JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": Self.completedMarkdown]]]])
            send(status: 200, streaming: false, body: String(decoding: json, as: UTF8.self))
        default: send(status: 200, streaming: false, body: #"{"choices":[{"message":{"content":"JSON reply"}}]}"#)
        }
    }

    private func send(status: Int, streaming: Bool, body: String, finish: Bool = true) {
        guard let url = request.url else { return }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil,
                                       headerFields: ["Content-Type": streaming ? "text/event-stream" : "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        if finish { client?.urlProtocolDidFinishLoading(self) }
    }

    override func stopLoading() {}
}

/// Credentials in memory that can fail on demand, as a locked or broken Keychain does.
final class FlakyOpenAICredentials: OpenAIChatCredentialStore {
    struct Failure: LocalizedError { var errorDescription: String? { "Keychain refused the change." } }

    var keys: [String: String]
    var failWrites = false
    var failRemovals = false

    init(_ keys: [String: String] = [:]) { self.keys = keys }

    func key(for endpoint: OpenAIChatEndpoint) throws -> String? { keys[endpoint.credentialAccount] }

    func setKey(_ key: String, for endpoint: OpenAIChatEndpoint) throws {
        if failWrites { throw Failure() }
        keys[endpoint.credentialAccount] = key
    }

    func removeKey(for endpoint: OpenAIChatEndpoint) throws {
        if failRemovals { throw Failure() }
        keys[endpoint.credentialAccount] = nil
    }
}

func mockProviderSession() -> URLSession {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [OpenAIChatStub.self]
    return URLSession(configuration: configuration)
}

/// The reply the transcript shows for `turn`, built by the view's own code, with its Markdown source.
@MainActor
func transcriptReply(_ turn: OpenAIChatSession.Turn, model: String = "test-model",
                     pasteboard: NSPasteboard = .general) -> (view: ChatReply, markdown: String, status: String?) {
    let view = OpenAIChatView.reply(turn, model: model, pasteboard: pasteboard)
    return (view, view.markdown, view.status)
}

/// The reply is shown as Markdown: blocks and inline styles, not the raw marker characters.
func assertFormatted(_ markdown: String, blocks expected: [ChatMarkdownBlock], bold: [String] = [],
                     file: StaticString = #filePath, line: UInt = #line) {
    let blocks = ChatMarkdownBlock.parse(markdown)
    XCTAssertEqual(blocks, expected, file: file, line: line)
    var strong: [String] = []
    for block in blocks {
        let text: String
        switch block {
        case .paragraph(let value), .bullet(let value): text = value
        case .heading(_, let value): text = value
        default: continue
        }
        let inline = ChatMarkdownView.inlineMarkdown(text)
        XCTAssertFalse(String(inline.characters).contains("**"), file: file, line: line)
        strong += inline.runs.filter { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true }
            .map { String(inline[$0.range].characters) }
    }
    XCTAssertEqual(strong, bold, file: file, line: line)
}

/// Waits on the main actor until `condition` holds (at most 5 s).
@MainActor
func waitUntil(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
    for _ in 0..<500 where !condition() {
        try? await Task.sleep(for: .milliseconds(10))
    }
    XCTAssertTrue(condition(), "timed out", file: file, line: line)
}
