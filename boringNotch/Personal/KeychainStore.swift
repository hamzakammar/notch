//
//  KeychainStore.swift
//  boringNotch
//
//  The HQ API key goes in the login keychain. This build is not sandboxed
//  and is signed locally, so it has no keychain access group. The data
//  protection keychain refuses that with -34018, so this never sets
//  kSecUseDataProtectionKeychain or kSecAttrAccessGroup. If the login
//  keychain still refuses, the key is written to a 0600 file instead.
//

import Foundation
import Security

enum KeySaveOutcome {
    case keychain
    case file(String)
    case failed(String)
}

enum KeychainStore {
    static let service = "local.notch"
    static let hqAccount = "hq-api-key"

    static func set(_ value: String, account: String) -> KeySaveOutcome {
        guard !value.isEmpty, let data = value.data(using: .utf8) else {
            return .failed(value.isEmpty ? "Paste the API key first." : "The API key was not text.")
        }
        let status = saveInLoginKeychain(data, account: account)
        if status == errSecSuccess {
            LocalSecretFile.delete(secretFile(account))
            return .keychain
        }
        do {
            try LocalSecretFile.write(value, to: secretFile(account))
            return .file("Keychain refused the key. \(describe(status)) Saved it in a private file in Application Support instead.")
        } catch {
            return .failed("Couldn't save the API key. \(describe(status)) File fallback failed: \(error.localizedDescription)")
        }
    }

    static func get(account: String) -> String? {
        if let value = copyMatching(match(account, login: true)) { return value }
        if let value = copyMatching(match(account, login: false)) { return value }
        var legacy = base(account)
        legacy[kSecUseDataProtectionKeychain as String] = true
        if let value = copyMatching(legacy) { return value }
        return LocalSecretFile.read(from: secretFile(account))
    }

    static func delete(account: String) {
        SecItemDelete(match(account, login: true) as CFDictionary)
        SecItemDelete(match(account, login: false) as CFDictionary)
        var legacy = base(account)
        legacy[kSecUseDataProtectionKeychain as String] = true
        SecItemDelete(legacy as CFDictionary)
        LocalSecretFile.delete(secretFile(account))
    }

    static func locationLine(account: String) -> String {
        var legacy = base(account)
        legacy[kSecUseDataProtectionKeychain as String] = true
        let inKeychain = copyMatching(match(account, login: true)) != nil
            || copyMatching(match(account, login: false)) != nil
            || copyMatching(legacy) != nil
        if inKeychain {
            return "API key is in the Keychain"
        }
        if LocalSecretFile.read(from: secretFile(account)) != nil {
            return "API key is in a private file in Application Support. The Keychain would not take it."
        }
        return "No API key saved"
    }

    private static func saveInLoginKeychain(_ data: Data, account: String) -> OSStatus {
        let attempts: [(match: [String: Any], extra: [String: Any])] = [
            (match(account, login: true), [kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlocked]),
            (match(account, login: true), [:]),
            (match(account, login: false), [:])
        ]
        var last: OSStatus = errSecNotAvailable
        for attempt in attempts {
            last = upsert(match: attempt.match, data: data, extra: attempt.extra)
            if last == errSecSuccess { return last }
        }
        return last
    }

    /// Add, or update when the item is already there (-25299).
    private static func upsert(match: [String: Any], data: Data, extra: [String: Any]) -> OSStatus {
        let changes: [String: Any] = [kSecValueData as String: data]
        let updated = SecItemUpdate(match as CFDictionary, changes as CFDictionary)
        if updated == errSecSuccess { return updated }

        var add = match
        for (key, value) in extra {
            add[key] = value
        }
        add[kSecValueData as String] = data
        let added = SecItemAdd(add as CFDictionary, nil)
        if added == errSecSuccess { return added }
        if added == errSecDuplicateItem {
            let again = SecItemUpdate(match as CFDictionary, changes as CFDictionary)
            return again == errSecSuccess ? again : added
        }
        if updated != errSecItemNotFound {
            return updated
        }
        return added
    }

    private static func copyMatching(_ query: [String: Any]) -> String? {
        var query = query
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else { return nil }
        let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty ? nil : text
    }

    private static func base(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    private static func match(_ account: String, login: Bool) -> [String: Any] {
        var query = base(account)
        if login, let keychain = loginKeychain() {
            query[kSecUseKeychain as String] = keychain
        }
        return query
    }

    private static func loginKeychain() -> SecKeychain? {
        var keychain: SecKeychain?
        guard SecKeychainCopyDefault(&keychain) == errSecSuccess else { return nil }
        return keychain
    }

    private static func secretFile(_ account: String) -> URL {
        let cleaned = account.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        let name = cleaned.isEmpty ? "secret" : cleaned
        return NotchPaths.supportDirectory.appendingPathComponent(name, isDirectory: false)
    }

    private static func describe(_ status: OSStatus) -> String {
        let text = (SecCopyErrorMessageString(status, nil) as String?) ?? "keychain error"
        return "\(text) (\(status))"
    }
}
