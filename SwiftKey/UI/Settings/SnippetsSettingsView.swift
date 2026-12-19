import SwiftUI

struct SnippetsSettingsView: View {
    var body: some View {
        Form {
            Section("Community snippets") {
                LabeledContent("Browse and install shared menu configurations") {
                    Button("Open Snippets Gallery…") {
                        NotificationCenter.default.post(name: .presentGalleryWindow, object: nil)
                    }
                }
                LabeledContent("Share your own configuration") {
                    Link("Contribution Guide", destination: URL(string: "https://github.com/amebalabs/swiftkey-snippets")!)
                }
            }
            .id("snippets")
        }
        .formStyle(.grouped)
    }
}
