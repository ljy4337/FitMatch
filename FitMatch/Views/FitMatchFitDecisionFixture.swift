#if DEBUG && targetEnvironment(simulator)
import SwiftUI

/// Called only by the in-memory UI-test host. No retailer or model is called.
struct FitMatchFitDecisionFixture: View {
    let result: FitMatchFitDecisionResult
    @State private var previewID: UUID?
    @Environment(\.dismiss) private var dismiss

    static var mode: String? {
        let args = ProcessInfo.processInfo.arguments
        guard args.contains("-fitmatchUITesting"), let flag = args.firstIndex(of: "-qaFitDecisionV2"),
              args.indices.contains(flag + 1) else { return nil }
        return args[flag + 1]
    }

    static var showsLiveFixture: Bool { mode != nil && !ProcessInfo.processInfo.arguments.contains("-qaFitDecisionHistoryOnly") }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(result.productName).font(.title3.bold())
                    FitMatchFitDecisionView(result: result, previewID: $previewID)
                    NavigationLink("비교 당시 결과 보기") {
                        FitMatchSavedFitDecisionView(result: result)
                    }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("fitDecision.fixture.reopen")
                }
                .padding(18)
            }
            .navigationTitle("내 사이즈 찾기")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("닫기") { dismiss() }.accessibilityIdentifier("fitDecision.fixture.close")
                }
            }
        }
        .preferredColorScheme(ProcessInfo.processInfo.arguments.contains("-qaFitDecisionDark") ? .dark : nil)
    }

    static func make(owner: UUID, mode: String) -> FitMatchFitDecisionResult? {
        typealias Result = FitMatchFitDecisionResult
        let table: [(String, [Double])] = [
            ("S", [60, 55, 64.5]), ("M", [63, 56.5, 66.5]), ("L", [66, 58, 68.5]),
            ("XL", [70, 60, 71.5]), ("XXL", [74, 62, 72.5]), ("3XL", [78, 64, 73.5]), ("4XL", [82, 66, 74.5])
        ]
        let owned: [Double] = [75, 53, 76]
        let codes = ["chest_width", "shoulder_width", "back_length"]
        let bases = ["chest_pit_to_pit", "shoulder_seam_to_seam", "back_neck_to_hem"]
        let ids = table.indices.map { index in
            UUID(uuidString: "A0000000-0000-0000-0000-00000000000\(index + 1)")!
        }
        let mainID = ids[4], spaciousID = ids[5]
        let garment = Result.Garment(id: UUID(uuidString: "A0000000-1111-0000-0000-000000000001")!,
            name: "내 아우터", size: "3XL", comfort: "good", fit: nil,
            measurements: codes.indices.map { i in
                .init(code: codes[i], basis: bases[i], unit: "cm", label: nil,
                      component: nil, representation: nil, value: owned[i])
            })
        let sizes: [Result.Size] = table.indices.map { index in
            let (label, values) = table[index]
            return .init(id: ids[index], label: label, stock: .available,
                measurements: values.indices.map { i in
                    .init(code: codes[i], basis: bases[i], unit: "cm", label: nil, component: nil, representation: nil,
                          cohortKey: nil, target: values[i], center: owned[i], delta: values[i] - owned[i],
                          count: 1, good: 1, lo: owned[i], hi: owned[i])
                })
        }
        var facts: [Result.Fact] = []
        for (index, size) in sizes.enumerated() {
            for i in codes.indices {
                let metric = size.measurements[i]
                facts.append(.init(
                    ref: "r\(index).\(codes[i])", sizeId: size.id, comparisonSizeId: nil, code: codes[i],
                    basis: bases[i], unit: "cm", label: nil, component: nil, representation: nil, cohortKey: nil,
                    delta: metric.target - owned[i], center: owned[i], target: metric.target, count: 1, good: 1,
                    garmentIds: [garment.id]
                ))
            }
        }
        for (index, compared) in [(4, 5), (5, 4)] {
            for i in codes.indices {
                let target = table[index].1[i], base = table[compared].1[i]
                facts.append(.init(
                    ref: "alt\(index).\(codes[i])", sizeId: ids[index], comparisonSizeId: ids[compared],
                    code: codes[i], basis: bases[i], unit: "cm", label: nil, component: nil, representation: nil,
                    cohortKey: nil, delta: target - base, center: base, target: target, count: 0, good: 0, garmentIds: nil
                ))
            }
        }
        let result: Result.Decision?
        switch mode {
        case "disabled": result = nil
        case "hold":
            result = .init(schemaVersion: Result.schema, verdict: .hold, primarySizeID: nil, alternativeSizeID: nil,
                           reasonRefs: [], riskRefs: [], conditionCode: nil, alternativeBenefitRefs: [], alternativeCostRefs: [],
                           uncertaintyCodes: [], holdEvidenceBySize: ids.enumerated().map {
                .init(sizeID: $0.element, refs: ["r\($0.offset).back_length"])
            }, missingEvidenceCodes: [])
        case "insufficientEvidence":
            result = .init(schemaVersion: Result.schema, verdict: .insufficientEvidence, primarySizeID: nil,
                           alternativeSizeID: nil, reasonRefs: [], riskRefs: [], conditionCode: nil,
                           alternativeBenefitRefs: [], alternativeCostRefs: [], uncertaintyCodes: ["singleObservation"],
                           holdEvidenceBySize: [], missingEvidenceCodes: ["structure"],
                           guidance: "상품의 어깨 구조를 확인해 보세요. 비슷한 구조의 내 옷 실측을 추가하면 비교에 도움이 돼요.")
        default:
            let conditional = mode == "conditional"
            let haveAlternative = mode == "tryOn" || conditional
            let index = conditional ? 5 : 4
            let alternateIndex = conditional ? 4 : 5
            result = .init(schemaVersion: Result.schema, verdict: conditional ? .conditional : (mode == "recommend" ? .recommend : .tryOn),
                           primarySizeID: conditional ? spaciousID : mainID,
                           alternativeSizeID: haveAlternative ? ids[alternateIndex] : nil,
                           reasonRefs: ["r\(index).chest_width"], riskRefs: ["r\(index).shoulder_width", "r\(index).back_length"],
                           conditionCode: conditional ? "moreRoom" : nil,
                           alternativeBenefitRefs: haveAlternative ? ["alt\(alternateIndex).\(conditional ? "shoulder_width" : "chest_width")"] : [],
                           alternativeCostRefs: haveAlternative ? ["alt\(alternateIndex).\(conditional ? "chest_width" : "shoulder_width")"] : [],
                           uncertaintyCodes: ["singleObservation", "unknownShoulderStructure"],
                           holdEvidenceBySize: [], missingEvidenceCodes: [])
        }
        let snapshot = Result(
            schemaVersion: Result.schema, requestId: UUID(uuidString: "A0000000-2222-0000-0000-000000000001")!, ownerId: owner,
            productId: UUID(uuidString: "A0000000-3333-0000-0000-000000000001")!,
            variantId: UUID(uuidString: "A0000000-4444-0000-0000-000000000001")!,
            requestedGroup: nil, productName: "심리스 다운재킷 · 비교 예시", sourceURL: nil, color: "네이비",
            groupCode: "B", createdAt: "2027-01-01T04:00:00.000Z", origin: result == nil ? .measurementsOnly : .ai,
            state: result == nil ? .unavailable : .ready, failureCode: result == nil ? "disabled" : nil,
            inputVersion: "mock-snapshot-1", cacheHit: false, sizes: sizes, garments: [garment], facts: facts,
            decision: result, directRecordIds: []
        )
        guard (try? snapshot.validate(owner: owner)) != nil else { return nil }
        return snapshot
    }
}
#endif
