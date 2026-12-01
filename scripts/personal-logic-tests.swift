import Foundation

private var failures: [String] = []

private func expect(_ condition: Bool, _ message: String) {
    if !condition {
        failures.append(message)
    }
}

@main
enum PersonalLogicTests {
    static func main() {
        run()
    }
}

private func run() {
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
{"date":"2026-12-01","tasks":[{"id":"tsk_test","title":"Example task","status":"inbox","priority":"high","deadline":"2026-12-03T02:35:00.000Z","next_action":"Send the note","progress":0}],"blocks":[{"title":"Deep work","start":"2026-12-01T15:00:00Z"}],"events":[{"name":"Standup","start":"2026-12-01T14:00:00Z"}]}
""".data(using: .utf8)!
let earlier = ISO8601DateFormatter().date(from: "2026-12-01T13:00:00Z")!
if case .today(let snapshot) = HQTaskParse.readToday(hq, now: earlier) {
    expect(snapshot.task?.title == "Example task", "hq title")
    expect(snapshot.task?.nextAction == "Send the note", "hq next")
    expect(snapshot.task?.deadline != nil, "hq deadline")
    expect(snapshot.upcoming?.kind == "Event" && snapshot.upcoming?.title == "Standup", "next event")
} else {
    expect(false, "hq parse")
}
let empty = """
{"date":"2026-12-01","tasks":[],"blocks":[],"events":[]}
""".data(using: .utf8)!
if case .today(let snapshot) = HQTaskParse.readToday(empty, now: earlier) {
    expect(snapshot.task == nil, "empty today")
} else {
    expect(false, "empty today shape")
}
expect(HQTaskParse.readToday(Data("nope".utf8)) == .unreadable, "bad hq")
expect(HQAPI.todayURL(base: "")?.absoluteString == "https://hq.hamzaammar.ca/api/views/today", "default hq url")
expect(HQAPI.todayURL(base: "https://hq.hamzaammar.ca/")?.absoluteString == "https://hq.hamzaammar.ca/api/views/today", "origin hq url")
expect(HQAPI.todayURL(base: "https://hq.hamzaammar.ca/api/views/today")?.absoluteString == "https://hq.hamzaammar.ca/api/views/today", "full hq url")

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

var slotCalendar = Calendar(identifier: .gregorian)
slotCalendar.timeZone = TimeZone(identifier: "America/Toronto")!
let slotDay = slotCalendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 12))!
let slotToday = PrayerDay(
    fajr: PrayerClock(hour: 6, minute: 9),
    sunrise: PrayerClock(hour: 7, minute: 34),
    dhuhr: PrayerClock(hour: 12, minute: 11),
    asr: PrayerClock(hour: 15, minute: 15),
    maghrib: PrayerClock(hour: 17, minute: 0),
    isha: PrayerClock(hour: 18, minute: 20)
)
let slotWindows = PrayerPlan.windows(today: slotToday, tomorrowFajr: PrayerClock(hour: 6, minute: 10), on: slotDay, calendar: slotCalendar)
let asrWindow = slotWindows.first { $0.name == "Asr" }!
let busyJSON = """
{"blocks":[{"title":"Deep work","start":"2026-12-01T20:15:00Z","end":"2026-12-01T20:40:00Z"}],"events":[{"name":"Call","start":"2026-12-01T21:10:00Z","end":"2026-12-01T22:00:00Z"}],"tasks":[{"title":"Send the note","deadline":"2026-12-01T17:00:00Z"}]}
""".data(using: .utf8)!
let busyRoot = try! JSONSerialization.jsonObject(with: busyJSON) as! [String: Any]
let busy = PrayerPlan.busySpans(in: busyRoot)
expect(PrayerPlan.hasSchedule(in: busyRoot), "hq schedule")
expect(busy.contains { $0.start == ISO8601DateFormatter().date(from: "2026-12-01T16:45:00Z")! }, "task before deadline")
let asrSlot = PrayerPlan.breakSlot(window: asrWindow, busy: busy, hasSchedule: true)
expect(asrSlot.prayAt == slotCalendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 15, minute: 40))!, "asr free at 3:40")
expect(!asrSlot.fellBackToAdhan, "asr slot is later than the adhan")
expect(PrayerPlan.storedLine(asrSlot, calendar: slotCalendar) == "Asr 3:15 · free at 3:40", "asr stored line \(PrayerPlan.storedLine(asrSlot, calendar: slotCalendar))")
let fallback = PrayerPlan.breakSlot(window: asrWindow, busy: [], hasSchedule: false)
expect(fallback.fellBackToAdhan && fallback.prayAt == asrWindow.adhan, "adhan fallback")
let beforeAsr = slotCalendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 14, minute: 47))!
let fallbackFocus = PrayerPlan.focus(windows: [asrWindow], slots: [fallback], now: beforeAsr, prayed: [])!
expect(PrayerPlan.openLine(focus: fallbackFocus, now: beforeAsr, calendar: slotCalendar, useSlot: true) == "Asr in 28m", "adhan countdown \(PrayerPlan.openLine(focus: fallbackFocus, now: beforeAsr, calendar: slotCalendar, useSlot: true))")
let slotFocus = PrayerPlan.focus(windows: [asrWindow], slots: [asrSlot], now: beforeAsr, prayed: [])!
expect(PrayerPlan.openLine(focus: slotFocus, now: beforeAsr, calendar: slotCalendar, useSlot: true) == "Asr 3:15 · free at 3:40", "later slot line")

func slotDate(_ hour: Int, _ minute: Int, day: Int = 1) -> Date {
    slotCalendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
}
let shortAsr = PrayerWindow(name: "Asr", adhan: slotDate(14, 29), ends: slotDate(16, 47))
let shortBusy = [ScheduleSpan(start: slotDate(14, 30), end: slotDate(15, 10))]
let shortSlot = PrayerPlan.breakSlot(window: shortAsr, busy: shortBusy, hasSchedule: true)
expect(shortSlot.prayAt == slotDate(15, 10), "skip the one-minute gap")
let shortNow = slotDate(14, 1)
let shortFocus = PrayerPlan.focus(windows: [shortAsr], slots: [shortSlot], now: shortNow, prayed: [])!
expect(PrayerPlan.openLine(focus: shortFocus, now: shortNow, calendar: slotCalendar, useSlot: true) == "Asr 2:29 · free at 3:10", "pray-at line \(PrayerPlan.openLine(focus: shortFocus, now: shortNow, calendar: slotCalendar, useSlot: true))")
let nineMinute = [ScheduleSpan(start: slotDate(14, 38), end: slotDate(15, 0))]
let nineSlot = PrayerPlan.breakSlot(window: shortAsr, busy: nineMinute, hasSchedule: true)
expect(nineSlot.prayAt == slotDate(15, 0), "skip a 9 minute gap")

let dhuhrWindow = slotWindows.first { $0.name == "Dhuhr" }!
let dhuhrBusy = [ScheduleSpan(start: dhuhrWindow.adhan, end: slotDate(12, 45))]
let dhuhrSlot = PrayerPlan.breakSlot(window: dhuhrWindow, busy: dhuhrBusy, hasSchedule: true)
expect(dhuhrSlot.prayAt == slotDate(12, 45) && !dhuhrSlot.fellBackToAdhan, "dhuhr waits until 12:45")
expect(PrayerPlan.storedLine(dhuhrSlot, calendar: slotCalendar) == "Dhuhr 12:11 · free at 12:45", "dhuhr line")
let waitingDhuhr = PrayerPlan.focus(windows: [dhuhrWindow], slots: [dhuhrSlot], now: slotDate(12, 20), prayed: [])!
expect(waitingDhuhr.buttonName == "Dhuhr", "dhuhr window is open")
expect(PrayerPlan.openLine(focus: waitingDhuhr, now: slotDate(12, 20), calendar: slotCalendar, useSlot: true) == "Dhuhr 12:11 · free at 12:45", "dhuhr notch line")

let ishaShort = PrayerWindow(name: "Isha", adhan: slotDate(18, 12), ends: slotDate(6, 10, day: 2))
let ishaBusy = [ScheduleSpan(start: slotDate(18, 15), end: ishaShort.ends)]
let ishaSlot = PrayerPlan.breakSlot(window: ishaShort, busy: ishaBusy, hasSchedule: true)
expect(ishaSlot.fellBackToAdhan && ishaSlot.prayAt == ishaShort.adhan, "isha gap under 10 minutes falls back")

let plainSlots = slotWindows.map { PrayerPlan.breakSlot(window: $0, busy: [], hasSchedule: false) }
let duringDhuhr = slotDate(12, 30)
let openDhuhr = PrayerPlan.focus(windows: slotWindows, slots: plainSlots, now: duringDhuhr, prayed: [])!
expect(openDhuhr.window.name == "Asr" && openDhuhr.buttonName == "Dhuhr", "next line, one button for the open window")
let markedDhuhr = PrayerPlan.focus(windows: slotWindows, slots: plainSlots, now: duringDhuhr, prayed: ["Dhuhr"])!
expect(markedDhuhr.window.name == "Asr" && markedDhuhr.buttonName == nil, "marked prayer steps aside")
let duringAsr = slotDate(15, 20)
let openAsr = PrayerPlan.focus(windows: slotWindows, slots: plainSlots, now: duringAsr, prayed: ["Dhuhr"])!
expect(openAsr.window.name == "Maghrib" && openAsr.buttonName == "Asr", "next line stays up, one button for the open prayer")
let asrCountdown = slotDate(14, 47)
let beforeAsrFocus = PrayerPlan.focus(windows: slotWindows, slots: plainSlots, now: asrCountdown, prayed: [])!
expect(beforeAsrFocus.window.name == "Asr" && beforeAsrFocus.buttonName == "Dhuhr", "asr countdown while dhuhr is open")
expect(PrayerPlan.openLine(focus: beforeAsrFocus, now: asrCountdown, calendar: slotCalendar, useSlot: true) == "Asr in 28m", "the one line is the next prayer")
let afterFajr = slotDate(8, 0)
let skippedFajr = PrayerPlan.focus(windows: slotWindows, slots: plainSlots, now: afterFajr, prayed: [])!
expect(skippedFajr.window.name == "Dhuhr", "passed fajr stays hidden")

let kept = PrayerPlan.slotsToKeep(fresh: plainSlots, saved: StoredPrayerSlots(day: "2026-12-01", slots: [asrSlot]), day: "2026-12-01", scheduleLoaded: false)
expect(kept.slots.first { $0.name == "Asr" }?.prayAt == asrSlot.prayAt, "keep stored slot until the schedule loads")
let unchanged = PrayerPlan.slotsToKeep(fresh: [asrSlot], saved: StoredPrayerSlots(day: "2026-12-01", slots: [asrSlot]), day: "2026-12-01", scheduleLoaded: false)
expect(!unchanged.persist && unchanged.slots == [asrSlot], "leave an unchanged slot file alone")
let replaced = PrayerPlan.slotsToKeep(fresh: [asrSlot], saved: StoredPrayerSlots(day: "2026-12-01", slots: plainSlots), day: "2026-12-01", scheduleLoaded: true)
expect(replaced.persist && replaced.slots == [asrSlot], "a loaded schedule replaces the file")
let slotFile = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
    .appendingPathComponent("notch-slots-\(UUID().uuidString).json")
PrayerSlotStore.write(StoredPrayerSlots(day: "2026-12-01", slots: [shortSlot]), to: slotFile)
expect(PrayerSlotStore.read(from: slotFile) == StoredPrayerSlots(day: "2026-12-01", slots: [shortSlot]), "slots persist")
try? FileManager.default.removeItem(at: slotFile)

let fifteen = TimeInterval(15 * 60)
let twenty = TimeInterval(20 * 60)
let before = slotCalendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 15, minute: 5))!
expect(PrayerPlan.closedCue(windows: slotWindows, slots: plainSlots, now: before, lead: fifteen, closing: twenty, prayed: []) == .beforeAdhan(name: "Asr", at: asrWindow.adhan), "15 min cue")
let tooEarly = slotCalendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 14, minute: 0))!
expect(PrayerPlan.closedCue(windows: slotWindows, slots: plainSlots, now: tooEarly, lead: fifteen, closing: twenty, prayed: []) == nil, "no early cue")
let closingNow = slotCalendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 16, minute: 40))!
expect(PrayerPlan.closedCue(windows: slotWindows, slots: plainSlots, now: closingNow, lead: fifteen, closing: twenty, prayed: []) == .windowClosing(name: "Asr", ends: asrWindow.ends), "window closing")
expect(PrayerPlan.closedCue(windows: slotWindows, slots: plainSlots, now: closingNow, lead: fifteen, closing: twenty, prayed: ["Asr"]) == nil, "prayed skips nudge cue")
let delayedSlots = plainSlots.map { $0.name == "Asr" ? asrSlot : $0 }
let afterDhuhr = slotDate(15, 20)
expect(PrayerPlan.closedCue(windows: slotWindows, slots: delayedSlots, now: afterDhuhr, lead: fifteen, closing: twenty, prayed: []) == nil, "countdown waits for the stored time")
let nearSlot = slotDate(15, 30)
expect(PrayerPlan.closedCue(windows: slotWindows, slots: delayedSlots, now: nearSlot, lead: fifteen, closing: twenty, prayed: []) == .beforeAdhan(name: "Asr", at: asrSlot.prayAt), "countdown to the free time")
let atAdhan = asrWindow.adhan.addingTimeInterval(30)
expect(PrayerPlan.attention(windows: slotWindows, slots: plainSlots, now: atAdhan, dayKey: "2026-12-01", prayed: [], adhanAlerts: true, nudge: true, closing: twenty)?.kind == .adhan, "adhan pulse")
expect(PrayerPlan.attention(windows: slotWindows, slots: delayedSlots, now: atAdhan, dayKey: "2026-12-01", prayed: [], adhanAlerts: true, nudge: true, closing: twenty) == nil, "later slot does not pulse at the adhan")
expect(PrayerPlan.attention(windows: slotWindows, slots: delayedSlots, now: asrSlot.prayAt.addingTimeInterval(30), dayKey: "2026-12-01", prayed: [], adhanAlerts: true, nudge: true, closing: twenty)?.kind == .adhan, "pulse when the stored time starts")
expect(PrayerPlan.attention(windows: slotWindows, slots: plainSlots, now: atAdhan, dayKey: "2026-12-01", prayed: ["Asr"], adhanAlerts: true, nudge: true, closing: twenty) == nil, "prayed quiets adhan")
expect(PrayerPlan.attention(windows: slotWindows, slots: plainSlots, now: closingNow, dayKey: "2026-12-01", prayed: [], adhanAlerts: true, nudge: true, closing: twenty)?.kind == .closing, "closing pulse")
expect(PrayerPlan.attention(windows: slotWindows, slots: plainSlots, now: atAdhan, dayKey: "2026-12-01", prayed: [], adhanAlerts: false, nudge: false, closing: twenty) == nil, "visual toggles off")
let marked = PrayerLog.empty.marking("Asr", on: "2026-12-01")
expect(marked.contains("Asr", on: "2026-12-01"), "prayed log")
expect(!marked.contains("Asr", on: "2026-12-02"), "prayed is per day")

let secretURL = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
    .appendingPathComponent("notch-secret-\(UUID().uuidString)")
do {
    try LocalSecretFile.write("secret-value", to: secretURL)
    let attrs = try FileManager.default.attributesOfItem(atPath: secretURL.path)
    let mode: Int
    if let number = attrs[.posixPermissions] as? Int {
        mode = number
    } else if let number = attrs[.posixPermissions] as? NSNumber {
        mode = number.intValue
    } else {
        mode = -1
    }
    expect(mode & 0o777 == 0o600, "secret mode \(String(mode, radix: 8))")
    expect(LocalSecretFile.read(from: secretURL) == "secret-value", "secret read")
    LocalSecretFile.delete(secretURL)
    expect(LocalSecretFile.read(from: secretURL) == nil, "secret deleted")
} catch {
    expect(false, "secret file \(error)")
}

if failures.isEmpty {
    print("ok")
} else {
    print("FAILED")
    for failure in failures {
        print(" - \(failure)")
    }
    exit(1)
}
}
