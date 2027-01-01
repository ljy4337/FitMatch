import Foundation
import Testing
import SwiftData
@testable import FitMatch

struct MyClosetSwipeDeletionInteractionTests {
    @Test func pendingDeletionLocksSelectionAndTracksEachItemUntilCompletion() throws {
        let source = try myClosetViewSource()
        // Since the multi-select release the list locks for the whole batch.
        // The individual editor still exposes visible deletion progress.
        #expect(source.contains(".disabled(deletingItemID != nil)"))
        let batch = try #require(source.components(separatedBy: "private func deleteItems(_ ids: [UUID])").last)
        #expect(batch.contains("guard deletingItemID == nil, let first = ids.first else { return }"))
        #expect(batch.contains("deletingItemID = first"))
        #expect(batch.contains("defer { deletingItemID = nil }"))
        #expect(batch.contains("for id in ids"))
        #expect(batch.contains("deletingItemID = id"))
        #expect(batch.contains("guard authSession.authenticatedUserID == owner else { return }"))
        #expect(try closetItemDetailViewSource().contains("ProgressView(\"삭제 중\")"))
    }

    @Test func nativeSwipeUsesConfirmationForBothEntryPoints() throws {
        let source = try myClosetViewSource()
        let history = try sourceFile(named: "RecommendationHistoryView.swift")
        let nativeSwipe = ".swipeActions(edge: .trailing, allowsFullSwipe: false)"
        for view in [source, history] {
            #expect(view.contains(nativeSwipe))
            #expect(view.contains("if !selection.active"))
            #expect(view.contains("pendingDeleteIDs = Array(selection.ids)"))
            #expect(view.contains("get: { !pendingDeleteIDs.isEmpty }"))
            #expect(view.contains("Button(\"취소\", role: .cancel)"))
            #expect(view.contains("Button(\"삭제\", role: .destructive)"))
        }
        let swipe = try #require(source.components(separatedBy: nativeSwipe).last)
            .components(separatedBy: ".listRowSeparator")[0]
        let historyAction = try #require(history.components(separatedBy: "private func deleteSwipeButton(").last)
            .components(separatedBy: "\n}")[0]
        #expect(swipe.contains(".disabled(deletingItemID != nil)"))
        #expect(swipe.contains("pendingDeleteIDs = [item.id]"))
        #expect(historyAction.contains("pendingDeleteIDs = [record.recordID]"))
        for action in [swipe, historyAction] {
            #expect(action.contains("Label(\"삭제\", systemImage: \"trash\")"))
            #expect(action.contains(".tint(.red)"))
            #expect(!action.contains("deleteItem("))
            #expect(!action.contains("deleteItems("))
            #expect(!action.contains("deleteHistories("))
            #expect(!action.contains("role: .destructive"))
        }
        #expect(source.contains("deleteItems(ids)"))
        #expect(history.contains("deleteHistories(ids)"))
        #expect(!source.contains("MyClosetSwipeDeleteRow"))
        #expect(!source.contains("DragGesture"))
    }

    @Test @MainActor func editDeletionCannotRemoveGarmentWithoutServerAuthority() async throws {
        // Detail editing now exposes deletion. Its safety contract is the same
        // server-first action as swipe deletion, not absence of a UI symbol.
        let schema = Schema([UserFit.self, Product.self, ProductSize.self,
            Brand.self, RecommendationHistory.self])
        let container = try ModelContainer(for: schema,
            configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        let context = ModelContext(container)
        let item = UserFit(sourceType: .manual, sourceName: "직접 입력",
            brandName: "검증", gender: .men, productName: "삭제 검증",
            category: .top, detailCategory: .shortSleeve, sizeName: "M",
            measurements: GarmentMeasurements(shoulder: 45, chest: 50, totalLength: 70, sleeveLength: 20),
            fitMemo: "", satisfaction: 4, isRepresentative: false)
        context.insert(item)
        try context.save()
        let id = item.id
        let result = await FitMatchClosetDeletionAction.delete(item: item,
            histories: [], in: context, comparisonSync: nil, closetSync: nil)
        #expect(result == .serverClosetUnavailable)
        #expect(try context.fetch(FetchDescriptor<UserFit>()).map(\.id) == [id])
    }

    private func myClosetViewSource() throws -> String {
        try sourceFile(named: "MyClosetView.swift")
    }

    private func closetItemDetailViewSource() throws -> String {
        try sourceFile(named: "ClosetItemDetailView.swift")
    }

    private func sourceFile(named fileName: String) throws -> String {
        let repositoryRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        return try String(
            contentsOf: repositoryRoot
                .appendingPathComponent("FitMatch/Views")
                .appendingPathComponent(fileName),
            encoding: .utf8
        )
    }
}
