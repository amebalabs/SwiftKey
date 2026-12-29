import Foundation
import Testing
import SwiftKeyCore

struct ScheduleGlanceTests {
    private let now = Date(timeIntervalSince1970: 43_200) // noon UTC

    private func event(_ id: String, _ start: Int, _ end: Int, link: Bool = false, allDay: Bool = false,
                       eventURL: URL? = nil, declined: Bool = false) -> ScheduleEvent {
        let meeting = link ? ScheduleMeetingLink(url: URL(string: "https://meet.google.com/abc-defg-hij")!, platform: .googleMeet) : nil
        return ScheduleEvent(id: id, calendarID: "work", calendarTitle: "Work", title: id, meeting: meeting,
                             start: now.addingTimeInterval(Double(start)), end: now.addingTimeInterval(Double(end)),
                             isAllDay: allDay, eventURL: eventURL, isDeclined: declined)
    }

    @Test func currentJoinTakesPriorityAndIsShownEvenWhenEventsOverlap() {
        let finishFirst = event("overlap", -300, 120)
        let current = event("current", -600, 900, link: true)
        let next = event("next", 300, 1200, link: true)
        let glance = ScheduleGlance(events: [next, finishFirst, current], now: now)
        #expect(glance.current == current)
        #expect(glance.next == next)
        #expect(glance.join?.eventID == current.id)
        #expect(glance.join?.isEarly == false)
        #expect(glance.join(for: next.id)?.eventID == next.id)
        #expect(glance.join(for: next.id)?.isEarly == true)
    }

    @Test func nextEventAppearsExactlyFifteenMinutesBeforeStart() {
        let current = event("current", -600, 600)
        let next = event("next", 900, 1200, link: true)
        let tooEarly = ScheduleGlance(events: [current, next], now: now.addingTimeInterval(-1))
        #expect(tooEarly.next == nil)
        #expect(tooEarly.join == nil)
        #expect(tooEarly.nextChange == now)
        let atThreshold = ScheduleGlance(events: [current, next], now: now, currentPercent: .quarter)
        #expect(atThreshold.next == next)
        #expect(atThreshold.join?.eventID == next.id)
        #expect(atThreshold.join?.isEarly == true)
        let earlierWithoutLink = event("earlier", 300, 400)
        let noJoin = ScheduleGlance(events: [current, next, earlierWithoutLink], now: now)
        #expect(noJoin.next == earlierWithoutLink)
        #expect(noJoin.join == nil)
    }

    @Test(arguments: [
        (30, SelectaCurrentEventPercent.quarter, 7.5),
        (900, .half, 450),
        (1_800, .threeQuarters, 1_350),
        (3_600, .full, 3_600),
    ])
    func currentEventDisappearsAtTheSelectedShareOfItsDuration(
        length: Int, percent: SelectaCurrentEventPercent, visibleSeconds: TimeInterval
    ) {
        let meeting = event("meeting", 0, length, link: true)
        let cutoff = now.addingTimeInterval(visibleSeconds)
        let started = ScheduleGlance(events: [meeting], now: now, currentPercent: percent)
        #expect(started.current == meeting)
        #expect(started.next == nil)
        #expect(started.join?.isEarly == false)
        #expect(started.nextChange == now.addingTimeInterval(min(visibleSeconds, 60)))
        let ending = ScheduleGlance(events: [meeting], now: cutoff.addingTimeInterval(-1), currentPercent: percent)
        #expect(ending.current == meeting)
        #expect(ending.nextChange == cutoff)
        let clipped = ScheduleGlance(events: [meeting], now: cutoff, currentPercent: percent)
        #expect(clipped.current == nil)
        #expect(clipped.join == nil)
        #expect(clipped.nextChange == nil)
    }

    @Test func allDayAndEndedEventsDoNotCountButTheWindowCanCrossMidnight() {
        let ended = event("ended", 43_000, 43_140, link: true)
        let allDay = event("all-day", -43_200, 43_200, link: true, allDay: true)
        let midnight = event("midnight", 43_200, 43_800, link: true)
        let glance = ScheduleGlance(events: [ended, allDay, midnight], now: now.addingTimeInterval(43_140))
        #expect(glance.current == nil)
        #expect(glance.next == midnight)
        #expect(glance.join?.eventID == midnight.id)
        #expect(glance.nextChange == midnight.start)
    }

    @Test(arguments: [
        (-900, ScheduleGlance.RelativeStart.upcoming(minutes: 15), -840),
        (-301, .upcoming(minutes: 6), -300),
        (-300, .upcoming(minutes: 5), -240),
        (-1, .upcoming(minutes: 1), 0),
        (0, .now, 60),
        (59, .now, 60),
        (60, .started(minutes: 1), 120),
        (299, .started(minutes: 4), 300),
        (300, .started(minutes: 5), 360),
    ])
    func relativeTimeChangesAtMinuteBoundaries(offset: Int, label: ScheduleGlance.RelativeStart, nextUpdate: Int) {
        let meeting = event("meeting", 0, 900)
        let glance = ScheduleGlance(events: [meeting], now: now.addingTimeInterval(Double(offset)))
        #expect((offset < 0 ? glance.nextStart : glance.currentStart) == label)
        #expect(glance.nextChange == now.addingTimeInterval(Double(nextUpdate)))
    }

    @Test func declinedEventsDoNotTakeSlotsOrOfferJoin() {
        let declinedCurrent = event("declined-current", -60, 60, link: true, declined: true)
        let declinedNext = event("declined-next", 60, 180, link: true, declined: true)
        let current = event("current", -60, 600)
        let next = event("next", 300, 900)
        let glance = ScheduleGlance(events: [declinedCurrent, declinedNext, current, next], now: now)
        #expect(glance.current == current)
        #expect(glance.next == next)
        #expect(glance.join == nil)
        #expect(glance.join(for: declinedCurrent.id) == nil)
        #expect(glance.join(for: declinedNext.id) == nil)
        #expect(ScheduleGlance(events: [declinedCurrent, declinedNext], now: now).nextChange == nil)
    }

    @Test func explicitWebLinkIsASelectaFallbackButRecognizedMeetingsWin() throws {
        let web = try #require(URL(string: "https://example.test/room"))
        let generic = event("generic", -60, 600, eventURL: web)
        let recognized = event("known", 0, 600, link: true, eventURL: web)
        let file = event("file", 60, 600, eventURL: URL(fileURLWithPath: "/tmp/room"))
        #expect(generic.meeting == nil)
        #expect(ScheduleGlance(events: [generic], now: now).join?.url == web)
        #expect(ScheduleGlance(events: [generic], now: now).join?.nativeAppURL == nil)
        #expect(ScheduleGlance(events: [generic, recognized], now: now).join?.url == recognized.meeting?.url)
        #expect(ScheduleGlance(events: [generic, recognized], now: now).join?.nativeAppURL == nil)
        #expect(ScheduleGlance(events: [file], now: now).join == nil)

        let trueConfURL = try #require(URL(string: "https://vc.company.com/c/4159093693"))
        let trueConfEvent = ScheduleEvent(
            id: "trueconf", calendarID: "work", calendarTitle: "Work", title: "TrueConf",
            meeting: ScheduleMeetingLink(url: trueConfURL, platform: .trueConf),
            start: now.addingTimeInterval(-60), end: now.addingTimeInterval(600))
        #expect(ScheduleGlance(events: [trueConfEvent], now: now).join?.nativeAppURL ==
            ScheduleMeetingPlatform.trueConf.appURL(for: trueConfURL))
    }
}
