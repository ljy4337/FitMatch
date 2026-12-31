import Foundation
import Combine

/// Read-only summaries for the current sign-in. Never persist personal
/// measurements with catalog cards or use a summary to authorize a comparison.
@MainActor
final class FitMatchRecentSizeGuide: ObservableObject {
    // There is no actor-bound teardown. The default back-deployed main
    // actor destructor aborts on Intel simulators when this cache is released.
    nonisolated deinit {}

    static let shared = FitMatchRecentSizeGuide()

    private struct Revision: Equatable {
        let id: UUID
        let edited: Date
        let size: String
        let comfort, fit, group: String?

        init(_ item: UserFit) {
            id = item.id
            edited = item.updatedAt
            size = item.sizeName
            comfort = item.wearComfortCode
            fit = item.wearFitCode
            group = item.comparisonGroupCode
        }
    }
    struct Note {
        let summary: String
        let heading: String
        let explanation: String
    }
    // A validated measurement-only comparison is not a saved recommendation.
    // Keep the original evidence in memory, never a transient fit answer or a new selection.
    @Published private var comparisons: [PersonalSizeSnapshot] = []
    @Published private var verdictRevision = 0
    private var sessionVerdicts: [UUID: (entry: FitMatchAIVerdictHistory.Entry, facts: FitMatchAIVerdictHistory.Facts)] = [:]
    private let verdictHistory = FitMatchAIVerdictHistory()

    func recordVerdict(_ guide: FitMatchSizeGuide, owner: UUID) {
        let snapshot = guide.snapshot
        guard guide.isAI, snapshot.ownerId == owner,
              (try? snapshot.validate(owner: owner)) != nil else { return }
        let entry = FitMatchAIVerdictHistory.Entry(
            snapshot: snapshot, sizeID: guide.choice.id, focus: guide.choice.focus, hold: guide.hold, tryOn: guide.tryOn
        )
        if snapshot.status.offersSize {
            guard let facts = entry.savedFacts(in: snapshot, owner: owner),
                  facts.matches(guide.axes(guide.choice)) else { return }
            do {
                try verdictHistory.save(entry, in: snapshot, owner: owner)
            } catch {
                return
            }
        } else {
            guard let facts = entry.facts(in: snapshot, owner: owner, axes: guide.axes(guide.choice)) else { return }
            recordSessionResult(snapshot, owner: owner)
            guard comparisons.contains(where: { $0.id == snapshot.id && $0.ownerId == owner }) else { return }
            sessionVerdicts[entry.request] = (entry, facts)
        }
        verdictRevision &+= 1
    }

    func verdict(for snapshot: PersonalSizeSnapshot, owner: UUID) -> FitMatchAIVerdictHistory.Lookup {
        guard snapshot.ownerId == owner else { return .unavailable }
        if let recent = sessionVerdicts[snapshot.requestId] {
            guard recent.entry.matches(snapshot, owner: owner) else { return .unavailable }
            return .available(recent.facts)
        }
        guard snapshot.status.offersSize else { return .absent }
        return verdictHistory.lookup(in: snapshot, owner: owner)
    }

    func removeVerdict(owner: UUID, requestID: UUID) {
        if sessionVerdicts[requestID]?.entry.owner == owner { sessionVerdicts[requestID] = nil }
        try? verdictHistory.remove(owner: owner, requestID: requestID)
        verdictRevision &+= 1
    }

    static func clearStoredVerdicts(owner: UUID, defaults: UserDefaults = .standard) {
        FitMatchAIVerdictHistory(defaults: defaults).clear(owner: owner)
    }

    func sessionResults(owner: UUID) -> [PersonalSizeSnapshot] {
        comparisons.filter { $0.ownerId == owner }
    }

    func recordSessionResult(_ result: PersonalSizeSnapshot, owner: UUID) {
        guard result.ownerId == owner, !result.status.offersSize,
              !comparisons.contains(where: { $0.requestId == result.requestId }) else { return }
        comparisons = [result] + sessionResults(owner: owner).prefix(39)
        let retained = Set(comparisons.map(\.id))
        sessionVerdicts = sessionVerdicts.filter { retained.contains($0.key) }
    }

    func removeSessionResult(owner: UUID, requestID: UUID) {
        comparisons.removeAll { $0.ownerId == owner && $0.requestId == requestID }
        if sessionVerdicts[requestID]?.entry.owner == owner { sessionVerdicts[requestID] = nil }
    }

    private var ownerID: UUID?
    private var revision: [Revision] = []
    @Published private var notes: [URL: Note] = [:]

    private func revisions(_ items: [UserFit]) -> [Revision] {
        items.filter(\.isActiveClosetItem).map(Revision.init).sorted { $0.id < $1.id }
    }

    func clear() {
        if !comparisons.isEmpty { comparisons = [] }
        if !sessionVerdicts.isEmpty {
            sessionVerdicts.removeAll()
            verdictRevision &+= 1
        }
        clearNotes()
    }

    private func clearNotes() {
        ownerID = nil
        revision = []
        if !notes.isEmpty { notes = [:] }
    }

    func note(for item: FitMatchDiscovery.Item, owner: UUID?, closet: [UserFit]) -> Note? {
        guard item.stock != .soldOut, item.stock != .stopped,
              let owner, owner == ownerID, let url = item.shop.retainedProductURL(item.url),
              let note = notes[url], revision == revisions(closet) else { return nil }
        return note
    }

    func update(for url: URL, owner: UUID, closet: [UserFit], guide: FitMatchSizeGuide?,
                kind: String, singleVariant: Bool, variantKey: String?, stock: FitMatchDiscovery.Stock) {
        guard let shop = FitMatchDiscovery.Shop.retailer(for: url),
              let key = shop.retainedProductURL(url) else { return }
        let current = revisions(closet)
        if ownerID != owner || current != revision {
            clearNotes()
            ownerID = owner
            revision = current
        }
        // A generic family link cannot identify a color in a multi-variant response.
        let options = URLComponents(url: key, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let selectors = options.filter { ["colorDisplayCode", "v1", "item_code"].contains($0.name) }
        let exact = selectors.count == 1 && selectors.first?.value != nil && selectors.first?.value == variantKey
        guard let guide, guide.snapshot.ownerId == owner, let summary = guide.summary,
              guide.snapshot.selectedSizeId == guide.choice.id, !guide.usedFeedback,
              stock != .soldOut, stock != .stopped, selectors.isEmpty ? singleVariant : exact else {
            notes[key] = nil
            return
        }
        if notes.count >= 40, notes[key] == nil { notes.removeAll() }
        notes[key] = Note(summary: summary, heading: guide.heading(for: guide.choice, stock: stock),
                          explanation: guide.insight(for: guide.choice, kind: kind))
    }
}


/// Device-local display decision that attaches to an unchanged server receipt.
/// Store identifiers and the model's bounded selection, never body or garment data.
@MainActor
struct FitMatchAIVerdictHistory {
    struct Entry: Codable, Equatable {
        let owner, request, product, variant, sizeID: UUID
        let focus: String?
        let hold: Bool
        let tryOn: Bool?

        init(snapshot: PersonalSizeSnapshot, sizeID: UUID, focus: String?, hold: Bool, tryOn: Bool? = nil) {
            owner = snapshot.ownerId
            request = snapshot.requestId
            product = snapshot.productId
            variant = snapshot.variantId
            self.sizeID = sizeID
            self.focus = focus
            self.hold = hold
            self.tryOn = hold && tryOn == true ? true : nil
        }

        func matches(_ snapshot: PersonalSizeSnapshot, owner reader: UUID) -> Bool {
            owner == reader && owner == snapshot.ownerId && request == snapshot.requestId &&
                product == snapshot.productId && variant == snapshot.variantId
        }

        func facts(in snapshot: PersonalSizeSnapshot, owner: UUID, axes: [FitMatchSizeAdvice.Axis]) -> Facts? {
            guard matches(snapshot, owner: owner), !axes.isEmpty,
                  snapshot.sizes.filter({ $0.id == sizeID }).count == 1,
                  let size = snapshot.sizes.first(where: { $0.id == sizeID }),
                  focus == nil || axes.contains(where: { $0.code == focus }) else { return nil }
            let ordered = axes.filter { $0.code == focus } + axes.filter { $0.code != focus }
            return Facts(sizeLabel: size.label, axes: ordered, hold: hold, tryOn: tryOn == true)
        }

        func savedFacts(in snapshot: PersonalSizeSnapshot, owner: UUID) -> Facts? {
            guard matches(snapshot, owner: owner), snapshot.status.offersSize,
                  snapshot.results.filter({ $0.id == sizeID }).count == 1,
                  let row = snapshot.results.first(where: { $0.id == sizeID }),
                  snapshot.sizes.contains(where: { $0.id == row.id && $0.label == row.label })
            else { return nil }
            let codes = Set(row.metrics.map(\.code))
            let table = FitMatchSizeAdvice.tableFor(snapshot, items: snapshot.used, codes: codes)
            guard let chosen = table.first(where: { $0.id == sizeID }),
                  chosen.axes.count == row.metrics.count,
                  chosen.axes.allSatisfy({ axis in
                      row.metrics.contains {
                          $0.code == axis.code && $0.basis == axis.basis && $0.weight == axis.weight &&
                              $0.target == axis.target && abs($0.center - axis.owned) < 0.000001
                      }
                  }) else { return nil }
            return facts(in: snapshot, owner: owner, axes: chosen.axes)
        }
    }

    struct Facts {
        let sizeLabel: String
        let axes: [FitMatchSizeAdvice.Axis]
        let hold: Bool

        let tryOn: Bool

        var title: String {
            if tryOn { return "AI 시착 후보 · \(sizeLabel)" }
            return hold ? "AI 판단 · 구매 보류" : "AI 추천 · \(sizeLabel)"
        }

        func matches(_ other: [FitMatchSizeAdvice.Axis]) -> Bool {
            other.count == axes.count && axes.allSatisfy { axis in
                other.contains {
                    $0.code == axis.code && $0.basis == axis.basis && $0.weight == axis.weight &&
                        $0.target == axis.target && $0.owned == axis.owned
                }
            }
        }
    }

    enum Lookup {
        case absent
        case unavailable
        case available(Facts)
    }

    private enum Failure: Error { case invalidVerdict, failedWrite }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func lookup(in snapshot: PersonalSizeSnapshot, owner: UUID) -> Lookup {
        guard snapshot.ownerId == owner else { return .unavailable }
        do {
            let matches = try entries(owner).filter { $0.request == snapshot.requestId }
            guard !matches.isEmpty else { return .absent }
            guard matches.count == 1, let entry = matches.first,
                  let facts = entry.savedFacts(in: snapshot, owner: owner) else { return .unavailable }
            return .available(facts)
        } catch {
            return .unavailable
        }
    }

    func save(_ entry: Entry, in snapshot: PersonalSizeSnapshot, owner: UUID) throws {
        try snapshot.validate(owner: owner)
        guard entry.savedFacts(in: snapshot, owner: owner) != nil else { throw Failure.invalidVerdict }
        let current = try entries(owner)
        let existing = current.filter { $0.request == entry.request }
        if !existing.isEmpty {
            // An immutable receipt can be reopened, but the model does not
            // get to replace the verdict already shown for the same request.
            guard existing == [entry] else { throw Failure.invalidVerdict }
            return
        }
        try write(current + [entry], owner: owner)
    }

    func remove(owner: UUID, requestID: UUID) throws {
        let current = try entries(owner)
        let remaining = current.filter { $0.request != requestID || $0.owner != owner }
        guard remaining.count != current.count else { return }
        try write(remaining, owner: owner)
    }

    func clear(owner: UUID) {
        defaults.removeObject(forKey: key(owner))
    }

    private func key(_ owner: UUID) -> String { "FitMatch.ai-size-verdicts.v1." + owner.uuidString }

    private func entries(_ owner: UUID) throws -> [Entry] {
        let key = key(owner)
        guard defaults.object(forKey: key) != nil else { return [] }
        guard let data = defaults.data(forKey: key) else { throw Failure.invalidVerdict }
        return try JSONDecoder().decode([Entry].self, from: data)
    }

    private func write(_ rows: [Entry], owner: UUID) throws {
        let data = try JSONEncoder().encode(rows)
        defaults.set(data, forKey: key(owner))
        guard defaults.data(forKey: key(owner)) == data else { throw Failure.failedWrite }
    }
}
