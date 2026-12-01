//
//  HQDeadlineService.swift
//  boringNotch
//
//  Shows the first task HQ returns for its Today view.
//
//  GET {server}/api/views/today with `Authorization: Bearer`. The server
//  defaults to https://hq.hamzaammar.ca. The key is read from the keychain.
//

import Defaults
import Foundation

@MainActor
final class HQDeadlineService: ObservableObject {
    static let shared = HQDeadlineService()

    @Published private(set) var task: HQTaskSummary?
    @Published private(set) var upcomingLine: String?
    @Published private(set) var line = "Save your HQ API key in Settings"
    @Published private(set) var usingCache = false
    /// Timed blocks, events, and tasks from the last Today payload.
    @Published private(set) var scheduleBusy: [ScheduleSpan] = []
    @Published private(set) var scheduleLoaded = false

    private var timer: Timer?
    private var taskInFlight: Task<Void, Never>?
    private var generation = 0

    private init() {}

    func start() {
        stop()
        guard Defaults[.hqDeadlineEnabled] else {
            task = nil
            upcomingLine = nil
            line = "HQ deadline is off"
            return
        }
        loadCache()
        refresh()
        let minutes = max(1, Defaults[.hqRefreshMinutes])
        timer = Timer.scheduledTimer(withTimeInterval: TimeInterval(minutes * 60), repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refresh()
            }
        }
    }

    func stop() {
        generation += 1
        timer?.invalidate()
        timer = nil
        taskInFlight?.cancel()
        taskInFlight = nil
    }

    func refresh() {
        guard Defaults[.hqDeadlineEnabled] else { return }
        guard let url = HQAPI.todayURL(base: Defaults[.hqEndpoint]) else {
            line = "HQ server is not a URL. It should look like \(HQAPI.defaultBase)."
            return
        }
        guard let key = KeychainStore.get(account: KeychainStore.hqAccount), !key.isEmpty else {
            line = "No HQ API key saved. Save it in Settings. Notch will call \(url.absoluteString)."
            return
        }
        generation += 1
        let token = generation
        taskInFlight?.cancel()
        taskInFlight = Task { await self.fetch(url, key: key, generation: token) }
    }

    private func fetch(_ url: URL, key: String, generation: Int) async {
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard generation == self.generation else { return }
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(code) else {
                let reason = (code == 401 || code == 403) ? "HQ rejected the API key" : "HQ returned \(code)"
                line = task == nil ? "\(reason) from \(url.absoluteString)." : "\(reason). Showing the last task."
                usingCache = task != nil
                return
            }
            switch HQTaskParse.readToday(data) {
            case .unreadable:
                line = "HQ replied from \(url.absoluteString), but not in the /api/views/today shape."
            case .today(let snapshot):
                task = snapshot.task
                upcomingLine = snapshot.upcoming.map { self.scheduleLine($0) }
                usingCache = false
                line = snapshot.task == nil ? "Nothing in Today" : "From HQ"
                if let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    scheduleBusy = PrayerPlan.busySpans(in: root)
                    scheduleLoaded = PrayerPlan.hasSchedule(in: root)
                }
                saveCache(snapshot.task)
                PrayerTimesService.shared.recompute()
            }
        } catch {
            if task != nil {
                usingCache = true
                line = "Couldn't reach HQ (\(error.localizedDescription)). Showing the last task."
            } else {
                line = "Couldn't reach \(url.absoluteString). \(error.localizedDescription)"
            }
        }
    }

    private func scheduleLine(_ item: HQWhenItem) -> String {
        guard let when = item.when else { return "\(item.kind) · \(item.title)" }
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return "\(item.kind) · \(item.title) · \(formatter.string(from: when))"
    }

    private func deadlineLine(_ date: Date?, prefix: String) -> String {
        guard let date else { return "\(prefix) · no deadline" }
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return "\(prefix) · \(formatter.string(from: date))"
    }

    private func loadCache() {
        guard let data = try? Data(contentsOf: NotchPaths.hqCacheFile),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let title = root["title"] as? String
        else { return }
        let deadline = (root["deadline"] as? String).flatMap(HQTaskParse.parseDate)
        task = HQTaskSummary(
            id: root["id"] as? String ?? "",
            title: title,
            deadline: deadline,
            status: nil,
            nextAction: root["next_action"] as? String
        )
        usingCache = true
        line = deadlineLine(deadline, prefix: "Saved")
    }

    private func saveCache(_ summary: HQTaskSummary?) {
        NotchPaths.ensureSupportDirectory()
        if let summary {
            var payload: [String: Any] = ["title": summary.title, "id": summary.id]
            if let deadline = summary.deadline {
                payload["deadline"] = HQTaskParse.isoString(deadline)
            }
            if let nextAction = summary.nextAction, !nextAction.isEmpty {
                payload["next_action"] = nextAction
            }
            if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted]) {
                try? data.write(to: NotchPaths.hqCacheFile, options: .atomic)
            }
        } else {
            try? FileManager.default.removeItem(at: NotchPaths.hqCacheFile)
        }
    }
}
