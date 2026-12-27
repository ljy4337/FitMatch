import Foundation
import Supabase

/// Optional suggestions for public catalog records that lack a style tag.
/// Other shopping attributes and all commerce facts stay authoritative.
@MainActor
enum FitMatchDiscoveryCatalogAI {
    private enum Style: String, Decodable {
        case minimal, classic, sport, street
    }

    private struct Reply: Decodable {
        let action: String
        let styles: [Style?]
    }

    private struct CachedStyle {
        let style: Style?
        let validUntil: Date
    }

    private static var titles: [String: CachedStyle] = [:]
    private static var nextAttempt = Date.distantPast
    private static var isRequesting = false

    #if FITMATCH_QA
    static func resetSession() {
        titles.removeAll()
        nextAttempt = .distantPast
        isRequesting = false
    }

    // Cost gate only. This does not assign a style or approve a response.
    // Check public cues alongside styleCues in fitmatch-advice/core.mjs.
    static func needsAutomaticClassification(_ item: FitMatchDiscovery.Item) -> Bool {
        guard let title = candidate(item)?.title,
              FitMatchDiscovery.ShoppingTraits.from(item).style == nil else { return false }
        let cues = [
            "미니멀|무지|베이직|에센셜|minimal|plain|basic|essential",
            "클래식|옥스포드|옥스퍼드|버튼다운|프레피|헤리티지|classic|oxford|button[- ]down|preppy|heritage",
            "스포츠|트레이닝|러닝|애슬레저|테니스|요가|트레킹|sport|training|running|athleisure|tennis|yoga|trekking",
            "스트리트|스케이트|그래피티|그라피티|힙합|street|skate|graffiti|hip[- ]hop"
        ]
        return title.range(of: cues.joined(separator: "|"), options: .regularExpression) != nil
    }
    #endif

    static func styleTags(for items: [FitMatchDiscovery.Item], bypass: Bool = false) async -> [String: String] {
        guard !Task.isCancelled,
              let client = FitMatchSupabaseClientProvider.shared,
              let owner = client.auth.currentUser, !owner.isAnonymous else { return [:] }

        #if FITMATCH_QA
        let ticket = FitMatchAIDiagnostics.shared.generation
        guard FitMatchAIDiagnostics.shared.owner == owner.id else { return [:] }
        let publicRows = items.compactMap(candidate)
        let candidates = bypass ? publicRows : items.filter(needsAutomaticClassification).compactMap(candidate)
        if candidates.isEmpty {
            FitMatchAIDiagnostics.shared.add(.init(started: .now, feature: .catalog, edgeStatus: nil, roundTrip: 0,
                meta: nil, failure: nil, output: "미분류 상품 중 새로 확인할 스타일 단서가 없어요.",
                applied: "기존 상품 속성으로 정렬", skipped: true), for: owner.id)
            return verifiedCachedTags(for: publicRows, owner: owner.id, currentOwner: client.auth.currentUser?.id)
        }
        #else
        let candidates = items.compactMap(candidate)
        guard !candidates.isEmpty else { return [:] }
        #endif
        let now = Date()
        titles = titles.filter { $0.value.validUntil > now }
        let names = Set(candidates.map(\.title))
        let awaiting = (bypass ? names : names.subtracting(titles.keys)).sorted()
        #if FITMATCH_QA
        if !awaiting.isEmpty, isRequesting || (!bypass && now < nextAttempt) {
            let reason = isRequesting ? "다른 분류 요청이 진행 중이에요." : "자동 요청 간격 10분이 지나지 않았어요."
            FitMatchAIDiagnostics.shared.add(.init(started: now, feature: .catalog, edgeStatus: nil, roundTrip: 0,
                meta: nil, failure: nil, output: reason, applied: "기존 분류와 유효 캐시로 정렬", skipped: true), for: owner.id)
        }
        if awaiting.isEmpty, FitMatchAIDiagnostics.available {
            FitMatchAIDiagnostics.shared.add(.init(started: now, feature: .catalog, edgeStatus: nil, roundTrip: 0,
                meta: nil, failure: nil, output: "공개 상품명 \(names.count)건"), for: owner.id)
        }
        #endif
        if !awaiting.isEmpty, (bypass || now >= nextAttempt), !isRequesting {
            isRequesting = true
            nextAttempt = now.addingTimeInterval(10 * 60)
            #if FITMATCH_QA
            defer { if ticket == FitMatchAIDiagnostics.shared.generation { isRequesting = false } }
            #else
            defer { isRequesting = false }
            #endif

            let batch = Array(awaiting.prefix(16))
            let reply: Reply
            do {
                let session = try await client.auth.session
                guard session.user.id == owner.id, !session.user.isAnonymous,
                      !Task.isCancelled else { return [:] }
                #if FITMATCH_QA
                guard ticket == FitMatchAIDiagnostics.shared.generation else { return [:] }
                let result = try await FitMatchAIDiagnostics.shared.call(.catalog, owner: owner.id,
                    rows: batch.map { FitMatchAI.Row(label: $0, value: 0) }, bypass: bypass)
                guard result.event.verifiedAI, ticket == FitMatchAIDiagnostics.shared.generation else { return [:] }
                reply = Reply(action: "catalog_style", styles: result.styles.map { $0.flatMap(Style.init(rawValue:)) })
                #else
                reply = try await client.functions.invoke(
                    "fitmatch-advice",
                    options: FunctionInvokeOptions(body: FitMatchAI.Request(
                        action: "catalog_style",
                        rows: batch.map { FitMatchAI.Row(label: $0, value: 0) }
                    ))
                )
                #endif
            } catch {
                return verifiedCachedTags(for: candidates, owner: owner.id, currentOwner: client.auth.currentUser?.id)
            }
            guard !Task.isCancelled, client.auth.currentUser?.id == owner.id,
                  reply.action == "catalog_style", reply.styles.count == batch.count else { return [:] }
            record(reply.styles, for: batch)
        }
        return verifiedCachedTags(for: candidates, owner: owner.id, currentOwner: client.auth.currentUser?.id)
    }

    private static func candidate(_ item: FitMatchDiscovery.Item) -> (id: String, title: String)? {
        guard item.features.style == nil, FitMatchDiscovery.Shop.retailer(for: item.url) == item.shop else {
            return nil
        }
        let cleaned = item.name.precomposedStringWithCanonicalMapping.lowercased()
            .replacingOccurrences(of: "[^가-힣a-z0-9 ·.,()_-]", with: " ", options: .regularExpression)
            .replacingOccurrences(of: " +", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        let normalized = String(cleaned.prefix(80)).trimmingCharacters(in: .whitespaces)
        return normalized.isEmpty ? nil : (item.id, normalized)
    }

    private static func verifiedCachedTags(
        for candidates: [(id: String, title: String)], owner: UUID, currentOwner: UUID?
    ) -> [String: String] {
        guard !Task.isCancelled, owner == currentOwner else { return [:] }
        let now = Date()
        var result: [String: String] = [:]
        for candidate in candidates {
            if let cached = titles[candidate.title], cached.validUntil > now, let style = cached.style {
                result[candidate.id] = style.rawValue
            }
        }
        return result
    }

    private static func record(_ styles: [Style?], for batch: [String]) {
        let validUntil = Date().addingTimeInterval(30 * 60)
        for (title, style) in zip(batch, styles) {
            titles[title] = CachedStyle(style: style, validUntil: validUntil)
        }
        let excess = titles.count - 192
        if excess > 0 {
            let oldest = titles.sorted { $0.value.validUntil < $1.value.validUntil }.prefix(excess)
            for entry in oldest { titles.removeValue(forKey: entry.key) }
        }
    }
}
