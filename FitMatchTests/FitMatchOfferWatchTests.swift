import Foundation
import Testing
@testable import FitMatch

@MainActor
struct FitMatchOfferWatchTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func verifiedEventsArePerOwnerPerStoreOptionAndOnlyOnce() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let watch = FitMatchOfferWatch(defaults: defaults, namespace: "qa")
        let owner = UUID()
        var item = try #require(FitMatchDiscoveryCatalog.initial.first { $0.shop == .musinsa })
        let key = item.url.absoluteString
        let saved: Set = [key]
        item.price = 50_000
        item.checkedAt = now.addingTimeInterval(-45)
        item.stock = .soldOut
        item.sizeInventory = [.init(id: "09", label: "XL", stock: .soldOut)]
        let first = watch.update([item], favorites: saved, owner: owner, now: now)
        #expect(first[key]?.history.count == 1)
        #expect(first[key]?.unread == nil)
        #expect(watch.records(UUID(), now: now).isEmpty)
        #expect(FitMatchOfferWatch(defaults: defaults, namespace: "other").records(owner, now: now).isEmpty)
        let old = item
        item.price = 35_000
        item.discount = .init(regular: 50_000, sale: 35_000)
        item.stock = .inStock
        item.sizeInventory = [.init(id: "09", label: "XL", stock: .inStock)]
        item.checkedAt = now
        let updated = watch.update([item, item, old], favorites: saved, owner: owner, now: now)
        #expect(updated[key]?.unread?.sizes == ["XL"])
        #expect(updated[key]?.unread?.restocked == true)
        #expect(updated[key]?.unread?.reduction == 15_000)
        #expect(updated[key]?.history.count == 2)
        #expect(watch.update([item], favorites: saved, owner: owner, read: item.url, now: now)[key]?.unread == nil)
        var returned = old
        let later = now.addingTimeInterval(30)
        returned.checkedAt = later
        let ended = watch.update([returned], favorites: saved, owner: owner, now: later)
        #expect(ended[key]?.history.first?.saleEnded == true)
        #expect(ended[key]?.history.first?.soldOut == true)
        #expect(ended[key]?.unread == nil)
        #expect(watch.records(owner, now: now.addingTimeInterval(91 * 86400)).isEmpty)
        #expect(watch.update([item], favorites: [], owner: owner, now: later).isEmpty)
        #expect(watch.records(owner, now: now).isEmpty)
    }

    @Test func noFalseDiscountRestockOrOutOfDateAlert() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let watch = FitMatchOfferWatch(defaults: defaults, namespace: "qa")
        let owner = UUID()
        var item = try #require(FitMatchDiscoveryCatalog.initial.first { $0.shop == .eightSeconds })
        let key = item.url.absoluteString
        let saved: Set = [key]
        for invalid in [-901.0, 1.0] {
            item.checkedAt = now.addingTimeInterval(invalid)
            #expect(watch.update([item], favorites: saved, owner: owner, now: now).isEmpty)
        }
        item.price = 70_000
        item.stock = .inStock
        item.checkedAt = now.addingTimeInterval(-100)
        item.sizeInventory = [.init(id: "09", label: "XL", stock: .soldOut)]
        watch.update([item], favorites: saved, owner: owner, now: now)
        item.checkedAt = now.addingTimeInterval(-90)
        item.discount = .init(regular: 70_000, sale: 55_000, conditional: true)
        item.sizeInventory = [.init(id: "19", label: "XL", stock: .inStock)]
        #expect(watch.update([item], favorites: saved, owner: owner, now: now)[key]?.unread == nil)
        item.checkedAt = now.addingTimeInterval(-80)
        item.price = nil
        item.discount = nil
        item.stock = .unknown
        #expect(watch.update([item], favorites: saved, owner: owner, now: now)[key]?.history.count == 1)
        item.checkedAt = now
        item.price = 85_000
        let expired = watch.update([item], favorites: saved, owner: owner, now: now)
        #expect(expired[key]?.lastPrice == 85_000)
        #expect(expired[key]?.unread == nil)
        watch.clear(owner: owner)
        #expect(watch.records(owner, now: now).isEmpty)
    }
}
