import Foundation
import Testing
@testable import FitMatch

@MainActor
struct FitMatchTasteProfileTests {
    private typealias Shop = FitMatchDiscovery.Shop
    private typealias Item = FitMatchDiscovery.Item
    private typealias Signal = FitMatchDiscovery.ShoppingSignal
    private typealias Traits = FitMatchDiscovery.ShoppingTraits
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func identicalCatalogProducesDifferentShoppingListsForFiveProfiles() throws {
        let catalog = sampleProducts() + [
            item("windbreaker", .musinsa, "스포츠 바람막이", .outer, kind: "jacket", style: "sport")
        ]
        let inputs = profiles(anchoredAt: catalog)
        let results = compare(catalog, inputs: inputs, source: "synthetic")
        let eCloset = inputs[4].signals.filter { $0.source == .owned }
        #expect(results[0].scores.first?.id == "wide-jeans")
        #expect(results[1].scores.first?.id == "slacks")
        #expect(results[2].scores.first?.id == "training-pants")
        #expect(results[3].matchedCount == 0)
        #expect(results[3].scores.allSatisfy { $0.pick.reason == nil })
        #expect(Set(results[3].scores.prefix(3).map(\.pick.item.category)).count == 3)
        #expect(results[4].scores.first?.id == "down-jacket")
        #expect(FitMatchDiscovery.personalizedRanking(items: catalog, signals: eCloset, now: now).scores.first?.id == "wide-jeans")
        #expect(results[0].scores.first?.pick.reason?.contains("자주 본") == true)
        #expect(results[3].scores.count == catalog.count)
    }

    private func sampleProducts() -> [Item] {
        [
            item("wide-jeans", .musinsa, "와이드 데님 팬츠", .bottom, kind: "denim"),
            item("relaxed-tee", .uniqlo, "오버핏 반팔 티셔츠", .top, kind: "tee"),
            item("regular-shirt", .zara, "정핏 옥스포드 셔츠", .top, kind: "shirt"),
            item("slacks", .uniqlo, "정핏 슬랙스", .bottom, kind: "pants"),
            item("training-pants", .musinsa, "트레이닝 팬츠", .bottom, kind: "pants", style: "sport"),
            item("sport-tee", .zara, "스포츠 티셔츠", .top, kind: "tee", style: "sport"),
            item("down-jacket", .uniqlo, "심리스 다운재킷", .outer, kind: "jacket")
        ]
    }

    @Test func originalAndExpandedCatalogsUseOnlyRealCandidatesForFiveProfiles() {
        let originalIDs: Set<String> = [
            "04424807", "996178", "E422992", "08618829", "854337", "E450259",
            "00774360", "4780660", "E470542", "3775960", "E482514"
        ]
        let all = FitMatchDiscoveryCatalog.initial
        let catalog = all.filter { originalIDs.contains($0.id) }
        #expect(Set(all.map(\.id)).count == all.count)
        #expect(all.count == 57)
        #expect(all.filter { $0.shop == .topTen }.count == 4)
        #expect(all.filter { $0.shop == .andar }.count == 4)
        #expect(all.filter { $0.shop == .eightSeconds }.count == 16)
        let cardigans = all.filter { $0.shop == .eightSeconds && $0.features.kind == "cardigan" }
        #expect(cardigans.count == 6)
        #expect(cardigans.allSatisfy { $0.category == .outer && Traits.from($0).garmentType == "cardigan" })
        #expect(Traits.from(category: .outer, name: "카디건", initial: .init(), detail: .cardigan).garmentType == "cardigan")
        let expanded = compare(all, inputs: profiles(anchoredAt: sampleProducts()), source: "Expanded QA catalog")
        for result in expanded {
            #expect(Set(result.scores.map(\.id)) == Set(all.map(\.id)))
            #expect(result.scores.allSatisfy { $0.pick.item.price == nil && $0.pick.item.stock == .unknown })
        }
        #expect(expanded[3].matchedCount == 0)
        let results = compare(catalog, inputs: profiles(anchoredAt: sampleProducts()), source: "QA catalog")
        #expect(catalog.count == 11)
        let available = Set(catalog.map(\.id))
        for result in results {
            #expect(result.scores.count == available.count)
            #expect(result.scores.allSatisfy { available.contains($0.id) && $0.availability == 0 })
            #expect(result.scores.allSatisfy { $0.pick.item.price == nil && $0.pick.item.stock == .unknown })
        }
        #expect(results[3].matchedCount == 0)
        #expect(!catalog.contains { ["down", "slacks", "training"].contains(Traits.from($0).garmentType ?? "") })
    }

    private struct ProfileFixture {
        let label: String
        let policies: [(item: Item, behavior: Signal)]
        var signals: [Signal] { policies.map(\.behavior) }
    }

    private func profiles(anchoredAt catalog: [Item]) -> [ProfileFixture] {
        let a = [(catalog[0], signal(catalog[0], .view, repeats: 4)),
                 (catalog[1], signal(catalog[1], .goodFit, fit: .over))]
        let b = [(catalog[2], signal(catalog[2], .comparison)), (catalog[3], signal(catalog[3], .view, repeats: 2))]
        let c = [(catalog[4], signal(catalog[4], .view, repeats: 3)), (catalog[5], signal(catalog[5], .favorite))]
        let eCloset = (0..<10).map { _ in (catalog[0], signal(catalog[0], .owned)) }
        let e = eCloset + [(catalog[6], signal(catalog[6], .view, repeats: 4))]
        return [.init(label: "A", policies: a), .init(label: "B", policies: b), .init(label: "C", policies: c),
                .init(label: "D", policies: []), .init(label: "E", policies: e)]
    }

    private func compare(
        _ catalog: [Item], inputs: [ProfileFixture], source: String
    ) -> [FitMatchDiscovery.Ranking] {
        inputs.map { scenario in
            let ranked = FitMatchDiscovery.personalizedRanking(items: catalog, signals: scenario.signals, now: now)
            let baselineInputs = scenario.policies.enumerated().compactMap { index, input -> FitMatchDiscovery.Signal? in
                let kind: FitMatchDiscovery.SignalKind
                switch input.behavior.source {
                case .view: kind = .view
                case .owned: kind = .owned
                case .comparison: kind = .comparison
                default: return nil
                }
                let features = input.item.features.fillingUnknown(from: .observed(name: input.item.name, detail: .other))
                return .init(id: "signal-\(index)", familyID: input.behavior.familyID,
                             name: input.item.name, features: features, kind: kind, at: input.behavior.at)
            }
            let baseline = FitMatchDiscovery.feed(items: catalog, signals: baselineInputs, now: now)
            let oldOrder = (baseline.recent + baseline.taste).prefix(3).map(\.item.name)
            let newOrder = ranked.scores.prefix(3).map(\.pick.item.name)
            print("Taste \(source) \(scenario.label), baseline \(oldOrder), personalized \(newOrder)")
            return ranked
        }
    }

    @Test func publicStyleCanChangeRankingWithinSameCatalogWithoutChangingPriceOrStock() {
        let unknown = item("1", .musinsa, "재킷", .outer, kind: "jacket")
        let other = item("0", .uniqlo, "코트", .outer, kind: "coat")
        var enriched = unknown
        enriched.features.style = "sport"
        let anchor = item("view", .zara, "스포츠 다운재킷", .outer, kind: "jacket", style: "sport")
        let rows = [signal(anchor, .view)]
        let baseline = FitMatchDiscovery.personalizedRanking(items: [unknown, other], signals: rows, now: now)
        let withTags = FitMatchDiscovery.personalizedRanking(items: [enriched, other], signals: rows, now: now)
        #expect(baseline.scores.map(\.id) == ["0", "1"])
        #expect(withTags.scores.map(\.id) == ["1", "0"])
        #expect(withTags.scores[0].pick.item.price == unknown.price)
        #expect(withTags.scores[0].pick.item.stock == unknown.stock)
        #expect(withTags.scores[0].pick.reason?.contains("스포츠") == true)
    }

    @Test func expiredOfferIsNeverInventedAndExistingFamilyIsFiltered() {
        let item = item("other", .uniqlo, "바람막이", .outer, kind: "jacket")
        var soldOut = item
        soldOut.stock = .soldOut
        #expect(FitMatchDiscovery.personalizedRanking(items: [soldOut], signals: [], now: now).exclusions["확인된 품절"] == 1)
        let expired = FitMatchDiscovery.personalizedRanking(items: [soldOut], signals: [],
                                                           now: now.addingTimeInterval(901))
        #expect(expired.scores[0].pick.item.price == nil)
        #expect(expired.scores[0].pick.item.stock == .unknown)
        var seen = signal(item, .view)
        seen = .init(source: .view, familyID: item.familyID, traits: seen.traits, at: now)
        #expect(FitMatchDiscovery.personalizedRanking(items: [item], signals: [seen], now: now).scores.isEmpty)
    }

    @Test func ownedMeasurementsSeparateFitBandsAndChangeOnEditOrDeletion() throws {
        let over = garment(fit: .over, width: 60)
        let regular = garment(fit: .regular, width: 54)
        let goodOver = garment(fit: .over, width: 62)
        let large = garment(fit: .over, width: 74, comfort: .large)
        let absent = FitMatchTasteProfile.Garment(id: UUID(), category: "상의", type: "tee",
                                                comfort: .good, fit: .over, measurements: [:])
        let profile = FitMatchTasteProfile(garments: [over, regular, goodOver, large, absent], signals: [], now: now)
        let groups = profile.measurements.filter { $0.type == nil }
        #expect(profile.evaluatedCount == 5)
        #expect(profile.usedGarmentCount == 3)
        #expect(profile.excluded["커요"] == 1)
        #expect(profile.excluded["잘 맞지만 검증된 실측 없음"] == 1)
        #expect(groups.first { $0.fit == .over }?.median == 61)
        #expect(groups.first { $0.fit == .regular }?.median == 54)
        let modified = garment(fit: .over, width: 66)
        let after = FitMatchTasteProfile(garments: [modified, goodOver], signals: [], now: now)
        #expect(after.measurements.first { $0.type == nil && $0.fit == .over }?.median == 64)
        let deleted = FitMatchTasteProfile(garments: [goodOver], signals: [], now: now)
        #expect(deleted.measurements.first { $0.type == nil && $0.fit == .over }?.count == 1)
        #expect(deleted.measurements.first { $0.type == nil && $0.fit == .regular } == nil)
    }

    @Test func realClosetProjectionKeepsDefinedGarmentMeasurementsOnly() {
        let item = UserFit(sourceName: "직접 입력", brandName: "예시", gender: .unisex,
                           productName: "와이드 데님 팬츠", category: .bottom, detailCategory: .denim, sizeName: "M",
                           measurements: GarmentMeasurements(shoulder: 0, chest: 0, totalLength: 100, sleeveLength: 0),
                           fitMemo: "", satisfaction: 0, isRepresentative: false)
        item.wearFeedback = .init(comfort: .good, fit: .over)
        item.measurementRecords = [
            .init(value: 44, measurementCode: .waistWidthEdgeToEdge, displayKind: .waist,
                  methodSource: "test", inputSource: .userMeasured, mappingVersion: "test",
                  rawLabel: "허리단면", evidenceLevel: .fitmatchDefined, semanticStatus: .mapped),
            .init(value: 59, measurementCode: .thighWidthCrotchToOuter, displayKind: .thigh,
                  methodSource: "test", inputSource: .userMeasured, mappingVersion: "test",
                  rawLabel: "허벅지", evidenceLevel: .unknown, semanticStatus: .unknownDefinition)
        ]
        let profileRow = FitMatchTasteProfile.Garment(item: item, type: "denim")
        #expect(profileRow.measurements == [MeasurementCode.waistWidthEdgeToEdge.rawValue: 44])
        #expect(profileRow.fit == .over)
        #expect(profileRow.type == "denim")
    }

    @Test func distinctAxesAndBoundedVisitsPreserveAvailableEvidence() throws {
        let option = item("product", .musinsa, "와이드 데님 팬츠", .bottom, kind: "denim")
        let attributes = Traits.from(option)
        #expect(attributes.garmentType == "denim")
        #expect(attributes.designFit == "wide")
        #expect(attributes.material == "denim")
        #expect(attributes.style == nil)
        let namespace = "fitmatch.taste.tests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: namespace))
        defer { defaults.removePersistentDomain(forName: namespace) }
        let store = FitMatchDiscoveryRecentStore(defaults: defaults, namespace: "qa-tests")
        let owner = UUID()
        for interval in [0.0, 2, 60, 1_201, 2_402, 3_603, 4_804] {
            store.record(option, owner: owner, now: now.addingTimeInterval(interval))
        }
        let last = now.addingTimeInterval(4_804)
        let entry = try #require(store.entries(owner: owner, now: last).first)
        #if FITMATCH_QA
        #expect(entry.visits?.count == 4)
        #endif
        #expect(entry.item.price == nil)
        #expect(store.entries(owner: UUID(), now: last).isEmpty)
        #expect(store.entries(owner: owner, now: last.addingTimeInterval(15 * 86_400)).isEmpty)
        store.clear(owner: owner)
        #expect(store.entries(owner: owner, now: last).isEmpty)
    }

    private func item(
        _ id: String, _ store: Shop, _ name: String, _ category: ClothingCategory,
        kind: String, style: String? = nil
    ) -> Item {
        let host: String
        switch store {
        case .eightSeconds: host = "www.ssfshop.com"
        case .topTen: host = "topten10.goodwearmall.com"
        case .andar: host = "andar.co.kr"
        case .zara: host = "www.zara.com"
        case .musinsa: host = "www.musinsa.com"
        case .uniqlo: host = "www.uniqlo.com"
        }
        return .init(id: id, familyID: id, shop: store, name: name, brand: store.title,
                     url: URL(string: "https://\(host)/products/\(id)")!, imageURL: nil, category: category,
                     features: .init(kind: kind, style: style), price: 29_900, stock: .inStock, checkedAt: now)
    }

    private func signal(_ item: Item, _ source: Signal.Source, repeats: Int = 1, fit: FitMatchWearFit? = nil) -> Signal {
        .init(source: source, familyID: nil, traits: .from(item), at: now, repeats: repeats, actualFit: fit)
    }

    private func garment(fit: FitMatchWearFit, width: Double, comfort: FitMatchWearComfort = .good) -> FitMatchTasteProfile.Garment {
        .init(id: UUID(), category: "상의", type: "tee", comfort: comfort, fit: fit,
              measurements: [MeasurementCode.chestWidthPitToPit.rawValue: width])
    }
}

#if FITMATCH_QA
extension FitMatchTasteProfileTests {
    private func insight(_ signals: [Signal]) -> ShoppingInsight {
        .init(profile: .init(garments: [], signals: signals, now: now), revision: UUID(),
              signals: signals, feedback: nil, now: now)
    }

    @Test func independentInterestRequiresDistinctEvidence() {
        let target = Traits.from(sampleProducts()[6])
        let a = Signal(source: .view, familyID: "1", traits: target, at: now, repeats: 4)
        let automatic = Signal(source: .comparison, familyID: "1", traits: target, at: now, automatic: true)
        let direct = Signal(source: .comparison, familyID: "1", traits: target, at: now)
        let b = Signal(source: .view, familyID: "2", traits: target, at: now)
        #expect(insight([a]).question == nil)
        #expect(insight([a]).visits == 4)
        #expect(insight([a,automatic]).question == nil)
        #expect(insight([a,direct]).question?.type == "down")
        #expect(insight([a,b]).views == 2)
        #expect(insight([a,b]).question?.type == "down")
        #expect(insight([a]).fact == "최근 다운재킷을 살펴봤어요.")
    }

    @Test func longOwnershipAndRecentTypesAreIndependent() {
        let products = sampleProducts()
        let blazer = item("b",.musinsa,"블레이저",.outer, kind:"jacket")
        var signals = (0..<7).map { Signal(source: .owned,familyID: "j\($0)",traits:.from(products[0]),at:now) }
        signals += (0..<3).map { Signal(source:.view,familyID:"s\($0)",traits:.from(products[3]),at:now) }
        signals += (0..<2).map { Signal(source:.view,familyID:"b\($0)",traits:.from(blazer),at:now) }
        let snapshot = insight(signals)
        #expect(snapshot.longTypes["denim"] == 7)
        #expect(snapshot.recentTypes == ["slacks":3,"blazer":2])
        #expect(snapshot.question?.type == "slacks")
        #expect(Traits.from(products[0]).designFit == "wide")
    }

    @Test func feedbackReranksOnlyMatchingProductsAndResetRestoresOrder() throws {
        let items = sampleProducts()
        let slacks = ShoppingTarget(category: .bottom, type: "slacks")
        let profile = ShoppingAggregate(owned: ["denim":7], activity: ["slacks":3,"blazer":2])
        let analysis = try #require(ShoppingAggregate.simulate(sparse: false))
        func rank(_ target: ShoppingTarget?, shop: Shop? = nil) -> FitMatchDiscovery.Ranking {
            FitMatchDiscovery.personalizedRanking(items: items, signals: [], shop: shop, now: now,
                                                  feedback: target, analysis: analysis, aggregate: profile)
        }
        let base = FitMatchDiscovery.personalizedRanking(items: items, signals: [], now: now)
        let choice = rank(slacks)
        #expect(choice.scores.first?.id == "slacks")
        #expect(choice.scores.allSatisfy { $0.aiDelta == 0 && $0.feedbackDelta == ($0.id == "slacks" ? 0.10 : 0) })
        #expect(rank(.init(category:.bottom,type:nil)).scores.first?.feedbackDelta == 0.04)
        #expect(rank(slacks, shop:.zara).scores.allSatisfy { $0.feedbackDelta == 0 && $0.pick.item.shop == .zara })
        let reset = FitMatchDiscovery.personalizedRanking(items: items, signals: [], now: now, feedback: nil)
        #expect(base.scores.map(\.id) == reset.scores.map(\.id))
        #expect(rank(nil).scores.first?.aiDelta == 0.03)
        let repeated = FitMatchDiscovery.personalizedRanking(items:items,signals:[signal(items[3],.view)],now:now,analysis:analysis,aggregate: .init(owned:[:],activity:["slacks":1]))
        #expect(repeated.scores.allSatisfy { $0.aiDelta == 0 })
    }
    @Test func shadowRequiresFreshConsentAndValidatedEvidence() throws {
        let input = ShoppingAggregate(owned: ["denim":7, "private-label":1], activity: ["slacks":3,"blazer":2])
        let answer = try #require(ShoppingAggregate.simulate(sparse: false))
        #expect(input.validate(answer) == answer)
        #expect(answer.explanation.contains("슬랙스"))
        #expect(ShoppingAggregate.simulate(sparse: true)?.abstain == true)
        #expect(input.validate(.init(longTerm:"denim",recentIntent:"slacks",evidence:["L1","R2"],abstain:false)) == nil)
        #expect(input.validate(.init(longTerm:nil,recentIntent:"down",evidence:["R1"],abstain:false)) == nil)
        #expect(!ShoppingAggregate(owned: ["denim":1],activity:[:], fits:[.over:2,.regular:2]).sufficient)
        #expect(input.validate(.init(preferredFit:"over",longTerm:nil,recentIntent:nil,evidence:["F1"],abstain:true)) == nil)
        let data = try JSONEncoder().encode(ShoppingShadow.Request(profile: input))
        #expect(!String(decoding: data, as: UTF8.self).contains("private"))
    }

    @Test func verifiedInterestMovesTiedProductButNotSingleOrConflictingSignals() throws {
        let denim = item("a",.uniqlo,"청바지",.bottom,kind:"pants")
        let slacks = item("b",.uniqlo,"슬랙스",.bottom,kind:"pants")
        let views: [Signal] = [denim,denim,slacks,slacks].enumerated().map { i, item in
            .init(source:.comparison,familyID:"history-\(i)",traits:.from(item),at:now)
        }
        let input = insight(views).aggregate
        let answer = ShoppingAggregate.Answer(longTerm:nil,recentIntent:"slacks",evidence:["R2"],abstain:false)
        #expect(input.validate(answer) != nil)
        let items = [denim,slacks]
        let rules = FitMatchDiscovery.personalizedRanking(items:items,signals:views,now:now)
        let live = FitMatchDiscovery.personalizedRanking(items:items,signals:views,now:now,analysis:answer,aggregate:input)
        #expect(rules.scores.map(\.id) == ["a","b"])
        #expect(live.scores.map(\.id) == ["b","a"])
        #expect(live.scores.first?.pick.reason?.hasPrefix("AI") == true)
        let single = ShoppingAggregate(owned:[:],activity:["slacks":2])
        let one = ShoppingAggregate.Answer(longTerm:nil,recentIntent:"slacks",evidence:["R1"],abstain:false)
        let plain = FitMatchDiscovery.personalizedRanking(items:items,signals:Array(views.suffix(2)),now:now,analysis:one,aggregate:single)
        #expect(plain.scores.allSatisfy { $0.aiDelta == 0 })
        let explicit = FitMatchDiscovery.personalizedRanking(items:items,signals:views,now:now,
            feedback:.init(category:.bottom,type:"denim"),analysis:answer,aggregate:input)
        #expect(explicit.scores.first?.id == "a")
        #expect(explicit.scores.allSatisfy { $0.aiDelta == 0 })
    }

    @Test func consentCacheAndWithdrawalProtectLiveInterpretation() async throws {
        let journal = FitMatchAIDiagnostics()
        let owner = UUID(), other = UUID()
        journal.activate(owner)
        let input = ShoppingAggregate(owned:["denim":4],activity:["slacks":2],fits:[.regular:3,.over:2])
        let expiry = Date.now.addingTimeInterval(7200).ISO8601Format(Date.ISO8601FormatStyle(includingFractionalSeconds:true))
        @MainActor final class Transport {
            var attempts = 0
            var offline = false
        }
        let transport = Transport()
        let storage = try #require(UserDefaults(suiteName: "test.intent." + UUID().uuidString))
        let service = ShoppingShadow(defaults:storage,journal:journal,consentRPC:{ op, _ in
            if transport.offline { throw URLError(.notConnectedToInternet) }
            return .init(version:ShoppingShadow.version,until:op == .grant ? expiry : nil)
        },invoke:{ request, _ in
            transport.attempts += 1
            #expect(request.profile.fit?.first?.fit == "regular")
            return (Data("""
            {"action":"shopping_intent_v1","mode":"live","preferredFit":"regular","longTerm":"denim","recentIntent":"slacks",
             "evidence":["L1","R1","F1"],"abstain":false,"validUntil":"\(expiry)",
             "meta":{"elapsed_ms":60,"provider":"openai","cache":"miss","outcome":"success","provider_attempted":true,
             "provider_responded":true,"usage_recorded":true,"upstream_http":200}}
            """.utf8),200)
        })
        await service.update(.status,owner:owner,input:input)
        #expect(transport.attempts == 0)
        await service.update(.grant,owner:owner,input:input)
        await service.update(.status,owner:owner,input:input)
        #expect(transport.attempts == 1)
        #expect(journal.events.first?.verifiedAI == true)
        #expect(service.answer(owner:owner,input:input,now:.now)?.preferredFit == "regular")
        #expect(service.answer(owner:owner,input:input,now:.now.addingTimeInterval(7201)) == nil)
        #expect(service.answer(owner:other,input:input,now:.now) == nil)
        let edited = ShoppingAggregate(owned:[:],activity:["slacks":2])
        #expect(service.answer(owner:owner,input:edited,now:.now) == nil)
        await service.update(.status,owner:owner,input:edited)
        #expect(service.answer(owner:owner,input:input,now:.now) == nil)
        #expect(transport.attempts == 1)
        transport.offline = true
        await service.update(.revoke,owner:owner,input:edited)
        #expect(service.pending(owner) && !service.enabled(owner))
        transport.offline = false
        await service.update(.revoke,owner:owner,input:edited)
        #expect(!service.pending(owner) && !service.enabled(owner))
        journal.activate(other)
        #expect(service.answer(owner:owner,input:input,now:.now) == nil)
    }

    @Test func verifiedWearingFitMustAlsoExistInTargetCategory() {
        let products = sampleProducts()
        let answer = ShoppingAggregate.Answer(preferredFit:"regular",longTerm:nil,recentIntent:"slacks",evidence:["R1","F1"],abstain:false)
        let profile = ShoppingAggregate(owned:[:],activity:["slacks":3],fits:[.regular:2])
        func delta(_ index: Int) -> Double? {
            let signals = [signal(products[index],.goodFit,fit:.regular),signal(products[3],.view)]
            return FitMatchDiscovery.personalizedRanking(items:products,signals:signals,now:now,
                analysis:answer,aggregate:profile).scores.first { $0.id == "slacks" }?.aiDelta
        }
        #expect(delta(2) == 0)
        #expect(delta(3) == 0.03)
    }

    @Test func invalidAndInterruptedInterpretationsCannotReachTheFeed() async {
        let owner = UUID(), journal = FitMatchAIDiagnostics()
        journal.activate(owner)
        let input = ShoppingAggregate(owned:["denim":5],activity:["slacks":3])
        let expiry = Date.now.addingTimeInterval(3600).ISO8601Format()
        for scenario in ["mock","foreign","network","late","invalid"] {
            let service = ShoppingShadow(journal:journal,consentRPC:{ _,_ in
                .init(version:ShoppingShadow.version,until:expiry)
            },invoke:{ _,_ in
                if scenario == "network" { throw URLError(.timedOut) }
                if scenario == "late" { journal.activate(nil); journal.activate(owner) }
                if scenario == "invalid" { return (Data(),200) }
                return (Data("""
                {"action":"shopping_intent_v1","mode":"live","longTerm":"denim","recentIntent":"slacks",
                 "evidence":["L1","\(scenario == "foreign" ? "R3" : "R1")"],"abstain":false,"validUntil":"\(expiry)",
                 "meta":{"mock":\(scenario == "mock"),"elapsed_ms":20,"provider":"openai","cache":"hit","outcome":"success",
                 "provider_attempted":false,"provider_responded":false,"usage_recorded":true}}
                """.utf8),200)
            })
            await service.update(.grant,owner:owner,input:input)
            #expect(service.answer(owner:owner,input:input,now:.now) == nil)
            #expect(journal.events.first?.verifiedAI != true)
        }
    }
}
#endif
