import Foundation
import SwiftUI
import SwiftData

struct RegistrationMeasurementRow: Identifiable, Equatable {
    let id: String
    let title: String
    let value: Double
    let valueText: String
    let isCanonical: Bool
}

struct AddComparedProductToClosetSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.fitMatchClosetSyncCoordinator) private var closetSync
    @EnvironmentObject private var authSession: FitMatchAuthSessionStore
    @Query(sort: \UserFit.createdAt, order: .reverse) private var cachedUserFits: [UserFit]

    private var userFits: [UserFit] {
        cachedUserFits.filter(\.isActiveClosetItem)
    }

    let product: Product
    let productDetailCategory: ClosetDetailCategory
    let recommendedSize: ProductSize?
    let preselectedCategory: ClothingCategory?
    let preselectedClassification: ParsedClosetClassification?
    let isParsedProductReadOnly: Bool
    /// Present only for the link registration flow. Its exact runtime UUID map
    /// is consumed by the server-first action and never reconstructed from a
    /// size label in this View.
    let serverRegistrationContext: FitMatchClosetRegistrationServerContext?
    /// A Result may be displaying an exact server size which is no longer
    /// registerable in a freshly fetched runtime.  In that case the caller
    /// asks the sheet to leave the selection empty rather than silently
    /// choosing the sole remaining/recommended size.
    let requiresExplicitSizeSelection: Bool
    /// A Result can retain an exact historical server size that no longer
    /// exists in the fresh runtime.  This is presentation only: identity
    /// stays nil until the user makes a fresh exact choice.
    let initialSizeSelectionMessage: String?
    let isPurchaseRegistration: Bool
    let onShowCloset: (() -> Void)?
    var onSaved: ((UserFit) -> Void)?

    @State private var step: AddComparedProductStep
    @State private var selectedSizeID: UUID?
    @State private var brandName: String
    @State private var productName: String
    @State private var selectedGender: UserGender
    @State private var selectedGenderCode: String
    @State private var selectedCategory: ClothingCategory
    @State private var selectedCategoryCode: String
    @State private var selectedDetailCategory: ClosetDetailCategory
    @State private var selectedDetailCategoryCode: String
    @State private var hasSelectedClosetCategory = false
    @State private var hasSelectedClosetDetailCategory = false
    @State private var didExplicitlyChangeClassification = false
    @State private var didExplicitlyChangeAudience = false
    @State private var didExplicitlySelectClosetClassification = false
    @State private var selectedComparisonGroup: FitMatchComparisonGroup?
    @State private var didExplicitlyChangeComparisonGroup = false
    @State private var isSaving = false
    @State private var isPurchaseInformationExpanded = false
    @State private var wearFeedback = FitMatchClosetWearFeedback()
    @State private var submissionAction = FitMatchComparedProductClosetSubmissionAction()
    @State private var pendingServerSubmission:
        FitMatchComparedProductClosetRegistration.ServerFirstSubmission?
    @State private var alertMessage: String?
    @State private var savedItemAwaitingAcknowledgement: UserFit?

    /// Only a server-confirmed tuple may be preselected without becoming a
    /// Closet override.  Retain that exact starting tuple so re-selecting the
    /// same values does not manufacture USER_EXPLICIT, while an audience
    /// change followed by a newly confirmed category/detail does.
    private let automaticServerAudienceCode: String?
    private let automaticServerCategoryCode: String?
    private let automaticServerDetailCategoryCode: String?

    init(
        product: Product,
        productDetailCategory: ClosetDetailCategory,
        recommendedSize: ProductSize?,
        preselectedCategory: ClothingCategory? = nil,
        preselectedClassification: ParsedClosetClassification? = nil,
        isParsedProductReadOnly: Bool = false,
        serverRegistrationContext: FitMatchClosetRegistrationServerContext? = nil,
        startsAtRegistrationConfirmation: Bool = false,
        prefersRepresentativeByDefault _: Bool = false,
        requiresExplicitSizeSelection: Bool = false,
        initialSizeSelectionMessage: String? = nil,
        isPurchaseRegistration: Bool = false,
        onShowCloset: (() -> Void)? = nil,
        onSaved: ((UserFit) -> Void)? = nil
    ) {
        self.product = product
        self.productDetailCategory = productDetailCategory
        self.recommendedSize = recommendedSize
        self.preselectedCategory = preselectedCategory
        self.preselectedClassification = preselectedClassification
        self.isParsedProductReadOnly = isParsedProductReadOnly || isPurchaseRegistration
        self.serverRegistrationContext = serverRegistrationContext
        self.requiresExplicitSizeSelection = requiresExplicitSizeSelection || isPurchaseRegistration
        self.initialSizeSelectionMessage = initialSizeSelectionMessage
        self.isPurchaseRegistration = isPurchaseRegistration
        self.onShowCloset = onShowCloset
        self.onSaved = onSaved
        _step = State(initialValue: startsAtRegistrationConfirmation ? .confirm : (isParsedProductReadOnly ? .productInfo : .size))
        _brandName = State(initialValue: product.brand?.name ?? "")
        _productName = State(initialValue: product.name)
        _selectedGender = State(initialValue: product.productTargetGender)
        _selectedGenderCode = State(initialValue: product.productTargetGender.taxonomyCode)
        let serverContextConfirmsClassification = serverRegistrationContext?
            .classificationState == .confirmed
        let hasServerAuthority = serverRegistrationContext == nil
            ? product.classificationAuthorityProvenance == .serverConfirmed
            : serverContextConfirmsClassification
        let serverCategoryCode = (serverRegistrationContext?.categoryCode
            ?? product.categoryCode)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let serverDetailCode = (serverRegistrationContext?.detailCode
            ?? product.normalizedProductTypeCode)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let serverCategory: ClothingCategory?
        if let serverCategoryCode {
            serverCategory = ClothingCategory.fromTaxonomyCode(serverCategoryCode)
        } else {
            serverCategory = nil
        }
        let serverDetail: ClosetDetailCategory?
        if let serverDetailCode {
            serverDetail = ClosetDetailCategory.fromTaxonomyCode(serverDetailCode)
        } else {
            serverDetail = nil
        }
        let hasValidServerClassification: Bool
        if serverRegistrationContext != nil {
            hasValidServerClassification = Self.hasConfirmedDatabaseClassification(
                categoryCode: serverCategoryCode,
                detailCode: serverDetailCode,
                serverRegistrationContext: serverRegistrationContext
            )
        } else {
            hasValidServerClassification = hasServerAuthority
                && Self.hasValidClassificationCodes(
                    categoryCode: serverCategoryCode,
                    detailCode: serverDetailCode
                )
        }
        // A linked registration may only preselect the exact category tuple
        // returned by the database. Any missing or invalid tuple stays visibly
        // unselected until the user chooses both levels.
        let requiresExplicitClosetClassification = serverRegistrationContext != nil
            && !hasValidServerClassification
        let trustedServerCategory = hasValidServerClassification ? serverCategory : nil
        let trustedServerCategoryCode = hasValidServerClassification ? serverCategoryCode : nil
        let trustedServerDetail = hasValidServerClassification ? serverDetail : nil
        let trustedServerDetailCode = hasValidServerClassification ? serverDetailCode : nil
        automaticServerAudienceCode = hasServerAuthority
            ? product.productTargetGender.taxonomyCode
            : nil
        let suppliedCanonical = !hasServerAuthority
            && !requiresExplicitClosetClassification
            && preselectedClassification?.isValid == true
            ? preselectedClassification
            : nil
        let inferredCanonical = hasServerAuthority || requiresExplicitClosetClassification
            ? nil
            : ParsedClosetClassification.resolve(
                product: product,
                detailCategory: productDetailCategory
            )
        // Some entry points (notably the result screen) do not carry the
        // parser's canonical classification. Rebuild it from the persisted
        // source path so a comparison detail such as "데님" is stored as the
        // valid closet taxonomy detail "긴바지" instead of falling back to 기타.
        let canonical = suppliedCanonical ?? inferredCanonical
        let initialCategory = requiresExplicitClosetClassification ? .other : (trustedServerCategory
            ?? canonical?.category
            ?? preselectedCategory
            ?? product.category.serviceGroup)
        let initialCategoryCode = requiresExplicitClosetClassification ? "" : (trustedServerCategoryCode
            ?? canonical?.categoryCode
            ?? initialCategory.taxonomyCode)
        let initialDetail = requiresExplicitClosetClassification
            ? .other
            : (trustedServerDetail ?? canonical?.detailCategory ?? productDetailCategory)
        let initialDetailCode = requiresExplicitClosetClassification ? "" : (trustedServerDetailCode
            ?? canonical?.detailCode
            ?? FitMatchTaxonomyProvider.shared.detailCode(
                for: initialDetail.rawValue, categoryCode: initialCategoryCode
            ) ?? "")
        let hasValidCanonicalSelection = FitMatchTaxonomyProvider.shared.isValidDetail(
            initialDetailCode, for: initialCategoryCode
        )
        automaticServerCategoryCode = hasValidServerClassification && hasValidCanonicalSelection
            ? initialCategoryCode
            : nil
        automaticServerDetailCategoryCode = hasValidServerClassification && hasValidCanonicalSelection
            ? initialDetailCode
            : nil
        _selectedCategory = State(initialValue: initialCategory)
        _selectedCategoryCode = State(initialValue: initialCategoryCode)
        _selectedDetailCategory = State(initialValue: initialDetail)
        _selectedDetailCategoryCode = State(initialValue: initialDetailCode)
        _selectedComparisonGroup = State(initialValue: serverRegistrationContext?
            .comparisonGroupCode
            .flatMap(FitMatchComparisonGroup.init(rawValue:)))
        let selectableProductSizes = Self.selectableSizes(
            productSizes: product.sizes,
            serverRegistrationContext: serverRegistrationContext
        )
        _selectedSizeID = State(initialValue: Self.initialSelectedSizeID(
            recommendedSize: isPurchaseRegistration ? nil : recommendedSize,
            productSizes: selectableProductSizes,
            allowsLabelFallback: serverRegistrationContext == nil
        ))
        // Reversible previous initialization used only preselectedCategory != nil.
        // Canonical taxonomy validity now controls whether parsed selections appear selected.
        _hasSelectedClosetCategory = State(initialValue:
            !requiresExplicitClosetClassification && hasValidCanonicalSelection
        )
        _hasSelectedClosetDetailCategory = State(initialValue:
            !requiresExplicitClosetClassification && hasValidCanonicalSelection
        )
    }

    private var availableSizes: [ProductSize] {
        Self.selectableSizes(
            productSizes: product.sizes,
            serverRegistrationContext: serverRegistrationContext
        )
    }

    private var unavailableSizeMessage: String {
        isServerFirstLinkedRegistration
            ? "실측 정보가 있는 서버 사이즈를 다시 확인해 주세요."
            : "사이즈 정보를 찾을 수 없습니다."
    }

    /// Show every received size. Registration eligibility is checked separately
    /// after selection; missing evidence must never silently hide a size.
    static func selectableSizes(
        productSizes: [ProductSize],
        serverRegistrationContext: FitMatchClosetRegistrationServerContext?
    ) -> [ProductSize] {
        let sortedSizes = productSizes.sorted {
            if $0.displayOrder != $1.displayOrder {
                return $0.displayOrder < $1.displayOrder
            }
            return $0.name < $1.name
        }

        // A normal legacy product view can coalesce duplicate presentation
        // labels. A linked server-first registration cannot: two visible "M"
        // rows may carry different exact variant/product-size UUIDs.
        guard serverRegistrationContext != nil else {
            return ParsedProductSizeNormalizer.uniqueProductSizes(sortedSizes)
        }
        return sortedSizes
    }

    private var selectedSizeRegistrationMessage: String? {
        guard let selectedSize, let context = serverRegistrationContext else { return nil }
        if let block = context.registrationBlockMessage { return block }
        guard context.identity(for: selectedSize.id) != nil else {
            return "선택한 사이즈의 저장 정보를 확인하지 못했어요. 상품을 다시 불러와 주세요."
        }
        return context.isRegisterable(displaySizeID: selectedSize.id) ? nil
            : "선택한 사이즈의 등록 가능한 실측을 확인하지 못했어요. 사이즈는 표시되지만 현재 등록할 수 없어요."
    }

    static func initialSelectedSizeID(
        recommendedSize: ProductSize?,
        productSizes: [ProductSize],
        allowsLabelFallback: Bool
    ) -> UUID? {
        guard let recommendedSize else {
            return nil
        }

        let sortedSizes = productSizes.sorted {
            if $0.displayOrder != $1.displayOrder {
                return $0.displayOrder < $1.displayOrder
            }
            return $0.name < $1.name
        }
        let availableSizes = allowsLabelFallback
            ? ParsedProductSizeNormalizer.uniqueProductSizes(sortedSizes)
            : sortedSizes

        if availableSizes.contains(where: { $0.id == recommendedSize.id }) {
            return recommendedSize.id
        }

        guard allowsLabelFallback else {
            return nil
        }

        let normalizedRecommendedName = recommendedSize.name
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        return availableSizes.first {
            $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == normalizedRecommendedName
        }?.id
    }

    private var selectedSize: ProductSize? {
        guard let selectedSizeID else {
            return nil
        }

        return availableSizes.first { $0.id == selectedSizeID }
    }

    private var isSubmissionInputLocked: Bool {
        isSaving || !submissionAction.recovery.mayEditInput
    }

    private var sizeSelectionGridColumns: [GridItem] {
        [
            GridItem(.flexible(minimum: 96), spacing: 12),
            GridItem(.flexible(minimum: 96), spacing: 12)
        ]
    }

    private var availableCategories: [TaxonomyCategory] {
        FitMatchTaxonomyProvider.shared.activeCategories
    }

    private var availableDetailCategories: [TaxonomyOption] {
        FitMatchTaxonomyProvider.shared.activeDetails(categoryCode: selectedCategoryCode)
    }

    private var availableGenders: [TaxonomyOption] {
        FitMatchTaxonomyProvider.shared.selectableGenders
    }

    var body: some View {
        Group {
            if isPurchaseRegistration {
                purchaseRegistration
            } else {
                standardRegistration
            }
        }
        // Only an RPC currently in flight blocks dismissal. A completed,
        // failed, or result-recheck state must always allow swipe-to-dismiss.
        .interactiveDismissDisabled(isSaving)
    }

    private var standardRegistration: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    switch step {
                    case .productInfo:
                        productInfoStep
                    case .size:
                        sizeStep
                    case .confirm:
                        confirmStep
                    }
                }
                .padding(20)
                .padding(.bottom, 112)
                // Lock editable controls while an immutable server retry is
                // pending, but leave the parent ScrollView's pan gesture
                // active so the user can still inspect the whole result.
                .disabled(isSubmissionInputLocked)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                bottomActionBar
            }
            .ignoresSafeArea(.keyboard, edges: .bottom)
            .onChange(of: selectedCategory) { _, _ in
                if !isParsedProductReadOnly {
                    normalizeDetailCategory()
                }
            }
            .onAppear {
                if !isParsedProductReadOnly {
                    normalizeDetailCategory()
                }
                normalizeSelectedSize()
            }
            .onChange(of: serverRegistrationContext, initial: true) { _, context in
                applyResolvedServerRegistrationContext(context)
            }
            .alert("보유한 옷 등록", isPresented: Binding(
                get: { alertMessage != nil },
                set: { if !$0 { alertMessage = nil } }
            )) {
                Button("확인") {
                    let savedItem = savedItemAwaitingAcknowledgement
                    alertMessage = nil
                    savedItemAwaitingAcknowledgement = nil
                    if let savedItem {
                        onSaved?(savedItem)
                        dismiss()
                    }
                }
            } message: {
                Text(alertMessage ?? "")
            }
        }
    }

    private var sizeStep: some View {
        VStack(alignment: .leading, spacing: 18) {
            productCompactHeader

            AddComparedSectionCard(
                title: "사이즈 선택",
                subtitle: "실제로 가지고 있는 사이즈를 선택해 주세요."
            ) {
                VStack(alignment: .leading, spacing: 16) {
                    if availableSizes.isEmpty {
                        Text(unavailableSizeMessage)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        if let initialSizeSelectionMessage {
                            Label(initialSizeSelectionMessage, systemImage: "info.circle")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        ProductSizeSelectionGrid(
                            sizes: availableSizes,
                            selectedSizeID: $selectedSizeID
                        )
                    }
                }
            }
        }
        .transition(.opacity.combined(with: .move(edge: .leading)))
    }

    private var productInfoStep: some View {
        VStack(alignment: .leading, spacing: 18) {
            CardView(radius: 26, padding: 20) {
                HStack(alignment: .top, spacing: 14) {
                    ProductThumbnailView(
                        imageURLString: product.imageURLStringForDisplay,
                        category: product.category,
                        width: 104,
                        height: 128,
                        cornerRadius: 18
                    )

                    VStack(alignment: .leading, spacing: 8) {
                        Text("실제로 보유한 옷으로 등록합니다")
                            .font(.title3.weight(.black))
                            .foregroundStyle(.primary)
                        Text(product.brand?.name ?? "정보 없음")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.secondary)
                        Text(product.name.isEmpty ? "정보 없음" : product.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(availableSizes.isEmpty
                            ? unavailableSizeMessage
                            : "\(availableSizes.count)개 사이즈를 찾았습니다.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            AddComparedSectionCard(
                title: "상품 확인",
                subtitle: "쇼핑몰에서 불러온 정보예요. 실제 가지고 있는 상품인 경우에만 계속해 주세요."
            ) {
                parsedProductReadOnlyRows
            }
        }
        .transition(.opacity.combined(with: .move(edge: .leading)))
    }

    private var confirmStep: some View {
        VStack(alignment: .leading, spacing: 18) {
            CardView(radius: 26, padding: 20) {
                HStack(alignment: .top, spacing: 14) {
                    ProductThumbnailView(
                        imageURLString: product.imageURLStringForDisplay,
                        category: product.category,
                        width: 104,
                        height: 128,
                        cornerRadius: 18
                    )

                    VStack(alignment: .leading, spacing: 8) {
                        Text("실제로 보유한 옷으로 등록합니다")
                            .font(.title3.weight(.black))
                            .foregroundStyle(.primary)
                        Text(product.name)
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(product.brand?.name ?? "브랜드 미상")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.secondary)
                        if isParsedProductReadOnly {
                            Text("쇼핑몰 카테고리: \(sourceCategoryText ?? "카테고리 정보 없음")")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        } else {
                            Text("\(selectedCategoryDisplayName) / \(selectedDetailDisplayName)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            AddComparedSectionCard(
                title: isParsedProductReadOnly ? "보유한 옷 정보" : "등록 정보",
                subtitle: isParsedProductReadOnly ? "실제로 가지고 있는 사이즈와 분류를 선택해 주세요. 구매를 고민 중인 상품은 등록하지 마세요." : "자동 입력된 정보를 확인하고 저장하세요."
            ) {
                registrationInformationFields
            }

            CardView(radius: 26, padding: 18) {
                FitMatchWearFeedbackFields(feedback: $wearFeedback)
            }
            selectedMeasurementSummary
        }
        .transition(.opacity.combined(with: .move(edge: .trailing)))
    }

    private var productCompactHeader: some View {
        CardView(radius: 26, padding: 20) {
            HStack(alignment: .center, spacing: 16) {
                ProductThumbnailView(
                    imageURLString: product.imageURLStringForDisplay,
                    category: product.category,
                    width: 72,
                    height: 86,
                    cornerRadius: 18
                )

                VStack(alignment: .leading, spacing: 6) {
                    Text("보유한 옷으로 등록")
                        .font(.title2.weight(.black))
                        .foregroundStyle(.primary)
                    Text(product.brand?.name ?? "브랜드 미상")
                        .font(.caption.weight(.black))
                        .foregroundStyle(.secondary)
                    Text(product.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder
    private var registrationInformationFields: some View {
        VStack(alignment: .leading, spacing: 14) {
            if isParsedProductReadOnly {
                closetCategorySelectionRows
            } else {
                editableRegistrationRows
            }

            if availableSizes.isEmpty {
                Text(unavailableSizeMessage)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .frame(height: 50)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            } else {
                if let initialSizeSelectionMessage {
                    Label(initialSizeSelectionMessage, systemImage: "info.circle")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                RegistrationMenuRow(title: "사이즈", value: selectedSize?.name.displaySizeName ?? "선택") {
                    ForEach(availableSizes) { size in
                        Button(size.name.displaySizeName) {
                            selectedSizeID = size.id
                        }
                    }
                }
                .accessibilityIdentifier("closet.sizeSelector")
                if let message = selectedSizeRegistrationMessage {
                    Label(message, systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var editableRegistrationRows: some View {
        VStack(alignment: .leading, spacing: 14) {
            RegistrationTextField(title: "브랜드", placeholder: "브랜드명", text: $brandName)
            RegistrationTextField(title: "상품명", placeholder: "상품명", text: $productName)

            RegistrationMenuRow(title: "성별", value: selectedGenderDisplayName) {
                ForEach(availableGenders) { gender in
                    Button(gender.displayName) {
                        selectAudience(gender)
                    }
                }
            }

            RegistrationMenuRow(title: "카테고리", value: selectedCategoryDisplayName) {
                ForEach(availableCategories) { category in
                    Button(category.displayName) {
                        selectCategory(category)
                    }
                }
            }

            RegistrationMenuRow(title: "상세 카테고리", value: selectedDetailDisplayName) {
                ForEach(availableDetailCategories) { detailCategory in
                    Button(detailCategory.displayName) {
                        selectDetailCategory(detailCategory)
                    }
                }
            }
        }
    }

    private var parsedProductReadOnlyRows: some View {
        VStack(alignment: .leading, spacing: 10) {
            ReadOnlyRegistrationInfoRow(title: "쇼핑몰", value: product.sourceDisplayName, emptyText: "정보 없음")
            ReadOnlyRegistrationInfoRow(title: "브랜드", value: product.brand?.name, emptyText: "정보 없음", isSelectable: true)
            ReadOnlyRegistrationInfoRow(title: "상품명", value: product.name, emptyText: "정보 없음", isSelectable: true)
            ReadOnlyRegistrationInfoRow(title: "성별", value: selectedGenderDisplayName, emptyText: "선택 필요")
            ReadOnlyRegistrationInfoRow(title: "쇼핑몰 카테고리", value: sourceCategoryText, emptyText: "카테고리 정보 없음")
        }
    }

    private var closetCategorySelectionRows: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let sourceCategoryText {
                ReadOnlyRegistrationInfoRow(title: "쇼핑몰 카테고리", value: sourceCategoryText, emptyText: "카테고리 정보 없음")
            }

            RegistrationMenuRow(
                title: "비교 그룹",
                value: isPreparingServerRegistration ? "확인 중" : (selectedComparisonGroup?.displayName ?? "선택")
            ) {
                ForEach(FitMatchComparisonGroup.allCases) { group in
                    Button(group.displayName) {
                        selectedComparisonGroup = group
                        didExplicitlyChangeComparisonGroup = true
                    }
                }
            }
            .disabled(isPreparingServerRegistration)
        }
    }

    @ViewBuilder
    private var selectedMeasurementSummary: some View {
        if let selectedSize {
            AddComparedSectionCard(
                title: "선택한 사이즈 실측",
                subtitle: selectedSizeRegistrationMessage
                    ?? "\(selectedSize.name.displaySizeName) 기준으로 자동 저장됩니다."
            ) {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(spacing: 10) {
                        ForEach(Self.registrationMeasurementRows(
                            for: selectedSize,
                            category: selectedCategory,
                            detailCategory: selectedDetailCategory,
                            gender: selectedGender
                        )) { row in
                            HStack(spacing: 12) {
                                Text(row.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text(row.valueText)
                                    .font(.headline.weight(.black))
                                    .foregroundStyle(.primary)
                            }
                            .padding(.horizontal, 14)
                            .frame(height: 48)
                            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }
                    }
                }
            }
        }
    }

    private var isPreparingServerRegistration: Bool {
        serverRegistrationContext?.classificationState == .preparing
    }

    private var bottomActionBar: some View {
        VStack(spacing: 10) {
            if let guideText = bottomGuideText {
                Label(guideText, systemImage: "info.circle")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Button {
                switch step {
                case .productInfo:
                    withAnimation(.snappy(duration: 0.22)) {
                        step = .confirm
                    }
                case .size:
                    normalizeSelectedSize()
                    withAnimation(.snappy(duration: 0.22)) {
                        step = .confirm
                    }
                case .confirm:
                    guard !isSaving else { return }
                    guard validateBeforeSave() else { return }
                    isSaving = true
                    Task { @MainActor in
                        await saveSelectedSize()
                    }
                }
            } label: {
                Label(bottomButtonTitle, systemImage: step == .confirm ? "plus" : "chevron.right")
                    .fitMatchActionText()
                    .font(.headline.weight(.bold))
                    .foregroundStyle(isSaving ? Color.secondary : Color(.systemBackground))
                    .frame(maxWidth: .infinity)
                    .frame(height: 54)
                    .background(
                        isSaving ? Color(.secondarySystemGroupedBackground) : Color.black,
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                    )
            }
            .accessibilityIdentifier("closet.confirmAction")
            .buttonStyle(.plain)
            // Missing fields are deliberately handled by the ordered alert
            // validation above. A disabled button hides the reason and makes
            // a REVIEW_REQUIRED registration look like a load failure.
            .disabled(isSaving || (step == .confirm && isPreparingServerRegistration))
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .background(.regularMaterial)
        .ignoresSafeArea(.keyboard, edges: .bottom)
    }

    private var bottomButtonTitle: String {
        switch step {
        case .productInfo:
            return "다음"
        case .size:
            return "다음"
        case .confirm:
            if isSaving {
                return "저장 중"
            }
            if pendingServerSubmission != nil,
               !submissionAction.recovery.mayEditInput {
                return "등록 결과 다시 확인"
            }
            return "보유한 옷으로 등록"
        }
    }

    private var bottomGuideText: String? {
        switch step {
        case .productInfo:
            return nil
        case .size:
            return selectedSize == nil ? "등록할 사이즈를 선택해 주세요." : nil
        case .confirm:
            if isPreparingServerRegistration {
                return "사이즈를 선택해 주세요. 저장에 필요한 정보를 확인하고 있어요."
            }
            return serverRegistrationContext?.registrationBlockMessage ?? validationMessage
        }
    }

    /// The button remains actionable so the user gets one concrete reason at a
    /// time.  Keep this ordering stable: UI tests and, more importantly, the
    /// registration contract rely on validation finishing before *any* local
    /// or remote mutation is constructed.
    private var validationMessage: String? {
        if isParsedProductReadOnly {
            guard selectedComparisonGroup != nil else {
                return "비교 그룹을 선택해 주세요."
            }
            guard let selectedSize else {
                return "실제로 보유한 사이즈를 선택해 주세요."
            }
            if let serverRegistrationContext,
               serverRegistrationContext.classificationState != .preparing,
               serverRegistrationContext.classificationState != .unavailable,
               !serverRegistrationContext.isRegisterable(displaySizeID: selectedSize.id) {
                return "선택한 사이즈는 실측 정보가 없어 내 옷장에 등록할 수 없습니다."
            }
            return savedProductName.isEmpty ? "상품명을 확인할 수 없습니다." : nil
        }

        let provider = FitMatchTaxonomyProvider.shared
        let normalizedGenderCode = selectedGenderCode
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard selectedGender != .unknown,
              !normalizedGenderCode.isEmpty,
              normalizedGenderCode != "unknown" else {
            return "성별을 선택해 주세요."
        }

        let hasValidCategory = provider.isActiveCategory(selectedCategoryCode)
        guard (!isParsedProductReadOnly || hasSelectedClosetCategory),
              hasValidCategory else {
            return "대분류를 선택해 주세요."
        }

        let hasValidDetail = provider.isValidDetail(
            selectedDetailCategoryCode,
            for: selectedCategoryCode
        ) && ParsedClosetClassification.isConsistent(
            category: selectedCategory,
            detailCategory: selectedDetailCategory,
            categoryCode: selectedCategoryCode,
            detailCode: selectedDetailCategoryCode
        )
        guard (!isParsedProductReadOnly || hasSelectedClosetDetailCategory),
              hasValidDetail else {
            return "세부 카테고리를 선택해 주세요."
        }

        guard let selectedSize else {
            return "실제로 보유한 사이즈를 선택해 주세요."
        }

        if let serverRegistrationContext,
           !serverRegistrationContext.isRegisterable(displaySizeID: selectedSize.id) {
            return "선택한 사이즈는 실측 정보가 없어 내 옷장에 등록할 수 없습니다."
        }

        guard !savedProductName.isEmpty else {
            return "상품명을 확인할 수 없습니다."
        }
        return nil
    }

    private func validateBeforeSave() -> Bool {
        if isPurchaseRegistration, serverRegistrationContext == nil {
            alertMessage = purchaseContextUnavailableMessage
            return false
        }
        if isPreparingServerRegistration {
            alertMessage = serverRegistrationContext?.registrationBlockMessage
            return false
        }
        if let validationMessage {
            alertMessage = validationMessage
            return false
        }
        if let blockMessage = serverRegistrationContext?.registrationBlockMessage {
            alertMessage = blockMessage
            return false
        }
        return true
    }

    private func saveSelectedSize() async {
        guard let selectedSize else {
            isSaving = false
            return
        }

        // Only an ambiguous/accepted pending submission is immutable. A
        // deterministic first SQL rejection returns to `.editable`, where a
        // changed size must receive a new client_item_id and payload.
        let reusablePendingSubmission = pendingServerSubmission.flatMap {
            submissionAction.recovery.mayEditInput ? nil : $0
        }

        let request = FitMatchComparedProductClosetRegistration.SaveRequest(
            clientItemID: reusablePendingSubmission?.localRequest.clientItemID ?? UUID(),
            product: product,
            selectedSize: selectedSize,
            serverIdentity: serverRegistrationContext?.identity(for: selectedSize.id),
            hasMeasurementEligibilityProof: serverRegistrationContext?
                .isRegisterable(displaySizeID: selectedSize.id),
            activeClosetItems: userFits,
            brandName: savedBrandName,
            gender: selectedGender,
            genderCode: selectedGenderCode,
            productName: savedProductName,
            category: selectedCategory.serviceGroup,
            categoryCode: selectedCategoryCode,
            detailCategory: selectedDetailCategory,
            detailCategoryCode: selectedDetailCategoryCode,
            // A server-suggested group is presentation only.  Omitting this
            // key preserves RETAILER_CATEGORY; the DB treats its presence as
            // an explicit Closet choice.
            comparisonGroupCode: didExplicitlyChangeComparisonGroup
                ? selectedComparisonGroup?.rawValue
                : nil,
            sourceObservationID: serverRegistrationContext?.sourceObservationID,
            isRepresentative: false,
            didExplicitlyChangeClassification: didExplicitlyChangeClassification,
            didExplicitlyChangeAudience: didExplicitlyChangeAudience,
            didExplicitlySelectClosetClassification:
                didExplicitlySelectClosetClassification,
            wearFeedback: wearFeedback
        )

        if serverRegistrationContext != nil {
            // A retailer-linked request captures its owning account before it
            // allocates a client_item_id or issues any RPC. The action checks
            // the same value after every await, so a late A response cannot
            // ever project into B's local cache.
            guard closetSync != nil else {
                alertMessage = "내 옷장에 연결할 수 없어요. 다시 시도해 주세요."
                isSaving = false
                return
            }
            guard let submissionUserID = authSession.authenticatedUserID else {
                alertMessage = "로그인 상태를 확인한 뒤 다시 시도해 주세요."
                isSaving = false
                return
            }
            let submission: FitMatchComparedProductClosetRegistration.ServerFirstSubmission
            if let reusablePendingSubmission {
                // A timeout can have reached the server after the client lost
                // its response.  Retry the immutable request, not the newly
                // edited UI values and never a freshly allocated UUID.
                submission = reusablePendingSubmission
            } else {
                do {
                    submission = try FitMatchComparedProductClosetRegistration
                        .prepareServerFirstSubmission(request)
                    pendingServerSubmission = submission
                } catch {
                    alertMessage = (error as? LocalizedError)?.errorDescription
                        ?? "서버 등록 요청을 준비하지 못했습니다."
                    isSaving = false
                    return
                }
            }

            let submissionOutcome = await submissionAction.submitServerFirst(
                submission,
                in: modelContext,
                submissionUserID: submissionUserID,
                currentUserID: { authSession.authenticatedUserID },
                projectAuthoritativeReceipt: { record, request, closetItemID, context in
                    guard let closetSync else {
                        throw FitMatchClosetSyncCoordinator
                            .AuthoritativeRegistrationProjectionError.receiptMismatch
                    }
                    return try closetSync.projectAuthoritativeRegistration(
                        record,
                        expected: request,
                        acceptedClosetItemID: closetItemID,
                        modelContext: context
                    )
                }
            )
            guard case .completed(let outcome) = submissionOutcome else {
                isSaving = false
                return
            }
            handleServerFirstOutcome(outcome)
            return
        }

        let submissionOutcome = await submissionAction.submit {
            FitMatchComparedProductClosetRegistration.save(
                request,
                in: modelContext
            )
        }
        guard case .completed(let outcome) = submissionOutcome else {
            // The visible button is disabled while the first task owns the
            // action. Keep its progress state intact rather than falsely
            // reporting a second save result.
            return
        }

        guard case .saved(let item) = outcome else {
            alertMessage = outcome.userVisibleMessage
            // A duplicate or recoverable persistence error must not leave the
            // production sheet in its disabled "저장 중" state. This is also
            // the same action used by the headless double-submit regression.
            isSaving = false
            return
        }

        finishSuccessfulSave(item)
    }

    private func handleServerFirstOutcome(
        _ outcome: FitMatchComparedProductClosetRegistration.SaveOutcome
    ) {
        switch outcome {
        case .saved(let item):
            pendingServerSubmission = nil
            submissionAction.resetAfterCompletedSubmission()
            finishSuccessfulSave(item)
        case .savedWithoutReference(let item, let message):
            // The server already owns the Closet row. Do not report a full
            // success until the user has seen that reference selection was
            // rejected; the local row accurately remains non-representative.
            pendingServerSubmission = nil
            submissionAction.resetAfterCompletedSubmission()
            isSaving = false
            savedItemAwaitingAcknowledgement = item
            alertMessage = message
        case .serverRejected:
            // Only the first, deterministic SQL failure returns input to an
            // editable state. A replay rejection after an ambiguous timeout
            // stays locked with the same immutable client item ID.
            if submissionAction.recovery.mayEditInput {
                pendingServerSubmission = nil
            }
            alertMessage = outcome.userVisibleMessage
            isSaving = false
        case .duplicate, .storageLookupFailed, .persistenceFailed,
             .serverAcceptedLocalPersistenceFailed:
            alertMessage = outcome.userVisibleMessage
            // Retain `pendingServerSubmission` for transport ambiguity and
            // local-persistence recovery. Its client_item_id is the only safe
            // identity to retry until this sheet is dismissed.
            isSaving = false
        }
    }

    private func finishSuccessfulSave(_ item: UserFit) {
        #if DEBUG
        print("[AddComparedProductToClosetSheet] final UserFit source category saved")
        print("[AddComparedProductToClosetSheet] raw source category: \(product.sourceCategoryPath ?? "nil")")
        print("[AddComparedProductToClosetSheet] parsed gender: \(selectedGender.rawValue)")
        print("[AddComparedProductToClosetSheet] closet category: \(item.category.rawValue) / \(item.detailCategory.rawValue)")
        print("[AddComparedProductToClosetSheet] closet taxonomy: \(item.categoryCode ?? "nil") / \(item.detailCategoryCode ?? "nil")")
        print("[AddComparedProductToClosetSheet] sourceCategoryDepth1: \(item.sourceCategoryDepth1 ?? "nil")")
        print("[AddComparedProductToClosetSheet] sourceCategoryDepth2: \(item.sourceCategoryDepth2 ?? "nil")")
        print("[AddComparedProductToClosetSheet] sourceCategoryDepth3: \(item.sourceCategoryDepth3 ?? "nil")")
        print("[AddComparedProductToClosetSheet] sourceCategoryDepth4: \(item.sourceCategoryDepth4 ?? "nil")")
        print("[AddComparedProductToClosetSheet] sourceCategoryPath: \(item.sourceCategoryPath ?? "nil")")
        #endif
        if isPurchaseRegistration {
            isSaving = false
            alertMessage = nil
            savedItemAwaitingAcknowledgement = item
            return
        }
        onSaved?(item)
        dismiss()
    }

    private var isServerFirstLinkedRegistration: Bool {
        serverRegistrationContext != nil
    }

    private func selectAudience(_ gender: TaxonomyOption) {
        let changed = selectedGenderCode != gender.code
        selectedGenderCode = gender.code
        selectedGender = UserGender.fromTaxonomyCode(gender.code)
        if changed {
            didExplicitlyChangeAudience = true
        }

        guard changed else { return }
        if isServerFirstLinkedRegistration {
            // An audience change cannot silently retain a server-auto tuple.
            // The user must actively review both canonical Closet dimensions
            // before an override can be built.
            resetClosetClassificationSelection()
            return
        }

        if isParsedProductReadOnly {
            hasSelectedClosetCategory = false
            hasSelectedClosetDetailCategory = false
        }
        normalizeCategory()
        normalizeDetailCategory()
    }

    private func selectCategory(_ category: TaxonomyCategory) {
        selectedCategoryCode = category.code
        selectedCategory = ClothingCategory.fromTaxonomyCode(category.code)
        didExplicitlyChangeClassification = true
        hasSelectedClosetCategory = true
        hasSelectedClosetDetailCategory = false
        selectedDetailCategory = .other
        selectedDetailCategoryCode = ""

        if !isServerFirstLinkedRegistration {
            normalizeDetailCategory()
        }
        refreshExplicitClassificationIntent()
    }

    private func selectDetailCategory(_ detailCategory: TaxonomyOption) {
        selectedDetailCategoryCode = detailCategory.code
        selectedDetailCategory = ClosetDetailCategory.fromTaxonomyCode(detailCategory.code)
        didExplicitlyChangeClassification = true
        hasSelectedClosetDetailCategory = true
        refreshExplicitClassificationIntent()
    }

    private func resetClosetClassificationSelection() {
        selectedCategory = .other
        selectedCategoryCode = ""
        selectedDetailCategory = .other
        selectedDetailCategoryCode = ""
        hasSelectedClosetCategory = false
        hasSelectedClosetDetailCategory = false
        didExplicitlySelectClosetClassification = false
    }

    private func refreshExplicitClassificationIntent() {
        guard isServerFirstLinkedRegistration else { return }
        guard hasSelectedClosetCategory, hasSelectedClosetDetailCategory else {
            didExplicitlySelectClosetClassification = false
            return
        }

        switch serverRegistrationContext?.classificationState {
        case .reviewRequired:
            // Linked registration is comparison-group-only. A legacy detailed
            // REVIEW_REQUIRED state must not fabricate a hidden Closet override.
            didExplicitlySelectClosetClassification = false
        case .confirmed:
            let selectedAudience = FitMatchCanonicalAudience.code(from: selectedGenderCode)
            let automaticAudience = FitMatchCanonicalAudience.code(
                from: automaticServerAudienceCode
            )
            didExplicitlySelectClosetClassification = selectedAudience != automaticAudience
                || selectedCategoryCode != automaticServerCategoryCode
                || selectedDetailCategoryCode != automaticServerDetailCategoryCode
        case .preparing, .notApplicable, .unavailable, .none:
            didExplicitlySelectClosetClassification = false
        }
    }

    private func applyResolvedServerRegistrationContext(
        _ context: FitMatchClosetRegistrationServerContext?
    ) {
        guard let context else { return }
        if !didExplicitlyChangeComparisonGroup,
           let groupCode = context.comparisonGroupCode,
           let group = FitMatchComparisonGroup(rawValue: groupCode) {
            selectedComparisonGroup = group
        }

        guard context.classificationState == .confirmed,
              Self.hasValidClassificationCodes(
                categoryCode: context.categoryCode,
                detailCode: context.detailCode
              ),
              let categoryCode = context.categoryCode,
              let detailCode = context.detailCode else {
            normalizeSelectedSize()
            return
        }
        selectedCategoryCode = categoryCode
        selectedCategory = ClothingCategory.fromTaxonomyCode(categoryCode)
        selectedDetailCategoryCode = detailCode
        selectedDetailCategory = ClosetDetailCategory.fromTaxonomyCode(detailCode)
        hasSelectedClosetCategory = true
        hasSelectedClosetDetailCategory = true
        normalizeSelectedSize()
    }

    private func normalizeDetailCategory() {
        if !availableDetailCategories.contains(where: { $0.code == selectedDetailCategoryCode }),
           let first = availableDetailCategories.first {
            selectedDetailCategoryCode = first.code
            selectedDetailCategory = ClosetDetailCategory.fromTaxonomyCode(first.code)
        }
    }

    /// Retailer products must be matched before their sizes. A size label such
    /// as M is not globally unique across products.
    static func isSameRetailerProduct(_ lhs: Product, _ rhs: Product) -> Bool {
        FitMatchComparedProductClosetRegistration.isSameRetailerProduct(lhs, rhs)
    }

    private func normalizeCategory() {
        if !availableCategories.contains(where: { $0.code == selectedCategoryCode }),
           let first = availableCategories.first {
            selectedCategoryCode = first.code
            selectedCategory = ClothingCategory.fromTaxonomyCode(first.code)
        }
    }

    private var selectedGenderDisplayName: String {
        guard selectedGender != .unknown else { return "선택 필요" }
        return FitMatchTaxonomyProvider.shared.displayName(forGender: selectedGenderCode) ?? selectedGender.rawValue
    }

    private var selectedCategoryDisplayName: String {
        FitMatchTaxonomyProvider.shared.displayName(forCategory: selectedCategoryCode) ?? selectedCategory.rawValue
    }

    private var selectedDetailDisplayName: String {
        FitMatchTaxonomyProvider.shared.displayName(
            forDetail: selectedDetailCategoryCode,
            categoryCode: selectedCategoryCode
        ) ?? selectedDetailCategory.rawValue
    }

    private func normalizeSelectedSize() {
        guard let selectedSizeID else {
            if availableSizes.count == 1,
               !requiresExplicitSizeSelection {
                self.selectedSizeID = availableSizes.first?.id
            }
            return
        }

        if !availableSizes.contains(where: { $0.id == selectedSizeID }) {
            self.selectedSizeID = nil
        }
    }

    private func visibleMeasurementKinds(for size: ProductSize) -> [MeasurementKind] {
        Self.visibleMeasurementKinds(
            for: size,
            category: selectedCategory,
            detailCategory: selectedDetailCategory,
            gender: selectedGender
        )
    }

    static func hasValidClassificationCodes(
        categoryCode: String?,
        detailCode: String?
    ) -> Bool {
        let provider = FitMatchTaxonomyProvider.shared
        return provider.isActiveCategory(categoryCode)
            && provider.isValidDetail(detailCode, for: categoryCode)
            && categoryCode != "other"
            && detailCode != "other"
    }

    static func hasConfirmedDatabaseClassification(
        categoryCode: String?,
        detailCode: String?,
        serverRegistrationContext: FitMatchClosetRegistrationServerContext?
    ) -> Bool {
        guard serverRegistrationContext?.classificationState == .confirmed else {
            return false
        }
        return hasValidClassificationCodes(
            categoryCode: categoryCode,
            detailCode: detailCode
        )
    }

    static func visibleMeasurementKinds(
        for size: ProductSize,
        category: ClothingCategory,
        detailCategory: ClosetDetailCategory,
        gender: UserGender
    ) -> [MeasurementKind] {
        let categoryKinds = category.measurementKinds(
            detailCategory: detailCategory,
            gender: gender
        )
        // Keep category-relevant rows first, then include any other actual
        // values carried by the selected database size. This prevents a valid
        // measurement from disappearing merely because classification is
        // still being selected or the retailer supplied extra dimensions.
        let candidates = categoryKinds + MeasurementKind.allCases.filter {
            !categoryKinds.contains($0)
        }
        return candidates.filter {
            MeasurementResolver.value(
                for: $0,
                measurements: size.measurements,
                records: size.measurementRecords
            ) != nil
        }
    }

    /// Registration shows each selected-size retailer row, rather than the
    /// canonical projection.  A canonical mapping is comparison metadata and
    /// must not merge, replace, or hide an original provider measurement.
    static func registrationMeasurementRows(
        for size: ProductSize,
        category: ClothingCategory,
        detailCategory: ClosetDetailCategory,
        gender: UserGender
    ) -> [RegistrationMeasurementRow] {
        MeasurementResolver.sourceDisplayRows(
            records: size.measurementRecords,
            includeAllRecords: true
        ).map {
            RegistrationMeasurementRow(
                id: $0.id,
                title: $0.title,
                value: $0.value,
                valueText: $0.valueText,
                isCanonical: $0.isCanonical
            )
        }
    }

    private var savedBrandName: String {
        if isParsedProductReadOnly {
            return product.brand?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }

        return brandName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var savedProductName: String {
        if isParsedProductReadOnly {
            return product.name.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        return productName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var sourceCategoryText: String? {
        if let sourceCategoryPath = product.sourceCategoryPath?.trimmingCharacters(in: .whitespacesAndNewlines),
           !sourceCategoryPath.isEmpty {
            return sourceCategoryPath
        }

        return nil
    }
}

private extension AddComparedProductToClosetSheet {
    var purchaseRegistration: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                purchaseHeading
                if let savedItemAwaitingAcknowledgement {
                    purchaseReceipt(savedItemAwaitingAcknowledgement)
                } else {
                    purchaseProductHeader
                    purchaseSizeSelection
                    purchaseMeasurements
                    if selectedSize != nil, !isSelectedPurchaseSizeOwned {
                        Divider()
                        purchaseInformation
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 16)
        }
        .background(Color(.systemBackground))
        .safeAreaInset(edge: .bottom, spacing: 0) {
            purchaseFooter
        }
        .onAppear(perform: normalizeSelectedSize)
        .onChange(of: serverRegistrationContext, initial: true) { _, context in
            applyResolvedServerRegistrationContext(context)
        }
    }

    var purchaseHeading: some View {
        HStack(alignment: .center, spacing: 8) {
            if savedItemAwaitingAcknowledgement == nil {
                Text("구매한 사이즈를 골라 주세요")
                    .font(.title3.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 0)
            Button {
                closePurchase(showCloset: false)
            } label: {
                Image(systemName: "xmark")
                    .font(.footnote.weight(.semibold))
                    .frame(width: 32, height: 32)
                    .background(Color(.secondarySystemBackground), in: Circle())
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isSaving)
            .accessibilityLabel("닫기")
        }
    }

    var purchaseProductHeader: some View {
        HStack(spacing: 12) {
            ProductThumbnailView(
                imageURLString: product.imageURLStringForDisplay,
                category: product.category,
                width: 62,
                height: 70,
                cornerRadius: 14
            )
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text(product.brand?.name ?? product.sourceDisplayName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(product.name)
                    .font(.subheadline.weight(.semibold))
                if let colorName = product.checkedColorName, !colorName.isEmpty {
                    Text(colorName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    var ownedPurchaseSizeIDs: Set<UUID> {
        let currentServerSizeIDs = Set(userFits.compactMap { $0.sourceProductSize?.id })
        let mappings = serverRegistrationContext?.identitiesByDisplaySizeID ?? [:]
        return Set(mappings.compactMap { displaySizeID, identity in
            currentServerSizeIDs.contains(identity.productSizeID) ? displaySizeID : nil
        })
    }

    var isSelectedPurchaseSizeOwned: Bool {
        guard savedItemAwaitingAcknowledgement == nil,
              submissionAction.recovery.mayEditInput,
              let selectedSizeID else { return false }
        return ownedPurchaseSizeIDs.contains(selectedSizeID)
    }

    var purchaseSizeSelection: some View {
        let owned = ownedPurchaseSizeIDs
        let wideLabels = availableSizes.contains { $0.name.fitMatchDisplaySizeName.count > 5 }
        let columns = dynamicTypeSize.isAccessibilitySize || wideLabels ? 2 : 4

        return Group {
            if availableSizes.isEmpty {
                Text(unavailableSizeMessage)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 8) {
                    ForEach(availableSizes) { size in
                        purchaseSizeButton(size, alreadyOwned: owned.contains(size.id))
                    }
                }
                .disabled(isSubmissionInputLocked)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("구매한 사이즈")
            }
        }
    }

    private var purchaseAccent: Color { colorScheme == .dark ? .white : .black }
    private var purchaseOnAccent: Color { colorScheme == .dark ? .black : .white }

    func purchaseSizeButton(_ size: ProductSize, alreadyOwned: Bool) -> some View {
        let isSelected = selectedSizeID == size.id
        let label = size.name.fitMatchDisplaySizeName
        let note = alreadyOwned ? "등록됨" : (size.id == recommendedSize?.id ? "추천" : nil)

        return Button {
            selectedSizeID = size.id
            isPurchaseInformationExpanded = !alreadyOwned && selectedComparisonGroup == nil
            alertMessage = nil
        } label: {
            VStack(spacing: 3) {
                HStack(spacing: 4) {
                    if isSelected {
                        Image(systemName: "checkmark")
                            .font(.caption.weight(.semibold))
                            .accessibilityHidden(true)
                    }
                    Text(label)
                        .font(.headline)
                        .multilineTextAlignment(.center)
                }
                if let note {
                    Text(note)
                        .font(.caption2)
                        .foregroundStyle(isSelected ? purchaseOnAccent : .secondary)
                        .multilineTextAlignment(.center)
                }
            }
            .foregroundStyle(isSelected ? purchaseOnAccent : Color.primary)
            .padding(.vertical, 4)
            .padding(.horizontal, 5)
            .frame(maxWidth: .infinity, minHeight: 65)
            .background {
                RoundedRectangle(cornerRadius: 14)
                    .fill(isSelected ? purchaseAccent : Color(.systemBackground))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(isSelected ? Color.clear : Color(.separator).opacity(0.55))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("closet.purchaseSize.\(size.id.uuidString)")
        .accessibilityLabel(label)
        .accessibilityValue(note ?? "")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    var purchaseMeasurements: some View {
        if let selectedSize {
            let rows = Self.registrationMeasurementRows(
                for: selectedSize,
                category: selectedCategory,
                detailCategory: selectedDetailCategory,
                gender: selectedGender
            )
            Text("\(selectedSize.name.fitMatchDisplaySizeName) 사이즈 실측")
                .font(.subheadline.weight(.semibold))

            if rows.isEmpty {
                Text("이 사이즈의 실측 정보가 없어요.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                purchaseMeasurementGrid(rows)
            }
        } else {
            Text("사이즈를 고르면 실측이 표시돼요.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    func purchaseMeasurementGrid(_ rows: [RegistrationMeasurementRow]) -> some View {
        let columns = dynamicTypeSize.isAccessibilitySize ? 2 : min(rows.count, 4)
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 12) {
            ForEach(rows) { row in
                VStack(spacing: 4) {
                    Text(row.title)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(row.valueText)
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(12)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
        .accessibilityIdentifier("closet.purchaseMeasurements")
    }

    var purchaseInformation: some View {
        DisclosureGroup(isExpanded: $isPurchaseInformationExpanded) {
            VStack(alignment: .leading, spacing: 12) {
                closetCategorySelectionRows
                FitMatchWearFeedbackFields(feedback: $wearFeedback)
            }
            .padding(.top, 10)
            .disabled(isSubmissionInputLocked)
        } label: {
            HStack(spacing: 8) {
                Text("등록 정보")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text([
                    selectedComparisonGroup?.displayName ?? "비교 그룹 선택",
                    wearFeedback.comfort?.title ?? "착용감 선택"
                ].joined(separator: " · "))
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
            }
            .frame(minHeight: 44)
        }
        .tint(.primary)
    }

    func purchaseReceipt(_ item: UserFit) -> some View {
        VStack(spacing: 12) {
            ProductThumbnailView(
                imageURLString: item.imageURLStringForDisplay,
                category: item.category,
                width: 92,
                height: 98,
                cornerRadius: 18
            )
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title2.weight(.semibold))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .green)
            }
            .accessibilityHidden(true)
            Text("\(item.sizeName.fitMatchDisplaySizeName) 사이즈를 내 옷장에 등록했어요")
                .font(.title3.weight(.bold))
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("closet.purchaseSuccess")
            Text(item.productName)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.bottom, 20)
    }

    var purchaseContextUnavailableMessage: String {
        "상품 저장 정보를 확인하지 못했어요. 결과 화면에서 상품을 다시 불러와 주세요."
    }

    var purchaseSubmissionMessage: String? {
        if let alertMessage { return alertMessage }
        if let initialSizeSelectionMessage, selectedSize == nil { return initialSizeSelectionMessage }
        if savedItemAwaitingAcknowledgement != nil { return nil }
        if serverRegistrationContext == nil || serverRegistrationContext?.classificationState == .unavailable {
            return purchaseContextUnavailableMessage
        }
        if isSelectedPurchaseSizeOwned, let selectedSize {
            return "\(selectedSize.name.fitMatchDisplaySizeName) 사이즈는 이미 내 옷장에 있어요."
        }
        if !submissionAction.recovery.mayEditInput { return nil }
        return serverRegistrationContext?.registrationBlockMessage ?? selectedSizeRegistrationMessage
    }

    var purchaseCanSubmit: Bool {
        guard selectedSize != nil, !isSaving, serverRegistrationContext != nil else { return false }
        if !submissionAction.recovery.mayEditInput { return pendingServerSubmission != nil }
        return serverRegistrationContext?.registrationBlockMessage == nil
            && selectedSizeRegistrationMessage == nil
    }

    var purchaseSaveTitle: String {
        if isSaving { return "등록 중…" }
        if !submissionAction.recovery.mayEditInput { return "등록 결과 다시 확인" }
        guard let selectedSize else { return "내 옷장에 등록" }
        return "\(selectedSize.name.fitMatchDisplaySizeName) 사이즈를 내 옷장에 등록"
    }

    var purchaseFooter: some View {
        VStack(spacing: 8) {
            if let purchaseSubmissionMessage {
                Text(purchaseSubmissionMessage)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if savedItemAwaitingAcknowledgement != nil || isSelectedPurchaseSizeOwned {
                purchaseAction(
                    onShowCloset == nil ? "확인" : "내 옷장 보기",
                    identifier: "closet.purchaseOpenCloset"
                ) {
                    closePurchase(showCloset: true)
                }
                if savedItemAwaitingAcknowledgement != nil, onShowCloset != nil {
                    Button("결과로 돌아가기") { closePurchase(showCloset: false) }
                        .font(.subheadline.weight(.semibold))
                        .buttonStyle(.plain)
                        .frame(minHeight: 44)
                }
            } else {
                purchaseAction(purchaseSaveTitle, identifier: "closet.confirmAction", enabled: purchaseCanSubmit) {
                    guard purchaseCanSubmit else { return }
                    alertMessage = nil
                    if selectedComparisonGroup == nil {
                        isPurchaseInformationExpanded = true
                    }
                    guard validateBeforeSave() else { return }
                    isSaving = true
                    Task { @MainActor in await saveSelectedSize() }
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(Color(.systemBackground))
    }

    func purchaseAction(
        _ title: String,
        identifier: String,
        enabled: Bool = true,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .multilineTextAlignment(.center)
                .padding(.vertical, 10)
                .padding(.horizontal, 14)
                .foregroundStyle(enabled ? purchaseOnAccent : Color.secondary)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background {
                    RoundedRectangle(cornerRadius: 16)
                        .fill(enabled ? purchaseAccent : Color(.secondarySystemBackground))
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityIdentifier(identifier)
    }

    func closePurchase(showCloset: Bool) {
        guard !isSaving else { return }
        let item = savedItemAwaitingAcknowledgement
        savedItemAwaitingAcknowledgement = nil
        dismiss()
        if let item { onSaved?(item) }
        if showCloset { onShowCloset?() }
    }
}

private extension String {
    var normalizedForClosetRegistration: String {
        trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

private enum AddComparedProductStep {
    case productInfo
    case size
    case confirm
}

private struct AddComparedSectionCard<Content: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder let content: Content

    var body: some View {
        CardView(radius: 24, padding: 18) {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(title)
                        .font(.headline.weight(.black))
                        .foregroundStyle(.primary)

                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                content
            }
        }
    }
}

private struct RegistrationTextField: View {
    let title: String
    let placeholder: String
    @Binding var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.caption.weight(.black))
                .foregroundStyle(.secondary)

            TextField(placeholder, text: $text)
                .font(.subheadline.weight(.semibold))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(.horizontal, 14)
                .frame(height: 50)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Color.primary.opacity(0.055), lineWidth: 1)
                }
        }
    }
}

private struct RegistrationMenuRow<Content: View>: View {
    let title: String
    let value: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        Menu {
            content()
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.caption.weight(.black))
                        .foregroundStyle(.secondary)

                    Text(value)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }

                Spacer(minLength: 12)

                Image(systemName: "chevron.up.chevron.down")
                    .fitMatchInlineAction()
                    .font(.caption.weight(.black))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .background(Color(.systemBackground), in: Circle())
            }
            .frame(maxWidth: .infinity)
            .frame(height: 56)
            .padding(.horizontal, 16)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 17, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 17, style: .continuous)
                    .stroke(Color.primary.opacity(0.055), lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
    }
}

private struct ReadOnlyRegistrationInfoRow: View {
    let title: String
    let value: String?
    let emptyText: String
    var isSelectable = false

    private var displayValue: String {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? emptyText : trimmed
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.caption.weight(.black))
                .foregroundStyle(.secondary)

            valueText
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.primary.opacity(0.055), lineWidth: 1)
        }
    }

    @ViewBuilder
    private var valueText: some View {
        let text = Text(displayValue)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.primary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)

        if isSelectable {
            text.textSelection(.enabled)
        } else {
            text
        }
    }
}

private extension String {
    var displaySizeName: String {
        let value = trimmingCharacters(in: .whitespacesAndNewlines)
        let finalComponent = value
            .split(separator: "/")
            .last
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            ?? value
        return SizeTokenNormalizer.koreanDisplayName(for: finalComponent)
    }
}
