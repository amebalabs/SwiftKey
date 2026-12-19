import BobukCore
import Foundation

/// The two timed events Selecta can show. Join always refers to one of these rows.
public struct ScheduleGlance: Equatable, Sendable {
    public struct Join: Equatable, Sendable {
        public let eventID: String
        public let url: URL
        public let nativeAppURL: URL?
        public let isEarly: Bool

        fileprivate init?(event: ScheduleEvent, isEarly: Bool) {
            guard let url = event.selectaJoinURL else { return nil }
            self.eventID = event.id
            self.url = url
            self.nativeAppURL = event.meeting?.nativeAppURL
            self.isEarly = isEarly
        }
    }

    public enum RelativeStart: Equatable, Sendable {
        case upcoming(minutes: Int)
        case now
        case started(minutes: Int)

        fileprivate init(start: Date, now: Date) {
            let minutes = now.timeIntervalSince(start) / 60
            if minutes < 0 {
                self = .upcoming(minutes: Int(ceil(-minutes)))
            } else if minutes < 1 {
                self = .now
            } else {
                self = .started(minutes: Int(minutes))
            }
        }

        fileprivate func nextUpdate(from start: Date) -> Date {
            let offset = switch self {
            case .upcoming(let minutes): 1 - minutes
            case .now: 1
            case .started(let minutes): minutes + 1
            }
            return start.addingTimeInterval(Double(offset) * 60)
        }
    }

    private static let upcomingWindow: TimeInterval = 15 * 60

    public let current: ScheduleEvent?
    public let next: ScheduleEvent?
    public let currentStart: RelativeStart?
    public let nextStart: RelativeStart?
    public let join: Join?
    /// Recompute at the next row visibility or relative time change, using the cached events.
    public let nextChange: Date?

    public init(events: [ScheduleEvent], now: Date, currentPercent: SelectaCurrentEventPercent = .half) {
        let timed = events.filter { !$0.isAllDay && !$0.isDeclined && $0.start < $0.end && now < $0.end }
        let fraction = Double(currentPercent.rawValue) / 100
        let entries = timed.map { event in
            let duration = event.end.timeIntervalSince(event.start)
            let cutoff = currentPercent == .full ? event.end : event.start.addingTimeInterval(duration * fraction)
            return (event: event, appears: event.start.addingTimeInterval(-Self.upcomingWindow), disappears: cutoff)
        }
        current = entries.filter { $0.event.start <= now && now < $0.disappears }.map(\.event).min { lhs, rhs in
            if (lhs.meeting != nil) != (rhs.meeting != nil) { return lhs.meeting != nil }
            if (lhs.selectaJoinURL != nil) != (rhs.selectaJoinURL != nil) { return lhs.selectaJoinURL != nil }
            if lhs.end != rhs.end { return lhs.end < rhs.end }
            return lhs.id < rhs.id
        }
        next = entries.filter { $0.appears <= now && now < $0.event.start }.map(\.event).min { lhs, rhs in
            if lhs.start != rhs.start { return lhs.start < rhs.start }
            return lhs.id < rhs.id
        }
        currentStart = current.map { RelativeStart(start: $0.start, now: now) }
        nextStart = next.map { RelativeStart(start: $0.start, now: now) }
        var boundaries = entries.flatMap { [$0.appears, $0.event.start, $0.disappears] }
        if let current, let currentStart { boundaries.append(currentStart.nextUpdate(from: current.start)) }
        if let next, let nextStart { boundaries.append(nextStart.nextUpdate(from: next.start)) }
        nextChange = boundaries.filter { now < $0 }.min()
        join = current.flatMap { Join(event: $0, isEarly: false) } ?? next.flatMap { Join(event: $0, isEarly: true) }
    }

    public func join(for eventID: String) -> Join? {
        if let current, current.id == eventID { return Join(event: current, isEarly: false) }
        if let next, next.id == eventID { return Join(event: next, isEarly: true) }
        return nil
    }
}
