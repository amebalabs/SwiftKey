import BobukCore
import Foundation
import SwiftKeyCore

enum SchedulePreview {
    static func service(environment: [String: String] = ProcessInfo.processInfo.environment) -> (any ScheduleServing)? {
        #if DEBUG
        if environment["TING_MOCK_CALENDAR"] == "1" { return MockScheduleService() }
        #endif
        return nil
    }

    /// Exercise Join and Open in Calendar without opening a real URL, in either schedule panel.
    static let simulateOpen: ScheduleController.OpenURL = { _ in true }
}

#if DEBUG
struct MockScheduleService: ScheduleServing {
    static let work = ScheduleCalendarInfo(id: "preview", title: "Preview Work", source: "Mock Data", colorHex: "579BFF")
    static let personal = ScheduleCalendarInfo(id: "preview-personal", title: "Preview Personal", source: "Mock Data", colorHex: "B186F4")
    let startedAt: Date

    init(startedAt: Date = Date()) { self.startedAt = startedAt }

    func load(from start: Date, to end: Date, calendarIDs: [String]?, meetingHosts: [ScheduleMeetingHost]) async throws -> ScheduleData {
        let events = [
            meeting("design-review", "Design review", starts: -120, ends: 480, rsvp: .accepted),
            meeting("workshop", "Workshop", starts: -120, ends: 900, calendar: Self.personal, rsvp: .tentative),
            meeting("team-sync", "Team sync", starts: 600, ends: 2_400, calendar: Self.personal, rsvp: .tentative, platform: nil),
            meeting("writing-block", "Writing block", starts: 600, ends: 1_800),
            meeting("planning", "Planning", starts: 4_200, ends: 6_000, rsvp: .accepted),
        ].filter { event in
            event.start < end && event.end > start && (calendarIDs?.contains(event.calendarID) ?? true)
        }
        return ScheduleData(access: .fullAccess, calendars: [Self.work, Self.personal], events: events)
    }

    func requestAccess() async throws -> ScheduleAccess { .fullAccess }

    private func meeting(_ id: String, _ title: String, starts: TimeInterval, ends: TimeInterval,
                         calendar: ScheduleCalendarInfo = Self.work, rsvp: ScheduleRSVP? = nil,
                         platform: ScheduleMeetingPlatform? = .googleMeet) -> ScheduleEvent {
        // A placeholder used only to exercise join eligibility; the preview never opens it.
        let url = URL(string: "https://example.invalid/\(id)")!
        let link = platform.map { ScheduleMeetingLink(url: url, platform: $0) }
        return ScheduleEvent(id: id, calendarID: calendar.id, calendarTitle: calendar.title,
                             calendarColorHex: calendar.colorHex, title: title, meeting: link,
                             start: startedAt.addingTimeInterval(starts), end: startedAt.addingTimeInterval(ends), rsvp: rsvp,
                             calendarItemID: "preview-\(id)", eventURL: url)
    }
}
#endif
