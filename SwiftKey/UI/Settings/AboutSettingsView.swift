import SwiftUI

struct AboutSettingsView: View {
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var updater: SparkleUpdater

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image("mac_512").resizable().frame(width: 68, height: 68).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("SwiftKey").font(.title2.bold())
                        Text("Version \(version) (\(build))").foregroundStyle(.secondary).textSelection(.enabled)
                        Text("© \(Calendar.current.component(.year, from: Date()).formatted(.number.grouping(.never))) Ameba Labs")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Link("Website", destination: URL(string: "https://ameba.co")!)
                    Link("Contact Us", destination: URL(string: "mailto:info@ameba.co")!)
                }
                .padding(.vertical, 8)
            }
            .id("about")

            Section("Software updates") {
                Toggle("Automatically check for updates", isOn: $settings.automaticallyCheckForUpdates)
                Toggle("Receive beta updates", isOn: $settings.enableBetaUpdates)
                    .help("Beta releases may contain bugs.")
                HStack {
                    if let date = UserDefaults.standard.object(forKey: "SULastCheckTime") as? Date {
                        Text("Last checked \(date, style: .relative) ago").foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !updater.canCheckForUpdates { ProgressView().controlSize(.small) }
                    Button("Check for Updates…") { updater.checkForUpdates() }
                        .disabled(!updater.canCheckForUpdates)
                }
            }
            .id("updates")
        }
        .formStyle(.grouped)
    }

    private var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "–" }
    private var build: String { Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "–" }
}
