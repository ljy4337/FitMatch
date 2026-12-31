#if FITMATCH_QA
import SwiftUI
import SwiftData

@MainActor
struct FitMatchAIDiagnosticsView: View {
    typealias Journal = FitMatchAIDiagnostics
    let owner: UUID
    @ObservedObject var model: FitMatchDiscoveryModel
    let shop: FitMatchDiscovery.Shop?
    @ObservedObject private var log = Journal.shared
    @Environment(\.dismiss) private var dismiss
    @Query private var closet: [UserFit]
    @Query(sort: \RecommendationHistory.createdAt, order: .reverse) private var history: [RecommendationHistory]
    @State private var usage: [Journal.Usage]?
    @State private var simulatedIntent: ShoppingAggregate.Answer?
    @State private var busy = false
    @State private var note = ""
    @State private var simulation: Journal.Event?
    @State private var recomputed: Date?

    var body: some View {
        List {
            if log.owner == owner {
                dashboard(model.diagnostics(owner: owner, closet: closet, history: history, shop: shop))
            if owner == log.owner { outcomeSection }
            }
        }
        .listSectionSpacing(16)
        .navigationTitle("AI 진단")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("닫기") { dismiss() } } }
        .onChange(of: log.owner) { _, current in if owner != current { dismiss() } }
        .task { await refreshUsage() }
    }

    @ViewBuilder
    private func dashboard(_ data: FitMatchDiscovery.Diagnostics) -> some View {
        Section {
            if let latest = log.events.first {
                EventRow(event: latest)
            } else {
                Label("아직 요청 기록이 없어요", systemImage: "clock")
                    .accessibilityIdentifier("qa.ai.idle")
            }
            TimelineView(.periodic(from: .now, by: 1)) { time in
                let blocker = log.block(.probe, bypass: true, now: time.date)
                VStack(alignment: .leading) {
                    if let event = blocker ?? log.block(.catalog, bypass: true, now: time.date) {
                        Text(event.advice ?? "").font(.callout)
                    }
                    Button(action: { runProbe() }) {
                        Label("AI 연결 테스트", systemImage: "waveform.path.ecg")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.primary)
                    .foregroundStyle(Color(.systemBackground))
                    .accessibilityIdentifier("qa.ai.probe")
                    .disabled(busy || blocker != nil)
                }
            }
            if busy { ProgressView("확인 중") }
            if !note.isEmpty { Text(note).font(.footnote) }
        } header: {
            Text("QA · 개발 서버")
        } footer: {
            Text("공개 예시 상품 4개를 한 번에 분류해요. 외부 호출 시 비용이 발생할 수 있어요.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        Section("추천 근거") {
            if FitMatchClosetGuide.isEnabled {
                NavigationLink {
                    List {
                        Section("갱신 \(data.generatedAt.formatted())") { lines(data.profileLines) }
                        Section {
                            Button("내 옷장 다시 분석") { recalculate() }
                            recalcDate
                        }
                    }.navigationTitle("옷장 프로필")
                } label: {
                    LabeledContent {
                        Text("\(data.profile.registeredCount)벌")
                    } label: {
                        Label("옷장 프로필", systemImage: "tshirt")
                    }
                }.accessibilityIdentifier("qa.ai.profile")
            }
            NavigationLink {
                SizeTrace(log: log, owner: owner)
            } label: { Label("사이즈 계산", systemImage: "ruler") }
                .accessibilityIdentifier("qa.ai.size")
            NavigationLink {
                List {
                    Section {
                        Button("추천 다시 계산") { recalculate() }
                        recalcDate
                        Text("같은 상품과 기록으로 계산해요. 선택, 공개 상품 분류, 관심사 해석 순서로 변화를 확인하세요.")
                        Text("공개 상품 다시 분류는 외부 AI를 한 번 요청하며 비용이 발생할 수 있어요.")
                            .font(.footnote).foregroundStyle(.secondary)
                        TimelineView(.periodic(from: .now, by: 1)) { tick in
                            Button("공개 상품 다시 분류 · 캐시 우회") { runCatalog() }
                                .disabled(busy || log.block(.catalog, bypass: true, now: tick.date) != nil)
                        }
                        if busy { ProgressView() }
                        if !note.isEmpty { Text(note).font(.footnote) }
                    }
                    if FitMatchClosetGuide.isEnabled {
                        Section("AI 취향 분석") {
                            let input = model.sharedInput(owner: owner, closet: closet, history: history).snapshot.aggregate
                            Text(model.shadow.status(owner, input: input))
                            NavigationLink("내 스타일 · 동의 관리") { StyleProfileView(group: nil) }
                                .accessibilityIdentifier("qa.intent.manage")
                            Text("모의 결과는 추천에 반영되지 않아요.").font(.footnote)
                            Button("합성 옷장으로 모의 테스트") { simulatedIntent = ShoppingAggregate.simulate(sparse: false) }
                                .accessibilityIdentifier("qa.intent.mock")
                            if let simulatedIntent {
                                Text("모의 · " + simulatedIntent.explanation).accessibilityIdentifier("qa.intent.preview")
                            }
                        }
                    } else {
                        let input = ShoppingAggregate(owned: [:], activity: [:])
                        StyleConsentSection(owner: owner, input: input, analysis: model.shadow)
                            .task(id: owner) { await model.shadow.update(.status, owner: owner, input: input) }
                    }
                    Section("상품별 근거") { lines(data.shoppingLines) }
                    order("기존 규칙만", data.rulesOrder)
                    order("관심사 선택 반영", data.feedbackOrder)
                    order("공개 AI 스타일 반영", data.publicOrder)
                    order("실제 적용 · 최종 순위", data.appliedOrder)
                    order("기존 정책 50 / 32 / 18", data.baselineOrder)
                }.navigationTitle("쇼핑 추천")
            } label: {
                LabeledContent {
                    Text("후보 \(data.catalogCount)개")
                } label: {
                    Label("쇼핑 추천", systemImage: "bag")
                }
            }.accessibilityIdentifier("qa.ai.shopping")
        }
        Section("호출과 비용") {
            NavigationLink {
                List {
                    Section("기기 세션 · 최근 30건") {
                        if log.events.isEmpty { Text("요청 기록 없음") }
                        ForEach(log.events) { event in EventRow(event: event) }
                    }
                    Section {
                        TimelineView(.periodic(from: .now, by: 1)) { tick in
                            Button("캐시 사용과 우회 비교") { runProbe(compareCache: true) }
                                .disabled(busy || log.block(.probe, bypass: false, now: tick.date) != nil)
                        }
                        if busy { ProgressView() }
                        if !note.isEmpty { Text(note).font(.footnote) }
                        Text("같은 공개 예시로 일반 요청 두 번과 우회 한 번을 실행해요. 최대 3회 과금될 수 있고 서버가 바뀌면 캐시를 쓰지 못할 수 있어요.")
                    }
                }.navigationTitle("요청 내역")
            } label: { Label("요청 내역과 캐시", systemImage: "clock.arrow.circlepath") }
            NavigationLink {
                List {
                    Section {
                        Text("내 계정의 QA 조언 함수만 집계해요. 확인된 토큰만 합산해요. 모델별 구분이 없어 총 청구액은 계산하지 않아요.")
                        Button("사용량 새로고침") { Task { await refreshUsage() } }
                    }
                    if let usage {
                        ForEach(["today", "month"], id: \.self) { period in
                            Section(period == "today" ? "오늘 · 한국 시간" : "이번 달 · 한국 시간") {
                                let group = usage.filter { $0.period == period }
                                if group.isEmpty { Text("기록된 호출 없음") }
                                ForEach(group, id: \.action) { row in
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text("\(row.action.title) · 외부 \(row.calls)회").bold()
                                        Text("성공 \(row.successes) · 실패 \(row.failures) · 서버 캐시 \(row.hits) · 미호출 \(row.skipped)")
                                        if row.calls == row.incomplete && row.incomplete > 0 {
                                            Text("입력·출력 토큰 미확인 · \(row.incomplete)건")
                                        } else {
                                        Text("입력 \(row.inputTokens) · 출력 \(row.outputTokens) 토큰\n사용량 미확인 \(row.incomplete)건")
                                        }
                                    }.font(.subheadline.monospacedDigit())
                                }
                            }
                        }
                    } else { Text("서버 사용량을 확인하지 못했어요.") }
                }.navigationTitle("사용량")
            } label: { Label("오늘과 이번 달 사용량", systemImage: "chart.bar") }
        }
        Section {
            Button("429 오류 모의 테스트") {
                simulation = Journal.decode(Data(#"{"error":"provider_limit"}"#.utf8), status: 429,
                                            feature: .catalog, rows: [], started: .now).event
            }.accessibilityIdentifier("qa.ai.simulate")
            if let simulation {
                Text("모의 429 · \(simulation.effect)").accessibilityIdentifier("qa.ai.simulated")
                Text("실제 요청과 사용량에는 포함되지 않아요.").font(.footnote)
            }
            ShareLink(item: log.report(user: owner, catalogCount: data.catalogCount)) {
                Label("익명 집계 내보내기", systemImage: "square.and.arrow.up")
            }
        } footer: {
            Text("공유 내용은 기기 세션의 기능별 횟수와 후보 수뿐이에요. 로그아웃하면 기기 진단 기록을 비워요.")
        }
    }

    @ViewBuilder private var outcomeSection: some View {
        Section("사이즈 추천 이후 · 이 기기") {
            if let flow = try? FitMatchPurchaseOutcome().funnel(owner: owner) {
                LabeledContent("사이즈 제안 노출", value: "\(flow.shown)건")
                LabeledContent("쇼핑몰 버튼 선택", value: "\(flow.tapped)건")
                LabeledContent("선택 후 구매 기록", value: "\(flow.reported)건")
                if flow.followed > 0 {
                    LabeledContent("제안대로 구매 후 잘 맞아요", value: "\(flow.good)/\(flow.followed)건")
                }
                Text("최근 제안 최대 300건 기준이에요. 구매는 같은 추천에서 쇼핑몰 버튼을 누르고 직접 남긴 상품 옵션별 마지막 평가만 집계해요. 판매처 결제는 추적하지 않아요.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else { Text("기록을 읽지 못했어요.") }
        }
        Section("구매 후 착용감 · 이 기기") {
            if let sample = try? FitMatchPurchaseOutcome().sample(owner: owner) {
                LabeledContent("제안한 사이즈 구매", value: String(sample.followed.count) + "건")
                ForEach(FitMatchWearComfort.allCases, id: \.self) { value in
                    LabeledContent(value.title, value: String(sample.count(value)) + "건")
                }
                LabeledContent("다른 사이즈 구매", value: String(sample.different) + "건")
                Text("추천 기록에서 남긴 상품 옵션별 마지막 평가예요. 다른 사이즈 구매는 착용감 집계에서 제외해요.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                Text("착용감 기록을 읽지 못했어요.")
            }
        }
    }

    private func lines(_ values: [String]) -> some View {
        ForEach(values.indices, id: \.self) { i in
            Text(values[i]).font(.subheadline).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func order(_ title: String, _ products: [String]) -> some View {
        Section(title) {
            if products.isEmpty { Text("표시할 후보 없음") }
            lines(products.enumerated().map { "\($0.offset + 1). \($0.element)" })
        }
    }

    @ViewBuilder private var recalcDate: some View {
        if let recomputed { Text("재계산 \(recomputed.formatted(date: .omitted, time: .standard))").font(.footnote) }
    }

    private func recalculate() {
        model.invalidateQAProfile()
        recomputed = .now
    }

    private func refreshUsage() async { usage = try? await log.usage(for: owner) }

    private func runCatalog() {
        busy = true
        note = ""
        let last = log.events.first?.id
        Task {
            defer { busy = false }
            await model.refreshCatalogStyles(bypass: true)
            guard owner == log.owner else { return }
            note = log.events.first?.id == last ? "분류할 상품이 없거나 다른 요청이 진행 중이에요." :
                log.events.first?.source ?? "미확인"
            await refreshUsage()
        }
    }

    private func runProbe(compareCache: Bool = false) {
        busy = true
        note = ""
        Task {
            defer { busy = false }
            var summaries: [String] = []
            do {
                for bypass in compareCache ? [false, false, true] : [true] {
                    let reply = try await log.call(.probe, owner: owner, bypass: bypass)
                    summaries.append((bypass ? "우회 · " : "일반 · ") + reply.event.source)
                }
            } catch { summaries.append("테스트 중단 · " + ((error as? Journal.Failure)?.rawValue ?? "미확인")) }
            guard log.owner == owner else { return }
            note = summaries.joined(separator: "\n")
            await refreshUsage()
        }
    }
}

private struct EventRow: View {
    let event: FitMatchAIDiagnostics.Event
    private func number(_ n: Int?) -> String { n.map(String.init) ?? "–" }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(event.feature.title).font(.headline)
            Label(event.source, systemImage: event.failure != nil ? "exclamationmark.triangle" :
                    event.verifiedAI ? "checkmark.circle" : "info.circle")
                .font(.subheadline.weight(.semibold))
            Text(event.effect).font(.subheadline)
            if let advice = event.advice { Text(advice).bold() }
            Divider()
            LabeledContent("요청 시각", value: event.started.formatted(date: .abbreviated, time: .standard))
            LabeledContent("왕복 시간", value: "\(event.roundTrip)ms")
            if let edge = event.edgeStatus { LabeledContent("앱 → 서버", value: "HTTP \(String(edge))") }
            if let m = event.meta {
                let name = ["openai": "OpenAI", "gemini": "Google", "anthropic": "Anthropic"][m.provider ?? ""] ?? "미확인"
                LabeledContent(name, value: m.providerAttempted ? "외부 시도" : "외부 미호출")
                LabeledContent("공급사 응답", value: "HTTP \(number(m.upstreamHttp)) · \(m.elapsedMs)ms")
                LabeledContent("요청 모델", value: FitMatchAIDiagnostics.model(m.requestedModel))
                LabeledContent("응답 모델", value: FitMatchAIDiagnostics.model(m.responseModel))
                let cache = ["hit":"적중","miss":"미적중","bypass":"우회","none":"미사용"][m.cache] ?? "미확인"
                LabeledContent("서버 캐시", value: cache)
                LabeledContent("토큰", value: "입력 \(number(m.inputTokens)) / 출력 \(number(m.outputTokens))")
                if let estimate = m.standardTextUSD {
                    LabeledContent("표준 요금 추정", value: estimate.formatted(.currency(code: "USD").precision(.fractionLength(7))))
                    Text("2026년 12월 28일 표준 텍스트 단가 기준이에요. 캐시·지역·처리 방식에 따라 청구액은 달라질 수 있어요.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if let trace = m.traceId.flatMap(UUID.init(uuidString:)) {
                    Text("요청 번호 " + trace.uuidString).font(.caption.monospaced())
                }
                if !m.usageRecorded { Text("사용량 저장 미확인").bold() }
            }
            if !event.output.isEmpty { Text(event.output).font(.caption.monospaced()) }
        }.font(.footnote.monospacedDigit()).padding(.vertical, 4)
    }
}

private struct SizeTrace: View {
    @ObservedObject var log: FitMatchAIDiagnostics
    let owner: UUID
    @State private var saved: PersonalSizeSnapshot?
    @State private var readFailed = false
    var body: some View {
        List {
            Section("자동 추천 · 그룹 및 사이즈") {
                Text("서버가 확인한 실측을 바탕으로, 이번 비교에 동의하면 OpenAI가 사이즈를 고르거나 구매 보류를 제안해요. 동의하지 않거나 응답을 확인할 수 없으면 실측만 비교해요.")
                if log.owner == owner, let route = log.groupTrace { Text(route).font(.subheadline.bold()) }
                if log.owner == owner, let trace = log.shoppingTrace {
                    Text(trace).font(.subheadline).accessibilityIdentifier("shopping-decision-trace")
                    if let id = log.sizeEvent, let event = log.events.first(where: { $0.id == id }) {
                        EventRow(event: event)
                    }
                } else if log.owner == owner, let local = log.localSizeExplanation {
                    Text("기기에서 실측 계산").font(.subheadline.bold())
                    Text(local)
                } else if let id = log.sizeEvent, let event = log.events.first(where: { $0.id == id }) {
                    EventRow(event: event)
                } else {
                    Text("최근 자동 추천에 연결된 AI 응답 기록이 없어요.").font(.footnote)
                }
                if log.sizeFailed { Text("최근 계산 실패 · 직접 비교 가능") }
                if log.size == nil {
                    Button("마지막 저장 결과 조회") {
                        Task {
                            do {
                                let records = try await PersonalSizeService.history(owner: owner, offset: 0)
                                guard log.owner == owner else { return }
                                saved = records.first
                                readFailed = saved == nil
                            } catch { readFailed = true }
                        }
                    }
                    if readFailed { Text("저장 결과를 확인하지 못했어요.") }
                }
            }
            if log.owner == owner, let snapshot = log.size ?? saved {
                Section(log.size == nil ? "저장 당시 결과" : "최근 계산") {
                    Text("\(snapshot.productName) · 색상 \(snapshot.color ?? "미확인")")
                    Text("\(snapshot.policy) · \(snapshot.status.rawValue)").font(.caption.monospaced())
                    Text("그룹 \(snapshot.groupCode) · \(snapshot.requestedGroup == nil ? "자동" : "직접 선택") · \(snapshot.sizes.count)개 사이즈")
                    if let balance = snapshot.balance {
                        Text(balance.method).font(.caption.monospaced())
                        Text("주요 너비가 한 사이즈 간격 이내인 옷 \(balance.nearbyCount)벌 · 전체 가중 평균 차이가 가장 작은 사이즈")
                        ForEach(snapshot.results) { row in
                            if let gap = row.balanceDistance {
                                Text("\(row.label) · \(row.score)점 · 평균 차이 \(gap.formatted(.number.precision(.fractionLength(2))))cm")
                            }
                        }
                    }
                    if let method = snapshot.decisionMethod {
                        Text(method.rawValue).font(.caption.monospaced())
                        Text(snapshot.selection == nil ? "단일 추천 조건 미충족" :
                            "실측 유사도와 \(snapshot.used.count)벌 전체의 가중 평균 절대 차이에서 모두 단독 1위")
                    }
                    if let check = snapshot.sensitivity, check.trials > 0 {
                        Text("한 벌씩 제외하고 \(check.trials)회 계산").bold()
                        ForEach(snapshot.sizes) { size in
                            if let vote = check.wins.first(where: { $0.sizeId == size.id }) {
                                Text("\(size.label) · 단독 1위 \(vote.wins)회")
                            }
                        }
                        Text("동점은 제외해요. 이 횟수는 착용 성공 확률과 달라요.").font(.caption)
                    }
                    if let matches = snapshot.matches {
                        Text("추천 사이즈에 가장 가까운 옷 \(snapshot.supporting.count)벌 / 분석한 옷 \(snapshot.usedIds.count)벌")
                        ForEach(matches) { match in
                            if let item = snapshot.garments.first(where: { $0.id == match.id }),
                               let row = snapshot.sizes.first(where: { $0.id == match.sizeId }) {
                                Text("\(item.name ?? "내 옷") \(item.size ?? "") → \(row.label) · \(match.distance.formatted(.number.precision(.fractionLength(2))))cm")
                                    .font(.caption)
                            }
                        }
                    }
                    Text("저장 기준이 되는 서버 실측 결과").font(.footnote.bold())
                    PersonalSizeCard(snapshot: snapshot)
                }
                Section("사용한 옷과 실측 근거") {
                    ForEach(snapshot.used) { g in
                        Text("\(g.name ?? "보유 의류") · \(g.size ?? "–") · \(g.comfort?.title ?? "미평가") · \(g.fit?.title ?? "핏 미선택")")
                        ForEach(g.measurements.indices, id: \.self) { i in
                            let fact = g.measurements[i]
                            if fact.sizeId == (snapshot.selectedSizeId ?? snapshot.results.first?.id) {
                                Text("\(fact.code) · \(fact.owned.formatted())cm · \(fact.basis) · \(fact.mode)").font(.caption)
                            }
                        }
                    }
                    ForEach(snapshot.excluded) { g in
                        let name = snapshot.garments.first(where: { $0.id == g.id })?.name
                        Text("\(name ?? "보유 의류") 제외 · \(g.reason)")
                    }
                    ForEach((snapshot.excludedMetrics ?? []), id: \.code) { m in Text("\(m.code) 제외 · \(m.reason)") }
                    if let blocked = snapshot.blocked, !blocked.isEmpty {
                        Text("서버 제외 \(blocked.count)벌 · " + blocked.compactMap(\.reason).joined(separator: " / "))
                    }
                }
                ForEach(snapshot.results) { row in
                    Section("\(row.label) · \(row.score)점 · 거리 \(row.distance.formatted())") {
                        if let distance = row.wardrobeDistance {
                            Text("전체 옷과의 가중 평균 절대 차이 \(distance.formatted(.number.precision(.fractionLength(2))))cm")
                        }
                        ForEach(row.metrics) { m in
                            Text("\(m.code) · \(m.center.formatted()) → \(m.target.formatted())cm · 가중치 \(m.weight.formatted()) · \(m.points)점")
                        }
                    }
                }
            }
            Section("직접 비교 · 설명만 AI 사용") {
                if let last = log.events.first(where: { $0.feature == .compare }) { EventRow(event: last) }
                else { Text("비교 상세에서 ‘AI로 비교 포인트 보기’를 선택하면 여기에 표시돼요.") }
            }
            Section("가상 실측으로 설명 검증") {
                Text("외부 호출 없이 예시 응답을 검증해요. 실제 사이즈 추천과 사용량에 반영하지 않아요.")
                ExampleExplanation()
            }
        }.navigationTitle("사이즈 계산")
    }
}
/// Synthetic only. Use the same decoding and rendering as a real comparison.
private struct ExampleExplanation: View {
    @State private var invalid = false
    var body: some View {
        let rows: [FitMatchAI.Row] = [.init(label: "총장", value: 1), .init(label: "가슴단면", value: -2),
                                      .init(label: "어깨너비", value: 0.5)]
        let json = invalid ? #"{"action":"compare","indices":[1,8]}"# : #"{"action":"compare","indices":[1,0]}"#
        let result = FitMatchAIDiagnostics.decode(Data(json.utf8), status: 200, feature: .compare, rows: rows, started: .now)
        Toggle("범위를 벗어난 응답 모의", isOn: $invalid).accessibilityIdentifier("qa.ai.badIndex")
        Text("기본 · 총장 +1cm / 가슴단면 −2cm / 어깨너비 +0.5cm")
        if result.event.failure != nil {
            Text("잘못된 항목을 거부하고 기본 실측을 유지했어요.").accessibilityIdentifier("qa.ai.rejected")
        } else {
            Text("모의 응답 · " + result.event.output)
            ForEach(FitMatchAI.render(result.indices, .init(action: "compare", rows: rows)), id: \.self) { line in
                Text(line)
            }
        }
    }
}
#endif
