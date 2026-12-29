import BobukCore
// Loads the title and icon of a copied web page, or the size of a copied image link, when
// Settings › clipbawd allows it. One plain GET: no cookies, no cache, no scripts, no
// credentials, never a local network address, and only a few bytes of each answer.
import CFNetwork
import Foundation
import ImageIO
import SwiftKeyCore

final class LinkPreviewFetcher: Sendable {
    /// Bytes of an image link that are loaded; a bigger image only shows its link.
    static let imageLimit = 8 * 1024 * 1024
    /// Bytes of a favicon.
    static let iconLimit = 256 * 1024
    static let timeout: TimeInterval = 6

    // getaddrinfo cannot be interrupted. Bound the number of blocked workers even if
    // the system resolver hangs while new links are copied.
    private static let workers: OperationQueue = {
        let queue = OperationQueue()
        queue.qualityOfService = .utility
        queue.maxConcurrentOperationCount = 4
        return queue
    }()

    private let requestTimeout: TimeInterval
    private let resolve: @Sendable (String) -> [String]
    private let run: @Sendable (ChildProcessRequest, ChildProcessCancel) -> ChildProcessOutcome

    init(requestTimeout: TimeInterval = LinkPreviewFetcher.timeout * 2,
         resolve: @escaping @Sendable (String) -> [String] = { LinkPreviewFetcher.addresses($0) },
         run: @escaping @Sendable (ChildProcessRequest, ChildProcessCancel) -> ChildProcessOutcome = {
             ChildProcess.runBlocking($0, cancel: $1)
         }) {
        self.requestTimeout = requestTimeout
        self.resolve = resolve
        self.run = run
    }

    func preview(for link: String) async -> ClipLinkPreview {
        guard let url = ClipLinkPolicy.fetchableURL(link) else {
            return ClipLinkPreview(state: .failed("SwiftKey loads only public http and https links."))
        }
        do {
            let (data, response) = try await load(url, limit: Self.imageLimit, htmlLimit: ClipHTMLHead.readLimit)
            let type = response.mimeType?.lowercased() ?? ""
            let base = response.url ?? url
            if type.hasPrefix("image/") {
                guard let info = Self.imageInfo(data, mimeType: type) else {
                    return ClipLinkPreview(state: .failed("The image cannot be shown."))
                }
                let icon = try await favicon(ClipHTMLHead.parse(Data(), base: base).icon)
                return ClipLinkPreview(state: .done, icon: icon, image: info, imageData: data)
            }
            guard type == "text/html" || type == "application/xhtml+xml" else {
                return ClipLinkPreview(state: .failed("Not a web page or an image (\(type.isEmpty ? "no type" : type))."))
            }
            let head = ClipHTMLHead.parse(data, base: base)
            return ClipLinkPreview(state: .done, title: head.title, icon: try await favicon(head.icon))
        } catch let error as FetchError {
            return ClipLinkPreview(state: .failed(error.message))
        } catch {
            return ClipLinkPreview(state: .failed((error as NSError).localizedDescription))
        }
    }

    private struct FetchError: Error {
        var message: String
    }

    private func load(_ url: URL, limit: Int, htmlLimit: Int) async throws -> (Data, HTTPURLResponse) {
        let deadline = Date().addingTimeInterval(requestTimeout)
        var target = url
        for _ in 0...5 {
            try Task.checkCancellation()
            let (data, response) = try await fetch(target, limit: limit, htmlLimit: htmlLimit, deadline: deadline)
            try Task.checkCancellation()
            if (200..<300).contains(response.statusCode) { return (data, response) }
            guard [301, 302, 303, 307, 308].contains(response.statusCode),
                  let location = response.value(forHTTPHeaderField: "Location"),
                  let next = URL(string: location, relativeTo: target)?.absoluteURL,
                  let allowed = ClipLinkPolicy.fetchableURL(next.absoluteString) else {
                throw FetchError(message: "The site answered \(response.statusCode).")
            }
            target = allowed
        }
        throw URLError(.httpTooManyRedirects)
    }

    /// Wake the caller on timeout or cancellation without waiting for a blocked resolver.
    /// A late worker sees the cancellation before spawning curl and its result is discarded.
    private func fetch(_ url: URL, limit: Int, htmlLimit: Int, deadline: Date) async throws -> (Data, HTTPURLResponse) {
        let cancel = ChildProcessCancel()
        let (stream, result) = AsyncThrowingStream<(Data, HTTPURLResponse), Error>.makeStream()
        let timeout = DispatchWorkItem {
            cancel.cancel()
            result.finish(throwing: URLError(.timedOut))
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + max(0, deadline.timeIntervalSinceNow), execute: timeout)
        defer {
            timeout.cancel()
            cancel.cancel()
        }
        Self.workers.addOperation { [self] in
            do {
                result.yield(try get(url, limit: limit, htmlLimit: htmlLimit, deadline: deadline, cancel: cancel))
                result.finish()
            } catch {
                result.finish(throwing: error)
            }
        }
        var iterator = stream.makeAsyncIterator()
        guard let response = try await iterator.next() else { throw CancellationError() }
        return response
    }

    private func get(_ url: URL, limit: Int, htmlLimit: Int, deadline: Date,
                     cancel: ChildProcessCancel) throws -> (Data, HTTPURLResponse) {
        guard !cancel.isCancelled else { throw CancellationError() }
        guard deadline.timeIntervalSinceNow > 0 else { throw URLError(.timedOut) }
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = parts.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let rawHost = url.host(percentEncoded: true)?.lowercased(),
              parts.percentEncodedPath.isEmpty || parts.percentEncodedPath.hasPrefix("/") else { throw URLError(.badURL) }
        let host = rawHost.hasSuffix(".") ? String(rawHost.dropLast()) : rawHost
        guard ClipLinkPolicy.isPublicHost(host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))) else {
            throw URLError(.badURL)
        }
        let port = parts.port ?? (scheme == "https" ? 443 : 80)
        guard (1...65535).contains(port) else { throw URLError(.badURL) }
        var arguments = ["--disable", "--noproxy", "*", "--proto", "=http,https", "--globoff", "--silent",
                         "--http1.1", "--include", "--no-buffer", "--connect-timeout", String(Self.timeout),
                         "--user-agent", "SwiftKey link preview", "--header", "Accept: text/html, image/*;q=0.9"]
        if let pin = try resolveEntry(host: host, port: port) { arguments += ["--resolve", pin] }
        // Never put clipboard paths or query tokens in argv. No config escapes or extra lines.
        let urlHost = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        let authority = urlHost + (parts.port.map { ":\($0)" } ?? "")
        let link = "\(scheme)://\(authority)" + parts.percentEncodedPath + (parts.percentEncodedQuery.map { "?" + $0 } ?? "")
        guard link.utf8.allSatisfy({ (33...126).contains($0) }), !link.contains("\""), !link.contains("\\") else {
            throw URLError(.badURL)
        }
        let remaining = deadline.timeIntervalSinceNow
        guard remaining > 0 else { throw URLError(.timedOut) }
        guard !cancel.isCancelled else { throw CancellationError() }
        let transfer = Transfer(url: url, limit: limit, htmlLimit: htmlLimit)
        let request = ChildProcessRequest(
            executable: "/usr/bin/curl", arguments: arguments + ["--config", "-"], environment: [:],
            stdin: Data("url = \"\(link)\"\n".utf8), timeLimit: remaining, outputLimit: 0,
            onStdout: { chunk in
                if !cancel.isCancelled, transfer.shouldStop(after: chunk) { cancel.cancel() }
            })
        let outcome = run(request, cancel)
        // Once we deliberately stop at a header or body limit, curl's exit may
        // race cancellation. A real timeout or a failed partial transfer still fails.
        if outcome.end == .timedOut && !transfer.stopped { throw URLError(.timedOut) }
        guard let response = transfer.response, outcome.end == .exited(0) || transfer.stopped else {
            throw URLError(.badServerResponse)
        }
        if transfer.tooBig { throw FetchError(message: "Too big to preview.") }
        return (transfer.body, response)
    }

    private func favicon(_ url: URL?) async throws -> Data? {
        guard let url, let allowed = ClipLinkPolicy.fetchableURL(url.absoluteString) else { return nil }
        let result = try? await load(allowed, limit: Self.iconLimit, htmlLimit: 0)
        try Task.checkCancellation()
        guard let (data, response) = result,
              response.mimeType?.lowercased().hasPrefix("image/") == true || allowed.path.hasSuffix(".ico"),
              CGImageSourceCreateWithData(data as CFData, nil).map({ CGImageSourceGetCount($0) > 0 }) == true
        else { return nil }
        return data
    }

    static func imageInfo(_ data: Data, mimeType: String) -> ClipImageInfo? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return nil }
        let subtype = mimeType.split(separator: "/").last.map(String.init) ?? ""
        let format = subtype.replacingOccurrences(of: "x-", with: "").replacingOccurrences(of: "+xml", with: "").uppercased()
        return ClipImageInfo(width: width, height: height, format: format, byteCount: data.count)
    }

    /// runBlocking delivers stdout synchronously on the calling thread. Its outputLimit only
    /// bounds retained output, so stop the process itself once we have enough bytes.
    private final class Transfer: @unchecked Sendable {
        let url: URL
        let limit: Int
        let htmlLimit: Int
        var response: HTTPURLResponse?
        var body = Data()
        var stopped = false
        var tooBig = false
        private var headers = Data()
        private var offset = 0

        init(url: URL, limit: Int, htmlLimit: Int) {
            self.url = url
            self.limit = limit
            self.htmlLimit = htmlLimit
        }

        func shouldStop(after chunk: Data) -> Bool {
            var bytes = chunk
            if response == nil {
                var search = max(offset, headers.count - 3)
                headers.append(chunk)
                while response == nil {
                    guard let end = headers.range(of: Data("\r\n\r\n".utf8), in: search..<headers.count)?.upperBound else {
                        return headers.count >= 64 * 1024
                    }
                    guard end <= 64 * 1024, let parsed = parse(headers[offset..<end]) else { return true }
                    // Informational headers (e.g. 103 Early Hints) precede the real response.
                    if (100..<200).contains(parsed.statusCode), parsed.statusCode != 101 {
                        offset = end
                        search = end
                        continue
                    }
                    response = parsed
                    bytes = headers.dropFirst(end)
                    headers = Data()
                }
            }
            guard let response else { return true }
            if (200..<300).contains(response.statusCode) {
                let html = response.mimeType?.lowercased().contains("html") == true
                let cap = html ? htmlLimit : limit
                body.append(bytes.prefix(cap - body.count))
                tooBig = !html && (response.expectedContentLength > Int64(cap) || body.count >= cap)
                if !tooBig && body.count < cap { return false }
            }
            stopped = true
            return true
        }

        private func parse(_ data: Data) -> HTTPURLResponse? {
            let message = CFHTTPMessageCreateEmpty(nil, false).takeRetainedValue()
            let valid = data.withUnsafeBytes {
                CFHTTPMessageAppendBytes(message, $0.bindMemory(to: UInt8.self).baseAddress!, data.count)
            }
            guard valid, CFHTTPMessageIsHeaderComplete(message) else { return nil }
            let fields = CFHTTPMessageCopyAllHeaderFields(message)?.takeRetainedValue() as? [String: String]
            return HTTPURLResponse(url: url, statusCode: CFHTTPMessageGetResponseStatusCode(message),
                                   httpVersion: nil, headerFields: fields)
        }
    }

    /// Only unambiguous literals are already pinned. For names, use exactly the same ASCII
    /// authority in the URL and curl's DNS cache; the URL still controls Host, SNI and trust.
    private func resolveEntry(host: String, port: Int) throws -> String? {
        let literal = host.hasPrefix("[") && host.hasSuffix("]") ? String(host.dropFirst().dropLast()) : host
        if Self.publicAddress(literal) { return nil }

        // Exclude alternate numeric spellings and curl's special --resolve syntax.
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard host.utf8.count <= 253, labels.last?.first?.isLetter == true,
              labels.allSatisfy({ label in
                  (1...63).contains(label.count) && label.first != "-" && label.last != "-" &&
                      label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
              }) else { throw URLError(.badURL) }
        let addresses = resolve(host)
        guard !addresses.isEmpty, addresses.allSatisfy(Self.publicAddress) else {
            throw FetchError(message: "The link did not resolve exclusively to supported public addresses.")
        }
        let pins = addresses.map { $0.contains(":") ? "[\($0)]" : $0 }.joined(separator: ",")
        return "\(host):\(port):\(pins)"
    }

    private static func publicAddress(_ address: String) -> Bool {
        guard ClipLinkPolicy.isPublicHost(address), !address.utf8.contains(0) else { return false }
        if let octets = ClipLinkPolicy.ipv4(address) {
            // curl can interpret leading zeroes as octal.
            return octets.map(String.init).joined(separator: ".") == address
        }
        var v6 = in6_addr()
        return inet_pton(AF_INET6, address, &v6) == 1
    }

    private static func addresses(_ host: String) -> [String] {
        var hints = addrinfo()
        hints.ai_socktype = SOCK_STREAM
        var result: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &result) == 0, let first = result else { return [] }
        defer { freeaddrinfo(first) }
        var addresses: [String] = []
        for info in sequence(first: first, next: { $0.pointee.ai_next }) {
            var name = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(info.pointee.ai_addr, info.pointee.ai_addrlen, &name, socklen_t(name.count), nil, 0, NI_NUMERICHOST) == 0
            else { return [] }
            addresses.append(String(decoding: name.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self))
        }
        return addresses
    }
}
