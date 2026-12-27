import Foundation

/// A voluntary observation, separate from the immutable server result. Never
/// interpret a store link, registration, or an unrated garment as a purchase.
@MainActor
struct FitMatchPurchaseOutcome {
    struct Entry: Codable, Equatable {
        let request: UUID
        let product: UUID
        let variant: UUID
        let suggested: UUID
        let bought: UUID
        let policy: String
        let level: String
        let comfort: FitMatchWearComfort
        let recordedAt: Date

        var followsSuggestion: Bool { suggested == bought }
    }

    struct Sample {
        let observations: [Entry]
        var followed: [Entry] { observations.filter(\.followsSuggestion) }
        var different: Int { observations.count - followed.count }
        func count(_ comfort: FitMatchWearComfort) -> Int {
            followed.filter { $0.comfort == comfort }.count
        }
    }

    enum Failure: Error { case wrongAccount, invalidChoice, unreadable, failedWrite }
    private let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }
    private func key(_ owner: UUID) -> String { "FitMatch.purchase-outcomes.v1." + owner.uuidString }

    private func entries(_ owner: UUID) throws -> [Entry] {
        guard let data = defaults.data(forKey: key(owner)) else { return [] }
        guard let rows = try? JSONDecoder().decode([Entry].self, from: data) else { throw Failure.unreadable }
        return rows
    }

    func entry(for snapshot: PersonalSizeSnapshot, owner: UUID) throws -> Entry? {
        guard snapshot.ownerId == owner else { throw Failure.wrongAccount }
        return try entries(owner).first {
            $0.request == snapshot.requestId && $0.variant == snapshot.variantId &&
            $0.product == snapshot.productId && $0.suggested == snapshot.selectedSizeId &&
            $0.policy == snapshot.policy && snapshot.sizes.map(\.id).contains($0.bought)
        }
    }

    func save(_ snapshot: PersonalSizeSnapshot, owner: UUID, bought: UUID, comfort: FitMatchWearComfort) throws {
        guard snapshot.ownerId == owner else { throw Failure.wrongAccount }
        try snapshot.validate(owner: owner)
        guard let suggestion = snapshot.selection, snapshot.status.offersSize,
              snapshot.sizes.filter({ $0.id == bought }).count == 1 else { throw Failure.invalidChoice }
        var rows = try entries(owner).filter { $0.request != snapshot.requestId }
        rows.append(Entry(request: snapshot.requestId, product: snapshot.productId, variant: snapshot.variantId,
                          suggested: suggestion.id, bought: bought, policy: snapshot.policy,
                          level: snapshot.status.rawValue, comfort: comfort, recordedAt: Date()))
        try write(rows, owner: owner)
    }

    func remove(_ snapshot: PersonalSizeSnapshot, owner: UUID) throws {
        guard snapshot.ownerId == owner else { throw Failure.wrongAccount }
        try write(entries(owner).filter { $0.request != snapshot.requestId }, owner: owner)
    }

    private func write(_ rows: [Entry], owner: UUID) throws {
        let data = try JSONEncoder().encode(rows)
        defaults.set(data, forKey: key(owner))
        guard defaults.data(forKey: key(owner)) == data else { throw Failure.failedWrite }
    }

    func clear(owner: UUID?) {
        guard let owner else { return }
        defaults.removeObject(forKey: key(owner))
    }

    /// Reopening the same product cannot inflate the sample. Keep the latest
    /// report for each exact variant; alternate purchases are not size hits.
    func sample(owner: UUID) throws -> Sample {
        var seen = Set<UUID>()
        return Sample(observations: try entries(owner).reversed().filter { seen.insert($0.variant).inserted })
    }
}
