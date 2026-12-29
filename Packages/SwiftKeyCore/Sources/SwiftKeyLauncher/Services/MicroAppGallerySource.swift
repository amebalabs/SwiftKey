import BobukCore
import Foundation
import SwiftKeyCore

/// Prefer the bundle; only the matching SwiftKey release can supply missing resources.
enum MicroAppGallerySource {
    struct Review: Sendable {
        let listing: MicroAppGallery.Listing
        let data: Data
        let yaml: String

        init(listing: MicroAppGallery.Listing, data: Data, maxTimeLimit: Int) throws {
            self.listing = listing
            self.data = data
            yaml = try listing.validate(data, maxTimeLimit: maxTimeLimit)
        }
    }

    static var webURL: URL? { galleryURL(under: "https://github.com/amebalabs/SwiftKey/tree") }

    private static func galleryURL(under root: String) -> URL? {
        guard let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              version.wholeMatch(of: #/[0-9]+\.[0-9]+\.[0-9]+/#) != nil else { return nil }
        return URL(string: "\(root)/v\(version)/Packages/SwiftKeyCore/docs/micro-apps/gallery/")
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = 20
        return URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
    }()

    static var isPreview: Bool { previewFolder != nil }

    private static let previewFolder: URL? = {
        #if DEBUG
        if let path = ProcessInfo.processInfo.environment["TING_GALLERY_PREVIEW"], path.hasPrefix("/") {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        #endif
        return nil
    }()

    static func index() async throws -> MicroAppGallery {
        let data = try await fetch("catalog.json", limit: MicroAppGallery.maxIndexSize)
        return try MicroAppGallery.decode(data)
    }

    static func review(_ listing: MicroAppGallery.Listing, maxTimeLimit: Int) async throws -> Review {
        let data = try await fetch(listing.fileName, limit: MicroAppChecker.maxFileSize)
        try Task.checkCancellation()
        return try Review(listing: listing, data: data, maxTimeLimit: maxTimeLimit)
    }

    private static func fetch(_ fileName: String, limit: Int) async throws -> Data {
        if let previewFolder = previewFolder ?? Bundle.main.resourceURL?.appendingPathComponent("micro-apps/gallery"), FileManager.default.fileExists(atPath: previewFolder.path) {
            let file = try FileHandle(forReadingFrom: previewFolder.appendingPathComponent(fileName))
            defer { try? file.close() }
            let data = try file.read(upToCount: limit + 1) ?? Data()
            guard data.count <= limit else { throw MicroAppGallery.Problem.tooLarge }
            return data
        }
        guard let directory = galleryURL(under: "https://raw.githubusercontent.com/amebalabs/SwiftKey") else { throw URLError(.badURL) }
        let (bytes, response) = try await session.bytes(from: directory.appendingPathComponent(fileName))
        defer { bytes.task.cancel() }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        guard response.expectedContentLength <= Int64(limit) else { throw MicroAppGallery.Problem.tooLarge }
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else { throw MicroAppGallery.Problem.tooLarge }
            data.append(byte)
        }
        return data
    }

    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
}
