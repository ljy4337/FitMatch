import Foundation

extension FitMatchDiscovery {
    struct Ranking {
        let feed: Feed
        let scores: [ScoredProduct]
        let exclusions: [String: Int]
        let matchedCount: Int
    }

    struct ScoredProduct: Identifiable {
        let pick: Pick
        let contributions: [ShoppingSignal.Source: Double]
        let availability: Double
        var rank: Int = 0
        var diversityDeduction: Double = 0
        var feedbackDelta = 0.0
        var aiDelta = 0.0
        var baseline: Double {
            ShoppingSignal.Source.allCases.reduce(0.0) { $0 + (contributions[$1] ?? 0) } + availability
        }
        var total: Double { baseline + feedbackDelta + aiDelta }
        var id: String { pick.id }
    }

    #if FITMATCH_QA
    struct Diagnostics {
        let catalogCount: Int
        let profile: FitMatchTasteProfile
        let profileLines: [String]
        let shoppingLines: [String]
        let baselineOrder: [String]
        let rulesOrder: [String]
        let appliedOrder: [String]
        var feedbackOrder: [String] = []
        var publicOrder: [String] = []
        var generatedAt: Date { profile.generatedAt }
    }

    #endif

    private struct ScoredSignal {
        let similarity: Double
        let description: String?
        let signal: ShoppingSignal
        let weight: Double
    }

    #if FITMATCH_QA
    static func personalizedRanking(
        items: [Item], signals: [ShoppingSignal], shop: Shop? = nil,
        recentName: String? = nil, now: Date = .now, feedback: ShoppingTarget? = nil,
        analysis: ShoppingAggregate.Answer?, aggregate: ShoppingAggregate?
    ) -> Ranking {
        let verified = analysis.flatMap { aggregate?.validate($0) }
        let multiple = (aggregate?.recent.filter { $0.distinct >= 2 }.count ?? 0) > 1
        return personalizedRanking(items: items, signals: signals, shop: shop, recentName: recentName,
                                   now: now, feedback: feedback) { traits in
            guard let verified, let target = verified.target, target.matches(traits) else { return nil }
            let fitMatch = verified.preferredFit.map { fit in
                traits.designFit == fit && signals.contains {
                    $0.source == .goodFit && $0.traits.category == traits.category && $0.actualFit?.rawValue == fit
                }
            } ?? false
            let shift = verified.longTerm.map { $0 != target.type } ?? false
            guard fitMatch || multiple || shift else { return nil }
            return fitMatch
                ? "AI · 최근 관심사와 잘 맞던 옷의 핏을 함께 반영했어요."
                : "AI · 최근 관심을 보인 " + target.title + " 유형이에요."
        }
    }
    #endif

    /// Ranking based exclusively on device-local evidence and retailer offers.
    static func personalizedRanking(
        items: [Item], signals: [ShoppingSignal], shop: Shop? = nil,
        recentName: String? = nil, now: Date = .now, feedback: ShoppingTarget? = nil
    ) -> Ranking {
        personalizedRanking(items: items, signals: signals, shop: shop, recentName: recentName,
                            now: now, feedback: feedback, qaExplanation: nil)
    }

    private static func personalizedRanking(
        items: [Item], signals: [ShoppingSignal], shop: Shop?, recentName: String?, now: Date,
        feedback: ShoppingTarget?, qaExplanation: ((ShoppingTraits) -> String?)?
    ) -> Ranking {
        var buckets: [ShoppingSignal.Source: [(ShoppingSignal, Double)]] = [:]
        for source in ShoppingSignal.Source.allCases {
            let events = signals.filter { $0.source == source }.sorted { $0.at > $1.at }
            var seen = Set<String>()
            buckets[source] = events.compactMap { signal in
                guard let weight = signal.weight(now: now),
                      signal.familyID.map({ seen.insert($0).inserted }) ?? true else { return nil }
                return (signal, weight)
            }
        }
        let excludedFamilies = Set(
            [.view, .owned, .comparison].flatMap { source in
                (buckets[source] ?? []).compactMap { $0.0.familyID }
            }
        )
        var exclusions: [String: Int] = [:]
        let eligible = items.compactMap { original -> Item? in
            let item = original.commerce(at: now)
            let reason: String?
            if Shop.retailer(for: item.url) != item.shop { reason = "카탈로그 링크 불일치" }
            else if let shop, item.shop != shop { reason = "쇼핑몰 필터" }
            else if item.stock == .stopped { reason = "판매 중지" }
            else if item.stock == .soldOut { reason = "확인된 품절" }
            else if excludedFamilies.contains(item.familyID) { reason = "보유·열람·비교한 상품" }
            else { reason = nil }
            if let reason { exclusions[reason, default: 0] += 1; return nil }
            return item
        }
        let hasChoice = feedback.map { target in eligible.contains { target.matches(.from($0)) } } ?? false
        let anchor = hasChoice ? nil : buckets[.view]?.first?.0
        var recent: [ScoredProduct] = []
        var rows: [ScoredProduct] = []
        for item in eligible {
            let traits = ShoppingTraits.from(item)
            let base = score(item: item, traits: traits, buckets: buckets)
            var row = base
            if let feedback, feedback.matches(traits) {
                row = ScoredProduct(pick: Pick(item: item, reason: "선택한 관심사 · " + feedback.title),
                                    contributions: base.contributions, availability: base.availability)
                row.feedbackDelta = feedback.bonus
            } else if feedback == nil, let reason = qaExplanation?(traits) {
                row = ScoredProduct(pick: Pick(item: item, reason: reason),
                                    contributions: base.contributions, availability: base.availability)
                row.aiDelta = ShoppingPolicy.experimentBonus
            }
            if let anchor, anchor.traits.category == traits.category,
               match(anchor, candidate: traits).similarity >= 0.54 {
                recent.append(row)
            } else {
                rows.append(row)
            }
        }
        var seen = Set<String>()
        var shops: [Shop: Int] = [:]
        var categories: [ClothingCategory: Int] = [:]
        var brands: [String: Int] = [:]
        let near = order(recent, used: &seen, shops: &shops, categories: &categories, brands: &brands, limit: 2)
        let nearIDs = Set(near.map(\.id))
        rows += recent.filter { !nearIDs.contains($0.id) }
        let uniqueFamilyCount = Set(eligible.map(\.familyID)).count
        if uniqueFamilyCount < eligible.count {
            exclusions["같은 상품 중복"] = eligible.count - uniqueFamilyCount
        }
        let taste = order(rows, used: &seen, shops: &shops, categories: &categories, brands: &brands, limit: rows.count)
        let scores = (near + taste).enumerated().map { index, row -> ScoredProduct in
            var ranked = row
            ranked.rank = index + 1
            return ranked
        }
        let matchedCount = scores.filter { $0.feedbackDelta > 0 || $0.contributions.values.contains { $0 > 0 } }.count
        let standout = buckets[.view]?.prefix(4).compactMap { $0.0.traits.typeName }
        let highlight = standout.flatMap { kinds -> String? in
            guard let first = kinds.first, kinds.filter({ $0 == first }).count >= 2 else { return nil }
            return "최근 관심 · \(first)"
        }
        return Ranking(feed: Feed(anchorName: near.isEmpty ? nil : recentName, recent: near.map(\.pick),
                                  taste: taste.map(\.pick), highlights: hasChoice ? nil : highlight, hasSignals: matchedCount > 0),
                       scores: scores, exclusions: exclusions, matchedCount: matchedCount)
    }

    private static func score(
        item: Item, traits: ShoppingTraits,
        buckets: [ShoppingSignal.Source: [(ShoppingSignal, Double)]]
    ) -> ScoredProduct {
        var contributions: [ShoppingSignal.Source: Double] = [:]
        var best: (Double, ScoredSignal)?
        for source in ShoppingSignal.Source.allCases {
            let values = (buckets[source] ?? []).map { signal, weight -> ScoredSignal in
                let (similarity, description) = match(signal, candidate: traits)
                return ScoredSignal(similarity: similarity, description: description, signal: signal, weight: weight)
            }
            let weights = values.reduce(0.0) { $0 + $1.weight }
            guard weights > 0 else { continue }
            let weightedTotal = values.reduce(0.0) { $0 + $1.weight * $1.similarity }
            let contribution = source.share * min(1, weights) * weightedTotal / weights
            if contribution > 0 { contributions[source] = contribution }
            if contribution > (best?.0 ?? 0),
               let evidence = values.filter({ $0.description != nil }).max(by: {
                   $0.similarity * $0.weight < $1.similarity * $1.weight
               }) {
                best = (contribution, evidence)
            }
        }
        let reason = best.flatMap { recommendationReason(for: $0.1) }
        return ScoredProduct(pick: Pick(item: item, reason: reason), contributions: contributions,
                             availability: item.stock == .inStock ? 0.018 : 0)
    }

    private static func match(
        _ signal: ShoppingSignal, candidate: ShoppingTraits
    ) -> (similarity: Double, description: String?) {
        let source = signal.traits
        let sameCategory = source.category != .other && source.category == candidate.category
        let exactType = source.garmentType != nil && source.garmentType == candidate.garmentType
        var score = sameCategory ? 0.20 : 0
        if exactType && sameCategory { score += 0.33 }
        else if sameCategory, let first = source.garmentType, let second = candidate.garmentType,
                ["tee", "short_tee", "long_tee"].contains(first),
                ["tee", "short_tee", "long_tee"].contains(second) {
            score += 0.14
        }
        let exactFit = source.designFit != nil && source.designFit == candidate.designFit
        if sameCategory && exactFit { score += 0.12 }
        if sameCategory && signal.actualFit?.rawValue == candidate.designFit && candidate.designFit != nil {
            score += 0.04
        }
        let exactStyle = source.style != nil && source.style == candidate.style
        if exactStyle { score += 0.17 }
        let exactColor = source.color != nil && source.color == candidate.color
        if exactColor { score += 0.055 }
        let exactFabric = source.material != nil && source.material == candidate.material
        if exactFabric { score += 0.04 }
        if source.brand != nil && source.brand == candidate.brand { score += 0.025 }
        if let a = source.priceBand, let b = candidate.priceBand {
            score += a == b ? 0.022 : 0
        }
        if exactType, let option = candidate.typeName {
            let label = [exactFit ? candidate.fitName : nil, option].compactMap { $0 }.joined(separator: " ")
            return (score, label + " 유형")
        }
        if exactStyle, let style = candidate.styleName { return (score, style + " 스타일") }
        if sameCategory { return (score, candidate.categoryName + " 카테고리") }
        return (score, nil)
    }

    private static func recommendationReason(for evidence: ScoredSignal) -> String? {
        guard let label = evidence.description else { return nil }
        switch evidence.signal.source {
        case .view:
            let frequency = evidence.signal.repeats > 1 ? "자주 본" : "본"
            return "최근 \(frequency) 상품과 \(label)이 같아요."
        case .comparison: return "최근 비교한 상품과 \(label)이 같아요."
        case .favorite: return "관심 상품과 \(label)이 같아요."
        case .owned: return "보유한 옷과 \(label)이 같아요."
        case .goodFit: return "잘 맞는다고 평가한 옷과 \(label)이 같아요."
        }
    }

    private static func order(
        _ rows: [ScoredProduct], used: inout Set<String>, shops: inout [Shop: Int],
        categories: inout [ClothingCategory: Int], brands: inout [String: Int], limit: Int
    ) -> [ScoredProduct] {
        var remaining = rows
        var result: [ScoredProduct] = []
        while !remaining.isEmpty && result.count < limit {
            func deduction(_ product: ScoredProduct) -> Double {
                let shopCount = min(3, shops[product.pick.item.shop, default: 0])
                let categoryCount = min(3, categories[product.pick.item.category.serviceGroup, default: 0])
                let item = product.pick.item
                let brand = ShoppingTraits.publicBrand(item.brand, shop: item.shop)?.lowercased()
                let brandCount = brand.map { min(2, brands[$0, default: 0]) } ?? 0
                return Double(shopCount) * 0.022 + Double(categoryCount) * 0.035 + Double(brandCount) * 0.016
            }
            guard let next = remaining.indices.max(by: { lhs, rhs in
                let first = remaining[lhs], second = remaining[rhs]
                let a = first.total - deduction(first), b = second.total - deduction(second)
                return a == b ? first.id > second.id : a < b
            }) else { break }
            var row = remaining.remove(at: next)
            let item = row.pick.item
            guard used.insert(item.familyID).inserted else { continue }
            row.diversityDeduction = deduction(row)
            shops[item.shop, default: 0] += 1
            categories[item.category.serviceGroup, default: 0] += 1
            if let brand = ShoppingTraits.publicBrand(item.brand, shop: item.shop)?.lowercased() {
                brands[brand, default: 0] += 1
            }
            result.append(row)
        }
        return result
    }
}
