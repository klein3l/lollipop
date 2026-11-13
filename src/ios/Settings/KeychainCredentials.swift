// Copyright 2026 Lollipop contributors
// Licensed under GPLv3 or any later version.
// Refer to LICENSE.txt.

import Foundation
import Security

protocol CredentialStorage {
    func read(scope: String?) -> String?
    func write(_ value: String?, scope: String?) throws
}

struct KeychainCredentials: CredentialStorage {
    private var service: String {
        (Bundle.main.bundleIdentifier ?? "io.github.lollipopflac.lollipop") + ".credentials"
    }
    private func query(scope: String?) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: scope.map { "game:" + Data($0.utf8).base64EncodedString() }
                ?? "global",
        ]
    }

    func read(scope: String?) -> String? {
        var attributes = query(scope: scope)
        attributes[kSecReturnData as String] = true
        attributes[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(attributes as CFDictionary, &result) == errSecSuccess,
            let data = result as? Data
        else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func write(_ value: String?, scope: String?) throws {
        let attributes = query(scope: scope)
        let status: OSStatus
        if let value, !value.isEmpty {
            let data = Data(value.utf8)
            let update = [kSecValueData as String: data]
            let existing = SecItemUpdate(attributes as CFDictionary, update as CFDictionary)
            if existing == errSecItemNotFound {
                var insert = attributes
                insert[kSecValueData as String] = data
                insert[kSecAttrAccessible as String] =
                    kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
                status = SecItemAdd(insert as CFDictionary, nil)
            } else {
                status = existing
            }
        } else {
            let deletion = SecItemDelete(attributes as CFDictionary)
            status = deletion == errSecItemNotFound ? errSecSuccess : deletion
        }
        guard status == errSecSuccess else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
    }
}
