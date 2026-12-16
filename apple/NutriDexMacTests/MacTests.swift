import AppKit
import Foundation
import SwiftUI
import Testing
@testable import NutriDexMac

@MainActor
private func freshStore() -> (EncounterStore, UserDefaults) {
    let defaults = UserDefaults(suiteName: "nutridex-tests-\(UUID().uuidString)")!
    return (EncounterStore(defaults: defaults), defaults)
}

@MainActor
struct EncounterTests {
    @Test func nothingIsRevealedAtFirst() {
        let (store, _) = freshStore()
        #expect(!store.isRevealed(.ingredient, "carrot"))
        #expect(!store.isRevealed(.compound, "beta-carotene"))
        #expect(!store.isRevealed(.effect, "vision"))
    }

    @Test func aRecordThatCannotBeReadIsKeptAsideAndNotWrittenOver() {
        let defaults = UserDefaults(suiteName: "nutridex-tests-\(UUID().uuidString)")!
        let damaged = Data("not a record".utf8)
        defaults.set(damaged, forKey: "encounterRecords")
        #expect(defaults.data(forKey: "encounterRecords") == damaged)

        let store = EncounterStore(defaults: defaults)
        #expect(store.records.isEmpty)
        store.encounter(food: "carrot")
        #expect(defaults.data(forKey: "encounterRecords") != damaged)
        #expect(defaults.data(forKey: "encounterRecords.unreadable") == damaged)
    }

    @Test func havingAFoodRevealsItAndWhatItCarriesAndDoes() {
        let (store, _) = freshStore()
        store.encounter(food: "carrot")
        #expect(store.isRevealed(.ingredient, "carrot"))
        #expect(store.isRevealed(.compound, "beta-carotene"))
        #expect(store.isRevealed(.compound, "vitamin-a"))
        #expect(store.isRevealed(.effect, "vision"))
    }

    @Test func itRevealsNothingElse() {
        let (store, _) = freshStore()
        store.encounter(food: "carrot")
        #expect(!store.isRevealed(.ingredient, "kale"))
        #expect(!store.isRevealed(.compound, "curcumin"))
        #expect(!store.isRevealed(.compound, "zinc"))
        #expect(!store.isRevealed(.effect, "nails"))
    }

    @Test func itSurvivesARelaunch() {
        let (store, defaults) = freshStore()
        let when = Date(timeIntervalSince1970: 1_800_000_000)
        store.encounter(food: "carrot", on: when)
        let relaunched = EncounterStore(defaults: defaults)
        #expect(relaunched.isRevealed(.ingredient, "carrot"))
        #expect(relaunched.date(of: "carrot") == when)
    }

    @Test func progressCountsWhatIsRevealedOfEachKind() {
        let (store, _) = freshStore()
        #expect(store.progress(of: .ingredient) == (seen: 0, total: 15))
        store.encounter(food: "carrot")
        #expect(store.progress(of: .ingredient) == (seen: 1, total: 15))
        #expect(store.progress(of: .compound).seen == Dex.bundled.reveals["carrot"]?.compounds.count)
        #expect(store.progress(of: .effect).total == 29)
    }

    @Test func itSaysWhichFoodsRevealAnEntry() {
        let names = Dex.bundled.foods(revealing: .compound, "curcumin").map(\.slug)
        #expect(names == ["turmeric"])
        #expect(Dex.bundled.foods(revealing: .effect, "vision").map(\.slug).contains("carrot"))
    }

    @Test func aFilterShowsOnlyWhatItAsksFor() {
        let (store, _) = freshStore()
        store.encounter(food: "carrot")
        let foods = Dex.bundled.cards.filter { $0.kind == .ingredient }
        #expect(EncounterFilter.encountered.apply(foods, store: store).map(\.slug) == ["carrot"])
        #expect(EncounterFilter.notYet.apply(foods, store: store).count == 14)
        #expect(EncounterFilter.all.apply(foods, store: store).count == 15)
    }
}

@MainActor
struct RecipeTests {
    private var juice: Recipe { Dex.bundled.recipes.first { $0.slug == "juice" }! }

    @Test func theSnapshotHoldsTheJuiceAsItsGridAndItsStages() {
        #expect(juice.rows.map(\.name) == ["Granny Smith apple", "Carrot", "Beet", "Kale"])
        #expect(juice.steps.isEmpty)
        #expect(juice.stages.map { $0.foods.map(\.slug) } == [["granny-smith-apple"], ["carrot"], ["beet"], ["kale"]])
        #expect(juice.stages[1].sourced.contains { $0.compound == "Dietary fiber" })
        #expect(!juice.absorption.isEmpty)
    }

    @Test func aRecipeSaysWhichOfItsFoodsHaveNeverBeenHad() {
        let (store, _) = freshStore()
        #expect(juice.notHad(in: store).map(\.food) == ["granny-smith-apple", "carrot", "beet", "kale"])
        store.encounter(food: "carrot")
        #expect(juice.notHad(in: store).map(\.food) == ["granny-smith-apple", "beet", "kale"])
    }

    @Test func cookingARecipeHasEveryFoodInItAndWaitsToUploadEachInThatRecipe() {
        let (store, _) = freshStore()
        let when = Date(timeIntervalSince1970: 1_800_000_000)
        store.cook(juice, on: when)
        #expect(juice.notHad(in: store).isEmpty)
        #expect(store.isRevealed(.ingredient, "kale"))
        #expect(store.pending == ["granny-smith-apple", "carrot", "beet", "kale"].map { UploadItem(food: $0, encounteredAt: when, form: "juiced", recipe: "juice") })
    }

    @Test func aFoodAlreadyWaitingStillGoesUpAsItsOwnFirstTime() {
        let (store, _) = freshStore()
        let earlier = Date(timeIntervalSince1970: 1_700_000_000)
        store.encounter(food: "carrot", on: earlier)
        store.cook(juice, on: Date(timeIntervalSince1970: 1_800_000_000))
        #expect(store.pending.first == UploadItem(food: "carrot", encounteredAt: earlier))
        #expect(store.pending.count == 5)
        #expect(store.date(of: "carrot") == earlier)
    }

    @Test func cookedCatchesThatCannotBeReadAreKeptAside() {
        let defaults = UserDefaults(suiteName: "cooked-\(UUID().uuidString)")!
        let unreadable = Data("not a list".utf8)
        defaults.set(unreadable, forKey: "cookedCatches")
        let store = EncounterStore(defaults: defaults)
        #expect(store.cooked.isEmpty)
        store.encounter(food: "carrot")
        #expect(defaults.data(forKey: "cookedCatches.unreadable") == unreadable)
    }

    @Test func cookedCatchesSurviveARelaunchAndGoOnceUploaded() {
        let (store, defaults) = freshStore()
        store.cook(juice)
        let relaunched = EncounterStore(defaults: defaults)
        #expect(relaunched.cooked.count == 4)
        relaunched.sent(relaunched.pending)
        #expect(EncounterStore(defaults: defaults).cooked.isEmpty)
    }

    @Test func anUploadCarriesTheRecipeAndLeavesNothingWaiting() async {
        let (store, _) = freshStore()
        let transport = StubTransport()
        let game = DexGame(store: store, transport: transport)
        store.cook(juice)
        await game.upload()
        #expect(transport.recipes == [["juice", "juice", "juice", "juice"]])
        #expect(store.pending.isEmpty)
    }

    @Test func anUploadThatFailsKeepsTheCookedCatchesWaiting() async {
        let (store, _) = freshStore()
        let transport = StubTransport()
        transport.failure = EncounterProblem("no network")
        store.cook(juice)
        await DexGame(store: store, transport: transport).upload()
        #expect(store.cooked.count == 4)
    }

    @Test func anUploadItemLeavesOutWhatNobodySaid() throws {
        let plain = try JSONSerialization.jsonObject(with: JSONEncoder().encode(UploadItem(food: "carrot", encounteredAt: .now))) as! [String: Any]
        #expect(Set(plain.keys) == ["food", "encounteredAt"])
    }
}

@MainActor
struct DescriptionTests {
    @Test func everyEntrySaysSomethingBeforeItIsEncountered() {
        #expect(Dex.bundled.cards.allSatisfy { !$0.description.isEmpty })
    }
}

@MainActor
struct SilhouetteTests {
    /// - Returns: the alpha of one pixel of the asset drawn at 64 points
    private func alpha(of name: String, x: Int, y: Int) throws -> CGFloat {
        let image = try #require(NSImage(named: name))
        let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 64, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        image.draw(in: NSRect(x: 0, y: 0, width: 64, height: 64))
        NSGraphicsContext.restoreGraphicsState()
        return try #require(bitmap.colorAt(x: x, y: y)).alphaComponent
    }

    // At 64 points the tile starts near 2 with corners about 10 across, so (12, 12) is on the tile but
    // off every creature, and a true corner like (3, 3) would be clear even with the tile left in.
    @Test func aFoodsSilhouetteIsItsShapeNotASquare() throws {
        #expect(try alpha(of: "food-carrot", x: 12, y: 12) > 0.9)
        #expect(try alpha(of: "food-carrot-silhouette", x: 12, y: 12) == 0)
        #expect(try alpha(of: "food-carrot-silhouette", x: 32, y: 32) > 0.9)
    }

    @Test func aCompoundsSilhouetteIsItsShapeNotASquare() throws {
        #expect(try alpha(of: "compound-iron", x: 12, y: 12) > 0.9)
        #expect(try alpha(of: "compound-iron-silhouette", x: 12, y: 12) == 0)
        #expect(try alpha(of: "compound-iron-silhouette", x: 32, y: 32) > 0.9)
    }

    @Test func aSilhouetteDropsTheShadowUnderTheCreature() throws {
        #expect(try alpha(of: "food-carrot", x: 22, y: 57) > 0)
        #expect(try alpha(of: "food-carrot-silhouette", x: 22, y: 57) == 0)
    }

    @Test func everyFoodAndCompoundHasOne() {
        for card in Dex.bundled.cards where card.kind != .effect {
            #expect(NSImage(named: "\(card.creatureAssetName)-silhouette") != nil, "\(card.slug)")
        }
    }
}

@MainActor
struct CompareTests {
    private var foods: [CompareFood] { Dex.bundled.compare }

    private func amount(_ food: CompareFood, _ slug: String) -> Double? {
        food.panel.first { $0.slug == slug }?.amount
    }

    @Test func descendingPutsTheRichestFirst() throws {
        let sorted = foods.sorted(using: CompareOrder(.nutrient("vitamin-c"), order: .reverse))
        #expect(sorted.first?.slug == "kale")
    }

    @Test func ascendingPutsTheLeastFirst() throws {
        let sorted = foods.sorted(using: CompareOrder(.nutrient("vitamin-c"), order: .forward))
        let lowest = try #require(sorted.first)
        let first = amount(lowest, "vitamin-c")
        #expect(first == sorted.compactMap { amount($0, "vitamin-c") }.min())
    }

    @Test func missingAmountsStayLastEitherWay() {
        let gaps = foods.flatMap { food in food.panel.filter { $0.amount == nil }.map(\.slug) }
        guard let slug = gaps.first else { return }
        for order in [SortOrder.forward, .reverse] {
            let sorted = foods.sorted(using: CompareOrder(.nutrient(slug), order: order))
            let values = sorted.map { amount($0, slug) }
            let firstMissing = values.firstIndex { $0 == nil }!
            #expect(values[firstMissing...].allSatisfy { $0 == nil })
        }
    }

    @Test func namesSortAlphabetically() {
        let sorted = foods.sorted(using: CompareOrder(.name, order: .forward))
        #expect(sorted.first?.slug == "beet")
        #expect(sorted.last?.slug == "watermelon")
    }
}

/// Stands in for the server, recording what it is sent.
private final class StubTransport: DexTransport {
    /// Who the session kept here signs in as. Like the real one, it counts only while it is theirs whose foods are here.
    var session: Account? = Account(id: "fay", email: "fay@example.com")
    var signedInEmail: String? { session?.id == account?.id ? session?.email : nil }

    /// A call held open until `release`, to test what happens meanwhile.
    enum Call { case fetch, upload, signOut, delete }
    private var holding: Call?
    private var arrived: CheckedContinuation<Void, Never>?
    private var held: CheckedContinuation<Void, Never>?

    /// Holds the next `call` open once it starts.
    func hold(_ call: Call) { holding = call }
    /// Waits until the held call has started.
    func started() async {
        if held == nil { await withCheckedContinuation { arrived = $0 } }
    }
    func release() {
        held?.resume()
        held = nil
    }
    private func pause(at call: Call) async {
        guard holding == call else { return }
        holding = nil
        await withCheckedContinuation {
            held = $0
            arrived?.resume()
            arrived = nil
        }
    }

    /// Whose foods the device says it holds, which outlives a session that ran out.
    private(set) var account: Account? = Account(id: "fay", email: "fay@example.com")
    /// Who the server says the next proof belongs to.
    var proves = Account(id: "fay", email: "fay@example.com")
    func googleStart(challenge: String) throws -> URL { URL(string: "https://dex.test/start")! }
    func requestCode(email: String) async throws {}
    func signIn(_ proof: SignInProof) async throws -> Account {
        session = proves
        return proves
    }
    func remember(_ new: Account?) { account = new }
    func signOut() async {
        session = nil
        await pause(at: .signOut)
    }
    func deleteAccount() async throws {
        let deleting = session
        await pause(at: .delete)
        if session == deleting { session = nil }
        if let failure { throw failure }
    }

    /// The server's side of a session that ran out: every call is refused, and the device reads as signed out.
    func sessionRunsOut() {
        session = nil
        failure = EncounterProblem("You were signed out. Sign in again.")
    }

    /// Foods and recipes this server does not have, each of which refuses the whole upload naming it.
    var missingFoods: Set<String> = []
    var missingRecipes: Set<String> = []

    var uploads: [[String]] = []
    var recipes: [[String?]] = []
    var serverFoods: [String] = []
    var failure: EncounterProblem?

    func upload(_ items: [UploadItem]) async throws -> UploadResponse {
        guard signedInEmail != nil else { throw EncounterProblem.signedOut }
        if let failure {
            await pause(at: .upload)
            throw failure
        }
        let unknown = items.map(\.food).filter(missingFoods.contains)
        if !unknown.isEmpty { throw RefusedUpload(message: "not foods in the Dex", unknown: unknown, misplaced: []) }
        let misplaced = items.filter { $0.recipe.map(missingRecipes.contains) ?? false }.map { RefusedUpload.Misplaced(food: $0.food, recipe: $0.recipe!) }
        if !misplaced.isEmpty { throw RefusedUpload(message: "not in a recipe this record holds", unknown: [], misplaced: misplaced) }
        uploads.append(items.map(\.food))
        recipes.append(items.map(\.recipe))
        let added = items.map(\.food).filter { !serverFoods.contains($0) }
        serverFoods += added
        let answer = UploadResponse(new: added, encounters: serverFoods.map(Self.row))
        await pause(at: .upload)
        return answer
    }

    var serverSkin: String?
    var skinFailure: EncounterProblem?
    private(set) var savedSkins: [String] = []

    func fetchSkin() async throws -> String? {
        if let skinFailure { throw skinFailure }
        return serverSkin
    }

    func saveSkin(_ id: String) async throws {
        guard signedInEmail != nil else { throw EncounterProblem.signedOut }
        if let skinFailure { throw skinFailure }
        savedSkins.append(id)
        serverSkin = id
    }

    func fetch() async throws -> [ServerEncounter] {
        guard signedInEmail != nil else { throw EncounterProblem.signedOut }
        if let failure {
            await pause(at: .fetch)
            throw failure
        }
        let answer = serverFoods.map(Self.row)
        await pause(at: .fetch)
        return answer
    }

    private static func row(_ food: String) -> ServerEncounter {
        ServerEncounter(food: food, encounteredAt: "2026-11-02T12:00:00.000Z", uploadedAt: "2026-11-02T12:05:00.000Z")
    }
}

@MainActor
private func freshGame() -> (DexGame, StubTransport, UserDefaults) {
    let defaults = UserDefaults(suiteName: "nutridex-tests-\(UUID().uuidString)")!
    let transport = StubTransport()
    return (DexGame(store: EncounterStore(defaults: defaults), transport: transport), transport, defaults)
}

@MainActor
struct UploadTests {
    @Test func aNewEncounterWaitsUntilYouUpload() {
        let (game, transport, _) = freshGame()
        game.store.encounter(food: "carrot")
        #expect(game.store.pending.map(\.food) == ["carrot"])
        #expect(transport.uploads.isEmpty)
        #expect(game.store.isRevealed(.ingredient, "carrot"))
    }

    @Test func uploadSendsOnlyWhatIsNewAsOneArray() async {
        let (game, transport, _) = freshGame()
        game.store.encounter(food: "carrot")
        await game.upload()
        game.store.encounter(food: "kale")
        game.store.encounter(food: "egg")
        await game.upload()
        #expect(transport.uploads == [["carrot"], ["egg", "kale"]])
        #expect(game.store.pending.isEmpty)
    }

    @Test func nothingNewSendsNothing() async {
        let (game, transport, _) = freshGame()
        await game.upload()
        #expect(transport.uploads.isEmpty)
    }

    @Test func aFailedUploadKeepsEverythingAndSaysWhy() async {
        let (game, transport, _) = freshGame()
        game.store.encounter(food: "carrot")
        transport.failure = EncounterProblem("The home database did not answer.")
        await game.upload()
        #expect(game.store.pending.map(\.food) == ["carrot"])
        #expect(game.uploadError == "The home database did not answer.")
        #expect(game.unlocking == nil)
        transport.failure = nil
        await game.upload()
        #expect(game.uploadError == nil)
        #expect(game.store.pending.isEmpty)
    }
}

@MainActor
struct UnlockTests {
    @Test func uploadingPlaysEachNewFoodThenNextReturnsYouToTheScreen() async {
        let (game, _, _) = freshGame()
        game.store.encounter(food: "carrot")
        game.store.encounter(food: "kale")
        await game.upload()
        #expect(game.unlocking?.slug == "carrot")
        #expect(game.unlockProgress == (position: 1, total: 2))
        game.next()
        #expect(game.unlocking?.slug == "kale")
        #expect(game.unlockProgress == (position: 2, total: 2))
        game.next()
        #expect(game.unlocking == nil)
    }

    @Test func gettingOnTheComputerPlaysWhatArrivedFromAnotherDevice() async {
        let (game, transport, _) = freshGame()
        transport.serverFoods = ["egg"]
        await game.sync()
        #expect(game.store.isRevealed(.ingredient, "egg"))
        #expect(game.unlocking?.slug == "egg")
    }

    @Test func anUnlockPlaysOnlyOnce() async {
        let (game, transport, _) = freshGame()
        transport.serverFoods = ["egg"]
        await game.sync()
        game.next()
        await game.sync()
        #expect(game.unlocking == nil)
    }

    @Test func oneYouClosedTheAppOnStillPlaysNextTime() async {
        let (game, transport, defaults) = freshGame()
        transport.serverFoods = ["egg"]
        await game.sync()
        let relaunched = DexGame(store: EncounterStore(defaults: defaults), transport: transport)
        await relaunched.sync()
        #expect(relaunched.unlocking?.slug == "egg")
    }

    @Test func aFinishedOneStaysFinishedAfterARelaunch() async {
        let (game, transport, defaults) = freshGame()
        transport.serverFoods = ["egg"]
        await game.sync()
        game.next()
        let relaunched = DexGame(store: EncounterStore(defaults: defaults), transport: transport)
        await relaunched.sync()
        #expect(relaunched.unlocking == nil)
        #expect(relaunched.store.isRevealed(.ingredient, "egg"))
    }

    @Test func aFailedSyncChangesNothingAndSaysSo() async {
        let (game, transport, _) = freshGame()
        game.store.encounter(food: "carrot")
        transport.failure = EncounterProblem("The home database did not answer.")
        await game.sync()
        #expect(game.store.isRevealed(.ingredient, "carrot"))
        #expect(game.syncProblem == "The home database did not answer.")
    }

    @Test func aSyncDoesNotInterruptAnAnimationAlreadyPlaying() async {
        let (game, transport, _) = freshGame()
        transport.serverFoods = ["egg"]
        await game.sync()
        transport.serverFoods = ["egg", "kale"]
        await game.sync()
        #expect(game.unlocking?.slug == "egg")
        game.next()
        #expect(game.unlocking?.slug == "kale")
    }
}

@MainActor
struct VisibilityTests {
    private func visibility(_ foods: [String]) -> DexVisibility {
        let (store, _) = freshStore()
        for food in foods { store.encounter(food: food) }
        return DexVisibility(store: store)
    }

    @Test func nothingShowsBeforeYouEncounterIt() {
        let v = visibility([])
        #expect(!v.shows(.ingredient, "carrot"))
        #expect(!v.shows(.compound, "beta-carotene"))
        #expect(!v.shows(.effect, "vision"))
    }

    @Test func aScreenNobodyGaveAViewToShowsNothing() {
        let unset = EnvironmentValues().dexVisibility
        #expect(!unset.isEverything)
        #expect(!unset.shows(.ingredient, "carrot"))
        #expect(!unset.shows(.compound, "beta-carotene"))
        #expect(unset.entries(of: .ingredient).isEmpty)
        #expect(unset.sources.isEmpty)
    }

    @Test func theMacSeesEverything() {
        #expect(DexVisibility.everything.shows(.ingredient, "carrot"))
        #expect(DexVisibility.everything.isEverything)
    }

    @Test func aTraceDoesNotUnlockANutrient() {
        let v = visibility(["carrot"])
        #expect(v.shows(.compound, "vitamin-a"))
        #expect(!v.shows(.compound, "zinc"))
    }

    @Test func swipingMovesOnlyThroughWhatIsUnlockedInDexOrder() {
        let v = visibility(["watermelon", "carrot", "beet"])
        #expect(v.entries(of: .ingredient).map(\.slug) == ["beet", "carrot", "watermelon"])
    }

    @Test func swipingStaysWithinOneKindOfEntry() {
        let v = visibility(["carrot"])
        #expect(v.entries(of: .compound).allSatisfy { $0.kind == .compound })
        #expect(v.entries(of: .compound).contains { $0.slug == "vitamin-a" })
    }

    @Test func nothingUnlockedLeavesNothingToSwipeThrough() {
        #expect(visibility([]).entries(of: .ingredient).isEmpty)
    }

    @Test func aCardDropsAStatNamingAHiddenFood() throws {
        let v = visibility(["carrot"])
        let beta = try #require(Dex.bundled.cards.first { $0.slug == "beta-carotene" })
        #expect(v.stats(of: beta).joined().contains("Sweet potato") == false)
        #expect(!v.stats(of: beta).isEmpty)
        let everything = DexVisibility.everything.stats(of: beta).joined()
        #expect(everything.contains("Sweet potato"))
    }

    @Test func whichStatNamesAFoodComesFromTheDataNotTheSentence() throws {
        let json = #"{"kind":"compound","slug":"made-up","name":"Made up","number":"C999","type":null,"bestGrade":null,"stats":["In 3 foods","Richest wherever it grows"],"statFoods":[null,"sweet-potato"],"description":"","art":null,"sources":[]}"#
        let card = try JSONDecoder().decode(EntryCard.self, from: Data(json.utf8))
        #expect(visibility(["carrot"]).stats(of: card) == ["In 3 foods"])
        #expect(visibility(["sweet-potato"]).stats(of: card) == ["In 3 foods", "Richest wherever it grows"])
        #expect(DexVisibility.everything.stats(of: card).count == 2)
    }

    @Test func aRichestFoodIsNamedOnlyOnceYouHaveHadIt() throws {
        let carrot = try #require(Dex.bundled.ingredients["carrot"]?.compounds.first { $0.slug == "beta-carotene" })
        #expect(visibility(["carrot"]).richest(of: carrot) == nil)
        #expect(visibility(["carrot", "sweet-potato"]).richest(of: carrot)?.slug == "sweet-potato")
    }

    @Test func sourcesAreOnlyThoseBehindWhatIsUnlocked() {
        #expect(visibility([]).sources.isEmpty)
        let carrot = visibility(["carrot"]).sources.map(\.title).joined()
        #expect(carrot.contains("Carrots"))
        #expect(!carrot.contains("Kale"))
        #expect(DexVisibility.everything.sources.count == Dex.bundled.sources.count)
    }

    @Test func everythingCanBeUnlocked() {
        let v = visibility(Dex.bundled.ingredients.slugs)
        // The bundled test data holds 15 foods, so a compound none of them carry waits for the rest.
        let stuck = Dex.bundled.cards.filter { card in
            guard !v.shows(card.kind, card.slug) else { return false }
            guard card.kind == .compound, let compound = Dex.bundled.compounds[card.slug] else { return true }
            return !compound.foods.isEmpty || !compound.absent.unmeasured.isEmpty
        }
        #expect(Dex.bundled.cards.filter { !v.shows($0.kind, $0.slug) }.count == 30)
        #expect(stuck.map(\.slug) == [])
    }
}

@MainActor
struct WireFormatTests {
    @Test func anUploadIsAnArrayOfFoodsAndDatesTheServerAccepts() throws {
        let item = UploadItem(food: "carrot", encounteredAt: Date(timeIntervalSince1970: 1_800_000_000))
        let body = try JSONSerialization.jsonObject(with: JSONEncoder().encode(UploadBody(encounters: [item]))) as? [String: [[String: String]]]
        #expect(body?["encounters"]?.first?["food"] == "carrot")
        #expect(body?["encounters"]?.first?["encounteredAt"] == "2027-01-15T08:00:00.000Z")
    }

    @Test func aServerDateReadsBack() {
        #expect(UploadItem.dateFormat.date(from: "2026-11-02T12:00:00.000Z") != nil)
    }

    /// Runs against a real server when asked, with this Mac signed in: TEST_RUNNER_NUTRIDEX_LIVE_TEST=1 xcodebuild test
    @Test(.enabled(if: ProcessInfo.processInfo.environment["NUTRIDEX_LIVE_TEST"] == "1"))
    func theRealServerTakesAnUpload() async throws {
        let transport = APITransport.configured
        let response = try await transport.upload([UploadItem(food: "olive-oil", encounteredAt: .now)])
        #expect(response.encounters.contains { $0.food == "olive-oil" })
        #expect(try await transport.fetch().contains { $0.food == "olive-oil" })
    }
}

private extension DexSkin {
    static func named(_ id: String) -> DexSkin { Dex.bundled.skin(id: id)! }
    static var newAge: DexSkin { named("new-age") }
    static var yellowVersion: DexSkin { named("yellow-version") }
}

/// A tile holds a row of creatures, which must not push it over its neighbour in the grid.
@MainActor
struct BentoTileTests {
    @Test func aSmallTileFitsTheWidthItIsGivenHoweverManyCreaturesItHolds() throws {
        let kale = try #require(Dex.bundled.ingredients["kale"])
        let small = kale.tiles.filter { $0.size == "small" }
        #expect(small.contains { $0.compounds.count >= 3 })
        let narrow: CGFloat = 125
        for tile in small {
            let host = NSHostingController(rootView: NavigationStack { BentoTileView(tile: tile, compounds: tile.compounds) })
            let fitted = host.sizeThatFits(in: CGSize(width: narrow, height: 2000))
            #expect(fitted.width <= narrow, "\(tile.effect.name) takes \(fitted.width) of \(narrow)")
        }
    }
}

/// What each skin promises, from the table the web reads too.
struct SkinTableTests {
    @Test func theSkinsAreTheOnesOnOffer() {
        #expect(Dex.bundled.skins.map(\.name) == ["New age", "Iridescent", "Yellow version", "Nutrition label", "Field guide", "Seed packet", "Sticker book", "Deep sea", "Receipt", "Arcade"])
    }

    @Test func newAgeOpensWithTheNameAboveTheCreatureAndHasPlainLinks() {
        #expect(DexSkin.newAge.hero == .titleFirst)
        #expect(DexSkin.newAge.nav == .text)
        #expect(DexSkin.newAge.card == .flat)
        #expect(DexSkin.newAge.radius.card == 28)
    }

    @Test func iridescentIsTheOneWithTheFoil() {
        #expect(Dex.bundled.skins.filter { $0.stage == .foil }.map(\.id) == ["iridescent"])
        #expect(DexSkin.named("iridescent").backdrop == .pearl)
    }

    @Test func onlyTheYellowVersionIsTheHandheld() {
        #expect(Dex.bundled.skins.filter { $0.shell == .handheld }.map(\.id) == ["yellow-version"])
    }

    @Test func aPillHasNoCornerOfItsOwnAndASquareDoes() {
        #expect(DexSkin.newAge.radius.control == nil)
        #expect(DexSkin.named("nutrition-label").radius.control == 0)
    }

    @Test func aSkinDecidesHowHeavyItsEmphasisIs() {
        #expect(DexSkin.newAge.weight(for: .heavy) == .semibold)
        #expect(DexSkin.newAge.weight(for: .bold) == .semibold)
        #expect(DexSkin.named("nutrition-label").weight(for: .heavy) == .black)
        #expect(DexSkin.named("nutrition-label").weight(for: .regular) == .regular)
    }

    @Test func aDarkSkinAsksForDarkControls() {
        #expect(DexSkin.named("deep-sea").scheme == .dark)
        #expect(DexSkin.named("arcade").scheme == .dark)
        #expect(DexSkin.newAge.scheme == .light)
    }

    @Test func aHeadingReadsTheWayItsSkinWritesIt() {
        #expect(DexSkin.newAge.heading("What it does") == "What it does.")
        #expect(DexSkin.named("iridescent").heading("What it does") == "What it does")
        #expect(DexSkin.named("receipt").heading("What it does") == "WHAT IT DOES")
    }
}

/// The skin that follows someone between their devices.
@MainActor
struct SkinTests {
    /// Runs against a real server when asked, with this Mac signed in: TEST_RUNNER_NUTRIDEX_LIVE_TEST=1 xcodebuild test. Puts back what it finds.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["NUTRIDEX_LIVE_TEST"] == "1"))
    func theRealServerRemembersASkinForEveryDevice() async throws {
        let transport = APITransport.configured
        let before = try await transport.fetchSkin()
        try await transport.saveSkin("yellow-version")
        #expect(try await transport.fetchSkin() == "yellow-version")
        try await transport.saveSkin(before ?? "new-age")
    }

    private func game(_ transport: StubTransport, defaults: UserDefaults = UserDefaults(suiteName: "skins-\(UUID().uuidString)")!) -> DexGame {
        DexGame(store: EncounterStore(defaults: defaults), transport: transport, skins: SkinStore(defaults: defaults))
    }

    @Test func aNewDeviceStartsOnNewAge() {
        #expect(game(StubTransport()).skins.skin == .newAge)
    }

    @Test func aSkinThatIsNoLongerOfferedFallsBackToNewAge() {
        let defaults = UserDefaults(suiteName: "skins-\(UUID().uuidString)")!
        defaults.set("retired", forKey: "skin")
        #expect(game(StubTransport(), defaults: defaults).skins.skin == .newAge)
    }

    @Test func iridescentIsRememberedLikeAnyOther() async {
        let defaults = UserDefaults(suiteName: "skins-\(UUID().uuidString)")!
        await game(StubTransport(), defaults: defaults).choose(skin: .named("iridescent"))
        #expect(game(StubTransport(), defaults: defaults).skins.skin.name == "Iridescent")
    }

    @Test func choosingChangesTheLookAndTellsTheHomeDatabase() async {
        let transport = StubTransport()
        let dex = game(transport)
        await dex.choose(skin: .yellowVersion)
        #expect(dex.skins.skin == .yellowVersion)
        #expect(transport.savedSkins == ["yellow-version"])
    }

    @Test func syncingPicksUpWhatAnotherDeviceChose() async {
        let transport = StubTransport()
        transport.serverSkin = "yellow-version"
        let dex = game(transport)
        await dex.sync()
        #expect(dex.skins.skin == .yellowVersion)
    }

    @Test func nothingChosenAnywhereLeavesThisDeviceAlone() async {
        let dex = game(StubTransport())
        await dex.sync()
        #expect(dex.skins.skin == .newAge)
    }

    @Test func aSkinThisAppDoesNotHaveLeavesTheLookAlone() async {
        let transport = StubTransport()
        transport.serverSkin = "from-a-newer-app"
        let dex = game(transport)
        await dex.sync()
        #expect(dex.skins.skin == .newAge)
    }

    @Test func theSkinArrivesBeforeTheUnlockAnimationStarts() async {
        let transport = StubTransport()
        transport.serverFoods = ["carrot"]
        transport.serverSkin = "yellow-version"
        let dex = game(transport)
        await dex.sync()
        #expect(dex.skins.skin == .yellowVersion)
        #expect(dex.unlocking?.slug == "carrot")
    }

    @Test func notReachingTheSkinStillPlaysWhatArrived() async {
        let transport = StubTransport()
        transport.serverFoods = ["carrot"]
        transport.skinFailure = EncounterProblem("no skin today")
        let dex = game(transport)
        await dex.sync()
        #expect(dex.unlocking?.slug == "carrot")
        #expect(dex.skinProblem == "no skin today")
    }

    #if DEBUG
    @Test func aTestCopyCanNeverUploadToTheRealRecord() async {
        let defaults = UserDefaults(suiteName: "skins-\(UUID().uuidString)")!
        let dex = DexGame(store: EncounterStore(defaults: defaults), transport: TestCopyTransport(), skins: SkinStore(defaults: defaults))
        dex.store.encounter(food: "carrot")
        await dex.upload()
        #expect(dex.uploadError?.contains("test copy") == true)
        #expect(dex.store.pending.map(\.food) == ["carrot"])
    }
    #endif

    @Test func aChoiceSurvivesRelaunching() async {
        let defaults = UserDefaults(suiteName: "skins-\(UUID().uuidString)")!
        await game(StubTransport(), defaults: defaults).choose(skin: .yellowVersion)
        #expect(game(StubTransport(), defaults: defaults).skins.skin == .yellowVersion)
    }

    @Test func choosingOfflineStillChangesTheLookAndSaysItDidNotSync() async {
        let transport = StubTransport()
        transport.skinFailure = EncounterProblem("The home database did not answer")
        let dex = game(transport)
        await dex.choose(skin: .yellowVersion)
        #expect(dex.skins.skin == .yellowVersion)
        #expect(dex.skinProblem == "The home database did not answer")
    }

    @Test func aChoiceMadeOfflineWinsOverTheOldOneWhenBackOnline() async {
        let transport = StubTransport()
        transport.skinFailure = EncounterProblem("offline")
        let defaults = UserDefaults(suiteName: "skins-\(UUID().uuidString)")!
        await game(transport, defaults: defaults).choose(skin: .yellowVersion)
        transport.skinFailure = nil
        transport.serverSkin = "new-age"
        let relaunched = game(transport, defaults: defaults)
        await relaunched.sync()
        #expect(relaunched.skins.skin == .yellowVersion)
        #expect(transport.serverSkin == "yellow-version")
        #expect(relaunched.skinProblem == nil)
    }
}

/// Your foods and skin follow your account; a signed-out device keeps to itself.
@MainActor
struct AccountTests {
    private func signedOutGame() -> (DexGame, StubTransport) {
        let defaults = UserDefaults(suiteName: "nutridex-tests-\(UUID().uuidString)")!
        let transport = StubTransport()
        transport.session = nil
        transport.remember(nil)
        return (DexGame(store: EncounterStore(defaults: defaults), transport: transport, skins: SkinStore(defaults: defaults)), transport)
    }

    private let code = SignInProof.emailed(email: "fay@example.com", code: "123456")

    @Test func signingInSendsWhatWaitedAndPicksUpYourAccount() async throws {
        let (game, transport) = signedOutGame()
        transport.serverFoods = ["kale"]
        game.store.encounter(food: "carrot")

        try await game.signIn(code)

        #expect(game.isSignedIn)
        #expect(transport.uploads == [["carrot"]])
        #expect(game.store.pending.isEmpty)
        #expect(game.store.isRevealed(.ingredient, "kale"))
    }

    @Test func aSignedOutDeviceNeitherTriesTheServerNorWarns() async {
        let (game, transport) = signedOutGame()
        transport.failure = EncounterProblem("the server was asked")
        transport.skinFailure = EncounterProblem("the server was asked")

        await game.sync()

        #expect(game.syncProblem == nil)
        #expect(game.skinProblem == nil)
    }

    @Test func aSkinChosenSignedOutGoesUpWhenYouSignIn() async throws {
        let (game, transport) = signedOutGame()
        await game.choose(skin: Dex.bundled.skin(id: "yellow-version")!)
        #expect(game.skinProblem == nil)
        #expect(transport.savedSkins.isEmpty)

        try await game.signIn(code)

        #expect(transport.savedSkins == ["yellow-version"])
    }

    private let bob = Account(id: "bob", email: "bob@example.com")

    /// Signed in as Fay with kale on the account, and nothing waiting.
    private func faysGame() async throws -> (DexGame, StubTransport) {
        let (game, transport) = signedOutGame()
        transport.serverFoods = ["kale"]
        try await game.signIn(code)
        return (game, transport)
    }

    /// Bob's empty account is the next to answer.
    private func bobArrives(_ transport: StubTransport) {
        transport.proves = bob
        transport.failure = nil
        transport.skinFailure = nil
        transport.serverFoods = []
        transport.serverSkin = nil
        transport.uploads = []
    }

    @Test func signingOutSendsWhatWaitsThenForgetsEverything() async throws {
        let (game, transport) = try await faysGame()
        game.store.encounter(food: "carrot")

        #expect(await game.signOut() == 0)

        #expect(transport.uploads == [["carrot"]])
        #expect(!game.isSignedIn)
        #expect(game.store.records.isEmpty)
        #expect(game.store.pending.isEmpty)
        #expect(transport.account == nil)
    }

    @Test func theNextPersonGetsNeitherTheFoodsNorTheSkin() async throws {
        let (game, transport) = try await faysGame()
        transport.failure = EncounterProblem("offline")
        transport.skinFailure = EncounterProblem("offline")
        game.store.encounter(food: "carrot")
        await game.choose(skin: .yellowVersion)
        #expect(game.skins.unsent)
        #expect(await game.signOut(losingWhatWaits: true) == 0)

        bobArrives(transport)
        try await game.signIn(code)

        #expect(transport.uploads.isEmpty)
        #expect(transport.savedSkins.isEmpty)
        #expect(game.skins.skin != .yellowVersion)
        #expect(game.store.records.isEmpty)
        #expect(transport.account == bob)
    }

    @Test func signingOutOfflineSaysHowManyFoodsWouldBeLostAndChangesNothing() async throws {
        let (game, transport) = try await faysGame()
        transport.failure = EncounterProblem("offline")
        game.store.encounter(food: "carrot")
        game.store.encounter(food: "egg")

        #expect(await game.signOut() == 2)

        #expect(game.isSignedIn)
        #expect(game.store.pending.map(\.food) == ["carrot", "egg"])
        #expect(game.store.isRevealed(.ingredient, "kale"))
    }

    @Test func aSessionThatRunsOutKeepsYourDexAndSigningBackInCarriesOn() async throws {
        let (game, transport) = try await faysGame()
        transport.sessionRunsOut()
        await game.sync()

        #expect(!game.isSignedIn)
        #expect(game.lapsed?.email == "fay@example.com")
        #expect(game.store.isRevealed(.ingredient, "kale"))

        game.store.encounter(food: "carrot")
        transport.failure = nil
        try await game.signIn(code)

        #expect(game.lapsed == nil)
        #expect(game.leftBehind == nil)
        #expect(transport.uploads == [["carrot"]])
    }

    @Test func someoneElseSigningInAfterYoursRanOutSeesNothingOfYours() async throws {
        let (game, transport) = try await faysGame()
        transport.sessionRunsOut()
        await game.sync()

        bobArrives(transport)
        try await game.signIn(code)

        #expect(game.leftBehind == nil)
        #expect(!game.store.isRevealed(.ingredient, "kale"))
        #expect(transport.uploads.isEmpty)
        #expect(transport.account == bob)
    }

    @Test func anAnswerThatArrivesAfterSigningOutPutsNothingBack() async throws {
        let (game, transport) = try await faysGame()
        transport.hold(.fetch)
        let syncing = Task { await game.sync() }
        await transport.started()
        #expect(await game.signOut() == 0)
        transport.release()
        await syncing.value
        #expect(game.store.records.isEmpty)

        bobArrives(transport)
        try await game.signIn(code)
        #expect(transport.uploads.isEmpty)
        #expect(game.store.records.isEmpty)
    }

    @Test func anUploadAnsweredAfterSigningOutPutsNothingBack() async throws {
        let (game, transport) = try await faysGame()
        game.store.encounter(food: "carrot")
        transport.hold(.upload)
        let uploading = Task { await game.upload() }
        await transport.started()
        #expect(await game.signOut(losingWhatWaits: true) == 0)
        transport.release()
        await uploading.value
        #expect(game.store.records.isEmpty)
        #expect(game.unlocking == nil)
    }

    @Test func aFailureThatArrivesAfterSigningOutIsNotTheNextPersonsProblem() async throws {
        let (game, transport) = try await faysGame()
        game.store.encounter(food: "carrot")
        transport.failure = EncounterProblem("You were signed out. Sign in again.")
        transport.hold(.upload)
        let uploading = Task { await game.upload() }
        await transport.started()
        #expect(await game.signOut(losingWhatWaits: true) == 0)
        bobArrives(transport)
        try await game.signIn(code)
        transport.release()
        await uploading.value
        #expect(game.uploadError == nil)
        #expect(game.signedInEmail == "bob@example.com")
    }

    @Test func anAnswerThatArrivesAfterDeletingTheAccountPutsNothingBack() async throws {
        let (game, transport) = try await faysGame()
        transport.hold(.fetch)
        let syncing = Task { await game.sync() }
        await transport.started()
        try await game.deleteAccount()
        transport.release()
        await syncing.value
        #expect(game.store.records.isEmpty)
    }

    @Test func aDeleteAnsweredAfterSomeoneElseSignedInLeavesThemAlone() async throws {
        let (game, transport) = try await faysGame()
        transport.hold(.delete)
        let deleting = Task { try await game.deleteAccount() }
        await transport.started()
        #expect(await game.signOut() == 0)
        bobArrives(transport)
        try await game.signIn(code)
        game.store.encounter(food: "egg")
        transport.release()
        try await deleting.value
        #expect(game.signedInEmail == "bob@example.com")
        #expect(transport.account == bob)
        #expect(game.store.isRevealed(.ingredient, "egg"))
    }

    @Test func aFoodMarkedWhileSigningOutIsKept() async throws {
        let (game, transport) = try await faysGame()
        transport.hold(.signOut)
        let leaving = Task { await game.signOut() }
        await transport.started()
        game.store.encounter(food: "egg")
        transport.release()
        #expect(await leaving.value == 0)
        #expect(game.store.pending.map(\.food) == ["egg"])
        #expect(!game.store.isRevealed(.ingredient, "kale"))
    }

    @Test func aDeviceThatHasHadAnAccountNeverSendsThatPersonsUploadedFoodsToAnother() async throws {
        let (game, transport) = try await faysGame()
        transport.session = nil
        transport.remember(nil)
        #expect(game.store.isRevealed(.ingredient, "kale"))

        bobArrives(transport)
        try await game.signIn(code)
        #expect(transport.uploads.isEmpty)
        #expect(!game.store.isRevealed(.ingredient, "kale"))
    }

    @Test func signingOutForgetsWhatCouldNotBeReadToo() async throws {
        let defaults = UserDefaults(suiteName: "unreadable-\(UUID().uuidString)")!
        defaults.set(Data("not a list".utf8), forKey: "cookedCatches")
        defaults.set(Data("not a record".utf8), forKey: "encounterRecords")
        let game = DexGame(store: EncounterStore(defaults: defaults), transport: StubTransport(), skins: SkinStore(defaults: defaults))
        #expect(defaults.data(forKey: "cookedCatches.unreadable") != nil)
        #expect(await game.signOut() == 0)
        #expect(defaults.data(forKey: "cookedCatches.unreadable") == nil)
        #expect(defaults.data(forKey: "encounterRecords.unreadable") == nil)
    }

    @Test func someoneElseIsAskedBeforeYourWaitingFoodsAreLost() async throws {
        let (game, transport) = try await faysGame()
        transport.sessionRunsOut()
        game.store.encounter(food: "carrot")
        await game.sync()

        bobArrives(transport)
        try await game.signIn(code)

        #expect(game.leftBehind == DexGame.LeftBehind(email: "fay@example.com", foods: 1))
        #expect(transport.uploads.isEmpty)
        #expect(transport.account?.id == "fay")

        await game.backOut()
        #expect(!game.isSignedIn)
        #expect(game.store.pending.map(\.food) == ["carrot"])
        #expect(transport.account?.id == "fay")

        try await game.signIn(code)
        try await game.takeOver()
        #expect(game.signedInEmail == "bob@example.com")
        #expect(game.leftBehind == nil)
        #expect(game.store.records.isEmpty)
        #expect(transport.uploads.isEmpty)
        #expect(transport.account == bob)
    }

    @Test func aNewAccountOnTheSameEmailIsNotTheOneThatWasDeleted() async throws {
        let (game, transport) = try await faysGame()
        transport.sessionRunsOut()
        await game.sync()

        bobArrives(transport)
        transport.proves = Account(id: "fay-again", email: "fay@example.com")
        try await game.signIn(code)

        #expect(game.store.records.isEmpty)
        #expect(transport.account?.id == "fay-again")
    }

    @Test func theFirstSignInSendsEveryFoodEvenThoseUploadedBeforeAccounts() async throws {
        let (game, transport) = signedOutGame()
        game.store.merge(["beet", "kale"].map { ServerEncounter(food: $0, encounteredAt: "2026-11-02T12:00:00.000Z", uploadedAt: "2026-11-02T12:05:00.000Z") })
        for food in ["beet", "kale"] { game.store.celebrate(food: food) }
        game.store.encounter(food: "carrot")

        try await game.signIn(code)

        #expect(transport.uploads == [["beet", "carrot", "kale"]])
        #expect(game.store.pending.isEmpty)
        #expect(game.unlockProgress.total == 1)
    }

    @Test func aDeleteRefusedBecauseTheSessionRanOutReadsAsSignedOut() async throws {
        let (game, transport) = try await faysGame()
        transport.failure = EncounterProblem("You were signed out. Sign in again.")
        await #expect(throws: EncounterProblem.self) { try await game.deleteAccount() }
        #expect(!game.isSignedIn)
        #expect(game.store.isRevealed(.ingredient, "kale"))
    }

    @Test func aRecipeTheServerDoesNotHaveDoesNotHoldUpTheFoodsInIt() async throws {
        let (game, transport) = try await faysGame()
        let juice = try #require(Dex.bundled.recipes.first { $0.slug == "juice" })
        transport.missingRecipes = ["juice"]
        game.store.cook(juice)
        game.store.encounter(food: "egg")

        await game.upload()

        #expect(game.uploadError == nil)
        #expect(game.store.pending.isEmpty)
        #expect(transport.recipes.last?.allSatisfy { $0 == nil } == true)
        #expect(Set(transport.serverFoods).isSuperset(of: juice.cooked.map(\.food) + ["egg"]))

        game.store.encounter(food: "turmeric")
        await game.upload()
        #expect(transport.uploads.last == ["turmeric"])
    }

    @Test func aFoodTheServerDoesNotHaveWaitsWithoutHoldingUpTheRest() async throws {
        let (game, transport) = try await faysGame()
        transport.missingFoods = ["egg"]
        game.store.encounter(food: "carrot")
        game.store.encounter(food: "egg")

        await game.upload()

        #expect(transport.uploads == [["carrot"]])
        #expect(game.store.pending.map(\.food) == ["egg"])
        #expect(game.uploadError != nil)
    }

    @Test func deletingTheAccountSignsOutAndForgetsItsFoods() async throws {
        let (game, transport) = signedOutGame()
        transport.serverFoods = ["kale"]
        try await game.signIn(code)

        try await game.deleteAccount()

        #expect(!game.isSignedIn)
        #expect(!game.store.isRevealed(.ingredient, "kale"))
    }
}

/// After the phone's live UI test, on the same local server and sign-in stack:
/// TEST_RUNNER_NUTRIDEX_LIVE_EMAIL=<the phone's address> xcodebuild test -scheme NutriDexMac. Deletes the test account after.
@MainActor
struct LiveAccountTests {
    private func mailedCode(to email: String) async throws -> String {
        for _ in 0..<20 {
            let (found, _) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:54324/api/v1/search?query=to:\(email)")!)
            if let id = ((try JSONSerialization.jsonObject(with: found) as? [String: Any])?["messages"] as? [[String: Any]])?.first?["ID"] as? String {
                let (body, _) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:54324/api/v1/message/\(id)")!)
                if let text = (try JSONSerialization.jsonObject(with: body) as? [String: Any])?["Text"] as? String,
                   let code = text.range(of: #"\b\d{6}\b"#, options: .regularExpression) {
                    return String(text[code])
                }
            }
            try await Task.sleep(for: .milliseconds(500))
        }
        throw EncounterProblem("no code reached the mailbox for \(email)")
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["NUTRIDEX_LIVE_EMAIL"] != nil))
    func theMacSeesWhatThePhoneUploadedOnceItSignsIn() async throws {
        let email = try #require(ProcessInfo.processInfo.environment["NUTRIDEX_LIVE_EMAIL"])
        let transport = APITransport(baseURL: URL(string: "http://localhost:3200"), sessions: SessionStore(service: "NutriDexMacTests.live.\(UUID().uuidString)"))
        try await transport.requestCode(email: email)
        // A new code mail replaces the phone's as the newest in the mailbox.
        try await Task.sleep(for: .seconds(1))
        try transport.remember(try await transport.signIn(.emailed(email: email, code: try await mailedCode(to: email))))
        defer { try? transport.remember(nil) }

        #expect(try await transport.fetch().map(\.food).contains("beet"))

        try await transport.deleteAccount()
        #expect(transport.signedInEmail == nil)
    }
}
