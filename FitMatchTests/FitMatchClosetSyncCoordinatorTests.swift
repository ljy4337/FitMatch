import Foundation
import SwiftData
import Testing
@testable import FitMatch

@MainActor
struct FitMatchClosetSyncCoordinatorTests {
    @Test func quickWearEditRequiresCorrectOwnerAndExactReadbackAndCanClearFit() async throws {
        let user = UUID(), clientID = UUID(), serverID = UUID()
        let empty = manualRemoteRecord(clientItemID: clientID, serverID: serverID)
        let feedback = FitMatchClosetWearFeedback(comfort: .good, fit: .over)
        let comfortOnly = FitMatchClosetWearFeedback(comfort: .good, fit: nil)
        let rated = manualRemoteRecord(clientItemID: clientID, serverID: serverID, feedback: feedback)
        let cleared = manualRemoteRecord(clientItemID: clientID, serverID: serverID, feedback: comfortOnly)
        let wrongID = manualRemoteRecord(clientItemID: clientID, feedback: feedback)
        // Initial sync, wrong server identity at read-back, then two exact patches.
        let remote = ClosetSyncRemoteStub(items: [empty], listResponses: [
            [empty], [empty], [empty], [wrongID], [empty], [rated], [rated], [cleared]
        ])
        let container = try inMemoryContainer()
        let context = ModelContext(container)
        let coordinator = FitMatchClosetSyncCoordinator(
            remote: remote, defaults: try #require(UserDefaults(suiteName: UUID().uuidString))
        )
        await coordinator.synchronize(userID: user, modelContext: context)
        let item = try #require(try context.fetch(FetchDescriptor<UserFit>()).first)
        let patch = feedback.changes()
        let rejected = await coordinator.saveClosetWearFeedback(
            item: item, update: patch, userID: UUID(), modelContext: context)
        #expect(!rejected)
        #expect(await remote.listCallCount() == 1)
        let mismatched = await coordinator.saveClosetWearFeedback(
            item: item, update: patch, userID: user, modelContext: context, expectedClosetID: UUID())
        #expect(!mismatched)
        #expect(await remote.wearPatchLog.isEmpty)
        let stale = await coordinator.saveClosetWearFeedback(
            item: item, update: patch, userID: user, modelContext: context)
        #expect(!stale)
        #expect(item.wearFeedback == .init())
        let saved = await coordinator.saveClosetWearFeedback(
            item: item, update: patch, userID: user, modelContext: context, expectedClosetID: serverID)
        #expect(saved)
        #expect(item.wearFeedback == feedback)
        let clear = comfortOnly.changes(from: feedback)
        let removed = await coordinator.saveClosetWearFeedback(
            item: item, update: clear, userID: user, modelContext: context)
        #expect(removed)
        let persisted = try #require(try ModelContext(container).fetch(FetchDescriptor<UserFit>()).first)
        #expect(persisted.wearFeedback == comfortOnly)
        #expect(await remote.wearPatchLog == [patch, patch, clear])
        #expect(await remote.updateCallCount() == 0)
    }

    @Test func syncWireRequiresAnExplicitOwnerAndDeletionList() throws {
        // Same receipt as the disposable PostgreSQL fixture. Empty active
        // lists are valid, but a missing receipt in the new RPC never is.
        let json = """
        {"items":[],"deletion_receipt":{
          "owner_id":"30000000-0000-4000-8000-000000000001",
          "tombstones":[{
            "deleted_at":"2026-12-22T21:00:00+09:00",
            "client_item_id":"20000000-0000-4000-8000-000000000001",
            "closet_item_id":"10000000-0000-4000-8000-000000000001"
          }]
        }}
        """
        let decoder = JSONDecoder()
        let receipt = try decoder.decode(VNextClosetSyncDTO.self, from: Data(json.utf8)).deletionReceipt
        let tombstone = try #require(receipt.tombstones.first)
        #expect(receipt.ownerID.uuidString == "30000000-0000-4000-8000-000000000001")
        #expect(tombstone.clientItemID.uuidString == "20000000-0000-4000-8000-000000000001")
        #expect(tombstone.closetItemID.uuidString == "10000000-0000-4000-8000-000000000001")
        #expect(ISO8601DateFormatter().date(from: tombstone.deletedAt) != nil)
        for malformed in [#"{"items":[]}"#, json.replacingOccurrences(of: "owner_id", with: "unknown"),
                          json.replacingOccurrences(of: "tombstones", with: "unknown")] {
            #expect(throws: DecodingError.self) {
                _ = try decoder.decode(VNextClosetSyncDTO.self, from: Data(malformed.utf8))
            }
        }
    }

    @Test func crossDeviceDeletionDisablesUploadsAndPreservesSharedHistoryAndInput() async throws {
        let container = try inMemoryContainer()
        let context = ModelContext(container)
        let defaultsName = "FitMatchClosetSyncCoordinatorTests.CrossDeviceDelete.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: defaultsName))
        defer { defaults.removePersistentDomain(forName: defaultsName) }
        let ownerID = UUID()
        let item = localRetailerItem(authority: .userExplicit)
        let deletedAt = "2026-12-22T00:00:00Z"
        let staleRecord = manualRemoteRecord(clientItemID: item.id)
        let tombstone = FitMatchClosetTombstone(
            clientItemID: item.id, closetItemID: staleRecord.closetItemID, deletedAt: deletedAt
        )
        let remote = ClosetSyncRemoteStub(
            items: [],
            tombstonedClientItemIDs: [item.id],
            listResponses: [[], [staleRecord]],
            deletionReceipts: [1: .init(ownerID: ownerID, tombstones: [tombstone])]
        )
        let coordinator = FitMatchClosetSyncCoordinator(remote: remote, defaults: defaults)
        _ = try coordinator.prepareLocalCache(for: ownerID, modelContext: context)
        let product = Product(name: "예시 상품", category: .bottom)
        let selectedSize = ProductSize(name: "L", measurements: item.measurements, product: item.sourceProduct)
        item.sourceProductSize = selectedSize
        item.sizeName = "L"
        item.fitMemo = "다른 기기 삭제 전에 입력한 메모"
        let pendingEdit = FitMatchLinkedSizeEditIntent(
            token: UUID(), userID: ownerID, clientItemID: item.id,
            selectedDisplaySizeID: selectedSize.id,
            productID: try #require(item.sourceProduct?.id),
            variantID: UUID(), productSizeID: UUID(), localUpdatedAt: item.updatedAt
        )
        FitMatchLinkedSizeEditIntentStore.store(pendingEdit, defaults: defaults)

        let recommendedSize = ProductSize(name: "M", measurements: item.measurements, product: product)
        product.sizes = [recommendedSize]
        let differences = GarmentMeasurements(shoulder: 0, chest: 0, totalLength: 0, sleeveLength: 0)
        let history = RecommendationHistory(
            product: product, recommendedSize: recommendedSize, userFit: item,
            totalDifference: 0, measurementDifferences: differences
        )
        let otherHistory = RecommendationHistory(
            product: product, recommendedSize: recommendedSize, userFit: item,
            totalDifference: 0, measurementDifferences: differences
        )
        context.insert(item)
        context.insert(history)
        context.insert(otherHistory)
        try context.save()

        await coordinator.synchronize(userID: ownerID, modelContext: context)

        #expect(coordinator.state == .synced)
        #expect(await remote.capturedUpsertRequest() == nil)
        #expect(await remote.hasTombstone(clientItemID: item.id))
        #expect(item.isDeletedClosetItem)
        #expect(!item.isActiveClosetItem)
        #expect(!item.isHistoryOnlyReferenceSnapshot)
        #expect(history.userFit === item)

        RecommendationHistoryStore.deleteImmutableProjection(for: history, modelContext: context)
        try context.save()
        let reopenedContext = ModelContext(container)
        let reopened = FitMatchClosetSyncCoordinator(remote: remote, defaults: defaults)
        await reopened.synchronize(userID: ownerID, modelContext: reopenedContext)

        let preserved = try #require(reopenedContext.fetch(FetchDescriptor<UserFit>()).first)
        let remainingHistory = try #require(reopenedContext.fetch(FetchDescriptor<RecommendationHistory>()).first)
        #expect(reopened.state == .synced)
        #expect(!preserved.isActiveClosetItem)
        #expect(preserved.fitMemo == "다른 기기 삭제 전에 입력한 메모")
        #expect(preserved.sourceProductSize?.id == selectedSize.id)
        #expect(preserved.sizeName == "L")
        #expect(remainingHistory.userFit.id == preserved.id)
        #expect(FitMatchLinkedSizeEditIntentStore.intent(
            userID: ownerID, clientItemID: preserved.id, defaults: defaults
        ) == pendingEdit)
        #expect(await remote.capturedUpsertRequest() == nil)
        #expect(await remote.updateCallCount() == 0)
    }

    @Test func missingItemWithoutDeletionReceiptKeepsExistingUploadBehavior() async throws {
        let container = try inMemoryContainer()
        let context = ModelContext(container)
        let item = localReferenceItem(id: UUID(), isReference: false)
        let defaultsName = "FitMatchClosetSyncCoordinatorTests.LegacyOmission.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: defaultsName))
        defer { defaults.removePersistentDomain(forName: defaultsName) }
        let ownerID = UUID()
        let remote = ClosetSyncRemoteStub(items: [], persistsManualUpserts: true)
        let coordinator = FitMatchClosetSyncCoordinator(remote: remote, defaults: defaults)
        _ = try coordinator.prepareLocalCache(for: ownerID, modelContext: context)
        context.insert(item)
        try context.save()

        await coordinator.synchronize(userID: ownerID, modelContext: context)

        #expect(coordinator.state == .synced)
        #expect(item.isActiveClosetItem)
        #expect(await remote.capturedUpsertRequest()?.clientItemID == item.id)
    }

    @Test(arguments: ["foreignOwner", "activeClientID", "activeServerID", "badDate", "duplicate"])
    func malformedDeletionReceiptRejectsEntirePass(problem: String) async throws {
        let container = try inMemoryContainer()
        let context = ModelContext(container)
        let defaultsName = "FitMatchClosetSyncCoordinatorTests.InvalidDeletion.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: defaultsName))
        defer { defaults.removePersistentDomain(forName: defaultsName) }
        let ownerID = UUID()
        let item = localReferenceItem(id: UUID(), isReference: false)
        let activeRecord = manualRemoteRecord(clientItemID: problem == "activeClientID" ? item.id : UUID())
        let tombstone = FitMatchClosetTombstone(
            clientItemID: item.id,
            closetItemID: problem == "activeServerID" ? activeRecord.closetItemID : UUID(),
            deletedAt: problem == "badDate" ? "invalid" : "2026-12-22T00:00:00Z"
        )
        let receipt = FitMatchClosetDeletionReceipt(
            ownerID: problem == "foreignOwner" ? UUID() : ownerID,
            tombstones: problem == "duplicate" ? [tombstone, tombstone] : [tombstone]
        )
        let remote = ClosetSyncRemoteStub(items: [activeRecord], deletionReceipts: [1: receipt])
        let coordinator = FitMatchClosetSyncCoordinator(remote: remote, defaults: defaults)
        _ = try coordinator.prepareLocalCache(for: ownerID, modelContext: context)
        context.insert(item)
        try context.save()

        await coordinator.synchronize(userID: ownerID, modelContext: context)

        #expect(coordinator.state == .pendingRetry)
        #expect(coordinator.failure == .list)
        #expect(item.isActiveClosetItem)
        #expect(try context.fetchCount(FetchDescriptor<UserFit>()) == 1)
        #expect(await remote.capturedUpsertRequest() == nil)
        #expect(await remote.updateCallCount() == 0)
    }

    @Test func rejectedBackgroundUpdatePreservesLocalChangesForRetry() async throws {
        let container = try inMemoryContainer()
        let context = ModelContext(container)
        let defaultsName = "FitMatchClosetSyncCoordinatorTests.FailedUpdate.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: defaultsName))
        defer { defaults.removePersistentDomain(forName: defaultsName) }
        let userID = UUID()
        let item = localReferenceItem(id: UUID(), isReference: false)
        let remote = ClosetSyncRemoteStub(
            items: [manualRemoteRecord(clientItemID: item.id)],
            persistsManualUpdates: true,
            updateRejectionCount: 1
        )
        let coordinator = FitMatchClosetSyncCoordinator(remote: remote, defaults: defaults)
        _ = try coordinator.prepareLocalCache(for: userID, modelContext: context)
        context.insert(item)
        item.productName = "저장되지 않은 수정"
        item.fitMemo = "재시도할 메모"
        try context.save()

        await coordinator.synchronize(userID: userID, modelContext: context)

        #expect(coordinator.state == .pendingRetry)
        #expect(await remote.updateCallCount() == 1)
        #expect(item.productName == "저장되지 않은 수정")
        #expect(item.fitMemo == "재시도할 메모")
        #expect(coordinator.lastErrorMessage == "변경사항을 저장하지 못했어요.")

        await coordinator.retrySynchronization(userID: UUID(), modelContext: context)
        #expect(await remote.updateCallCount() == 1)
        #expect(coordinator.state == .pendingRetry)

        await coordinator.retrySynchronization(userID: userID, modelContext: context)
        #expect(await remote.updateCallCount() == 2)
        #expect(item.productName == "저장되지 않은 수정")
        #expect(item.fitMemo == "재시도할 메모")
        #expect(coordinator.state == .synced)
        #expect(coordinator.failure == nil)
    }

    @Test func confirmedDeletionClearsOnlyItsOwnSaveFailure() async throws {
        let container = try inMemoryContainer()
        let context = ModelContext(container)
        let user = UUID()
        let first = localReferenceItem(id: UUID(), isReference: false)
        let second = localReferenceItem(id: UUID(), isReference: false)
        let remote = ClosetSyncRemoteStub(
            items: [manualRemoteRecord(clientItemID: first.id), manualRemoteRecord(clientItemID: second.id)],
            persistsManualUpdates: true, allowsDeletion: true, updateRejectionCount: 2
        )
        let defaultsName = "FitMatchClosetSyncCoordinatorTests.DeleteAfterEdit.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: defaultsName))
        defer { defaults.removePersistentDomain(forName: defaultsName) }
        let coordinator = FitMatchClosetSyncCoordinator(remote: remote, defaults: defaults)
        _ = try coordinator.prepareLocalCache(for: user, modelContext: context)
        for item in [first, second] {
            context.insert(item)
            item.fitMemo = "저장할 변경사항"
        }
        try context.save()
        await coordinator.synchronize(userID: user, modelContext: context)
        #expect(coordinator.failure == .save)
        #expect(await remote.updateCallCount() == 2)

        let failed = await FitMatchClosetDeletionAction.delete(item: first, histories: [],
            in: context, comparisonSync: nil, closetSync: coordinator)
        #expect(failed == .deleted)
        #expect(coordinator.failure == .save)
        #expect(coordinator.rejectionReason?.contains("다른 옷") == true)
        #expect(try context.fetch(FetchDescriptor<UserFit>()).map(\.id) == [second.id])

        let last = await FitMatchClosetDeletionAction.delete(item: second, histories: [],
            in: context, comparisonSync: nil, closetSync: coordinator)
        #expect(last == .deleted)
        #expect(coordinator.failure == nil)
        #expect(coordinator.state == .synced)
        #expect(try context.fetchCount(FetchDescriptor<UserFit>()) == 0)
        #expect(await remote.updateCallCount() == 2)
    }

    @Test func failedListDoesNotRollBackUnsavedLocalInput() async throws {
        let container = try inMemoryContainer()
        let context = ModelContext(container)
        let defaultsName = "FitMatchClosetSyncCoordinatorTests.FailedList.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: defaultsName))
        defer { defaults.removePersistentDomain(forName: defaultsName) }
        let userID = UUID()
        let remote = ClosetSyncRemoteStub(items: [], listFailureCount: 1)
        let coordinator = FitMatchClosetSyncCoordinator(remote: remote, defaults: defaults)
        _ = try coordinator.prepareLocalCache(for: userID, modelContext: context)
        let item = localReferenceItem(id: UUID(), isReference: false)
        context.insert(item)
        try context.save()
        item.fitMemo = "아직 저장하지 않은 입력"

        await coordinator.synchronize(userID: userID, modelContext: context)

        #expect(coordinator.state == .pendingRetry)
        #expect(item.fitMemo == "아직 저장하지 않은 입력")
        #expect(coordinator.lastErrorMessage == "옷장 정보를 업데이트하지 못했어요.")
    }

    @Test func retryKeepsFailureVisibleUntilAuthoritativeSuccess() async throws {
        let container = try inMemoryContainer()
        let context = ModelContext(container)
        let defaultsName = "FitMatchClosetSyncCoordinatorTests.RetryFailure.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: defaultsName))
        defer { defaults.removePersistentDomain(forName: defaultsName) }
        let retryGate = JourneyAsyncGate()
        let remote = ClosetSyncRemoteStub(items: [], listGates: [2: retryGate], listFailureCount: 1)
        let coordinator = FitMatchClosetSyncCoordinator(remote: remote, defaults: defaults)
        let userID = UUID()
        await coordinator.synchronize(userID: userID, modelContext: context)
        let failure = try #require(coordinator.lastErrorMessage)

        let retry = Task { @MainActor in
            await coordinator.retrySynchronization(userID: userID, modelContext: context)
        }
        await retryGate.waitForArrival(atLeast: 1)
        #expect(coordinator.state == .syncing)
        #expect(coordinator.lastErrorMessage == failure)
        await coordinator.retrySynchronization(userID: userID, modelContext: context)
        await retryGate.open()
        await retry.value

        #expect(await remote.listCallCount() == 2)
        #expect(coordinator.state == .synced)
        #expect(coordinator.lastErrorMessage == nil)
    }

    @Test func manualEditListFailureIsTypedRetryableAndPreservesDraft() async throws {
        let container = try inMemoryContainer()
        let context = ModelContext(container)
        let userID = UUID()
        let item = localReferenceItem(id: UUID(), isReference: false)
        let draft = localReferenceItem(id: UUID(), isReference: false)
        draft.productName = "입력 중인 수정 내용"
        let remote = ClosetSyncRemoteStub(items: [], listFailureCount: 1)
        let defaultsName = "FitMatchClosetSyncCoordinatorTests.EditFailure.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: defaultsName))
        defer { defaults.removePersistentDomain(forName: defaultsName) }
        let coordinator = FitMatchClosetSyncCoordinator(remote: remote, defaults: defaults)
        coordinator.prepareForAuthenticatedUser(userID)

        let outcome = await coordinator.saveManualClosetEdit(
            item: item, editedItem: draft, userID: userID, modelContext: context
        )

        #expect(outcome == .retryableFailure)
        #expect(draft.productName == "입력 중인 수정 내용")
        #expect(await remote.updateCallCount() == 0)
    }

    @Test func manualEditDoesNotReportSavedWhenReadbackRetainsPreviousValues() async throws {
        let container = try inMemoryContainer()
        let context = ModelContext(container)
        let userID = UUID()
        let item = localReferenceItem(id: UUID(), isReference: false)
        context.insert(item)
        try context.save()
        let remote = ClosetSyncRemoteStub(items: [manualRemoteRecord(clientItemID: item.id)])
        let coordinator = FitMatchClosetSyncCoordinator(remote: remote)
        coordinator.prepareForAuthenticatedUser(userID)
        _ = try coordinator.prepareLocalCache(for: userID, modelContext: context)

        let edited = localReferenceItem(id: UUID(), isReference: false)
        edited.productName = "수정한 직접 등록 옷"
        edited.chest = 58

        let outcome = await coordinator.saveManualClosetEdit(
            item: item,
            editedItem: edited,
            userID: userID,
            modelContext: context
        )

        guard case .reconciliationRequired = outcome else {
            Issue.record("A stale server read-back must not report a completed manual edit")
            return
        }
        #expect(item.productName != "수정한 직접 등록 옷")
        #expect(item.chest == 50)
        #expect(await remote.updateCallCount() == 1)
    }

    @Test func manualEditDoesNotMutateLocalItemWhenServerRejects() async throws {
        let container = try inMemoryContainer()
        let context = ModelContext(container)
        let userID = UUID()
        let item = localReferenceItem(id: UUID(), isReference: false)
        context.insert(item)
        try context.save()
        let remoteRecord = manualRemoteRecord(clientItemID: item.id)
        let remote = ClosetSyncRemoteStub(
            items: [remoteRecord],
            updateRejectionCount: 1
        )
        let coordinator = FitMatchClosetSyncCoordinator(remote: remote)
        coordinator.prepareForAuthenticatedUser(userID)
        _ = try coordinator.prepareLocalCache(for: userID, modelContext: context)

        let edited = localReferenceItem(id: UUID(), isReference: false)
        edited.productName = "수정한 직접 등록 옷"
        edited.chest = 58

        let outcome = await coordinator.saveManualClosetEdit(
            item: item,
            editedItem: edited,
            userID: userID,
            modelContext: context
        )

        guard case .failed = outcome else {
            Issue.record("A rejected manual edit must not report success")
            return
        }
        #expect(item.productName != "수정한 직접 등록 옷")
        #expect(item.chest == 50)
        #expect(await remote.updateCallCount() == 1)
    }

    @Test func manualEditAppliesVerifiedServerReadback() async throws {
        let container = try inMemoryContainer()
        let context = ModelContext(container)
        let userID = UUID()
        let item = localReferenceItem(id: UUID(), isReference: false)
        context.insert(item)
        try context.save()
        let remote = ClosetSyncRemoteStub(
            items: [manualRemoteRecord(clientItemID: item.id)],
            persistsManualUpdates: true
        )
        let coordinator = FitMatchClosetSyncCoordinator(remote: remote)
        coordinator.prepareForAuthenticatedUser(userID)
        _ = try coordinator.prepareLocalCache(for: userID, modelContext: context)

        let edited = localReferenceItem(id: UUID(), isReference: false)
        edited.productName = "수정한 직접 등록 옷"
        edited.chest = 58

        let outcome = await coordinator.saveManualClosetEdit(
            item: item,
            editedItem: edited,
            userID: userID,
            modelContext: context
        )

        #expect(outcome == .saved)
        #expect(item.productName == "수정한 직접 등록 옷")
        #expect(item.chest == 58)
        #expect(await remote.updateCallCount() == 1)
    }

    @Test func manualRegistrationDoesNotPublishWithoutAuthoritativeReadback() async throws {
        let container = try inMemoryContainer()
        let context = ModelContext(container)
        let remote = ClosetSyncRemoteStub(items: [])
        let coordinator = FitMatchClosetSyncCoordinator(remote: remote)
        let userID = UUID()
        coordinator.prepareForAuthenticatedUser(userID)
        let draft = localReferenceItem(id: UUID(), isReference: false)
        var succeeded = false
        do {
            _ = try await coordinator.registerManualServerFirst(draft, userID: userID, modelContext: context)
            succeeded = true
        } catch {}
        #expect(!succeeded)
        #expect(try context.fetch(FetchDescriptor<UserFit>()).isEmpty)
    }

    @Test(arguments: [ProductSourceType.manual, .marketplace])
    func manualRegistrationRetriesReadbackWithoutSecondWrite(source: ProductSourceType) async throws {
        let container = try inMemoryContainer()
        let context = ModelContext(container)
        let remote = ClosetSyncRemoteStub(items: [], listFailureCount: 1, persistsManualUpserts: true)
        let coordinator = FitMatchClosetSyncCoordinator(remote: remote)
        let userID = UUID()
        coordinator.prepareForAuthenticatedUser(userID)
        let draft = localReferenceItem(id: UUID(), isReference: false)
        draft.sourceType = source
        if source == .marketplace { draft.sourceName = "무신사" }
        do {
            _ = try await coordinator.registerManualServerFirst(draft, userID: userID, modelContext: context)
            Issue.record("A failed readback must not report saved")
        } catch {}
        #expect(try context.fetch(FetchDescriptor<UserFit>()).isEmpty)
        let saved = try await coordinator.registerManualServerFirst(draft, userID: userID, modelContext: context)
        #expect(saved.id == draft.id)
        #expect(saved.measurements.chest == 50)
        #expect(try context.fetch(FetchDescriptor<UserFit>()).count == 1)
        #expect(await remote.manualUpsertCount() == 1)
    }

    @Test func manualRegistrationRejectsChangedAccountWithoutLocalSave() async throws {
        let container = try inMemoryContainer()
        let context = ModelContext(container)
        let remote = ClosetSyncRemoteStub(items: [], persistsManualUpserts: true)
        let coordinator = FitMatchClosetSyncCoordinator(remote: remote)
        let originalUser = UUID()
        coordinator.prepareForAuthenticatedUser(UUID())
        do {
            _ = try await coordinator.registerManualServerFirst(
                localReferenceItem(id: UUID(), isReference: false),
                userID: originalUser, modelContext: context
            )
            Issue.record("An old account must not save")
        } catch {}
        #expect(try context.fetch(FetchDescriptor<UserFit>()).isEmpty)
        #expect(await remote.manualUpsertCount() == 0)
    }

    @Test func manualRegistrationCancellationDuringReadbackDoesNotPublish() async throws {
        let container = try inMemoryContainer()
        let context = ModelContext(container)
        let gate = JourneyAsyncGate()
        let remote = ClosetSyncRemoteStub(items: [], listGates: [1: gate], persistsManualUpserts: true)
        let coordinator = FitMatchClosetSyncCoordinator(remote: remote)
        let userID = UUID()
        coordinator.prepareForAuthenticatedUser(userID)
        let draft = localReferenceItem(id: UUID(), isReference: false)
        let task = Task { @MainActor in
            _ = try await coordinator.registerManualServerFirst(draft, userID: userID, modelContext: context)
        }
        await gate.waitForArrival(atLeast: 1)
        #expect(try context.fetch(FetchDescriptor<UserFit>()).isEmpty)
        task.cancel()
        await gate.open()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(try context.fetch(FetchDescriptor<UserFit>()).isEmpty)
    }

    @Test(arguments: [false, true])
    func manualRegistrationDefiniteRejectionAllowsCorrectedInput(localPayloadError: Bool) async throws {
        let container = try inMemoryContainer()
        let context = ModelContext(container)
        let remote = ClosetSyncRemoteStub(items: [], persistsManualUpserts: true, manualRejectionCount: 1, localPayloadError: localPayloadError)
        let coordinator = FitMatchClosetSyncCoordinator(remote: remote)
        let userID = UUID()
        coordinator.prepareForAuthenticatedUser(userID)
        let draft = localReferenceItem(id: UUID(), isReference: false)
        do {
            _ = try await coordinator.registerManualServerFirst(draft, userID: userID, modelContext: context)
            Issue.record("Rejected input must remain editable and unsaved")
        } catch FitMatchClosetSyncCoordinator.ManualRegistrationFailure.rejected {}
        #expect(try context.fetch(FetchDescriptor<UserFit>()).isEmpty)
        draft.productName = "Corrected shirt"
        let saved = try await coordinator.registerManualServerFirst(draft, userID: userID, modelContext: context)
        #expect(saved.productName == "Corrected shirt")
        #expect(await remote.manualUpsertCount() == 2)
    }

    @Test func manualRegistrationPreflightFailureKeepsInputEditable() async throws {
        let container = try inMemoryContainer()
        let context = ModelContext(container)
        let remote = ClosetSyncRemoteStub(items: [])
        let coordinator = FitMatchClosetSyncCoordinator(remote: remote)
        let userID = UUID()
        coordinator.prepareForAuthenticatedUser(userID)
        let draft = localReferenceItem(id: UUID(), isReference: false)
        draft.sourceType = .marketplace
        draft.markClassificationAuthority(.localHint)
        await #expect(throws: FitMatchClosetSyncCoordinator.ManualRegistrationFailure.self) {
            try await coordinator.registerManualServerFirst(draft, userID: userID, modelContext: context)
        }
        #expect(await remote.manualUpsertCount() == 0)
        #expect(try context.fetch(FetchDescriptor<UserFit>()).isEmpty)
    }

    @Test func remoteOnlyAutomaticItemRestoresIdentityButWaitsForActiveV4Authority() async throws {
        let clientItemID = UUID()
        let productID = UUID()
        let productSizeID = UUID()
        let record = FitMatchClosetItemRecord(
            closetItemID: UUID(),
            clientItemID: clientItemID,
            productID: productID,
            externalProductID: "E492123",
            productAudience: "MEN",
            sourceCategoryCodes: ["95354", "95362", "95381"],
            variantID: UUID(),
            productSizeID: productSizeID,
            brand: "유니클로",
            productName: "데님릴렉스셔츠재킷",
            sizeName: "L",
            genderCode: "men",
            source: "uniqlo",
            sourceCategoryPath: "상의 > 셔츠 > 긴팔",
            productURL: "https://www.uniqlo.com/kr/ko/products/E492123-000/01",
            imageURL: "https://example.com/E492123.jpg",
            measurements: ["chest_width": 59, "body_length": 74],
            measurementRecords: [
                FitMatchClosetMeasurementRecordPayload(
                    value: 31,
                    unit: "cm",
                    measurementCode: "front_rise",
                    displayKind: "rise",
                    methodSource: "zara",
                    methodProfile: "zara_kr_measure_guide",
                    inputSource: "imported_size_chart",
                    standardVersion: nil,
                    mappingVersion: "zara_kr_measure_guide_verified_subset_v3",
                    rawCode: "zone-name-front-rise",
                    rawLabel: "zone-name-front-rise",
                    rawInfo: "raw_zone_id=D",
                    rawValueText: "31.0",
                    evidenceLevel: "official_text",
                    semanticStatus: "mapped"
                ),
                FitMatchClosetMeasurementRecordPayload(
                    value: 7,
                    unit: "cm",
                    measurementCode: "future_metric_v2",
                    displayKind: "unknown",
                    methodSource: "future_retailer",
                    methodProfile: nil,
                    inputSource: "imported_size_chart",
                    standardVersion: nil,
                    mappingVersion: "future_mapping",
                    rawCode: "future_metric_v2",
                    rawLabel: "미래 치수",
                    rawInfo: "retained as raw server fact",
                    rawValueText: "7",
                    evidenceLevel: "official_text",
                    semanticStatus: "unknown_definition"
                )
            ],
            fitMemo: "정핏",
            fitPreferenceCode: "regular",
            satisfaction: 4,
            isReference: true,
            classificationStatus: "confirmed",
            classificationSource: "canonical_product_decision",
            categoryCode: "tops",
            detailCode: "shirt",
            canonicalCategoryCode: "tops",
            canonicalDetailCode: "shirt",
            familyCode: "shirt",
            lengthCode: "long_sleeve",
            bodyLengthCode: nil,
            classificationSnapshot: ["decision_version": "db-app-adjudicated-2026-08-16-v1"],
            clientSnapshot: ["local_model": "UserFit"],
            clientCreatedAt: "2026-08-18T12:00:00Z",
            clientUpdatedAt: "2026-08-18T12:30:00Z",
            syncRevision: 3,
            createdAt: "2026-08-18T12:00:00Z",
            updatedAt: "2026-08-18T12:30:00Z"
        )
        let remote = ClosetSyncRemoteStub(items: [record])
        let defaultsName = "FitMatchClosetSyncCoordinatorTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: defaultsName))
        defer { defaults.removePersistentDomain(forName: defaultsName) }
        let container = try inMemoryContainer()
        let context = ModelContext(container)
        let coordinator = FitMatchClosetSyncCoordinator(remote: remote, defaults: defaults)

        await coordinator.synchronize(userID: UUID(), modelContext: context)

        #expect(coordinator.state == .synced)
        let items = try context.fetch(FetchDescriptor<UserFit>())
        let item = try #require(items.first)
        #expect(items.count == 1)
        #expect(item.id == clientItemID)
        #expect(item.productName == "데님릴렉스셔츠재킷")
        #expect(item.resolvedCategoryCode == "tops")
        #expect(item.resolvedDetailCategoryCode == "shirt")
        #expect(item.garmentTypeRawValue == "shirt")
        #expect(item.chest == 59)
        #expect(item.totalLength == 74)
        #expect(item.rise == 31)
        // The vNext canonical ID is intentionally retained.  The local
        // `MeasurementCode` is only a projection, so hydration must not
        // rewrite the server fact into its old parser-specific raw ID.
        let frontRise = try #require(item.measurementRecords.first {
            $0.measurementCodeRawValue == "front_rise"
        })
        #expect(frontRise.measurementCode == .riseCrotchToWaistFront)
        #expect(frontRise.value == 31)
        let futureMetric = try #require(item.measurementRecords.first {
            $0.measurementCodeRawValue == "future_metric_v2"
        })
        #expect(futureMetric.measurementCode == .unknown)
        #expect(futureMetric.value == 7)
        #expect(futureMetric.rawCode == "future_metric_v2")
        #expect(item.sourceProduct?.id == productID)
        #expect(item.imageURLStringSnapshot == record.imageURL)
        let sharedProduct = try #require(item.sourceProduct)
        sharedProduct.imageURLString = "https://example.com/other-color.jpg"
        #expect(item.imageURLStringForDisplay == record.imageURL)
        #expect(coordinator.payload(for: item).imageURL == record.imageURL)
        #expect(item.sourceProduct?.productCode == "E492123")
        #expect(item.sourceProduct?.categoryDepth3Code == "95381")
        #expect(item.sourceProductSize?.id == productSizeID)
        #expect(item.classificationAuthorityProvenance == .serverUnavailable)
        #expect(item.canonicalEligibility == false)
        #expect(item.isRepresentative == false)
        #expect(item.sourceProduct?.classificationAuthorityProvenance == .serverUnavailable)
    }

    @Test func remoteOnlyManualOverrideRetainsExplicitUserAuthority() async throws {
        let clientItemID = UUID()
        let record = remoteRecord(
            clientItemID: clientItemID,
            productID: UUID(),
            classificationSource: "manual_override"
        )
        let remote = ClosetSyncRemoteStub(items: [record])
        let container = try inMemoryContainer()
        let context = ModelContext(container)
        let coordinator = FitMatchClosetSyncCoordinator(
            remote: remote,
            defaults: try #require(UserDefaults(suiteName: UUID().uuidString))
        )

        await coordinator.synchronize(userID: UUID(), modelContext: context)

        let item = try #require(
            try context.fetch(FetchDescriptor<UserFit>()).first { $0.id == clientItemID }
        )
        #expect(item.classificationAuthorityProvenance == .userExplicit)
        #expect(item.canonicalEligibility == true)
        #expect(item.isRepresentative == true)
    }

    @Test func unchangedClosetRowDoesNotIssueUpdateButMeaningfulLocalEditDoes() async throws {
        let userID = UUID()
        let record = remoteRecord(
            clientItemID: UUID(),
            productID: UUID(),
            classificationSource: "manual_override"
        )
        let remote = ClosetSyncRemoteStub(items: [record])
        let container = try inMemoryContainer()
        let context = ModelContext(container)
        let coordinator = FitMatchClosetSyncCoordinator(
            remote: remote,
            defaults: try #require(UserDefaults(suiteName: UUID().uuidString))
        )

        await coordinator.synchronize(userID: userID, modelContext: context)
        await coordinator.synchronize(userID: userID, modelContext: context)

        #expect(await remote.updateCallCount() == 0)
        #expect(await remote.runtimeFetchCount() == 0)

        let local = try #require(
            try context.fetch(FetchDescriptor<UserFit>()).first { $0.id == record.clientItemID }
        )
        local.fitMemo = "수정한 착용감"
        try context.save()

        await coordinator.synchronize(userID: userID, modelContext: context)

        #expect(await remote.updateCallCount() == 1)
        #expect(await remote.capturedUpsertRequest()?.item.fitMemo == "수정한 착용감")
    }

    @Test func ownedReferencePreservesAbsentLengthDespiteSharedProductLength() async throws {
        let productID = UUID()
        let record = remoteRecord(
            clientItemID: UUID(),
            productID: productID,
            classificationSource: "manual_override",
            lengthCode: nil
        )
        let container = try inMemoryContainer()
        let context = ModelContext(container)
        let product = Product(id: productID, name: "Shared product", category: .bottom)
        product.garmentTypeRawValue = "pants"
        product.sleeveTypeRawValue = "long"
        context.insert(product)
        let coordinator = FitMatchClosetSyncCoordinator(
            remote: ClosetSyncRemoteStub(items: [record]),
            defaults: try #require(UserDefaults(suiteName: UUID().uuidString))
        )
        await coordinator.synchronize(userID: UUID(), modelContext: context)
        let item = try #require(try context.fetch(FetchDescriptor<UserFit>()).first)
        let snapshot = try #require(item.fitMatchServerReferenceSnapshot())
        #expect(snapshot.lengthCode == record.lengthCode)
        #expect(snapshot.familyCode == record.familyCode)
        #expect(snapshot.measurements == record.measurements)
        #expect(product.sleeveTypeRawValue == "long")
    }

    @Test func remoteOnlyReviewAndNotComparableStatesRemainFailClosed() async throws {
        let reviewID = UUID()
        let notComparableID = UUID()
        let remote = ClosetSyncRemoteStub(
            items: [
                remoteRecord(
                    clientItemID: reviewID,
                    productID: UUID(),
                    classificationSource: "product_metadata",
                    classificationStatus: "review_required"
                ),
                remoteRecord(
                    clientItemID: notComparableID,
                    productID: UUID(),
                    classificationSource: "verified_exclusion",
                    classificationStatus: "not_comparable"
                )
            ]
        )
        let container = try inMemoryContainer()
        let context = ModelContext(container)
        let coordinator = FitMatchClosetSyncCoordinator(
            remote: remote,
            defaults: try #require(UserDefaults(suiteName: UUID().uuidString))
        )

        await coordinator.synchronize(userID: UUID(), modelContext: context)

        let items = try context.fetch(FetchDescriptor<UserFit>())
        let review = try #require(items.first { $0.id == reviewID })
        let notComparable = try #require(items.first { $0.id == notComparableID })
        #expect(review.classificationAuthorityProvenance == .serverReviewRequired)
        #expect(review.canonicalEligibility == false)
        #expect(review.isRepresentative == false)
        #expect(notComparable.classificationAuthorityProvenance == .serverNotComparable)
        #expect(notComparable.canonicalEligibility == false)
        #expect(notComparable.isRepresentative == false)
    }

    @Test func manualClosetFormStampsExplicitUserAuthority() throws {
        let viewModel = AddClosetItemViewModel()
        viewModel.brand = "테스트"
        viewModel.productName = "반팔 티셔츠"
        viewModel.shoulder = "48"
        viewModel.chest = "54"

        let item = try #require(viewModel.makeUserFit())

        #expect(item.classificationAuthorityProvenance == .userExplicit)
        #expect(item.canonicalEligibility == true)
    }

    @Test func manualCompositeSetCannotBecomeComparisonAuthorityOrReference() throws {
        let viewModel = AddClosetItemViewModel(prefersRepresentativeByDefault: true)
        viewModel.brand = "테스트"
        viewModel.productName = "SWEET DREAM LACE PAJAMA SET_PINK"
        viewModel.shoulder = "48"
        viewModel.chest = "54"

        let item = try #require(viewModel.makeUserFit())

        #expect(item.classificationAuthorityProvenance == .localHint)
        #expect(item.canonicalEligibility == false)
        #expect(item.isRepresentative == false)
        #expect(item.fitMatchServerReferenceSnapshot() == nil)
    }

    @Test func existingManualSetIsRejectedBeforeServerEvaluator() throws {
        let viewModel = AddClosetItemViewModel()
        viewModel.brand = "테스트"
        viewModel.productName = "Jenny Soft Drape Blouse&Pants Set-up (Shadow Black)"
        viewModel.shoulder = "48"
        viewModel.chest = "54"
        let item = try #require(viewModel.makeUserFit())

        // Simulate an item saved by a previous build before the set hard gate.
        item.markClassificationAuthority(.userExplicit)

        #expect(item.classificationAuthorityProvenance == .userExplicit)
        #expect(item.fitMatchServerReferenceSnapshot() == nil)
    }

    @Test func localHintNeverCreatesOverrideAndServerConfirmedWins() async throws {
        let productID = UUID()
        let classification = databaseClassification(status: "confirmed")
        let remote = ClosetSyncRemoteStub(
            items: [],
            resolution: resolution(productID: productID, classification: classification),
            runtime: runtime(productID: productID, classification: classification)
        )
        let container = try inMemoryContainer()
        let context = ModelContext(container)
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let coordinator = FitMatchClosetSyncCoordinator(remote: remote, defaults: defaults)
        let userID = UUID()
        _ = try coordinator.prepareLocalCache(for: userID, modelContext: context)
        let item = localRetailerItem(authority: .localHint)
        context.insert(item)
        try context.save()

        await coordinator.synchronize(userID: userID, modelContext: context)

        let request = try #require(await remote.capturedUpsertRequest())
        #expect(request.override == nil)
        #expect(request.productID == productID)
        #expect(request.item.categoryCode == "tops")
        #expect(request.item.detailCode == "short_sleeve")
        #expect(item.classificationAuthorityProvenance == .serverConfirmed)
        #expect(item.resolvedCategoryCode == "tops")
        #expect(item.resolvedDetailCategoryCode == "short_sleeve")
        #expect(item.garmentTypeRawValue == "tshirt")
        #expect(coordinator.state == .synced)
    }

    @Test func shoppingPersonalAuthorityNeverPromotesASourcedClosetRow() async throws {
        let productID = UUID()
        let classification = databaseClassification(
            status: "confirmed",
            authorityStatus: "user_explicit"
        )
        let remote = ClosetSyncRemoteStub(
            items: [],
            resolution: resolution(productID: productID, classification: classification),
            runtime: runtime(productID: productID, classification: classification)
        )
        let container = try inMemoryContainer()
        let context = ModelContext(container)
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let coordinator = FitMatchClosetSyncCoordinator(remote: remote, defaults: defaults)
        let userID = UUID()
        _ = try coordinator.prepareLocalCache(for: userID, modelContext: context)
        let item = localRetailerItem(authority: .localHint)
        context.insert(item)
        try context.save()

        await coordinator.synchronize(userID: userID, modelContext: context)

        let request = try #require(await remote.capturedUpsertRequest())
        #expect(request.productID == productID)
        #expect(request.override == nil)
        #expect(item.classificationAuthorityProvenance == .localHint)
        #expect(item.canonicalEligibility == false)
        #expect(item.isRepresentative == false)
        #expect(coordinator.state == .synced)
    }

    @Test func onlyExplicitUserClassificationCreatesServerOverride() async throws {
        let productID = UUID()
        let classification = databaseClassification(status: "confirmed")
        let remote = ClosetSyncRemoteStub(
            items: [],
            resolution: resolution(productID: productID, classification: classification),
            runtime: runtime(productID: productID, classification: classification)
        )
        let container = try inMemoryContainer()
        let context = ModelContext(container)
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let coordinator = FitMatchClosetSyncCoordinator(remote: remote, defaults: defaults)
        let userID = UUID()
        _ = try coordinator.prepareLocalCache(for: userID, modelContext: context)
        let item = localRetailerItem(authority: .userExplicit)
        context.insert(item)
        try context.save()

        await coordinator.synchronize(userID: userID, modelContext: context)

        let request = try #require(await remote.capturedUpsertRequest())
        let override = try #require(request.override)
        #expect(override.categoryCode == "bottoms")
        #expect(override.detailCode == "long_pants")
        #expect(override.familyCode == "pants")
        #expect(override.reason == "user_confirmed_closet_classification")
        #expect(override.evidence["classification_authority"] == "user_explicit")
        #expect(item.classificationAuthorityProvenance == .userExplicit)
        #expect(coordinator.state == .synced)
    }

    @Test func existingRemoteRowRetainsExactIDsAndUsesAtomicOverrideOnly() async throws {
        let clientItemID = UUID()
        let productID = UUID()
        let remoteVariantID = UUID()
        let remoteSizeID = UUID()
        let record = remoteRecord(
            clientItemID: clientItemID,
            productID: productID,
            classificationSource: "manual_override",
            variantID: remoteVariantID,
            productSizeID: remoteSizeID
        )
        let remote = ClosetSyncRemoteStub(items: [record])
        let container = try inMemoryContainer()
        let context = ModelContext(container)
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let coordinator = FitMatchClosetSyncCoordinator(remote: remote, defaults: defaults)
        let userID = UUID()
        _ = try coordinator.prepareLocalCache(for: userID, modelContext: context)
        let localItem = localRetailerItem(
            id: clientItemID,
            productID: productID,
            authority: .userExplicit
        )
        // This test exercises a local edit of an existing remote row. The
        // fixture's remote snapshot is deliberately dated in 2099, so make
        // the local mutation newer rather than accidentally testing remote
        // hydration precedence.
        localItem.updatedAt = Date(timeIntervalSince1970: 4_102_444_800)
        context.insert(localItem)
        try context.save()

        await coordinator.synchronize(userID: userID, modelContext: context)

        let request = try #require(await remote.capturedUpsertRequest())
        #expect(request.productID == productID)
        #expect(request.productVariantID == remoteVariantID)
        #expect(request.productSizeID == remoteSizeID)
        #expect(request.override != nil)
        #expect(await remote.overrideMutationCount() == 0)
        #expect(await remote.clearOverrideMutationCount() == 0)
    }

    /// A sourced M → L edit is journaled with the exact fresh runtime UUID.
    /// The first server list can still contain old M, and must neither replace
    /// local L nor cause the request to recover a UUID from the "L" label.
    @Test func pendingLinkedSizeEditUsesExactServerSizeAndPreservesLocalChoiceUntilReadBack() async throws {
        let clientItemID = UUID()
        let productID = UUID()
        let variantID = UUID()
        let remoteMSizeID = UUID()
        let exactLSizeID = UUID()
        let displayLSizeID = UUID()
        let record = remoteRecord(
            clientItemID: clientItemID,
            productID: productID,
            classificationSource: "manual_override",
            variantID: variantID,
            productSizeID: remoteMSizeID
        )
        let remote = ClosetSyncRemoteStub(items: [record])
        let container = try inMemoryContainer()
        let context = ModelContext(container)
        let defaultsName = "FitMatchClosetSyncCoordinatorTests.LinkedSizeEdit.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: defaultsName))
        defer { defaults.removePersistentDomain(forName: defaultsName) }
        let coordinator = FitMatchClosetSyncCoordinator(remote: remote, defaults: defaults)
        let userID = UUID()
        _ = try coordinator.prepareLocalCache(for: userID, modelContext: context)

        let item = localRetailerItem(
            id: clientItemID,
            productID: productID,
            authority: .userExplicit
        )
        let selectedL = ProductSize(
            id: displayLSizeID,
            name: "L",
            measurements: GarmentMeasurements(
                shoulder: 0,
                chest: 0,
                totalLength: 102,
                sleeveLength: 0,
                waist: 42,
                hip: 54,
                thigh: 31,
                rise: 29,
                hem: 21
            ),
            product: item.sourceProduct
        )
        item.sourceProductSize = selectedL
        item.sizeName = "L"
        item.measurements = selectedL.measurements
        // Deliberately older than the fixture's remote timestamp: the sync
        // must still send L instead of treating the old manual-override M
        // snapshot as a reason to skip the exact pending edit.
        let editedAt = Date(timeIntervalSince1970: 4_000_000_000)
        item.updatedAt = editedAt
        let intent = FitMatchLinkedSizeEditIntent(
            token: UUID(),
            userID: userID,
            clientItemID: clientItemID,
            selectedDisplaySizeID: displayLSizeID,
            productID: productID,
            variantID: variantID,
            productSizeID: exactLSizeID,
            localUpdatedAt: editedAt
        )
        FitMatchLinkedSizeEditIntentStore.store(intent, defaults: defaults)
        context.insert(item)
        try context.save()

        await coordinator.synchronize(userID: userID, modelContext: context)

        let request = try #require(await remote.capturedUpsertRequest())
        #expect(request.productID == productID)
        #expect(request.productVariantID == variantID)
        #expect(request.productSizeID == exactLSizeID)
        #expect(item.sizeName == "L")
        #expect(item.sourceProductSize?.id == displayLSizeID)
        #expect(coordinator.state == .pendingRetry)
        #expect(
            FitMatchLinkedSizeEditIntentStore.intent(
                userID: userID,
                clientItemID: clientItemID,
                defaults: defaults
            )?.token == intent.token
        )
    }

    /// A size change needs the exact retailer observation that produced the
    /// selected server size. Without it, the server cannot atomically replace
    /// the canonical and source snapshots, so the editor must retain its M
    /// draft and never issue an update.
    @Test func linkedClosetSizeEditRejectsMissingExactObservationBeforeUpdate() async throws {
        let userID = UUID()
        let clientItemID = UUID()
        let productID = UUID()
        let variantID = UUID()
        let serverMSizeID = UUID()
        let serverLSizeID = UUID()
        let displayLSizeID = UUID()
        let remoteM = withReference(
            remoteRecord(
                clientItemID: clientItemID,
                productID: productID,
                classificationSource: "manual_override",
                variantID: variantID,
                productSizeID: serverMSizeID
            ),
            isReference: false
        )
        let remote = ClosetSyncRemoteStub(items: [remoteM])
        let container = try inMemoryContainer()
        let context = ModelContext(container)
        let coordinator = FitMatchClosetSyncCoordinator(
            remote: remote,
            defaults: try #require(UserDefaults(suiteName: UUID().uuidString))
        )
        _ = try coordinator.prepareLocalCache(for: userID, modelContext: context)

        let item = localRetailerItem(
            id: clientItemID,
            productID: productID,
            authority: .userExplicit
        )
        item.isRepresentative = false
        context.insert(item)
        try context.save()

        let preparation = FitMatchLinkedClosetSizeEditPreparation(
            userID: userID,
            clientItemID: clientItemID,
            currentServerIdentity: .init(
                productID: productID,
                productVariantID: variantID,
                productSizeID: serverMSizeID
            ),
            options: [
                .init(
                    displaySizeID: displayLSizeID,
                    productSize: ProductSize(
                        id: displayLSizeID,
                        name: "L",
                        measurements: item.measurements,
                        product: item.sourceProduct
                    ),
                    identity: .init(
                        productID: productID,
                        productVariantID: variantID,
                        productSizeID: serverLSizeID
                    )
                )
            ],
            initialDisplaySizeID: displayLSizeID
        )
        let draft = FitMatchLinkedClosetEditDraft(
            item: item,
            preparation: preparation,
            selectedDisplaySizeID: displayLSizeID,
            category: .bottom,
            detailCategory: .longPants,
            categoryCode: "bottoms",
            detailCode: "long_pants",
            didExplicitlyChangeClassification: false,
            comparisonGroupCode: "C"
        )

        let outcome = await coordinator.saveLinkedClosetEdit(
            draft,
            userID: userID,
            modelContext: context,
            confirmsReferenceReplacement: false
        )

        guard case .failed = outcome else {
            Issue.record("A linked M-to-L edit without its exact observation must be blocked")
            return
        }
        #expect(await remote.updateCallCount() == 0)
        #expect(item.sizeName == "M")
    }

    /// A user-facing linked edit must not make a local M look like L before
    /// the server has acknowledged the exact L tuple and returned its canonical
    /// Closet snapshot.  The display ProductSize UUID is deliberately distinct
    /// from the server's `product_size_id` in this fixture.
    @Test func linkedClosetEditProjectsExactServerReadBackBeforeReportingSuccess() async throws {
        let userID = UUID()
        let clientItemID = UUID()
        let productID = UUID()
        let variantID = UUID()
        let serverMSizeID = UUID()
        let serverLSizeID = UUID()
        let displayLSizeID = UUID()
        let sourceObservationID = UUID()
        let remoteM = withReference(
            remoteRecord(
                clientItemID: clientItemID,
                productID: productID,
                classificationSource: "manual_override",
                variantID: variantID,
                productSizeID: serverMSizeID
            ),
            isReference: false
        )
        let remoteL = withLinkedSize(
            remoteM,
            productSizeID: serverLSizeID,
            sizeName: "L",
            measurements: ["waist_width": 44],
            comparisonGroupCode: "C",
            sourceObservationID: sourceObservationID,
            duplicateSourceMeasurementKeyAcrossParsers: true
        )
        let remote = ClosetSyncRemoteStub(
            items: [remoteM],
            listResponses: [[remoteM], [remoteL]]
        )
        let container = try inMemoryContainer()
        let context = ModelContext(container)
        let coordinator = FitMatchClosetSyncCoordinator(
            remote: remote,
            defaults: try #require(UserDefaults(suiteName: UUID().uuidString))
        )
        _ = try coordinator.prepareLocalCache(for: userID, modelContext: context)

        let item = localRetailerItem(
            id: clientItemID,
            productID: productID,
            authority: .userExplicit
        )
        item.isRepresentative = false
        context.insert(item)
        try context.save()

        let displayL = ProductSize(
            id: displayLSizeID,
            name: "L",
            measurements: GarmentMeasurements(
                shoulder: 0,
                chest: 0,
                totalLength: 999,
                sleeveLength: 0,
                waist: 999
            ),
            product: item.sourceProduct
        )
        let preparation = FitMatchLinkedClosetSizeEditPreparation(
            userID: userID,
            clientItemID: clientItemID,
            currentServerIdentity: .init(
                productID: productID,
                productVariantID: variantID,
                productSizeID: serverMSizeID
            ),
            sourceObservationID: sourceObservationID,
            options: [
                .init(
                    displaySizeID: displayLSizeID,
                    productSize: displayL,
                    identity: .init(
                        productID: productID,
                        productVariantID: variantID,
                        productSizeID: serverLSizeID
                    )
                )
            ],
            initialDisplaySizeID: displayLSizeID
        )
        let draft = FitMatchLinkedClosetEditDraft(
            item: item,
            preparation: preparation,
            selectedDisplaySizeID: displayLSizeID,
            category: .bottom,
            detailCategory: .longPants,
            categoryCode: "bottoms",
            detailCode: "long_pants",
            didExplicitlyChangeClassification: false,
            comparisonGroupCode: "C"
        )

        let outcome = await coordinator.saveLinkedClosetEdit(
            draft,
            userID: userID,
            modelContext: context,
            confirmsReferenceReplacement: false
        )

        guard case .saved = outcome else {
            Issue.record("The exact server L read-back should complete the edit")
            return
        }
        let request = try #require(await remote.capturedUpsertRequest())
        #expect(request.productID == productID)
        #expect(request.productVariantID == variantID)
        #expect(request.productSizeID == serverLSizeID)
        #expect(request.sourceObservationID == sourceObservationID)
        #expect(request.item.measurements.isEmpty)
        #expect(request.item.measurementRecords.isEmpty)
        #expect(item.sizeName == "L")
        #expect(item.waist == 44)
        #expect(item.waist != displayL.measurements.waist)
        #expect(item.sourceProductSize?.id == serverLSizeID)
        #expect(remoteL.sourceMeasurements?.count == 2)
    }

    /// Reference replacement consent is an editor-owned, read-only preflight:
    /// cancelling at this point must not send an update or a reference RPC.
    @Test func linkedClosetEditDoesNotRestoreRetiredReferenceConfirmation() async throws {
        let userID = UUID()
        let clientItemID = UUID()
        let productID = UUID()
        let variantID = UUID()
        let serverMSizeID = UUID()
        let serverLSizeID = UUID()
        let sourceObservationID = UUID()
        let current = remoteRecord(
            clientItemID: clientItemID,
            productID: productID,
            classificationSource: "manual_override",
            variantID: variantID,
            productSizeID: serverMSizeID
        )
        let otherReference = remoteRecord(
            clientItemID: UUID(),
            productID: UUID(),
            classificationSource: "manual_override"
        )
        let updated = withLinkedSize(current, productSizeID: serverLSizeID,
                                     sizeName: "L", measurements: current.measurements,
                                     comparisonGroupCode: "C",
                                     sourceObservationID: sourceObservationID)
        let remote = ClosetSyncRemoteStub(items: [current, otherReference],
                                         listResponses: [[current, otherReference], [updated, otherReference]])
        let container = try inMemoryContainer()
        let context = ModelContext(container)
        let coordinator = FitMatchClosetSyncCoordinator(
            remote: remote,
            defaults: try #require(UserDefaults(suiteName: UUID().uuidString))
        )
        _ = try coordinator.prepareLocalCache(for: userID, modelContext: context)
        let item = localRetailerItem(
            id: clientItemID,
            productID: productID,
            authority: .userExplicit
        )
        context.insert(item)
        try context.save()

        let displayLSizeID = UUID()
        let option = FitMatchLinkedClosetSizeEditOption(
            displaySizeID: displayLSizeID,
            productSize: ProductSize(
                id: UUID(),
                name: "L",
                measurements: item.measurements,
                product: item.sourceProduct
            ),
            identity: .init(
                productID: productID,
                productVariantID: variantID,
                productSizeID: serverLSizeID
            )
        )
        let preparation = FitMatchLinkedClosetSizeEditPreparation(
            userID: userID,
            clientItemID: clientItemID,
            currentServerIdentity: .init(
                productID: productID,
                productVariantID: variantID,
                productSizeID: serverMSizeID
            ),
            sourceObservationID: sourceObservationID,
            options: [option],
            initialDisplaySizeID: option.displaySizeID
        )
        let draft = FitMatchLinkedClosetEditDraft(
            item: item,
            preparation: preparation,
            selectedDisplaySizeID: option.displaySizeID,
            category: .bottom,
            detailCategory: .longPants,
            categoryCode: "bottoms",
            detailCode: "long_pants",
            didExplicitlyChangeClassification: false,
            comparisonGroupCode: "C"
        )

        let outcome = await coordinator.saveLinkedClosetEdit(
            draft,
            userID: userID,
            modelContext: context,
            confirmsReferenceReplacement: false
        )

        guard case .saved = outcome else {
            Issue.record("Editing must save without the retired reference consent")
            return
        }
        #expect(await remote.capturedUpsertRequest()?.sourceObservationID == sourceObservationID)
        #expect(await remote.referenceMutations().isEmpty)
        #expect(item.sizeName == "L")
    }

    @Test func existingAutomaticRemoteHistoryIsRevalidatedThroughActiveRuntime() async throws {
        let clientItemID = UUID()
        let productID = UUID()
        let classification = databaseClassification(status: "confirmed")
        let record = remoteRecord(
            clientItemID: clientItemID,
            productID: productID,
            classificationSource: "product_metadata",
            updatedAt: "2020-08-18T12:30:00Z"
        )
        let remote = ClosetSyncRemoteStub(
            items: [record],
            resolution: resolution(productID: productID, classification: classification),
            runtime: runtime(productID: productID, classification: classification)
        )
        let container = try inMemoryContainer()
        let context = ModelContext(container)
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let coordinator = FitMatchClosetSyncCoordinator(remote: remote, defaults: defaults)
        let userID = UUID()
        _ = try coordinator.prepareLocalCache(for: userID, modelContext: context)
        let item = localRetailerItem(
            id: clientItemID,
            productID: productID,
            authority: .localHint
        )
        // A real local edit requires authority validation before upload.
        item.fitMemo = "사용자가 변경한 메모"
        context.insert(item)
        try context.save()

        await coordinator.synchronize(userID: userID, modelContext: context)

        #expect(await remote.runtimeFetchCount() == 1)
        let request = try #require(await remote.capturedUpsertRequest())
        #expect(request.productID == productID)
        #expect(request.item.categoryCode == "tops")
        #expect(request.item.detailCode == "short_sleeve")
        #expect(request.override == nil)
        #expect(coordinator.state == .synced)
    }

    @Test func unchangedRemoteLinkedSnapshotHydratesWithoutRuntimeOrMutation() async throws {
        let clientItemID = UUID()
        let productID = UUID()
        let classification = databaseClassification(status: "confirmed")
        let record = remoteRecord(
            clientItemID: clientItemID,
            productID: productID,
            classificationSource: "product_metadata"
        )
        let remote = ClosetSyncRemoteStub(
            items: [record],
            resolution: resolution(productID: productID, classification: classification),
            runtime: runtime(productID: productID, classification: classification)
        )
        let container = try inMemoryContainer()
        let context = ModelContext(container)
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let coordinator = FitMatchClosetSyncCoordinator(remote: remote, defaults: defaults)
        let userID = UUID()
        _ = try coordinator.prepareLocalCache(for: userID, modelContext: context)
        let item = localRetailerItem(
            id: clientItemID,
            productID: productID,
            authority: .localHint
        )
        context.insert(item)
        try context.save()

        await coordinator.synchronize(userID: userID, modelContext: context)

        #expect(await remote.runtimeFetchCount() == 0)
        #expect(await remote.capturedUpsertRequest() == nil)
        #expect(await remote.listCallCount() == 1)
        #expect(item.productName == "기존 원격 분류")
        #expect(item.sizeName == "M")
        #expect(item.classificationAuthorityProvenance == .serverConfirmed)
        #expect(coordinator.state == .synced)
    }

    @Test func serverNotComparableClearsReferenceAndNeverUpsertsLocalClassification() async throws {
        let productID = UUID()
        let classification = databaseClassification(status: "not_comparable")
        let remote = ClosetSyncRemoteStub(
            items: [],
            resolution: resolution(productID: productID, classification: classification),
            runtime: runtime(
                productID: productID,
                classification: classification,
                runtimeState: "not_comparable"
            )
        )
        let container = try inMemoryContainer()
        let context = ModelContext(container)
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let coordinator = FitMatchClosetSyncCoordinator(remote: remote, defaults: defaults)
        let userID = UUID()
        _ = try coordinator.prepareLocalCache(for: userID, modelContext: context)
        let item = localRetailerItem(authority: .localHint)
        context.insert(item)
        try context.save()

        await coordinator.synchronize(userID: userID, modelContext: context)

        #expect(await remote.capturedUpsertRequest() == nil)
        #expect(item.classificationAuthorityProvenance == .serverNotComparable)
        #expect(item.canonicalEligibility == false)
        #expect(item.isRepresentative == false)
        #expect(coordinator.state == .pendingRetry)
    }

    @Test func serverReviewRequiredClearsReferenceAndNeverUpsertsLocalHint() async throws {
        let productID = UUID()
        let classification = databaseClassification(status: "review_required")
        let remote = ClosetSyncRemoteStub(
            items: [],
            resolution: resolution(productID: productID, classification: classification),
            runtime: runtime(
                productID: productID,
                classification: classification,
                runtimeState: "classification_required"
            )
        )
        let container = try inMemoryContainer()
        let context = ModelContext(container)
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let coordinator = FitMatchClosetSyncCoordinator(remote: remote, defaults: defaults)
        let userID = UUID()
        _ = try coordinator.prepareLocalCache(for: userID, modelContext: context)
        let item = localRetailerItem(authority: .localHint)
        context.insert(item)
        try context.save()

        await coordinator.synchronize(userID: userID, modelContext: context)

        #expect(await remote.capturedUpsertRequest() == nil)
        #expect(item.classificationAuthorityProvenance == .serverReviewRequired)
        #expect(item.canonicalEligibility == false)
        #expect(item.isRepresentative == false)
        #expect(coordinator.state == .pendingRetry)
    }

    @Test func promotionRequiredUsesObservationThenPersistsServerAuthority() async throws {
        let productID = UUID()
        let classification = databaseClassification(status: "confirmed")
        let promotionRequired = runtime(
            productID: productID,
            classification: classification,
            runtimeState: "classification_promotion_required"
        )
        let promotedRuntime = runtime(
            productID: productID,
            classification: classification
        )
        let remote = ClosetSyncRemoteStub(
            items: [],
            resolution: resolution(productID: productID, classification: classification),
            runtimes: [promotionRequired, promotedRuntime],
            observation: observation(productID: productID)
        )
        let container = try inMemoryContainer()
        let context = ModelContext(container)
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let coordinator = FitMatchClosetSyncCoordinator(remote: remote, defaults: defaults)
        let userID = UUID()
        _ = try coordinator.prepareLocalCache(for: userID, modelContext: context)
        let item = localRetailerItem(authority: .localHint)
        context.insert(item)
        try context.save()

        await coordinator.synchronize(userID: userID, modelContext: context)

        #expect(await remote.observationSubmissionCount() == 1)
        #expect(await remote.runtimeFetchCount() == 2)
        #expect(await remote.capturedUpsertRequest()?.productID == productID)
        #expect(item.classificationAuthorityProvenance == .serverConfirmed)
        #expect(coordinator.state == .synced)
    }

    @Test func runtimeFailureIsNotSwallowedAndCannotKeepLocalHintEligible() async throws {
        let productID = UUID()
        let classification = databaseClassification(status: "confirmed")
        let remote = ClosetSyncRemoteStub(
            items: [],
            resolution: resolution(productID: productID, classification: classification),
            runtime: nil,
            failsRuntime: true
        )
        let container = try inMemoryContainer()
        let context = ModelContext(container)
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let coordinator = FitMatchClosetSyncCoordinator(remote: remote, defaults: defaults)
        let userID = UUID()
        _ = try coordinator.prepareLocalCache(for: userID, modelContext: context)
        let item = localRetailerItem(authority: .localHint)
        context.insert(item)
        try context.save()

        await coordinator.synchronize(userID: userID, modelContext: context)

        #expect(await remote.capturedUpsertRequest() == nil)
        #expect(item.classificationAuthorityProvenance == .serverUnavailable)
        #expect(item.canonicalEligibility == false)
        #expect(item.isRepresentative == false)
        #expect(coordinator.state == .pendingRetry)
    }

    @Test func finalStaleAutomaticHydrationCannotUndoFailedV4Resolve() async throws {
        let clientItemID = UUID()
        let productID = UUID()
        let classification = databaseClassification(status: "confirmed")
        let staleAutomatic = remoteRecord(
            clientItemID: clientItemID,
            productID: productID,
            classificationSource: "product_metadata",
            updatedAt: "2020-08-18T12:30:00Z"
        )
        let remote = ClosetSyncRemoteStub(
            items: [staleAutomatic],
            resolution: resolution(productID: productID, classification: classification),
            runtime: nil,
            failsRuntime: true
        )
        let container = try inMemoryContainer()
        let context = ModelContext(container)
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let coordinator = FitMatchClosetSyncCoordinator(remote: remote, defaults: defaults)
        let userID = UUID()
        _ = try coordinator.prepareLocalCache(for: userID, modelContext: context)
        let item = localRetailerItem(
            id: clientItemID,
            productID: productID,
            authority: .localHint
        )
        // A real local edit requires authority validation before upload.
        item.fitMemo = "사용자가 변경한 메모"
        context.insert(item)
        try context.save()

        await coordinator.synchronize(userID: userID, modelContext: context)

        #expect(await remote.runtimeFetchCount() == 1)
        #expect(await remote.capturedUpsertRequest() == nil)
        #expect(item.classificationAuthorityProvenance == .serverUnavailable)
        #expect(item.canonicalEligibility == false)
        #expect(item.isRepresentative == false)
        #expect(coordinator.state == .pendingRetry)
    }

    @Test func sourcedReviewRequiredExplicitClosetEditBecomesUserAuthority() {
        let explicitEdit = FitMatchClosetClassificationEditPolicy.resultingAuthority(
            current: .serverReviewRequired,
            isSourced: true,
            isExplicitSet: false,
            didExplicitlyChangeClassification: true
        )
        let unchanged = FitMatchClosetClassificationEditPolicy.resultingAuthority(
            current: .serverReviewRequired,
            isSourced: true,
            isExplicitSet: false,
            didExplicitlyChangeClassification: false
        )

        #expect(explicitEdit == .userExplicit)
        #expect(explicitEdit.isComparisonAuthority)
        #expect(unchanged == .serverReviewRequired)
        #expect(unchanged.isComparisonAuthority == false)
    }

    @Test func sourcedTerminalServerFailuresRemainFailClosedAfterPickerEdits() {
        for authority in [
            FitMatchClassificationAuthorityProvenance.serverNotComparable,
            .serverUnavailable
        ] {
            let result = FitMatchClosetClassificationEditPolicy.resultingAuthority(
                current: authority,
                isSourced: true,
                isExplicitSet: false,
                didExplicitlyChangeClassification: true
            )

            #expect(result == authority)
            #expect(result.isComparisonAuthority == false)
        }
    }

    @Test func sourcedSetPickerEditRemainsFailClosed() {
        let result = FitMatchClosetClassificationEditPolicy.resultingAuthority(
            current: .serverConfirmed,
            isSourced: true,
            isExplicitSet: true,
            didExplicitlyChangeClassification: true
        )

        #expect(result == .localHint)
        #expect(result.isComparisonAuthority == false)

        let excluded = FitMatchClosetClassificationEditPolicy.resultingAuthority(
            current: .serverNotComparable,
            isSourced: true,
            isExplicitSet: true,
            didExplicitlyChangeClassification: true
        )
        #expect(excluded == .serverNotComparable)
    }

    @Test func manualSetPickerEditRemainsFailClosed() {
        let result = FitMatchClosetClassificationEditPolicy.resultingAuthority(
            current: .userExplicit,
            isSourced: false,
            isExplicitSet: true,
            didExplicitlyChangeClassification: true
        )

        #expect(result == .localHint)
        #expect(result.isComparisonAuthority == false)
    }

    @Test func actualImportedPickerEditBecomesUserExplicitButSizeOnlyEditDoesNot() {
        let explicitEdit = FitMatchClosetClassificationEditPolicy.resultingAuthority(
            current: .serverConfirmed,
            isSourced: true,
            isExplicitSet: false,
            didExplicitlyChangeClassification: true
        )
        let sizeOnlyEdit = FitMatchClosetClassificationEditPolicy.resultingAuthority(
            current: .serverConfirmed,
            isSourced: true,
            isExplicitSet: false,
            didExplicitlyChangeClassification: false
        )

        #expect(explicitEdit == .userExplicit)
        #expect(sizeOnlyEdit == .serverConfirmed)
    }

    @Test func accountDeletionPurgesLocalClosetDataAndResetsSyncState() throws {
        let defaultsName = "FitMatchClosetSyncCoordinatorTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: defaultsName))
        defer { defaults.removePersistentDomain(forName: defaultsName) }
        let container = try inMemoryContainer()
        let context = ModelContext(container)
        let coordinator = FitMatchClosetSyncCoordinator(
            remote: ClosetSyncRemoteStub(items: []),
            defaults: defaults
        )
        context.insert(
            UserFit(
                brandName: "유니클로",
                productName: "테스트 셔츠",
                category: .top,
                sizeName: "M",
                measurements: GarmentMeasurements(
                    shoulder: 45,
                    chest: 55,
                    totalLength: 70,
                    sleeveLength: 60
                ),
                fitMemo: "",
                satisfaction: 3
            )
        )
        try context.save()

        try coordinator.purgeLocalAccountData(modelContext: context)

        #expect(try context.fetch(FetchDescriptor<UserFit>()).isEmpty)
        #expect(coordinator.state == .idle)
        #expect(coordinator.lastErrorMessage == nil)
    }

    @Test func foreignAccountCacheIsPurgedBeforeRemoteSyncCanExposeIt() throws {
        let defaultsName = "FitMatchClosetSyncCoordinatorTests.ForeignCache.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: defaultsName))
        defer { defaults.removePersistentDomain(forName: defaultsName) }

        let container = try inMemoryContainer()
        let context = ModelContext(container)
        let coordinator = FitMatchClosetSyncCoordinator(
            remote: ClosetSyncRemoteStub(items: []),
            defaults: defaults
        )
        let ownerA = UUID()
        let ownerB = UUID()
        let reference = localReferenceItem(id: UUID(), isReference: true)
        let product = Product(name: "A의 이전 비교 상품", category: .top)
        let size = ProductSize(
            name: "M",
            measurements: GarmentMeasurements(shoulder: 48, chest: 52, totalLength: 69, sleeveLength: 22),
            product: product
        )
        product.sizes = [size]
        let history = RecommendationHistory(
            product: product,
            recommendedSize: size,
            userFit: reference,
            totalDifference: 1,
            measurementDifferences: GarmentMeasurements(
                shoulder: 0,
                chest: 1,
                totalLength: 0,
                sleeveLength: 0
            ),
            comparisonMethod: "서버 승인 vNext 비교"
        )
        context.insert(reference)
        context.insert(product)
        context.insert(history)
        try context.save()

        // A legacy cache with no owner marker cannot be claimed by the first
        // currently signed-in account. Its provenance is unknown, so it must
        // be purged before either A or a later B can see it.
        let initial = try coordinator.prepareLocalCache(for: ownerA, modelContext: context)
        #expect(initial == .purgedForeignOwnerCache)
        #expect(try context.fetch(FetchDescriptor<UserFit>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<RecommendationHistory>()).isEmpty)

        // Rows created after A owns this cache are safe for A, but must still
        // be removed before B's root can present.
        let ownedByA = localReferenceItem(id: UUID(), isReference: true)
        context.insert(ownedByA)
        try context.save()
        #expect(
            try coordinator.prepareLocalCache(for: ownerA, modelContext: context)
                == .alreadyOwned
        )
        #expect(try context.fetch(FetchDescriptor<UserFit>()).count == 1)

        // This is deliberately before `synchronize` and therefore before any
        // remote response.  ContentView withholds MainTabView until this exact
        // production boundary completes for the newly signed-in account.
        let switched = try coordinator.prepareLocalCache(for: ownerB, modelContext: context)
        #expect(switched == .purgedForeignOwnerCache)
        #expect(try context.fetch(FetchDescriptor<UserFit>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<RecommendationHistory>()).isEmpty)
    }

    /// CM-015 / EN-007: ownerless legacy data is never promoted into a new
    /// authenticated account's personal state. Favorites and saved parser
    /// classification selections are user-owned too, so they clear alongside
    /// the SwiftData Closet/History rows.
    @Test func ownerlessLegacyCacheFailsClosedAndPurgesAllUserScopedPresentationState() throws {
        let defaultsName = "FitMatchClosetSyncCoordinatorTests.OwnerlessCache.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: defaultsName))
        defer { defaults.removePersistentDomain(forName: defaultsName) }
        let container = try inMemoryContainer()
        let context = ModelContext(container)
        let coordinator = FitMatchClosetSyncCoordinator(
            remote: ClosetSyncRemoteStub(items: []),
            defaults: defaults
        )

        let staleItem = localReferenceItem(id: UUID(), isReference: true)
        staleItem.markClassificationAuthority(.userExplicit, sourceIdentity: "legacy-A")
        context.insert(staleItem)
        try context.save()

        let favorites = FavoriteProductStore(defaults: defaults)
        #expect(favorites.toggle("https://www.uniqlo.com/kr/ko/products/E450259"))
        defaults.set(Data("legacy-personal-choice".utf8), forKey: "FitMatch.sourceCategoryMappings")

        let accountB = UUID()
        #expect(
            try coordinator.prepareLocalCache(for: accountB, modelContext: context)
                == .purgedForeignOwnerCache
        )
        #expect(try context.fetch(FetchDescriptor<UserFit>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<RecommendationHistory>()).isEmpty)
        #expect(favorites.favoriteURLs().isEmpty)
        #expect(defaults.data(forKey: "FitMatch.sourceCategoryMappings") == nil)
    }

    /// CM-015 / EN-007 / CR-019: before B's cache preparation action runs,
    /// the exact production root state must withhold MainTabView even if A's
    /// SwiftData rows still exist. After the same coordinator purges A, only
    /// B's cache can enter the authenticated root.
    @Test func accountSwitchNeverPresentsForeignLocalCacheBeforePreparationCompletes() throws {
        let schema = Schema(FitMatchSchemaV1.models)
        let container = try ModelContainer(
            for: schema,
            configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
        )
        let context = ModelContext(container)
        let defaultsName = "FitMatchClosetSyncCoordinatorTests.RootPresentation.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: defaultsName))
        defer { defaults.removePersistentDomain(forName: defaultsName) }
        let coordinator = FitMatchClosetSyncCoordinator(
            remote: ClosetSyncRemoteStub(items: []),
            defaults: defaults
        )
        let ownerA = UUID()
        let ownerB = UUID()
        #expect(
            try coordinator.prepareLocalCache(for: ownerA, modelContext: context)
                == .claimedEmptyOrUnownedCache
        )
        let cachedA = localReferenceItem(id: UUID(), isReference: true)
        context.insert(cachedA)
        try context.save()
        #expect(
            FitMatchAuthenticatedRootPresentationAction.presentation(
                authState: .signedIn(userID: ownerA),
                localCachePreparedForUserID: ownerA,
                localCachePreparationErrorMessage: nil
            ) == .main
        )

        // B's session transition happens before the cache task executes. The
        // production root state is therefore a holding screen, never main.
        #expect(
            FitMatchAuthenticatedRootPresentationAction.presentation(
                authState: .signedIn(userID: ownerB),
                localCachePreparedForUserID: ownerA,
                localCachePreparationErrorMessage: nil
            ) == .preparingLocalCache
        )
        #expect(try context.fetch(FetchDescriptor<UserFit>()).count == 1)

        #expect(
            try coordinator.prepareLocalCache(for: ownerB, modelContext: context)
                == .purgedForeignOwnerCache
        )
        #expect(try context.fetch(FetchDescriptor<UserFit>()).isEmpty)
        #expect(
            FitMatchAuthenticatedRootPresentationAction.presentation(
                authState: .signedIn(userID: ownerB),
                localCachePreparedForUserID: ownerB,
                localCachePreparationErrorMessage: nil
            ) == .main
        )
        #expect(
            FitMatchAuthenticatedRootPresentationAction.presentation(
                authState: .signedOut,
                localCachePreparedForUserID: nil,
                localCachePreparationErrorMessage: nil
            ) == .signIn
        )
    }

    /// CM-015: an A sync that was already waiting on the old authenticated
    /// session must not reclaim B's cache ownership after the app switches
    /// accounts.  The delayed first list response is A's already-issued
    /// request; every later response is from B's newly active session.
    @Test func overlappingAccountSwitchKeepsNewAccountCacheOwnership() async throws {
        let schema = Schema(FitMatchSchemaV1.models)
        let container = try ModelContainer(
            for: schema,
            configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
        )
        let context = ModelContext(container)
        let defaultsName = "FitMatchClosetSyncCoordinatorTests.OverlappingAccountSwitch.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: defaultsName))
        defer { defaults.removePersistentDomain(forName: defaultsName) }

        let ownerA = UUID()
        let ownerB = UUID()
        let itemA = remoteRecord(
            clientItemID: UUID(),
            productID: UUID(),
            classificationSource: "manual_override"
        )
        let itemB = remoteRecord(
            clientItemID: UUID(),
            productID: UUID(),
            classificationSource: "manual_override"
        )
        let firstListGate = JourneyAsyncGate()
        let remote = ClosetSyncRemoteStub(
            items: [itemA],
            listResponses: [[itemA], [itemB]],
            listGates: [1: firstListGate]
        )
        let coordinator = FitMatchClosetSyncCoordinator(remote: remote, defaults: defaults)

        #expect(
            try coordinator.prepareLocalCache(for: ownerA, modelContext: context)
                == .claimedEmptyOrUnownedCache
        )
        let cachedA = localReferenceItem(id: itemA.clientItemID, isReference: true)
        context.insert(cachedA)
        try context.save()

        let oldSync = Task { @MainActor in
            await coordinator.synchronize(userID: ownerA, modelContext: context)
        }
        await firstListGate.waitForArrival(atLeast: 1)

        // This is the same production cache-preparation action ContentView
        // runs as soon as B becomes the authenticated user.
        coordinator.prepareForAuthenticatedUser(ownerB)
        #expect(
            try coordinator.prepareLocalCache(for: ownerB, modelContext: context)
                == .purgedForeignOwnerCache
        )
        #expect(try context.fetch(FetchDescriptor<UserFit>()).isEmpty)

        // The B task is queued while A is still in flight. It must cause the
        // coordinator's follow-up pass to use B, not replay A.
        await coordinator.synchronize(userID: ownerB, modelContext: context)
        await firstListGate.open()
        await oldSync.value

        let finalItems = try context.fetch(FetchDescriptor<UserFit>())
        #expect(finalItems.map(\.id) == [itemB.clientItemID])
        #expect(
            try coordinator.prepareLocalCache(for: ownerB, modelContext: context)
                == .alreadyOwned
        )
        #expect(try context.fetch(FetchDescriptor<UserFit>()).map(\.id) == [itemB.clientItemID])
    }

    /// RX-015: two same-account triggers for the identical local snapshot
    /// share the active pass. A remote-only later response is not an excuse
    /// for an immediate duplicate list/update pass.
    @Test func overlappingSameAccountSyncSharesUnchangedPass() async throws {
        let container = try inMemoryContainer()
        let context = ModelContext(container)
        let defaultsName = "FitMatchClosetSyncCoordinatorTests.OverlappingSameAccount.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: defaultsName))
        defer { defaults.removePersistentDomain(forName: defaultsName) }
        let userID = UUID()
        let firstListGate = JourneyAsyncGate()
        let remote = ClosetSyncRemoteStub(
            items: [],
            listResponses: [[], [], [], [], [remoteRecord(
                clientItemID: UUID(),
                productID: UUID(),
                classificationSource: "manual_override"
            )]],
            listGates: [1: firstListGate]
        )
        let coordinator = FitMatchClosetSyncCoordinator(remote: remote, defaults: defaults)
        _ = try coordinator.prepareLocalCache(for: userID, modelContext: context)

        let first = Task { @MainActor in
            await coordinator.synchronize(userID: userID, modelContext: context)
        }
        await firstListGate.waitForArrival(atLeast: 1)
        await coordinator.synchronize(userID: userID, modelContext: context)
        await firstListGate.open()
        await first.value

        #expect(coordinator.state == .synced)
        #expect(try context.fetch(FetchDescriptor<UserFit>()).isEmpty)
        #expect(await remote.listCallCount() == 1)
    }

    /// RX-006: an owned cold cache remains the current user's presentation
    /// while the first reconnect attempt fails at the real remote boundary.
    /// A later sync of the same production coordinator refreshes it without
    /// purging it or crossing an account boundary.
    @Test func rx006OfflineOwnedColdCacheThenReconnectRetainsOwnedRowsAndRecovers() async throws {
        let userID = UUID()
        let clientItemID = UUID()
        let record = remoteRecord(
            clientItemID: clientItemID,
            productID: UUID(),
            classificationSource: "manual_override"
        )
        let remote = ClosetSyncRemoteStub(items: [record])
        let defaultsName = "FitMatchClosetSyncCoordinatorTests.RX006.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: defaultsName))
        defer { defaults.removePersistentDomain(forName: defaultsName) }
        let container = try inMemoryContainer()
        let context = ModelContext(container)

        let warmCoordinator = FitMatchClosetSyncCoordinator(remote: remote, defaults: defaults)
        await warmCoordinator.synchronize(userID: userID, modelContext: context)
        #expect(warmCoordinator.state == .synced)
        #expect(try context.fetch(FetchDescriptor<UserFit>()).map(\.id) == [clientItemID])

        // A new coordinator models a cold launch. The persisted owner marker
        // remains the same user, so transient offline failure cannot erase or
        // expose another account's cache.
        let coldCoordinator = FitMatchClosetSyncCoordinator(remote: remote, defaults: defaults)
        await remote.setListFailureCount(1)
        await coldCoordinator.synchronize(userID: userID, modelContext: context)
        #expect(coldCoordinator.state == .pendingRetry)
        #expect(try context.fetch(FetchDescriptor<UserFit>()).map(\.id) == [clientItemID])

        await remote.setListFailureCount(0)
        await coldCoordinator.synchronize(userID: userID, modelContext: context)
        #expect(coldCoordinator.state == .synced)
        #expect(try context.fetch(FetchDescriptor<UserFit>()).map(\.id) == [clientItemID])
    }

    @Test func legacyReferenceFlagsAreHydratedWithoutAnyReferenceMutation() async throws {
        let a = remoteRecord(
            clientItemID: UUID(),
            productID: UUID(),
            classificationSource: "manual_override"
        )
        let b = remoteRecord(
            clientItemID: UUID(),
            productID: UUID(),
            classificationSource: "manual_override"
        )
        let remote = ClosetSyncRemoteStub(
            items: [a, b],
            referenceScopes: [
                a.closetItemID: "tops|tshirt|short_sleeve",
                b.closetItemID: "bottoms|pants|ankle"
            ]
        )
        let container = try inMemoryContainer()
        let context = ModelContext(container)
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let coordinator = FitMatchClosetSyncCoordinator(remote: remote, defaults: defaults)
        let userID = UUID()
        _ = try coordinator.prepareLocalCache(for: userID, modelContext: context)
        let localA = localReferenceItem(id: a.clientItemID, isReference: false)
        let localB = localReferenceItem(id: b.clientItemID, isReference: true)
        context.insert(localA)
        context.insert(localB)
        try context.save()

        await coordinator.synchronize(userID: userID, modelContext: context)

        #expect(await remote.referenceMutations().isEmpty)
        #expect(localA.isRepresentative == true)
        #expect(localB.isRepresentative == true)

        await coordinator.synchronize(userID: userID, modelContext: context)
        #expect(await remote.referenceMutations().isEmpty)
    }

    @Test func legacyReferenceFlagsAreNeverWrittenFromLocalState() async throws {
        let a = withReference(
            remoteRecord(
                clientItemID: UUID(),
                productID: UUID(),
                classificationSource: "manual_override"
            ),
            isReference: false
        )
        let b = remoteRecord(
            clientItemID: UUID(),
            productID: UUID(),
            classificationSource: "manual_override"
        )
        let remote = ClosetSyncRemoteStub(
            items: [a, b],
            referenceScopes: [
                a.closetItemID: "tops|tshirt|short_sleeve",
                b.closetItemID: "bottoms|pants|ankle"
            ]
        )
        let container = try inMemoryContainer()
        let context = ModelContext(container)
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let coordinator = FitMatchClosetSyncCoordinator(remote: remote, defaults: defaults)
        let userID = UUID()
        _ = try coordinator.prepareLocalCache(for: userID, modelContext: context)
        let localA = localReferenceItem(id: a.clientItemID, isReference: true)
        let localB = localReferenceItem(id: b.clientItemID, isReference: true)
        context.insert(localA)
        context.insert(localB)
        try context.save()

        await coordinator.synchronize(userID: userID, modelContext: context)

        #expect(await remote.referenceMutations().isEmpty)
        #expect(localA.isRepresentative == false)
        #expect(localB.isRepresentative == true)
    }

    @Test func legacyReferenceReplacementIsNotRestoredBySynchronization() async throws {
        let old = remoteRecord(
            clientItemID: UUID(),
            productID: UUID(),
            classificationSource: "manual_override"
        )
        let replacement = withReference(
            remoteRecord(
                clientItemID: UUID(),
                productID: UUID(),
                classificationSource: "manual_override"
            ),
            isReference: false
        )
        let scope = "tops|tshirt|short_sleeve"
        let remote = ClosetSyncRemoteStub(
            items: [old, replacement],
            referenceScopes: [
                old.closetItemID: scope,
                replacement.closetItemID: scope
            ]
        )
        let container = try inMemoryContainer()
        let context = ModelContext(container)
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let coordinator = FitMatchClosetSyncCoordinator(remote: remote, defaults: defaults)
        let userID = UUID()
        _ = try coordinator.prepareLocalCache(for: userID, modelContext: context)
        let localOld = localReferenceItem(id: old.clientItemID, isReference: false)
        let localReplacement = localReferenceItem(
            id: replacement.clientItemID,
            isReference: true
        )
        context.insert(localOld)
        context.insert(localReplacement)
        try context.save()

        await coordinator.synchronize(userID: userID, modelContext: context)

        #expect(await remote.referenceMutations().isEmpty)
        #expect(localOld.isRepresentative == true)
        #expect(localReplacement.isRepresentative == false)
    }

    @Test func firstLoginEmptyCacheNeverClearsRemoteReferences() async throws {
        let a = remoteRecord(
            clientItemID: UUID(),
            productID: UUID(),
            classificationSource: "manual_override"
        )
        let b = remoteRecord(
            clientItemID: UUID(),
            productID: UUID(),
            classificationSource: "manual_override"
        )
        let remote = ClosetSyncRemoteStub(items: [a, b])
        let container = try inMemoryContainer()
        let context = ModelContext(container)
        let coordinator = FitMatchClosetSyncCoordinator(
            remote: remote,
            defaults: try #require(UserDefaults(suiteName: UUID().uuidString))
        )

        await coordinator.synchronize(userID: UUID(), modelContext: context)

        #expect(await remote.referenceMutations().isEmpty)
        let hydrated = try context.fetch(FetchDescriptor<UserFit>())
        #expect(Set(hydrated.filter(\.isRepresentative).map(\.id)) == Set([
            a.clientItemID,
            b.clientItemID
        ]))

        await coordinator.synchronize(userID: UUID(), modelContext: context)
        #expect(await remote.referenceMutations().isEmpty)
    }

    @Test func historyOnlyReferenceSnapshotNeverEntersClosetMutationPipeline() async throws {
        let container = try inMemoryContainer()
        let context = ModelContext(container)
        let item = localReferenceItem(id: UUID(), isReference: false)
        item.markAsHistoryOnlyReferenceSnapshot()
        context.insert(item)
        try context.save()
        let remote = ClosetSyncRemoteStub(
            items: [],
            tombstonedClientItemIDs: [item.id]
        )
        let coordinator = FitMatchClosetSyncCoordinator(
            remote: remote,
            defaults: try #require(UserDefaults(suiteName: UUID().uuidString))
        )

        await coordinator.synchronize(userID: UUID(), modelContext: context)
        await coordinator.synchronize(userID: UUID(), modelContext: context)

        #expect(coordinator.state == .synced)
        #expect(await remote.capturedUpsertRequest() == nil)
        #expect(await remote.referenceMutations().isEmpty)
        #expect(item.canonicalSourceIdentity == UserFit.historyReferenceSnapshotSourceIdentity)
        #expect(await remote.hasTombstone(clientItemID: item.id))
    }

    private func inMemoryContainer() throws -> ModelContainer {
        let schema = Schema(FitMatchSchemaV1.models)
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    private func localReferenceItem(id: UUID, isReference: Bool) -> UserFit {
        let item = UserFit(
            id: id,
            sourceType: .manual,
            sourceName: "직접 입력",
            brandName: "테스트",
            gender: .men,
            productName: "기준 옷 \(id.uuidString.prefix(4))",
            category: .top,
            detailCategory: .shortSleeve,
            sizeName: "M",
            measurements: GarmentMeasurements(
                shoulder: 48,
                chest: 50,
                totalLength: 70,
                sleeveLength: 23
            ),
            fitMemo: "",
            satisfaction: 4,
            isRepresentative: isReference,
            updatedAt: Date(timeIntervalSince1970: 4_102_444_800)
        )
        item.garmentTypeRawValue = "tshirt"
        item.sleeveTypeRawValue = "short_sleeve"
        item.markClassificationAuthority(.userExplicit, sourceIdentity: "user_test")
        return item
    }

    private func localRetailerItem(
        id: UUID = UUID(),
        productID: UUID = UUID(),
        authority: FitMatchClassificationAuthorityProvenance
    ) -> UserFit {
        let product = Product(
            id: productID,
            name: "로컬 긴바지",
            category: .bottom,
            productCode: "E500000",
            sourceURLString: "https://www.uniqlo.com/kr/ko/products/E500000-000/01",
            metadata: ProductMetadata(
                sourceCategoryPath: "하의 > 팬츠",
                categoryDepth1Code: "bottoms",
                genderCodes: ["MEN"]
            ),
            sourceType: .officialStore,
            sourceName: "유니클로 공식몰",
            source: .catalog
        )
        product.garmentTypeRawValue = "pants"
        product.sleeveTypeRawValue = "long"
        product.markClassificationAuthority(.localHint)
        let item = UserFit(
            id: id,
            sourceType: .officialStore,
            sourceName: "유니클로 공식몰",
            sourceCategoryPath: "하의 > 팬츠",
            brandName: "유니클로",
            gender: .men,
            productName: product.name,
            category: .bottom,
            detailCategory: .longPants,
            sizeName: "M",
            measurements: GarmentMeasurements(
                shoulder: 0,
                chest: 0,
                totalLength: 100,
                sleeveLength: 0,
                waist: 40,
                hip: 52,
                thigh: 30,
                rise: 28,
                hem: 20
            ),
            fitMemo: "",
            satisfaction: 4,
            isRepresentative: true,
            sourceProduct: product
        )
        item.categoryCode = "bottoms"
        item.detailCategoryCode = "long_pants"
        item.garmentTypeRawValue = "pants"
        item.sleeveTypeRawValue = "long"
        item.markClassificationAuthority(authority)
        return item
    }

    private func remoteRecord(
        clientItemID: UUID,
        productID: UUID,
        classificationSource: String,
        classificationStatus: String = "confirmed",
        variantID: UUID = UUID(),
        productSizeID: UUID = UUID(),
        lengthCode: String? = "long",
        updatedAt: String = "2099-08-18T12:30:00Z"
    ) -> FitMatchClosetItemRecord {
        FitMatchClosetItemRecord(
            closetItemID: UUID(),
            clientItemID: clientItemID,
            productID: productID,
            externalProductID: "E500000",
            productAudience: "MEN",
            sourceCategoryCodes: ["bottoms"],
            variantID: variantID,
            productSizeID: productSizeID,
            brand: "유니클로",
            productName: "기존 원격 분류",
            sizeName: "M",
            genderCode: "male",
            source: "uniqlo",
            sourceCategoryPath: "하의 > 팬츠",
            productURL: "https://www.uniqlo.com/kr/ko/products/E500000-000/01",
            imageURL: nil,
            measurements: ["waist_width": 40],
            measurementRecords: [],
            fitMemo: "",
            fitPreferenceCode: "regular",
            satisfaction: 4,
            isReference: true,
            classificationStatus: classificationStatus,
            classificationSource: classificationSource,
            categoryCode: "bottoms",
            detailCode: "long_pants",
            canonicalCategoryCode: "bottoms",
            canonicalDetailCode: "long_pants",
            familyCode: "pants",
            lengthCode: lengthCode,
            bodyLengthCode: nil,
            classificationSnapshot: ["decision_version": "legacy-v3"],
            clientSnapshot: ["local_model": "UserFit"],
            clientCreatedAt: "2026-08-18T12:00:00Z",
            clientUpdatedAt: updatedAt,
            syncRevision: 3,
            createdAt: "2026-08-18T12:00:00Z",
            updatedAt: updatedAt
        )
    }

    private func manualRemoteRecord(
        clientItemID: UUID, serverID: UUID = UUID(), feedback: FitMatchClosetWearFeedback = .init()
    ) -> FitMatchClosetItemRecord {
        FitMatchClosetItemRecord(
            closetItemID: serverID, clientItemID: clientItemID,
            productID: nil, externalProductID: nil, productAudience: nil,
            sourceCategoryCodes: [], variantID: nil, productSizeID: nil,
            brand: "직접 입력", productName: "기존 직접 등록 옷", sizeName: "M",
            genderCode: "male", source: "manual", sourceCategoryPath: nil,
            productURL: nil, imageURL: nil, measurements: ["chest_width_pit_to_pit": 50],
            measurementRecords: [], fitMemo: "", fitPreferenceCode: "regular",
            satisfaction: 4, isReference: false, classificationStatus: "confirmed",
            classificationSource: "manual_override", categoryCode: "tops",
            detailCode: "short_sleeve", canonicalCategoryCode: "tops",
            canonicalDetailCode: "short_sleeve", familyCode: "tshirt",
            lengthCode: "short_sleeve", bodyLengthCode: nil,
            classificationSnapshot: [:], clientSnapshot: [:], clientCreatedAt: nil,
            clientUpdatedAt: nil, syncRevision: 1,
            createdAt: "2026-09-22T00:00:00Z", updatedAt: "2026-09-22T00:00:00Z",
            wearComfort: feedback.comfort, wearFit: feedback.fit
        )
    }

    private func databaseClassification(
        status: String,
        authorityStatus: String? = nil
    ) -> FitMatchDatabaseClassification {
        FitMatchDatabaseClassification(
            classificationID: UUID(),
            categoryCode: status == "not_comparable" ? nil : "tops",
            detailCode: status == "not_comparable" ? nil : "short_sleeve",
            garmentTypeCode: status == "not_comparable" ? nil : "tshirt",
            familyCode: status == "not_comparable" ? nil : "tshirt",
            lengthCode: status == "not_comparable" ? nil : "short_sleeve",
            bodyLengthCode: nil,
            status: status,
            method: status == "not_comparable" ? "verified_exclusion" : "verified_product_decision",
            authorityStatus: authorityStatus,
            confidence: 1,
            requiresUserConfirmation: status != "confirmed",
            taxonomyPolicyVersion: "db-classifier-2026-08-26-final",
            decisionVersion: "test-decision-v1"
        )
    }

    private func resolution(
        productID: UUID,
        classification: FitMatchDatabaseClassification,
        catalogState: String = "current"
    ) -> FitMatchProductResolutionResponse {
        FitMatchProductResolutionResponse(
            productID: productID,
            intakeRequestID: nil,
            catalogState: catalogState,
            categoryEvidenceMatches: true,
            authorityPersisted: true,
            classification: classification,
            comparisonReady: classification.status == "confirmed"
        )
    }

    private func runtime(
        productID: UUID,
        classification: FitMatchDatabaseClassification,
        runtimeState: String = "ready"
    ) -> FitMatchProductRuntimeResponse {
        FitMatchProductRuntimeResponse(
            runtimeState: runtimeState,
            comparisonReady: runtimeState == "ready",
            product: FitMatchRuntimeProduct(
                productID: productID,
                source: "uniqlo",
                externalProductID: "E500000",
                productName: "서버 반팔 티셔츠",
                canonicalURL: "https://www.uniqlo.com/kr/ko/products/E500000-000/01",
                audience: "MEN",
                sourceCategoryPath: "상의 > 티셔츠",
                sourceCategoryCodes: ["tops"],
                imageURL: nil,
                lifecycleStatus: "active",
                inputFingerprint: "test-fingerprint"
            ),
            classification: classification,
            variants: [
                FitMatchRuntimeVariant(
                    variantID: UUID(),
                    externalVariantID: "09",
                    variantName: "BLACK",
                    colorCode: "09",
                    colorName: "BLACK",
                    sizes: [
                        FitMatchRuntimeSize(
                            productSizeID: UUID(),
                            externalSizeID: "M",
                            sizeLabel: "M",
                            normalizedSizeLabel: "M",
                            displayOrder: 0,
                            stockStatus: "AVAILABLE",
                            measurements: []
                        )
                    ]
                )
            ]
        )
    }

    private func observation(productID: UUID) -> FitMatchProductObservationResponse {
        let observationID = UUID()
        return FitMatchProductObservationResponse(
            observation: .init(
                observationID: observationID,
                status: "accepted",
                rawMeasurementCount: 0
            ),
            processing: .init(
                observationID: observationID,
                status: "promoted",
                productID: productID
            )
        )
    }
}

private struct ReferenceMutation: Equatable, Sendable {
    let closetItemID: UUID
    let isReference: Bool
}

private func withReference(
    _ record: FitMatchClosetItemRecord,
    isReference: Bool
) -> FitMatchClosetItemRecord {
    return FitMatchClosetItemRecord(
        closetItemID: record.closetItemID,
        clientItemID: record.clientItemID,
        productID: record.productID,
        externalProductID: record.externalProductID,
        productAudience: record.productAudience,
        sourceCategoryCodes: record.sourceCategoryCodes,
        variantID: record.variantID,
        productSizeID: record.productSizeID,
        brand: record.brand,
        productName: record.productName,
        sizeName: record.sizeName,
        genderCode: record.genderCode,
        source: record.source,
        sourceCategoryPath: record.sourceCategoryPath,
        productURL: record.productURL,
        imageURL: record.imageURL,
        measurements: record.measurements,
        measurementRecords: record.measurementRecords,
        fitMemo: record.fitMemo,
        fitPreferenceCode: record.fitPreferenceCode,
        satisfaction: record.satisfaction,
        isReference: isReference,
        classificationStatus: record.classificationStatus,
        classificationSource: record.classificationSource,
        categoryCode: record.categoryCode,
        detailCode: record.detailCode,
        canonicalCategoryCode: record.canonicalCategoryCode,
        canonicalDetailCode: record.canonicalDetailCode,
        familyCode: record.familyCode,
        lengthCode: record.lengthCode,
        bodyLengthCode: record.bodyLengthCode,
        classificationSnapshot: record.classificationSnapshot,
        clientSnapshot: record.clientSnapshot,
        clientCreatedAt: record.clientCreatedAt,
        clientUpdatedAt: record.clientUpdatedAt,
        syncRevision: record.syncRevision + 1,
        createdAt: record.createdAt,
        updatedAt: record.updatedAt
    )
}

private func withManualEdit(
    _ record: FitMatchClosetItemRecord,
    request: FitMatchUpsertClosetItemRequest
) -> FitMatchClosetItemRecord {
    let item = request.item
    return FitMatchClosetItemRecord(
        closetItemID: record.closetItemID,
        clientItemID: record.clientItemID,
        productID: nil,
        externalProductID: nil,
        productAudience: nil,
        sourceCategoryCodes: record.sourceCategoryCodes,
        variantID: nil,
        productSizeID: nil,
        brand: item.brand,
        productName: item.productName,
        sizeName: item.sizeName,
        genderCode: item.genderCode,
        source: record.source,
        sourceCategoryPath: record.sourceCategoryPath,
        productURL: record.productURL,
        imageURL: record.imageURL,
        measurements: item.measurements,
        measurementRecords: [],
        fitMemo: item.fitMemo,
        fitPreferenceCode: item.fitPreferenceCode,
        satisfaction: item.satisfaction,
        isReference: record.isReference,
        classificationStatus: "confirmed",
        classificationSource: "manual_override",
        categoryCode: item.categoryCode,
        detailCode: item.detailCode,
        closetDetailCodeSnapshot: request.closetDetailCodeSnapshot,
        canonicalCategoryCode: item.categoryCode,
        canonicalDetailCode: item.detailCode,
        familyCode: item.familyCode,
        lengthCode: item.lengthCode,
        bodyLengthCode: item.bodyLengthCode,
        classificationSnapshot: record.classificationSnapshot,
        clientSnapshot: record.clientSnapshot,
        clientCreatedAt: record.clientCreatedAt,
        clientUpdatedAt: item.clientUpdatedAt,
        syncRevision: record.syncRevision + 1,
        createdAt: record.createdAt,
        updatedAt: record.updatedAt
    )
}

private func withLinkedSize(
    _ record: FitMatchClosetItemRecord,
    productSizeID: UUID,
    sizeName: String,
    measurements: [String: Double],
    comparisonGroupCode: String? = nil,
    sourceObservationID: UUID? = nil,
    duplicateSourceMeasurementKeyAcrossParsers: Bool = false
) -> FitMatchClosetItemRecord {
    let copiedSourceMeasurements: [VNextClosetSourceMeasurementDTO]? = sourceObservationID.map { _ in
        let primary = VNextClosetSourceMeasurementDTO(
            rawMeasurementKey: "selected-size-waist",
            sourceCode: record.source,
            parserCode: "fixture",
            rawCode: "waist-width",
            rawLabel: "허리 너비",
            rawValue: measurements["waist_width"],
            rawValueText: measurements["waist_width"].map { String($0) },
            rawUnitCode: "cm",
            rawRepresentation: "width",
            sourceMeasurementCode: "waist_width",
            resolutionStatus: "MAPPED",
            mappingVersion: "fixture-v1",
            evidence: nil,
            observedAt: "2026-09-24T00:00:00Z"
        )
        guard duplicateSourceMeasurementKeyAcrossParsers else {
            return [primary]
        }
        return [
            primary,
            VNextClosetSourceMeasurementDTO(
                rawMeasurementKey: primary.rawMeasurementKey,
                sourceCode: primary.sourceCode,
                parserCode: "fixture-secondary",
                rawCode: primary.rawCode,
                rawLabel: primary.rawLabel,
                rawValue: primary.rawValue,
                rawValueText: primary.rawValueText,
                rawUnitCode: primary.rawUnitCode,
                rawRepresentation: primary.rawRepresentation,
                sourceMeasurementCode: primary.sourceMeasurementCode,
                resolutionStatus: primary.resolutionStatus,
                mappingVersion: primary.mappingVersion,
                evidence: primary.evidence,
                observedAt: primary.observedAt
            )
        ]
    } ?? record.sourceMeasurements
    return FitMatchClosetItemRecord(
        closetItemID: record.closetItemID,
        clientItemID: record.clientItemID,
        productID: record.productID,
        externalProductID: record.externalProductID,
        productAudience: record.productAudience,
        sourceCategoryCodes: record.sourceCategoryCodes,
        variantID: record.variantID,
        productSizeID: productSizeID,
        brand: record.brand,
        productName: record.productName,
        sizeName: sizeName,
        genderCode: record.genderCode,
        source: record.source,
        sourceCategoryPath: record.sourceCategoryPath,
        productURL: record.productURL,
        imageURL: record.imageURL,
        measurements: measurements,
        measurementRecords: record.measurementRecords,
        sourceMeasurements: copiedSourceMeasurements,
        sourceMeasurementSnapshot: sourceObservationID.map {
            VNextClosetSourceMeasurementSnapshotDTO(
                sourceObservationID: $0,
                productID: record.productID!,
                productVariantID: record.variantID!,
                productSizeID: productSizeID,
                sourceMeasurementCount: copiedSourceMeasurements?.count ?? 0
            )
        } ?? record.sourceMeasurementSnapshot,
        fitMemo: record.fitMemo,
        fitPreferenceCode: record.fitPreferenceCode,
        satisfaction: record.satisfaction,
        isReference: record.isReference,
        classificationStatus: record.classificationStatus,
        classificationSource: record.classificationSource,
        categoryCode: record.categoryCode,
        detailCode: record.detailCode,
        canonicalCategoryCode: record.canonicalCategoryCode,
        canonicalDetailCode: record.canonicalDetailCode,
        familyCode: record.familyCode,
        lengthCode: record.lengthCode,
        bodyLengthCode: record.bodyLengthCode,
        comparisonGroupCode: comparisonGroupCode ?? record.comparisonGroupCode,
        classificationSnapshot: record.classificationSnapshot,
        clientSnapshot: record.clientSnapshot,
        clientCreatedAt: record.clientCreatedAt,
        clientUpdatedAt: record.clientUpdatedAt,
        syncRevision: record.syncRevision + 1,
        createdAt: record.createdAt,
        updatedAt: record.updatedAt
    )
}

private actor ClosetSyncRemoteStub: FitMatchClosetRemoteServicing {
    private var currentItems: [FitMatchClosetItemRecord]
    private let listResponses: [[FitMatchClosetItemRecord]]?
    private let listGates: [Int: JourneyAsyncGate]
    private let deletionReceipts: [Int: FitMatchClosetDeletionReceipt]
    private var listRequestCount = 0
    private var listFailureCount: Int
    let resolutionResponse: FitMatchProductResolutionResponse?
    private var runtimeResponses: [FitMatchProductRuntimeResponse]
    let observationResponse: FitMatchProductObservationResponse?
    let failsRuntime: Bool
    private let referenceScopes: [UUID: String]
    private var upsertRequest: FitMatchUpsertClosetItemRequest?
    private let persistsManualUpserts: Bool
    private let persistsManualUpdates: Bool
    private let allowsDeletion: Bool
    private var manualWriteCount = 0
    private var manualRejectionCount: Int
    private var updateRejectionCount: Int
    private let localPayloadError: Bool
    private var updateRequestCount = 0
    private var submittedObservationCount = 0
    private var fetchedRuntimeCount = 0
    private var referenceMutationLog: [ReferenceMutation] = []
    private var overrideMutationCountValue = 0
    private var clearOverrideMutationCountValue = 0
    private var tombstonedClientItemIDs: Set<UUID>

    init(
        items: [FitMatchClosetItemRecord],
        resolution: FitMatchProductResolutionResponse? = nil,
        runtime: FitMatchProductRuntimeResponse? = nil,
        runtimes: [FitMatchProductRuntimeResponse]? = nil,
        observation: FitMatchProductObservationResponse? = nil,
        failsRuntime: Bool = false,
        referenceScopes: [UUID: String] = [:],
        tombstonedClientItemIDs: Set<UUID> = [],
        listResponses: [[FitMatchClosetItemRecord]]? = nil,
        listGates: [Int: JourneyAsyncGate] = [:],
        deletionReceipts: [Int: FitMatchClosetDeletionReceipt] = [:],
        listFailureCount: Int = 0,
        persistsManualUpserts: Bool = false,
        persistsManualUpdates: Bool = false,
        allowsDeletion: Bool = false,
        manualRejectionCount: Int = 0,
        updateRejectionCount: Int = 0,
        localPayloadError: Bool = false
    ) {
        currentItems = items
        self.persistsManualUpserts = persistsManualUpserts
        self.persistsManualUpdates = persistsManualUpdates
        self.allowsDeletion = allowsDeletion
        self.manualRejectionCount = manualRejectionCount
        self.updateRejectionCount = updateRejectionCount
        self.localPayloadError = localPayloadError
        self.listResponses = listResponses
        self.listGates = listGates
        self.deletionReceipts = deletionReceipts
        self.listFailureCount = listFailureCount
        self.resolutionResponse = resolution
        self.runtimeResponses = runtimes ?? runtime.map { [$0] } ?? []
        self.observationResponse = observation
        self.failsRuntime = failsRuntime
        self.referenceScopes = referenceScopes
        self.tombstonedClientItemIDs = tombstonedClientItemIDs
    }

    func resolve(_ request: FitMatchProductResolutionRequest) async throws
        -> FitMatchProductResolutionResponse {
        guard let resolutionResponse else { throw ClosetSyncRemoteStubError.unsupported }
        return resolutionResponse
    }

    func fetchProductRuntime(_ request: FitMatchProductResolutionRequest) async throws
        -> FitMatchProductRuntimeResponse {
        fetchedRuntimeCount += 1
        if failsRuntime { throw ClosetSyncRemoteStubError.runtimeUnavailable }
        guard !runtimeResponses.isEmpty else { throw ClosetSyncRemoteStubError.unsupported }
        if runtimeResponses.count == 1 { return runtimeResponses[0] }
        return runtimeResponses.removeFirst()
    }

    func submitProductObservation(_ request: FitMatchProductObservationRequest) async throws
        -> FitMatchProductObservationResponse {
        submittedObservationCount += 1
        guard let observationResponse else { throw ClosetSyncRemoteStubError.unsupported }
        return observationResponse
    }

    func findReferenceCandidates(targetProductID: UUID) async throws
        -> FitMatchReferenceCandidatesResponse {
        throw ClosetSyncRemoteStubError.unsupported
    }

    func upsertClosetItem(_ request: FitMatchUpsertClosetItemRequest) async throws
        -> FitMatchUpsertClosetItemResponse {
        upsertRequest = request
        manualWriteCount += 1
        if manualRejectionCount > 0 {
            manualRejectionCount -= 1
            if localPayloadError {
                throw FitMatchClosetPayloadContractError.missingRequiredClassificationAxis(
                    garmentTypeCode: "tshirt", axis: "sleeve_length"
                )
            }
            throw FitMatchClosetRegistrationRPCError.rejected(sqlState: "23514", message: "Invalid input")
        }
        let acceptedID = UUID()
        if persistsManualUpserts {
            let p = request.item
            currentItems = [FitMatchClosetItemRecord(
                closetItemID: acceptedID, clientItemID: request.clientItemID,
                productID: nil, externalProductID: nil, productAudience: nil,
                sourceCategoryCodes: [], variantID: nil, productSizeID: nil,
                brand: p.brand, productName: p.productName, sizeName: p.sizeName,
                genderCode: p.genderCode, source: p.source,
                sourceCategoryPath: p.sourceCategoryPath, productURL: p.productURL,
                imageURL: p.imageURL, measurements: p.measurements,
                measurementRecords: p.measurementRecords, fitMemo: p.fitMemo,
                fitPreferenceCode: p.fitPreferenceCode, satisfaction: p.satisfaction,
                isReference: false, classificationStatus: "confirmed",
                classificationSource: "manual_override", categoryCode: p.categoryCode,
                detailCode: p.detailCode, canonicalCategoryCode: p.categoryCode,
                canonicalDetailCode: p.detailCode, familyCode: p.familyCode,
                lengthCode: p.lengthCode, bodyLengthCode: p.bodyLengthCode,
                classificationSnapshot: [:], clientSnapshot: p.clientSnapshot,
                clientCreatedAt: p.clientCreatedAt, clientUpdatedAt: p.clientUpdatedAt,
                syncRevision: 1, createdAt: p.clientCreatedAt, updatedAt: p.clientUpdatedAt
            )]
        }
        tombstonedClientItemIDs.remove(request.clientItemID)
        return FitMatchUpsertClosetItemResponse(
            closetItemID: acceptedID,
            clientItemID: request.clientItemID,
            syncRevision: 1,
            classificationStatus: "confirmed",
            categoryCode: request.item.categoryCode,
            detailCode: request.item.detailCode,
            familyCode: request.item.familyCode,
            lengthCode: request.item.lengthCode,
            bodyLengthCode: request.item.bodyLengthCode,
            isReference: request.item.isReference
        )
    }

    func updateClosetItem(
        _ request: FitMatchUpsertClosetItemRequest,
        closetItemID: UUID
    ) async throws -> FitMatchUpsertClosetItemResponse {
        upsertRequest = request
        updateRequestCount += 1
        if updateRejectionCount > 0 {
            updateRejectionCount -= 1
            throw FitMatchClosetRegistrationRPCError.rejected(
                sqlState: "23514", message: "Invalid input"
            )
        }
        if persistsManualUpdates {
            currentItems = currentItems.map { item in
                guard item.closetItemID == closetItemID else { return item }
                return withManualEdit(item, request: request)
            }
        }
        return FitMatchUpsertClosetItemResponse(
            closetItemID: closetItemID,
            clientItemID: request.clientItemID,
            syncRevision: 2,
            classificationStatus: "confirmed",
            categoryCode: request.item.categoryCode,
            detailCode: request.item.detailCode,
            familyCode: request.item.familyCode,
            lengthCode: request.item.lengthCode,
            bodyLengthCode: request.item.bodyLengthCode,
            isReference: request.item.isReference
        )
    }

    func setClosetReference(
        closetItemID: UUID,
        isReference: Bool
    ) async throws -> FitMatchSetClosetReferenceResponse {
        referenceMutationLog.append(
            ReferenceMutation(
                closetItemID: closetItemID,
                isReference: isReference
            )
        )
        if isReference, let scope = referenceScopes[closetItemID] {
            currentItems = currentItems.map { item in
                guard referenceScopes[item.closetItemID] == scope else { return item }
                return withReference(item, isReference: item.closetItemID == closetItemID)
            }
        } else {
            currentItems = currentItems.map { item in
                guard item.closetItemID == closetItemID else { return item }
                return withReference(item, isReference: isReference)
            }
        }
        return FitMatchSetClosetReferenceResponse(
            closetItemID: closetItemID,
            isReference: isReference,
            syncRevision: 2
        )
    }

    func setClosetClassificationOverride(
        closetItemID: UUID,
        override: FitMatchClosetClassificationOverride
    ) async throws {
        overrideMutationCountValue += 1
    }

    func clearClosetClassificationOverride(closetItemID: UUID) async throws {
        clearOverrideMutationCountValue += 1
    }

    func manualUpsertCount() -> Int { manualWriteCount }

    func capturedUpsertRequest() -> FitMatchUpsertClosetItemRequest? { upsertRequest }
    func updateCallCount() -> Int { updateRequestCount }
    func observationSubmissionCount() -> Int { submittedObservationCount }
    func runtimeFetchCount() -> Int { fetchedRuntimeCount }
    func referenceMutations() -> [ReferenceMutation] { referenceMutationLog }
    func overrideMutationCount() -> Int { overrideMutationCountValue }
    func clearOverrideMutationCount() -> Int { clearOverrideMutationCountValue }
    func listCallCount() -> Int { listRequestCount }
    func hasTombstone(clientItemID: UUID) -> Bool {
        tombstonedClientItemIDs.contains(clientItemID)
    }

    private(set) var wearPatchLog: [FitMatchClosetWearFeedbackUpdate] = []

    func updateClosetWearFeedback(closetItemID: UUID, update: FitMatchClosetWearFeedbackUpdate) async throws {
        guard currentItems.contains(where: { $0.closetItemID == closetItemID }) else {
            throw ClosetSyncRemoteStubError.unsupported
        }
        wearPatchLog.append(update)
    }

    func listClosetItems() async throws -> FitMatchClosetItemsResponse {
        listRequestCount += 1
        if let gate = listGates[listRequestCount] {
            await gate.wait()
        }
        if listFailureCount > 0 {
            listFailureCount -= 1
            throw ClosetSyncRemoteStubError.listUnavailable
        }
        if let listResponses {
            let responseIndex = min(listRequestCount - 1, listResponses.count - 1)
            currentItems = listResponses[responseIndex]
        }
        return FitMatchClosetItemsResponse(
            state: "ready", items: currentItems, deletionReceipt: deletionReceipts[listRequestCount]
        )
    }

    func setListFailureCount(_ value: Int) {
        listFailureCount = max(0, value)
    }

    func deleteClosetItem(closetItemID: UUID) async throws
        -> FitMatchDeleteClosetItemResponse {
        guard allowsDeletion, currentItems.contains(where: { $0.closetItemID == closetItemID })
        else { throw ClosetSyncRemoteStubError.unsupported }
        currentItems.removeAll { $0.closetItemID == closetItemID }
        return .init(closetItemID: closetItemID, deletedAt: "2026-12-31T00:00:00.000Z")
    }
}

private enum ClosetSyncRemoteStubError: Error {
    case unsupported
    case runtimeUnavailable
    case listUnavailable
}
