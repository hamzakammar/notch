//
//  FocusRules.swift
//  boringNotch
//
//  Checks the domain list before it is sent to the root helper. The helper
//  checks again. A bad name must never become a line in /etc/hosts.
//

import Foundation

enum FocusRules {
    static func normalizedDomains(_ raw: [String]) -> [String] {
        var seen = Set<String>()
        var kept: [String] = []
        for item in raw {
            let domain = item.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard isValidDomain(domain), !seen.contains(domain) else { continue }
            seen.insert(domain)
            kept.append(domain)
            if kept.count == 200 { break }
        }
        return kept
    }

    static func isValidDomain(_ value: String) -> Bool {
        guard value.count >= 3, value.count <= 253, !value.contains("..") else { return false }
        let labels = value.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2 else { return false }
        for label in labels {
            guard !label.isEmpty, label.count <= 63 else { return false }
            guard label.first != "-", label.last != "-" else { return false }
            for scalar in label.unicodeScalars {
                let ok = (scalar >= "a" && scalar <= "z") || (scalar >= "0" && scalar <= "9") || scalar == "-"
                if !ok { return false }
            }
        }
        return true
    }
}
