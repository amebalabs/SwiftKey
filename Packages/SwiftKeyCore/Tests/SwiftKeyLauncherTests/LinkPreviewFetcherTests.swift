import BobukCore
import Foundation
import SwiftKeyCore
import XCTest
@testable import SwiftKeyLauncher

final class LinkPreviewFetcherTests: XCTestCase {
    // One preview runs its lookups and transfers serially. Inspect the log only after it returns.
    private final class Stub: @unchecked Sendable {
        var hosts: [String] = []
        var requests: [ChildProcessRequest] = []
        var stopped: [Bool] = []

        func preview(_ link: String = "https://example.org/", answers: [[String]] = [["8.8.8.8"]],
                     replies: [Data] = []) async -> ClipLinkPreview {
            let fetcher = LinkPreviewFetcher(resolve: { [self] host in
                hosts.append(host)
                XCTAssertFalse(Thread.isMainThread)
                guard hosts.count <= answers.count else { XCTFail("Unexpected DNS lookup for \(host)"); return [] }
                return answers[hosts.count - 1]
            }, run: { [self] request, cancel in
                requests.append(request)
                guard requests.count <= replies.count else { XCTFail("Unexpected GET"); return .init(end: .cancelled) }
                let reply = replies[requests.count - 1]
                // Split the header terminator across reads, as well as the body of larger replies.
                let split = reply.range(of: Data("\r\n\r\n".utf8))?.lowerBound ?? 0
                request.onStdout?(reply.prefix(split + 2))
                var rest = reply.dropFirst(split + 2)
                while !rest.isEmpty, !cancel.isCancelled {
                    request.onStdout?(Data(rest.prefix(16_384)))
                    rest = rest.dropFirst(16_384)
                }
                stopped.append(cancel.isCancelled)
                return .init(end: cancel.isCancelled ? .cancelled : .exited(0))
            })
            return await fetcher.preview(for: link)
        }

        var configs: [String] { requests.map { String(decoding: $0.stdin, as: UTF8.self) } }
        var pins: [String] {
            requests.compactMap { request in
                guard let index = request.arguments.firstIndex(of: "--resolve") else { return nil }
                return request.arguments.dropFirst(index + 1).first
            }
        }
    }

    private func redirect(_ location: String) -> Data {
        Data("HTTP/1.1 302 Found\r\nLocation: \(location)\r\n\r\n".utf8)
    }

    private func html(_ body: String) -> Data {
        Data("HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\n\r\n\(body)".utf8)
    }

    func testPinsEveryAddressWithoutChangingHTTPSAuthorityOrExposingURL() async throws {
        let stub = Stub()
        let link = "https://example.org:8443/private?token=secret%22%5C%0Aurl%3Dother#fragment"
        let result = await stub.preview(link, answers: [["8.8.8.8", "2606:4700:4700::1111"]], replies: [
            html("<title>Title</title><link rel=icon href='http://localhost/'>"),
        ])
        XCTAssertEqual(result.title, "Title")
        XCTAssertEqual(stub.hosts, ["example.org"])
        XCTAssertEqual(stub.pins, ["example.org:8443:8.8.8.8,[2606:4700:4700::1111]"])
        XCTAssertEqual(stub.configs, ["url = \"https://example.org:8443/private?token=secret%22%5C%0Aurl%3Dother\"\n"])
        let request = try XCTUnwrap(stub.requests.first)
        XCTAssertEqual(request.executable, "/usr/bin/curl")
        XCTAssertTrue(request.environment.isEmpty)
        XCTAssertEqual(Array(request.arguments.prefix(5)), ["--disable", "--noproxy", "*", "--proto", "=http,https"])
        XCTAssertEqual(Array(request.arguments.suffix(2)), ["--config", "-"])
        XCTAssertTrue(request.arguments.contains("--globoff"))
        for option in ["--location", "-L", "--insecure", "-k"] { XCTAssertFalse(request.arguments.contains(option)) }
        XCTAssertFalse(request.arguments.contains { $0.contains("private") || $0.contains("secret") })
        XCTAssertGreaterThan(request.timeLimit, 0)
        XCTAssertLessThanOrEqual(request.timeLimit, LinkPreviewFetcher.timeout * 2)
    }

    func testRevalidatesEveryHopAndResolvesRelativeIconAgainstFinalPage() async throws {
        let stub = Stub()
        let gif = try XCTUnwrap(Data(base64Encoded: "R0lGODlhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw=="))
        let result = await stub.preview(answers: [["8.8.8.8"], ["1.1.1.1"], ["8.8.4.4"], ["9.9.9.9"]], replies: [
            redirect("http://pages.org/blog/post"), html("<link rel=icon href='images/icon.gif'>"),
            redirect("../favicon.gif"), Data("HTTP/1.1 200 OK\r\nContent-Type: image/gif\r\n\r\n".utf8) + gif,
        ])
        XCTAssertEqual(result.icon, gif)
        XCTAssertEqual(stub.pins, ["example.org:443:8.8.8.8", "pages.org:80:1.1.1.1", "pages.org:80:8.8.4.4", "pages.org:80:9.9.9.9"])
        XCTAssertEqual(stub.configs, ["https://example.org/", "http://pages.org/blog/post", "http://pages.org/blog/images/icon.gif",
                                      "http://pages.org/blog/favicon.gif"].map { "url = \"\($0)\"\n" })
    }

    func testNoRequestForAmbiguousAuthoritiesOrUnsafeAnswers() async {
        for link in ["https://user:password@example.org/", "file:///tmp/a", "http://127.1/", "http://0177.0.0.1/",
                     "http://[::1]/", "http://example.org:65536/"] {
            let stub = Stub()
            _ = await stub.preview(link, answers: [])
            XCTAssertTrue(stub.requests.isEmpty, link)
        }
        let unsafe: [[String]] = [[], ["8.8.8.8", "10.1.2.3"], ["fe80::1"], ["::ffff:127.0.0.1"], ["other.org"], ["8.8.8.8,127.0.0.1"]]
        for answers in unsafe {
            let stub = Stub()
            _ = await stub.preview(answers: [answers])
            XCTAssertTrue(stub.requests.isEmpty)
        }
    }

    func testAbsoluteDNSNameAndEarlyStopBeforeCurlExit() async {
        let fetcher = LinkPreviewFetcher(resolve: { name in
            XCTAssertEqual(name, "example.org")
            return ["8.8.8.8"]
        }, run: { request, cancel in
            XCTAssertTrue(request.arguments.contains("example.org:443:8.8.8.8"))
            let head = "HTTP/1.1 200 OK\r\nContent-Type: text/html\r\n\r\n<title>OK</title><link rel=icon href='http://localhost/'>"
            request.onStdout?(Data(head.utf8) + Data(repeating: 32, count: ClipHTMLHead.readLimit))
            XCTAssertTrue(cancel.isCancelled)
            return .init(end: .exited(23))
        })
        let result = await fetcher.preview(for: "https://example.org./")
        XCTAssertEqual(result.title, "OK")
    }

    func testPublicLiteralsNeedNoDNS() async {
        for link in ["http://8.8.8.8/", "https://[2606:4700:4700::1111]:8443/"] {
            let stub = Stub()
            _ = await stub.preview(link, answers: [], replies: [Data("HTTP/1.1 404 Missing\r\n\r\n".utf8)])
            XCTAssertEqual(stub.configs, ["url = \"\(link)\"\n"])
            XCTAssertTrue(stub.hosts.isEmpty)
        }
    }

    func testRedirectPolicyAppliesToPageAndFavicon() async {
        for location in ["file:///tmp/a", "//user:pass@example.org/", "http://169.254.169.254/", "/again"] {
            let rebound = location == "/again" ? [["127.0.0.1"]] : []
            let page = Stub()
            let failed = await page.preview(answers: [["8.8.8.8"]] + rebound, replies: [redirect(location)])
            XCTAssertNotEqual(failed.state, .done)
            XCTAssertEqual(page.requests.count, 1)
            let icon = Stub()
            let result = await icon.preview(answers: [["8.8.8.8"], ["8.8.8.8"]] + rebound,
                                            replies: [html("<title>OK</title>"), redirect(location)])
            XCTAssertEqual(result.title, "OK")
            XCTAssertNil(result.icon)
            XCTAssertEqual(icon.requests.count, 2)
        }
    }

    func testRedirectLoopIsBounded() async {
        let stub = Stub()
        let result = await stub.preview(answers: Array(repeating: ["8.8.8.8"], count: 6),
                                        replies: Array(repeating: redirect("/loop"), count: 6))
        XCTAssertNotEqual(result.state, .done)
        XCTAssertEqual(stub.requests.count, 6)
    }

    func testStopsAtHTMLAndIconLimitsAndRejectsOversizeImages() async {
        let stub = Stub()
        let page = Data("HTTP/1.1 103 Early Hints\r\n\r\n".utf8) + html("<title>First</title>")
        let icon = Data("HTTP/1.1 200 OK\r\nContent-Type: image/png\r\n\r\n".utf8)
        let result = await stub.preview(answers: [["8.8.8.8"], ["8.8.8.8"]], replies: [
            page + Data(repeating: 32, count: ClipHTMLHead.readLimit * 2),
            icon + Data(repeating: 0, count: LinkPreviewFetcher.iconLimit * 2),
        ])
        XCTAssertEqual(result.title, "First")
        XCTAssertNil(result.icon)
        XCTAssertEqual(stub.stopped, [true, true])

        let image = Stub()
        let headers = "HTTP/1.1 200 OK\r\nContent-Type: image/png\r\nContent-Length: \(LinkPreviewFetcher.imageLimit + 1)\r\n\r\n"
        let failed = await image.preview(replies: [Data(headers.utf8)])
        XCTAssertEqual(failed.state, .failed("Too big to preview."))
        XCTAssertEqual(image.stopped, [true])
    }

    func testTimeoutReturnsWhileResolverIsBlocked() async {
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let fetcher = LinkPreviewFetcher(requestTimeout: 0.2, resolve: { _ in
            _ = release.wait(timeout: .now() + 5)
            return ["8.8.8.8"]
        }, run: { _, _ in
            XCTFail("A timed out lookup must not launch curl")
            return .init(end: .cancelled)
        })
        let start = Date()
        let preview = await fetcher.preview(for: "https://example.org/")
        XCTAssertLessThan(Date().timeIntervalSince(start), 3)
        XCTAssertEqual(preview.state, .failed(URLError(.timedOut).localizedDescription))
    }

    func testCancellationDuringLookupOrTransfer() async {
        for duringDNS in [true, false] {
            let started = expectation(description: duringDNS ? "lookup started" : "curl started")
            let release = DispatchSemaphore(value: 0)
            let pause: @Sendable () -> Void = {
                started.fulfill()
                _ = release.wait(timeout: .now() + 5)
            }
            let fetcher = LinkPreviewFetcher(resolve: { _ in
                if duringDNS { pause() }
                return ["8.8.8.8"]
            }, run: { _, cancel in
                XCTAssertFalse(duringDNS, "A cancelled lookup must not launch curl")
                if !duringDNS { pause() }
                XCTAssertTrue(cancel.isCancelled)
                return .init(end: .cancelled)
            })
            let task = Task { await fetcher.preview(for: "https://example.org/") }
            await fulfillment(of: [started], timeout: 3)
            let start = Date()
            task.cancel()
            let result = await task.value
            XCTAssertLessThan(Date().timeIntervalSince(start), 3)
            release.signal()
            XCTAssertNotEqual(result.state, .done)
        }
    }
}
