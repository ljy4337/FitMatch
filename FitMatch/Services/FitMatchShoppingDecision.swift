import Foundation
#if FITMATCH_QA
import Supabase

/// Versioned per account on this device. A changed disclosure or purpose
/// needs a new policy version and a fresh choice.
enum FitMatchSizeAIConsent {
    static let disclosure = "옷 종류, 부위별 치수 차이와 비교 기준, 옷의 수와 착용감 집계를 OpenAI로 보내요. 계정 정보, 상품명, 옷의 원본 치수는 보내지 않아요."

    private static func key(_ owner: UUID) -> String { "fitmatch.sizeAIConsent.v1.\(owner.uuidString)" }

    static func choice(for owner: UUID, defaults: UserDefaults = .standard) -> Bool? {
        defaults.object(forKey: key(owner)) as? Bool
    }

    static func save(_ allowed: Bool, for owner: UUID, defaults: UserDefaults = .standard) {
        defaults.set(allowed, forKey: key(owner))
    }

    static func clear(for owner: UUID, defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key(owner))
    }
}
#endif

/// Short-lived state. The choice and the one-tap answer can only refer to
/// the request that produced the plan, never the next item or another user.
struct FitMatchShoppingDecision {
    typealias Plan = FitMatchSizeAdvice.Plan
    typealias Pick = FitMatchSizeAdvice.Pick
    enum Origin: String {
        case openAI = "OpenAI · 사이즈 판단"
        case product = "외부 AI · 상품 특성 + 기기 실측 계산"
        case rules = "실측 계산"
    }
    let plan: Plan
    private(set) var action: FitMatchSizeAdvice.Action
    var origin = Origin.rules
    private(set) var hold = false
    private(set) var tryOn = false
    var modelResult = ""
    var event: UUID?
    #if FITMATCH_QA
    var sizeEvent: FitMatchAIDiagnostics.Event?
    #endif
    private(set) var answered = false
    var pick: Pick? {
        guard case .suggest(let value) = action else { return nil }
        return value
    }
    func belongs(to value: PersonalSizeSnapshot) -> Bool {
        plan.snapshot.requestId == value.requestId && plan.snapshot.ownerId == value.ownerId &&
        plan.snapshot.variantId == value.variantId && plan.snapshot.productId == value.productId
    }
    mutating func answer(_ id: UUID, for snapshot: PersonalSizeSnapshot) {
        guard !answered, case .ask = action, belongs(to: snapshot),
              let pick = plan.resolve(id) else { return }
        answered = true
        action = .suggest(pick)
    }
    var trace: String {
        func verdict(_ action: FitMatchSizeAdvice.Action) -> String {
            switch action {
            case .suggest(let chosen): return chosen.size.label
            case .ask(let question): return "한 번 질문 · \(question.answers.count)가지"
            case .recover: return "실측 보완 안내"
            }
        }
        let detail = pick?.selectedAxis.map { " · \($0.title) \($0.delta.cm)cm" } ?? ""
        let options = plan.options.map { $0.size.label }.joined(separator: ", ")
        return [
            origin.rawValue, modelResult, "쇼핑 비서 정책 v1 · 옷장 \(plan.snapshot.garments.count)벌",
            "AI 미사용 시 \(verdict(plan.fallback))",
            options.isEmpty ? "" : "허용 후보 \(options)",
            tryOn ? "현재 화면 시착 후보" : hold ? "현재 화면 구매 보류" : "현재 화면 \(verdict(action))\(detail)",
            pick.map { "근거 의류 \($0.items.count)벌 · " + $0.axes.map { "\($0.title) \($0.delta.cm)cm (가중치 \($0.weight.cm))" }.joined(separator: ", ") } ?? "",
            answered ? "이번 상품에서만 답변 1회 반영" : "",
            plan.usedFeedback ? "구매 후 착용감 반영" : ""
        ].filter { !$0.isEmpty }.joined(separator: "\n")
    }

    init(plan: Plan, reason: String = "") {
        self.plan = plan
        action = plan.fallback
        modelResult = reason
    }

    /// The order is part of the request. Only indices into this exact table
    /// can be accepted. No labels, identifiers, URLs, raw sizes or free text.
    struct Request: Encodable {
        struct Axis: Encodable {
            let code: String
            let delta, step, weight: Double
            let near: Int
        }
        struct Option: Encodable {
            let axes: [Axis]
            let count, good: Int
        }
        let action = "size_decision_v1"
        let consent: Bool
        let guidance: Bool?
        let group: String
        let options: [Option]
    }

    static func candidates(_ original: Plan, stock: (UUID) -> FitMatchDiscovery.Stock) -> Plan? {
        let snapshot = original.snapshot
        guard !original.options.isEmpty, !original.usedFeedback, snapshot.status != .largeDifference,
              (try? snapshot.validate(owner: snapshot.ownerId)) != nil else { return nil }
        var plan = original
        // A scored server selection is a receipt and a fallback. Rebuild all
        // comparable options using exactly its approved cohort and axes.
        if snapshot.status.offersSize {
            guard let guide = FitMatchSizeGuide(snapshot, decision: Self(plan: original)),
                  guide.choice.id == snapshot.selectedSizeId else { return nil }
            plan.options = guide.table
        }
        plan.options.removeAll { row in
            let status = stock(row.id)
            return status == .soldOut || status == .stopped
        }
        guard (1...12).contains(plan.options.count), let first = plan.options.first,
              (1...8).contains(first.axes.count), (1...1000).contains(first.items.count),
              Set(plan.options.map(\.id)).count == plan.options.count,
              plan.options.allSatisfy({ row in
                  row.items.map(\.id) == first.items.map(\.id) &&
                  row.axes.map(\.code) == first.axes.map(\.code) && row.axes.allSatisfy {
                      abs($0.delta) <= 300 && $0.step > 0 && $0.step <= 100 && $0.weight > 0 && $0.weight <= 20
                  }
              }) else { return nil }
        return plan
    }

    static func request(_ plan: Plan, consent: Bool, guidance: Bool? = nil) -> Request? {
        guard consent, !plan.options.isEmpty else { return nil }
        return Request(consent: consent, guidance: guidance, group: plan.snapshot.groupCode, options: plan.options.map { pick in
            let axes = pick.axes.map { axis in
                let near = pick.items.filter { item in
                    item.measurements.contains {
                        $0.sizeId == pick.id && $0.code == axis.code && abs($0.owned - axis.target) <= axis.step
                    }
                }.count
                return Request.Axis(code: axis.code, delta: (axis.delta * 100).rounded() / 100,
                                    step: axis.step, weight: axis.weight, near: near)
            }
            return Request.Option(axes: axes, count: pick.items.count,
                                  good: pick.items.filter { $0.comfort == .good }.count)
        })
    }

    static func validated(_ plan: Plan, option: Int, observation: Int, hold: Bool = false, tryOn: Bool = false) -> Self? {
        guard !tryOn || hold else { return nil }
        guard (1...12).contains(option), (1...8).contains(observation),
              plan.options.indices.contains(option - 1) else { return nil }
        var candidate = plan.options[option - 1]
        guard candidate.axes.indices.contains(observation - 1),
              plan.snapshot.sizes.contains(where: { $0.id == candidate.id && $0.label == candidate.size.label })
        else { return nil }
        // A choice that loses on every measured axis cannot be justified
        // by this payload. A hold can still point to that row for inspection.
        if !hold, plan.options.contains(where: { other in
            other.id != candidate.id && other.distance < candidate.distance &&
            other.axes.map(\.code) == candidate.axes.map(\.code) &&
            zip(other.axes, candidate.axes).allSatisfy { abs($0.delta) <= abs($1.delta) }
        }) { return nil }
        let axis = candidate.axes[observation - 1]
        candidate.focus = axis.code
        var decision = Self(plan: plan)
        decision.action = .suggest(candidate)
        decision.hold = hold
        decision.tryOn = tryOn
        decision.origin = .openAI
        decision.modelResult = "후보 \(option) · 근거 \(observation) · \(axis.title)"
        guard let guide = FitMatchSizeGuide(plan.snapshot, decision: decision) else { return nil }
        if tryOn && guide.tryOnTradeoff(excluding: Set(guide.table.map(\.id)).subtracting(plan.options.map(\.id))) == nil {
            decision.tryOn = false
        }
        return decision
    }

    static func publicFocus(_ context: FitMatchAI.GarmentContext, plan: Plan, event: UUID?) -> Self? {
        guard context.applies(to: plan.snapshot.groupCode) else { return nil }
        for code in context.focus {
            guard let pick = plan.focused(code) else { continue }
            var result = Self(plan: plan)
            result.action = .suggest(pick)
            result.origin = .product
            result.modelResult = "공개 상품 분류 \(context.kind) · 우선 부위 \(code)"
            result.event = event
            return result
        }
        return nil
    }

    #if FITMATCH_QA
    private struct Response: Decodable {
        let action: String
        let option, observation: Int
        let hold: Bool
        let tryOn: Bool?
        let meta: FitMatchAIDiagnostics.Meta
    }

    static func decoded(_ data: Data, status: Int, plan: Plan, started: Date = .now) -> Self? {
        guard status == 200, let result = try? PersonalSizeService.decode(Response.self, data: data),
              result.action == "size_decision_v1", result.meta.outcome == "success",
              result.meta.provider == "openai", result.meta.mock != true,
              result.meta.cache == "none", result.meta.providerAttempted, result.meta.providerResponded,
              let http = result.meta.upstreamHttp, (200...299).contains(http) else { return nil }
        guard var decision = validated(plan, option: result.option, observation: result.observation, hold: result.hold, tryOn: result.tryOn == true)
        else { return nil }
        decision.sizeEvent = FitMatchAIDiagnostics.Event(
            started: started, feature: .sizing, edgeStatus: status,
            roundTrip: Int(max(0, Date().timeIntervalSince(started)) * 1000),
            meta: result.meta, failure: nil, output: decision.modelResult,
            applied: decision.tryOn ? "시착 후보" : (decision.hold ? "구매 보류" : "사이즈 선택 반영"))
        return decision
    }

    @MainActor
    static func evaluate(_ plan: Plan, consent: Bool) async -> Self {
        let owner = plan.snapshot.ownerId
        guard FitMatchAIDiagnostics.available, let client = FitMatchSupabaseClientProvider.shared,
              let body = request(plan, consent: consent, guidance: true) else { return Self(plan: plan) }
        return await bounded(plan) {
            let start = Date()
            do {
                let session = try await client.auth.session
                guard session.user.id == owner, !session.user.isAnonymous,
                      FitMatchSizeAIConsent.choice(for: owner) == true else { return Self(plan: plan) }
                try Task.checkCancellation()
                let wire: (Data, Int) = try await client.functions.invoke("fitmatch-advice",
                    options: FunctionInvokeOptions(body: body)) { data, response in (data, response.statusCode) }
                try Task.checkCancellation()
                if client.auth.currentUser?.id == owner,
                   FitMatchSizeAIConsent.choice(for: owner) == true,
                   let decision = decoded(wire.0, status: wire.1, plan: plan, started: start) {
                    return decision
                }
            } catch { /* The original validated plan remains available. */ }
            return Self(plan: plan, reason: "OpenAI 응답 확인 실패 · 실측 계산")
        }
    }
    #endif

    /// The underlying provider may ignore cancellation. A late result must
    /// never replace a question, change a visible size or delay direct comparison.
    static func bounded(_ plan: Plan, deadline: Duration = .seconds(6),
                        run: @escaping @MainActor () async -> Self) async -> Self {
        let (stream, channel) = AsyncStream<Self>.makeStream(bufferingPolicy: .bufferingOldest(1))
        let analysis = Task { @MainActor in
            let result = await run()
            if !Task.isCancelled { channel.yield(result) }
        }
        let timer = Task { @MainActor in
            do { try await Task.sleep(for: deadline) } catch { return }
            channel.finish()
        }
        defer { timer.cancel(); analysis.cancel(); channel.finish() }
        for await result in stream { return result }
        return Self(plan: plan, reason: "분석 시간 초과 또는 취소 · 실측으로 대체")
    }
}
