import SwiftData
import SwiftUI

struct FitMatchClosetWearFeedbackSheet: View {
    let items: [UserFit]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if items.isEmpty {
                    ContentUnavailableView("착용감을 모두 기록했어요", systemImage: "checkmark.circle")
                } else {
                    List {
                        Section("아직 착용감을 모르는 옷") {
                            ForEach(items) { item in
                                NavigationLink {
                                    FitMatchClosetWearFeedbackEditor(item: item, onSaved: { dismiss() })
                                } label: {
                                    HStack(spacing: 12) {
                                        ProductThumbnailView(imageURLString: item.imageURLStringForDisplay,
                                                             category: item.category, width: 44, height: 56,
                                                             cornerRadius: 10)
                                            .accessibilityHidden(true)
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(item.productName).font(.subheadline.bold())
                                            Text(item.sizeName.fitMatchKoreanSizeDisplayName)
                                                .font(.footnote).foregroundStyle(.secondary)
                                        }
                                    }
                                }
                                .accessibilityIdentifier("fitmatch-wear-item")
                            }
                        }
                    }
                }
            }
            .navigationTitle("착용감 추가")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("닫기") { dismiss() }
                }
            }
        }
    }
}

struct FitMatchClosetWearFeedbackEditor: View {
    let item: UserFit
    let onSaved: () -> Void
    let expectedClosetID: UUID?
    let showCancel: Bool
    @Environment(\.dismiss) private var dismiss
    private let original: FitMatchClosetWearFeedback

    @Environment(\.modelContext) private var modelContext
    @Environment(\.fitMatchClosetSyncCoordinator) private var closetSync
    @EnvironmentObject private var authSession: FitMatchAuthSessionStore
    @State private var feedback: FitMatchClosetWearFeedback
    @State private var saveTask: Task<Void, Never>?
    @State private var failed = false

    init(item: UserFit, expectedClosetID: UUID? = nil, showCancel: Bool = false, onSaved: @escaping () -> Void) {
        self.showCancel = showCancel
        self.expectedClosetID = expectedClosetID
        self.item = item
        self.onSaved = onSaved
        original = item.wearFeedback
        _feedback = State(initialValue: original)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                garmentSummary
                if expectedClosetID != nil {
                    Text("저장하면 지금 보고 있는 상품의 사이즈를 다시 계산해요.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                FitMatchCard(shadowRadius: 0) {
                    FitMatchWearFeedbackFields(feedback: $feedback)
                }
            }
            .padding(20)
            .disabled(saveTask != nil)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("착용감 기록")
        .navigationBarTitleDisplayMode(.inline)
        .interactiveDismissDisabled(saveTask != nil)
        .onDisappear { saveTask?.cancel() }
        .onChange(of: authSession.authenticatedUserID) { _, _ in
            saveTask?.cancel()
            if showCancel { dismiss() } else { onSaved() }
        }
        .toolbar {
            if showCancel {
                ToolbarItem(placement: .cancellationAction) {
                    Button("닫기") { dismiss() }.disabled(saveTask != nil)
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                if saveTask != nil {
                    ProgressView()
                } else {
                    Button("저장", action: save)
                        .disabled(feedback == original || (expectedClosetID != nil && feedback.comfort == nil))
                }
            }
        }
        .alert("착용 정보를 저장하지 못했어요", isPresented: $failed) {
            Button("확인", role: .cancel) {}
        } message: {
            Text("입력한 내용은 유지됩니다. 연결을 확인한 뒤 다시 시도해 주세요.")
        }
    }

    private var garmentSummary: some View {
        HStack(alignment: .center, spacing: 14) {
            ProductThumbnailView(imageURLString: item.imageURLStringForDisplay, category: item.category,
                                 width: 68, height: 88, cornerRadius: 14)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(item.brandName)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(item.productName)
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text("보유 사이즈 \(item.sizeName.fitMatchKoreanSizeDisplayName)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func save() {
        guard let closetSync, let userID = authSession.authenticatedUserID else {
            failed = true
            return
        }
        let update = feedback.changes(from: original)
        saveTask = Task { @MainActor in
            let saved = await closetSync.saveClosetWearFeedback(
                item: item, update: update, userID: userID, modelContext: modelContext,
                expectedClosetID: expectedClosetID
            )
            saveTask = nil
            guard !Task.isCancelled, authSession.authenticatedUserID == userID else { return }
            if saved { onSaved() } else { failed = true }
        }
    }
}
