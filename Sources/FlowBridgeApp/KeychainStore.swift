import FlowBridgeShared
import Foundation
import Security

/// Keychain for the provider keys. Secrets never touch UserDefaults (shared,
/// unencrypted); items are device-only and readable after first unlock so a
/// background dictation can use them.
enum KeychainStore {
    enum Key: String {
        /// ElevenLabs Scribe: meetings.
        case meetings = "providerAPIKey"
        /// AssemblyAI streaming: dictation.
        case dictation = "assemblyAIKey"
        /// L'archivio condiviso col Mac: indirizzo e gettone (il repo e' pubblico, niente qui).
        case archivioIndirizzo = "archivioIndirizzo"
        case archivio = "archivioGettone"
    }

    static func save(_ value: String, for key: Key) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        SecItemDelete(query(key) as CFDictionary)
        guard !trimmed.isEmpty else { return }
        var item = query(key)
        item[kSecValueData as String] = Data(trimmed.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }

    static func load(_ key: Key) -> String? {
        var item = query(key)
        item[kSecReturnData as String] = kCFBooleanTrue
        item[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(item as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func query(_ key: Key) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: FlowBridgeConstants.cloudKeychainService,
            kSecAttrAccount as String: key.rawValue
        ]
    }
}
