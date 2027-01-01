//
//  FitMatchApp.swift
//  FitMatch
//
//  Created by 이진영 on 7/3/26.
//

import SwiftUI
import SwiftData
import UIKit

@main
struct FitMatchApp: App {
    @AppStorage(AtelierAppearance.storageKey) private var appearance = AtelierAppearance.system
    @State private var store: FitMatchStartupAction.ContainerOutcome

    init() {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-fitmatchUITesting") {
            UIView.setAnimationsEnabled(false)
        }
        if arguments.contains("-fitmatchResetOnboarding") {
            UserDefaults.standard.removeObject(forKey: "FitMatch.hasCompletedOnboarding")
        }
        if arguments.contains("-fitmatchResetCategoryMappings") {
            UserDefaults.standard.removeObject(forKey: "FitMatch.sourceCategoryMappings")
        }
        #if FITMATCH_QA && targetEnvironment(simulator)
        if arguments.contains("-fitmatchUITesting"),
           arguments.contains("-fitmatchUITestingStorageOutOfSpace"),
           Self.argumentValue(after: "-fitmatchUITestingPersistentStore", in: arguments) != nil {
            _store = State(initialValue: .failed(CocoaError(.fileWriteOutOfSpace)))
            return
        }
        #endif
        #endif
        _store = State(initialValue: Self.openStore())
    }

    private static func openStore() -> FitMatchStartupAction.ContainerOutcome {
        FitMatchStartupAction.makeContainer {
            let schema = Schema(versionedSchema: FitMatchSchemaV2.self)
            let container: ModelContainer
            #if DEBUG
            let arguments = ProcessInfo.processInfo.arguments
            if let persistentStoreName = Self.argumentValue(
                after: "-fitmatchUITestingPersistentStore",
                in: arguments
            ) {
                let supportDirectory = try FileManager.default.url(
                    for: .applicationSupportDirectory,
                    in: .userDomainMask,
                    appropriateFor: nil,
                    create: true
                )
                let safeStoreName = persistentStoreName
                    .replacingOccurrences(of: "/", with: "-")
                let configuration = ModelConfiguration(
                    schema: schema,
                    url: supportDirectory.appendingPathComponent("\(safeStoreName).store")
                )
                container = try ModelContainer(
                    for: schema,
                    migrationPlan: FitMatchSchemaMigrationPlan.self,
                    configurations: [configuration]
                )
            } else if arguments.contains("-fitmatchUITesting") {
                let configuration = ModelConfiguration(
                    schema: schema,
                    isStoredInMemoryOnly: true
                )
                container = try ModelContainer(
                    for: schema,
                    migrationPlan: FitMatchSchemaMigrationPlan.self,
                    configurations: [configuration]
                )
            } else {
                container = try ModelContainer(
                    for: schema,
                    migrationPlan: FitMatchSchemaMigrationPlan.self
                )
            }
            #else
            container = try ModelContainer(
                for: schema,
                migrationPlan: FitMatchSchemaMigrationPlan.self
            )
            #endif
            #if DEBUG
            if arguments.contains("-fitmatchUITestSeedExistingData") {
                try Self.seedExistingUserData(in: container)
                UserDefaults.standard.set(true, forKey: "FitMatch.hasCompletedOnboarding")
            }
            #endif
            return container
        }
    }

    #if DEBUG
    private static func argumentValue(after key: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: key),
              arguments.indices.contains(index + 1) else {
            return nil
        }
        return arguments[index + 1]
    }

    @MainActor
    static func seedExistingUserData(in container: ModelContainer) throws {
        let context = container.mainContext
        guard try context.fetchCount(FetchDescriptor<UserFit>()) == 0 else { return }

        #if DEBUG && FITMATCH_QA && targetEnvironment(simulator)
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-fitmatchUITesting"), args.contains("-qaClosetGuideSamples"),
           container.configurations.allSatisfy({ $0.isStoredInMemoryOnly }) {
            func add(_ name: String, _ brand: String, _ size: String, _ kind: ClosetDetailCategory,
                     _ comfort: FitMatchWearComfort, _ width: Double, _ shoulder: Double, _ length: Double) {
                let item = UserFit(brandName: brand, productName: name, category: .top, detailCategory: kind,
                    sizeName: size, measurements: .init(shoulder: shoulder, chest: width, totalLength: length,
                    sleeveLength: 0), fitMemo: "", satisfaction: 3)
                item.comparisonGroup = .tops
                item.wearFeedback = .init(comfort: comfort)
                let facts: [(MeasurementCode, Double)] = [(.chestWidthPitToPit, width),
                    (.shoulderWidthSeamToSeam, shoulder), (.bodyLengthBackNeckToHem, length)]
                item.measurementRecords = facts.map { code, value in
                    GarmentMeasurementRecord(value: value, measurementCode: code,
                        displayKind: code.presentationDisplayKind ?? .unknown, methodSource: "fixture",
                        inputSource: .importedSizeChart, mappingVersion: "fixture", rawLabel: code.rawValue,
                        evidenceLevel: .officialDiagram, semanticStatus: .mapped, userFit: item)
                }
                context.insert(item)
            }
            add("스트라이프 코튼 셔츠", "ZARA", "L", .shirt, .good, 56, 45, 73)
            add("릴렉스 핏 셔츠", "무신사", "M", .shirt, .good, 54, 46, 73)
            add("크루넥 티셔츠", "유니클로", "M", .shortSleeve, .small, 46, 42, 68)
            add("코튼 크루넥 티셔츠", "무신사", "L", .shortSleeve, .good, 55, 47, 70)
            try context.save()
            return
        }
        #endif

        let brand = Brand(name: "기존 브랜드")
        let measurements = GarmentMeasurements(
            shoulder: 48,
            chest: 54,
            totalLength: 70,
            sleeveLength: 24
        )
        let scoped = ProcessInfo.processInfo.arguments.contains("-fitmatchScopedScoreFixture")
        let reference = GarmentMeasurements(shoulder: 37, chest: 42.5, totalLength: 0, sleeveLength: 0)
        let target = GarmentMeasurements(shoulder: 38.5, chest: 43, totalLength: 0, sleeveLength: 0)
        let size = ProductSize(name: scoped ? "L (KR 77)" : "M", measurements: scoped ? target : measurements)
        let product = Product(
            name: "기존 비교상품",
            brand: brand,
            category: .top,
            sourceURLString: "https://www.musinsa.com/products/existing-ui-test",
            sourceName: "무신사",
            sizes: [size]
        )
        let item = UserFit(
            sourceName: "직접 입력",
            brandName: "기존 브랜드",
            gender: .unisex,
            productName: "기존 상의",
            category: .top,
            detailCategory: .shortSleeve,
            sizeName: scoped ? "L" : "M",
            measurements: scoped ? reference : measurements,
            fitMemo: "업데이트 보존 검증",
            satisfaction: 5,
            isRepresentative: true
        )
        var comparison: MeasurementComparisonResult?
        if scoped {
            item.comparisonGroup = .tops
            comparison = MeasurementComparisonEngine().compareAuthorizedEvidence([
                .init(measurementCode: "chest_width", referenceValue: 42.5, targetValue: 43,
                      difference: 0.5, absoluteDifference: 0.5, unitCode: "cm", basisCode: "verified",
                      weight: 2, requirementMode: "OPTIONAL", priority: 1),
                .init(measurementCode: "shoulder_width", referenceValue: 37, targetValue: 38.5,
                      difference: 1.5, absoluteDifference: 1.5, unitCode: "cm", basisCode: "verified",
                      weight: 1, requirementMode: "OPTIONAL", priority: 2)
            ], minimumComparableCount: 2)
            guard comparison != nil else { throw CocoaError(.coderInvalidValue) }
        }
        let history = RecommendationHistory(
            product: product,
            recommendedSize: size,
            userFit: item,
            totalDifference: scoped ? 2 : 0,
            measurementDifferences: GarmentMeasurements(
                shoulder: scoped ? 1.5 : 0,
                chest: scoped ? 0.5 : 0,
                totalLength: 0,
                sleeveLength: 0
            ),
            recommendationScore: comparison?.score ?? 100,
            productDetailCategory: .shortSleeve,
            comparisonResult: comparison
        )

        context.insert(brand)
        context.insert(product)
        context.insert(item)
        context.insert(history)
        try context.save()
    }
    #endif

    var body: some Scene {
        WindowGroup {
            Group {
                switch store {
                case .ready(let modelContainer):
                #if DEBUG
                    if let zaraAuditURL = ZARAWebViewAuditFeature.requestedURL {
                        ZARAWebViewAuditScreen(requestedURL: zaraAuditURL)
                            .modelContainer(modelContainer)
                    } else {
                        ContentView()
                            .modelContainer(modelContainer)
                    }
                #else
                    ContentView()
                        .modelContainer(modelContainer)
                #endif
                case .failed(let error):
                    ModelContainerRecoveryView(issue: FitMatchStartupAction.storeIssue(for: error)) {
                        store = Self.openStore()
                    }
                }
            }
            .preferredColorScheme(appearance.colorScheme)
        }
    }
}

private struct ModelContainerRecoveryView: View {
    let issue: FitMatchStartupAction.StoreIssue
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "externaldrive.badge.exclamationmark")
                .font(.system(size: 42, weight: .semibold))
                .foregroundStyle(.orange)
                .accessibilityHidden(true)

            Text("저장된 데이터를 불러오지 못했어요")
                .font(.title3.weight(.bold))
                .accessibilityAddTraits(.isHeader)

            Text(issue.guidance)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            Button("저장소 다시 열기", action: retry)
                .frame(minHeight: 44)
                .accessibilityIdentifier("storeRecovery.retry")

            Text("진단 코드 \(issue.code)")
                .font(.caption.monospaced())
                .foregroundStyle(.tertiary)
                .accessibilityIdentifier("storeRecovery.code")
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemGroupedBackground))
        .accessibilityElement(children: .contain)
    }
}
