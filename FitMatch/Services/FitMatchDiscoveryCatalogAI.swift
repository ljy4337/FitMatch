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

    static func styleTags(for items: [FitMatchDiscovery.Item]) async -> [String: String] {
        let candidates = items.compactMap(candidate)
        guard !candidates.isEmpty, !Task.isCancelled,
              let client = FitMatchSupabaseClientProvider.shared,
              let owner = client.auth.currentUser, !owner.isAnonymous else { return [:] }

        let now = Date()
        titles = titles.filter { $0.value.validUntil > now }
        let awaiting = Set(candidates.map(\.title)).subtracting(titles.keys).sorted()
        if !awaiting.isEmpty, now >= nextAttempt, !isRequesting {
            isRequesting = true
            nextAttempt = now.addingTimeInterval(10 * 60)
            defer { isRequesting = false }

            let batch = Array(awaiting.prefix(16))
            let reply: Reply
            do {
                let session = try await client.auth.session
                guard session.user.id == owner.id, !session.user.isAnonymous,
                      !Task.isCancelled else { return [:] }
                reply = try await client.functions.invoke(
                    "fitmatch-advice",
                    options: FunctionInvokeOptions(body: FitMatchAI.Request(
                        action: "catalog_style",
                        rows: batch.map { FitMatchAI.Row(label: $0, value: 0) }
                    ))
                )
            } catch {
                return [:]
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
