import Foundation
import Observation
import os

/// What this device knows about one food someone has had.
struct EncounterRecord: Codable, Equatable {
    var encounteredAt: Date
    /// Nil until it has been uploaded.
    var uploadedAt: Date?
    /// True once its unlock animation has finished here.
    var celebrated = false
}

/// This device's working copy of which foods someone has had. The server holds the record; this lets
/// the game work offline and lets new encounters wait for an upload. Only foods are recorded: what a food
/// unlocks comes from the snapshot, so it cannot drift from what the Dex says.
@Observable
final class EncounterStore {
    private static let key = "encounterRecords"
    private static let cookedKey = "cookedCatches"
    private static let joinedKey = "hasHadAccount"

    private let defaults: UserDefaults
    private(set) var records: [String: EncounterRecord]
    /// Foods had in a recipe that have not been uploaded yet. The server keeps every catch; this device keeps only what is waiting.
    private(set) var cooked: [UploadItem]

    /// - Parameter defaults: where this device keeps its copy
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        cooked = Self.read([UploadItem].self, Self.cookedKey, from: defaults) ?? []
        records = Self.read([String: EncounterRecord].self, Self.key, from: defaults) ?? [:]
    }

    private static func unreadable(_ key: String) -> String { "\(key).unreadable" }

    private static func read<Kept: Decodable>(_ type: Kept.Type, _ key: String, from defaults: UserDefaults) -> Kept? {
        guard let saved = defaults.data(forKey: key) else { return nil }
        do {
            return try JSONDecoder().decode(type, from: saved)
        } catch {
            // The next save replaces what is under the key, so the unreadable copy is moved where it survives.
            defaults.set(saved, forKey: unreadable(key))
            Logger(subsystem: "NutriDex", category: "encounters").error("what this device kept as \(key) could not be read and was kept aside: \(error)")
            return nil
        }
    }

    private func save() {
        // Plain strings and dates, so encoding them cannot fail in practice; if it ever did the game must not pretend it saved.
        guard let data = try? JSONEncoder().encode(records), let waiting = try? JSONEncoder().encode(cooked) else { fatalError("could not encode encounters") }
        defaults.set(data, forKey: Self.key)
        defaults.set(waiting, forKey: Self.cookedKey)
    }

    /// Says a recipe was cooked: every food in it is had, in that recipe. A food new to this device unlocks here
    /// straight away, and each catch waits to be uploaded.
    func cook(_ recipe: Recipe, on date: Date = .now) {
        for item in recipe.cooked {
            if records[item.food] == nil { records[item.food] = EncounterRecord(encounteredAt: date) }
            cooked.append(UploadItem(food: item.food, encounteredAt: date, form: item.form, recipe: recipe.slug))
        }
        save()
    }

    /// Forgets the cooked catches an upload carried, now that the server holds them.
    func sent(_ items: [UploadItem]) {
        cooked.removeAll { items.contains($0) }
        save()
    }

    /// Marks a food as had. It unlocks here straight away and waits to be uploaded.
    func encounter(food slug: String, on date: Date = .now) {
        guard records[slug] == nil else { return }
        records[slug] = EncounterRecord(encounteredAt: date)
        save()
    }

    func date(of food: String) -> Date? {
        records[food]?.encounteredAt
    }

    /// What is waiting to be uploaded, in a stable order.
    var pending: [UploadItem] {
        let firsts = records.filter { $0.value.uploadedAt == nil }
            .map { UploadItem(food: $0.key, encounteredAt: $0.value.encounteredAt) }
            // A food first had by cooking goes up once, as the catch that names its recipe.
            .filter { first in !cooked.contains { $0.food == first.food && $0.encounteredAt == first.encounteredAt } }
            .sorted { $0.food < $1.food }
        return firsts + cooked
    }

    /// Takes in what the server holds: marks ours as uploaded and adds what came from another device.
    func merge(_ encounters: [ServerEncounter], at now: Date = .now) {
        for row in encounters {
            let when = UploadItem.dateFormat.date(from: row.encounteredAt) ?? now
            var record = records[row.food] ?? EncounterRecord(encounteredAt: when)
            record.uploadedAt = UploadItem.dateFormat.date(from: row.uploadedAt) ?? now
            records[row.food] = record
        }
        save()
    }

    /// Uploaded foods whose unlock animation has not finished here, in dex order.
    var awaitingUnlock: [EntryCard] {
        Dex.bundled.cards.filter { $0.kind == .ingredient && records[$0.slug]?.uploadedAt != nil && records[$0.slug]?.celebrated == false }
    }

    /// Forgets every food, so the next person here starts with none of them.
    func forgetEverything() {
        records = [:]
        cooked = []
        for key in [Self.key, Self.cookedKey] { defaults.removeObject(forKey: Self.unreadable(key)) }
        save()
    }

    /// Readies the foods here for an account this device did not hold until now. On a device that has never had one,
    /// foods marked uploaded went to no one's record, so they all go up. After that, they were an earlier person's.
    func joinAccount() {
        if defaults.bool(forKey: Self.joinedKey) {
            records = records.filter { $0.value.uploadedAt == nil }
        } else {
            for food in records.keys { records[food]?.uploadedAt = nil }
            defaults.set(true, forKey: Self.joinedKey)
        }
        save()
    }

    func celebrate(food: String) {
        records[food]?.celebrated = true
        save()
    }

    func isRevealed(_ kind: EntryKind, _ slug: String) -> Bool {
        switch kind {
        case .ingredient: records[slug] != nil
        case .compound: records.keys.contains { Dex.bundled.reveals[$0]?.compounds.contains(slug) == true }
        case .effect: records.keys.contains { Dex.bundled.reveals[$0]?.effects.contains(slug) == true }
        }
    }

    func isRevealed(_ card: EntryCard) -> Bool {
        isRevealed(card.kind, card.slug)
    }

    /// - Returns: how much of a kind is revealed, out of all of it
    func progress(of kind: EntryKind) -> (seen: Int, total: Int) {
        let cards = Dex.bundled.cards.filter { $0.kind == kind }
        return (cards.filter(isRevealed).count, cards.count)
    }

    /// How much of the whole collection is unlocked.
    var totalProgress: (seen: Int, total: Int) {
        (Dex.bundled.cards.filter(isRevealed).count, Dex.bundled.cards.count)
    }
}

/// Which entries a list shows, by whether they have been encountered.
enum EncounterFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case encountered = "Encountered"
    case notYet = "Not yet"

    var id: String { rawValue }

    func apply(_ cards: [EntryCard], store: EncounterStore) -> [EntryCard] {
        switch self {
        case .all: cards
        case .encountered: cards.filter(store.isRevealed)
        case .notYet: cards.filter { !store.isRevealed($0) }
        }
    }
}
