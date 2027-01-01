import SwiftUI

struct FitMatchSizeStrip: View {
    let sizes: [PersonalSizeSnapshot.Size]
    let selected: UUID?
    var recommended: UUID?
    var fitting: UUID?
    var unavailable: Set<UUID> = []
    var accessibilityID: ((PersonalSizeSnapshot.Size) -> String)? = nil
    let select: (UUID) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ViewThatFits(in: .horizontal) {
            buttons(expanding: true)
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    buttons(expanding: false)
                }
                .scrollIndicators(.hidden)
                .onAppear { if let target = selected ?? fitting { proxy.scrollTo(target, anchor: .center) } }
                .onChange(of: selected) { _, id in if let id { proxy.scrollTo(id, anchor: .center) } }
            }
        }
        .padding(4)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private func buttons(expanding: Bool) -> some View {
        HStack(spacing: 3) {
            ForEach(sizes) { size in
                let active = selected == size.id
                let best = recommended == size.id
                let tryOn = fitting == size.id
                Button { select(size.id) } label: {
                    let layout = tryOn || typeSize >= .xxLarge
                        ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 4))
                    layout {
                        Text(size.label).font(.subheadline.bold())
                        if best || tryOn {
                            Text(best ? "추천" : "시착 후보").font(.caption2.weight(.semibold))
                        }
                    }
                    .fixedSize()
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .frame(minWidth: 44, maxWidth: expanding ? .infinity : nil, minHeight: 44)
                    .foregroundStyle(active ? Color(.systemBackground) : .primary)
                    .background(active ? Color.primary : Color.clear, in: RoundedRectangle(cornerRadius: 12))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(unavailable.contains(size.id))
                .accessibilityLabel("\(size.label) 사이즈" + (best ? " 추천" : tryOn ? " 시착 후보" : ""))
                .accessibilityAddTraits(active ? .isSelected : [])
                .accessibilityIdentifier(accessibilityID?(size) ?? "fitGuide.size.\(size.id)")
                .id(size.id)
            }
        }
    }
}

struct FitMatchPurchaseActions: View {
    let shop: (() -> Void)?
    var preparing = false
    let purchase: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize >= .xxLarge ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 9))
        layout {
            if let shop {
                Button(action: shop) {
                    Label("쇼핑몰에서 보기", systemImage: "arrow.up.right")
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .foregroundStyle(Color(.systemBackground))
                        .background(Color.primary, in: RoundedRectangle(cornerRadius: 16))
                }
                .accessibilityIdentifier("fitGuide.shop")
            }
            Button(action: purchase) {
                HStack(spacing: 5) {
                    if preparing { ProgressView().controlSize(.small) }
                    Text(preparing ? "등록 준비 중" : "구매 완료")
                }
                .frame(maxWidth: typeSize >= .xxLarge || shop == nil ? .infinity : 145, minHeight: 52)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
            }
            .accessibilityIdentifier("fitGuide.purchase")
            .accessibilityHint("실제로 구매한 사이즈를 선택해 내 옷장에 등록해요")
            .disabled(preparing)
        }
        .font(.subheadline.bold())
        .buttonStyle(.plain)
        .padding(.horizontal, 18).padding(.vertical, 12)
        .background(Color(.systemBackground))
        .overlay(alignment: .top) { Divider() }
    }
}
