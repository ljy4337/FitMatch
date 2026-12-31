#if DEBUG && FITMATCH_QA && targetEnvironment(simulator)
import SwiftUI

/// Only presented by the signed-in, in-memory UI test host with injected
/// snapshot data. No live product link or persistence coordinator.
struct FitMatchSizeGuideFixture: View {
    let guide: FitMatchSizeGuide
    let product: Product
    let context: FitMatchClosetRegistrationServerContext
    let garments: [UUID: UserFit]
    @State private var preview: UUID?
    @State private var purchase = false

    init(guide: FitMatchSizeGuide) {
        self.guide = guide
        let sizes = guide.table.enumerated().map { index, row in
            let size = ProductSize(id: row.id, name: row.size.label, measurements: .init(
                shoulder: 0, chest: 0, totalLength: 0, sleeveLength: 0), displayOrder: index)
            size.measurementRecords = guide.axes(row).map { axis in
                GarmentMeasurementRecord(value: axis.target, measurementCode: .unknown,
                    displayKind: .unknown, methodSource: "fixture", inputSource: .importedSizeChart,
                    mappingVersion: "fixture", rawCode: axis.code, rawLabel: axis.title,
                    evidenceLevel: .officialText, semanticStatus: .unknownDefinition, productSize: size)
            }
            return size
        }
        let s = guide.snapshot
        product = Product(id: s.productId, name: s.productName, brand: Brand(name: "유니클로"),
                          category: .top, sourceName: "유니클로", sizes: sizes)
        context = .init(classificationState: .confirmed, categoryCode: "tops", detailCode: "shirt",
            comparisonGroupCode: s.groupCode, identitiesByDisplaySizeID: Dictionary(uniqueKeysWithValues:
                sizes.map { ($0.id, FitMatchClosetRegistrationServerIdentity(productID: s.productId,
                    productVariantID: s.variantId, productSizeID: $0.id)) }),
            registerableDisplaySizeIDs: Set(sizes.map(\.id)))
        garments = Dictionary(uniqueKeysWithValues: guide.choice.items.map { item in
            (item.id, UserFit(brandName: item.name ?? "", productName: "셔츠", category: .top, detailCategory: .shirt,
                 sizeName: item.size ?? "", measurements: .init(shoulder: 0, chest: 0, totalLength: 0, sleeveLength: 0),
                 fitMemo: "", satisfaction: 3))
        })
    }

    private var noGarments: Bool {
        ProcessInfo.processInfo.arguments.contains("-qaSizeGuideNoGarment")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                FitMatchGuideProductHeader(product: product, color: "블루", group: "상의")
                if noGarments {
                    Text(FitMatchSizeAdvice.emptyTitle(guide.snapshot.groupCode)).font(.title2.bold())
                    FitMatchSourceSizePreview(product: product)
                } else {
                    FitMatchSizeGuideView(guide: guide, kind: "셔츠", shop: "유니클로", items: garments,
                        stock: { _ in .inStock }, alternate: nil, priorFit: nil, previewID: $preview, processingID: nil,
                        select: { _ in }, rate: nil, originalSize: { id in product.sizes.first { $0.id == id } })
                }
            }.padding(16)
        }
        .navigationTitle("내 사이즈 찾기")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            FitMatchPurchaseActions(shop: {}, purchase: { purchase = true })
        }
        .sheet(isPresented: $purchase) {
            AddComparedProductToClosetSheet(product: product, productDetailCategory: .shirt,
                recommendedSize: noGarments ? nil : product.sizes.first { $0.id == guide.choice.id },
                serverRegistrationContext: context, isPurchaseRegistration: true)
                .environment(\.fitMatchClosetSyncCoordinator, nil)
                .presentationDetents([.fraction(0.66), .large]).presentationDragIndicator(.visible)
        }
    }
}
#endif
