import BobukCore
import Foundation
import SwiftKeyCore

/// Only the official GitHub gallery is fetched; browsing does not download any micro-app files.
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

    static func webURL(tingVersion: String) -> URL? {
        galleryURL(under: "https://github.com/bobuk-io/ting/tree", tingVersion: tingVersion)
    }

    static func rawURL(tingVersion: String) -> URL? {
        galleryURL(under: "https://raw.githubusercontent.com/bobuk-io/ting", tingVersion: tingVersion)
    }

    private static func galleryURL(under root: String, tingVersion: String) -> URL? {
        guard tingVersion.wholeMatch(of: #/[0-9]+\.[0-9]+\.[0-9]+/#) != nil else { return nil }
        return URL(string: "\(root)/v\(tingVersion)/docs/micro-apps/gallery/")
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

    static func index(tingVersion: String) async throws -> MicroAppGallery {
        let data = try await fetch("catalog.json", tingVersion: tingVersion, limit: MicroAppGallery.maxIndexSize)
        return try MicroAppGallery.decode(data)
    }

    static func review(_ listing: MicroAppGallery.Listing, tingVersion: String, maxTimeLimit: Int) async throws -> Review {
        let data = try await fetch(listing.fileName, tingVersion: tingVersion, limit: MicroAppChecker.maxFileSize)
        try Task.checkCancellation()
        return try Review(listing: listing, data: data, maxTimeLimit: maxTimeLimit)
    }

    private static func fetch(_ fileName: String, tingVersion: String, limit: Int) async throws -> Data {
        if let previewFolder = previewFolder ?? Bundle.main.resourceURL?.appendingPathComponent("micro-apps/gallery"), FileManager.default.fileExists(atPath: previewFolder.path) {
            let file = try FileHandle(forReadingFrom: previewFolder.appendingPathComponent(fileName))
            defer { try? file.close() }
            let data = try file.read(upToCount: limit + 1) ?? Data()
            guard data.count <= limit else { throw MicroAppGallery.Problem.tooLarge }
            return data
        }
        guard let directory = rawURL(tingVersion: tingVersion) else { throw URLError(.badURL) }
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
