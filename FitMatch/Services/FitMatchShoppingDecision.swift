import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Short-lived state. The choice and the one-tap answer can only refer to
/// the request that produced the plan, never the next item or another user.
struct FitMatchShoppingDecision {
    typealias Plan = FitMatchSizeAdvice.Plan
    typealias Pick = FitMatchSizeAdvice.Pick
    enum Origin: String {
        case device = "Apple Intelligence · 기기 분석"
        case product = "외부 AI · 상품 특성 + 기기 실측 계산"
        case rules = "실측 계산"
    }
    let plan: Plan
    private(set) var action: FitMatchSizeAdvice.Action
    var origin = Origin.rules
    var modelResult = ""
    var event: UUID?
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
            "현재 화면 \(verdict(action))\(detail)",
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

    /// No names, free text, identifiers or user-provided labels enter a model.
    /// Only the built-in device model receives these bounded comparisons.
    static func prompt(_ plan: Plan) -> String {
        let s = plan.snapshot
        var lines = ["Garment group \(s.groupCode). A tops B outerwear C pants D skirts E dresses F innerwear G homewear."]
        for (index, pick) in plan.options.prefix(8).enumerated() {
            let good = pick.items.filter { $0.comfort == .good }.count
            let fits = FitMatchWearFit.allCases.map { fit in
                "\(fit.rawValue)=\(pick.items.filter { $0.fit == fit }.count)"
            }
            lines.append("Option \(index + 1), garments \(pick.items.count), good \(good), \(fits.joined(separator: " ")).")
            for (i, axis) in pick.axes.prefix(8).enumerated() {
                let observations = pick.items.compactMap { garment in
                    garment.measurements.first { $0.sizeId == pick.id && $0.code == axis.code }?.owned
                }
                let near = observations.filter { abs($0 - axis.target) <= axis.step }.count
                lines.append("\(i + 1) \(axis.code): gap \(axis.delta.cm)cm, weight \(axis.weight.cm), within step \(near), risk \(axis.risk)")
            }
        }
        return lines.joined(separator: "\n")
    }

    static func validated(_ plan: Plan, option: Int, observation: Int) -> Self? {
        guard (1...8).contains(option), (1...8).contains(observation),
              plan.options.indices.contains(option - 1) else { return nil }
        var candidate = plan.options[option - 1]
        guard candidate.axes.indices.contains(observation - 1),
              plan.snapshot.sizes.contains(where: { $0.id == candidate.id && $0.label == candidate.size.label })
        else { return nil }
        let axis = candidate.axes[observation - 1]
        candidate.focus = axis.code
        var decision = Self(plan: plan)
        decision.action = .suggest(candidate)
        decision.origin = .device
        decision.modelResult = "후보 \(option) · 근거 \(observation) · \(axis.title)"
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

    #if canImport(FoundationModels)
    @available(iOS 26.0, *)
    @Generable
    struct Choice {
        @Guide(description: "One-based option number from the supplied table.", .range(1...8))
        var option: Int
        @Guide(description: "One-based observation number within that option.", .range(1...8))
        var observation: Int
    }
    #endif

    static func evaluate(_ plan: Plan, publicRows: [FitMatchAI.Row]) async -> Self {
        guard !plan.options.isEmpty, plan.options.count <= 8,
              plan.options.allSatisfy({ !$0.axes.isEmpty }) else {
            return Self(plan: plan, reason: "추가 AI 판단 없이 검증된 조건 적용")
        }
        return await bounded(plan) {
            #if canImport(FoundationModels)
            if #available(iOS 26.0, *), SystemLanguageModel.default.isAvailable {
                let session = LanguageModelSession(instructions: """
                    Act as a clothing shopping assistant. Choose one listed option that best fits the actual wardrobe.
                    Gaps are candidate minus wardrobe in cm. Prefer agreement across garments, then minimize risks
                    and high-weight gaps, especially restricted waist/hip for trousers and chest for outerwear.
                    A missing rating is unknown. Oversized fit can be intentional. Do not invent body measurements.
                    Pick the most important risk or differentiating observation within the chosen option.
                    """)
                do {
                    let response = try await session.respond(to: Prompt(prompt(plan)), generating: Choice.self,
                        options: GenerationOptions(sampling: .greedy, maximumResponseTokens: 64))
                    if let pick = validated(plan, option: response.content.option, observation: response.content.observation) {
                        return pick
                    }
                    return Self(plan: plan, reason: "기기 AI가 범위 밖의 번호를 반환해 실측으로 대체")
                } catch {
                    return Self(plan: plan, reason: "기기 AI 응답 실패 · 실측으로 대체")
                }
            }
            #endif
            // Same public product-only contract as the previous QA build.
            // No wardrobe, prior purchases, option scores or answers leave the device.
            guard !publicRows.isEmpty, !Task.isCancelled else {
                return Self(plan: plan, reason: "기기 AI 및 공개 상품 분석 미사용")
            }
            do {
                #if FITMATCH_QA
                guard FitMatchAIDiagnostics.available else { return Self(plan: plan) }
                let r = try await FitMatchAIDiagnostics.shared.call(.garment, owner: plan.snapshot.ownerId,
                                                                  rows: publicRows, request: plan.snapshot.requestId)
                if r.event.verifiedAI, let context = r.context,
                   let result = publicFocus(context, plan: plan, event: r.event.id) { return result }
                #else
                let context = try await FitMatchAI.garmentContext(rows: publicRows, owner: plan.snapshot.ownerId)
                if let result = publicFocus(context, plan: plan, event: nil) { return result }
                #endif
                return Self(plan: plan, reason: "상품 분석과 일치하는 근거 없음 · 실측으로 대체")
            } catch {
                return Self(plan: plan, reason: "상품 분석 실패 · 실측으로 대체")
            }
        }
    }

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
