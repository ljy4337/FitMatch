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
    @Published private var verdictRevision = 0
    private let verdictHistory = FitMatchAIVerdictHistory()

    // Only previously persisted legacy verdicts are replayed here. New
    // comparisons read a server-confirmed FitMatchFitDecisionResult instead.
    func verdict(for snapshot: PersonalSizeSnapshot, owner: UUID) -> FitMatchAIVerdictHistory.Lookup {
        guard snapshot.ownerId == owner else { return .unavailable }
        return verdictHistory.lookup(in: snapshot, owner: owner)
    }

    func removeVerdict(owner: UUID, requestID: UUID) {
        try? verdictHistory.remove(owner: owner, requestID: requestID)
        verdictRevision &+= 1
    }

    static func clearStoredVerdicts(owner: UUID, defaults: UserDefaults = .standard) {
        FitMatchAIVerdictHistory(defaults: defaults).clear(owner: owner)
    }

    private var ownerID: UUID?
    private var revision: [Revision] = []
    @Published private var notes: [URL: Note] = [:]

    private func revisions(_ items: [UserFit]) -> [Revision] {
        items.filter(\.isActiveClosetItem).map(Revision.init).sorted { $0.id < $1.id }
    }

    func clear() { clearNotes() }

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

    func update(for url: URL, owner: UUID, closet: [UserFit], result: FitMatchFitDecisionResult,
                singleVariant: Bool, variantKey: String?) {
        guard result.ownerId == owner, result.sourceVariantKey == nil || result.sourceVariantKey == variantKey,
              let key = FitMatchFitDecisionResult.replayURL(url, variantKey: result.sourceVariantKey) else { return }
        let current = revisions(closet)
        if ownerID != owner || current != revision {
            clearNotes()
            ownerID = owner
            revision = current
        }
        let selectors = (URLComponents(url: key, resolvingAgainstBaseURL: false)?.queryItems ?? [])
            .filter { ["colorDisplayCode", "v1", "item_code"].contains($0.name) }
        let exact = selectors.count == 1 && selectors.first?.value != nil && selectors.first?.value == variantKey
        guard selectors.isEmpty ? singleVariant : exact else { return }
        guard result.origin == .ai else {
            notes[key] = nil
            return
        }
        let content = FitMatchFitDecisionPresentation(result)
        let explanation = content.reasons.first.map { content.sentence($0) }
            ?? content.uncertainties.first ?? content.missingEvidence.joined(separator: ", ")
        if notes.count >= 40, notes[key] == nil { notes.removeAll() }
        notes[key] = Note(summary: content.summary, heading: content.title, explanation: explanation)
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
            // Do not run today's candidate table, comparison policy or size
            // spacing over a receipt. The stored row has its original axes.
            let axes = row.metrics.map {
                FitMatchSizeAdvice.Axis(code: $0.code, basis: $0.basis, weight: $0.weight,
                                        step: $0.step, owned: $0.center, target: $0.target)
            }
            return facts(in: snapshot, owner: owner, axes: axes)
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
