import SwiftUI
import SwiftData

enum AddClosetItemPresentationContext: Equatable {
    case standard
    case linkedProduct
}

struct AddClosetItemView: View {
    // Keep the transient SwiftData model and its feedback update together
    // across the asynchronous save boundary.
    @MainActor
    final class ManualEdit {
        let item: UserFit
        let wearUpdate: FitMatchClosetWearFeedbackUpdate

        init(item: UserFit, wearUpdate: FitMatchClosetWearFeedbackUpdate) {
            self.item = item
            self.wearUpdate = wearUpdate
        }
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.fitMatchClosetSyncCoordinator) private var closetSync
    @EnvironmentObject private var authSession: FitMatchAuthSessionStore
    @Query(sort: \Brand.name) private var brands: [Brand]
    @StateObject private var viewModel: AddClosetItemViewModel
    @State private var isShowingDeleteAlert = false
    @State private var isShowingSaveError = false
    @State private var selectedMeasurementGuide: MeasurementKind?
    @State private var isDeleting = false

    @State private var isSaving = false
    @State private var saveTask: Task<Void, Never>?
    @State private var pendingManualItem: UserFit?
    @State private var pendingManualUserID: UUID?
    @State private var saveErrorMessage = "내 옷장에 저장하지 못했습니다. 입력한 내용은 유지됩니다. 다시 시도해 주세요."
    @State private var hasSaveFailure = false
    @State private var saveFailureReason: String?

    let onSave: ((UserFit) -> Bool)?
    let onSaveAsync: (@MainActor (ManualEdit) async
        -> FitMatchClosetSyncCoordinator.ManualClosetEditSaveOutcome)?
    let onSaved: ((UserFit) -> Void)?
    let onDelete: (() async -> Bool)?
    private let hasComparisonHistory: Bool
    private let isEditing: Bool
    private let initialWearFeedback: FitMatchClosetWearFeedback
    private let presentationContext: AddClosetItemPresentationContext
    private let productImageURLString: String?

    init(
        item: UserFit? = nil,
        prefillCategory: ClothingCategory? = nil,
        prefillDetailCategory: ClosetDetailCategory? = nil,
        prefillGender: UserGender? = nil,
        prefillSourceOption: ClosetProductSourceOption? = nil,
        prefillBrand: String? = nil,
        prefillProductName: String? = nil,
        prefersRepresentativeByDefault: Bool = false,
        productImageURLString: String? = nil,
        presentationContext: AddClosetItemPresentationContext = .standard,
        hasComparisonHistory: Bool = false,
        onDelete: (() async -> Bool)? = nil,
        onSaved: ((UserFit) -> Void)? = nil,
        onSaveAsync: (@MainActor (ManualEdit) async
            -> FitMatchClosetSyncCoordinator.ManualClosetEditSaveOutcome)? = nil,
        onSave: ((UserFit) -> Bool)? = nil
    ) {
        _viewModel = StateObject(
            wrappedValue: AddClosetItemViewModel(
                item: item,
                prefillCategory: prefillCategory,
                prefillDetailCategory: prefillDetailCategory,
                prefillGender: prefillGender,
                prefillSourceOption: prefillSourceOption,
                prefillBrand: prefillBrand,
                prefillProductName: prefillProductName,
                prefersRepresentativeByDefault: prefersRepresentativeByDefault
            )
        )
        self.isEditing = item != nil
        self.initialWearFeedback = item?.wearFeedback ?? .init()
        self.presentationContext = presentationContext
        self.productImageURLString = productImageURLString
        self.hasComparisonHistory = hasComparisonHistory
        self.onDelete = onDelete
        self.onSave = onSave
        self.onSaveAsync = onSaveAsync
        self.onSaved = onSaved
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                addHeader
                if isEditing {
                    sourceSection
                }
                categorySection
                if isEditing {
                    productInfoSection
                }
                measurementSection
                CardView(radius: 26, padding: 18) {
                    FitMatchWearFeedbackFields(feedback: $viewModel.wearFeedback)
                }
                deleteSection
            }
            .disabled(isSaving || pendingManualItem != nil)
            .padding(20)
            .padding(.bottom, 140)
        }
        .background(Color(.systemGroupedBackground))
        .interactiveDismissDisabled(isSaving)
        .onDisappear { saveTask?.cancel() }
        .onChange(of: authSession.authenticatedUserID) { _, _ in
            saveTask?.cancel()
            pendingManualItem = nil
            pendingManualUserID = nil
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(isEditing ? "내 옷 정보 수정" : "")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            normalizeInputSelection()
        }
        .safeAreaInset(edge: .bottom) {
            bottomSaveBar
        }
        .safeAreaInset(edge: .top) {
            if hasSaveFailure {
                FitMatchClosetFailureBanner(
                    message: FitMatchClosetSyncFailure.save.message,
                    reason: saveFailureReason,
                    isRetrying: isSaving || (!viewModel.canSave && pendingManualItem == nil),
                    retry: saveItemAndDismiss
                )
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
                .background(Color(.systemGroupedBackground))
            }
        }
        .alert("이 옷을 삭제할까요?", isPresented: $isShowingDeleteAlert) {
            Button("취소", role: .cancel) {}
            Button("삭제", role: .destructive) {
                deleteCurrentItem()
            }
        } message: {
            Text("내 옷장에서 삭제하면 이 옷으로 진행한 비교 기록도 목록에서 함께 삭제됩니다. 그래도 삭제하시겠어요?")
        }
        .alert("저장하지 못했어요", isPresented: $isShowingSaveError) {
            Button("확인", role: .cancel) {}
        } message: {
            Text(saveErrorMessage)
        }
        .sheet(item: $selectedMeasurementGuide) { kind in
            DirectMeasurementGuideSheet(kind: kind, category: viewModel.category)
        }
    }

    private var addHeader: some View {
        CardView(radius: 26, padding: 20) {
            HStack(alignment: .center, spacing: 16) {
                if presentationContext == .linkedProduct, !isEditing {
                    ProductThumbnailView(
                        imageURLString: productImageURLString,
                        category: viewModel.category,
                        width: 64,
                        height: 76,
                        cornerRadius: 14
                    )
                } else {
                    Image(systemName: isEditing ? "pencil" : "plus")
                        .font(.title3.weight(.black))
                        .foregroundStyle(Color(.systemBackground))
                        .frame(width: 48, height: 48)
                        .background(Color.primary, in: Circle())
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text(headerTitle)
                        .font(.title2.weight(.black))
                        .foregroundStyle(.primary)
                    Text(headerSubtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 0)
            }
        }
    }

    private var sourceSection: some View {
        AddClosetSectionCard(index: 1, title: "상품 출처", subtitle: "브랜드와 구매처를 구분해 저장합니다.", systemImage: "tag") {
            VStack(alignment: .leading, spacing: 16) {
                AddClosetSelectionMenu(
                    title: "상품 출처",
                    value: viewModel.productSourceOption?.displayName ?? viewModel.resolvedSourceName,
                    options: ClosetProductSourceOption.allCases,
                    optionTitle: \.displayName,
                    selection: Binding(
                        get: { viewModel.productSourceOption ?? .manual },
                        set: { viewModel.selectProductSource($0) }
                    )
                )

                switch viewModel.productSourceOption {
                case .uniqlo:
                    Text("상품 출처와 브랜드가 유니클로 공식몰로 저장됩니다.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                case .musinsa:
                    AddClosetTextField(title: "입점 브랜드", placeholder: "브랜드명 입력", text: $viewModel.brand)
                case .eightSeconds, .andar, .topTen:
                    Text("상품 출처와 브랜드가 \(viewModel.resolvedSourceName)로 저장됩니다.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                case .zara:
                    Text("상품 출처와 브랜드가 ZARA 공식몰로 저장됩니다.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                case .manual:
                    AddClosetTextField(title: "브랜드", placeholder: "브랜드명 입력", text: $viewModel.brand)
                case nil:
                    Text("현재 저장된 상품 출처: \(viewModel.resolvedSourceName)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    AddClosetTextField(title: "브랜드", placeholder: "브랜드명 입력", text: $viewModel.brand)
                }
            }
        }
    }

    private var categorySection: some View {
        AddClosetSectionCard(
            index: isEditing ? 2 : 1,
            title: "분류",
            subtitle: "비교에 사용할 카테고리를 선택해 주세요.",
            systemImage: "square.grid.2x2"
        ) {
            VStack(alignment: .leading, spacing: 16) {
                AddClosetSelectionMenu(
                    title: "성별",
                    value: selectedGenderOption?.displayName ?? "선택 필요",
                    options: inputGenders,
                    optionTitle: \.displayName,
                    selection: Binding(
                        get: { selectedGenderOption ?? inputGenders[0] },
                        set: { option in
                            viewModel.genderCode = option.code
                            viewModel.gender = UserGender.fromTaxonomyCode(option.code)
                        }
                    )
                ) { _ in
                    normalizeCategorySelection()
                }

                AddClosetSelectionMenu(
                    title: "카테고리",
                    value: viewModel.selectedManualCategory?.displayName ?? "선택 필요",
                    options: FitMatchComparisonGroup.allCases,
                    optionTitle: \.displayName,
                    selection: Binding(
                        get: { viewModel.selectedManualCategory ?? .tops },
                        set: { viewModel.selectManualCategory($0) }
                    )
                )
            }
        }
    }

    private var productInfoSection: some View {
        AddClosetSectionCard(index: 3, title: "상품 정보", subtitle: "목록과 검색에서 표시됩니다.", systemImage: "textformat") {
            VStack(alignment: .leading, spacing: 16) {
                AddClosetTextField(title: "상품명", placeholder: "상품명 입력", text: $viewModel.productName)
            }
        }
    }

    private var measurementSection: some View {
        AddClosetSectionCard(
            index: isEditing ? 4 : 2,
            title: "실측값",
            subtitle: "출처의 측정 기준과 원본값을 함께 저장합니다.",
            systemImage: "ruler"
        ) {
            VStack(alignment: .leading, spacing: 16) {
                if measurementKinds.isEmpty {
                    Text("선택한 카테고리는 실측 입력 없이 저장할 수 있습니다.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    if !viewModel.skipsMeasurementSourceSelection {
                        AddClosetOptionalSelectionMenu(
                            title: "실측 정보를 어디에서 확인하셨나요?",
                            value: viewModel.measurementEntrySource?.displayName ?? "선택",
                            options: viewModel.measurementEntrySourceOptions,
                            optionTitle: \.displayName,
                            selection: $viewModel.measurementEntrySource
                        )
                    }

                    if viewModel.measurementEntrySource == .musinsaSizeChart {
                        AddClosetSelectionMenu(
                            title: "소매길이 측정 기준",
                            value: viewModel.musinsaSleeveMeasurementMethod.displayName,
                            options: MusinsaSleeveMeasurementMethod.allCases,
                            optionTitle: \.displayName,
                            selection: $viewModel.musinsaSleeveMeasurementMethod
                        )
                    }

                    if viewModel.measurementEntrySource == .otherSizeChart {
                        AddClosetTextField(
                            title: "사이즈표 쇼핑몰",
                            placeholder: "쇼핑몰 이름 입력",
                            text: $viewModel.measurementSourceName
                        )
                    }

                    if viewModel.measurementEntrySource != nil {
                        ForEach(measurementKinds) { kind in
                            if viewModel.measurementEntrySource == .otherSizeChart {
                                AddClosetTextField(
                                    title: "\(kind.title) 원본 항목명",
                                    placeholder: "사이즈표에 표시된 이름",
                                    text: sourceLabelBinding(for: kind)
                                )
                            }
                            AddClosetMeasurementField(
                                title: kind.title,
                                subtitle: viewModel.measurementGuide(for: kind),
                                placeholder: kind.placeholder,
                                value: binding(for: kind),
                                accessibilityIdentifier: "closet.measurement.\(kind.id)",
                                onShowGuide: viewModel.measurementEntrySource == .fitmatchMeasured
                                    ? { selectedMeasurementGuide = kind }
                                    : nil
                            )
                        }
                        Text(measurementInputNotice)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text("측정 방식이 다른 값을 비교하지 않도록 실측 정보의 출처를 먼저 선택해 주세요.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var deleteSection: some View {
        if isEditing, onDelete != nil {
            Button(role: .destructive) {
                if hasComparisonHistory {
                    isShowingDeleteAlert = true
                } else {
                    deleteCurrentItem()
                }
            } label: {
                HStack(spacing: 8) {
                    if isDeleting {
                        ProgressView("삭제 중")
                            .fitMatchActionText()
                    } else {
                        Text("삭제")
                            .fitMatchActionText()
                    }
                }
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(Color.red.opacity(0.2), lineWidth: 1)
                    }
            }
            .buttonStyle(.plain)
            .disabled(isDeleting)
        }
    }

    private func deleteCurrentItem() {
        guard !isDeleting, let onDelete else { return }
        isDeleting = true
        Task { @MainActor in
            defer { isDeleting = false }
            if await onDelete() {
                dismiss()
            } else {
                isShowingSaveError = true
            }
        }
    }

    private var bottomSaveBar: some View {
        VStack(spacing: 10) {
            if let saveGuideText {
                Label(saveGuideText, systemImage: "info.circle")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Button {
                saveItemAndDismiss()
            } label: {
                Text(isSaving ? "저장 확인 중" : (pendingManualItem != nil ? "등록 결과 다시 확인" : (isEditing ? "수정 저장" : "내 옷장에 저장")))
                    .fitMatchActionText()
                    .font(.headline.weight(.bold))
                    .foregroundStyle(viewModel.canSave ? Color(.systemBackground) : .secondary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 54)
                    .background(
                        viewModel.canSave ? Color.primary : Color(.secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                    )
            }
            .accessibilityIdentifier("closet.manualSave")
            .buttonStyle(.plain)
            .disabled(isSaving || (!viewModel.canSave && pendingManualItem == nil))
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .background(.regularMaterial)
    }

    private func saveItemAndDismiss() {
        guard !isSaving, viewModel.canSave || pendingManualItem != nil else { return }
        if isEditing {
            if let onSaveAsync, let draft = viewModel.makeUserFit() {
                let edit = ManualEdit(item: draft, wearUpdate: draft.wearFeedback.changes(from: initialWearFeedback))
                isSaving = true
                saveTask = Task { @MainActor in
                    defer { isSaving = false }
                    let outcome = await onSaveAsync(edit)
                    guard !Task.isCancelled else { return }
                    switch outcome {
                    case .saved:
                        finishSave(.saved(edit.item))
                    case .failed(let message), .reconciliationRequired(let message):
                        showSaveFailure(reason: message)
                    case .retryableFailure:
                        showSaveFailure()
                    }
                }
                return
            }
            guard let onSave else { return }
            finishSave(FitMatchClosetFormAction.save(from: viewModel, persist: onSave))
            return
        }
        guard let userID = authSession.authenticatedUserID, let closetSync else {
            showSaveFailure(reason: "로그인 상태를 확인한 뒤 다시 시도해 주세요.")
            return
        }
        guard pendingManualUserID == nil || pendingManualUserID == userID else { return }
        guard let draft = pendingManualItem ?? viewModel.makeUserFit() else { return }
        pendingManualItem = draft
        pendingManualUserID = userID
        isSaving = true
        saveTask = Task { @MainActor in
            defer { isSaving = false }
            do {
                let saved = try await closetSync.registerManualServerFirst(
                    draft, userID: userID, modelContext: modelContext
                )
                guard !Task.isCancelled, authSession.authenticatedUserID == userID else { return }
                pendingManualItem = nil
                pendingManualUserID = nil
                finishSave(.saved(saved))
            } catch {
                guard !Task.isCancelled, authSession.authenticatedUserID == userID else { return }
                if case FitMatchClosetSyncCoordinator.ManualRegistrationFailure.rejected = error {
                    pendingManualItem = nil
                    pendingManualUserID = nil
                    showSaveFailure(reason: "입력한 옷 정보를 확인한 뒤 다시 저장해 주세요.")
                } else {
                    showSaveFailure()
                }
            }
        }
    }

    private func finishSave(_ outcome: FitMatchClosetFormAction.Outcome) {
        switch outcome {
        case .saved(let item):
            hasSaveFailure = false
            saveFailureReason = nil
            if !isEditing {
                FitMatchMetricsRecorder.shared.record(
                    .closetCreated(
                        origin: presentationContext == .linkedProduct ? .linkedProduct : .manual,
                        category: FitMatchMetricMajorCategory(category: item.category)
                    )
                )
            }
            onSaved?(item)
            dismiss()
        case .blocked(let reason):
            showSaveFailure(reason: reason)
        case .persistenceFailed:
            showSaveFailure()
        }
    }

    private func showSaveFailure(reason: String? = nil) {
        saveFailureReason = reason
        hasSaveFailure = true
    }

    private var serviceCategories: [TaxonomyCategory] {
        FitMatchTaxonomyProvider.shared.activeCategories
    }

    private var detailCategories: [TaxonomyOption] {
        FitMatchTaxonomyProvider.shared.activeDetails(categoryCode: viewModel.categoryCode)
    }

    private var inputGenders: [TaxonomyOption] {
        FitMatchTaxonomyProvider.shared.selectableGenders
    }

    private var selectedGenderOption: TaxonomyOption? {
        inputGenders.first { $0.code == viewModel.genderCode }
    }

    private var selectedCategoryOption: TaxonomyCategory? {
        serviceCategories.first { $0.code == viewModel.categoryCode }
    }

    private var selectedDetailOption: TaxonomyOption? {
        detailCategories.first { $0.code == viewModel.detailCategoryCode }
    }

    private var saveGuideText: String? {
        FitMatchClosetFormValidation.message(for: viewModel)
    }

    private var headerTitle: String {
        if isEditing { return "내 옷 정보 수정" }
        return presentationContext == .linkedProduct ? "내 옷 정보 입력" : "내 옷 추가"
    }

    private var headerSubtitle: String {
        if isEditing { return "저장된 핏 정보를 다시 정리합니다." }
        if presentationContext == .linkedProduct {
            return "불러온 상품을 기준으로 보유한 옷의 정보를 입력합니다."
        }
        return "핏이 마음에 드는 옷의 정보를 저장합니다."
    }

    private func normalizeInputSelection() {
        if selectedGenderOption == nil, let first = inputGenders.first {
            viewModel.genderCode = first.code
            viewModel.gender = UserGender.fromTaxonomyCode(first.code)
        }
        if isEditing {
            normalizeCategorySelection()
        }
    }

    private var measurementKinds: [MeasurementKind] {
        viewModel.measurementKinds
    }

    private var measurementInputNotice: String {
        switch viewModel.measurementEntrySource {
        case .fitmatchMeasured:
            return "안내된 위치를 따라 옷을 평평하게 놓고 측정해 주세요."
        case .musinsaSizeChart, .uniqloSizeChart, .otherSizeChart:
            return "쇼핑몰 사이즈표의 값을 나누거나 환산하지 말고 그대로 입력해 주세요."
        case nil:
            return ""
        }
    }

    private func normalizeCategorySelection() {
        if selectedCategoryOption == nil, let first = serviceCategories.first {
            viewModel.categoryCode = first.code
            viewModel.category = ClothingCategory.fromTaxonomyCode(first.code)
        }
        normalizeDetailCategorySelection()
    }

    private func normalizeDetailCategorySelection() {
        if selectedDetailOption == nil, let first = detailCategories.first {
            viewModel.detailCategoryCode = first.code
            viewModel.detailCategory = ClosetDetailCategory.fromTaxonomyCode(first.code)
        }
    }

    private func binding(for kind: MeasurementKind) -> Binding<String> {
        switch kind {
        case .shoulder:
            return $viewModel.shoulder
        case .chest:
            return $viewModel.chest
        case .totalLength:
            return $viewModel.totalLength
        case .sleeveLength:
            return $viewModel.sleeveLength
        case .upperAbdomen, .upperWaist, .upperArmWidth:
            return .constant("")
        case .waist:
            return $viewModel.waist
        case .hip:
            return $viewModel.hip
        case .thigh:
            return $viewModel.thigh
        case .rise:
            return $viewModel.rise
        case .hem:
            return $viewModel.hem
        case .footLength:
            return $viewModel.footLength
        case .underBust:
            return $viewModel.underBust
        }
    }

    private func sourceLabelBinding(for kind: MeasurementKind) -> Binding<String> {
        Binding(
            get: { viewModel.measurementSourceLabels[kind] ?? "" },
            set: { viewModel.measurementSourceLabels[kind] = $0 }
        )
    }

}

private struct AddClosetSectionCard<Content: View>: View {
    let index: Int
    let title: String
    let subtitle: String
    let systemImage: String
    @ViewBuilder let content: Content

    var body: some View {
        CardView(radius: 24, padding: 18) {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .top, spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(Color.primary)
                        Text("\(index)")
                            .font(.caption.weight(.black))
                            .foregroundStyle(Color(.systemBackground))
                    }
                    .frame(width: 28, height: 28)

                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 7) {
                            Image(systemName: systemImage)
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.primary)
                            Text(title)
                                .font(.headline.weight(.black))
                                .foregroundStyle(.primary)
                        }

                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                content
            }
        }
    }
}

private struct AddClosetTextField: View {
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
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Color.primary.opacity(0.055), lineWidth: 1)
                }
        }
    }
}

struct AddClosetSelectionMenu<Option: Hashable>: View {
    let title: String
    let value: String
    let options: [Option]
    let optionTitle: (Option) -> String
    @Binding var selection: Option
    var onSelect: (Option) -> Void = { _ in }

    var body: some View {
        Menu {
            ForEach(options, id: \.self) { option in
                Button {
                    selection = option
                    onSelect(option)
                } label: {
                    if option == selection {
                        Label(optionTitle(option), systemImage: "checkmark")
                    } else {
                        Text(optionTitle(option))
                    }
                }
            }
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.caption.weight(.black))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    Text(value.isEmpty ? "선택" : value)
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
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 17, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 17, style: .continuous)
                    .stroke(Color.primary.opacity(0.055), lineWidth: 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

private struct AddClosetOptionalSelectionMenu<Option: Hashable>: View {
    let title: String
    let value: String
    let options: [Option]
    let optionTitle: (Option) -> String
    @Binding var selection: Option?

    var body: some View {
        Menu {
            ForEach(options, id: \.self) { option in
                Button {
                    selection = option
                } label: {
                    if option == selection {
                        Label(optionTitle(option), systemImage: "checkmark")
                    } else {
                        Text(optionTitle(option))
                    }
                }
            }
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.caption.weight(.black))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Text(value)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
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
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 17, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 17, style: .continuous)
                    .stroke(Color.primary.opacity(0.055), lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
    }
}

private struct AddClosetMeasurementField: View {
    let title: String
    let subtitle: String
    let placeholder: String
    @Binding var value: String
    let accessibilityIdentifier: String
    let onShowGuide: (() -> Void)?

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(title)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.primary)

                    if let onShowGuide {
                        Button(action: onShowGuide) {
                            Label("측정 방법", systemImage: "questionmark.circle")
                                .fitMatchActionText()
                                .font(.caption2.weight(.bold))
                        }
                        .buttonStyle(.plain)
                        .fitMatchInlineAction()
                        .foregroundStyle(.blue)
                    }
                }
                Text(subtitle)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            TextField(placeholder, text: $value)
                .accessibilityIdentifier(accessibilityIdentifier)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .font(.title3.weight(.bold))
                .frame(width: 76)

            Text("cm")
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 68)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 17, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 17, style: .continuous)
                .stroke(Color.primary.opacity(0.055), lineWidth: 1)
        }
    }
}

private struct DirectMeasurementGuideSheet: View {
    @Environment(\.dismiss) private var dismiss
    let kind: MeasurementKind
    let category: ClothingCategory

    private var definition: DirectMeasurementDefinition {
        FitMatchMeasurementStandard.definition(for: kind, category: category)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    DirectMeasurementDiagram(kind: kind, category: category)
                        .frame(height: 250)
                        .frame(maxWidth: .infinity)
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 24, style: .continuous))

                    VStack(alignment: .leading, spacing: 10) {
                        Label("측정 위치", systemImage: "ruler")
                            .font(.headline.weight(.black))
                        Text(definition.instruction)
                            .font(.body.weight(.semibold))
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Label("주의사항", systemImage: "exclamationmark.triangle")
                            .font(.headline.weight(.black))
                        Text(definition.caution)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Text("입력 가능 범위 · \(definition.rangeDescription)")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(16)
                    .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                    Text("핏매치 직접 측정 표준 · \(definition.standardVersion)")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(20)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(kind.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("완료") { dismiss() }
                        .fontWeight(.bold)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct DirectMeasurementDiagram: View {
    let kind: MeasurementKind
    let category: ClothingCategory

    var body: some View {
        GeometryReader { proxy in
            let rect = CGRect(origin: .zero, size: proxy.size).insetBy(dx: 34, dy: 24)
            let points = measurementPoints(in: rect)

            ZStack {
                garmentPath(in: rect)
                    .stroke(Color.primary.opacity(0.32), style: StrokeStyle(lineWidth: 4, lineJoin: .round))

                Path { path in
                    path.move(to: points.start)
                    path.addLine(to: points.end)
                }
                .stroke(Color.blue, style: StrokeStyle(lineWidth: 5, lineCap: .round))

                Circle()
                    .fill(Color.blue)
                    .frame(width: 13, height: 13)
                    .position(points.start)

                Circle()
                    .fill(Color.blue)
                    .frame(width: 13, height: 13)
                    .position(points.end)

                Text(kind.title)
                    .font(.caption.weight(.black))
                    .foregroundStyle(.blue)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.background, in: Capsule())
                    .position(labelPoint(for: points, in: rect))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(kind.title) 측정 위치 도식")
    }

    private var family: DiagramFamily {
        if kind == .totalLength, category.serviceGroup == .bottom {
            return .bottom
        }
        if kind == .hem, category.serviceGroup == .outer {
            return .top
        }
        switch kind {
        case .shoulder, .chest, .totalLength, .sleeveLength, .upperAbdomen, .upperWaist, .underBust, .upperArmWidth:
            return .top
        case .waist, .hip, .thigh, .rise, .hem:
            return .bottom
        case .footLength:
            return .shoe
        }
    }

    private func garmentPath(in rect: CGRect) -> Path {
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + rect.width * x, y: rect.minY + rect.height * y)
        }

        return Path { path in
            switch family {
            case .top:
                path.move(to: point(0.36, 0.12))
                path.addLine(to: point(0.26, 0.16))
                path.addLine(to: point(0.08, 0.32))
                path.addLine(to: point(0.18, 0.52))
                path.addLine(to: point(0.30, 0.45))
                path.addLine(to: point(0.30, 0.90))
                path.addLine(to: point(0.70, 0.90))
                path.addLine(to: point(0.70, 0.45))
                path.addLine(to: point(0.82, 0.52))
                path.addLine(to: point(0.92, 0.32))
                path.addLine(to: point(0.74, 0.16))
                path.addLine(to: point(0.64, 0.12))
                path.addCurve(to: point(0.36, 0.12), control1: point(0.61, 0.30), control2: point(0.39, 0.30))
                path.closeSubpath()
            case .bottom:
                path.move(to: point(0.27, 0.10))
                path.addLine(to: point(0.73, 0.10))
                path.addLine(to: point(0.78, 0.92))
                path.addLine(to: point(0.55, 0.92))
                path.addLine(to: point(0.50, 0.45))
                path.addLine(to: point(0.45, 0.92))
                path.addLine(to: point(0.22, 0.92))
                path.closeSubpath()
                path.move(to: point(0.28, 0.20))
                path.addLine(to: point(0.72, 0.20))
            case .shoe:
                path.move(to: point(0.12, 0.65))
                path.addCurve(to: point(0.45, 0.42), control1: point(0.22, 0.66), control2: point(0.28, 0.48))
                path.addCurve(to: point(0.72, 0.64), control1: point(0.56, 0.50), control2: point(0.63, 0.60))
                path.addCurve(to: point(0.90, 0.72), control1: point(0.79, 0.68), control2: point(0.87, 0.66))
                path.addLine(to: point(0.88, 0.84))
                path.addLine(to: point(0.14, 0.84))
                path.closeSubpath()
            }
        }
    }

    private func measurementPoints(in rect: CGRect) -> (start: CGPoint, end: CGPoint) {
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + rect.width * x, y: rect.minY + rect.height * y)
        }

        switch kind {
        case .shoulder: return (point(0.27, 0.18), point(0.73, 0.18))
        case .chest: return (point(0.24, 0.45), point(0.76, 0.45))
        case .totalLength:
            return category.serviceGroup == .bottom
                ? (point(0.73, 0.12), point(0.78, 0.90))
                : (point(0.63, 0.17), point(0.63, 0.90))
        case .sleeveLength: return (point(0.72, 0.18), point(0.87, 0.48))
        case .upperAbdomen: return (point(0.27, 0.62), point(0.73, 0.62))
        case .upperWaist: return (point(0.28, 0.70), point(0.72, 0.70))
        case .waist: return (point(0.27, 0.14), point(0.73, 0.14))
        case .hip: return (point(0.25, 0.32), point(0.75, 0.32))
        case .thigh: return (point(0.27, 0.46), point(0.50, 0.46))
        case .rise: return (point(0.50, 0.14), point(0.50, 0.45))
        case .hem:
            return category.serviceGroup == .outer
                ? (point(0.30, 0.88), point(0.70, 0.88))
                : (point(0.22, 0.90), point(0.45, 0.90))
        case .footLength: return (point(0.14, 0.78), point(0.88, 0.78))
        case .underBust: return (point(0.29, 0.58), point(0.71, 0.58))
        case .upperArmWidth: return (point(0.72, 0.26), point(0.84, 0.21))
        }
    }

    private func labelPoint(
        for points: (start: CGPoint, end: CGPoint),
        in rect: CGRect
    ) -> CGPoint {
        let midpoint = CGPoint(x: (points.start.x + points.end.x) / 2, y: (points.start.y + points.end.y) / 2)
        let isVertical = abs(points.start.x - points.end.x) < abs(points.start.y - points.end.y)
        return CGPoint(
            x: isVertical ? max(rect.minX + 42, midpoint.x - 48) : midpoint.x,
            y: isVertical ? midpoint.y : max(rect.minY + 18, midpoint.y - 28)
        )
    }

    private enum DiagramFamily {
        case top
        case bottom
        case shoe
    }
}
