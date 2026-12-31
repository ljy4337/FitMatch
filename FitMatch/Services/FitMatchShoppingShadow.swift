import Foundation
import Combine
import Supabase

/// Immutable, bounded wire projection. A synthetic result never enters the live cache.
struct ShoppingAggregate: Encodable, Hashable {
    struct Owned: Encodable, Hashable { let id, type, countBucket: String }
    struct Viewed: Encodable, Hashable { let id, type: String; let distinct: Int }
    struct Fit: Encodable, Hashable { let id, fit, countBucket: String }
    let fit: [Fit]?
    let long: [Owned]
    let recent: [Viewed]

    init(owned: [String:Int], activity: [String:Int], fits: [FitMatchWearFit:Int] = [:]) {
        let total = fits.values.reduce(0,+)
        if let (key,n) = fits.first(where: { $0.value >= 2 && $0.value > total / 2 }) {
            fit = [Fit(id:"F1",fit:key.rawValue,countBucket:n >= 5 ? "5+" : "2-4")]
        } else { fit = nil }
        let allowed = Set(ShoppingPolicy.types.values.flatMap { $0 })
        func top(_ counts: [String:Int]) -> [(key:String,value:Int)] {
            Array(counts.filter { allowed.contains($0.key) && $0.value > 0 }.sorted {
                $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value
            }.prefix(8))
        }
        long = top(owned).enumerated().map { i, row in
            Owned(id: "L\(i+1)", type: row.key, countBucket: row.value >= 5 ? "5+" : row.value >= 2 ? "2-4" : "1")
        }
        recent = top(activity).enumerated().map { i, row in
            Viewed(id: "R\(i+1)", type: row.key, distinct: min(8, row.value))
        }
    }

    var sufficient: Bool {
        long.contains { $0.countBucket != "1" } || recent.contains { $0.distinct >= 2 } || fit != nil
    }
    struct Answer: Decodable, Equatable {
        var preferredFit: String? = nil
        let longTerm, recentIntent: String?
        let evidence: [String]
        let abstain: Bool
        var target: ShoppingTarget? {
            guard let type = recentIntent, let group = ShoppingPolicy.types.first(where: { $0.value.contains(type) }) else { return nil }
            return ShoppingTarget(category: group.key, type: type)
        }
        var hasEvidence: Bool { longTerm != nil || target != nil || preferredFit != nil }
        var explanation: String {
            var facts: [String] = []
            if let type = longTerm, let name = FitMatchDiscovery.ShoppingTraits.typeLabels[type] {
                facts.append("옷장에 " + name + " 여러 벌이 있어요.")
            }
            if let key = preferredFit, let value = FitMatchWearFit(rawValue: key) {
                facts.append("잘 맞는다고 표시한 옷에서 " + value.title + "이 가장 많아요.")
            }
            if let target { facts.append("최근 " + target.objectName + " 여러 번 살펴봤어요.") }
            return facts.isEmpty ? "아직 공통점을 찾기 어려워요." : facts.joined(separator: " ")
        }
    }
    func validate(_ answer: Answer) -> Answer? {
        var expected: [String] = []
        if let type = answer.longTerm {
            guard let row = long.first(where: { $0.type == type && $0.countBucket != "1" }) else { return nil }
            expected.append(row.id)
        }
        if let type = answer.recentIntent {
            guard let row = recent.first(where: { $0.type == type && $0.distinct >= 2 }) else { return nil }
            expected.append(row.id)
        }
        if let key = answer.preferredFit {
            guard let row = fit?.first(where: { $0.fit == key }) else { return nil }
            expected.append(row.id)
        }
        guard answer.abstain == (answer.recentIntent == nil), answer.evidence.count == expected.count,
              Set(answer.evidence) == Set(expected) else { return nil }
        return answer
    }
    static func simulate(sparse: Bool) -> Answer? {
        let input = ShoppingAggregate(owned: sparse ? [:] : ["denim":7],
                                      activity: sparse ? ["slacks":1] : ["slacks":3,"blazer":2])
        return input.validate(sparse ? Answer(longTerm: nil, recentIntent: nil, evidence: [], abstain: true)
            : Answer(longTerm: "denim", recentIntent: "slacks", evidence: ["L1","R1"], abstain: false))
    }
}

#if FITMATCH_QA
@MainActor
final class ShoppingShadow: ObservableObject {
    typealias Journal = FitMatchAIDiagnostics
    let objectWillChange = ObservableObjectPublisher()
    private let journal: Journal
    private let isolatedTransport: Bool
    struct Request: Encodable {
        let action = "shopping_intent_v1"
        let mode = "live"
        let profile: ShoppingAggregate
    }
    static let version = "qa_personal_style_v1"
    enum Operation { case status, grant, revoke }
    struct Receipt: Decodable {
        let version: String
        let until: String?
    }
    private struct Expiration: Decodable { let validUntil: String }
    private struct Record {
        let profile: ShoppingAggregate
        let answer: ShoppingAggregate.Answer
        let expires: Date
    }
    private var user: UUID?
    private var session: UUID?
    private var consentRequest: UUID?
    private var request: UUID?
    private var checked: Date?
    private var grant: Date?
    private var record: Record?
    private var retryAt: Date?
    private var failure: String?
    private var checking = false
    private var boundInput: ShoppingAggregate?
    private let defaults: UserDefaults
    private let consentRPC: @MainActor (Operation, UUID) async throws -> Receipt
    private let invoke: @MainActor (Request, UUID) async throws -> (Data,Int)

    init(defaults: UserDefaults = .standard, journal: Journal? = nil,
         consentRPC: (@MainActor (Operation, UUID) async throws -> Receipt)? = nil,
         invoke: (@MainActor (Request, UUID) async throws -> (Data,Int))? = nil) {
        self.defaults = defaults
        self.journal = journal ?? .shared
        // Tests have no configured Supabase client. Only fully injected fixtures
        // can run there. Both real transports still require authenticated(_:).
        self.isolatedTransport = journal != nil && journal !== Journal.shared && consentRPC != nil && invoke != nil
        self.consentRPC = consentRPC ?? { operation, owner in
            let client = try await Self.authenticated(owner)
            let data: Data
            switch operation {
            case .status:
                data = try await client.rpc("fitmatch_qa_shopping_intent_consent").execute().data
            case .grant:
                data = try await client.rpc("fitmatch_qa_grant_shopping_intent",
                    params: ["p_version": Self.version]).execute().data
            case .revoke:
                _ = try await client.rpc("fitmatch_qa_revoke_shopping_intent").execute()
                return Receipt(version: Self.version, until: nil)
            }
            return try JSONDecoder().decode(Receipt.self, from: data)
        }
        self.invoke = invoke ?? { body, owner in
            let client = try await Self.authenticated(owner)
            return try await client.functions.invoke("fitmatch-advice",
                options: FunctionInvokeOptions(body: body)) { ($0, $1.statusCode) }
        }
    }

    private static func authenticated(_ owner: UUID) async throws -> SupabaseClient {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-fitmatchUITesting") { throw Journal.Failure.session }
        #endif
        guard Journal.available, Journal.shared.owner == owner,
              let client = FitMatchSupabaseClientProvider.shared else { throw Journal.Failure.session }
        let auth = try await client.auth.session
        guard auth.user.id == owner, !auth.user.isAnonymous, client.auth.currentUser?.id == owner,
              Journal.shared.owner == owner, !Task.isCancelled else { throw Journal.Failure.session }
        return client
    }

    private static func date(_ raw: String) -> Date? {
        (try? Date(raw, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))) ??
            (try? Date(raw, strategy: .iso8601))
    }
    private func pendingKey(_ owner: UUID) -> String {
        "fitmatch.qa.intent.revoke." + owner.uuidString
    }
    func pending(_ owner: UUID) -> Bool { defaults.bool(forKey: pendingKey(owner)) }
    func clear() {
        consentRequest = nil; request = nil; checked = nil; grant = nil
        record = nil; retryAt = nil; failure = nil; user = nil; session = nil
        boundInput = nil; checking = false
    }

    private func current(_ owner: UUID) -> Bool {
        user == owner && journal.owner == owner && session == journal.generation
    }
    func enabled(_ owner: UUID, now: Date = .now) -> Bool {
        current(owner) && !pending(owner) && (grant ?? .distantPast) > now
    }
    func unavailable(_ owner: UUID) -> Bool {
        current(owner) && failure != nil && grant == nil
    }
    func busy(_ owner: UUID) -> Bool { current(owner) && checking }
    func answer(owner: UUID?, input: ShoppingAggregate, now: Date) -> ShoppingAggregate.Answer? {
        guard let owner, enabled(owner, now: now), let record, record.profile == input,
              record.expires > now, record.answer.hasEvidence else { return nil }
        return record.answer
    }
    func status(_ owner: UUID, input: ShoppingAggregate) -> String {
        if pending(owner) { return "이 기기에서 분석을 껐어요. 서버 동의 철회를 다시 시도해 주세요." }
        guard current(owner) else { return "AI 분석은 선택 사항이에요." }
        if checking { return "동의 상태를 확인하고 있어요." }
        if !FitMatchClosetGuide.isEnabled && !isolatedTransport {
            if let failure { return failure }
            return enabled(owner) ? "옷장 분석을 쉬고 있어요. 기존 동의는 철회할 수 있어요." : "옷장 분석을 쉬고 있어요."
        }
        if enabled(owner), let block = journal.block(.intent, bypass: false), answer(owner: owner, input: input, now: .now) == nil {
            return block.advice ?? "현재 AI 요청이 제한돼 기본 추천을 사용해요."
        }
        if let failure { return failure }
        guard enabled(owner) else { return "동의하면 옷장과 최근 관심사의 공통점을 찾아요." }
        if !input.sufficient { return "같은 유형의 옷이 두 벌 이상이거나 최근 같은 유형의 상품 두 개를 살펴보면 분석해요." }
        if request != nil { return "옷장과 최근 관심사를 분석하고 있어요." }
        if let record, record.profile == input, record.expires > .now {
            return record.answer.hasEvidence ? "동의 만료 " + (grant ?? record.expires).formatted(date:.abbreviated,time:.omitted) : record.answer.explanation
        }
        if let retryAt, retryAt > .now { return "새 기록은 " + retryAt.formatted(date:.abbreviated,time:.shortened) + " 이후 분석할 수 있어요." }
        return "AI 분석을 사용 중이에요."
    }

    func update(_ operation: Operation, owner: UUID, input: ShoppingAggregate, force: Bool = false) async {
        guard operation != .grant || FitMatchClosetGuide.isEnabled || isolatedTransport else { return }
        guard isolatedTransport || Journal.available, journal.owner == owner, !Task.isCancelled else { return }
        if !current(owner) {
            clear()
            user = owner
            session = journal.generation
        }
        #if DEBUG
        if operation == .status && journal === Journal.shared && ProcessInfo.processInfo.arguments.contains("-fitmatchUITesting") { return }
        #endif
        if boundInput != input {
            objectWillChange.send()
            boundInput = input
            record = nil
            request = nil
        }
        if checking && operation != .revoke { return }
        if operation == .status, !force, let checked, Date.now.timeIntervalSince(checked) < 300 {
            await analyze(owner: owner, input: input)
            return
        }
        if pending(owner) && operation != .revoke { return }
        let id = UUID()
        consentRequest = id
        objectWillChange.send()
        checking = true
        if operation == .revoke {
            defaults.set(true, forKey: pendingKey(owner))
            grant = nil; record = nil; request = nil; failure = nil
        }
        do {
            let receipt = try await consentRPC(operation, owner)
            guard current(owner), consentRequest == id else { return }
            let expiry = receipt.until.flatMap(Self.date)
            guard receipt.version == Self.version, operation != .grant || (expiry ?? .distantPast) > .now
            else { throw Journal.Failure.invalid }
            objectWillChange.send()
            checked = .now
            if operation == .revoke { defaults.removeObject(forKey: pendingKey(owner)) }
            grant = operation == .revoke ? nil : expiry
            if !enabled(owner) { record = nil; request = nil }
            checking = false
            failure = nil
            if let latest = boundInput { await analyze(owner: owner, input: latest) }
        } catch {
            guard current(owner), consentRequest == id else { return }
            objectWillChange.send()
            checked = nil; grant = nil; record = nil; request = nil; checking = false
            failure = "동의 상태를 확인하지 못해 기기에서만 추천해요."
        }
    }

    private func analyze(owner: UUID, input: ShoppingAggregate) async {
        guard FitMatchClosetGuide.isEnabled || isolatedTransport else { return }
        let log = journal, start = Date.now
        guard enabled(owner), boundInput == input, input.sufficient, !Task.isCancelled,
              (record?.expires ?? .distantPast) <= start,
              (retryAt ?? .distantPast) <= start, log.block(.intent, bypass: false) == nil, request == nil else { return }
        let token = UUID()
        objectWillChange.send()
        request = token
        failure = nil
        defer {
            if request == token { objectWillChange.send(); request = nil }
        }
        func relevant() -> Bool {
            request == token && boundInput == input && enabled(owner) && !Task.isCancelled
        }
        var event: Journal.Event
        var next: Date?
        do {
            let (data,code) = try await invoke(Request(profile: input),owner)
            guard relevant() else { return }
            let envelope = try? PersonalSizeService.decode(Journal.Envelope.self, data: data)
            let response = try? JSONDecoder().decode(ShoppingAggregate.Answer.self, from: data)
            let valid = envelope?.action == "shopping_intent_v1" && envelope?.mode == "live" &&
                envelope?.error == nil && envelope?.meta?.mock != true && code == 200 ? response.flatMap(input.validate) : nil
            let expiry = (try? JSONDecoder().decode(Expiration.self, from: data)).flatMap { Self.date($0.validUntil) }
            event = Journal.Event(started: start, feature: .intent, edgeStatus: code,
                roundTrip: Int(Date.now.timeIntervalSince(start)*1000), meta: envelope?.meta,
                failure: valid == nil || (expiry ?? .distantPast) <= .now ? .invalid : nil,
                output: valid?.evidence.joined(separator: ",") ?? "")
            if let valid, let expiry, event.verifiedAI {
                next = min(start.addingTimeInterval(ShoppingPolicy.day),expiry)
                record = Record(profile: input, answer: valid, expires: min(expiry,start.addingTimeInterval(ShoppingPolicy.day)))
            }
        } catch FunctionsError.httpError(let code, let data) {
            if code == 403, let expiry = try? JSONDecoder().decode(Expiration.self, from: data) {
                next = Self.date(expiry.validUntil)
            }
            event = Journal.decode(data, status: code, feature: .intent, rows: [], started: start).event
        } catch {
            event = Journal.decode(Data(), status: nil, feature: .intent, rows: [], started: start,
                transport: error is DecodingError ? .invalid : (error as? URLError)?.code == .timedOut ? .timeout : .network).event
        }
        guard relevant() else { return }
        retryAt = next ?? start.addingTimeInterval(ShoppingPolicy.day)
        if next == nil { failure = "AI 분석을 받지 못해 기존 추천을 유지해요." }
        if event.edgeStatus == 403 && next == nil {
            checked = nil
            grant = nil
            record = nil
            failure = "서버에서 AI 분석이 허용되지 않았어요. 동의 상태를 다시 확인해 주세요."
        }
        log.observe(event)
        log.add(event, for: owner)
    }
}
#endif
