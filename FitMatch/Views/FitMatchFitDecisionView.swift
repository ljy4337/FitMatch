import SwiftUI

struct FitMatchFitDecisionView: View {
    private let content: FitMatchFitDecisionPresentation
    private var result: FitMatchFitDecisionResult { content.result }
    @Binding var previewID: UUID?
    var retry: (() -> Void)? = nil

    init(result: FitMatchFitDecisionResult, previewID: Binding<UUID?>, retry: (() -> Void)? = nil) {
        self.content = .init(result)
        self._previewID = previewID
        self.retry = retry
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            verdict
            if !result.sizes.isEmpty {
                FitMatchSizeStrip(
                    sizes: result.sizes.map { .init(id: $0.id, label: $0.label) },
                    selected: content.preview(previewID)?.id,
                    recommended: result.decision?.verdict == .recommend ? result.decision?.primarySizeID : nil,
                    fitting: result.decision?.verdict == .tryOn ? result.decision?.primarySizeID : nil,
                    accessibilityID: { "fitDecision.size.\($0.label)" }
                ) { previewID = $0 }
                if let row = content.preview(previewID) { measurements(row) }
            }
            if !result.garments.isEmpty {
                DisclosureGroup("비교에 사용한 내 옷") {
                    ForEach(result.garments) { garment in
                        DisclosureGroup(garmentTitle(garment)) {
                            if let comfort = garmentComfort(garment.comfort) {
                                Text(comfort).foregroundStyle(.secondary)
                            }
                            ForEach(garment.measurements ?? []) { metric in
                                garmentMeasurement(metric, garment: garment)
                            }
                        }
                        .padding(.top, 6)
                    }
                }
                .font(.subheadline.weight(.semibold))
                .accessibilityIdentifier("fitDecision.garments")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var verdict: some View {
        VStack(alignment: .leading, spacing: 7) {
            if result.origin == .ai {
                Text(content.source)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("fitDecision.source")
            }
            Text(content.title)
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("fitDecision.title")
            if let note = content.stateMessage {
                Text(note).foregroundStyle(.secondary)
                    .accessibilityIdentifier("fitDecision.status")
            }
            if let retry {
                Button("다시 분석하기", action: retry)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("fitDecision.retry")
            }
            ForEach(Array(content.reasons.prefix(2))) { fact in
                Text(content.sentence(fact, includeSize: result.decision?.verdict == .hold))
            }
            if let first = content.risks.first, !content.reasons.prefix(2).contains(where: { $0.ref == first.ref }) {
                Label(content.sentence(first, includeSize: result.decision?.verdict == .hold),
                      systemImage: "info.circle")
            }
            if let uncertainty = content.uncertainties.first {
                Text(uncertainty).foregroundStyle(.secondary)
            }
            if content.reasons.count > 2 || content.risks.count > 1 || content.uncertainties.count > 1 {
                DisclosureGroup("추가 근거와 주의점") {
                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(content.reasons.dropFirst(2)) { fact in Text(content.sentence(fact)) }
                        ForEach(content.risks.dropFirst()) { fact in
                            Label(content.sentence(fact), systemImage: "info.circle")
                        }
                        ForEach(content.uncertainties.dropFirst(), id: \.self) { note in
                            Text(note).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 6)
                }
                .accessibilityIdentifier("fitDecision.moreEvidence")
            }
            if !content.missingEvidence.isEmpty {
                Text("추가로 확인할 정보 · \(content.missingEvidence.joined(separator: ", "))")
                    .foregroundStyle(.secondary)
            }
            if let guidance = content.guidance {
                Text(guidance)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("fitDecision.guidance")
            }
            if let alternative = content.alternative {
                Divider().padding(.vertical, 2)
                Text("대안 · \(alternative.label)")
                    .font(.subheadline.bold())
                    .accessibilityIdentifier("fitDecision.alternative")
                ForEach(content.alternativeBenefits) { fact in Text(content.sentence(fact)) }
                ForEach(content.alternativeCosts) { fact in
                    Label(content.sentence(fact), systemImage: "info.circle")
                }
                if alternative.stock == .unknown {
                    Text("\(alternative.label) 재고는 쇼핑몰에서 확인해 주세요.")
                        .foregroundStyle(.secondary)
                }
            }
            if let primary = content.primary, primary.stock == .unknown {
                Text("\(primary.label) 재고는 쇼핑몰에서 확인해 주세요.")
                    .foregroundStyle(.secondary)
            }
            if !content.holdFacts.isEmpty {
                DisclosureGroup("사이즈별로 확인한 차이") {
                    ForEach(content.holdFacts) { fact in
                        Text(content.sentence(fact, includeSize: true))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 3)
                    }
                }
            }
        }
        .font(.subheadline)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func garmentTitle(_ garment: FitMatchFitDecisionResult.Garment) -> String {
        [garment.name, garment.size].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
            .nonEmptyFitDecisionTitle ?? "내 옷"
    }

    private func garmentMeasurement(
        _ metric: FitMatchFitDecisionResult.Garment.Measurement,
        garment: FitMatchFitDecisionResult.Garment
    ) -> some View {
        let label = FitMatchFitDecisionPresentation.measurementTitle(code: metric.code, label: metric.label, component: metric.component)
        let garmentValue = "\(metric.value.cm) \(metric.unit)"
        let verified = content.preview(previewID).flatMap { size in
            result.facts.first { $0.sizeId == size.id && $0.code == metric.code && $0.basis == metric.basis &&
                $0.component == metric.component && $0.representation == metric.representation &&
                $0.unit == metric.unit && $0.garmentIds?.contains(garment.id) == true }
        }
        return VStack(alignment: .leading, spacing: 3) {
            Text(label).foregroundStyle(.primary)
            if let verified {
                Text("상품 \(verified.target.cm) \(verified.unit) · 내 옷 \(garmentValue)")
            } else {
                Text("내 옷 \(garmentValue)")
            }
        }
        .font(.footnote)
        .monospacedDigit()
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
        .padding(.vertical, 3)
    }

    private func garmentComfort(_ comfort: String?) -> String? {
        switch comfort {
        case "good", "wellFitting": "입어 본 느낌 · 잘 맞아요"
        case "small": "입어 본 느낌 · 작아요"
        case "large", "big": "입어 본 느낌 · 커요"
        case nil, "unrated": "착용감 기록 없음"
        default: nil
        }
    }

    private func measurements(_ row: FitMatchFitDecisionResult.Size) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("\(row.label) 사이즈 실측")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("fitDecision.measurements")
            switch row.stock {
            case .soldOut: Text("품절").foregroundStyle(.secondary)
            case .stopped: Text("판매 종료").foregroundStyle(.secondary)
            case .unknown: Text("재고 미확인").foregroundStyle(.secondary)
            case .available: EmptyView()
            }
            if row.measurements.isEmpty {
                Text("이 사이즈의 실측 정보가 없어요.").foregroundStyle(.secondary)
            } else {
                ForEach(row.measurements) { metric in
                    measurementRow(metric, in: row.id)
                }
            }
            if let originals = row.originalMeasurements, !originals.isEmpty {
                DisclosureGroup("쇼핑몰 원본 실측") {
                    ForEach(Array(originals.enumerated()), id: \.offset) { index, original in
                        let suffix = original.unit.map { " " + $0 } ?? ""
                        let known = FitMatchFitDecisionPresentation.measurementTitle(
                            code: original.key ?? "", label: original.label
                        )
                        let title = known == "실측 항목" ? "\(known) \(index + 1)" : known
                        LabeledContent(title, value: original.value.map { $0 > 0 ? $0.cm + suffix : "–" } ?? "–")
                            .monospacedDigit()
                            .padding(.vertical, 2)
                    }
                }
                .font(.subheadline.weight(.semibold))
            }
            if result.sizes.count > 1 {
                NavigationLink {
                    List(result.sizes) { row in
                        Section(row.label) {
                            if row.measurements.isEmpty { Text("실측 정보 없음").foregroundStyle(.secondary) }
                            ForEach(row.measurements) { metric in measurementRow(metric, in: row.id) }
                        }
                    }
                    .navigationTitle("전체 실측표")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar(.visible, for: .navigationBar)
                } label: {
                    Label("전체 실측표", systemImage: "ruler")
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44)
                }
                .accessibilityIdentifier("fitDecision.allMeasurements")
            }
        }
        .font(.subheadline)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    private func measurementRow(_ metric: FitMatchFitDecisionResult.Measurement, in size: UUID) -> some View {
        let name = FitMatchFitDecisionPresentation.measurementTitle(code: metric.code, label: metric.label, component: metric.component)
        let value = "\(metric.target.cm) \(metric.unit)"
        let selected = content.selectedFacts(for: metric, in: size)
        return VStack(alignment: .leading, spacing: 4) {
            LabeledContent(name, value: value)
                .monospacedDigit()
            if !selected.isEmpty {
                ForEach(selected) { fact in
                    let gap = fact.delta > 0 ? "+\(fact.delta.cm)" : fact.delta.cm
                    Text("\(content.basisDescription(for: fact)) \(fact.center.cm) \(metric.unit) · 차이 \(gap) \(metric.unit)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } else if let center = metric.center, let delta = metric.delta {
                let basis = metric.count == 1 ? "내 옷" : "내 옷 \(metric.count)벌의 중간값"
                let gap = delta > 0 ? "+\(delta.cm)" : delta.cm
                Text("\(basis) \(center.cm) \(metric.unit) · 차이 \(gap) \(metric.unit)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}


struct FitMatchSavedFitDecisionView: View {
    let result: FitMatchFitDecisionResult
    var directRecords: [RecommendationHistory] = []
    var onRecompare: ((FitMatchHistoryRecompareAction.StartRequest) -> Void)? = nil
    @State private var previewID: UUID?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(result.productName).font(.title3.bold())
                    if let color = result.color { Text(color).foregroundStyle(.secondary) }
                }
                FitMatchFitDecisionView(result: result, previewID: $previewID)
                if !directRecords.isEmpty {
                    DisclosureGroup("당시 한 벌 직접 비교") {
                        ForEach(directRecords) { record in
                            NavigationLink {
                                RecommendationResultView(result: record)
                            } label: {
                                LabeledContent(record.userFit.displayName, value: record.userFit.sizeName)
                                    .frame(minHeight: 44)
                            }
                        }
                    }
                    .font(.subheadline.weight(.semibold))
                }
                if let onRecompare, let route = result.reanalysisRoute {
                    Button("다시 분석하기", systemImage: "arrow.clockwise") { onRecompare(route) }
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("fitDecision.reanalyze")
                }
            }
            .padding(18)
            // The home and history tabs overlay the bottom of this scroll view.
            .padding(.bottom, FitMatchScrollContentMetrics.bottomClearance)
        }
        .navigationTitle("비교 당시 결과")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
    }
}

private extension String {
    var nonEmptyFitDecisionTitle: String? { isEmpty ? nil : self }
}
