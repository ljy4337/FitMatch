import SwiftUI

struct FitMatchPurchaseFeedback: View {
    let snapshot: PersonalSizeSnapshot
    @EnvironmentObject private var auth: FitMatchAuthSessionStore
    @State private var bought: UUID?
    @State private var comfort: FitMatchWearComfort?
    @State private var saved: FitMatchPurchaseOutcome.Entry?
    @State private var editing = false
    @State private var failed = false
    @State private var deleteRequested = false
    private let store = FitMatchPurchaseOutcome()

    var body: some View {
        if auth.authenticatedUserID == snapshot.ownerId, let suggestion = snapshot.selection {
            VStack(alignment: .leading, spacing: 12) {
                Divider()
                HStack {
                    Text("구매 후 착용감").font(.headline)
                    Spacer()
                    if !editing {
                        Button(saved == nil ? "기록하기" : "수정") { editing = true }
                            .accessibilityIdentifier("purchase.feedback.edit")
                            .frame(minHeight: 44)
                    }
                }
                if editing {
                    Text("제안한 사이즈는 " + suggestion.label + "입니다. 실제 구매한 사이즈를 골라 주세요.")
                        .font(.subheadline)
                    Picker("구매한 사이즈", selection: $bought) {
                        Text("선택").tag(UUID?.none)
                        ForEach(snapshot.sizes) { size in
                            Text(size.label).tag(Optional(size.id))
                        }
                    }
                    .accessibilityIdentifier("purchase.feedback.size")
                    Picker("입어 보니 어땠나요?", selection: $comfort) {
                        Text("미선택").tag(FitMatchWearComfort?.none)
                        ForEach(FitMatchWearComfort.allCases, id: \.self) { value in
                            Text(value.title).tag(Optional(value))
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("purchase.feedback.comfort")
                    Button("착용감 저장") {
                        guard let owner = auth.authenticatedUserID, let bought, let comfort else { return }
                        do {
                            try store.save(snapshot, owner: owner, bought: bought, comfort: comfort)
                            reload()
                        } catch { failed = true }
                    }
                    .buttonStyle(.borderedProminent).tint(.primary).foregroundStyle(Color(.systemBackground))
                    .disabled(bought == nil || comfort == nil)
                    .accessibilityIdentifier("purchase.feedback.save")
                    HStack {
                        Button("취소") { reload() }
                        Spacer()
                        if saved != nil {
                            Button("기록 삭제", role: .destructive) { deleteRequested = true }
                        }
                    }.frame(minHeight: 44)
                } else if let saved, let choice = snapshot.sizes.first(where: { $0.id == saved.bought }) {
                    Text("구매 " + choice.label + " · " + saved.comfort.title)
                        .accessibilityIdentifier("purchase.feedback.saved")
                }
                if failed {
                    Text("기록을 확인하지 못했어요. 다시 시도해 주세요.").foregroundStyle(.red)
                }
                Text("이 기기에만 저장해요. 이전 추천 결과는 바뀌지 않아요.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .task(id: snapshot.requestId) { reload() }
            .confirmationDialog("착용감 기록을 삭제할까요?", isPresented: $deleteRequested) {
                Button("기록 삭제", role: .destructive) {
                    guard let owner = auth.authenticatedUserID else { return }
                    do { try store.remove(snapshot, owner: owner); reload() }
                    catch { failed = true }
                }
            }
        }
    }

    private func reload() {
        guard let owner = auth.authenticatedUserID else { return }
        do {
            saved = try store.entry(for: snapshot, owner: owner)
            bought = saved?.bought
            comfort = saved?.comfort
            editing = false
            failed = false
        } catch { failed = true }
    }
}
