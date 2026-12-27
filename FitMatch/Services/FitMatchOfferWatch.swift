import Foundation

/// Device-only observations of exact saved offers. A missing price or inventory
/// is never a zero price or a stock transition. No price is used as a live quote.
@MainActor
struct FitMatchOfferWatch {
    typealias Item = FitMatchDiscovery.Item
    struct Change: Identifiable, Codable, Equatable {
        var id: Date { date }
        let date: Date
        let price: Int?
        let reduction: Int?
        let restocked: Bool
        let soldOut: Bool
        let saleEnded: Bool
        let sizes: [String]
        var alerts: Bool { reduction != nil || restocked || !sizes.isEmpty }
        var message: String {
            var parts = [String]()
            if soldOut { parts.append("상품 품절") }
            if saleEnded { parts.append("할인 종료") }
            if let reduction {
                parts.append(reduction.formatted(.number.locale(Locale(identifier: "ko_KR"))) + "원 인하")
            }
            if !sizes.isEmpty { parts.append(sizes.joined(separator: ", ") + " 재입고") }
            else if restocked { parts.append("상품 재입고") }
            return parts.joined(separator: " · ")
        }
    }

    struct Record: Codable, Equatable {
        var checked: Date?
        var lastPrice: Int?
        var regularDuringSale: Int?
        var stock: FitMatchDiscovery.Stock = .unknown
        var options: [FitMatchDiscovery.SizeAvailability] = []
        var history: [Change] = []
        var read: Date?
        var unread: Change? {
            guard stock == .inStock, let latest = history.first, latest.alerts,
                  latest.date > (read ?? .distantPast) else { return nil }
            let available = Set(options.filter { $0.stock == .inStock }.map(\.label))
            guard latest.sizes.allSatisfy(available.contains) else { return nil }
            return latest
        }

        mutating func receive(_ item: Item, at now: Date) {
            guard let date = item.commerce(at: now).checkedAt, date > (checked ?? .distantPast) else { return }
            let price = item.price.flatMap { $0 > 0 ? $0 : nil }
            let newPrice = price != nil && price != lastPrice
            var drop: Int?
            if let price, let lastPrice, lastPrice > price { drop = lastPrice - price }
            let soldOut = stock == .inStock && item.stock == .soldOut
            let saleEnded = regularDuringSale != nil && price == regularDuringSale && item.discount == nil
            let restocked = stock == .soldOut && item.stock == .inStock
            var available = [String]()
            if item.stock == .stopped { options = [] }
            else if let sizes = item.sizeInventory, !sizes.isEmpty,
                    Set(sizes.map(\.id)).count == sizes.count, sizes.allSatisfy({ !$0.id.isEmpty && !$0.label.isEmpty }) {
                for size in sizes where size.stock == .inStock && item.stock == .inStock {
                    if options.contains(where: { $0.id == size.id && $0.label == size.label && $0.stock == .soldOut }) {
                        available.append(size.label)
                    }
                }
                options = sizes
            }
            if item.stock != .unknown { stock = item.stock }
            if let price {
                lastPrice = price
                if let discount = item.discount, !discount.conditional, discount.sale == price {
                    regularDuringSale = discount.regular
                } else { regularDuringSale = nil }
            }
            checked = date
            if newPrice || soldOut || restocked || !available.isEmpty {
                history.insert(Change(date: date, price: newPrice ? price : nil, reduction: drop,
                                      restocked: restocked, soldOut: soldOut, saleEnded: saleEnded, sizes: available), at: 0)
            }
            history = Array(history.filter { now.timeIntervalSince($0.date) <= 90 * 86400 }.prefix(30))
        }
    }

    private let defaults: UserDefaults
    private let namespace: String
    init(defaults: UserDefaults = .standard, namespace: String? = nil) {
        self.defaults = defaults
        self.namespace = namespace ?? FitMatchSupabaseConfiguration.live()?.url.host() ?? Bundle.main.bundleIdentifier ?? "fitmatch"
    }
    private func key(_ owner: UUID) -> String { "fitmatch.offers.v1.\(namespace).\(owner.uuidString)" }

    func records(_ owner: UUID, now: Date = .now) -> [String: Record] {
        guard let bytes = defaults.data(forKey: key(owner)),
              let values = try? JSONDecoder().decode([String: Record].self, from: bytes) else { return [:] }
        return values.compactMapValues { record in
            guard let date = record.checked, (0...90 * 86400).contains(now.timeIntervalSince(date)) else { return nil }
            var copy = record
            copy.history.removeAll { !(0...90 * 86400).contains(now.timeIntervalSince($0.date)) }
            return copy
        }
    }

    @discardableResult
    func update(_ items: [Item], favorites: Set<String>, owner: UUID, read: URL? = nil,
                now: Date = .now) -> [String: Record] {
        let saved = records(owner, now: now)
        var revised = saved.filter { favorites.contains($0.key) }
        for item in items {
            let url = item.url.absoluteString
            guard favorites.contains(url), item.shop == FitMatchDiscovery.Shop.retailer(for: item.url),
                  item.shop.familyID(of: item.url) == item.familyID, item.commerce(at: now).checkedAt != nil else { continue }
            revised[url, default: Record()].receive(item, at: now)
        }
        if let url = read?.absoluteString, let date = revised[url]?.checked { revised[url]?.read = date }
        if revised.isEmpty { clear(owner: owner) }
        else if revised != saved, let data = try? JSONEncoder().encode(revised) {
            defaults.set(data, forKey: key(owner))
        }
        return revised
    }

    func clear(owner: UUID?) {
        guard let owner else { return }
        defaults.removeObject(forKey: key(owner))
    }
}
