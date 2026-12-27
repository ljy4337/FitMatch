import Foundation
import Testing
@testable import FitMatch

@MainActor
struct FitMatchShareClosetEntryTests {
    @Test func sharedURLCanChooseClosetWithoutChangingItsIdentity() throws {
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("FitMatchShareClosetEntry-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: fileURL) }
        let url = try #require(URL(string: "https://www.uniqlo.com/kr/ko/products/E450259-000/00"))
        let store = FitMatchSharedURLHandoffStore(fileURL: fileURL)

        #expect(store.save(url))
        let initial = try #require(store.pendingHandoff())
        #expect(initial.destination == .compare)
        #expect(store.setDestination(.closetRegistration, for: url, generation: initial.token))

        let chosen = try #require(store.pendingHandoff())
        #expect(chosen.urlString == initial.urlString)
        #expect(chosen.token == initial.token)
        #expect(chosen.destination == .closetRegistration)
        #expect(!store.setDestination(.compare, for: url, generation: UUID().uuidString))
        let otherURL = try #require(URL(string: "https://www.musinsa.com/products/4096130"))
        #expect(!store.setDestination(.compare, for: otherURL, generation: chosen.token))
        #expect(store.pendingHandoff()?.destination == .closetRegistration)
        #expect(store.acknowledge(urlString: chosen.urlString, generation: chosen.token))
        #expect(store.pendingHandoff() == nil)
    }

    @Test func delayedPresentationCannotConsumeANewerShareOrChangedAction() throws {
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("FitMatchSharePresentation-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: fileURL) }
        let url = try #require(URL(string: "https://www.uniqlo.com/kr/ko/products/E486129-000/00?colorDisplayCode=08&sizeDisplayCode=004"))
        let producer = FitMatchSharedURLHandoffStore(fileURL: fileURL)
        let appStore = SharedURLStore(fileURL: fileURL)

        let first = try #require(producer.saveHandoff(url))
        let second = try #require(producer.saveHandoff(url))
        #expect(first.token != second.token)
        #expect(!appStore.acknowledgePresentedHandoff(first))
        #expect(appStore.pendingProductURLHandoff() == second)

        #expect(producer.setDestination(.closetRegistration, for: url, generation: second.token))
        #expect(!appStore.acknowledgePresentedHandoff(second))
        let closet = try #require(appStore.pendingProductURLHandoff())
        #expect(closet.urlString == url.absoluteString)
        #expect(closet.destination == .closetRegistration)
        #expect(appStore.acknowledgePresentedHandoff(closet))
        #expect(appStore.pendingProductURLHandoff() == nil)
    }

    @Test func olderSharePayloadStillOpensComparison() throws {
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("FitMatchShareLegacy-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: fileURL) }
        let now = Date()
        let legacy: [String: Any] = [
            "schemaVersion": 1,
            "urlString": "https://www.musinsa.com/products/4096130",
            "createdAt": now.timeIntervalSince1970 * 1_000,
            "generation": UUID().uuidString
        ]
        try JSONSerialization.data(withJSONObject: legacy).write(to: fileURL)

        let handoff = try #require(FitMatchSharedURLHandoffStore(fileURL: fileURL).pendingHandoff())
        #expect(handoff.destination == .compare)

        var malformed = legacy
        malformed["destination"] = NSNull()
        try JSONSerialization.data(withJSONObject: malformed).write(to: fileURL)
        #expect(FitMatchSharedURLHandoffStore(fileURL: fileURL).pendingHandoffOutcome() == .malformed)
    }

    @Test func appRouteAcceptsOnlyOwnShareDestinations() throws {
        let scheme = FitMatchProductEntryRouting.appScheme
        let compare = try #require(URL(string: "\(scheme)://compare"))
        let closet = try #require(URL(string: "\(scheme)://closet-link"))
        let unknown = try #require(URL(string: "\(scheme)://unknown"))

        #expect(FitMatchProductEntryRouting.action(for: compare) == .openPendingProductCompare)
        #expect(FitMatchProductEntryRouting.action(for: closet) == .openPendingClosetRegistration)
        #expect(FitMatchProductEntryRouting.action(for: unknown) == .ignore)
    }

    @Test func shareExtractorUsesAllExtensionItemsInOrder() async throws {
        let unsupportedURL = try #require(URL(string: "https://www.cos.com/ko-kr/product.1229297007.html"))
        let exactURL = try #require(URL(string: "https://www.uniqlo.com/kr/ko/products/E450259-000/00?colorDisplayCode=08"))
        let laterURL = try #require(URL(string: "https://www.musinsa.com/products/4096130"))
        let firstItem = NSExtensionItem()
        firstItem.attachments = [NSItemProvider(item: unsupportedURL as NSURL, typeIdentifier: "public.url")]
        let secondItem = NSExtensionItem()
        secondItem.attachments = [NSItemProvider(item: exactURL as NSURL, typeIdentifier: "public.url")]
        let thirdItem = NSExtensionItem()
        thirdItem.attachments = [NSItemProvider(item: laterURL as NSURL, typeIdentifier: "public.url")]

        let selected: URL? = await withCheckedContinuation { continuation in
            FitMatchShareAttachmentExtractor.loadFirstSupportedURL(
                fromInputItems: [firstItem, secondItem, thirdItem]
            ) { url in
                continuation.resume(returning: url)
            }
        }
        #expect(selected == exactURL)
    }

    @Test func shareSelectionPublishesOnlyOnActionAndRetryPreservesGeneration() throws {
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("FitMatchShareSelection-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: fileURL) }
        let url = try #require(URL(string: "https://www.uniqlo.com/kr/ko/products/E450259-000/00?colorDisplayCode=08"))
        let store = FitMatchSharedURLHandoffStore(fileURL: fileURL)
        var selection = FitMatchShareSelection(url: url)

        #expect(selection.generation == nil)
        #expect(store.pendingHandoff() == nil)
        let didPublishCloset = selection.publish(.closetRegistration, in: store)
        #expect(didPublishCloset)
        let initial = try #require(store.pendingHandoff())
        #expect(initial.urlString == url.absoluteString)
        #expect(initial.destination == .closetRegistration)
        #expect(initial.token == selection.generation)

        let didRetargetCompare = selection.publish(.compare, in: store)
        #expect(didRetargetCompare)
        let retried = try #require(store.pendingHandoff())
        #expect(retried.destination == .compare)
        #expect(retried.token == initial.token)
        selection.cancel(in: store)
        #expect(store.pendingHandoff() == nil)

        var openedSelection = FitMatchShareSelection(url: url)
        let didPublishCompare = openedSelection.publish(.compare, in: store)
        #expect(didPublishCompare)
        let replacement = try #require(store.saveHandoff(url, destination: .closetRegistration))
        let didRetargetReplacement = openedSelection.publish(.compare, in: store)
        #expect(!didRetargetReplacement)
        openedSelection.cancel(in: store)
        #expect(store.pendingHandoff() == replacement)
    }
}
