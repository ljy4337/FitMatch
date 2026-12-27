#if FITMATCH_QA
import SwiftUI

/// Read-only illustration of a frozen recommendation. Never starts a direct comparison.
struct PersonalSizePreview {
    let snapshot: PersonalSizeSnapshot
    let pick: PersonalSizeSnapshot.Result

    var rows: [PersonalSizeSnapshot.Result] {
        snapshot.sizes.compactMap { size in snapshot.results.first { $0.id == size.id } }
    }

    var examples: [PersonalSizeSnapshot.Garment] {
        let available = rows
        return snapshot.used.filter { item in
            available.allSatisfy { row in
                row.metrics.allSatisfy { metric in
                    item.comparableEvidence(for: metric, size: row.id)?.weight == metric.weight
                }
            }
        }
    }

    var illustration: PersonalSizeSnapshot.Garment? {
        let items = examples
        if snapshot.used.count == 1 { return items.first }
        let sorted = snapshot.supporting.sorted { $0.distance < $1.distance }
        guard let closest = sorted.first,
              sorted.dropFirst().first.map({ $0.distance - closest.distance > 1e-6 }) ?? true
        else { return nil }
        return items.first { $0.id == closest.id && $0.name?.isEmpty == false }
    }

    func values(for row: PersonalSizeSnapshot.Result, garment: PersonalSizeSnapshot.Garment?) -> [Value] {
        row.metrics.compactMap { metric -> Value? in
            if let garment {
                guard let evidence = garment.comparableEvidence(for: metric, size: row.id),
                      evidence.weight == metric.weight else { return nil }
                return Value(metric: metric, owned: evidence.owned)
            }
            return Value(metric: metric, owned: metric.center)
        }
    }

    struct Value: Identifiable {
        let metric: PersonalSizeSnapshot.Metric
        let owned: Double
        var id: String { metric.id }
        var delta: Double { metric.target - owned }
        var difference: String {
            if abs(delta) < 0.000001 { return "같아요" }
            let magnitude = abs(delta) < 0.005 ? "0.01 cm 미만" : "\(abs(delta).cm) cm"
            return (delta > 0 ? "+" : "−") + magnitude
        }
    }
}

struct PersonalSizePreviewCard: View {
    let preview: PersonalSizePreview
    let imageURL: (UUID) -> String?
    @State private var chosenID: UUID?
    @State private var selectedAxis: String?
    @Environment(\.dynamicTypeSize) private var typeSize

    private var garment: PersonalSizeSnapshot.Garment? {
        if let chosenID { return preview.examples.first { $0.id == chosenID } }
        return preview.illustration
    }

    private var values: [PersonalSizePreview.Value] {
        let all = preview.values(for: preview.pick, garment: garment)
        let order = ["C", "D"].contains(preview.snapshot.groupCode)
            ? ["waist_width", "waist_circumference", "hip_width", "hip_circumference",
               "outseam", "total_length", "source_total_length"]
            : ["chest_width", "shoulder_width", "back_length"]
        let primary = order.compactMap { code in all.first { $0.id == code } }
        return Array((primary + all.filter { !order.contains($0.id) }).prefix(3))
    }

    var body: some View {
        FitMatchCard(shadowRadius: 0) {
            VStack(spacing: 12) {
                PersonalExampleMenu(preview: preview, garment: garment, imageURL: imageURL) { chosenID = $0 }
                let columns = typeSize >= .xxLarge ? 1 : max(1, values.count)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: columns), spacing: 10) {
                    ForEach(values) { value in
                        Button {
                            selectedAxis = value.id
                        } label: {
                            let layout = columns == 1 ? AnyLayout(HStackLayout(spacing: 10)) : AnyLayout(VStackLayout(spacing: 4))
                            layout {
                                PersonalAxisIcon(metric: value.metric).frame(width: 40, height: 36)
                                Text(value.metric.title).font(.footnote).foregroundStyle(.secondary)
                                if columns == 1 { Spacer(minLength: 0) }
                                Text(value.difference).font(.headline.monospacedDigit())
                            }
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .accessibilityLabel("\(value.metric.title) 차이 \(value.difference) 상세 보기")
                        .accessibilityIdentifier("preview-axis-" + value.id)
                    }
                }
                Divider()
                Button {
                    selectedAxis = values.first(where: { $0.metric.warning })?.id ?? values.first?.id
                } label: {
                    HStack {
                        Text("다른 사이즈 비교").font(.subheadline.bold())
                        Spacer()
                        if let first = preview.rows.first, let last = preview.rows.last, first.id != last.id,
                           typeSize < .xxLarge {
                            Text("\(first.label) – \(last.label)").font(.subheadline).foregroundStyle(.secondary)
                        }
                        Image(systemName: "chevron.right").font(.footnote.bold())
                    }
                    .frame(minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityIdentifier("personal-size-other-sizes")
            }
            .buttonStyle(.plain)
            .fixedSize(horizontal: false, vertical: true)
        }
        .sheet(isPresented: Binding(get: { selectedAxis != nil }, set: { if !$0 { selectedAxis = nil } })) {
            if let selectedAxis {
                PersonalSizeInspector(preview: preview, imageURL: imageURL, garment: garment, initialAxis: selectedAxis) {
                    chosenID = $0
                }
            }
        }
    }
}

private struct PersonalExampleMenu: View {
    let preview: PersonalSizePreview
    let garment: PersonalSizeSnapshot.Garment?
    let imageURL: (UUID) -> String?
    let choose: (UUID) -> Void

    var body: some View {
        let items = preview.examples
        if items.count > 1 || (garment == nil && !items.isEmpty) {
            Menu {
                ForEach(items) { item in
                    Button {
                        choose(item.id)
                    } label: {
                        if item.id == garment?.id { Label(item.caption, systemImage: "checkmark") }
                        else { Text(item.caption) }
                    }
                }
            } label: {
                HStack {
                    caption
                    Spacer(minLength: 4)
                    Text("옷 변경").font(.footnote).foregroundStyle(.secondary)
                    Image(systemName: "chevron.down").font(.caption.bold())
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .tint(.primary)
            .accessibilityIdentifier("personal-size-illustration")
        } else {
            caption.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var caption: some View {
        HStack(spacing: 9) {
            if let garment, let url = imageURL(garment.id) {
                ProductThumbnailView(imageURLString: url, width: 38, height: 44, cornerRadius: 10)
            }
            Text((garment?.caption ?? PersonalSizePresentation(snapshot: preview.snapshot).comparisonBasis) + " 대비")
                .font(.subheadline.bold()).multilineTextAlignment(.leading)
        }
    }
}

struct PersonalSizeInspector: View {
    let preview: PersonalSizePreview
    let imageURL: (UUID) -> String?
    let garment: PersonalSizeSnapshot.Garment?
    let initialAxis: String
    let choose: (UUID) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var sizeID: UUID?
    @State private var axis: String?
    @State private var showChart = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        NavigationStack {
            ScrollView { content.padding() }
                .navigationTitle("사이즈 비교")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("닫기") { dismiss() } }
                .navigationDestination(isPresented: $showChart) {
                    List(preview.rows) { row in
                        Button {
                            sizeID = row.id
                            showChart = false
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(row.label + (row.id == preview.pick.id ? " · 추천" : "")).font(.headline)
                                Text(row.metrics.map { "\($0.title) \($0.target.cm)cm" }.joined(separator: " · ")).font(.footnote)
                            }
                        }
                    }
                    .navigationTitle("전체 사이즈표")
                }
        }
        .tint(.primary)
        .presentationDragIndicator(.visible)
    }

    var content: some View {
        let rows = preview.rows
        let row = rows.first { $0.id == sizeID } ?? preview.pick
        let values = preview.values(for: row, garment: garment)
        return VStack(spacing: 16) {
            PersonalExampleMenu(preview: preview, garment: garment, imageURL: imageURL, choose: choose)
            if let index = rows.firstIndex(where: { $0.id == row.id }) {
                HStack {
                    stepButton(-1, index, rows)
                    Spacer()
                    VStack {
                        Text(row.label).font(.largeTitle.bold()).accessibilityIdentifier("preview-current-size")
                        Text(row.id == preview.pick.id ? "옷장 전체 추천" : "추천은 \(preview.pick.label)")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer()
                    stepButton(1, index, rows)
                }
            }
            if let selected = values.first(where: { $0.id == (axis ?? initialAxis) }) {
                VStack(spacing: 8) {
                    PersonalAxisIcon(metric: selected.metric).frame(width: 138, height: 122)
                    Text("\(selected.metric.title) \(selected.metric.target.cm)cm").font(.headline)
                    if let basis = selected.metric.measurementBasis { Text(basis).font(.footnote).foregroundStyle(.secondary) }
                }
                .padding().frame(maxWidth: .infinity)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18))
                ForEach(values) { value in
                    Button { axis = value.id } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(value.metric.title)
                                if selected.id == value.id { Image(systemName: "checkmark") }
                                Spacer()
                                Text(value.difference).bold()
                            }
                            Text("\(garment == nil ? "옷장 중앙값" : "내 옷") \(value.owned.cm)cm · 상품 \(value.metric.target.cm)cm")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Divider()
                }
            }
            Button("전체 사이즈표") { showChart = true }.frame(minHeight: 44)
            PrimaryButton(title: "추천으로 돌아가기") { dismiss() }
        }
        .monospacedDigit()
    }

    private func stepButton(_ offset: Int, _ index: Int, _ rows: [PersonalSizeSnapshot.Result]) -> some View {
        let next = index + offset
        return Button {
            if rows.indices.contains(next) { sizeID = rows[next].id }
        } label: {
            Image(systemName: offset < 0 ? "chevron.left" : "chevron.right")
                .frame(width: 44, height: 44).background(Color(.secondarySystemBackground), in: Circle())
        }
        .disabled(!rows.indices.contains(next))
        .accessibilityLabel(offset < 0 ? "한 사이즈 작게" : "한 사이즈 크게")
    }
}

private struct PersonalAxisIcon: View {
    let metric: PersonalSizeSnapshot.Metric

    private var endpoints: (CGPoint, CGPoint)? {
        switch (metric.code, metric.basis) {
        case ("chest_width", "chest_pit_to_pit"): (.init(x: 11,y: 20), .init(x: 33,y: 20))
        case ("shoulder_width", "shoulder_seam_to_seam"): (.init(x: 12,y: 9), .init(x: 32,y: 9))
        case ("back_length", "back_neck_to_hem"): (.init(x: 22,y: 8), .init(x: 22,y: 35))
        default: nil
        }
    }

    var body: some View {
        if let (start, end) = endpoints {
            Canvas { context, size in
                context.scaleBy(x: size.width / 44, y: size.height / 39)
                var outline = Path()
                outline.addLines([.init(x:16,y:6),.init(x:11,y:8),.init(x:7,y:12),.init(x:2,y:30),
                    .init(x:8,y:32),.init(x:11,y:22),.init(x:11,y:35),.init(x:33,y:35),
                    .init(x:33,y:22),.init(x:36,y:32),.init(x:42,y:30),.init(x:37,y:12),
                    .init(x:33,y:8),.init(x:28,y:6),.init(x:27,y:2),.init(x:17,y:2),.init(x:16,y:6)])
                for x: CGFloat in [11, 33] { outline.move(to: .init(x:x,y:10)); outline.addLine(to: .init(x:x,y:22)) }
                outline.move(to: .init(x:16,y:6))
                outline.addQuadCurve(to: .init(x:28,y:6), control: .init(x:22,y:10))
                context.stroke(outline, with: .color(.secondary), lineWidth: 1)
                var arrow = Path()
                arrow.move(to: start)
                arrow.addLine(to: end)
                for (point, direction) in [(start, CGFloat(1)), (end, CGFloat(-1))] {
                    for sign: CGFloat in [-1,1] {
                        arrow.move(to: point)
                        let vertical = start.x == end.x
                        arrow.addLine(to: .init(x: point.x + (vertical ? sign : direction)*3,
                                                y: point.y + (vertical ? direction : sign)*3))
                    }
                }
                context.stroke(arrow, with: .color(.primary), style: .init(lineWidth: 1.8, lineCap: .round))
            }.accessibilityHidden(true)
        } else {
            Image(systemName: "ruler").font(.title2).foregroundStyle(.secondary).accessibilityHidden(true)
        }
    }
}
#endif
