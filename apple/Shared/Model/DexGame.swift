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

    private var refusal: EncounterProblem { EncounterProblem("This is a test copy, so it does not talk to the home database.") }

    func upload(_ items: [UploadItem]) async throws -> UploadResponse { throw refusal }
    func fetch() async throws -> [ServerEncounter] { throw refusal }
    func fetchSkin() async throws -> String? { throw refusal }
    func saveSkin(_ id: String) async throws {}

    func googleStart(challenge: String) throws -> URL { throw refusal }
    func requestCode(email: String) async throws { throw refusal }
    func signIn(_ proof: SignInProof) async throws { throw refusal }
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
        guard let signedInEmail else { return }
        if store.owner == nil { store.adopt(by: signedInEmail) } else { store.claim(by: signedInEmail) }
    }

    var isSignedIn: Bool { signedInEmail != nil }

    /// Signs this device in with a proof from Apple, Google or an emailed code, then sends what waited here and
    /// picks up what the account already holds.
    func signIn(_ proof: SignInProof) async throws {
        try await transport.signIn(proof)
        signedInEmail = transport.signedInEmail
        if let signedInEmail, store.claim(by: signedInEmail) { clearQueue() }
        await upload()
        await sync()
    }

    /// Signs this device out. The account's foods leave with it; anything not yet uploaded stays waiting here.
    func signOut() async {
        await transport.signOut()
        leaveAccount()
    }

    /// Deletes the account and everything on it, then signs this device out.
    func deleteAccount() async throws {
        try await transport.deleteAccount()
        leaveAccount()
    }

    private func leaveAccount() {
        signedInEmail = transport.signedInEmail
        store.forgetUploaded()
        clearQueue()
        uploadError = nil
        syncProblem = nil
        skinProblem = nil
    }

    private func clearQueue() {
        queue = []
        queueTotal = 0
    }

    /// The food whose unlock animation is on screen.
    var unlocking: EntryCard? { queue.first }

    /// Where the animation is, counting from 1.
    var unlockProgress: (position: Int, total: Int) { (queueTotal - queue.count + 1, queueTotal) }

    /// Sends everything new as one array, then plays what it unlocked.
    func upload() async {
        let pending = store.pending
        guard !pending.isEmpty else { return }
        let account = signedInEmail
        isUploading = true
        defer { isUploading = false }
        do {
            let response = try await transport.upload(pending)
            // Someone signed out while it was going up: the foods are in that account, and this device lets go of them.
            guard signedInEmail == account else { return store.surrender(pending) }
            store.merge(response.encounters)
            store.sent(pending)
            uploadError = nil
            playAwaitingUnlocks()
        } catch {
            guard signedInEmail == account else { return }
            uploadError = (error as? EncounterProblem)?.message ?? error.localizedDescription
            signedInEmail = transport.signedInEmail
        }
    }

    /// Picks up what has arrived from other devices and plays it. Not reaching the server leaves the game as it is.
    func sync() async {
        // A signed-out device keeps to itself: nothing to fetch, and nothing to warn about.
        guard let account = signedInEmail else { return }
        // The skin comes first, so an unlock that follows is drawn in the look it will finish in.
        do {
            if skins.unsent {
                try await sendSkin()
            } else {
                let chosen = try await transport.fetchSkin()
                guard signedInEmail == account else { return }
                skins.received(chosen)
                skinProblem = nil
            }
        } catch {
            guard signedInEmail == account else { return }
            skinProblem = (error as? EncounterProblem)?.message ?? error.localizedDescription
        }
        do {
            let held = try await transport.fetch()
            // An answer for someone who has signed out since is not for whoever is here now.
            guard signedInEmail == account else { return }
            store.merge(held)
            syncProblem = nil
            playAwaitingUnlocks()
        } catch {
            guard signedInEmail == account else { return }
            syncProblem = (error as? EncounterProblem)?.message ?? error.localizedDescription
        }
        signedInEmail = transport.signedInEmail
    }

    /// Changes the look here at once, and on every other device once the home database has it.
    func choose(skin: DexSkin) async {
        skins.choose(skin)
        // Signed out, the choice waits here and goes up when you sign in.
        guard let account = signedInEmail else { return }
        do {
            try await sendSkin()
        } catch {
            guard signedInEmail == account else { return }
            skinProblem = (error as? EncounterProblem)?.message ?? error.localizedDescription
        }
    }

    private func sendSkin() async throws {
        try await transport.saveSkin(skins.skin.id)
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
