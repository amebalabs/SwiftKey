import BobukCore
import SwiftUI
import SwiftKeyCore

struct ScheduleView: View {
    let model: ScheduleModel
    let onRefresh: () -> Void
    let onRequestAccess: () -> Void
    let onOpenPrivacy: () -> Void
    let onSelect: (String) -> Void
    let onJoin: (String) -> Void
    let onOpenSettings: () -> Void

    var body: some View {
        ScheduleCard(model: model, onRefresh: onRefresh, onRequestAccess: onRequestAccess,
                     onOpenPrivacy: onOpenPrivacy, onSelect: onSelect, onJoin: onJoin,
                     onOpenSettings: onOpenSettings)
            .scaledPanelText()
    }
}

private struct ScheduleCard: View {
    @Bindable var model: ScheduleModel
    let onRefresh: () -> Void
    let onRequestAccess: () -> Void
    let onOpenPrivacy: () -> Void
    let onSelect: (String) -> Void
    let onJoin: (String) -> Void
    let onOpenSettings: () -> Void
    @Environment(\.panelTextScale) private var scale

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                if model.showHeader {
                    Label("My Schedule", systemImage: "calendar").font(.headline)
                }
                Spacer()
                if model.isLoading { ProgressView().controlSize(.small) }
                Button("Refresh", systemImage: "arrow.clockwise", action: onRefresh)
                    .labelStyle(.iconOnly).buttonStyle(.borderless).focusable(false).help("Refresh (⌘R)")
                PanelSettingsButton(action: onOpenSettings)
            }
            .padding(.horizontal, 16).frame(height: 44)
            Divider()
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(12)
            PanelCommands(hints: [.init("↩", "Join Meeting"), .init("⌘R", "Refresh"), .init("esc", "Close")])
                .padding(.horizontal, 8)
        }
        .frame(width: model.maxCardWidth.isFinite ? model.maxCardWidth : SchedulePanelSize.minimumWidth(textScale: scale))
        .swiftKeyPanel()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("My Schedule")
    }

    @ViewBuilder private var content: some View {
        if let error = model.error {
            ScheduleMessage(symbol: "exclamationmark.triangle", title: "Calendar could not be loaded", detail: error,
                            button: "Try Again", action: onRefresh)
        } else {
            switch model.access {
            case .notDetermined:
                ScheduleMessage(symbol: "calendar.badge.plus", title: "See your schedule in SwiftKey",
                                detail: "Allow read access to macOS Calendar. SwiftKey does not change events or store their contents.",
                                button: "Allow Calendar Access", action: onRequestAccess)
            case .denied, .restricted, .writeOnly:
                ScheduleMessage(symbol: "calendar.badge.exclamationmark", title: "Calendar access is off",
                                detail: "Give SwiftKey full Calendar access in System Settings to show events and availability.",
                                button: "Open Calendar Privacy", action: onOpenPrivacy)
            case .fullAccess:
                ScheduleContent(plan: model.plan, now: model.now, hasCalendars: !model.calendars.isEmpty,
                                hasSelection: model.selectedCalendarIDs?.isEmpty != true,
                                selectedRowID: model.selectedRowID, message: model.message,
                                onSelect: onSelect, onJoin: onJoin)
            }
        }
    }
}

private struct ScheduleMessage: View {
    let symbol: String
    let title: String
    let detail: String
    let button: String
    let action: () -> Void
    @Environment(\.panelTextScale) private var scale

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: symbol).scaledFont(size: 28, weight: .light).foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)
            Text(title).scaledFont(size: 16, weight: .semibold)
            Text(detail).scaledFont(size: 12).foregroundStyle(Color.secondary).multilineTextAlignment(.center)
                .frame(maxWidth: 380 * scale)
            Button(button, action: action).buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, minHeight: 300)
        .accessibilityElement(children: .contain)
    }
}

private struct ScheduleContent: View {
    let plan: SchedulePlan
    let now: Date
    let hasCalendars: Bool
    let hasSelection: Bool
    let selectedRowID: String?
    let message: String?
    let onSelect: (String) -> Void
    let onJoin: (String) -> Void

    private var shownDays: [ScheduleDay] {
        let nonempty = plan.days.filter { !$0.events.isEmpty || !$0.freeSlots.isEmpty }
        return nonempty.isEmpty ? Array(plan.days.prefix(1)) : nonempty
    }

    @State private var rowFrames = RowFrames()

    /// A row already in full view never moves the list. A day's first event that needs scrolling in
    /// brings its day header along, so stepping up into a day shows the day it belongs to.
    private func scrollTarget(for rowID: String) -> String {
        for day in shownDays {
            guard let first = day.events.first, day.rowID(for: first) == rowID else { continue }
            if rowFrames.isFullyVisible(rowID) { return rowID }
            return ScheduleDayView.headID(day)
        }
        return rowID
    }

    private var firstRowIDs: Set<String> {
        Set(shownDays.compactMap { day in day.events.first.map(day.rowID(for:)) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            AvailabilityCard(availability: plan.availability, now: now)
            if let message {
                Label(message, systemImage: "exclamationmark.circle")
                    .scaledFont(size: 11.5).foregroundStyle(Color.accentColor)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            if !hasCalendars {
                Text("No calendars are available in macOS Calendar.")
                    .scaledFont(size: 12).foregroundStyle(Color.secondary)
                    .frame(maxWidth: .infinity, minHeight: 160, alignment: .center)
            } else if !hasSelection {
                Text("No calendars are selected. Choose calendars in Settings › My Schedule.")
                    .scaledFont(size: 12).foregroundStyle(Color.secondary)
                    .frame(maxWidth: .infinity, minHeight: 160, alignment: .center)
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        // Not lazy: scrollTo must reach rows inside days that have not been laid out yet.
                        VStack(alignment: .leading, spacing: 16) {
                            ForEach(shownDays) { day in
                                ScheduleDayView(day: day, now: now, selectedRowID: selectedRowID,
                                                onSelect: onSelect, onJoin: onJoin,
                                                onFirstRowFrame: { rowFrames.frames[$0] = $1 })
                            }
                        }
                        .padding(.vertical, 2)
                        // Days keep their place; the scroller sits in the gutter at the card's edge.
                        .padding(.horizontal, 20)
                    }
                    .scrollIndicators(.automatic)
                    .coordinateSpace(name: ScheduleDayView.scrollSpace)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { rowFrames.viewportHeight = $0 }
                    // Refreshes and day rollover replace the first events: drop frames of rows that are gone.
                    .onChange(of: firstRowIDs) { rowFrames.keep(firstRowIDs) }
                    .padding(.horizontal, -20)
                    // Minimal scroll, as in native lists: rows already in view stay where they are.
                    .onChange(of: selectedRowID) {
                        if let selectedRowID { proxy.scrollTo(scrollTarget(for: selectedRowID)) }
                    }
                }
                .frame(minHeight: 260, maxHeight: .infinity)
                .accessibilityLabel("Upcoming calendar events")
            }
        }
    }
}

/// Where each day's first event sits in the scroll view. A plain class, so a scroll does not redraw the list.
@MainActor
private final class RowFrames {
    var frames: [String: CGRect] = [:]
    var viewportHeight: CGFloat = 0

    func isFullyVisible(_ rowID: String) -> Bool {
        guard let frame = frames[rowID] else { return false }
        return frame.minY >= -0.5 && frame.maxY <= viewportHeight + 0.5
    }

    func keep(_ rowIDs: Set<String>) {
        frames = frames.filter { rowIDs.contains($0.key) }
    }
}

private struct AvailabilityCard: View {
    let availability: ScheduleAvailability
    let now: Date
    @Environment(\.panelTextScale) private var scale

    var body: some View {
        HStack(spacing: 12) {
            Circle().fill(isBusy ? Color.accentColor : Color.green.opacity(0.8)).frame(width: 9 * scale, height: 9 * scale)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).scaledFont(size: 15, weight: .semibold)
                Text(detail).scaledFont(size: 11).foregroundStyle(Color.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color.primary.opacity(0.055)))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color(nsColor: .separatorColor).opacity(0.55), lineWidth: 0.75))
        .accessibilityElement(children: .combine)
    }

    private var isBusy: Bool {
        if case .busy = availability { return true }
        return false
    }

    private var title: String {
        switch availability {
        case .busy(let event): "Busy · \(event.title)"
        case .free: "Available"
        }
    }

    private var detail: String {
        switch availability {
        case .busy(let event):
            return event.isAllDay ? "Busy all day" : "Until \(ScheduleFormat.time(event.end))"
        case .free(let until):
            guard let until else { return "Free for the rest of today" }
            return "Free for \(ScheduleFormat.duration(from: now, to: until)) · until \(ScheduleFormat.time(until))"
        }
    }
}

private struct ScheduleDayView: View {
    let day: ScheduleDay
    let now: Date
    let selectedRowID: String?
    let onSelect: (String) -> Void
    let onJoin: (String) -> Void
    let onFirstRowFrame: (String, CGRect) -> Void

    static let scrollSpace = "schedule-scroll"

    /// Scroll target for the header plus the rows up to the first event.
    static func headID(_ day: ScheduleDay) -> String {
        "day-head@\(Int(day.date.timeIntervalSinceReferenceDate))"
    }

    var body: some View {
        let rows = day.rows
        let headCount = (rows.firstIndex { if case .event = $0 { true } else { false } } ?? rows.count - 1) + 1
        VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(ScheduleFormat.day(day.date, now: now)).scaledFont(size: 12, weight: .semibold)
                    Rectangle().fill(Color(nsColor: .separatorColor).opacity(0.45)).frame(height: 0.75)
                }
                if rows.isEmpty {
                    Text("No events").scaledFont(size: 11).foregroundStyle(Color.secondary).padding(.leading, 94)
                }
                // The head ends with the day's first event, the only row whose frame is needed.
                ForEach(rows.prefix(headCount)) { rowView($0, measured: true) }
            }
            .id(Self.headID(day))
            ForEach(rows.dropFirst(headCount)) { rowView($0, measured: false) }
        }
    }

    @ViewBuilder
    private func rowView(_ row: ScheduleDay.Row, measured: Bool) -> some View {
        switch row {
        case .event(let event):
            let rowID = day.rowID(for: event)
            let eventRow = ScheduleEventRow(event: event, now: now, selected: rowID == selectedRowID,
                                            onSelect: { onSelect(rowID) }, onJoin: { onJoin(rowID) })
                .id(rowID)
            if measured {
                eventRow.onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.scrollSpace)) } action: {
                    onFirstRowFrame(rowID, $0)
                }
            } else {
                eventRow
            }
        case .free(let slot): ScheduleFreeRow(slot: slot)
        }
    }
}

private struct ScheduleEventRow: View {
    let event: ScheduleEvent
    let now: Date
    let selected: Bool
    let onSelect: () -> Void
    let onJoin: () -> Void
    @Environment(\.panelTextScale) private var scale

    var body: some View {
        Button(action: onSelect) {
            PanelResultRow(selected: selected) {
                HStack(alignment: .top, spacing: 10) {
                    Text(event.isAllDay ? "all day" : ScheduleFormat.range(event.start, event.end))
                        .scaledFont(size: 10.5, design: .monospaced).foregroundStyle(Color.secondary)
                        .frame(width: 84 * scale, alignment: .trailing)
                    RoundedRectangle(cornerRadius: 2).fill(ScheduleFormat.color(event.calendarColorHex))
                        .frame(width: 4, height: 30 * scale).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(event.title).scaledFont(size: 12.5, weight: isCurrent ? .semibold : .medium).lineLimit(2)
                            if let response = event.rsvp {
                                ScheduleRSVPBadge(response: response).scaledFont(size: 10, weight: .medium)
                            }
                            if !event.isBusy {
                                Text("free").scaledFont(size: 9, weight: .semibold).foregroundStyle(Color.secondary)
                                    .padding(.horizontal, 5).padding(.vertical, 1)
                                    .background(Capsule().fill(Color.primary.opacity(0.06)))
                            }
                        }
                        Text([event.calendarTitle, event.location].compactMap { $0 }.joined(separator: " · "))
                            .scaledFont(size: 10.5).foregroundStyle(Color.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    if let meeting = event.meeting {
                        HStack(spacing: 4) {
                            Image(systemName: "video.fill").accessibilityHidden(true)
                            Text(meeting.platform.title)
                        }
                        .scaledFont(size: 9.5, weight: .semibold)
                        .foregroundStyle(Color.accentColor)
                        .lineLimit(1)
                    }
                    if selected {
                        Image(systemName: event.meeting == nil ? "checkmark" : "arrow.up.right")
                            .scaledFont(size: 10, weight: .semibold).foregroundStyle(Color.accentColor)
                            .accessibilityHidden(true)
                    }
                }
                // A two-line title outgrows the row's minimum height; keep a margin inside the selection plate.
                .padding(.vertical, 4)
            }
        }
        .buttonStyle(.plain)
        // Arrows move the selection; with macOS keyboard navigation on, a focused row would draw a ring
        // that looks like a second selection.
        .focusable(false)
        .simultaneousGesture(TapGesture(count: 2).onEnded(onJoin))
        .help(event.meeting.map { "Join \($0.platform.title)" } ?? "No meeting link")
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint(event.meeting == nil ? "Selects the event. Return reports that no meeting link was found."
                           : "Return or double-click joins the meeting.")
    }

    private var isCurrent: Bool { event.start <= now && event.end > now }

    private var accessibilityLabel: String {
        let time = event.isAllDay ? "All day" : ScheduleFormat.range(event.start, event.end)
        return [time, event.title, event.calendarTitle, event.rsvp?.title, event.location, event.meeting?.platform.title]
            .compactMap { $0 }.joined(separator: ", ")
    }
}

private struct ScheduleFreeRow: View {
    let slot: ScheduleFreeSlot
    @Environment(\.panelTextScale) private var scale

    var body: some View {
        HStack(spacing: 10) {
            Text(ScheduleFormat.range(slot.start, slot.end))
                .scaledFont(size: 10.5, design: .monospaced).foregroundStyle(Color.secondary)
                .frame(width: 84 * scale, alignment: .trailing)
            Image(systemName: "circle.dotted").scaledFont(size: 11).foregroundStyle(Color.green.opacity(0.8))
                .frame(width: 4).accessibilityHidden(true)
            Text("Free · \(ScheduleFormat.duration(from: slot.start, to: slot.end))")
                .scaledFont(size: 11.5).foregroundStyle(Color.secondary)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }
}

@MainActor
enum ScheduleFormat {
    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter
    }()
    private static let weekdayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "EEEE, MMM d"
        return formatter
    }()

    static func time(_ date: Date) -> String { timeFormatter.string(from: date) }
    static func range(_ start: Date, _ end: Date) -> String { "\(time(start))–\(time(end))" }

    static func day(_ date: Date, now: Date) -> String {
        let calendar = Calendar.autoupdatingCurrent
        if calendar.isDate(date, inSameDayAs: now) { return "Today · \(weekdayFormatter.string(from: date))" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)),
           calendar.isDate(date, inSameDayAs: tomorrow) { return "Tomorrow · \(weekdayFormatter.string(from: date))" }
        return weekdayFormatter.string(from: date)
    }

    static func duration(from start: Date, to end: Date) -> String {
        let minutes = max(0, Int(end.timeIntervalSince(start) / 60))
        let hours = minutes / 60
        let rest = minutes % 60
        if hours == 0 { return "\(rest)m" }
        if rest == 0 { return "\(hours)h" }
        return "\(hours)h \(rest)m"
    }

    static func color(_ hex: String) -> Color {
        let clean = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard clean.count == 6, let value = Int(clean, radix: 16) else { return Color.secondary }
        return Color(red: Double((value >> 16) & 0xFF) / 255,
                     green: Double((value >> 8) & 0xFF) / 255,
                     blue: Double(value & 0xFF) / 255)
    }
}
