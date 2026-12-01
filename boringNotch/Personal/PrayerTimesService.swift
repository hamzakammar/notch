//
//  PrayerTimesService.swift
//  boringNotch
//
//  Today's salah times for Kitchener-Waterloo, from Aladhan's calendar
//  endpoint (verified) or from manual times. The month is cached on disk
//  so the countdown still works offline.
//

import Combine
import Defaults
import Foundation

@MainActor
final class PrayerTimesService: ObservableObject {
    static let shared = PrayerTimesService()

    @Published private(set) var next: NextSalah?
    @Published private(set) var today: PrayerDay?
    @Published private(set) var jumuahAt: Date?
    @Published private(set) var sourceLine = ""
    @Published private(set) var todayLine = ""
    @Published private(set) var windows: [PrayerWindow] = []
    @Published private(set) var breaks: [PrayerBreak] = []
    @Published private(set) var attention: PrayerAttention?

    private var openedAttention: Set<String> = []

    private var days: [String: PrayerDay] = [:]
    private var timeZone = TimeZone(identifier: "America/Toronto") ?? .current
    private var timer: Timer?
    private var refreshTask: Task<Void, Never>?
    private var generation = 0

    private init() {}

    func start() {
        stop()
        guard Defaults[.prayerTimesEnabled] else {
            sourceLine = "Prayer times are off"
            today = nil
            next = nil
            jumuahAt = nil
            windows = []
            breaks = []
            attention = nil
            return
        }
        if Defaults[.prayerUseManualTimes] {
            applyManual()
        } else {
            loadCache()
            recompute()
            let token = generation
            refreshTask = Task { await self.refreshFromNetwork(generation: token) }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.recompute()
            }
        }
        scheduleJumuah()
    }

    func stop() {
        generation += 1
        timer?.invalidate()
        timer = nil
        refreshTask?.cancel()
        refreshTask = nil
        PersonalNotifier.cancel(id: "jumuah")
    }

    func refreshNow() {
        guard Defaults[.prayerTimesEnabled] else { return }
        generation += 1
        if Defaults[.prayerUseManualTimes] {
            applyManual()
            scheduleJumuah()
            return
        }
        refreshTask?.cancel()
        let token = generation
        refreshTask = Task { await self.refreshFromNetwork(generation: token) }
    }

    private func applyManual() {
        let manual = Defaults[.prayerManualTimes]
        guard let fajr = PrayerMath.parseClock(manual.fajr),
              let dhuhr = PrayerMath.parseClock(manual.dhuhr),
              let asr = PrayerMath.parseClock(manual.asr),
              let maghrib = PrayerMath.parseClock(manual.maghrib),
              let isha = PrayerMath.parseClock(manual.isha)
        else {
            today = nil
            next = nil
            sourceLine = "Fill in Fajr, Dhuhr, Asr, Maghrib and Isha"
            todayLine = ""
            return
        }
        let day = PrayerDay(
            fajr: fajr,
            sunrise: PrayerMath.parseClock(manual.sunrise),
            dhuhr: dhuhr,
            asr: asr,
            maghrib: maghrib,
            isha: isha
        )
        timeZone = .current
        let key = PrayerMath.dayKey(Date(), calendar: calendar)
        days = [key: day]
        sourceLine = "Manual times"
        recompute()
    }

    private func refreshFromNetwork(generation: Int) async {
        let latitude = Defaults[.prayerLatitude]
        let longitude = Defaults[.prayerLongitude]
        guard (-90...90).contains(latitude), (-180...180).contains(longitude) else {
            sourceLine = "Latitude or longitude is out of range"
            return
        }
        let method = Defaults[.prayerMethod].rawValue
        let now = Date()
        var merged = days
        var zone = timeZone
        var fetched = 0
        for offset in [0, 1] {
            guard let monthDate = calendar.date(byAdding: .month, value: offset, to: now) else { continue }
            let parts = calendar.dateComponents([.year, .month], from: monthDate)
            guard let year = parts.year, let month = parts.month else { continue }
            guard let url = calendarURL(year: year, month: month, latitude: latitude, longitude: longitude, method: method) else { continue }
            do {
                let (data, response) = try await URLSession.shared.data(from: url)
                guard generation == self.generation else { return }
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard (200..<300).contains(code) else {
                    sourceLine = "Aladhan returned \(code). Showing saved times."
                    continue
                }
                let parsed = PrayerMath.days(fromAladhan: data)
                if let name = parsed.timezone, let resolved = TimeZone(identifier: name) {
                    zone = resolved
                }
                merged.merge(parsed.days) { _, new in new }
                fetched += parsed.days.count
            } catch {
                sourceLine = "Offline. Showing saved times."
            }
        }
        guard generation == self.generation else { return }
        if fetched > 0 {
            days = merged
            timeZone = zone
            saveCache(latitude: latitude, longitude: longitude, method: method)
            sourceLine = "Aladhan · \(zone.identifier)"
        } else if days.isEmpty {
            sourceLine = "No saved times, and Aladhan didn't answer"
        }
        recompute()
        scheduleJumuah()
    }

    private func calendarURL(year: Int, month: Int, latitude: Double, longitude: Double, method: Int) -> URL? {
        var components = URLComponents(string: "https://api.aladhan.com/v1/calendar/\(year)/\(month)")
        components?.queryItems = [
            URLQueryItem(name: "latitude", value: String(latitude)),
            URLQueryItem(name: "longitude", value: String(longitude)),
            URLQueryItem(name: "method", value: String(method))
        ]
        return components?.url
    }

    func recompute() {
        let now = Date()
        let cal = calendar
        let key = PrayerMath.dayKey(now, calendar: cal)
        guard let day = days[key] else {
            today = nil
            next = nil
            windows = []
            breaks = []
            attention = nil
            todayLine = days.isEmpty ? "" : "No times cached for today"
            return
        }
        today = day
        let tomorrowKey = cal.date(byAdding: .day, value: 1, to: now).map { PrayerMath.dayKey($0, calendar: cal) }
        let tomorrowFajr = tomorrowKey.flatMap { days[$0]?.fajr } ?? day.fajr
        next = PrayerMath.nextSalah(today: day, tomorrowFajr: tomorrowFajr, now: now, calendar: cal)
        todayLine = [
            "Fajr \(clock(day.fajr))",
            "Dhuhr \(clock(day.dhuhr))",
            "Asr \(clock(day.asr))",
            "Maghrib \(clock(day.maghrib))",
            "Isha \(clock(day.isha))"
        ].joined(separator: "  ·  ")
        jumuahAt = jumuahDate(now: now)
        let built = PrayerPlan.windows(today: day, tomorrowFajr: tomorrowFajr, on: now, calendar: cal)
        var lookahead = built
        if let tomorrow = cal.date(byAdding: .day, value: 1, to: now),
           let fajrAt = PrayerMath.date(on: tomorrow, clock: tomorrowFajr, calendar: cal) {
            lookahead.append(PrayerWindow(name: "Fajr", adhan: fajrAt, ends: fajrAt.addingTimeInterval(90 * 60)))
        }
        windows = lookahead
        let hq = HQDeadlineService.shared
        let busy = hq.scheduleLoaded ? hq.scheduleBusy : []
        breaks = built.map { PrayerPlan.breakSlot(window: $0, busy: busy, hasSchedule: hq.scheduleLoaded) }
        let dayKey = PrayerMath.dayKey(now, calendar: cal)
        let prayed = Set(Defaults[.prayerLog].day == dayKey ? Defaults[.prayerLog].names : [])
        attention = PrayerPlan.attention(
            windows: lookahead,
            now: now,
            dayKey: dayKey,
            prayed: prayed,
            adhanAlerts: Defaults[.prayerAttentionEnabled],
            nudge: Defaults[.prayerNudgeEnabled],
            closing: TimeInterval(max(0, Defaults[.prayerNudgeLeadMinutes]) * 60)
        )
    }

    func isPrayed(_ name: String, now: Date = Date()) -> Bool {
        prayedNames(now: now).contains(name)
    }

    func prayedNames(now: Date = Date()) -> Set<String> {
        let key = PrayerMath.dayKey(now, calendar: calendar)
        let log = Defaults[.prayerLog]
        return Set(log.day == key ? log.names : [])
    }

    func markPrayed(_ name: String) {
        let key = PrayerMath.dayKey(Date(), calendar: calendar)
        Defaults[.prayerLog] = Defaults[.prayerLog].marking(name, on: key)
        recompute()
    }

    /// True the first time this attention key asks to open the notch.
    func consumeOpen(_ key: String) -> Bool {
        if openedAttention.contains(key) { return false }
        openedAttention.insert(key)
        return true
    }

    private func jumuahDate(now: Date) -> Date? {
        guard Defaults[.jumuahReminderEnabled], let clock = PrayerMath.parseClock(Defaults[.jumuahTime]) else { return nil }
        return PrayerMath.nextFriday(at: clock, now: now, calendar: calendar)
    }

    private func scheduleJumuah() {
        PersonalNotifier.cancel(id: "jumuah")
        guard Defaults[.prayerTimesEnabled], Defaults[.jumuahReminderEnabled], let at = jumuahAt else { return }
        let lead = TimeInterval(max(0, Defaults[.jumuahLeadMinutes]) * 60)
        let remind = at.addingTimeInterval(-lead)
        let soon = Date().addingTimeInterval(2)
        let fire = remind > Date() ? remind : min(soon, at.addingTimeInterval(-1))
        guard fire.timeIntervalSinceNow > 1, fire < at else { return }
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        formatter.dateStyle = .none
        formatter.timeZone = timeZone
        PersonalNotifier.schedule(
            id: "jumuah",
            title: "Jumu'ah",
            body: "Jumu'ah at \(formatter.string(from: at))",
            at: fire
        )
    }

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    private func clock(_ clock: PrayerClock) -> String {
        guard let date = PrayerMath.date(on: Date(), clock: clock, calendar: calendar) else { return "" }
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        formatter.dateStyle = .none
        formatter.timeZone = timeZone
        return formatter.string(from: date)
    }

    private func loadCache() {
        guard let data = try? Data(contentsOf: NotchPaths.prayerCacheFile),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return }
        let latitude = root["latitude"] as? Double
        let longitude = root["longitude"] as? Double
        let method = root["method"] as? Int
        guard let latitude, let longitude, let method,
              abs(latitude - Defaults[.prayerLatitude]) < 0.0001,
              abs(longitude - Defaults[.prayerLongitude]) < 0.0001,
              method == Defaults[.prayerMethod].rawValue
        else { return }
        if let name = root["timezone"] as? String, let zone = TimeZone(identifier: name) {
            timeZone = zone
        }
        guard let stored = root["days"] as? [String: Any] else { return }
        var loaded: [String: PrayerDay] = [:]
        for (key, value) in stored {
            let timings = value as? [String: Any] ?? [:]
            if let day = PrayerMath.prayerDay(from: timings) {
                loaded[key] = day
            }
        }
        days = loaded
        if !loaded.isEmpty {
            sourceLine = "Saved times"
        }
    }

    private func saveCache(latitude: Double, longitude: Double, method: Int) {
        var stored: [String: [String: String]] = [:]
        for (key, day) in days {
            var timings = [
                "Fajr": stamp(day.fajr),
                "Dhuhr": stamp(day.dhuhr),
                "Asr": stamp(day.asr),
                "Maghrib": stamp(day.maghrib),
                "Isha": stamp(day.isha)
            ]
            if let sunrise = day.sunrise {
                timings["Sunrise"] = stamp(sunrise)
            }
            stored[key] = timings
        }
        let payload: [String: Any] = [
            "latitude": latitude,
            "longitude": longitude,
            "method": method,
            "timezone": timeZone.identifier,
            "days": stored
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted]) else { return }
        NotchPaths.ensureSupportDirectory()
        try? data.write(to: NotchPaths.prayerCacheFile, options: .atomic)
    }

    private func stamp(_ clock: PrayerClock) -> String {
        String(format: "%02d:%02d", clock.hour, clock.minute)
    }
}
