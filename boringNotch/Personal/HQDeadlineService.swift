//
//  HQDeadlineService.swift
//  boringNotch
//
//  Shows the first task HQ returns for its Today view.
//
//  Assumption, checked 2026-11-30: HQ's MCP tool `list_tasks` returns
//  `{ "count", "tasks": [ { "id", "title", "deadline", "status", ... } ], "next_cursor" }`
//  with `deadline` as ISO-8601 or null. No HTTP API for that tool was found,
//  so this does not guess a path. Settings hold the full URL. The API key
//  is sent as `Authorization: Bearer` and is read from the keychain.
//

import Defaults
import Foundation

@MainActor
final class HQDeadlineService: ObservableObject {
    static let shared = HQDeadlineService()

    @Published private(set) var task: HQTaskSummary?
    @Published private(set) var line = "Add an HQ endpoint in Settings"
    @Published private(set) var usingCache = false

    private var timer: Timer?
    private var taskInFlight: Task<Void, Never>?
    private var generation = 0

    private init() {}

    func start() {
        stop()
        guard Defaults[.hqDeadlineEnabled] else {
            task = nil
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
        let endpoint = Defaults[.hqEndpoint].trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: endpoint), let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else {
            if task == nil {
                line = endpoint.isEmpty ? "Add an HQ endpoint in Settings" : "HQ endpoint is not a URL"
            }
            return
        }
        generation += 1
        let token = generation
        taskInFlight?.cancel()
        taskInFlight = Task { await self.fetch(url, generation: token) }
    }

    private func fetch(_ url: URL, generation: Int) async {
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let key = KeychainStore.get(account: KeychainStore.hqAccount), !key.isEmpty {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard generation == self.generation else { return }
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(code) else {
                line = task == nil ? "HQ returned \(code)" : "HQ returned \(code). Showing the last task."
                usingCache = task != nil
                return
            }
            switch HQTaskParse.readToday(data) {
            case .unreadable:
                line = "HQ replied, but not in the list_tasks shape"
            case .list(nil):
                task = nil
                usingCache = false
                line = "Nothing in Today"
                saveCache(nil)
            case .list(let summary?):
                task = summary
                usingCache = false
                line = deadlineLine(summary.deadline, prefix: "Today")
                saveCache(summary)
            }
        } catch {
            if task != nil {
                usingCache = true
                line = "Offline. Showing the last task."
            } else {
                line = "Couldn't reach HQ"
            }
        }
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
        task = HQTaskSummary(id: root["id"] as? String ?? "", title: title, deadline: deadline, status: nil)
        usingCache = true
        line = deadlineLine(deadline, prefix: "Saved")
    }

    private func saveCache(_ summary: HQTaskSummary?) {
        NotchPaths.ensureSupportDirectory()
        if let summary {
            var payload: [String: Any] = ["title": summary.title, "id": summary.id]
            if let deadline = summary.deadline {
                payload["deadline"] = AgentFeed.isoString(deadline)
            }
            if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted]) {
                try? data.write(to: NotchPaths.hqCacheFile, options: .atomic)
            }
        } else {
            try? FileManager.default.removeItem(at: NotchPaths.hqCacheFile)
        }
    }
}
