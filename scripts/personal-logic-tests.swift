import Foundation

private var failures: [String] = []

private func expect(_ condition: Bool, _ message: String) {
    if !condition {
        failures.append(message)
    }
}

let calendarJSON = """
{"code":200,"data":[{"timings":{"Fajr":"06:09 (EST)","Sunrise":"07:34 (EST)","Dhuhr":"12:11 (EST)","Asr":"14:29 (EST)","Maghrib":"16:47 (EST)","Isha":"18:12 (EST)"},"date":{"gregorian":{"date":"30-11-2026"}},"meta":{"timezone":"America/Toronto","latitude":43.4516}}]}
""".data(using: .utf8)!

let parsed = PrayerMath.days(fromAladhan: calendarJSON)
expect(parsed.timezone == "America/Toronto", "timezone")
expect(parsed.days["2026-11-30"]?.fajr == PrayerClock(hour: 6, minute: 9), "fajr clock")
expect(parsed.days["2026-11-30"]?.isha == PrayerClock(hour: 18, minute: 12), "isha clock")
expect(PrayerMath.parseClock("6:09") == PrayerClock(hour: 6, minute: 9), "short clock")
expect(PrayerMath.parseClock("nope") == nil, "bad clock")

var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = TimeZone(identifier: "America/Toronto")!
let day = parsed.days["2026-11-30"]!
let afternoon = PrayerMath.date(on: calendar.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 13))!, clock: PrayerClock(hour: 13, minute: 0), calendar: calendar)!
let next = PrayerMath.nextSalah(today: day, tomorrowFajr: day.fajr, now: afternoon, calendar: calendar)
expect(next?.name == "Asr", "next is asr, got \(next?.name ?? "nil")")

let night = PrayerMath.date(on: afternoon, clock: PrayerClock(hour: 19, minute: 0), calendar: calendar)!
let afterIsha = PrayerMath.nextSalah(today: day, tomorrowFajr: PrayerClock(hour: 6, minute: 10), now: night, calendar: calendar)
expect(afterIsha?.name == "Fajr", "after isha")
if let at = afterIsha?.at {
    let parts = calendar.dateComponents([.day, .hour, .minute], from: at)
    expect(parts.day == 1 && parts.hour == 6 && parts.minute == 10, "tomorrow fajr \(parts)")
}

let friday = PrayerMath.nextFriday(at: PrayerClock(hour: 13, minute: 30), now: afternoon, calendar: calendar)
expect(friday.map { calendar.component(.weekday, from: $0) } == 6, "friday")

let hq = """
{"count":1,"tasks":[{"id":"tsk_test","title":"Example task","status":"inbox","deadline":"2026-12-03T02:35:00.000Z","version":1}],"next_cursor":null}
""".data(using: .utf8)!
if case .list(let task?) = HQTaskParse.readToday(hq) {
    expect(task.title == "Example task", "hq title")
    expect(task.deadline != nil, "hq deadline")
} else {
    expect(false, "hq parse")
}
let empty = """
{"count":0,"tasks":[],"next_cursor":null}
""".data(using: .utf8)!
if case .list(nil) = HQTaskParse.readToday(empty) {
} else {
    expect(false, "empty today")
}
expect(HQTaskParse.readToday(Data("nope".utf8)) == .unreadable, "bad hq")

let agentJSON = """
{"id":"claude:abc","name":"Claude Code","state":"waiting","summary":"Needs approval","updatedAt":"2026-11-30T23:00:00Z","context":[{"kind":"file","label":"MixerView.swift"}]}
""".data(using: .utf8)!
let agents = AgentFeed.applying(agentJSON, to: [])
expect(agents?.first?.state == "waiting", "agent state")
expect(agents?.first?.context.first?.kind == "file", "agent file")
let done = AgentFeed.upsert(agents ?? [], AgentRecord(id: "claude:abc", name: "Claude Code", state: "done", summary: "", updatedAt: Date(), context: []))
expect(done.first?.state == "done", "agent done")
expect(done.first?.summary == "Needs approval", "kept summary")
expect(done.first?.context.count == 1, "kept context")

expect(FocusRules.normalizedDomains(["Instagram.com", "instagram.com", "nope", "instagram.com\nevil.com"]) == ["instagram.com"], "domains")
expect(!FocusRules.isValidDomain("*.x.com"), "wildcard")

expect(PrayerMath.countdown(45) == "45s", "seconds")
expect(PrayerMath.countdown(90) == "1m", "minutes")
expect(PrayerMath.countdown(3700) == "1h 1m", "hours")

if failures.isEmpty {
    print("ok")
} else {
    print("FAILED")
    for failure in failures {
        print(" - \(failure)")
    }
    exit(1)
}
