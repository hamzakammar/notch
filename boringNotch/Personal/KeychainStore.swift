//
//  KeychainStore.swift
//  boringNotch
//
//  The HQ API key lives in the login keychain. It is never written to
//  UserDefaults, logs, or the repo.
//

import Foundation
import Security

enum KeychainStore {
    static let service = "local.notch"
    static let hqAccount = "hq-api-key"

    /// Nil on success. The message includes the keychain status so a failure
    /// is visible in Settings instead of a silent no.
    static func set(_ value: String, account: String) -> String? {
        guard !value.isEmpty, let data = value.data(using: .utf8) else {
            return value.isEmpty ? "Paste the API key first." : "The API key was not text."
        }
        delete(account: account)
        var add = query(account: account, dataProtection: true)
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(add as CFDictionary, nil)
        if status == errSecSuccess {
            return nil
        }
        return "Couldn't save the API key. \(describe(status))"
    }

    static func get(account: String) -> String? {
        if let value = copy(account: account, dataProtection: true) {
            return value
        }
        return copy(account: account, dataProtection: false)
    }

    static func delete(account: String) {
        SecItemDelete(query(account: account, dataProtection: true) as CFDictionary)
        SecItemDelete(query(account: account, dataProtection: false) as CFDictionary)
    }

    private static func copy(account: String, dataProtection: Bool) -> String? {
        var query = query(account: account, dataProtection: dataProtection)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func query(account: String, dataProtection: Bool) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        if dataProtection {
            query[kSecUseDataProtectionKeychain as String] = true
        }
        return query
    }

    private static func describe(_ status: OSStatus) -> String {
        let text = (SecCopyErrorMessageString(status, nil) as String?) ?? "keychain error"
        if status == errSecMissingEntitlement {
            return "\(text) (\(status)). Notch is sandboxed, so the keychain refused the save."
        }
        return "\(text) (\(status))"
    }
}
