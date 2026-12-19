import BobukCore
import SwiftUI
import SwiftKeyCore

struct MicroAppGalleryView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var gallery: MicroAppGallery?
    @State private var query = ""
    @State private var catalogError: String?
    @State private var refresh = 0
    @State private var loadingReview: MicroAppGallery.Listing?
    @State private var review: MicroAppGallerySource.Review?
    @State private var installed: MicroAppGallery.Listing?
    @State private var installError: String?

    private let tingVersion: String

    init(tingVersion: String = "0.7.37") {
        self.tingVersion = tingVersion
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Micro-app Gallery").font(.title2.bold()).accessibilityAddTraits(.isHeader)
            Text(MicroAppGallerySource.isPreview ? "Local gallery preview — not from GitHub." : "From the Ting gallery, bundled with SwiftKey.")
                .foregroundStyle(.secondary)
            Text("Installing adds a file; it does not run it or grant approval.")
                .foregroundStyle(.secondary)
            if let installed {
                Text("Installed \(installed.title)").font(.headline)
                Text("Record a shortcut, or skip to set it later in Micro-apps. SwiftKey asks you to review new code on first run.")
                    .fixedSize(horizontal: false, vertical: true)
                MicroHotkeyCell(micro: installed.id)
                    .id(installed.id)
            } else if let review {
                reviewContent(review)
            } else {
                catalogContent
            }
            if let installError {
                Label(installError, systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(Color.accentColor).textSelection(.enabled)
            }
            HStack {
                if let url = MicroAppGallerySource.webURL(tingVersion: tingVersion) {
                    Link("View on GitHub", destination: url)
                }
                if installed == nil, review == nil, gallery != nil || catalogError != nil {
                    Button("Refresh") { refresh += 1 }.disabled(loadingReview != nil)
                }
                Spacer()
                if let review {
                    Button("Back to Gallery") {
                        self.review = nil
                        installError = nil
                    }
                    Button("Install") { install(review) }
                        .accessibilityLabel("Install \(review.listing.title)")
                } else {
                    if installed != nil { Button("Back to Gallery") { installed = nil } }
                    Button("Done") { dismiss() }
                }
            }
        }
        .padding(20)
        .frame(width: 560)
        .task(id: refresh) { await load() }
        .task(id: loadingReview?.id) {
            if let listing = loadingReview { await loadReview(listing) }
        }
    }

    private func reviewContent(_ review: MicroAppGallerySource.Review) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Review YAML for \(review.listing.title)")
                .font(.headline).accessibilityAddTraits(.isHeader)
            ScrollView([.vertical, .horizontal]) {
                Text(verbatim: review.yaml)
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(8)
            }
            .frame(height: 320)
        }
    }

    @ViewBuilder private var catalogContent: some View {
        if let gallery {
            if gallery.listings.isEmpty {
                Text("No micro-apps in the gallery yet.").foregroundStyle(.secondary)
            } else {
                TextField("Search micro-apps", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Search the Micro-app Gallery")
                galleryResults(gallery.matching(query))
            }
        } else if let catalogError {
            Label(catalogError, systemImage: "exclamationmark.triangle").foregroundStyle(Color.accentColor)
        } else {
            ProgressView("Loading gallery…")
        }
    }

    private func galleryResults(_ listings: [MicroAppGallery.Listing]) -> some View {
        let localIDs = Set(model.microApps.map(\.bindingID))
        let localFiles = Set(model.microApps.map(\.file))
        return Group {
            if listings.isEmpty {
                ContentUnavailableView.search(text: query)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(listings) { listing in
                            VStack(alignment: .leading, spacing: 12) {
                                listingRow(listing, local: localIDs.contains(listing.id) || localFiles.contains(listing.fileName))
                                if listing.id != listings.last?.id { Divider() }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .id(query)
            }
        }
        .frame(height: 320)
    }

    private func listingRow(_ listing: MicroAppGallery.Listing, local: Bool) -> some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(listing.title).font(.headline).accessibilityAddTraits(.isHeader)
                Text(listing.description)
                Text("Data: \(listing.dataAccess)").foregroundStyle(.secondary)
                Text("Needs: \(listing.requirements)").foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            if local {
                Text("Already local").foregroundStyle(.secondary)
            } else if !listing.supports(tingVersion: tingVersion) {
                Text("Needs Ting format \(listing.minimumTingVersion) or newer").foregroundStyle(.secondary)
            } else if loadingReview?.id == listing.id {
                ProgressView().controlSize(.small).accessibilityLabel("Loading YAML for \(listing.title)")
            } else {
                Button("Review YAML") { loadingReview = listing }
                    .accessibilityLabel("Review YAML for \(listing.title)")
                    .disabled(loadingReview != nil)
            }
        }
    }

    private func load() async {
        gallery = nil
        catalogError = nil
        installError = nil
        do {
            let index = try await MicroAppGallerySource.index(tingVersion: tingVersion)
            try Task.checkCancellation()
            gallery = index
        } catch {
            guard !Task.isCancelled else { return }
            catalogError = "Could not load the gallery: \(error.localizedDescription)"
        }
    }

    private func loadReview(_ listing: MicroAppGallery.Listing) async {
        installError = nil
        do {
            let candidate = try await MicroAppGallerySource.review(
                listing, tingVersion: tingVersion, maxTimeLimit: model.config.microApps.maxTimeout
            )
            try Task.checkCancellation()
            review = candidate
        } catch {
            guard !Task.isCancelled else { return }
            installError = "Could not load YAML for \(listing.title): \(error.localizedDescription)"
        }
        loadingReview = nil
    }

    private func install(_ review: MicroAppGallerySource.Review) {
        installError = nil
        do {
            try model.installGalleryMicroApp(review.data, listing: review.listing)
            installed = review.listing
            self.review = nil
        } catch {
            installError = "Could not install \(review.listing.title): \(error.localizedDescription)"
        }
    }
}
