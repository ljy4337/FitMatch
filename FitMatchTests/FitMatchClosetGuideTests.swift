import Foundation
import Testing
@testable import FitMatch

@MainActor
struct FitMatchClosetGuideTests {
    @Test func shirtsAndTeesKeepSeparateRangesAndPreferTheCommonLength() throws {
        let musinsa = garment("예시 셔츠", brand: "무신사", size: "M", kind: .shirt, comfort: .good,
                             facts: [.chestWidthPitToPit: 54, .shoulderWidthSeamToSeam: 46, .bodyLengthBackNeckToHem: 73])
        let zara = garment("스트라이프 셔츠", brand: "ZARA", size: "L", kind: .shirt, comfort: .good,
                          facts: [.chestWidthPitToPit: 56, .shoulderWidthSeamToSeam: 45, .bodyLengthBackNeckToHem: 73])
        let tee = garment("반팔 티셔츠", brand: "무신사", size: "L", kind: .shortSleeve, comfort: .good,
                         facts: [.chestWidthPitToPit: 65, .bodyLengthBackNeckToHem: 71])
        let sections = FitMatchClosetGuide.sections(in: [musinsa, zara, tee])
        #expect(sections.map { $0.kind.title } == ["셔츠", "티셔츠"])

        let shirts = try #require(sections.first)
        let finding = FitMatchClosetGuide.finding(in: shirts)
        #expect(finding.title == "총장 73cm를 먼저 보세요")
        #expect(finding.readings.map(\.centimeters) == ["54~56cm", "45~46cm", "73cm"])
        #expect(Set(finding.evidence.map(\.id)) == Set([musinsa.id, zara.id]))
    }

    @Test func oneKnownFitCanExplainWidthAgainstAnActuallySmallGarment() throws {
        let loose = garment("크루넥 티셔츠", brand: "무신사", size: "L", kind: .shortSleeve, comfort: .good,
                           facts: [.chestWidthPitToPit: 55])
        let tight = garment("크루넥 티셔츠", brand: "유니클로", size: "M", kind: .shortSleeve, comfort: .small,
                           facts: [.chestWidthPitToPit: 46])
        let section = try #require(FitMatchClosetGuide.sections(in: [loose, tight]).first)
        let finding = FitMatchClosetGuide.finding(in: section)
        #expect(finding.readings.map(\.centimeters) == ["55cm"])
        #expect(finding.explanation.contains("유니클로 M(46cm)보다 9cm 넓어요"))
        #expect(finding.otherItems.map(\.id) == [tight.id])

        loose.wearFeedback = .init(comfort: nil)
        let updated = FitMatchClosetGuide.finding(in: section)
        #expect(updated.readings.isEmpty)
        #expect(updated.evidence.isEmpty)
        #expect(updated.title == "잘 맞았던 옷이 있나요?")
    }

    @Test func excludesMismatchedLengthBasisConflictingDuplicatesAndInactiveItems() throws {
        let back = garment("블루 셔츠", brand: "예시", size: "M", kind: .shirt, comfort: .good,
                          facts: [.bodyLengthBackNeckToHem: 73, .chestWidthPitToPit: 54])
        let front = garment("화이트 셔츠", brand: "예시", size: "L", kind: .shirt, comfort: .good,
                           facts: [.bodyLengthFrontShoulderSeamToHem: 73, .chestWidthPitToPit: 56])
        let removed = garment("삭제된 셔츠", brand: "예시", size: "S", kind: .shirt, comfort: .good,
                             facts: [.chestWidthPitToPit: 65])
        removed.markAsDeletedClosetItem()
        let section = try #require(FitMatchClosetGuide.sections(in: [back, front, removed]).first)
        #expect(section.items.count == 2)
        #expect(FitMatchClosetGuide.finding(in: section).readings.map(\.title) == ["가슴단면"])

        back.measurementRecords.append(fact(.chestWidthPitToPit, value: 48))
        let conflicting = FitMatchClosetGuide.finding(in: section)
        #expect(conflicting.readings.isEmpty)
        #expect(conflicting.explanation.contains("측정 기준이 달라요"))
    }

    private func garment(_ title: String, brand: String, size: String, kind: ClosetDetailCategory,
                         comfort: FitMatchWearComfort, facts: [MeasurementCode: Double]) -> UserFit {
        let item = UserFit(brandName: brand, productName: title, category: .top, detailCategory: kind,
                           sizeName: size, measurements: .init(shoulder: 0, chest: 0, totalLength: 0, sleeveLength: 0), fitMemo: "", satisfaction: 0)
        item.comparisonGroup = .tops
        item.wearFeedback = .init(comfort: comfort)
        item.measurementRecords = facts.map { fact($0, value: $1) }
        return item
    }

    private func fact(_ code: MeasurementCode, value: Double) -> GarmentMeasurementRecord {
        GarmentMeasurementRecord(value: value, measurementCode: code, displayKind: code.presentationDisplayKind ?? .unknown,
                                 methodSource: "fixture", inputSource: .importedSizeChart, mappingVersion: "fixture",
                                 rawLabel: code.rawValue, evidenceLevel: .officialDiagram, semanticStatus: .mapped)
    }
}
