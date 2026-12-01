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

struct PrayerBreak: Codable, Equatable {
    var name: String
    var adhan: Date
    /// When to pray: the start of a free gap of at least ten minutes, or the adhan.
    var prayAt: Date
    /// True when `prayAt` is the adhan, including when no gap is long enough.
    var fellBackToAdhan: Bool
}

struct PrayerFocus: Equatable {
    var window: PrayerWindow
    var slot: PrayerBreak
    /// The open, unmarked prayer. Nil when no window is open.
    var buttonName: String?
}

struct StoredPrayerSlots: Codable, Equatable {
    var day: String
    var slots: [PrayerBreak]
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
    /// A one-minute crack between meetings is not a time to pray.
    static let minimumGap: TimeInterval = 10 * 60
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

    /// The first gap inside the window that lasts at least `minimumGap`.
    /// Shorter cracks are skipped. The end of the gap is kept only so the
    /// length can be checked; the notch never says when free time ends.
    static func firstFreeGap(windowStart: Date, windowEnd: Date, busy: [ScheduleSpan]) -> (start: Date, end: Date)? {
        guard windowEnd > windowStart else { return nil }
        let clipped = busy.compactMap { span -> ScheduleSpan? in
            let start = max(span.start, windowStart)
            let end = min(span.end, windowEnd)
            return end > start ? ScheduleSpan(start: start, end: end) : nil
        }.sorted { $0.start < $1.start }

        var cursor = windowStart
        for span in clipped {
            if span.start > cursor, span.start.timeIntervalSince(cursor) >= minimumGap {
                return (cursor, span.start)
            }
            if span.end > cursor {
                cursor = span.end
            }
        }
        if windowEnd.timeIntervalSince(cursor) >= minimumGap {
            return (cursor, windowEnd)
        }
        return nil
    }

    static func breakSlot(window: PrayerWindow, busy: [ScheduleSpan], hasSchedule: Bool) -> PrayerBreak {
        let adhan = PrayerBreak(name: window.name, adhan: window.adhan, prayAt: window.adhan, fellBackToAdhan: true)
        guard hasSchedule, let gap = firstFreeGap(windowStart: window.adhan, windowEnd: window.ends, busy: busy) else {
            return adhan
        }
        let atAdhan = gap.start.timeIntervalSince(window.adhan) < 60
        return PrayerBreak(name: window.name, adhan: window.adhan, prayAt: gap.start, fellBackToAdhan: atAdhan)
    }

    /// Prefer today's saved slots until a schedule is loaded, so a slow HQ
    /// refresh does not replace them with the adhan.
    static func slotsToKeep(fresh: [PrayerBreak], saved: StoredPrayerSlots?, day: String, scheduleLoaded: Bool) -> (slots: [PrayerBreak], persist: Bool) {
        if scheduleLoaded {
            return (fresh, true)
        }
        guard let saved, saved.day == day else {
            return (fresh, true)
        }
        let merged = fresh.map { item in
            saved.slots.first {
                $0.name == item.name && abs($0.adhan.timeIntervalSince(item.adhan)) < 90
            } ?? item
        }
        return (merged, merged != saved.slots)
    }

    static func slot(for window: PrayerWindow, in slots: [PrayerBreak]) -> PrayerBreak {
        if let match = slots.first(where: {
            $0.name == window.name && abs($0.adhan.timeIntervalSince(window.adhan)) < 90
        }) {
            return match
        }
        return PrayerBreak(name: window.name, adhan: window.adhan, prayAt: window.adhan, fellBackToAdhan: true)
    }

    /// The line is the next time still ahead. A window that has ended is
    /// hidden. One button remains for the window that is open, if it is not
    /// marked yet.
    static func focus(windows: [PrayerWindow], slots: [PrayerBreak], now: Date, prayed: Set<String>) -> PrayerFocus? {
        let ordered = windows.sorted { $0.adhan < $1.adhan }
        let current = ordered.first { now >= $0.adhan && now < $0.ends && !prayed.contains($0.name) }
        let upcoming = ordered.first { window in
            !prayed.contains(window.name) && now < window.ends && slot(for: window, in: slots).prayAt > now
        }
        guard let window = upcoming ?? current else { return nil }
        return PrayerFocus(
            window: window,
            slot: slot(for: window, in: slots),
            buttonName: current?.name
        )
    }

    /// One line. A later gap reads `Asr 2:29 · free at 3:10`. The adhan itself
    /// reads `Asr in 28m`, then the name once that time has passed.
    static func openLine(focus: PrayerFocus, now: Date, calendar: Calendar, useSlot: Bool) -> String {
        let name = focus.window.name
        let slot = focus.slot
        if useSlot, !slot.fellBackToAdhan, now < slot.prayAt {
            let adhan = clockText(focus.window.adhan, calendar: calendar)
            let free = clockText(slot.prayAt, calendar: calendar)
            return "\(name) \(adhan) · free at \(free)"
        }
        if now < focus.window.adhan {
            return "\(name) in \(PrayerMath.countdown(focus.window.adhan.timeIntervalSince(now)))"
        }
        return name
    }

    /// Settings only. Same words as the notch, for every stored slot.
    static func storedLine(_ slot: PrayerBreak, calendar: Calendar) -> String {
        let adhan = clockText(slot.adhan, calendar: calendar)
        if slot.fellBackToAdhan {
            return "\(slot.name) at \(adhan)"
        }
        return "\(slot.name) \(adhan) · free at \(clockText(slot.prayAt, calendar: calendar))"
    }

    /// Closed-notch text only in the last `lead` before the stored time to
    /// pray, or while a window that has not been marked prayed is inside `closing`.
    static func closedCue(
        windows: [PrayerWindow],
        slots: [PrayerBreak],
        now: Date,
        lead: TimeInterval,
        closing: TimeInterval,
        prayed: Set<String>
    ) -> ClosedPrayerCue? {
        let upcoming = windows
            .filter { now < $0.ends && !prayed.contains($0.name) }
            .sorted { $0.adhan < $1.adhan }
        if let next = upcoming.first(where: { slot(for: $0, in: slots).prayAt > now }),
           slot(for: next, in: slots).prayAt.timeIntervalSince(now) <= lead {
            let at = slot(for: next, in: slots).prayAt
            return .beforeAdhan(name: next.name, at: at)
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
        slots: [PrayerBreak],
        now: Date,
        dayKey: String,
        prayed: Set<String>,
        adhanAlerts: Bool,
        nudge: Bool,
        closing: TimeInterval
    ) -> PrayerAttention? {
        if adhanAlerts,
           let hit = windows.last(where: { window in
               let at = slot(for: window, in: slots).prayAt
               return now >= at && now < at.addingTimeInterval(adhanVisible) && now < window.ends && !prayed.contains(window.name)
           }) {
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
}

enum PrayerSlotStore {
    static func read(from url: URL) -> StoredPrayerSlots? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(StoredPrayerSlots.self, from: data)
    }

    static func write(_ stored: StoredPrayerSlots, to url: URL) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(stored) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}

private extension PrayerPlan {
    static func readSpans(in value: Any?, endingAtDeadline: Bool) -> [ScheduleSpan] {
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
