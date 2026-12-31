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

        // Absent in older entries. Only the garment actually bought is observed.
        var group: String?
        var measures: [String: Double]?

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

    private struct Impression: Codable {
        let request, product, variant, suggestion: UUID
        var tapped: Bool
        func matches(_ row: Entry) -> Bool {
            request == row.request && product == row.product && variant == row.variant && suggestion == row.suggested
        }
    }

    struct Funnel {
        let shown, tapped, reported, followed, good: Int
    }

    private func eventsKey(_ owner: UUID) -> String { "FitMatch.size-impressions.v1." + owner.uuidString }

    private func events(_ owner: UUID) throws -> [Impression] {
        guard let data = defaults.data(forKey: eventsKey(owner)) else { return [] }
        guard let rows = try? JSONDecoder().decode([Impression].self, from: data) else { throw Failure.unreadable }
        return rows
    }

    // Only the live result records impressions. Re-rendering it doesn't add a new observation.
    func record(_ value: PersonalSizeSnapshot, owner: UUID, tapped: Bool = false) throws {
        guard value.ownerId == owner else { throw Failure.wrongAccount }
        try value.validate(owner: owner)
        guard let pick = value.selection, value.status.offersSize else { return }
        var rows = try events(owner)
        if let i = rows.firstIndex(where: { $0.request == value.requestId }) {
            guard rows[i].variant == value.variantId, rows[i].product == value.productId,
                  rows[i].suggestion == pick.id else { throw Failure.invalidChoice }
            guard tapped, !rows[i].tapped else { return }
            rows[i].tapped = true
        } else {
            rows.append(Impression(request: value.requestId, product: value.productId,
                                   variant: value.variantId, suggestion: pick.id, tapped: tapped))
        }
        let data = try JSONEncoder().encode(Array(rows.suffix(300)))
        defaults.set(data, forKey: eventsKey(owner))
        guard defaults.data(forKey: eventsKey(owner)) == data else { throw Failure.failedWrite }
    }

    func funnel(owner: UUID) throws -> Funnel {
        let all = try events(owner)
        let clicks = all.filter(\.tapped)
        let purchases = try sample(owner: owner).observations.filter { entry in clicks.contains { $0.matches(entry) } }
        let followed = purchases.filter(\.followsSuggestion)
        return Funnel(shown: all.count, tapped: clicks.count, reported: purchases.count,
                      followed: followed.count, good: followed.filter { $0.comfort == .good }.count)
    }

    func priorFit(for value: PersonalSizeSnapshot, owner: UUID) throws -> String? {
        guard value.ownerId == owner else { throw Failure.wrongAccount }
        guard let entry = try entries(owner).last(where: { $0.product == value.productId && $0.variant == value.variantId }),
              entry.request != value.requestId, let bought = value.sizes.first(where: { $0.id == entry.bought }) else { return nil }
        let fact = "이전에 이 상품 \(bought.label) 구매 후 ‘\(entry.comfort.title)’로 기록했어요."
        if entry.comfort != .good, value.selection?.id == bought.id {
            return fact + " 같은 사이즈라 구매 전 실측을 다시 확인해 주세요."
        }
        return fact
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
        var entry = Entry(request: snapshot.requestId, product: snapshot.productId, variant: snapshot.variantId,
                          suggested: suggestion.id, bought: bought, policy: snapshot.policy,
                          level: snapshot.status.rawValue, comfort: comfort, recordedAt: Date())
        if let actual = snapshot.results.first(where: { $0.id == bought }) {
            entry.group = snapshot.groupCode
            var observations = [String: Double]()
            for metric in actual.metrics {
                guard let fact = snapshot.used.first?.measurements.first(where: {
                    $0.sizeId == bought && $0.code == metric.code && $0.basis == metric.basis
                }), fact.mode == "CANONICAL" else { continue }
                observations[metric.code + "|" + metric.basis] = metric.target
            }
            entry.measures = observations
        }
        rows.append(entry)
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
        FitMatchRecentSizeGuide.clearStoredVerdicts(owner: owner, defaults: defaults)
        #if FITMATCH_QA
        FitMatchSizeAIConsent.clear(for: owner, defaults: defaults)
        #endif
        defaults.removeObject(forKey: key(owner))
        defaults.removeObject(forKey: eventsKey(owner))
    }

    /// Reopening the same product cannot inflate the sample. Keep the latest
    /// report for each exact variant; alternate purchases are not size hits.
    func sample(owner: UUID) throws -> Sample {
        var seen = Set<UUID>()
        return Sample(observations: try entries(owner).reversed().filter { seen.insert($0.variant).inserted })
    }
}

extension FitMatchPurchaseOutcome {
    struct Preference {
        let prefer: UUID?
        let avoid: UUID?
        let comfort: FitMatchWearComfort
        let exact: Bool
        let note: String
    }

    /// The most recent direct report wins for the exact item. A different
    /// product must agree on group, measurement semantics and dimensions.
    /// A bad fit is a veto on that measured combination, never a cm offset.
    func preference(for s: PersonalSizeSnapshot, owner: UUID, candidates: [FitMatchSizeAdvice.Pick]) throws -> Preference? {
        guard owner == s.ownerId else { throw Failure.wrongAccount }
        let recent = try sample(owner: owner).observations.filter { $0.request != s.requestId }
        if let exact = recent.first(where: { $0.product == s.productId && $0.variant == s.variantId }),
           let choice = candidates.first(where: { $0.id == exact.bought }) {
            return Preference(prefer: exact.comfort == .good ? choice.id : nil,
                              avoid: exact.comfort == .good ? nil : choice.id,
                              comfort: exact.comfort, exact: true,
                              note: "전에 이 상품 \(choice.size.label) 사이즈를 사고 ‘\(exact.comfort.title)’로 기록했어요.")
        }
        for entry in recent where entry.group == s.groupCode && entry.product != s.productId {
            guard let history = entry.measures else { continue }
            let similar = candidates.filter { candidate in
                let shared = candidate.axes.filter { history[$0.code + "|" + $0.basis] != nil }
                guard shared.count >= 2, shared.contains(where: {
                    ["waist_width","waist_circumference","chest_width","chest_circumference"].contains($0.code)
                }), shared.contains(where: { $0.code.contains("length") || $0.code == "outseam" }) else { return false }
                return shared.allSatisfy { axis in
                    guard let value = history[axis.code + "|" + axis.basis] else { return false }
                    return abs(value - axis.target) < axis.step / 2
                }
            }
            guard similar.count == 1, let choice = similar.first else { continue }
            return Preference(prefer: entry.comfort == .good ? choice.id : nil,
                              avoid: entry.comfort == .good ? nil : choice.id,
                              comfort: entry.comfort, exact: false,
                              note: "전에 ‘\(entry.comfort.title)’로 기록한 옷과 \(choice.size.label) 사이즈의 실측이 비슷해요.")
        }
        return nil
    }
}
