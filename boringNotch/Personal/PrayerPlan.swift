//
//  PrayerPlan.swift
//  boringNotch
//
//  When to pray, given today's salah times and HQ's Today schedule.
//  Visual only: nothing here plays a sound.
//

import Foundation

struct ScheduleSpan: Equatable {
    var start: Date
    var end: Date
}

struct PrayerWindow: Equatable {
    var name: String
    var adhan: Date
    var ends: Date
}

struct PrayerBreak: Equatable {
    var name: String
    /// Start of the first free gap, or the adhan when there is no schedule.
    var prayAt: Date
    /// End of that free gap. Nil when the line falls back to the adhan.
    var freeUntil: Date?
    var fellBackToAdhan: Bool
}

enum ClosedPrayerCue: Equatable {
    case beforeAdhan(name: String, at: Date)
    case windowClosing(name: String, ends: Date)
}

enum PrayerAttentionKind: Equatable {
    case adhan
    case closing
}

struct PrayerAttention: Equatable {
    var name: String
    var kind: PrayerAttentionKind
    /// One auto-open per prayer, per day, per kind.
    var key: String
}

struct PrayerLog: Codable, Equatable, Hashable {
    var day: String
    var names: [String]

    static let empty = PrayerLog(day: "", names: [])

    func contains(_ name: String, on day: String) -> Bool {
        self.day == day && names.contains(name)
    }

    func marking(_ name: String, on day: String) -> PrayerLog {
        var kept = self.day == day ? names : []
        if !kept.contains(name) {
            kept.append(name)
        }
        return PrayerLog(day: day, names: kept)
    }
}

enum PrayerPlan {
    /// How long the adhan pulse stays up. No sound goes with it.
    static let adhanVisible: TimeInterval = 3 * 60
    private static let meetingFallback: TimeInterval = 30 * 60
    private static let taskFallback: TimeInterval = 15 * 60

    static func windows(today: PrayerDay, tomorrowFajr: PrayerClock, on day: Date, calendar: Calendar) -> [PrayerWindow] {
        func moment(_ clock: PrayerClock, dayOffset: Int = 0) -> Date? {
            guard let base = calendar.date(byAdding: .day, value: dayOffset, to: day) else { return nil }
            return PrayerMath.date(on: base, clock: clock, calendar: calendar)
        }
        guard let fajr = moment(today.fajr),
              let dhuhr = moment(today.dhuhr),
              let asr = moment(today.asr),
              let maghrib = moment(today.maghrib),
              let isha = moment(today.isha),
              let nextFajr = moment(tomorrowFajr, dayOffset: 1)
        else { return [] }

        let sunrise = today.sunrise.flatMap { moment($0) }
        let fajrEnd = sunrise.flatMap { $0 > fajr && $0 <= dhuhr ? $0 : nil } ?? min(fajr.addingTimeInterval(90 * 60), dhuhr)
        let ordered: [(String, Date, Date)] = [
            ("Fajr", fajr, fajrEnd),
            ("Dhuhr", dhuhr, asr),
            ("Asr", asr, maghrib),
            ("Maghrib", maghrib, isha),
            ("Isha", isha, nextFajr)
        ]
        return ordered.compactMap { name, adhan, ends in
            guard ends > adhan else { return nil }
            return PrayerWindow(name: name, adhan: adhan, ends: ends)
        }
    }

    /// Blocks and events occupy their start/end. A task with only a deadline
    /// occupies the 15 minutes before that deadline. No times means no spans.
    static func busySpans(in root: [String: Any]) -> [ScheduleSpan] {
        var spans: [ScheduleSpan] = []
        spans.append(contentsOf: readSpans(in: root["blocks"], endingAtDeadline: false))
        spans.append(contentsOf: readSpans(in: root["events"], endingAtDeadline: false))
        spans.append(contentsOf: readSpans(in: root["tasks"], endingAtDeadline: true))
        return spans.sorted { $0.start < $1.start }
    }

    static func hasSchedule(in root: [String: Any]) -> Bool {
        !busySpans(in: root).isEmpty
    }

    static func firstFreeGap(windowStart: Date, windowEnd: Date, busy: [ScheduleSpan]) -> (start: Date, end: Date)? {
        guard windowEnd > windowStart else { return nil }
        let clipped = busy.compactMap { span -> ScheduleSpan? in
            let start = max(span.start, windowStart)
            let end = min(span.end, windowEnd)
            return end > start ? ScheduleSpan(start: start, end: end) : nil
        }.sorted { $0.start < $1.start }

        var cursor = windowStart
        for span in clipped {
            if span.start > cursor {
                return (cursor, span.start)
            }
            if span.end > cursor {
                cursor = span.end
            }
        }
        if cursor < windowEnd {
            return (cursor, windowEnd)
        }
        return nil
    }

    static func breakSlot(window: PrayerWindow, busy: [ScheduleSpan], hasSchedule: Bool) -> PrayerBreak {
        if !hasSchedule {
            return PrayerBreak(name: window.name, prayAt: window.adhan, freeUntil: nil, fellBackToAdhan: true)
        }
        if let gap = firstFreeGap(windowStart: window.adhan, windowEnd: window.ends, busy: busy) {
            return PrayerBreak(name: window.name, prayAt: gap.start, freeUntil: gap.end, fellBackToAdhan: false)
        }
        return PrayerBreak(name: window.name, prayAt: window.adhan, freeUntil: nil, fellBackToAdhan: true)
    }

    static func breakLine(_ slot: PrayerBreak, calendar: Calendar) -> String {
        let at = clockText(slot.prayAt, calendar: calendar)
        if let until = slot.freeUntil, !slot.fellBackToAdhan {
            return "Pray \(slot.name) at \(at), free until \(clockText(until, calendar: calendar))"
        }
        return "Pray \(slot.name) at \(at)"
    }

    /// Closed-notch text only in the last `lead` before adhan, or while a
    /// window that has not been marked prayed is inside `closing`.
    static func closedCue(
        windows: [PrayerWindow],
        now: Date,
        lead: TimeInterval,
        closing: TimeInterval,
        prayed: Set<String>
    ) -> ClosedPrayerCue? {
        let upcoming = windows.filter { $0.adhan > now }.sorted { $0.adhan < $1.adhan }
        if let next = upcoming.first, next.adhan.timeIntervalSince(now) <= lead {
            return .beforeAdhan(name: next.name, at: next.adhan)
        }
        if let current = windows.first(where: { now >= $0.adhan && now < $0.ends }),
           !prayed.contains(current.name) {
            let left = current.ends.timeIntervalSince(now)
            if left > 0, left <= closing {
                return .windowClosing(name: current.name, ends: current.ends)
            }
        }
        return nil
    }

    static func attention(
        windows: [PrayerWindow],
        now: Date,
        dayKey: String,
        prayed: Set<String>,
        adhanAlerts: Bool,
        nudge: Bool,
        closing: TimeInterval
    ) -> PrayerAttention? {
        if adhanAlerts,
           let hit = windows.last(where: { now >= $0.adhan && now < $0.adhan.addingTimeInterval(adhanVisible) && !prayed.contains($0.name) }) {
            return PrayerAttention(name: hit.name, kind: .adhan, key: "\(dayKey)-\(hit.name)-adhan")
        }
        if nudge,
           let current = windows.first(where: { now >= $0.adhan && now < $0.ends }),
           !prayed.contains(current.name) {
            let left = current.ends.timeIntervalSince(now)
            if left > 0, left <= closing {
                return PrayerAttention(name: current.name, kind: .closing, key: "\(dayKey)-\(current.name)-closing")
            }
        }
        return nil
    }

    static func clockText(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        var hour = parts.hour ?? 0
        let minute = parts.minute ?? 0
        hour %= 12
        if hour == 0 { hour = 12 }
        return String(format: "%d:%02d", hour, minute)
    }

    private static func readSpans(in value: Any?, endingAtDeadline: Bool) -> [ScheduleSpan] {
        guard let list = value as? [Any] else { return [] }
        var result: [ScheduleSpan] = []
        for entry in list {
            guard let object = entry as? [String: Any] else { continue }
            if let span = span(from: object, endingAtDeadline: endingAtDeadline) {
                result.append(span)
            }
        }
        return result
    }

    private static func span(from object: [String: Any], endingAtDeadline: Bool) -> ScheduleSpan? {
        let start = firstDate(object, keys: ["start", "starts_at", "start_at", "begins_at", "begin", "at"])
        let end = firstDate(object, keys: ["end", "ends_at", "end_at", "finishes_at", "finish", "until"])
        let deadline = firstDate(object, keys: ["deadline"])
        if let start, let end, end > start {
            return ScheduleSpan(start: start, end: end)
        }
        if let start, let minutes = durationMinutes(object) {
            return ScheduleSpan(start: start, end: start.addingTimeInterval(minutes * 60))
        }
        if let start {
            let length = endingAtDeadline ? taskFallback : meetingFallback
            return ScheduleSpan(start: start, end: start.addingTimeInterval(length))
        }
        if endingAtDeadline, let deadline {
            return ScheduleSpan(start: deadline.addingTimeInterval(-taskFallback), end: deadline)
        }
        if let end, let startGuess = deadline ?? start, end > startGuess {
            return ScheduleSpan(start: startGuess, end: end)
        }
        return nil
    }

    private static func firstDate(_ object: [String: Any], keys: [String]) -> Date? {
        for key in keys {
            if let text = object[key] as? String, let date = HQTaskParse.parseDate(text) {
                return date
            }
        }
        return nil
    }

    /// `duration_minutes` and `minutes` are minutes. A bare `duration` of
    /// 30 is minutes; a value past 24 hours of minutes is seconds.
    private static func durationMinutes(_ object: [String: Any]) -> Double? {
        if let minutes = number(object["duration_minutes"]) ?? number(object["minutes"]) {
            return minutes > 0 ? minutes : nil
        }
        guard let duration = number(object["duration"]), duration > 0 else { return nil }
        if duration <= 24 * 60 {
            return duration
        }
        return duration / 60
    }

    private static func number(_ value: Any?) -> Double? {
        if let number = value as? Double { return number }
        if let number = value as? Int { return Double(number) }
        if let text = value as? String { return Double(text) }
        return nil
    }
}
