import Foundation
import Security

/// A signed-in person's NutriDex session, as `POST /api/v1/session` returns it.
struct Session: Codable, Equatable {
    let token: String
    let email: String
    /// The id of the account it signs in to.
    let account: String
    let expiresAt: Date
}

/// The account a device's foods belong to. The id tells two accounts apart even when they share an email.
struct Account: Codable, Equatable {
    let id: String
    let email: String
}

/// Where this device keeps its session: the Keychain, on this device only and never in a backup.
struct SessionStore {
    let service: String

    init(service: String = "NutriDex.session") {
        self.service = service
    }

    /// - Returns: the session, or nil when signed out or when the stored one has expired
    func current(now: Date = .now) -> Session? {
        guard let session = read(Session.self, "session"), session.expiresAt > now else { return nil }
        return session
    }

    /// Whose foods this device holds. It outlives a session that ran out, so the next person to sign in is told apart.
    var account: Account? { read(Account.self, "account") }

    /// - Parameter account: whose foods this device holds from now on, or nil once it holds nobody's
    /// - Throws: `EncounterProblem` when the Keychain refuses it
    func remember(_ account: Account?) throws {
        guard let account else {
            SecItemDelete(item("account") as CFDictionary)
            return
        }
        try keep(account, "account")
    }

    /// Keeps a session, replacing any already kept.
    /// - Throws: `EncounterProblem` when the Keychain refuses it
    func save(_ session: Session) throws {
        try keep(session, "session")
    }

    /// Ends the session on this device. Whose foods it holds is still remembered.
    func clear() {
        SecItemDelete(item("session") as CFDictionary)
    }

    /// Ends one session, leaving any that has replaced it since.
    func end(_ token: String) {
        if read(Session.self, "session")?.token == token { clear() }
    }

    private func read<Kept: Decodable>(_ type: Kept.Type, _ name: String) -> Kept? {
        var query = item(name)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var found: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
        return try? Self.decoder.decode(type, from: data)
    }

    private func keep(_ value: some Encodable, _ name: String) throws {
        let data = try Self.encoder.encode(value)
        SecItemDelete(item(name) as CFDictionary)
        var add = item(name)
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw EncounterProblem("This device would not keep your sign-in (Keychain error \(status)).")
        }
    }

    private func item(_ name: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: name]
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
