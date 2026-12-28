import Foundation
import Testing
@testable import NutriDexMac

/// A stand-in server holding two people's foods. Who signs in next is set by the test.
private final class TwoPeople: DexTransport {
    var signedInEmail: String?
    var next = "a@example.com"
    var foods = ["a@example.com": ["carrot", "kale"], "b@example.com": ["egg"]]
    /// Runs once while an answer is on its way back, after the server has done its part.
    var whileWaiting: (() async -> Void)?
    /// Runs once while a skin is asked for or saved, which then fails.
    var whileSkinFails: (() async -> Void)?

    func googleStart(challenge: String) throws -> URL { URL(string: "https://dex.test/start")! }
    func requestCode(email: String) async throws {}
    func signIn(_ proof: SignInProof) async throws { signedInEmail = next }
    func signOut() async { signedInEmail = nil }
    func deleteAccount() async throws { signedInEmail = nil }
    func fetchSkin() async throws -> String? { try await answerForSkin(); return nil }
    func saveSkin(_ id: String) async throws { try await answerForSkin() }

    func upload(_ items: [UploadItem]) async throws -> UploadResponse {
        let who = try whoIsAsking()
        foods[who]! += items.map(\.food).filter { !foods[who]!.contains($0) }
        let answer = foods[who]!.map(Self.row)
        await interrupt()
        return UploadResponse(new: items.map(\.food), encounters: answer)
    }

    func fetch() async throws -> [ServerEncounter] {
        let answer = foods[try whoIsAsking()]!.map(Self.row)
        await interrupt()
        return answer
    }

    private func whoIsAsking() throws -> String {
        guard let signedInEmail else { throw EncounterProblem.signedOut }
        return signedInEmail
    }

    private func answerForSkin() async throws {
        guard let run = whileSkinFails else { return }
        whileSkinFails = nil
        await run()
        throw EncounterProblem("no skin today")
    }

    private func interrupt() async {
        let run = whileWaiting
        whileWaiting = nil
        await run?()
    }

    private static func row(_ food: String) -> ServerEncounter {
        ServerEncounter(food: food, encounteredAt: "2026-11-02T12:00:00.000Z", uploadedAt: "2026-11-02T12:05:00.000Z")
    }
}

/// One person's foods never show in another's dex, however the first one's sign-in ended.
@MainActor
struct SharedDeviceTests {
    private let server = TwoPeople()
    private let defaults = UserDefaults(suiteName: "nutridex-shared-\(UUID().uuidString)")!
    private let proof = SignInProof.emailed(email: "someone@example.com", code: "123456")

    private func launch() -> DexGame { DexGame(store: EncounterStore(defaults: defaults), transport: server, skins: SkinStore(defaults: defaults)) }
    private func foods(_ game: DexGame) -> [String] { game.store.records.keys.sorted() }

    private func signedIn(as email: String, in game: DexGame) async throws {
        server.next = email
        try await game.signIn(proof)
    }

    @Test func aSignInThatEndsWhileTheAppIsOpenLeavesNothingForTheNextPerson() async throws {
        let game = launch()
        try await signedIn(as: "a@example.com", in: game)
        server.signedInEmail = nil
        await game.sync()
        try await signedIn(as: "b@example.com", in: game)
        #expect(foods(game) == ["egg"])
    }

    @Test func aSignInThatRunsOutWhileTheAppIsClosedLeavesNothingForTheNextPerson() async throws {
        try await signedIn(as: "a@example.com", in: launch())
        server.signedInEmail = nil
        let reopened = launch()
        try await signedIn(as: "b@example.com", in: reopened)
        #expect(foods(reopened) == ["egg"])
    }

    @Test func aSignInThatRunsOutKeepsTheFoodsForTheSamePerson() async throws {
        let game = launch()
        try await signedIn(as: "a@example.com", in: game)
        while game.unlocking != nil { game.next() }
        server.signedInEmail = nil
        await game.sync()
        #expect(foods(game) == ["carrot", "kale"])
        try await signedIn(as: "a@example.com", in: game)
        #expect(foods(game) == ["carrot", "kale"])
        #expect(game.unlocking == nil, "nothing they had already unlocked plays again")
    }

    @Test func foodsWhoseOwnerWasNeverWrittenDownLeaveWhenSomeoneSignsIn() async throws {
        EncounterStore(defaults: defaults).merge([ServerEncounter(food: "carrot", encounteredAt: "2026-11-02T12:00:00.000Z", uploadedAt: "2026-11-02T12:05:00.000Z")])
        let game = launch()
        try await signedIn(as: "b@example.com", in: game)
        #expect(foods(game) == ["egg"])
    }

    @Test func aFetchThatAnswersAfterSigningOutIsDropped() async throws {
        let game = launch()
        try await signedIn(as: "a@example.com", in: game)
        server.whileWaiting = { await game.signOut() }
        await game.sync()
        #expect(foods(game).isEmpty)
        #expect(game.unlocking == nil)
    }

    @Test func aSkinThatCannotBeFetchedAfterSigningOutWarnsNobody() async throws {
        let game = launch()
        try await signedIn(as: "a@example.com", in: game)
        server.whileSkinFails = { await game.signOut() }
        await game.sync()
        #expect(game.skinProblem == nil)
    }

    @Test func aSkinThatCannotBeSavedAfterSomeoneElseSignsInWarnsNobody() async throws {
        let game = launch()
        try await signedIn(as: "a@example.com", in: game)
        server.whileSkinFails = {
            await game.signOut()
            try? await signedIn(as: "b@example.com", in: game)
        }
        await game.choose(skin: Dex.bundled.skins[1])
        #expect(game.skinProblem == nil)
        #expect(foods(game) == ["egg"])
    }

    @Test func anUploadThatGotThroughBeforeSigningOutLeavesTheDeviceToo() async throws {
        let game = launch()
        try await signedIn(as: "a@example.com", in: game)
        game.store.encounter(food: "apple")
        server.whileWaiting = { await game.signOut() }
        await game.upload()
        #expect(server.foods["a@example.com"]!.contains("apple"))
        #expect(foods(game).isEmpty)
        #expect(game.store.pending.isEmpty)
    }

    @Test func anAnswerForOnePersonIsNotGivenToTheNext() async throws {
        let game = launch()
        try await signedIn(as: "a@example.com", in: game)
        server.whileWaiting = { [server, proof] in
            await game.signOut()
            server.next = "b@example.com"
            try? await game.signIn(proof)
        }
        await game.sync()
        #expect(foods(game) == ["egg"])
    }

    @Test func whatStillWaitsToUploadStaysWhenThePersonChanges() async throws {
        let game = launch()
        try await signedIn(as: "a@example.com", in: game)
        server.signedInEmail = nil
        game.store.encounter(food: "apple")
        try await signedIn(as: "b@example.com", in: game)
        #expect(foods(game) == ["apple", "egg"])
    }
}
