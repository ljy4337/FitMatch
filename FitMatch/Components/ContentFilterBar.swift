import SwiftUI

enum ContentListLayout: String, CaseIterable {
    case list, largeList, grid, denseGrid

    var systemImage: String {
        switch self {
        case .list: "list.bullet"
        case .largeList: "list.bullet.rectangle"
        case .grid: "square.grid.2x2"
        case .denseGrid: "square.grid.3x3"
        }
    }

    var title: String {
        switch self {
        case .list: "작은 목록"
        case .largeList: "큰 목록"
        case .grid: "2열 격자"
        case .denseGrid: "3열 격자"
        }
    }

    func columnCount(accessible: Bool) -> Int {
        accessible ? 1 : (self == .denseGrid ? 3 : 2)
    }

    mutating func toggle() {
        let options = Self.allCases
        if let index = options.firstIndex(of: self) {
            self = options[(index + 1) % options.count]
        }
    }
}

struct ContentCollectionSelection {
    var active = false
    var ids = Set<UUID>()

    mutating func toggle(_ id: UUID) {
        if !active { active = true }
        if !ids.insert(id).inserted { ids.remove(id) }
    }
}

struct ContentSelectionBar: View {
    @Binding var selection: ContentCollectionSelection
    let delete: () -> Void

    var body: some View {
        HStack {
            Button("취소") { selection = .init() }
            Spacer()
            Text("\(selection.ids.count)개 선택")
            Spacer()
            Button("삭제", role: .destructive, action: delete)
                .foregroundStyle(.red)
                .disabled(selection.ids.isEmpty)
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 20)
        .frame(minHeight: 44)
    }
}

struct ContentSelectionMark: View {
    let selected: Bool

    var body: some View {
        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
            .font(.title3)
            .foregroundStyle(.primary)
            .padding(6)
            .background(Color(.systemBackground), in: Circle())
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }
}

struct ContentFilterBar: View {
    let filters: [ContentFilterItem]
    @Binding var layout: ContentListLayout
    var onSelectItems: (() -> Void)?

    private let filterControlWidth: CGFloat = 148

    var body: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(filters) { item in
                        Menu {
                            ForEach(item.options) { option in
                                Button {
                                    item.onSelect(option.id)
                                } label: {
                                    if option.id == item.selectedID {
                                        Label(option.title, systemImage: "checkmark")
                                    } else {
                                        Text(option.title)
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Text(item.selectedTitle)
                                    .font(.caption.weight(.bold))
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Image(systemName: "chevron.down")
                                    .fitMatchInlineAction()
                                    .font(.caption2.weight(.bold))
                                    .accessibilityHidden(true)
                            }
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 12)
                            .frame(width: filterControlWidth, height: 34)
                            .background(Color(.secondarySystemGroupedBackground), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(item.selectedTitle)
                    }
                }
                .padding(.vertical, 1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if let onSelectItems {
                Button("선택", action: onSelectItems)
                    .font(.caption.weight(.semibold))
                    .frame(minWidth: 44, minHeight: 44)
                    .buttonStyle(.borderless)
            }

            Button {
                layout.toggle()
            } label: {
                Image(systemName: layout.systemImage)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.primary)
                    .frame(width: 44, height: 44)
                    .background(Color(.secondarySystemGroupedBackground), in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("보기 방식 변경")
            .accessibilityValue(layout.title)
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(Color(.systemBackground))
    }
}

struct ContentFilterItem: Identifiable {
    let id: String
    let selectedID: String
    let selectedTitle: String
    let options: [ContentFilterOption]
    let onSelect: (String) -> Void
}

struct ContentFilterOption: Identifiable {
    let id: String
    let title: String
}
