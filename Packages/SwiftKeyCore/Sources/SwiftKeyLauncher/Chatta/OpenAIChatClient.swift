import BobukCore
import BobukSystem
import Foundation
import Network

struct OpenAIChatEndpoint {
    let baseURL: URL
    let completionsURL: URL

    init(_ input: String) throws {
        let input = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var parts = URLComponents(string: input, encodingInvalidCharacters: false),
              let scheme = parts.scheme?.lowercased(),
              let host = parts.host?.lowercased(), !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              scheme == "https" || (scheme == "http" && Self.isLocalAddress(host))
        else { throw OpenAIChatError.invalidURL }

        parts.scheme = scheme
        parts.host = host
        if let port = parts.port {
            guard (1...65535).contains(port) else { throw OpenAIChatError.invalidURL }
            if port == (scheme == "https" ? 443 : 80) { parts.port = nil }
        }
        let suffix = "/chat/completions"
        var path = parts.percentEncodedPath
        while path.hasSuffix("/") { path.removeLast() }
        if path.hasSuffix(suffix) { path.removeLast(suffix.count) }
        parts.percentEncodedPath = path
        guard let base = parts.url else { throw OpenAIChatError.invalidURL }
        parts.percentEncodedPath += suffix
        guard let completions = parts.url else { throw OpenAIChatError.invalidURL }
        baseURL = base
        completionsURL = completions
    }

    /// True for hosts that may use plain HTTP: loopback, private and link-local addresses, and
    /// Bonjour `.local` names (`studio.local`). Everything else must use HTTPS.
    static func isLocalAddress(_ host: String) -> Bool {
        let host = host.lowercased()
        if host == "localhost" { return true }
        if host.hasSuffix(".local"), host.count > ".local".count { return true }
        if let address = IPv4Address(host) {
            let bytes = address.rawValue
            return bytes[0] == 127 || bytes[0] == 10
                || (bytes[0] == 172 && (16...31).contains(bytes[1]))
                || (bytes[0] == 192 && bytes[1] == 168)
                || (bytes[0] == 169 && bytes[1] == 254)
        }
        let literal = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        guard let address = IPv6Address(literal) else { return false }
        let bytes = address.rawValue
        return address == .loopback
            || bytes[0] & 0xfe == 0xfc // fc00::/7 unique local
            || (bytes[0] == 0xfe && bytes[1] & 0xc0 == 0x80) // fe80::/10 link-local
    }

    /// This Mac itself: no Local Network permission is involved.
    static func isLoopback(_ host: String) -> Bool {
        if host == "localhost" { return true }
        if let address = IPv4Address(host) { return address.rawValue[0] == 127 }
        return IPv6Address(host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))) == .loopback
    }

    var credentialAccount: String { completionsURL.absoluteString }

    var credential: KeychainItem {
        KeychainItem(service: OpenAIChatKeychain.service, account: credentialAccount)
    }
}

/// Where Chatta keeps the API key of each endpoint, one item per normalized `completionsURL`.
/// Tests inject an in-memory store; the app uses the Keychain.
protocol OpenAIChatCredentialStore: AnyObject {
    func key(for endpoint: OpenAIChatEndpoint) throws -> String?
    func setKey(_ key: String, for endpoint: OpenAIChatEndpoint) throws
    func removeKey(for endpoint: OpenAIChatEndpoint) throws
}

/// Keys in memory only: Chatta without windows (tests) never touches the Keychain.
final class OpenAIChatMemoryCredentials: OpenAIChatCredentialStore {
    private(set) var keys: [String: String] = [:]

    init(_ keys: [String: String] = [:]) { self.keys = keys }

    func key(for endpoint: OpenAIChatEndpoint) throws -> String? { keys[endpoint.credentialAccount] }
    func setKey(_ key: String, for endpoint: OpenAIChatEndpoint) throws { keys[endpoint.credentialAccount] = key }
    func removeKey(for endpoint: OpenAIChatEndpoint) throws { keys[endpoint.credentialAccount] = nil }
}

final class OpenAIChatKeychain: OpenAIChatCredentialStore {
    static let service = "com.ameba.SwiftKey.chatta.openai"

    func key(for endpoint: OpenAIChatEndpoint) throws -> String? { try endpoint.credential.readString() }
    func setKey(_ key: String, for endpoint: OpenAIChatEndpoint) throws { try endpoint.credential.write(key) }
    func removeKey(for endpoint: OpenAIChatEndpoint) throws { try endpoint.credential.delete() }
}

enum OpenAIChatError: LocalizedError {
    case invalidURL, missingModel, invalidKey, invalidResponse, noText, interruptedStream
    case httpStatus(Int)

    var errorDescription: String? {
        switch self {
        case .invalidURL: "Use an HTTPS API base URL or an HTTP address on your private network. Leave credentials, queries, and fragments out of the URL."
        case .missingModel: "Enter the provider’s model ID in Settings › Chat."
        case .invalidKey: "The API key must be a single token without whitespace."
        case .invalidResponse: "The server returned an invalid Chat Completions response."
        case .noText: "The model returned no text."
        case .interruptedStream: "The response ended before the model finished. Try sending again."
        case .httpStatus(300...399): "The server redirected the request. Enter the final API base URL in Settings › Chat."
        case .httpStatus(401), .httpStatus(403): "The provider refused access. Check the API key and model permissions."
        case .httpStatus(404): "The provider could not find the API endpoint or model. Check the base URL and model ID."
        case .httpStatus(429): "The provider’s rate or usage limit was reached."
        case .httpStatus(let code): "The provider returned HTTP \(code)."
        }
    }

    /// The transcript message for an error of a chat request to `endpoint`: our own errors as they
    /// are, and the `URLError`s people hit with a model server on their network told apart.
    static func diagnostic(for error: Error, endpoint: OpenAIChatEndpoint) -> String {
        if let error = error as? OpenAIChatError, let text = error.errorDescription { return text }
        guard let error = error as? URLError else {
            return "Could not connect to the provider. Check the API URL and your connection."
        }
        let server = endpoint.serverName
        let code = "(URLError \(error.code.rawValue))"
        let host = endpoint.completionsURL.host?.lowercased() ?? ""
        let localNetwork = OpenAIChatEndpoint.isLocalAddress(host) && !OpenAIChatEndpoint.isLoopback(host)
        let prohibited = String(describing: (error as NSError).userInfo).localizedCaseInsensitiveContains("local network prohibited")
        switch error.code {
        case .notConnectedToInternet where localNetwork || prohibited:
            return "SwiftKey may not reach \(server) on your local network. Allow SwiftKey in System Settings › Privacy & Security › Local Network, then send again. \(code)"
        case .cannotConnectToHost:
            return "\(server) refused the connection. Check that the model server is running and listens on that port. \(code)"
        case .timedOut:
            return "\(server) did not answer in time. Check that the server is up and reachable, then send again. \(code)"
        default:
            return "Could not connect to \(server): \(error.localizedDescription) \(code)"
        }
    }
}

extension OpenAIChatEndpoint {
    /// `host:port` of the endpoint, as people type it.
    var serverName: String {
        guard let parts = URLComponents(url: completionsURL, resolvingAgainstBaseURL: false), let host = parts.host
        else { return completionsURL.absoluteString }
        let shown = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        return parts.port.map { "\(shown):\($0)" } ?? shown
    }
}

struct OpenAIChatClient {
    struct Message: Codable, Equatable {
        enum Role: String, Codable { case user, assistant }
        let role: Role
        let content: String
    }

    private struct Request: Encodable {
        let model: String
        let messages: [Message]
        let stream = true
    }

    private struct Reply: Decodable {
        struct Choice: Decodable {
            struct Content: Decodable {
                let content: String?
                let refusal: String?

                var text: String? { content ?? refusal }
            }

            let message: Content?
            let delta: Content?
            let finishReason: String?

            private enum CodingKeys: String, CodingKey {
                case message, delta
                case finishReason = "finish_reason"
            }
        }

        let choices: [Choice]
    }

    private final class RedirectBlocker: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }

    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }()

    static func validateKey(_ key: String) throws {
        guard key.utf8.allSatisfy({ (33...126).contains($0) }) else { throw OpenAIChatError.invalidKey }
    }

    static func request(
        endpoint: OpenAIChatEndpoint, model: String, key: String?, messages: [Message]
    ) throws -> URLRequest {
        let model = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else { throw OpenAIChatError.missingModel }
        var request = URLRequest(url: endpoint.completionsURL, timeoutInterval: 180)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream, application/json", forHTTPHeaderField: "Accept")
        if let key, !key.isEmpty {
            try validateKey(key)
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONEncoder().encode(Request(model: model, messages: messages))
        return request
    }

    static func complete(
        _ request: URLRequest,
        using session: URLSession = OpenAIChatClient.session,
        onText: @MainActor (String) -> Void
    ) async throws -> String {
        let (bytes, response) = try await session.bytes(for: request, delegate: RedirectBlocker())
        defer { bytes.task.cancel() }
        guard let response = response as? HTTPURLResponse else { throw OpenAIChatError.invalidResponse }
        guard (200..<300).contains(response.statusCode) else { throw OpenAIChatError.httpStatus(response.statusCode) }
        let decoder = JSONDecoder()
        let text: String
        if response.mimeType == "text/event-stream" {
            var received = ""
            var finished = false
            for try await line in bytes.lines where line.hasPrefix("data:") {
                let data = line.dropFirst(5)
                if data.trimmingCharacters(in: .whitespaces) == "[DONE]" {
                    finished = true
                    break
                }
                guard let reply = try? decoder.decode(Reply.self, from: Data(data.utf8)) else {
                    throw OpenAIChatError.invalidResponse
                }
                if let choice = reply.choices.first {
                    if let delta = choice.delta?.text, !delta.isEmpty {
                        received += delta
                        await onText(delta)
                    }
                    finished = finished || choice.finishReason != nil
                }
            }
            guard finished else { throw OpenAIChatError.interruptedStream }
            text = received
        } else {
            var body = Data()
            for try await byte in bytes { body.append(byte) }
            guard let reply = try? decoder.decode(Reply.self, from: body) else { throw OpenAIChatError.invalidResponse }
            text = reply.choices.first?.message?.text ?? ""
        }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw OpenAIChatError.noText }
        return text
    }
}
