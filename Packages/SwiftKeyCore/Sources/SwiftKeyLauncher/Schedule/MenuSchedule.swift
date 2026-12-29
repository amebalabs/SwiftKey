import BobukCore
import SwiftUI
import SwiftKeyCore

struct LeaderScheduleRow: Identifiable, Equatable {
    enum Kind { case current, next }
    let kind: Kind
    let event: ScheduleEvent
    let relativeStart: ScheduleGlance.RelativeStart
    var id: String { event.id }
}

/// The host owns focus and the menu window. Only read the cached calendar while it is showing.
@MainActor @Observable
public final class MenuSchedule {
    private let controller: ScheduleController
    private var visible = false
    private var glance: ScheduleGlance?
    @ObservationIgnored private var timer: Task<Void, Never>?
    var settings = ScheduleSettings()

    init(controller: ScheduleController) { self.controller = controller }

    public func show() {
        visible = true
        refresh()
        controller.refreshGlanceIfNeeded()
    }

    public func hide() {
        visible = false
        timer?.cancel()
        glance = nil
    }

    func refresh() {
        guard visible else { return }
        timer?.cancel()
        glance = controller.glance()
        guard let date = glance?.nextChange else { return }
        timer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(max(0.1, date.timeIntervalSinceNow))) }
            catch { return }
            self?.refresh()
        }
    }

    var rows: [LeaderScheduleRow] {
        var rows: [LeaderScheduleRow] = []
        if let event = glance?.current, let time = glance?.currentStart {
            rows.append(.init(kind: .current, event: event, relativeStart: time))
        }
        if let event = glance?.next, let time = glance?.nextStart {
            rows.append(.init(kind: .next, event: event, relativeStart: time))
        }
        return rows
    }

    public var eventIDs: [String] { rows.map(\.id) }
    public var isAboveMenu: Bool { settings.selectaPosition == .top }
    public var height: CGFloat { rows.isEmpty ? 0 : CGFloat(rows.count * 36 + 12) }

    public func shortcutHint(for id: String?) -> String? {
        guard let id, eventIDs.contains(id) else { return nil }
        let open = "\(settings.openShortcut.display) Open"
        return glance?.join(for: id) == nil ? open : "\(open)     \(settings.joinShortcut.display) Join"
    }

    public func action(for event: NSEvent) -> ScheduleShortcutAction? {
        let key = Hotkey.combo(keyCode: event.keyCode, modifiers: ModifierSet(event.modifierFlags).subtracting(.function))
        let shortcut = ScheduleShortcutRules.canonical(key)
        if shortcut == settings.openShortcut { return .openEvent }
        if shortcut == settings.joinShortcut { return .joinMeeting }
        return nil
    }

    public func perform(_ action: ScheduleShortcutAction, id: String) -> Bool {
        guard eventIDs.contains(id) else { return false }
        switch action {
        case .openEvent: return controller.openFromSelecta(eventID: id)
        case .joinMeeting:
            guard let target = glance?.join(for: id) else { return false }
            return controller.joinFromSelecta(target)
        }
    }
}

public struct MenuScheduleView: View {
    private let schedule: MenuSchedule
    private let selected: String?
    private let open: (String) -> Void

    public init(schedule: MenuSchedule, selected: String?, open: @escaping (String) -> Void) {
        self.schedule = schedule
        self.selected = selected
        self.open = open
    }

    public var body: some View {
        VStack(spacing: 0) {
            if !schedule.isAboveMenu { Divider() }
            ForEach(schedule.rows) { row in
                LeaderScheduleRowView(row: row, hideTitles: schedule.settings.hideEventTitles,
                                      openTarget: schedule.settings.openTarget,
                                      openShortcut: schedule.settings.openShortcut,
                                      joinShortcut: schedule.settings.joinShortcut,
                                      selected: row.id == selected) { open(row.id) }
                    .frame(height: 36)
            }
            if schedule.isAboveMenu { Divider() }
        }
        .padding(.horizontal, 12)
        .frame(height: schedule.height)
    }
}

struct LeaderScheduleRowView: View {
    let row: LeaderScheduleRow
    let hideTitles: Bool
    let openTarget: ScheduleOpenTarget
    let openShortcut: Hotkey
    let joinShortcut: Hotkey
    let selected: Bool
    let action: () -> Void
    @Environment(\.panelTextScale) private var scale

    var body: some View {
        Button(action: action) {
            PanelResultRow(selected: selected, height: 34) {
                HStack(spacing: 10) {
                    statusIcon
                    Text(title)
                        .scaledFont(size: 13, weight: .medium)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(relativeTime)
                        .scaledFont(size: 10, weight: .semibold, design: .monospaced)
                        .foregroundStyle(timeColor)
                        .fixedSize()
                    if row.event.selectaJoinURL != nil {
                        Image(systemName: row.event.meeting == nil ? "link" : "video.fill")
                            .scaledFont(size: 11, weight: .semibold)
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 16 * scale)
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .help("\(title)\n\(shortcutHelp)")
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint(shortcutHelp)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var title: String {
        hideTitles ? (row.kind == .current ? "In an event" : "Event") : row.event.title
    }

    private var statusIcon: some View {
        let rgb = RGB(hex: "#" + row.event.calendarColorHex) ?? RGB(hex: 0x888888)
        let color = Color(red: rgb.r, green: rgb.g, blue: rgb.b)
        let current = row.kind == .current
        let glyphColor: Color = current
            ? (rgb.contrast(with: RGB(hex: 0)) >= rgb.contrast(with: RGB(hex: 0xffffff)) ? .black : .white)
            : .primary
        return ZStack {
            if current { Circle().fill(color) } else { Circle().strokeBorder(color, lineWidth: 1.5) }
            if let response = row.event.rsvp {
                Image(systemName: response == .accepted ? "checkmark" : "questionmark")
                    .scaledFont(size: 8, weight: .bold)
                    .foregroundStyle(glyphColor)
            }
        }
        .frame(width: 18 * scale, height: 18 * scale)
    }

    private var relativeTime: String {
        switch row.relativeStart {
        case .upcoming(let minutes): "in \(minutes) min"
        case .now: "now"
        case .started(let minutes): "\(minutes) min ago"
        }
    }

    private var timeColor: Color {
        switch row.relativeStart {
        case .upcoming(let minutes) where minutes <= 5: .accentColor
        case .now: .red
        case .started(let minutes) where minutes < 5: .red
        default: .secondary
        }
    }

    private var accessibilityLabel: String {
        [title, row.kind == .current ? "In progress" : "Upcoming", relativeTime,
         hideTitles ? nil : row.event.calendarTitle, row.event.rsvp?.title]
            .compactMap { $0 }.joined(separator: ", ")
    }

    private var shortcutHelp: String {
        let open = "\(openShortcut.display) opens \(openTarget.title)."
        guard row.event.selectaJoinURL != nil else { return open }
        return open + (row.event.meeting == nil
            ? " \(joinShortcut.display) opens the event link."
            : " \(joinShortcut.display) joins the meeting.")
    }
}
