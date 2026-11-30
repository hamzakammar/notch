//
//  AgentFeed.swift
//  boringNotch
//
//  The local agent status document. Hooks and the loopback endpoint both
//  write this shape. Nothing here leaves the Mac.
//

import Foundation

struct AgentContextItem: Codable, Equatable {
    var kind: String
    var label: String
}

struct AgentRecord: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var state: String
    var summary: String
    var updatedAt: Date
    var context: [AgentContextItem]
}

enum AgentFeed {
    static let maxAgents = 12
    static let maxContext = 16

    static func normalizeState(_ raw: String) -> String {
        switch raw.lowercased() {
        case "working", "running", "busy":
            return "working"
        case "waiting", "wait", "approval", "input", "blocked":
            return "waiting"
        case "done", "idle", "finished", "complete", "completed":
            return "done"
        default:
            return "working"
        }
    }

    static func normalizeKind(_ raw: String) -> String {
        switch raw.lowercased() {
        case "file", "search", "tool", "source":
            return raw.lowercased()
        default:
            return "tool"
        }
    }

    static func parseDate(_ raw: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: raw) {
            return date
        }
        let basic = ISO8601DateFormatter()
        basic.formatOptions = [.withInternetDateTime]
        return basic.date(from: raw)
    }

    static func isoString(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    /// A full `{"agents":[...]}` snapshot replaces the list. One agent object
    /// updates that id and keeps the others.
    static func applying(_ data: Data, to agents: [AgentRecord]) -> [AgentRecord]? {
        guard let object = try? JSONSerialization.jsonObject(with: data) else { return nil }
        if let root = object as? [String: Any] {
            if let list = root["agents"] as? [[String: Any]] {
                let records = list.compactMap { record(from: $0) }
                return capped(records)
            }
            if root["id"] != nil, let one = record(from: root) {
                return upsert(agents, one)
            }
        }
        return nil
    }

    static func upsert(_ agents: [AgentRecord], _ incoming: AgentRecord) -> [AgentRecord] {
        let previous = agents.first { $0.id == incoming.id }
        var record = incoming
        if record.context.isEmpty, let previous {
            record.context = previous.context
        }
        if record.summary.isEmpty, let previous {
            record.summary = previous.summary
        }
        record.context = Array(record.context.suffix(maxContext))
        var next = agents.filter { $0.id != record.id }
        next.append(record)
        return capped(next)
    }

    static func capped(_ agents: [AgentRecord]) -> [AgentRecord] {
        let sorted = agents.sorted { $0.updatedAt > $1.updatedAt }
        return Array(sorted.prefix(maxAgents))
    }

    static func record(from object: [String: Any]) -> AgentRecord? {
        guard let id = object["id"] as? String else { return nil }
        let trimmedID = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty else { return nil }
        let nameRaw = (object["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let name = nameRaw.isEmpty ? trimmedID : nameRaw
        var context: [AgentContextItem] = []
        if let rawItems = object["context"] as? [[String: Any]] {
            for item in rawItems {
                let kind = normalizeKind(item["kind"] as? String ?? "tool")
                let label = (item["label"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard !label.isEmpty else { continue }
                context.append(AgentContextItem(kind: kind, label: String(label.prefix(180))))
            }
        }
        return AgentRecord(
            id: String(trimmedID.prefix(80)),
            name: String(name.prefix(80)),
            state: normalizeState(object["state"] as? String ?? "working"),
            summary: String(((object["summary"] as? String) ?? "").prefix(200)),
            updatedAt: parseDate(object["updatedAt"] as? String ?? "") ?? Date(),
            context: Array(context.suffix(maxContext))
        )
    }

    static func encode(_ agents: [AgentRecord]) -> Data {
        let payload: [String: Any] = ["agents": agents.map(json)]
        return (try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])) ?? Data()
    }

    static func json(_ agent: AgentRecord) -> [String: Any] {
        [
            "id": agent.id,
            "name": agent.name,
            "state": agent.state,
            "summary": agent.summary,
            "updatedAt": isoString(agent.updatedAt),
            "context": agent.context.map { ["kind": $0.kind, "label": $0.label] }
        ]
    }
}
