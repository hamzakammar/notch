//
//  PersonalCoordinator.swift
//  boringNotch
//
//  Starts the personal features and picks the one line the closed notch shows.
//

import Combine
import Defaults
import Foundation

struct ClosedStatusLine: Equatable {
    var icon: String
    var text: String
    var urgent: Bool
}

@MainActor
final class PersonalCoordinator: ObservableObject {
    static let shared = PersonalCoordinator()

    private var cancellables = Set<AnyCancellable>()
    private var started = false

    private init() {}

    func start() {
        guard !started else { return }
        started = true
        PersonalNotifier.requestAccess()
        HQBoardService.shared.start()
        PrayerTimesService.shared.start()
        HQDeadlineService.shared.start()
        observeSettings()
        for service in [
            HQBoardService.shared.objectWillChange,
            PrayerTimesService.shared.objectWillChange,
            HQDeadlineService.shared.objectWillChange,
            FocusModeService.shared.objectWillChange
        ] {
            service.sink { [weak self] _ in
                self?.objectWillChange.send()
            }.store(in: &cancellables)
        }
    }

    func stop() {
        HQBoardService.shared.stop()
        PrayerTimesService.shared.stop()
        HQDeadlineService.shared.stop()
    }

    var closedLine: ClosedStatusLine? {
        let now = Date()
        // Prayer cues stay inside the closed notch, including while focus is running.
        // Focus is not paused or ended.
        if Defaults[.prayerTimesEnabled], Defaults[.prayerClosedCountdownEnabled],
           let cue = prayerCue(now: now) {
            switch cue {
            case .beforeAdhan(let name, let at):
                return ClosedStatusLine(icon: "moon.stars.fill", text: "\(name) \(PrayerMath.countdown(at.timeIntervalSince(now)))", urgent: true)
            case .windowClosing(let name, let ends):
                return ClosedStatusLine(icon: "moon.stars.fill", text: "\(name) ends \(PrayerMath.countdown(ends.timeIntervalSince(now)))", urgent: true)
            }
        }
        if Defaults[.focusModeEnabled], FocusModeService.shared.active, let ends = FocusModeService.shared.endsAt {
            return ClosedStatusLine(icon: "moon.fill", text: "Focus \(PrayerMath.countdown(ends.timeIntervalSince(now)))", urgent: true)
        }
        if Defaults[.showHQTab], let count = HQBoard.closedCount(HQBoardService.shared.needsYou) {
            return ClosedStatusLine(icon: "person.fill.questionmark", text: count, urgent: true)
        }
        if Defaults[.prayerTimesEnabled], Defaults[.jumuahReminderEnabled], let at = PrayerTimesService.shared.jumuahAt {
            let until = at.timeIntervalSince(now)
            let lead = TimeInterval(max(0, Defaults[.jumuahLeadMinutes]) * 60)
            if until > 0, until <= lead {
                return ClosedStatusLine(icon: "building.columns.fill", text: "Jumu'ah \(PrayerMath.countdown(until))", urgent: true)
            }
        }
        if Defaults[.hqDeadlineEnabled], let task = HQDeadlineService.shared.task {
            let when = task.deadline.map { deadlineText($0, now: now) } ?? "no deadline"
            return ClosedStatusLine(icon: "checklist", text: "\(task.title) · \(when)", urgent: false)
        }
        return nil
    }

    private func prayerCue(now: Date) -> ClosedPrayerCue? {
        let service = PrayerTimesService.shared
        let prayed = service.prayedNames(now: now)
        return PrayerPlan.closedCue(
            windows: service.windows,
            slots: service.breaks,
            now: now,
            lead: TimeInterval(max(0, Defaults[.prayerClosedLeadMinutes]) * 60),
            closing: TimeInterval(max(0, Defaults[.prayerNudgeLeadMinutes]) * 60),
            prayed: prayed
        )
    }

    private func deadlineText(_ date: Date, now: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = now.timeIntervalSince(date) > -36 * 3600 && date.timeIntervalSince(now) < 36 * 3600 ? .none : .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    private func observeSettings() {
        Defaults.publisher(.showHQTab).sink { _ in
            Task { @MainActor in HQBoardService.shared.start() }
        }.store(in: &cancellables)
        Defaults.publisher(.prayerTimesEnabled).sink { _ in
            Task { @MainActor in PrayerTimesService.shared.start() }
        }.store(in: &cancellables)
        Defaults.publisher(.prayerUseManualTimes).sink { _ in
            Task { @MainActor in PrayerTimesService.shared.refreshNow() }
        }.store(in: &cancellables)
        Defaults.publisher(.prayerMethod).sink { _ in
            Task { @MainActor in PrayerTimesService.shared.refreshNow() }
        }.store(in: &cancellables)
        Defaults.publisher(.jumuahReminderEnabled).sink { _ in
            Task { @MainActor in PrayerTimesService.shared.refreshNow() }
        }.store(in: &cancellables)
        Defaults.publisher(.hqDeadlineEnabled).sink { _ in
            Task { @MainActor in HQDeadlineService.shared.start() }
        }.store(in: &cancellables)
    }
}
