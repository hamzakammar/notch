//
//  HQTaskParse.swift
//  boringNotch
//
//  HQ's REST API, told by the owner: GET {server}/api/views/today
//  returns { date, tasks, blocks, events }. The first task is the notch
//  line. blocks are scheduled work and events are calendar commitments
//  in that same payload. Title is read from title, name, or summary, and
//  the time from start, starts_at, start_at, begins_at, begin, or at.
//

import Foundation

struct HQTaskSummary: Equatable {
    var id: String
    var title: String
    var deadline: Date?
    var status: String?
    var nextAction: String?
}

struct HQWhenItem: Equatable {
    var kind: String
    var title: String
    var when: Date?
}

struct HQTodaySnapshot: Equatable {
    var task: HQTaskSummary?
    var upcoming: HQWhenItem?
}

enum HQTodayRead: Equatable {
    case today(HQTodaySnapshot)
    case unreadable
}

enum HQAPI {
    static let defaultBase = "https://hq.hamzaammar.ca"
    static let todayPath = "/api/views/today"

    /// `raw` is the server saved in Settings. An empty value uses the default.
    /// A value that already ends in `/api/views/today` is used as-is.
    static func todayURL(base raw: String) -> URL? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty {
            text = defaultBase
        }
        if !text.contains("://") {
            text = "https://" + text
        }
        guard var components = URLComponents(string: text),
              let scheme = components.scheme?.lowercased(),
              scheme == "https" || scheme == "http"
        else { return nil }
        components.scheme = scheme
        var path = components.path
        if path.count > 1, path.hasSuffix("/") {
            path.removeLast()
        }
        if path.isEmpty || path == "/" {
            components.path = todayPath
        } else if path != todayPath, !path.hasSuffix(todayPath) {
            components.path = path + todayPath
        } else {
            components.path = path
        }
        return components.url
    }

    /// Origin for the other HQ routes. A saved `/api/views/today` URL is stripped back to the host.
    static func origin(base raw: String) -> URL? {
        guard let today = todayURL(base: raw),
              var components = URLComponents(url: today, resolvingAgainstBaseURL: false)
        else { return nil }
        if components.path.hasSuffix(todayPath) {
            components.path.removeLast(todayPath.count)
            if components.path.isEmpty {
                components.path = "/"
            }
        }
        components.query = nil
        components.fragment = nil
        return components.url
    }
}

enum HQTaskParse {
    static func isoString(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    static func readToday(_ data: Data, now: Date = Date()) -> HQTodayRead {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tasks = root["tasks"] as? [Any]
        else { return .unreadable }

        let task: HQTaskSummary?
        if let first = tasks.first as? [String: Any] {
            guard let title = text(first["title"]), !title.isEmpty else { return .unreadable }
            task = HQTaskSummary(
                id: text(first["id"]) ?? "",
                title: title,
                deadline: text(first["deadline"]).flatMap(parseDate),
                status: text(first["status"]),
                nextAction: text(first["next_action"])
            )
        } else if tasks.isEmpty {
            task = nil
        } else {
            return .unreadable
        }
        return .today(HQTodaySnapshot(task: task, upcoming: nextScheduled(in: root, now: now)))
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

    /// The soonest block or event that has not started. If none of them have
    /// a time, the first titled one is used. A list of only past items is skipped.
    static func nextScheduled(in root: [String: Any], now: Date) -> HQWhenItem? {
        let all = items(root["blocks"], kind: "Block") + items(root["events"], kind: "Event")
        let upcoming = all
            .filter { item in
                guard let when = item.when else { return false }
                return when >= now
            }
            .sorted { ($0.when ?? .distantFuture) < ($1.when ?? .distantFuture) }
        if let next = upcoming.first {
            return next
        }
        if all.contains(where: { $0.when != nil }) {
            return nil
        }
        return all.first
    }

    private static func items(_ value: Any?, kind: String) -> [HQWhenItem] {
        guard let list = value as? [Any] else { return [] }
        var result: [HQWhenItem] = []
        for entry in list {
            guard let object = entry as? [String: Any] else { continue }
            guard let title = ["title", "name", "summary"].compactMap({ text(object[$0]) }).first else { continue }
            let when = ["start", "starts_at", "start_at", "begins_at", "begin", "at"]
                .compactMap { text(object[$0]) }
                .compactMap(parseDate)
                .first
            result.append(HQWhenItem(kind: kind, title: title, when: when))
        }
        return result
    }

    private static func text(_ value: Any?) -> String? {
        guard let raw = value as? String else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
