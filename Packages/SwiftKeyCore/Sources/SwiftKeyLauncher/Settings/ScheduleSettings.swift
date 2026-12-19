import BobukCore
import SwiftUI
import SwiftKeyCore

struct ScheduleSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var meetingHost = ""
    @State private var meetingPlatform: ScheduleMeetingPlatform = .trueConf
    @State private var hostError: String?

    private var sortedPlatforms: [ScheduleMeetingPlatform] {
        ScheduleMeetingPlatform.allCases.sorted {
            $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
        }
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("Calendar access") {
                    HStack(spacing: 8) {
                        Text(accessText).foregroundStyle(accessColor)
                        switch model.schedule.model.access {
                        case .notDetermined:
                            Button("Allow…") { model.schedule.requestAccess() }
                                .accessibilityLabel("Allow Calendar Access")
                        case .denied, .restricted, .writeOnly:
                            Button("Open Calendar Privacy…") { model.schedule.openPrivacySettings() }
                        case .fullAccess:
                            Button("Refresh Calendars") { model.schedule.refresh() }
                        }
                    }
                }
                if let error = model.schedule.model.error {
                    Text(error).font(.caption).foregroundStyle(Color.accentColor)
                }
            } header: { SettingsSectionTitle("Access") } footer: {
                Text("SwiftKey reads event times, titles, locations and availability. Notes are inspected only to detect known meeting links. SwiftKey never changes events or stores their contents.")
            }
            .id("schedule-access")

            Section {
                LabeledContent("Hotkey") { MyScheduleHotkeyField() }
            } header: { SettingsSectionTitle("My Schedule") }
            .id("schedule-hotkey")

            Section {
                Toggle("Show Now and Next in the main menu", isOn: model.binding(\.schedule.showInSelecta))
                Toggle("Hide event titles in the main menu", isOn: model.binding(\.schedule.hideEventTitles))
                    .disabled(!model.config.schedule.showInSelecta)
                Picker("Calendar position", selection: model.binding(\.schedule.selectaPosition)) {
                    Text("Top").tag(SelectaSchedulePosition.top)
                    Text("Bottom").tag(SelectaSchedulePosition.bottom)
                }
                .pickerStyle(.segmented)
                .disabled(!model.config.schedule.showInSelecta)
                Picker("Keep current event visible for", selection: model.binding(\.schedule.selectaCurrentPercent)) {
                    ForEach(SelectaCurrentEventPercent.allCases, id: \.self) { percent in
                        let label = (Double(percent.rawValue) / 100).formatted(.percent)
                        Text(percent == .full ? "\(label) (until it ends)" : label).tag(percent)
                    }
                }
                .disabled(!model.config.schedule.showInSelecta)
                Picker("Open event in", selection: model.binding(\.schedule.openTarget)) {
                    ForEach(ScheduleOpenTarget.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .disabled(!model.config.schedule.showInSelecta)
                LabeledContent("Open selected event") {
                    ScheduleHotkeyField(action: .openEvent)
                }
                .disabled(!model.config.schedule.showInSelecta)
                LabeledContent("Join selected meeting") {
                    ScheduleHotkeyField(action: .joinMeeting)
                }
                .disabled(!model.config.schedule.showInSelecta)
            } header: { SettingsSectionTitle("Main menu overlay") } footer: {
                Text("In the Default overlay, events appear 15 minutes before they start. After that, the selected percentage sets how long they stay visible. " +
                     "Use ↑↓ to select a row. ⌘↑ and ⌘↓ jump to the first row in the top and bottom sections.")
            }
            .id("schedule-selecta")

            if model.schedule.model.access.canRead {
                Section {
                    HStack {
                        Text(selectionSummary).font(.caption).foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                        Button("All") { model.selectAllScheduleCalendars() }.controlSize(.small)
                        Button("None") { model.selectNoScheduleCalendars() }.controlSize(.small)
                    }
                    if model.schedule.model.calendars.isEmpty {
                        Text("No calendars are available in macOS Calendar.").foregroundStyle(.secondary)
                    } else {
                        ForEach(model.schedule.model.calendars) { calendar in
                            Toggle(isOn: Binding(
                                get: { model.schedule.model.calendarIsSelected(calendar.id) },
                                set: { model.setScheduleCalendar(calendar.id, included: $0) })) {
                                HStack(spacing: 8) {
                                    Circle().fill(scheduleColor(calendar.colorHex)).frame(width: 8, height: 8)
                                        .accessibilityHidden(true)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(calendar.title)
                                        if !calendar.source.isEmpty {
                                            Text(calendar.source).font(.caption).foregroundStyle(.secondary)
                                        }
                                    }
                                }
                            }
                            .accessibilityLabel(calendar.source.isEmpty ? calendar.title : "\(calendar.title), \(calendar.source)")
                        }
                    }
                } header: { SettingsSectionTitle("Calendars") } footer: {
                    Text("With All selected, new calendars appear automatically. An explicit selection stays fixed.")
                }
                .id("schedule-calendars")
            }

            Section {
                ForEach(model.config.schedule.meetingHosts) { entry in
                    HStack {
                        Text(entry.host).textSelection(.enabled)
                        Spacer()
                        Text(entry.platform.title).font(.caption).foregroundStyle(.secondary)
                        Button("Remove") { model.removeScheduleMeetingHost(entry.host) }
                            .accessibilityLabel("Remove \(entry.platform.title) server \(entry.host)")
                    }
                }
                HStack {
                    TextField("", text: $meetingHost, prompt: Text("Domain, such as vc.company.com or *.vc.company.com"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel("Self-hosted meeting server")
                        .onSubmit(addMeetingHost)
                    Picker("Platform", selection: $meetingPlatform) {
                        ForEach(sortedPlatforms) { platform in
                            Text(platform.title).tag(platform)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .accessibilityLabel("Meeting platform")
                    Button("Add", action: addMeetingHost)
                        .disabled(meetingHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .onChange(of: meetingHost) { hostError = nil }
                if let hostError {
                    Text(hostError).font(.caption).foregroundStyle(Color.accentColor)
                }
            } header: { SettingsSectionTitle("Meeting servers") } footer: {
                // Verbatim, so the `*` wildcards are not read as Markdown emphasis.
                Text(verbatim: "Built-in meeting links work automatically. Add exact self-hosted domains (vc.company.com) or *.domain wildcards (*.vc.company.com) to match subdomains; custom hosts require a meeting path. TrueConf /c/ links open in the TrueConf app when installed, otherwise in the browser.")
            }
            .id("schedule-servers")

            if model.schedule.model.access.canRead {
                Section {
                    Button("Open My Schedule") { model.openSchedule() }
                } header: { SettingsSectionTitle("Preview") }
            }
        }
        .toolSettingsForm()
        .task { await model.schedule.model.refresh() }
    }

    private func addMeetingHost() {
        guard model.addScheduleMeetingHost(meetingHost, platform: meetingPlatform) else {
            hostError = "Enter a host name, *.domain wildcard, or URL, such as vc.company.com."
            return
        }
        meetingHost = ""
        hostError = nil
    }

    private var accessText: String {
        switch model.schedule.model.access {
        case .notDetermined: "Not requested"
        case .restricted: "Restricted"
        case .denied: "Denied"
        case .writeOnly: "Write only"
        case .fullAccess: "Full access"
        }
    }

    private var accessColor: Color {
        model.schedule.model.access.canRead ? .secondary : .accentColor
    }

    private var selectionSummary: String {
        guard let selected = model.config.schedule.calendars else { return "All calendars" }
        return selected.isEmpty ? "No calendars" : "\(selected.count) selected"
    }

    private func scheduleColor(_ hex: String) -> Color {
        let clean = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard clean.count == 6, let value = Int(clean, radix: 16) else { return .secondary }
        return Color(red: Double((value >> 16) & 0xFF) / 255,
                     green: Double((value >> 8) & 0xFF) / 255,
                     blue: Double(value & 0xFF) / 255)
    }
}
