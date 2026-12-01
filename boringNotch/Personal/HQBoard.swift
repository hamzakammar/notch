//
//  HQBoard.swift
//  boringNotch
//
//  Groups open HQ tasks the same way the HQ briefing does, and builds the
//  JSON for the writes the notch sends. No networking here.
//

import Foundation

struct HQBlocker: Codable, Equatable, Sendable {
    var reason: String?
    var question: String?
}

struct HQOpenTask: Identifiable, Equatable, Sendable {
    var id: String
    var title: String
    var description: String?
    var status: String
    var version: Int
    var priority: String?
    var deadline: String?
    var today_date: String?
    var today_position: Int?
    var progress: String?
    var blocker: HQBlocker?
    var agent_executable: Bool?
    var required_capabilities: [String]?
    var claimed_by: String?
    var created_at: String?
    var status_changed_at: String?
    var claimed_at: String?
}

extension HQOpenTask: Decodable {
    enum CodingKeys: String, CodingKey {
        case id, title, description, status, version, priority, deadline
        case today_date, today_position, progress, blocker
        case agent_executable, required_capabilities, claimed_by
        case created_at, status_changed_at, claimed_at
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        description = try c.decodeIfPresent(String.self, forKey: .description)
        status = try c.decodeIfPresent(String.self, forKey: .status) ?? "inbox"
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 0
        priority = try c.decodeIfPresent(String.self, forKey: .priority)
        deadline = try c.decodeIfPresent(String.self, forKey: .deadline)
        today_date = try c.decodeIfPresent(String.self, forKey: .today_date)
        today_position = try c.decodeIfPresent(Int.self, forKey: .today_position)
        progress = try c.decodeIfPresent(String.self, forKey: .progress)
        blocker = try c.decodeIfPresent(HQBlocker.self, forKey: .blocker)
        agent_executable = try c.decodeIfPresent(Bool.self, forKey: .agent_executable)
        required_capabilities = try c.decodeIfPresent([String].self, forKey: .required_capabilities)
        claimed_by = try c.decodeIfPresent(String.self, forKey: .claimed_by)
        created_at = try c.decodeIfPresent(String.self, forKey: .created_at)
        status_changed_at = try c.decodeIfPresent(String.self, forKey: .status_changed_at)
        claimed_at = try c.decodeIfPresent(String.self, forKey: .claimed_at)
    }
}

struct HQCreateFields: Equatable, Sendable {
    var title: String
    var description: String?
    var status: String
    var agentExecutable: Bool
    var capabilities: [String]
}

struct HQPendingApproval: Equatable, Identifiable, Sendable {
    var id: String
    var kind: String
    var summary: String
}

struct HQBriefingRead: Equatable, Sendable {
    var date: String
    var text: String
    var today: Int
    var other: Int
    var total: Int
}

struct HQTaskPage: Equatable, Sendable {
    var tasks: [HQOpenTask]
    var nextCursor: String?
}

struct HQBoardSection: Equatable, Identifiable, Sendable {
    enum Kind: String, Sendable {
        case today
        case waiting
        case working
        case upNext
        case inbox
    }

    var kind: Kind
    var title: String
    var tasks: [HQOpenTask]
    var id: String { kind.rawValue }
}

enum HQLayout {
    static let preferredPanel = CGSize(width: 720, height: 480)

    /// Fit the HQ panel on the visible screen without going under the normal open size.
    static func panelSize(available: CGSize, minimum: CGSize) -> CGSize {
        CGSize(
            width: min(preferredPanel.width, max(minimum.width, available.width)),
            height: min(preferredPanel.height, max(minimum.height, available.height))
        )
    }
}

enum HQBoard {
    static let toronto = TimeZone(identifier: "America/Toronto")!
    static let openStatuses = "inbox,ready,in_progress,blocked,review"

    static func torontoDay(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = toronto
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    static func addDays(_ day: String, _ count: Int) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = toronto
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = toronto
        formatter.dateFormat = "yyyy-MM-dd"
        guard let date = formatter.date(from: day),
              let next = calendar.date(byAdding: .day, value: count, to: date)
        else { return day }
        return formatter.string(from: next)
    }

    static func parseInstant(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: raw) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: raw)
    }

    /// Matches the briefing SQL: urgent, high, normal, then everything else (including low and missing).
    static func priorityRank(_ priority: String?) -> Int {
        switch priority {
        case "urgent": return 0
        case "high": return 1
        case "normal": return 2
        default: return 3
        }
    }

    static func needsYou(_ task: HQOpenTask) -> Bool {
        task.status == "blocked" || task.status == "review"
    }

    static func needsYouCount(_ tasks: [HQOpenTask]) -> Int {
        tasks.filter(needsYou).count
    }

    static func closedCount(_ needsYou: Int) -> String? {
        if needsYou == 1 { return "1 needs you" }
        if needsYou > 1 { return "\(needsYou) need you" }
        return nil
    }

    static func header(openCount: Int, needsYou: Int) -> String {
        let todos = openCount == 1 ? "1 to-do" : "\(openCount) to-dos"
        guard let needs = closedCount(needsYou) else { return todos }
        return "\(todos) · \(needs)"
    }

    static func sections(tasks: [HQOpenTask], day: String) -> [HQBoardSection] {
        let open = tasks.filter { $0.status != "done" && $0.status != "dropped" }
        let todayTasks = open.filter { $0.today_date == day }.sorted(by: todayOrder)
        let rest = open.filter { $0.today_date != day }
        let waiting = rest.filter { $0.status == "blocked" || $0.status == "review" }.sorted(by: waitingOrder)
        let working = rest.filter { $0.status == "in_progress" }.sorted { earlier($0.claimed_at, $1.claimed_at) }
        let ready = rest.filter { $0.status == "ready" }.sorted(by: readyOrder)
        let inbox = rest.filter { $0.status == "inbox" }.sorted { earlier($0.created_at, $1.created_at) }
        var sections: [HQBoardSection] = []
        func add(_ kind: HQBoardSection.Kind, _ title: String, _ items: [HQOpenTask]) {
            if !items.isEmpty {
                sections.append(HQBoardSection(kind: kind, title: title, tasks: items))
            }
        }
        add(.today, "Today", todayTasks)
        add(.waiting, "Waiting on you", waiting)
        add(.working, "Agents working on", working)
        add(.upNext, "Up next", ready)
        add(.inbox, "Inbox", inbox)
        return sections
    }

    static func dueLabel(deadline raw: String?, today: String, now: Date) -> String? {
        guard let at = parseInstant(raw) else { return nil }
        let day = torontoDay(at)
        if at < now, day != today { return "overdue" }
        if day == today { return "due today" }
        if day == addDays(today, 1) { return "due tomorrow" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_CA")
        formatter.timeZone = toronto
        formatter.dateFormat = day <= addDays(today, 6) ? "EEEE" : "MMM d"
        return "due \(formatter.string(from: at))"
    }

    static func rowNote(for task: HQOpenTask, today: String, now: Date, agentName: String?) -> String {
        var parts: [String] = []
        if let due = dueLabel(deadline: task.deadline, today: today, now: now) {
            parts.append(due)
        }
        if task.status == "blocked" {
            if let question = task.blocker?.question, !question.isEmpty {
                parts.append("needs an answer: \(question)")
            } else if let reason = task.blocker?.reason, !reason.isEmpty {
                parts.append(reason)
            } else {
                parts.append("blocked")
            }
        }
        if task.status == "review" {
            parts.append("ready for review")
        }
        if let progress = task.progress, !progress.isEmpty {
            parts.append(progress)
        }
        if let agentName, !agentName.isEmpty {
            parts.append(agentName)
        }
        return parts.joined(separator: " · ")
    }

    /// First line is the title (clipped to 500). The rest is the description (clipped to 20,000).
    static func addFields(_ raw: String, forAgents: Bool) -> HQCreateFields? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let pieces = trimmed.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        var title = String(pieces[0]).trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return nil }
        if title.count > 500 {
            let end = title.index(title.startIndex, offsetBy: 497)
            title = String(title[..<end]) + "…"
        }
        var description: String?
        if pieces.count == 2 {
            var body = String(pieces[1]).trimmingCharacters(in: .whitespacesAndNewlines)
            if body.count > 20_000 {
                body = String(body.prefix(20_000))
            }
            if !body.isEmpty {
                description = body
            }
        }
        return HQCreateFields(
            title: title,
            description: description,
            status: forAgents ? "ready" : "inbox",
            agentExecutable: forAgents,
            capabilities: forAgents ? ["research"] : []
        )
    }

    static func createObject(_ fields: HQCreateFields, key: String) -> [String: Any] {
        var body: [String: Any] = [
            "title": fields.title,
            "source": "notch",
            "client_ref": key,
            "status": fields.status
        ]
        if let description = fields.description, !description.isEmpty {
            body["description"] = description
        }
        if fields.agentExecutable {
            body["agent_executable"] = true
            body["required_capabilities"] = fields.capabilities.isEmpty ? ["research"] : fields.capabilities
        }
        return body
    }

    static func statusObject(version: Int, status: String) -> [String: Any] {
        ["version": version, "status": status]
    }

    static func sendToAgentObject(version: Int, capabilities: [String]?) -> [String: Any] {
        let caps = (capabilities?.isEmpty == false) ? capabilities! : ["research"]
        return ["version": version, "agent_executable": true, "required_capabilities": caps]
    }

    static func answerObject(_ answer: String) -> [String: Any] {
        ["answer": answer]
    }

    static func decideObject(note: String?) -> [String: Any] {
        if let note, !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return ["note": String(note.prefix(2000))]
        }
        return [:]
    }

    static func taskPage(from data: Data) -> HQTaskPage? {
        struct Page: Decodable {
            var tasks: [HQOpenTask]
            var next_cursor: String?
        }
        guard let page = try? JSONDecoder().decode(Page.self, from: data) else { return nil }
        return HQTaskPage(tasks: page.tasks, nextCursor: page.next_cursor)
    }

    static func taskEnvelope(from data: Data) -> HQOpenTask? {
        struct Envelope: Decodable { var task: HQOpenTask }
        return (try? JSONDecoder().decode(Envelope.self, from: data))?.task
    }

    static func conflictTask(from data: Data) -> HQOpenTask? {
        struct Details: Decodable { var current: HQOpenTask? }
        struct Err: Decodable { var details: Details? }
        struct Body: Decodable { var error: Err? }
        return (try? JSONDecoder().decode(Body.self, from: data))?.error?.details?.current
    }

    static func briefing(from data: Data) -> HQBriefingRead? {
        guard let root = json(data),
              let date = root["date"] as? String,
              let text = root["text"] as? String,
              let counts = root["counts"] as? [String: Any]
        else { return nil }
        return HQBriefingRead(
            date: date,
            text: text,
            today: int(counts["today"]),
            other: int(counts["other"]),
            total: int(counts["total"])
        )
    }

    static func principalName(from data: Data) -> String? {
        guard let name = json(data)?["name"] as? String, !name.isEmpty else { return nil }
        return name
    }

    /// `GET /api/control` returns `{ stop: { active, reason, at, by } }`.
    /// `active` is the web app's "Pause all agents" switch. The reason it
    /// writes is "Paused from the app". That switch blocks new claims, standing
    /// policy grants, and agent heartbeats. It does not reject owner writes.
    static func agentsPaused(from data: Data) -> Bool {
        guard let stop = json(data)?["stop"] as? [String: Any] else { return false }
        return isJSONTrue(stop["active"])
    }

    static func httpFailure(status: Int, data: Data) -> String {
        if let message = (json(data)?["error"] as? [String: Any])?["message"] as? String, !message.isEmpty {
            return "HTTP \(status) \(message)"
        }
        return "HTTP \(status)"
    }

    static func agentNames(from data: Data) -> [String: String] {
        guard let list = json(data)?["agents_working"] as? [[String: Any]] else { return [:] }
        var names: [String: String] = [:]
        for item in list {
            guard let agent = item["agent"] as? [String: Any],
                  let id = agent["id"] as? String,
                  let name = agent["name"] as? String,
                  !name.isEmpty
            else { continue }
            names[id] = name
        }
        return names
    }

    static func commitmentLine(from data: Data, now: Date = Date()) -> String? {
        guard let next = json(data)?["next_commitment"] as? [String: Any] else { return nil }
        let fixed = next["fixed"] as? [String: Any]
        let block = next["block"] as? [String: Any]
        let source = titled(fixed) ?? titled(block)
        guard let source, let title = source["title"] as? String else { return nil }
        guard let starts = source["starts_at"] as? String, let date = parseInstant(starts) else { return title }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_CA")
        formatter.timeZone = toronto
        let sameDay = torontoDay(date) == torontoDay(now)
        formatter.dateStyle = sameDay ? .none : .medium
        formatter.timeStyle = .short
        return "\(title) · \(formatter.string(from: date))"
    }

    static func pendingApprovals(from data: Data) -> [HQPendingApproval] {
        guard let list = json(data)?["approvals"] as? [[String: Any]] else { return [] }
        return list.compactMap { item in
            guard let id = item["id"] as? String, item["status"] as? String == "pending" else { return nil }
            return HQPendingApproval(id: id, kind: item["kind"] as? String ?? "", summary: item["summary"] as? String ?? "")
        }
    }

    static func url(origin: URL, path: String) -> URL? {
        let parts = path.split(separator: "?", maxSplits: 1).map(String.init)
        guard var components = URLComponents(url: origin, resolvingAgainstBaseURL: false) else { return nil }
        let base = components.path == "/" ? "" : components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let extra = parts[0].trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let joined = [base, extra].filter { !$0.isEmpty }.joined(separator: "/")
        components.path = "/" + joined
        components.percentEncodedQuery = parts.count == 2 ? parts[1] : nil
        return components.url
    }

    static func tasksPath(cursor: String?) -> String {
        var path = "api/tasks?view=everything&status=\(openStatuses)&limit=500"
        if let cursor, let encoded = cursor.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
            path += "&cursor=\(encoded)"
        }
        return path
    }

    static func pathID(_ id: String) -> String {
        id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? id
    }

    private static func todayOrder(_ lhs: HQOpenTask, _ rhs: HQOpenTask) -> Bool {
        (lhs.today_position ?? Int.max) < (rhs.today_position ?? Int.max)
    }

    private static func waitingOrder(_ lhs: HQOpenTask, _ rhs: HQOpenTask) -> Bool {
        let left = lhs.status == "review" ? 1 : 0
        let right = rhs.status == "review" ? 1 : 0
        if left != right { return left < right }
        return earlier(lhs.status_changed_at, rhs.status_changed_at)
    }

    private static func readyOrder(_ lhs: HQOpenTask, _ rhs: HQOpenTask) -> Bool {
        let left = priorityRank(lhs.priority)
        let right = priorityRank(rhs.priority)
        if left != right { return left < right }
        switch (parseInstant(lhs.deadline), parseInstant(rhs.deadline)) {
        case let (l?, r?) where l != r:
            return l < r
        case (.some, .none):
            return true
        case (.none, .some):
            return false
        default:
            return earlier(lhs.created_at, rhs.created_at)
        }
    }

    private static func earlier(_ lhs: String?, _ rhs: String?) -> Bool {
        (parseInstant(lhs) ?? .distantFuture) < (parseInstant(rhs) ?? .distantFuture)
    }

    private static func titled(_ object: [String: Any]?) -> [String: Any]? {
        guard let object, let title = object["title"] as? String, !title.isEmpty else { return nil }
        return object
    }

    private static func json(_ data: Data) -> [String: Any]? {
        try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    private static func int(_ value: Any?) -> Int {
        if let number = value as? Int { return number }
        if let number = value as? NSNumber { return number.intValue }
        return 0
    }

    /// JSON `true` only. `as? Bool` rejects numbers, so a timestamp cannot count as paused.
    private static func isJSONTrue(_ value: Any?) -> Bool {
        value as? Bool == true
    }
}
