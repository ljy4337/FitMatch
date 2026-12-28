#if FITMATCH_QA
import Combine
import Foundation
import Supabase

/// A short-lived, single-session journal. Never hold a raw HTTP response,
/// credentials, raw prompts or account attributes in a diagnostic event.
@MainActor
final class FitMatchAIDiagnostics: ObservableObject {
    // Nothing asynchronous to tear down. Avoid the Intel simulator's
    // crashing MainActor back-deployment thunk when a local journal goes away.
    nonisolated deinit {}

    static let shared = FitMatchAIDiagnostics()
    static var available: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-fitmatchUITesting") { return true }
        #endif
        return FitMatchSupabaseConfiguration.live()?.url.host == "hnkplvyegonlhumlejst.supabase.co"
    }

    enum Feature: String, Codable, CaseIterable {
        case intent = "shopping_intent_v1"
        case garment = "garment_context", compare, catalog = "catalog_style", probe = "diagnostic_probe", legacy = "recommend"
        var title: String {
            switch self {
            case .intent: "쇼핑 관심사"
            case .garment: "자동 추천 · 옷장 브리핑"
            case .compare: "직접 비교"
            case .catalog: "상품 스타일"
            case .probe: "연결 테스트"
            case .legacy: "이전 상품 추천"
            }
        }
    }

    struct Usage: Decodable {
        let action: Feature
        let period: String
        let calls, successes, failures, hits, skipped, inputTokens, outputTokens, incomplete: Int
    }

    enum Limit: String, CaseIterable {
        case rate = "rate_limit", quota, credit = "credit_balance", organization = "organization_budget"
        case key = "key_budget", project = "project_budget", unknown = "unknown_429", app = "app_limit"
        var needsReview: Bool { ![.rate, .app, .unknown].contains(self) }
        var message: String {
            switch self {
            case .rate: "외부 요청이 일시적으로 제한됐어요."
            case .quota: "관리자가 API 사용 한도를 확인해야 해요."
            case .credit: "관리자가 API 크레딧 잔액을 확인해야 해요."
            case .organization: "관리자가 조직 사용 한도를 확인해야 해요."
            case .project: "관리자가 프로젝트 사용 한도를 확인해야 해요."
            case .key: "관리자가 API 키 사용 한도를 확인해야 해요."
            case .unknown: "외부 429의 상세 원인을 확인하지 못했어요."
            case .app: "핏매치 요청 횟수 제한이에요. 외부 AI는 호출하지 않았어요."
            }
        }
    }

    struct Meta: Decodable {
        var limitKind: String?
        var retryAfterSeconds: Int?
        var traceId: String?
        var coalesced: Bool?
        var mock: Bool?

        let provider, requestedModel, responseModel: String?
        let upstreamHttp, inputTokens, outputTokens: Int?
        let elapsedMs: Int
        let cache, outcome: String
        let errorCode: String?
        let providerAttempted, providerResponded, usageRecorded: Bool

        // GPT-6 Luna standard text rate, 2026-12-28. Gross estimate only.
        // Aggregate RPC rows lack the response model and billing tier.
        var standardTextUSD: Double? {
            guard mock != true, coalesced != true, providerAttempted, providerResponded,
                  provider == "openai", responseModel == "gpt-6-luna", outcome == "success",
                  let http = upstreamHttp, (200..<300).contains(http),
                  ["none", "miss", "bypass"].contains(cache),
                  let inputTokens, (0...272_000).contains(inputTokens),
                  let outputTokens, outputTokens >= 0 else { return nil }
            return (Double(inputTokens) * 0.10 + Double(outputTokens) * 0.50) / 1_000_000
        }
    }

    struct Envelope: Decodable {
        let meta: Meta?
        let error: String?
        let action: String?
        let mode: String?
        let subtype: String?
        let lens: String?
        let focus: [String]?
        let styles: [String?]?
        let indices: [Int]?
    }

    enum Failure: String, Error {
        case evidence = "insufficient_evidence"
        case limit = "provider_limit", authentication = "provider_authentication", http = "provider_http"
        case timeout = "provider_timeout", network = "provider_network", empty = "empty_response"
        case json = "invalid_json", invalid = "invalid_response", config = "not_configured"
        case slow = "slow_down", session = "invalid_session", edge = "edge_http", cancelled
    }

    struct Event: Identifiable {
        let id = UUID()
        let started: Date
        let feature: Feature
        let edgeStatus: Int?
        let roundTrip: Int
        let meta: Meta?
        let failure: Failure?
        let output: String
        var applied: String?
        var skipped = false
        var limit: Limit? {
            if skipped { return nil }
            if failure == .slow { return .app }
            guard failure == .limit || (failure != nil && meta?.upstreamHttp == 429) else { return nil }
            let kind = meta?.limitKind.flatMap(Limit.init(rawValue:)) ?? .unknown
            return kind == .app ? .unknown : kind
        }
        var retryAt: Date? {
            guard let limit else { return nil }
            if limit.needsReview && meta?.retryAfterSeconds == nil { return nil }
            let delay = meta?.retryAfterSeconds ?? 60
            guard delay >= 0, delay <= 31_536_000 else { return .distantFuture }
            return started.addingTimeInterval(Double(roundTrip) / 1000 + Double(delay))
        }
        var advice: String? {
            guard let limit else { return nil }
            var text = limit.message
            if let retryAt {
                text += retryAt == .distantFuture ? " 재시도 시각을 관리자에게 확인하세요." :
                    " 재시도 가능 " + retryAt.formatted(date: .abbreviated, time: .standard)
            }
            if limit.needsReview { text += " 설정 확인 후 연결 테스트를 다시 누르세요." }
            return text
        }

        var verifiedAI: Bool {
            guard !skipped, failure == nil, let meta, meta.outcome == "success" else { return false }
            if meta.cache == "hit" { return true }
            guard let code = meta.upstreamHttp else { return false }
            return meta.providerAttempted && meta.providerResponded && (200...299).contains(code)
        }
        var source: String {
            if skipped { return "외부 미호출" }
            if let failure { return "실패 · \(failure.rawValue)" }
            if meta?.coalesced == true { return "동시 요청 결과 공유" }
            if meta?.cache == "hit" { return "서버 캐시" }
            if edgeStatus == nil { return "기기 캐시" }
            if meta?.providerAttempted == true, meta?.providerResponded == true,
               let code = meta?.upstreamHttp, (200...299).contains(code), meta?.outcome == "success" {
                return "AI 응답 검증 완료"
            }
            return "유효한 결과 · 외부 호출 미확인"
        }
        var effect: String {
            if let applied { return applied }
            if feature == .intent { return failure == nil ? "취향 해석 · 순위 반영은 쇼핑 추천에서 확인" : "기존 관심사 유지" }
            if feature == .probe { return "검사용 · 추천에 미반영" }
            if feature == .garment { return failure == nil ? "설명 반영 미확인" : "실측 브리핑으로 대체 · 서버 계산 유지" }
            if failure != nil {
                return feature == .compare ? "기존 실측 결과 유지" : "기존 분류와 유효 캐시로 정렬"
            }
            return feature == .compare ? "화면 반영 미확인" : "분류 결과 수신 · 실제 영향은 순위에서 확인"
        }
    }

    static func publicRows(name: String, category: String?) -> [FitMatchAI.Row] {
        func clean(_ text: String, path: Bool) -> String {
            let pattern = path ? #"[^가-힣a-zA-Z0-9 ·.,()\[\]_&+%~,/>-]"# : #"[^가-힣a-zA-Z0-9 ·.,()\[\]_&+%~,/-]"#
            return text.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let title = clean(name, path: false), path = clean(category ?? "", path: true)
        guard (1...80).contains(title.count), path.count <= 160 else { return [] }
        return [.init(label: title, value: 0), .init(label: path, value: 0)]
    }

    struct GarmentContext {
        let kind: String
        let focus: [String]
        let lens: String?
        private static let lenses: [String: [String]] = [
            "layering": ["chest_width"], "shoulders": ["shoulder_width"],
            "length": ["back_length", "total_length", "inseam"], "waist": ["waist_width"],
            "movement": ["hip_width", "thigh_width"], "sleeves": ["sleeve_length", "sleeve_center_back_length"]
        ]
        private static let kinds = [
            "B": ["down_jacket","padded_jacket","bomber_jacket","coverall_jacket","blazer","denim_jacket","coat","jacket"],
            "A": ["hoodie","sweatshirt","shirt","knit","t_shirt"],
            "C": ["jeans","trousers","shorts"], "D": ["skirt"], "E": ["dress"]
        ]
        init?(kind: String, focus: [String], lens: String? = nil) {
            if let lens {
                guard let first = focus.first, Self.lenses[lens]?.contains(first) == true,
                      lens != "layering" || Self.kinds["B"]?.contains(kind) == true || kind == "hoodie"
                else { return nil }
            }
            self.lens = lens
            guard focus.count <= 3, Set(focus).count == focus.count,
                  kind == "unknown" ? focus.isEmpty : Self.kinds.values.contains(where: { $0.contains(kind) }),
                  focus.allSatisfy({ ["chest_width","shoulder_width","back_length","total_length",
                    "sleeve_length","sleeve_center_back_length","waist_width","hip_width","thigh_width",
                    "inseam","front_rise"].contains($0) }) else { return nil }
            self.kind = kind
            self.focus = focus
        }

        func applies(to group: String) -> Bool {
            Self.kinds[group]?.contains(kind) == true
        }

        // Only cite the server's validated numbers. Never change the winner,
        // assign a closet item or turn an ambiguous group into a confirmed one.
        func highlight(_ snapshot: PersonalSizeSnapshot) -> String? {
            guard Self.kinds[snapshot.groupCode]?.contains(kind) == true else { return nil }
            guard let result = snapshot.briefing(focus: focus) else { return nil }
            guard let lens, let first = focus.first, snapshot.selection?.metrics.contains(where: { $0.code == first }) == true
            else { return result }
            let opening: String
            switch lens {
            case "layering": opening = "겹쳐 입을 때 여유를 보려고 품부터 비교했어요."
            case "shoulders": opening = "어깨선을 가늠하려고 어깨너비부터 비교했어요."
            case "length": opening = "밑단 위치를 가늠하려고 길이부터 비교했어요."
            case "waist": opening = "허리에서 얼마나 여유가 있을지 먼저 살펴봤어요."
            case "movement": opening = "앉거나 걸을 때 필요한 여유를 살펴봤어요."
            case "sleeves": opening = "소매 끝이 어디까지 올지 길이를 비교했어요."
            default: return nil
            }
            return opening + " " + result
        }
    }

    struct Result {
        let event: Event
        var context: GarmentContext?
        var styles: [String?] = []
        var indices: [Int] = []
    }

    struct Body: Encodable {
        let action: String
        let rows: [FitMatchAI.Row]?
        let bypass_cache: Bool?
    }

    @Published private(set) var events: [Event] = []
    @Published private(set) var size: PersonalSizeSnapshot?
    @Published private(set) var groupTrace: String?
    @Published private(set) var localSizeExplanation: String?
    @Published private(set) var shoppingTrace: String?
    @Published private(set) var sizeEvent: UUID?
    @Published private(set) var sizeFailed = false
    private(set) var owner: UUID?
    private(set) var generation = UUID()
    private var inFlight: [FitMatchAI.Request: Task<Result, Error>] = [:]
    @Published private(set) var restrictions: [Limit: Event] = [:]

    func block(_ feature: Feature, bypass: Bool, now: Date = .now) -> Event? {
        restrictions.values.filter { event in
            if let retry = event.retryAt, retry > now { return true }
            return event.limit?.needsReview == true && !(feature == .probe && bypass)
        }.max { $0.started < $1.started }
    }

    func observe(_ event: Event) {
        if let limit = event.limit {
            restrictions[limit] = event
        } else if event.verifiedAI && event.meta?.providerAttempted == true {
            restrictions = restrictions.filter { $0.value.started > event.started }
        }
    }


    func activate(_ next: UUID?) {
        guard next != owner else { return }
        inFlight.values.forEach { $0.cancel() }
        inFlight.removeAll()
        restrictions = [:]
        if self === Self.shared { FitMatchDiscoveryCatalogAI.resetSession() }
        generation = UUID()
        owner = next
        events = []
        groupTrace = nil
        localSizeExplanation = nil
        shoppingTrace = nil
        sizeEvent = nil
        size = nil
        sizeFailed = false
    }

    func beginSize(group: VNextComparisonGroupDTO?, requested: String?, path: String?, for user: UUID) {
        guard owner == user else { return }
        size = nil
        localSizeExplanation = nil
        shoppingTrace = nil
        sizeEvent = nil
        sizeFailed = false
        let code = requested ?? group?.groupCode
        let name = code.flatMap(FitMatchComparisonGroup.init(rawValue:))?.displayName ?? "미확정"
        let route = requested != nil ? "직접 선택" : code == nil ? "그룹 확인 필요" :
            group?.mappingMethod == "VERIFIED_CATEGORY_ALIAS" ? "자동 · 공식 분류명 변경 확인" : "자동 · 서버 분류"
        groupTrace = [route + " · " + name, path].compactMap { $0 }.joined(separator: "\n")
    }

    func recordSize(_ snapshot: PersonalSizeSnapshot?, for user: UUID) {
        guard owner == user, snapshot == nil || snapshot?.ownerId == user else { return }
        localSizeExplanation = nil
        shoppingTrace = nil
        sizeEvent = nil
        size = snapshot
        sizeFailed = snapshot == nil
    }

    func recordShopping(_ trace: String, for snapshot: PersonalSizeSnapshot) {
        guard owner == snapshot.ownerId, size?.requestId == snapshot.requestId,
              size?.variantId == snapshot.variantId else { return }
        shoppingTrace = trace
    }

    func appliedLocal(_ message: String, to request: UUID, owner user: UUID) {
        guard owner == user, size?.requestId == request, sizeEvent == nil else { return }
        localSizeExplanation = message
    }

    func add(_ event: Event, for user: UUID) {
        guard owner == user else { return }
        events = Array(([event] + events).prefix(30))
    }

    func applied(_ id: UUID, message: String) {
        guard let i = events.firstIndex(where: { $0.id == id }), events[i].failure == nil else { return }
        events[i].applied = message
    }

    static func model(_ value: String?) -> String {
        guard let value, value.count <= 80,
              value.range(of: #"^(gpt-|chatgpt-|o[1-9](-|$)|claude-|gemini-)[A-Za-z0-9._-]*$"#,
                          options: .regularExpression) != nil,
              !["sk-", "AIza", "AQ.", "eyJ", "sb_", "Bearer"].contains(where: value.contains)
        else { return "미확인" }
        return value
    }

    static func decode(_ data: Data, status: Int?, feature: Feature, rows: [FitMatchAI.Row],
                       started: Date, transport: Failure? = nil) -> Result {
        let reply = try? PersonalSizeService.decode(Envelope.self, data: data)
        let meta = reply?.meta
        func event(_ failure: Failure?, _ output: String = "") -> Event {
            Event(started: started, feature: feature, edgeStatus: status,
                  roundTrip: Int(max(0, Date().timeIntervalSince(started)) * 1000),
                  meta: meta, failure: failure, output: output)
        }
        if let transport { return Result(event: event(transport)) }
        if let status, !(200...299).contains(status) || meta?.outcome == "failure" {
            let known = (meta?.errorCode ?? reply?.error).flatMap(Failure.init(rawValue:))
            return Result(event: event(known ?? (status == 401 ? .session : .edge)))
        }
        guard let reply else { return Result(event: event(data.isEmpty ? .empty : .json)) }
        guard reply.action == feature.rawValue, reply.error == nil else { return Result(event: event(.invalid)) }
        switch feature {
        case .intent: return Result(event: event(.invalid)) // validated against the bounded profile in ShoppingShadow
        case .garment:
            guard rows.count == 2, rows.allSatisfy({ $0.value == 0 }), reply.indices == nil, reply.styles == nil,
                  let kind = reply.subtype, let focus = reply.focus,
                  let context = GarmentContext(kind: kind, focus: focus, lens: reply.lens) else { return Result(event: event(.invalid)) }
            return Result(event: event(nil, "\(kind) · \(reply.lens ?? "기본") · [\(focus.joined(separator: ", "))]"), context: context)
        case .compare, .legacy:
            guard let indices = reply.indices, reply.styles == nil,
                  let validated = try? FitMatchAI.validated(.init(action: feature.rawValue, indices: indices),
                        for: .init(action: feature.rawValue, rows: rows)) else { return Result(event: event(.invalid)) }
            return Result(event: event(nil, "indices \(validated)"), indices: validated)
        case .catalog, .probe:
            guard let styles = reply.styles, reply.indices == nil,
                  styles.count == (feature == .probe ? 4 : rows.count), !styles.isEmpty,
                  styles.compactMap({ $0 }).allSatisfy({ ["classic","minimal","street","sport"].contains($0) }),
                  feature != .probe || styles == ["minimal","classic","sport","street"] else {
                return Result(event: event(.invalid))
            }
            return Result(event: event(nil, "styles [\(styles.map { $0 ?? "null" }.joined(separator: ", "))]"), styles: styles)
        }
    }

    func call(_ feature: Feature, owner user: UUID, rows: [FitMatchAI.Row] = [], bypass: Bool = false, request: UUID? = nil) async throws -> Result {
        guard owner == user else { throw Failure.session }
        let ticket = generation
        let key = FitMatchAI.Request(action: feature.rawValue, rows: rows)
        let result = try await coalesce(key) { [self] in
            if let prior = block(feature, bypass: bypass) {
                add(.init(started: .now, feature: feature, edgeStatus: nil, roundTrip: 0, meta: nil,
                          failure: prior.failure, output: prior.advice ?? "", skipped: true), for: user)
                throw prior.failure ?? Failure.limit
            }
            return try await perform(feature, owner: user, rows: rows, bypass: bypass, ticket: ticket)
        }
        try Task.checkCancellation()
        guard owner == user, generation == ticket else { throw Failure.session }
        if feature == .garment, let request {
            guard size?.requestId == request else { throw Failure.cancelled }
            sizeEvent = result.event.id
        }
        if let error = result.event.failure { throw error }
        return result
    }

    func coalesce(_ key: FitMatchAI.Request, run: @escaping @MainActor () async throws -> Result) async throws -> Result {
        try Task.checkCancellation()
        if let task = inFlight[key] { return try await task.value }
        let ticket = generation
        let task = Task { @MainActor in
            try Task.checkCancellation()
            return try await run()
        }
        inFlight[key] = task
        defer { if generation == ticket { inFlight[key] = nil } }
        return try await task.value
    }

    private func perform(_ feature: Feature, owner user: UUID, rows: [FitMatchAI.Row],
                         bypass: Bool, ticket: UUID) async throws -> Result {
        let started = Date()
        guard Self.available, owner == user, let client = FitMatchSupabaseClientProvider.shared else { throw Failure.session }
        let result: Result
        do {
            let session = try await client.auth.session
            guard session.user.id == user, !session.user.isAnonymous, owner == user, generation == ticket else {
                throw Failure.session
            }
            try Task.checkCancellation()
            let body = Body(action: feature.rawValue, rows: feature == .probe ? nil : rows, bypass_cache: bypass && feature != .garment ? true : nil)
            let wire: (Data, Int) = try await client.functions.invoke("fitmatch-advice",
                options: FunctionInvokeOptions(body: body)) { data, response in (data, response.statusCode) }
            result = Self.decode(wire.0, status: wire.1, feature: feature, rows: rows, started: started)
        } catch FunctionsError.httpError(let code, let data) {
            result = Self.decode(data, status: code, feature: feature, rows: rows, started: started)
        } catch {
            let failure: Failure = Task.isCancelled ? .cancelled : (error as? Failure ??
                ((error as? URLError)?.code == .timedOut ? .timeout : .network))
            result = Self.decode(Data(), status: nil, feature: feature, rows: rows, started: started, transport: failure)
        }
        guard generation == ticket, owner == user, client.auth.currentUser?.id == user else { throw Failure.session }
        observe(result.event)
        add(result.event, for: user)
        return result
    }

    func usage(for user: UUID) async throws -> [Usage] {
        let ticket = generation
        guard Self.available, owner == user, let client = FitMatchSupabaseClientProvider.shared,
              try await client.auth.session.user.id == user else { throw Failure.session }
        let response = try await client.rpc("fitmatch_qa_ai_usage_v3").execute()
        guard generation == ticket, owner == user, client.auth.currentUser?.id == user else { throw Failure.session }
        return try PersonalSizeService.decode([Usage].self, data: response.data)
    }

    /// Export a strict numeric projection, never a redacted copy of a screen.
    func report(user: UUID, catalogCount: Int) -> String {
        guard owner == user else { return "" }
        return (["FitMatch QA · 기기 세션 최근 \(events.count)건 · 후보 \(catalogCount)개"] + Feature.allCases.map { feature in
            let rows = events.filter { $0.feature == feature }
            return "\(feature.title) · 외부 시도 \(rows.filter { $0.meta?.providerAttempted == true }.count) · 처리 실패 \(rows.filter { $0.failure != nil }.count) · 서버 캐시 \(rows.filter { $0.meta?.cache == "hit" }.count)"
        }).joined(separator: "\n")
    }
}
#endif
