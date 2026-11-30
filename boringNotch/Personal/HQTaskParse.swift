//
//  HQTaskParse.swift
//  boringNotch
//
//  Parses the JSON shape returned by HQ's MCP `list_tasks` tool.
//  Verified 2026-11-30: `{ "count", "tasks": [ { "id", "title", "deadline", ... } ], "next_cursor" }`.
//  `deadline` is an ISO-8601 string or null. No HTTP path is assumed here.
//

import Foundation

struct HQTaskSummary: Equatable {
    var id: String
    var title: String
    var deadline: Date?
    var status: String?
}

enum HQTodayRead: Equatable {
    /// `task` is nil when Today has no items.
    case list(HQTaskSummary?)
    case unreadable
}

enum HQTaskParse {
    static func readToday(_ data: Data) -> HQTodayRead {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .unreadable
        }
        guard let tasks = root["tasks"] as? [Any] else {
            return .unreadable
        }
        guard let first = tasks.first as? [String: Any] else {
            return .list(nil)
        }
        guard let title = first["title"] as? String, !title.isEmpty else {
            return .unreadable
        }
        let id = (first["id"] as? String) ?? ""
        let status = first["status"] as? String
        let deadline = (first["deadline"] as? String).flatMap(parseDate)
        return .list(HQTaskSummary(id: id, title: title, deadline: deadline, status: status))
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
}
