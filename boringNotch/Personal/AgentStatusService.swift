//
//  AgentStatusService.swift
//  boringNotch
//
//  Reads ~/Library/Application Support/Notch/agents.json and a loopback POST
//  endpoint. Both are local. The file is what hooks write; the endpoint is
//  there so a hook can wake the notch without waiting for the next poll.
//

import Defaults
import Foundation

@MainActor
final class AgentStatusService: ObservableObject {
    static let shared = AgentStatusService()

    @Published private(set) var agents: [AgentRecord] = []
    @Published private(set) var statusLine = ""

    private let store = AgentStatusStore()
    private var server: LoopbackHTTP?
    private var timer: Timer?
    private var lastPayload: Data?
    private var knownStates: [String: String] = [:]
    private var primed = false

    private init() {}

    func start() {
        stop()
        guard Defaults[.agentStatusEnabled] else {
            statusLine = "Agent status is off"
            return
        }
        NotchPaths.ensureSupportDirectory()
        installHookScript()
        reloadFromDisk(notify: false)
        primed = true
        let rawPort = Defaults[.agentStatusPort]
        let port = UInt16(rawPort >= 1 && rawPort <= 65535 ? rawPort : NotchPaths.agentPortDefault)
        let store = self.store
        let http = LoopbackHTTP { method, path, body in
            AgentStatusHTTP.handle(method: method, path: path, body: body, store: store)
        }
        do {
            try http.start(port: port)
            server = http
            statusLine = "Listening on 127.0.0.1:\(port)"
        } catch {
            statusLine = "Couldn't listen on port \(port)"
        }
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.reloadFromDisk(notify: true)
            }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        server?.stop()
        server = nil
    }

    func latestContext() -> (name: String, items: [AgentContextItem])? {
        guard let agent = agents.first(where: { !$0.context.isEmpty }) else { return nil }
        return (agent.name, Array(agent.context.suffix(8).reversed()))
    }

    private func reloadFromDisk(notify: Bool) {
        guard let data = try? Data(contentsOf: NotchPaths.agentsFile) else { return }
        if data == lastPayload { return }
        absorb(data, notify: notify)
    }

    private func absorb(_ data: Data, notify: Bool) {
        guard let next = AgentFeed.applying(data, to: agents) else { return }
        agents = next
        let encoded = AgentFeed.encode(next)
        store.set(encoded)
        if (try? Data(contentsOf: NotchPaths.agentsFile)) == data {
            lastPayload = data
        } else {
            write(next)
        }
        guard notify, primed else {
            remember(next)
            return
        }
        announceChanges(to: next)
        remember(next)
    }

    func absorbFromNetwork(_ data: Data) {
        absorb(data, notify: true)
    }

    private func write(_ agents: [AgentRecord]) {
        NotchPaths.ensureSupportDirectory()
        let data = AgentFeed.encode(agents)
        do {
            try data.write(to: NotchPaths.agentsFile, options: .atomic)
            lastPayload = data
        } catch {
            statusLine = "Couldn't save agent status"
        }
    }

    private func remember(_ agents: [AgentRecord]) {
        knownStates = Dictionary(uniqueKeysWithValues: agents.map { ($0.id, $0.state) })
    }

    private func announceChanges(to next: [AgentRecord]) {
        guard Defaults[.agentNotificationsEnabled] else { return }
        for agent in next {
            let old = knownStates[agent.id]
            guard old != agent.state else { continue }
            guard agent.state == "waiting" || agent.state == "done" else { continue }
            let title = agent.state == "waiting" ? "\(agent.name) needs you" : "\(agent.name) finished"
            let body = agent.summary.isEmpty ? title : agent.summary
            PersonalNotifier.notify(id: "agent-\(agent.id)", title: title, body: body)
        }
    }

    private func installHookScript() {
        guard let source = Bundle.main.url(forResource: "notch-agent-hook", withExtension: "py")
            ?? Bundle.main.url(forResource: "notch-agent-hook", withExtension: "py", subdirectory: "Personal")
        else { return }
        NotchPaths.ensureSupportDirectory()
        try? FileManager.default.removeItem(at: NotchPaths.agentHookScript)
        try? FileManager.default.copyItem(at: source, to: NotchPaths.agentHookScript)
    }
}

final class AgentStatusStore: @unchecked Sendable {
    private let lock = NSLock()
    private var snapshot = Data("{\"agents\":[]}".utf8)

    func set(_ data: Data) {
        lock.lock()
        snapshot = data
        lock.unlock()
    }

    func get() -> Data {
        lock.lock()
        defer { lock.unlock() }
        return snapshot
    }
}

enum AgentStatusHTTP {
    static func handle(method: String, path: String, body: Data, store: AgentStatusStore) -> (Int, Data) {
        let route = path.split(separator: "?").first.map(String.init) ?? path
        if method == "GET", route == "/v1/status" {
            return (200, store.get())
        }
        guard method == "POST", route == "/v1/status" || route == "/v1/agent" else {
            return (404, Data("{\"error\":\"not found\"}".utf8))
        }
        let copy = body
        Task { @MainActor in
            AgentStatusService.shared.absorbFromNetwork(copy)
        }
        return (200, Data("{\"ok\":true}".utf8))
    }
}
