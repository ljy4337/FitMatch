import Foundation

private struct Sample: Decodable {
    let store: String
    let expected: String
    let payload: [String: String]
}

@MainActor private struct Attachment: FitMatchShareAttachmentLoading {
    var page: [String: String]? = nil
    var url: URL? = nil
    var text: String? = nil
    var hasURLItem: Bool { url != nil }
    var hasPlainTextItem: Bool { text != nil }
    func loadURLItem() async -> Any? { url }
    func loadPlainTextItem() async -> Any? { text }
    func loadSafariItem() async -> Any? {
        page.map { [NSExtensionJavaScriptPreprocessingResultsKey: $0] }
    }
}

@main private struct Verify {
    @MainActor static func main() async throws {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let data = try Data(contentsOf: folder.appendingPathComponent("products.json"))
        let rows = try JSONDecoder().decode([Sample].self, from: data)
        let file = folder.appendingPathComponent("pending.json")
        let store = FitMatchSharedURLHandoffStore(fileURL: file)
        let read = FitMatchShareAttachmentExtractionAction.firstSupportedURL(from:)
        precondition(Set(rows.map(\.store)) == Set(FitMatchProductURLRouting.Provider.allCases.map(\.rawValue)))
        for item in rows {
            let expected = URL(string: item.expected)!
            let page = Attachment(page: item.payload)
            let standalone = await read([page])
            let direct = await read([Attachment(url: expected)])
            let plain = await read([Attachment(text: "공유 " + item.expected)])
            precondition([standalone, direct, plain].allSatisfy { $0 == expected }, item.store)
            precondition(FitMatchProductURLRouting.provider(for: expected)?.rawValue == item.store)
            if item.store == "uniqlo" {
                let stripped = URL(string: String(item.expected.prefix { $0 != "?" }))!
                let other = rows.first { $0.store == item.store && $0.expected != item.expected }!
                let recovered = await read([Attachment(url: stripped), page])
                let mismatch = await read([page, Attachment(url: URL(string: other.expected))])
                precondition(recovered == expected && mismatch == nil)
            }
            let first = store.saveHandoff(expected)!
            let second = store.saveHandoff(expected)!
            precondition(first.token != second.token)
            precondition(!store.cancel(urlString: item.expected, generation: first.token))
            precondition(!store.acknowledge(urlString: item.expected, generation: first.token))
            let reader = FitMatchSharedURLHandoffStore(fileURL: file)
            precondition(reader.pendingHandoff() == second && second.destination == .compare)
            precondition(reader.setDestination(.closetRegistration, for: expected, generation: second.token))
            precondition(!store.acknowledge(generation: second.token, destination: .compare))
            precondition(store.acknowledge(generation: second.token, destination: .closetRegistration))
            precondition(store.pendingHandoffOutcome() == .none)
        }
        for address in ["https://www.uniqlo.com.invalid/products/123", "https://www.cos.com/products/1",
                        "https://m.ssfshop.com/8-seconds/not-a-product/good"] {
            let link = URL(string: address)!
            let result = await read([Attachment(url: link)])
            precondition(result == nil && !store.save(link))
        }
        let sample = URL(string: rows[0].expected)!
        let past = Date(timeIntervalSince1970: 100)
        let old = FitMatchSharedURLHandoffStore(fileURL: file, now: { past })
        precondition(old.save(sample) && store.pendingHandoffOutcome() == .expired)
        try Data("{".utf8).write(to: file)
        precondition(store.pendingHandoffOutcome() == .malformed)
        let blocked = FitMatchSharedURLHandoffStore(fileURL: folder.appendingPathComponent("products.json/child"))
        precondition(!blocked.save(sample))
        print("PASS", rows.count, "pages, direct URLs, text, repeated transfers, cancellation, TTL, invalid storage")
    }
}
