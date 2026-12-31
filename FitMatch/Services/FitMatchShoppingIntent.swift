import Foundation

enum ShoppingPolicy {
    static let version = "qa-2026-12-26-v2"
    static let day: TimeInterval = 86400
    static let recentWindow = 14 * day
    static let duration = 7 * day
    static let typeBonus = 0.10, groupBonus = 0.04, experimentBonus = 0.03
    static let types: [ClothingCategory: [String]] = [
        .top: ["shirt","short_tee","long_tee","tee","hoodie","sweatshirt","cardigan","knit","tank","sport"],
        .bottom: ["denim","slacks","cargo","chino","jogger","training","shorts","pants","leggings","skirt"],
        .outer: ["down","ma1","coat","blouson","blazer","jacket","windbreaker","denim_jacket","fleece"]
    ]
}

struct ShoppingTarget: Codable, Hashable {
    let category: ClothingCategory
    let type: String?
    var valid: Bool {
        guard let types = ShoppingPolicy.types[category] else { return false }
        return type.map(types.contains) ?? true
    }
    var title: String { type.flatMap { FitMatchDiscovery.ShoppingTraits.typeLabels[$0] } ?? category.rawValue }
    var objectName: String {
        guard let n = title.unicodeScalars.last?.value, (0xAC00...0xD7A3).contains(n) else { return title + "을" }
        return title + ((n - 0xAC00) % 28 == 0 ? "를" : "을")
    }
    var bonus: Double { type == nil ? ShoppingPolicy.groupBonus : ShoppingPolicy.typeBonus }
    func hasMatch(in feed: FitMatchDiscovery.Feed) -> Bool {
        (feed.recent + feed.taste).contains { matches(.from($0.item)) }
    }
    func matches(_ traits: FitMatchDiscovery.ShoppingTraits) -> Bool {
        valid && category == traits.category && (type == nil || type == traits.garmentType)
    }
}

struct ShoppingFeedback: Codable, Equatable {
    enum Action: String, Codable { case confirm, choose }
    let target: ShoppingTarget
    let action: Action
    let createdAt: Date
    var expiresAt: Date { createdAt.addingTimeInterval(ShoppingPolicy.duration) }
    func active(_ now: Date) -> Bool { target.valid && createdAt <= now && now < expiresAt }
}

struct ShoppingInsight {
    typealias Signal = FitMatchDiscovery.ShoppingSignal
    let profile: FitMatchTasteProfile
    let inputRevision: UUID
    let feedback: ShoppingFeedback?
    let categories: [ClothingCategory: Int]
    let views: Int
    let visits: Int
    let recent: ShoppingTarget?
    let question: ShoppingTarget?
    let evidenceIDs: [Signal.Source: Set<String>]
    let longTypes: [String:Int]
    let recentTypes: [String:Int]
    let profileVersion = ShoppingPolicy.version

    init(profile: FitMatchTasteProfile, revision: UUID, signals: [Signal], feedback: ShoppingFeedback?, now: Date) {
        self.profile = profile
        inputRevision = revision
        self.feedback = feedback?.active(now) == true ? feedback : nil
        let owned = signals.filter { $0.source == .owned }
        categories = Dictionary(grouping: owned, by: \.traits.category).mapValues(\.count)
        longTypes = Dictionary(grouping: owned.compactMap(\.traits.garmentType), by: { $0 }).mapValues(\.count)
        evidenceIDs = Dictionary(grouping: signals, by: \.source).mapValues { Set($0.compactMap(\.familyID)) }
        let active = signals.filter { signal in
            guard [.view, .comparison, .favorite].contains(signal.source), signal.familyID != nil,
                  (0...ShoppingPolicy.recentWindow).contains(now.timeIntervalSince(signal.at)) else { return false }
            return signal.weight(now: now) != nil
        }
        let read = active.filter { $0.source == .view }
        views = Set(read.compactMap(\.familyID)).count
        visits = read.reduce(0) { $0 + min(max($1.repeats,1),4) }
        let byType = Dictionary(grouping: active.filter { $0.traits.typeName != nil }) {
            ShoppingTarget(category: $0.traits.category, type: $0.traits.garmentType)
        }.filter { $0.key.valid }
        recentTypes = Dictionary(byType.map { ($0.key.type ?? "", Set($0.value.compactMap(\.familyID)).count) }, uniquingKeysWith: max)
        let sorted = byType.keys.sorted { lhs,rhs in
            @MainActor func measure(_ t: ShoppingTarget) -> (Int, Date, String) {
                let rows = byType[t] ?? []
                return (Set(rows.compactMap(\.familyID)).count,rows.map(\.at).max() ?? .distantPast,t.title)
            }
            return measure(lhs) > measure(rhs)
        }
        recent = sorted.first { t in read.contains { t.matches($0.traits) } }
        question = sorted.first { t in
            guard let rows = byType[t] else { return false }
            let distinct = Set(rows.compactMap(\.familyID)).count
            // A successful automatic calculation accompanies a view. Only
            // intentional completion or an explicit favorite confirms it.
            return distinct >= 2 || (rows.contains { $0.source == .view } &&
                rows.contains { $0.source == .favorite || ($0.source == .comparison && !$0.automatic) })
        }
    }

    var summary: String? {
        let sorted = categories.filter { $0.key != .other }.sorted {
            $0.value == $1.value ? $0.key.rawValue < $1.key.rawValue : $0.value > $1.value
        }
        guard let first = sorted.first else { return nil }
        let second = sorted.dropFirst().first.map { "과 \($0.key.rawValue) \($0.value)벌" } ?? ""
        return "옷장에 \(first.key.rawValue) \(first.value)벌\(second)이 있어요."
    }
    var fact: String? {
        if let choice = feedback?.target { return "찾는 옷으로 \(choice.objectName) 선택했어요." }
        if let recent { return "최근 \(recent.objectName) 살펴봤어요." }
        return nil
    }
    #if FITMATCH_QA
    var aggregate: ShoppingAggregate { ShoppingAggregate(owned: longTypes, activity: recentTypes, fits: profile.displayFits) }
    #endif
}
