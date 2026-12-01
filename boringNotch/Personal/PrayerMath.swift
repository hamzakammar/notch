//
//  PrayerMath.swift
//  boringNotch
//
//  Pure prayer-time parsing and the next-salah countdown. No network and no
//  settings, so it can be checked without the app.
//

import Foundation

struct PrayerClock: Equatable {
    var hour: Int
    var minute: Int
}

struct PrayerDay: Equatable {
    var fajr: PrayerClock
    var sunrise: PrayerClock?
    var dhuhr: PrayerClock
    var asr: PrayerClock
    var maghrib: PrayerClock
    var isha: PrayerClock
}

struct NextSalah: Equatable {
    var name: String
    var at: Date
}

enum PrayerMath {
    /// Accepts `06:09` and Aladhan's calendar form `06:09 (EST)`.
    static func parseClock(_ raw: String) -> PrayerClock? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let timePart = trimmed.split(whereSeparator: { $0 == " " || $0 == "(" }).first.map(String.init) ?? trimmed
        let bits = timePart.split(separator: ":")
        guard bits.count >= 2,
              let hour = Int(bits[0]),
              let minute = Int(bits[1].prefix { $0.isNumber }),
              (0..<24).contains(hour),
              (0..<60).contains(minute)
        else { return nil }
        return PrayerClock(hour: hour, minute: minute)
    }

    static func date(on day: Date, clock: PrayerClock, calendar: Calendar) -> Date? {
        var parts = calendar.dateComponents([.year, .month, .day], from: day)
        parts.hour = clock.hour
        parts.minute = clock.minute
        parts.second = 0
        return calendar.date(from: parts)
    }

    /// The next of Fajr, Dhuhr, Asr, Maghrib and Isha. After Isha, tomorrow's Fajr.
    static func nextSalah(today: PrayerDay, tomorrowFajr: PrayerClock, now: Date, calendar: Calendar) -> NextSalah? {
        let slots: [(String, PrayerClock)] = [
            ("Fajr", today.fajr),
            ("Dhuhr", today.dhuhr),
            ("Asr", today.asr),
            ("Maghrib", today.maghrib),
            ("Isha", today.isha)
        ]
        for (name, clock) in slots {
            if let at = date(on: now, clock: clock, calendar: calendar), at > now {
                return NextSalah(name: name, at: at)
            }
        }
        guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: now),
              let at = date(on: tomorrow, clock: tomorrowFajr, calendar: calendar)
        else { return nil }
        return NextSalah(name: "Fajr", at: at)
    }

    /// Next Friday at `time`. A time that has already passed today moves to next week.
    static func nextFriday(at time: PrayerClock, now: Date, calendar: Calendar) -> Date? {
        var match = DateComponents()
        match.weekday = 6
        match.hour = time.hour
        match.minute = time.minute
        match.second = 0
        let justBefore = now.addingTimeInterval(-1)
        return calendar.nextDate(after: justBefore, matching: match, matchingPolicy: .nextTime)
    }

    static func countdown(_ interval: TimeInterval) -> String {
        let seconds = max(0, Int(interval.rounded(.down)))
        if seconds < 60 { return "\(seconds)s" }
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        if hours > 0 {
            return "\(hours)h \(minutes)m"
        }
        return "\(minutes)m"
    }

    static func dayKey(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        let year = parts.year ?? 0
        let month = parts.month ?? 0
        let day = parts.day ?? 0
        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    /// Aladhan's month calendar: `data` is a list of days. Verified 2026-11-30
    /// against `/v1/calendar/2026/11` for Kitchener-Waterloo's coordinates.
    static func days(fromAladhan data: Data) -> (timezone: String?, days: [String: PrayerDay]) {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = root["data"] as? [[String: Any]]
        else { return (nil, [:]) }

        var timezone: String?
        var days: [String: PrayerDay] = [:]
        for item in list {
            if timezone == nil, let meta = item["meta"] as? [String: Any], let zone = meta["timezone"] as? String {
                timezone = zone
            }
            guard let timings = item["timings"] as? [String: Any],
                  let date = item["date"] as? [String: Any],
                  let gregorian = date["gregorian"] as? [String: Any],
                  let stamp = gregorian["date"] as? String,
                  let key = dayKey(fromAladhanStamp: stamp),
                  let day = prayerDay(from: timings)
            else { continue }
            days[key] = day
        }
        return (timezone, days)
    }

    static func dayKey(fromAladhanStamp stamp: String) -> String? {
        let bits = stamp.split(separator: "-")
        guard bits.count == 3, bits[0].count <= 2, bits[1].count <= 2, bits[2].count == 4 else { return nil }
        return "\(bits[2])-\(pad(bits[1]))-\(pad(bits[0]))"
    }

    private static func pad(_ value: Substring) -> String {
        let text = String(value)
        return text.count == 1 ? "0\(text)" : text
    }

    static func prayerDay(from timings: [String: Any]) -> PrayerDay? {
        func clock(_ key: String) -> PrayerClock? {
            guard let raw = timings[key] as? String else { return nil }
            return parseClock(raw)
        }
        guard let fajr = clock("Fajr"),
              let dhuhr = clock("Dhuhr"),
              let asr = clock("Asr"),
              let maghrib = clock("Maghrib"),
              let isha = clock("Isha")
        else { return nil }
        return PrayerDay(
            fajr: fajr,
            sunrise: clock("Sunrise"),
            dhuhr: dhuhr,
            asr: asr,
            maghrib: maghrib,
            isha: isha
        )
    }
}
