#if FITMATCH_QA
import Foundation
import Testing
@testable import FitMatch

@MainActor
struct FitMatchAIDiagnosticTests {
    typealias Journal = FitMatchAIDiagnostics
    private let rows = [FitMatchAI.Row(label: "총장", value: 1), .init(label: "어깨너비", value: -2),
                        .init(label: "가슴단면", value: -3)]
    private func decode(_ raw: String, _ status: Int = 200, _ feature: Journal.Feature = .compare) -> Journal.Result {
        Journal.decode(Data(raw.utf8), status: status, feature: feature, rows: rows, started: .now)
    }

    @Test func skipUnusableCatalogCallsButAllowUnknownPublicStyles() throws {
        let catalog = FitMatchDiscoveryCatalog.initial
        // Preserve the original cohort and audit the additional two shops separately.
        let withoutStyle = catalog.filter { $0.features.style == nil }
        #expect(withoutStyle.filter { $0.shop != .topTen && $0.shop != .andar }.count == 45)
        for shop in [FitMatchDiscovery.Shop.topTen, .andar] {
            let added = withoutStyle.filter { $0.shop == shop }
            #expect(added.count == 4)
            #expect(added.allSatisfy { !FitMatchDiscoveryCatalogAI.needsAutomaticClassification($0) })
        }
        // The SSF title contains 에센셜, a public cue allowed by the Edge styleCues policy.
        // Eligibility alone must not assign any unknown style.
        let candidates = catalog.filter(FitMatchDiscoveryCatalogAI.needsAutomaticClassification)
        #expect(candidates.map(\.id) == ["GM0025121591698"])
        let denim = try #require(candidates.first)
        #expect(denim.name.contains("에센셜"))
        #expect(FitMatchDiscovery.ShoppingTraits.from(denim).style == nil)
        #expect(catalog.filter { $0.shop != .eightSeconds }.allSatisfy {
            !FitMatchDiscoveryCatalogAI.needsAutomaticClassification($0)
        })
        let original = try #require(catalog.first)
        var item = FitMatchDiscovery.Item(id: original.id, familyID: original.familyID, shop: original.shop,
            name: "테니스 요가 재킷", brand: original.brand, url: original.url, imageURL: nil,
            category: .outer, features: .init(kind: "jacket"), price: nil, stock: .unknown, checkedAt: nil)
        #expect(FitMatchDiscoveryCatalogAI.needsAutomaticClassification(item))
        item.features.style = "sport"
        #expect(!FitMatchDiscoveryCatalogAI.needsAutomaticClassification(item))
        let skip = Journal.Event(started: .now, feature: .catalog, edgeStatus: nil, roundTrip: 0,
                                meta: nil, failure: nil, output: "", skipped: true)
        #expect(skip.source == "외부 미호출")
    }

    @Test func modelAndFreshUsageEvidenceAreRequiredForAStandardEstimate() throws {
        let data = #"{"action":"compare","indices":[2,1],"meta":{"provider":"openai","requested_model":"gpt-6-luna","response_model":"gpt-6-luna","upstream_http":200,"elapsed_ms":33,"cache":"miss","outcome":"success","provider_attempted":true,"provider_responded":true,"input_tokens":355,"output_tokens":30,"usage_recorded":true}}"#
        let usd = try #require(decode(data).event.meta?.standardTextUSD)
        #expect(abs(usd - 0.0000505) < 0.000000001)
        for (from, to) in [("miss", "hit"), ("gpt-6-luna", "other"), ("355", "null"), ("200", "429")] {
            let meta = try #require(decode(data.replacingOccurrences(of: from, with: to)).event.meta)
            #expect(meta.standardTextUSD == nil)
        }
    }

    @Test func evidenceAndRenderedMeasurementsAreDistinct() throws {
        let result = decode(#"{"action":"compare","indices":[2,1],"meta":{"provider":"openai","requested_model":"gpt-5.4-mini","response_model":"gpt-5.4-mini","upstream_http":200,"elapsed_ms":33,"cache":"none","outcome":"success","provider_attempted":true,"provider_responded":true,"input_tokens":63,"output_tokens":14,"usage_recorded":true}}"#)
        let log = Journal(), owner = UUID()
        log.activate(owner)
        log.add(result.event, for: owner)
        #expect(result.event.source == "AI 응답 검증 완료")
        #expect(result.event.meta?.inputTokens == 63)
        #expect(result.event.meta?.upstreamHttp == 200)
        #expect(log.events.first?.applied == nil)
        let rendered = FitMatchAI.render(result.indices, .init(action: "compare", rows: rows))
        #expect(rendered == ["가슴단면 · 내 옷보다 3.0cm 작아요", "어깨너비 · 내 옷보다 2.0cm 작아요"])
        log.applied(result.event.id, message: rendered.joined())
        #expect(log.events.first?.effect == rendered.joined())
        let fallback = decode(#"{"action":"compare","indices":[1,0]}"#)
        #expect(fallback.event.source.contains("미확인"))
    }

    @Test func invalidProviderValuesCannotChangeDecision() {
        for raw in ["", "{", #"{"action":"compare","indices":[0,0]}"#,
                    #"{"action":"compare","indices":[1,3]}"#, #"{"action":"compare","size":"XXL"}"#,
                    #"{"action":"catalog_style","indices":[0,1]}"#] {
            let r = decode(raw)
            #expect(r.event.failure != nil)
            #expect(r.indices.isEmpty)
            #expect(r.event.effect == "기존 실측 결과 유지")
        }
        #expect(decode(#"{"action":"catalog_style","styles":["street","newProduct",null]}"#, 200, .catalog).event.failure == .invalid)
        #expect(decode(#"{"action":"catalog_style","styles":["street","sport"]}"#, 200, .catalog).event.failure == .invalid)
        #expect(decode(#"{"action":"diagnostic_probe","styles":["minimal","classic","sport","street"]}"#, 200, .probe).event.failure == nil)
        #expect(decode(#"{"action":"diagnostic_probe","styles":["classic","minimal","sport","street"]}"#, 200, .probe).event.failure != nil)
    }

    @Test func failureCodesAndServerCacheAreNotFreshSuccess() {
        for (code, error) in [(401, Journal.Failure.session), (429, .limit), (502, .authentication), (500, .http),
                              (502, .network), (502, .timeout), (502, .json), (502, .empty)] {
            let event = decode("{\"error\":\"\(error.rawValue)\"}", code, .catalog).event
            #expect(event.failure == error)
            #expect(event.effect.contains("기존 분류"))
        }
        let hit = decode(#"{"action":"catalog_style","styles":["street",null,"sport"],"meta":{"provider":"openai","elapsed_ms":1,"cache":"hit","outcome":"success","provider_attempted":false,"provider_responded":false,"usage_recorded":true}}"#, 200, .catalog)
        #expect(hit.event.source == "서버 캐시")
        #expect(hit.event.meta?.inputTokens == nil)
        #expect(hit.styles == ["street",nil,"sport"])
    }

    @Test func accountSwitchAndNumericExport() throws {
        let store = Journal(), a = UUID(), b = UUID()
        store.activate(a)
        let r = decode(#"{"action":"compare","indices":[2,1]}"#)
        for _ in 1...35 { store.add(r.event, for: a) }
        store.applied(r.event.id, message: "Do not export")
        #expect(store.events.count == 30)
        let report = store.report(user: a, catalogCount: 11)
        #expect(!report.contains("Do not export") && !report.contains("indices") && !report.contains(a.uuidString))
        #expect(store.report(user: b, catalogCount: 11).isEmpty)
        store.activate(b)
        store.add(r.event, for: a)
        #expect(store.events.isEmpty)
        #expect(Journal.model("gpt-sk-synthetic") == "미확인")
        #expect(Journal.model("anything else") == "미확인")
        let usage = try PersonalSizeService.decode([Journal.Usage].self, data: Data(#"[{"action":"catalog_style","period":"month","calls":3,"successes":2,"failures":1,"hits":3,"skipped":2,"input_tokens":50,"output_tokens":8,"incomplete":1}]"#.utf8))
        #expect(usage.first?.inputTokens == 50)
        #expect(usage.first?.action == .catalog)
    }
}
#endif

#if FITMATCH_QA
extension FitMatchAIDiagnosticTests {
    @Test func limitDetailsAndBoundaries() {
        for kind in Journal.Limit.allCases {
            let app = kind == .app
            let code = app ? "slow_down" : "provider_limit"
            let response = #"{"error":"\#(code)","meta":{"limit_kind":"\#(kind.rawValue)","retry_after_seconds":30,"elapsed_ms":10,"cache":"none","outcome":"failure","provider_attempted":\#(!app),"provider_responded":\#(!app),"usage_recorded":true}}"#
            let event = decode(response, 429).event
            #expect(event.limit == kind)
            #expect(!event.verifiedAI)
            let log = Journal()
            log.observe(event)
            let at = event.started.addingTimeInterval(Double(event.roundTrip)/1000)
            #expect(log.block(.probe, bypass: true, now: at.addingTimeInterval(29)) != nil)
            #expect(log.block(.probe, bypass: true, now: at.addingTimeInterval(30)) == nil)
            #expect((log.block(.catalog, bypass: true, now: at.addingTimeInterval(31)) != nil) == kind.needsReview)
        }
        #expect(decode(#"{"error":"provider_limit"}"#,429).event.limit == .unknown)
        #expect(decode(#"{"error":"provider_limit","meta":{"limit_kind":"new_code","elapsed_ms":1,"cache":"none","outcome":"failure","provider_attempted":true,"provider_responded":true,"usage_recorded":true}}"#,429).event.limit == .unknown)
    }

    @Test func identicalRequestsJoinAndOwnerClearsRestrictions() async throws {
        let log = Journal(), owner = UUID()
        log.activate(owner)
        let key = FitMatchAI.Request(action: "compare", rows: rows)
        var calls = 0
        let tasks = (0..<3).map { _ in
            Task { @MainActor in
                try await log.coalesce(key) {
                    calls += 1
                    try await Task.sleep(for: .milliseconds(50))
                    return decode(#"{"error":"provider_limit"}"#,429)
                }
            }
        }
        for task in tasks { log.observe(try await task.value.event) }
        #expect(calls == 1)
        #expect(log.block(.catalog, bypass: true) != nil)
        log.activate(UUID())
        #expect(log.block(.catalog, bypass: true) == nil)
    }
}
#endif
