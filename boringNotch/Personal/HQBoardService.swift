//
//  HQBoardService.swift
//  boringNotch
//
//  Loads the HQ list with the key already saved for the deadline line.
//  Writes go to the same server. The scratch pad is not read here.
//

import AppKit
import Defaults
import Foundation

struct HQBoardLoad: Sendable {
    var tasks: [HQOpenTask]
    var taskError: String?
    var briefing: HQBriefingRead?
    var commitment: String?
    var agentNames: [String: String]
    var agentsPaused: Bool
    var name: String?
}

@MainActor
final class HQBoardService: ObservableObject {
    static let shared = HQBoardService()

    @Published private(set) var sections: [HQBoardSection] = []
    @Published private(set) var needsYou = 0
    @Published private(set) var header = ""
    @Published private(set) var briefingText: String?
    @Published private(set) var commitment: String?
    @Published private(set) var agentsPaused = false
    @Published private(set) var principalName: String?
    @Published private(set) var agentNames: [String: String] = [:]
    @Published private(set) var day = ""
    @Published private(set) var statusLine = ""
    @Published private(set) var busyTaskID: String?

    private var poll: Task<Void, Never>?
    private var generation = 0
    /// A failed write stays on screen through the next refresh.
    private var pinnedError: String?

    private init() {}

    func start() {
        poll?.cancel()
        guard Defaults[.showHQTab] else {
            clear()
            return
        }
        poll = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }

    func stop() {
        poll?.cancel()
        poll = nil
        clear()
    }

    func refresh() async {
        guard Defaults[.showHQTab] else {
            clear()
            return
        }
        guard let origin = HQAPI.origin(base: Defaults[.hqEndpoint]) else {
            statusLine = "The HQ server address is not a URL."
            return
        }
        guard let key = KeychainStore.get(account: KeychainStore.hqAccount), !key.isEmpty else {
            statusLine = "Save the HQ API key in Settings → Personal."
            sections = []
            needsYou = 0
            header = ""
            return
        }
        generation += 1
        let token = generation
        let loaded = await HQHTTP.load(origin: origin, key: key)
        guard token == generation else { return }
        apply(loaded)
    }

    func create(_ raw: String, forAgents: Bool) async {
        guard let fields = HQBoard.addFields(raw, forAgents: forAgents) else { return }
        let key = UUID().uuidString
        let ok = await write(taskID: nil, method: "POST", path: "api/tasks", body: HQBoard.createObject(fields, key: key), idempotency: key)
        if ok { await refresh() }
    }

    func complete(_ task: HQOpenTask) async {
        guard task.version > 0 else {
            pin("This task has no version, so it cannot be completed.")
            return
        }
        busyTaskID = task.id
        defer { busyTaskID = nil }
        let path = "api/tasks/\(HQBoard.pathID(task.id))/status"
        switch await send(method: "POST", path: path, body: HQBoard.statusObject(version: task.version, status: "done")) {
        case .ok:
            await refresh()
        case .conflict(let current):
            guard let current, current.version > 0 else {
                await refresh()
                pin("That task changed. Open it again.")
                return
            }
            let retry = await send(method: "POST", path: path, body: HQBoard.statusObject(version: current.version, status: "done"))
            let retryMessage: String?
            if case .failed(let message) = retry {
                retryMessage = message
            } else {
                retryMessage = nil
            }
            await refresh()
            if let retryMessage {
                pin(retryMessage)
            }
        case .failed(let message):
            pin(message)
        }
    }

    func sendToAgent(_ task: HQOpenTask) async {
        guard task.version > 0 else {
            pin("This task has no version, so it cannot be sent.")
            return
        }
        busyTaskID = task.id
        defer { busyTaskID = nil }
        let patch = await send(
            method: "PATCH",
            path: "api/tasks/\(HQBoard.pathID(task.id))",
            body: HQBoard.sendToAgentObject(version: task.version, capabilities: task.required_capabilities)
        )
        switch patch {
        case .ok(let data):
            let updated = data.flatMap(HQBoard.taskEnvelope) ?? task
            if updated.status == "inbox" {
                let ready = await send(
                    method: "POST",
                    path: "api/tasks/\(HQBoard.pathID(task.id))/status",
                    body: HQBoard.statusObject(version: updated.version, status: "ready")
                )
                if case .failed(let message) = ready {
                    pin(message)
                    return
                }
            }
            await refresh()
        case .conflict:
            await refresh()
            pin("That task changed. Open it again.")
        case .failed(let message):
            pin(message)
        }
    }

    func answer(_ task: HQOpenTask, text: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        busyTaskID = task.id
        defer { busyTaskID = nil }
        let result = await send(
            method: "POST",
            path: "api/tasks/\(HQBoard.pathID(task.id))/answer",
            body: HQBoard.answerObject(String(trimmed.prefix(20_000)))
        )
        switch result {
        case .ok:
            await refresh()
        case .conflict:
            await refresh()
            pin("Only a blocked task takes an answer.")
        case .failed(let message):
            pin(message)
        }
    }

    func decide(_ task: HQOpenTask, approve: Bool) async {
        busyTaskID = task.id
        defer { busyTaskID = nil }
        guard let detail = await get(path: "api/tasks/\(HQBoard.pathID(task.id))") else { return }
        let pending = HQBoard.pendingApprovals(from: detail)
        guard !pending.isEmpty else {
            pin("No pending approval on this task.")
            return
        }
        let action = approve ? "approve" : "reject"
        for item in pending {
            let result = await send(
                method: "POST",
                path: "api/approvals/\(HQBoard.pathID(item.id))/\(action)",
                body: HQBoard.decideObject(note: nil)
            )
            if case .failed(let message) = result {
                pin(message)
                return
            }
            if case .conflict = result {
                await refresh()
                pin("That approval was already decided.")
                return
            }
        }
        await refresh()
    }

    func openOnWeb(_ task: HQOpenTask) {
        guard let origin = HQAPI.origin(base: Defaults[.hqEndpoint]) else { return }
        let url = origin.appendingPathComponent("t").appendingPathComponent(task.id)
        NSWorkspace.shared.open(url)
    }

    private func write(taskID: String?, method: String, path: String, body: [String: Any], idempotency: String?) async -> Bool {
        busyTaskID = taskID ?? "create"
        defer { busyTaskID = nil }
        switch await send(method: method, path: path, body: body, idempotency: idempotency) {
        case .ok:
            return true
        case .conflict:
            pin("HQ already has that task.")
            return false
        case .failed(let message):
            pin(message)
            return false
        }
    }

    private enum WriteResult {
        case ok(Data?)
        case conflict(HQOpenTask?)
        case failed(String)
    }

    private func send(method: String, path: String, body: [String: Any], idempotency: String? = nil) async -> WriteResult {
        guard let origin = HQAPI.origin(base: Defaults[.hqEndpoint]),
              let key = KeychainStore.get(account: KeychainStore.hqAccount), !key.isEmpty
        else { return .failed("Save the HQ API key in Settings → Personal.") }
        guard let response = await HQHTTP.request(origin: origin, key: key, method: method, path: path, body: body, idempotency: idempotency) else {
            return .failed("Couldn't reach HQ.")
        }
        if (200..<300).contains(response.status) {
            clearPin()
            return .ok(response.data)
        }
        if response.status == 409 {
            return .conflict(HQBoard.conflictTask(from: response.data))
        }
        return .failed(HQBoard.httpFailure(status: response.status, data: response.data))
    }

    private func get(path: String) async -> Data? {
        guard let origin = HQAPI.origin(base: Defaults[.hqEndpoint]),
              let key = KeychainStore.get(account: KeychainStore.hqAccount), !key.isEmpty
        else {
            statusLine = "Save the HQ API key in Settings → Personal."
            return nil
        }
        guard let response = await HQHTTP.request(origin: origin, key: key, method: "GET", path: path, body: nil, idempotency: nil) else {
            statusLine = "Couldn't reach HQ."
            return nil
        }
        if (200..<300).contains(response.status) { return response.data }
        if pinnedError == nil {
            statusLine = HQBoard.httpFailure(status: response.status, data: response.data)
        }
        return nil
    }

    private func apply(_ loaded: HQBoardLoad) {
        if let taskError = loaded.taskError {
            if pinnedError == nil {
                statusLine = taskError
            }
            return
        }
        let day = loaded.briefing?.date ?? HQBoard.torontoDay(Date())
        self.day = day
        sections = HQBoard.sections(tasks: loaded.tasks, day: day)
        needsYou = HQBoard.needsYouCount(loaded.tasks)
        header = HQBoard.header(openCount: loaded.tasks.filter { $0.status != "done" && $0.status != "dropped" }.count, needsYou: needsYou)
        briefingText = loaded.briefing?.text
        commitment = loaded.commitment
        agentsPaused = loaded.agentsPaused
        principalName = loaded.name
        agentNames = loaded.agentNames
        statusLine = pinnedError ?? ""
    }

    private func pin(_ message: String) {
        pinnedError = message
        statusLine = message
    }

    private func clearPin() {
        pinnedError = nil
        statusLine = ""
    }

    private func clear() {
        sections = []
        needsYou = 0
        header = ""
        briefingText = nil
        commitment = nil
        agentsPaused = false
        principalName = nil
        agentNames = [:]
        day = ""
        pinnedError = nil
        statusLine = ""
    }
}

enum HQHTTP {
    struct Response: Sendable {
        var status: Int
        var data: Data
    }

    static func load(origin: URL, key: String) async -> HQBoardLoad {
        async let tasks = openTasks(origin: origin, key: key)
        async let briefingData = request(origin: origin, key: key, method: "GET", path: "api/briefing", body: nil, idempotency: nil)
        async let nowData = request(origin: origin, key: key, method: "GET", path: "api/views/now", body: nil, idempotency: nil)
        async let meData = request(origin: origin, key: key, method: "GET", path: "api/me", body: nil, idempotency: nil)
        async let stopData = request(origin: origin, key: key, method: "GET", path: "api/control", body: nil, idempotency: nil)
        let page = await tasks
        let briefing = await briefingData
        let now = await nowData
        let me = await meData
        let stop = await stopData
        return HQBoardLoad(
            tasks: page.tasks,
            taskError: page.error,
            briefing: briefing.flatMap { HQBoard.briefing(from: $0.data) },
            commitment: now.flatMap { HQBoard.commitmentLine(from: $0.data) },
            agentNames: now.map { HQBoard.agentNames(from: $0.data) } ?? [:],
            agentsPaused: stop.map { (200..<300).contains($0.status) && HQBoard.agentsPaused(from: $0.data) } ?? false,
            name: me.flatMap { HQBoard.principalName(from: $0.data) }
        )
    }

    private static func openTasks(origin: URL, key: String) async -> (tasks: [HQOpenTask], error: String?) {
        var all: [HQOpenTask] = []
        var cursor: String?
        for _ in 0..<10 {
            guard let response = await request(origin: origin, key: key, method: "GET", path: HQBoard.tasksPath(cursor: cursor), body: nil, idempotency: nil) else {
                return (all, "Couldn't reach HQ.")
            }
            guard (200..<300).contains(response.status), let page = HQBoard.taskPage(from: response.data) else {
                return (response.status == 401 ? [] : all, HQBoard.httpFailure(status: response.status, data: response.data))
            }
            all += page.tasks
            guard let next = page.nextCursor, !next.isEmpty else { break }
            cursor = next
        }
        return (all, nil)
    }

    static func request(origin: URL, key: String, method: String, path: String, body: [String: Any]?, idempotency: String?) async -> Response? {
        guard let url = HQBoard.url(origin: origin, path: path) else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 8
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Notch/personal", forHTTPHeaderField: "User-Agent")
        if let body {
            guard let data = try? JSONSerialization.data(withJSONObject: body) else { return nil }
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue(idempotency ?? UUID().uuidString, forHTTPHeaderField: "Idempotency-Key")
            request.httpBody = data
        }
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse
        else { return nil }
        return Response(status: http.statusCode, data: data)
    }
}
