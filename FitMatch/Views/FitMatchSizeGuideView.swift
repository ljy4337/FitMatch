import SwiftUI

struct FitMatchSizeGuideView: View {
    typealias Pick = FitMatchSizeAdvice.Pick
    let guide: FitMatchSizeGuide
    let kind: String
    let shop: String
    let items: [UUID: UserFit]
    let stock: (UUID) -> FitMatchDiscovery.Stock
    let alternate: String?
    let priorFit: String?
    @Binding var previewID: UUID?
    let processingID: UUID?
    let select: (UUID) -> Void
    let rate: (() -> Void)?
    let originalSize: (UUID) -> ProductSize?
    @State private var chart = false
    @Environment(\.dynamicTypeSize) private var typeSize

    private var shown: Pick {
        guide.table.first(where: { $0.id == previewID }) ?? guide.choice
    }

    var body: some View {
        let row = shown
        let status = stock(row.id)
        let unavailable = Set(guide.table.filter {
            let state = stock($0.id)
            return state == .soldOut || state == .stopped
        }.map(\.id))
        let fittingTradeoff = guide.tryOnTradeoff(excluding: unavailable)
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 7) {
                Text(guide.isAI ? "OpenAI 판단" : "실측 기준").foregroundStyle(.secondary)
                Text(guide.hold
                     ? fittingTradeoff == nil ? "이번에는 구매를 보류하세요" : "구매 전 \(guide.choice.size.label)을 입어보세요"
                     : guide.heading(for: row, stock: status))
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("personal-size-decision")
                if !guide.hold, row.id != guide.choice.id {
                    Text(guide.heading(for: guide.choice, stock: stock(guide.choice.id)))
                        .bold()
                        .accessibilityIdentifier("fitGuide.baseDecision")
                }
                if let fittingTradeoff {
                    Text(fittingTradeoff).font(.subheadline)
                    Text(guide.tryOnAction).font(.subheadline)
                        .accessibilityIdentifier("fitGuide.tryOnAction")
                } else if guide.hold {
                    if let reason = guide.purchaseCheck(for: guide.choice, kind: kind, stock: stock(guide.choice.id)) {
                        Text(reason).font(.subheadline)
                    }
                    Text("매장에서 직접 입어보고 핏을 확인한 뒤 결정하세요.")
                        .font(.subheadline)
                        .accessibilityIdentifier("fitGuide.holdAction")
                }
                if guide.hold, let previewID, previewID == row.id {
                    Text("\(row.size.label) 실측 미리보기").foregroundStyle(.secondary)
                }
                if status == .soldOut && guide.hold && previewID != nil {
                    Text("\(row.size.label) 사이즈는 품절이에요.")
                        .accessibilityIdentifier("personal-size-stock")
                } else if !guide.hold, status == .soldOut {
                    Text(row.id == guide.choice.id
                         ? alternate ?? "같은 핏을 원하면 재입고를 기다려 보세요."
                         : "이 사이즈는 재입고 후 구매할 수 있어요.")
                        .accessibilityIdentifier("personal-size-stock")
                } else if !guide.hold, status == .stopped {
                    Text("구매할 수 있는 상품을 다시 확인해 주세요.")
                        .accessibilityIdentifier("personal-size-stock")
                }
                if !guide.hold, let check = guide.purchaseCheck(for: row, kind: kind, stock: status) {
                    Label(check, systemImage: "exclamationmark.triangle")
                        .font(.subheadline.weight(.medium))
                        .accessibilityIdentifier("personal-size-held-caution")
                }
                if !guide.hold || previewID != nil {
                    Text(guide.insight(for: row, kind: kind))
                        .font(.subheadline).lineSpacing(3)
                        .accessibilityIdentifier("fitGuide.insight")
                }
                if !guide.hold, let caveat = guide.choice.caveat { Text(caveat) }
                if !guide.hasGoodFit && guide.choice.items.allSatisfy({ $0.comfort == nil }) {
                    Text("착용감 기록이 없어 내 옷의 실측으로 비교했어요.").foregroundStyle(.secondary)
                }
                if !unavailable.contains(row.id), let tip = guide.tradeoff(for: row, excluding: unavailable) {
                    Text(tip)
                        .font(.subheadline)
                        .accessibilityIdentifier("fitGuide.tradeoff")
                }
                if status == .unknown, !guide.hold || previewID != nil {
                    Text("\(row.size.label) 재고는 쇼핑몰에서 확인해 주세요.")
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("personal-size-stock")
                }
                if guide.usedFeedback { Text(guide.choice.reason) }
                else if let priorFit { Text(priorFit).foregroundStyle(.secondary) }
            }
            .font(.footnote)
            .fixedSize(horizontal: false, vertical: true)

            FitMatchSizeStrip(sizes: guide.snapshot.sizes, selected: guide.hold ? previewID : row.id,
                              recommended: guide.recommends && !unavailable.contains(guide.choice.id) ? guide.choice.id : nil,
                              fitting: fittingTradeoff == nil ? nil : guide.choice.id) {
                previewID = $0
            }

            if !guide.hold || previewID != nil { matrix(row) }
            if let rate {
                Button("입어 본 느낌 남기기", action: rate)
                    .font(.subheadline.bold()).frame(minHeight: 44)
                    .accessibilityIdentifier("personal-size-rate")
            }
            Button { chart = true } label: {
                HStack {
                    Label("전체 실측표", systemImage: "ruler")
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                }
                .font(.subheadline.bold()).frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("fitGuide.chart")
            .sheet(isPresented: $chart) { fullChart(row) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func matrix(_ row: Pick) -> some View {
        let columns = Array(guide.axes(row).prefix(3))
        let compact = typeSize < .xxLarge && columns.allSatisfy { $0.title.count <= 5 }
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("내 \(kind)\(kind.guideHasFinalConsonant ? "과" : "와") 비교").font(.subheadline.bold())
                Spacer()
                Text("단위 cm").font(.caption).foregroundStyle(.secondary)
            }
            .padding(.bottom, 10)
            if compact {
                line("상품", columns: columns) { axis in axis.title }
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.bottom, 8)
            }
            productLine(row, columns: columns, compact: compact)
            ForEach(guide.choice.items) { item in
                ownedLine(item, columns: columns, compact: compact)
                Divider()
            }
        }
        .monospacedDigit()
    }

    private func productLine(_ row: Pick, columns: [FitMatchSizeAdvice.Axis], compact: Bool) -> some View {
        let name = "\(shop) \(row.size.label)"
        let facts = columns.map { "\($0.title) \($0.target.cm)cm" }.joined(separator: ", ")
        return line(name, columns: columns, compact: compact) { $0.target.cm }
            .font(.subheadline.bold())
            .frame(minHeight: 48)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 13))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(name + ", " + facts)
            .accessibilityIdentifier("fitGuide.product")
    }

    private func ownedLine(_ item: PersonalSizeSnapshot.Garment, columns: [FitMatchSizeAdvice.Axis],
                           compact: Bool) -> some View {
        let local = items[item.id]
        let values: [String: Double] = guide.measurements[item.id] ?? [:]
        let name = local?.brandName.nonEmptyGuideText ?? local?.sourceName.nonEmptyGuideText
        let brand: String = name ?? item.name ?? "내 옷"
        let label: String = item.size ?? local?.sizeName ?? ""
        var spoken: [String] = [brand]
        if let title = item.name, title != brand { spoken.append(title) }
        if !label.isEmpty { spoken.append("보유 사이즈 " + label) }
        for axis in columns {
            if let number = values[axis.code] { spoken.append(axis.title + " " + number.cm + "cm") }
        }
        let speech = spoken.joined(separator: ", ")
        return Button { select(item.id) } label: {
            line(brand, columns: columns, compact: compact, garment: item, size: label) { axis in
                values[axis.code]?.cm ?? "–"
            }
            .font(.subheadline.weight(.semibold))
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(local == nil || processingID != nil)
        .accessibilityLabel(speech)
        .accessibilityHint("이 옷과의 상세 비교를 열고 기록에 저장해요")
        .accessibilityIdentifier("fitGuide.garment.\(item.id)")
    }

    private func line(_ name: String, columns: [FitMatchSizeAdvice.Axis], compact: Bool = true,
                      garment: PersonalSizeSnapshot.Garment? = nil, size: String? = nil,
                      value: @escaping (FitMatchSizeAdvice.Axis) -> String) -> some View {
        let layout = compact ? AnyLayout(HStackLayout(spacing: 3)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
        return layout {
            HStack(spacing: 7) {
                if let garment, let item = items[garment.id] {
                    ProductThumbnailView(imageURLString: item.imageURLStringForDisplay, category: item.category,
                                         width: 34, height: 41, cornerRadius: 8)
                        .accessibilityHidden(true)
                }
                if let size {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(name).font(.caption).foregroundStyle(.secondary)
                        HStack(spacing: 4) {
                            Text(size)
                            if let garment, let item = items[garment.id] {
                                if processingID == item.id { ProgressView().controlSize(.small) }
                                else { Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary) }
                            }
                        }
                    }
                } else { Text(name) }
            }
            .multilineTextAlignment(.leading)
            .frame(minWidth: compact ? 98 : nil, maxWidth: .infinity, alignment: .leading)
            ForEach(columns) { axis in
                HStack(spacing: 3) {
                    if !compact { Text(axis.title).foregroundStyle(.secondary); Spacer() }
                    Text(value(axis))
                }
                .frame(maxWidth: .infinity)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 7)
        .padding(.vertical, compact ? 3 : 10)
    }

    private func fullChart(_ row: Pick) -> some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(guide.snapshot.productName).font(.headline)
                    ScrollView(.horizontal) {
                        Grid(alignment: .trailing, horizontalSpacing: 20, verticalSpacing: 14) {
                            GridRow {
                                Text("사이즈")
                                ForEach(guide.axes(row)) { Text($0.title) }
                            }
                            .foregroundStyle(.secondary)
                            ForEach(guide.table) { size in
                                GridRow {
                                    Text(size.size.label)
                                    ForEach(guide.axes(size)) { Text($0.target.cm) }
                                }
                                .fontWeight((!guide.hold || previewID != nil) && row.id == size.id ? .bold : .regular)
                            }
                        }
                        .font(.subheadline).monospacedDigit().padding(.vertical, 6)
                    }
                    Text("내 옷과 비교 가능한 실측 · 단위 cm").font(.caption).foregroundStyle(.secondary)
                    ForEach(guide.table) { size in
                        if let productSize = originalSize(size.id) {
                            let rows = MeasurementResolver.sourceDisplayRows(records: productSize.measurementRecords,
                                                                          includeAllRecords: true)
                            if !rows.isEmpty {
                                Divider()
                                DisclosureGroup("\(size.size.label) 쇼핑몰 원본 실측") {
                                    ForEach(rows) { measurement in
                                        LabeledContent(measurement.title, value: measurement.valueText)
                                    }
                                    .padding(.vertical, 5)
                                }
                            }
                        }
                    }
                }.padding(20)
            }
            .navigationTitle("사이즈별 실측")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("확인") { chart = false } } }
        }
        .tint(.primary)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

private extension String {
    var nonEmptyGuideText: String? { isEmpty ? nil : self }
}

struct FitMatchGuideProductHeader: View {
    let product: Product
    let color: String?
    let group: String?
    @ObservedObject private var comparisonFavorites = FavoriteProductStore.shared

    var body: some View {
        HStack(spacing: 12) {
            ProductThumbnailView(imageURLString: product.imageURLStringForDisplay,
                                 category: product.category, width: 69, height: 78, cornerRadius: 13)
            VStack(alignment: .leading, spacing: 4) {
                Text(product.sourceDisplayName).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text(product.name).font(.subheadline.bold()).fixedSize(horizontal: false, vertical: true)
                Text([color, group]
                    .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if let url = FavoriteProductStore.normalizedURLString(product.sourceURLString),
               FitMatchProductURLOpeningAction.destination(for: product) != nil {
                let saved = comparisonFavorites.isFavorite(url)
                Button { _ = comparisonFavorites.toggle(url) } label: {
                    Image(systemName: saved ? "heart.fill" : "heart")
                        .foregroundStyle(saved ? .red : .primary)
                        .font(.title3).frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(saved ? "관심 해제" : "관심 등록")
            }
        }
        Divider()
    }
}

/// With no comparable garment, show only the retailer's original measurements.
/// No recommendation, history, or registration selection is made here.
struct FitMatchSourceSizePreview: View {
    let product: Product
    @State private var focusedID: UUID?

    var body: some View {
        let sizes = product.sizes.sorted { $0.displayOrder < $1.displayOrder }
        let focus = sizes.first { $0.id == focusedID }
        let shown = focus.map { [$0] } ?? sizes
        if !sizes.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("쇼핑몰 실측").font(.subheadline.bold())
                    Spacer()
                    if focus != nil {
                        Button("전체 실측표") { focusedID = nil }
                            .buttonStyle(.plain).font(.subheadline.weight(.semibold))
                            .accessibilityIdentifier("fitGuide.allOriginals")
                    }
                }
                .frame(minHeight: 44)
                FitMatchSizeStrip(
                    sizes: sizes.map { .init(id: $0.id, label: $0.name.fitMatchDisplaySizeName) },
                    selected: focus?.id
                ) { focusedID = $0 }
                ForEach(shown) { size in
                    let facts = MeasurementResolver.sourceDisplayRows(
                        records: size.measurementRecords, includeAllRecords: true
                    )
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(size.name.fitMatchDisplaySizeName) 사이즈 실측")
                            .font(.subheadline.bold())
                            .accessibilityIdentifier("fitGuide.original.\(size.id)")
                        if facts.isEmpty {
                            Text("이 사이즈의 실측 정보가 없어요.").foregroundStyle(.secondary)
                        }
                        ForEach(facts) { row in
                            LabeledContent(row.title, value: row.valueText)
                                .monospacedDigit()
                        }
                    }
                    .font(.subheadline)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
                }
            }
        }
    }
}
