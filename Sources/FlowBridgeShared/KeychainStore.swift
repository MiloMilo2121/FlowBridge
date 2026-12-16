// Solo sulle piattaforme Apple: la CI compila il pacchetto condiviso anche su Linux, senza Security.
#if canImport(Security)
import Foundation
import Security

/// Keychain for the provider keys. Secrets never touch UserDefaults (shared,
/// unencrypted); items are device-only and readable after first unlock so a
/// background dictation can use them. They live in the App Group's keychain
/// group, so the keyboard reads the dictation key too.
public enum KeychainStore {
    public enum Key: String, CaseIterable {
        /// ElevenLabs Scribe: meetings.
        case meetings = "providerAPIKey"
        /// AssemblyAI streaming: dictation.
        case dictation = "assemblyAIKey"
        /// L'archivio condiviso col Mac: indirizzo e gettone (il repo e' pubblico, niente qui).
        case archivioIndirizzo = "archivioIndirizzo"
        case archivio = "archivioGettone"
    }

    public static func save(_ value: String, for key: Key) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        SecItemDelete(query(key) as CFDictionary)
        guard !trimmed.isEmpty else { return }
        // Se iOS rifiutasse il gruppo condiviso, la chiave resta almeno all'app: non si perde.
        if aggiungi(Data(trimmed.utf8), for: key, gruppo: FlowBridgeConstants.appGroupIdentifier) != errSecSuccess {
            aggiungi(Data(trimmed.utf8), for: key, gruppo: nil)
        }
    }

    public static func load(_ key: Key) -> String? {
        var item = query(key)
        item[kSecReturnData as String] = kCFBooleanTrue
        item[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(item as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Le chiavi salvate prima della tastiera stanno nel gruppo dell'app sola: si copiano nel gruppo
    /// condiviso, e la vecchia copia si toglie solo dopo. Da chiamare all'avvio dell'app.
    public static func condividi() {
        for key in Key.allCases {
            var cerca = query(key)
            cerca[kSecReturnAttributes as String] = kCFBooleanTrue
            cerca[kSecReturnData as String] = kCFBooleanTrue
            cerca[kSecMatchLimit as String] = kSecMatchLimitAll
            var risultato: AnyObject?
            guard SecItemCopyMatching(cerca as CFDictionary, &risultato) == errSecSuccess,
                  let copie = risultato as? [[String: Any]],
                  !copie.contains(where: { $0[kSecAttrAccessGroup as String] as? String == FlowBridgeConstants.appGroupIdentifier }),
                  let vecchia = copie.first, let dati = vecchia[kSecValueData as String] as? Data,
                  let gruppoVecchio = vecchia[kSecAttrAccessGroup as String] as? String,
                  aggiungi(dati, for: key, gruppo: FlowBridgeConstants.appGroupIdentifier) == errSecSuccess
            else { continue }
            var togli = query(key)
            togli[kSecAttrAccessGroup as String] = gruppoVecchio
            SecItemDelete(togli as CFDictionary)
        }
    }

    @discardableResult
    private static func aggiungi(_ dati: Data, for key: Key, gruppo: String?) -> OSStatus {
        var item = query(key)
        item[kSecValueData as String] = dati
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        if let gruppo { item[kSecAttrAccessGroup as String] = gruppo }
        return SecItemAdd(item as CFDictionary, nil)
    }

    private static func query(_ key: Key) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: FlowBridgeConstants.cloudKeychainService,
            kSecAttrAccount as String: key.rawValue
        ]
    }
}
#endif
