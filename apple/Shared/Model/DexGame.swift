import Foundation
import Observation

/// A failure someone should be told about, in words they can read.
struct EncounterProblem: Error, Equatable {
    let message: String

    init(_ message: String) {
        self.message = message
    }

    /// Nothing reaches the server until someone signs in on this device.
    static let signedOut = EncounterProblem("Sign in to upload.")
}

/// One food going up to the home database.
struct UploadItem: Codable, Equatable {
    /// The format the server stores and returns.
    static let dateFormat: ISO8601DateFormatter = {
        let format = ISO8601DateFormatter()
        format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return format
    }()

    let food: String
    let encounteredAt: String
    /// Raw, juiced or cooked; nil when nobody said.
    var form: String?
    /// The recipe it was had in.
    var recipe: String?

    init(food: String, encounteredAt: Date, form: String? = nil, recipe: String? = nil) {
        self.food = food
        self.encounteredAt = Self.dateFormat.string(from: encounteredAt)
        self.form = form
        self.recipe = recipe
    }
}

struct UploadBody: Codable {
    let encounters: [UploadItem]
}

struct ServerEncounter: Codable, Equatable {
    let food: String
    let encounteredAt: String
    let uploadedAt: String
}

struct UploadResponse: Codable {
    let new: [String]
    let encounters: [ServerEncounter]
}

/// An upload the server stored none of, and which of its foods were the problem.
struct RefusedUpload: Error, Equatable, Decodable {
    struct Misplaced: Equatable, Decodable {
        let food: String
        let recipe: String
    }

    let message: String
    /// Foods the server's Dex does not have.
    let unknown: [String]
    /// Foods named in a recipe the server does not hold as this app does.
    let misplaced: [Misplaced]

    private enum CodingKeys: String, CodingKey {
        case message = "error", unknown, misplaced
    }

    /// - Returns: what can still be sent: no unknown foods, and no recipe on a misplaced one
    func rest(of items: [UploadItem]) -> [UploadItem] {
        items.filter { !unknown.contains($0.food) }.map { item in
            guard misplaced.contains(where: { $0.food == item.food && $0.recipe == item.recipe }) else { return item }
            var plain = item
            plain.recipe = nil
            return plain
        }
    }
}

/// How the apps reach the home database.
protocol EncounterTransport {
    func upload(_ items: [UploadItem]) async throws -> UploadResponse
    func fetch() async throws -> [ServerEncounter]
    /// - Returns: the skin chosen on any device, or nil when none has been
    func fetchSkin() async throws -> String?
    func saveSkin(_ id: String) async throws
}

/// What the game talks to: the record and the account behind it. `APITransport` is both.
typealias DexTransport = EncounterTransport & AccountTransport

#if DEBUG
/// A test copy's record is made up, so it can never reach the real one, even if someone presses Upload or signs in in it.
struct TestCopyTransport: DexTransport {
    /// Who the copy pretends to be signed in as, for checking the signed-in screens. It still reaches nothing.
    var signedInEmail: String?
    var account: Account? { signedInEmail.map { Account(id: "test-copy", email: $0) } }
    func remember(_ account: Account?) {}

    private var refusal: EncounterProblem { EncounterProblem("This is a test copy, so it does not talk to the home database.") }

    func upload(_ items: [UploadItem]) async throws -> UploadResponse { throw refusal }
    func fetch() async throws -> [ServerEncounter] { throw refusal }
    func fetchSkin() async throws -> String? { throw refusal }
    func saveSkin(_ id: String) async throws {}

    func googleStart(challenge: String) throws -> URL { throw refusal }
    func requestCode(email: String) async throws { throw refusal }
    func signIn(_ proof: SignInProof) async throws -> Account { throw refusal }
    func signOut() async {}
    func deleteAccount() async throws { throw refusal }
}
#endif

/// The skin this device wears. The server holds the choice; this lets the look work offline.
@Observable
final class SkinStore {
    private static let skinKey = "skin"
    private static let unsentKey = "skinNotYetSent"

    private let defaults: UserDefaults
    private(set) var skin: DexSkin {
        didSet { Theme.skin = skin }
    }
    /// True when a choice made here has not reached the home database yet.
    private(set) var unsent: Bool

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        skin = defaults.string(forKey: Self.skinKey).flatMap(Dex.bundled.skin(id:)) ?? Dex.bundled.skins[0]
        unsent = defaults.bool(forKey: Self.unsentKey)
        Theme.skin = skin
    }

    func choose(_ new: DexSkin) {
        skin = new
        defaults.set(new.id, forKey: Self.skinKey)
        setUnsent(true)
    }

    func sent() {
        setUnsent(false)
    }

    /// Takes what another device chose. A skin this app does not have leaves the look alone.
    func received(_ id: String?) {
        guard let new = id.flatMap(Dex.bundled.skin(id:)) else { return }
        skin = new
        defaults.set(new.id, forKey: Self.skinKey)
    }

    /// Goes back to the look a new device has, with nothing to send.
    func forget() {
        skin = Dex.bundled.skins[0]
        defaults.removeObject(forKey: Self.skinKey)
        setUnsent(false)
    }

    private func setUnsent(_ value: Bool) {
        unsent = value
        defaults.set(value, forKey: Self.unsentKey)
    }
}

/// The game's moves: uploading, picking up what other devices uploaded, and the unlock animation.
@Observable
final class DexGame {
    let store: EncounterStore
    let skins: SkinStore
    let transport: DexTransport

    private(set) var isUploading = false
    private(set) var uploadError: String?
    private(set) var syncProblem: String?
    /// Why the last skin chosen here did not reach the other devices.
    private(set) var skinProblem: String?
    /// The animation's queue. Its first entry is on screen.
    private var queue: [EntryCard] = []
    private var queueTotal = 0

    /// The email this device is signed in as, or nil when signed out.
    private(set) var signedInEmail: String?

    init(store: EncounterStore, transport: DexTransport, skins: SkinStore = SkinStore()) {
        self.store = store
        self.transport = transport
        self.skins = skins
        signedInEmail = transport.signedInEmail
    }

    var isSignedIn: Bool { signedInEmail != nil }

    /// Whose foods are still here after their session ran out, or nil.
    var lapsed: Account? { isSignedIn ? nil : transport.account }

    /// Someone else's foods, never uploaded, that signing in here would lose.
    struct LeftBehind: Equatable {
        let email: String
        let foods: Int
    }

    /// Set when a different person has signed in and has to choose: `takeOver` or `backOut`.
    private(set) var leftBehind: LeftBehind?
    private var newcomer: Account?

    /// Signs this device in with a proof from Apple, Google or an emailed code, then sends what waited here and
    /// picks up what the account already holds. Another person's foods never go to this account: they are forgotten,
    /// and if some were never uploaded, `leftBehind` asks first.
    func signIn(_ proof: SignInProof) async throws {
        let account = try await transport.signIn(proof)
        if let before = transport.account, before.id != account.id {
            let waiting = foodsWaiting
            if waiting > 0 {
                newcomer = account
                leftBehind = LeftBehind(email: before.email, foods: waiting)
                return
            }
            forgetEveryone()
        }
        try await settle(as: account)
    }

    /// Forgets the last person's foods and carries on signing in.
    func takeOver() async throws {
        guard let account = newcomer else { return }
        forgetEveryone()
        try await settle(as: account)
    }

    /// Leaves the last person's foods as they were, and signs the newcomer out again.
    func backOut() async {
        newcomer = nil
        leftBehind = nil
        await transport.signOut()
        signedInEmail = transport.signedInEmail
    }

    private func settle(as account: Account) async throws {
        // Before the account is remembered, so being closed in between cannot skip it.
        if transport.account == nil { store.joinAccount() }
        try transport.remember(account)
        signedInEmail = transport.signedInEmail
        await upload()
        await sync()
    }

    /// Sends what waits, signs this device out and forgets everything on it.
    /// - Parameter losingWhatWaits: sign out even when some foods cannot be sent
    /// - Returns: how many foods would be lost, having changed nothing, or 0 once signed out
    func signOut(losingWhatWaits: Bool = false) async -> Int {
        if !losingWhatWaits {
            if skins.unsent { try? await sendSkin() }
            // Again for a food marked while the last upload was on its way.
            repeat { await upload() } while uploadError == nil && foodsWaiting > 0
            if foodsWaiting > 0 { return foodsWaiting }
        }
        // Forgotten before the server is told, so a food marked while it answers is a new one and stays.
        forgetEveryone()
        await transport.signOut()
        return 0
    }

    /// Deletes the account and everything on it, then signs this device out.
    func deleteAccount() async throws {
        do {
            try await ask { try await transport.deleteAccount() }
        } catch is AnsweredTooLate {
            return
        } catch {
            signedInEmail = transport.signedInEmail
            throw error
        }
        forgetEveryone()
    }

    private var foodsWaiting: Int { Set(store.pending.map(\.food)).count }

    private func forgetEveryone() {
        // The foods go first, so being closed in between never leaves them here with nobody's name on them.
        store.forgetEverything()
        skins.forget()
        // Nothing here needs the Keychain to take a new value, so removing the old one cannot be refused.
        try? transport.remember(nil)
        signedInEmail = nil
        newcomer = nil
        leftBehind = nil
        queue = []
        queueTotal = 0
        uploadError = nil
        syncProblem = nil
        skinProblem = nil
    }

    /// The food whose unlock animation is on screen.
    var unlocking: EntryCard? { queue.first }

    /// Where the animation is, counting from 1.
    var unlockProgress: (position: Int, total: Int) { (queueTotal - queue.count + 1, queueTotal) }

    /// Sends everything new as one array, then plays what it unlocked.
    func upload() async {
        let pending = store.pending
        guard !pending.isEmpty else { return }
        isUploading = true
        defer { isUploading = false }
        do {
            let held = try await send(pending)
            uploadError = held.isEmpty ? nil : "NutriDex does not have \(held.formatted(.list(type: .and))) yet, so it waits here."
            playAwaitingUnlocks()
        } catch is AnsweredTooLate {
            return
        } catch {
            uploadError = (error as? EncounterProblem)?.message ?? error.localizedDescription
            signedInEmail = transport.signedInEmail
        }
    }

    private struct AnsweredTooLate: Error {}

    /// Asks the server something about the person whose foods are here.
    /// - Throws: `AnsweredTooLate` when they have gone by the time it answers, so nothing of theirs is put back
    private func ask<Answer>(_ call: () async throws -> Answer) async throws -> Answer {
        let asker = transport.account
        do {
            let answer = try await call()
            guard transport.account == asker else { throw AnsweredTooLate() }
            return answer
        } catch {
            throw transport.account == asker ? error : AnsweredTooLate()
        }
    }

    /// Sends foods, and sends them again without whatever the server refuses.
    /// - Returns: the names of the foods it does not have, which stay waiting
    private func send(_ pending: [UploadItem]) async throws -> [String] {
        var items = pending
        var held: [String] = []
        while !items.isEmpty {
            do {
                let response = try await ask { try await transport.upload(items) }
                store.merge(response.encounters)
                store.sent(pending.filter { !held.contains($0.food) })
                break
            } catch let refused as RefusedUpload {
                let rest = refused.rest(of: items)
                // Every turn drops a food or a recipe, so this ends; a refusal that drops neither is a failure.
                guard rest != items else { throw EncounterProblem(refused.message) }
                held += refused.unknown
                items = rest
            }
        }
        return held.map { slug in Dex.bundled.cards.first { $0.kind == .ingredient && $0.slug == slug }?.name ?? slug }
    }

    /// Picks up what has arrived from other devices and plays it. Not reaching the server leaves the game as it is.
    func sync() async {
        // A signed-out device keeps to itself: nothing to fetch, and nothing to warn about.
        guard isSignedIn else { return }
        // The skin comes first, so an unlock that follows is drawn in the look it will finish in.
        do {
            if skins.unsent {
                try await sendSkin()
            } else {
                skins.received(try await ask { try await transport.fetchSkin() })
                skinProblem = nil
            }
        } catch is AnsweredTooLate {
            return
        } catch {
            skinProblem = (error as? EncounterProblem)?.message ?? error.localizedDescription
        }
        do {
            store.merge(try await ask { try await transport.fetch() })
            syncProblem = nil
            playAwaitingUnlocks()
        } catch is AnsweredTooLate {
            return
        } catch {
            syncProblem = (error as? EncounterProblem)?.message ?? error.localizedDescription
        }
        signedInEmail = transport.signedInEmail
    }

    /// Changes the look here at once, and on every other device once the home database has it.
    func choose(skin: DexSkin) async {
        skins.choose(skin)
        // Signed out, the choice waits here and goes up when you sign in.
        guard isSignedIn else { return }
        do {
            try await sendSkin()
        } catch is AnsweredTooLate {
            return
        } catch {
            skinProblem = (error as? EncounterProblem)?.message ?? error.localizedDescription
        }
    }

    private func sendSkin() async throws {
        try await ask { try await transport.saveSkin(skins.skin.id) }
        skins.sent()
        skinProblem = nil
    }

    /// Finishes the animation on screen and moves on. After the last one you are back where you were.
    func next() {
        guard let finished = queue.first else { return }
        store.celebrate(food: finished.slug)
        queue.removeFirst()
        if queue.isEmpty { queueTotal = 0 }
    }

    private func playAwaitingUnlocks() {
        let waiting = store.awaitingUnlock.filter { card in !queue.contains { $0.slug == card.slug } }
        queue += waiting
        queueTotal += waiting.count
    }
}
