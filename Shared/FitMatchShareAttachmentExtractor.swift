import Foundation
import UniformTypeIdentifiers

/// The narrow system-side boundary for a Share attachment. The extension
/// adapts `NSItemProvider` to this protocol; the user-facing traversal and
/// provider-support policy below are shared production logic.
@MainActor
protocol FitMatchShareAttachmentLoading {
    var hasURLItem: Bool { get }
    var hasPlainTextItem: Bool { get }

    func loadSafariItem() async -> Any?
    func loadURLItem() async -> Any?
    func loadPlainTextItem() async -> Any?
}

extension FitMatchShareAttachmentLoading {
    func loadSafariItem() async -> Any? { nil }
}

/// Shared Share-extension attachment traversal. Both the extension UI and
/// headless tests call this production action, so attachment order, plain-text
/// fallback, and official-provider filtering cannot drift apart. The action
/// deliberately owns no Share Sheet UI and no App Group persistence.
@MainActor
enum FitMatchShareAttachmentExtractionAction {
    static func firstSupportedURL(
        from attachments: [any FitMatchShareAttachmentLoading]
    ) async -> URL? {
        // Safari can put the page selection and the stripped URL on separate
        // providers. Never transplant a selection onto a different SKU.
        var page: URL?
        var standalone: URL?
        for attachment in attachments {
            guard let data = await attachment.loadSafariItem() as? [String: Any],
                  let payload = data[NSExtensionJavaScriptPreprocessingResultsKey] as? [String: Any] else { continue }
            if let source = payload["pageURL"] {
                guard let string = source as? String, let url = URL(string: string),
                      isStandaloneProduct(url), page == nil, payload["productURL"] == nil,
                      standalone == nil || standalone == url else { return nil }
                standalone = url
                continue
            }
            guard let value = payload["productURL"] as? String else { continue }
            guard standalone == nil else { return nil }
            guard let url = URL(string: value), isProductPage(url), url.fragment == nil,
                  let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
                  !items.isEmpty, Set(items.map(\.name)).count == items.count,
                  items.allSatisfy({ item in
                      let pattern = item.name == "colorDisplayCode" ? #"^(?:0?[0-9]{2})$"# : #"^[0-9]{3}$"#
                      return ["colorDisplayCode", "pldDisplayCode", "sizeDisplayCode"].contains(item.name)
                          && item.value?.range(of: pattern, options: .regularExpression) != nil
                  }), page == nil || page == url else { return nil }
            page = url
        }

        for attachment in attachments {
            if attachment.hasURLItem,
               let url = directURL(from: await attachment.loadURLItem()),
               FitMatchProductURLRouting.provider(for: url) != nil {
                return selectedURL(url, page: page)
            }

            if attachment.hasPlainTextItem,
               let text = text(from: await attachment.loadPlainTextItem()),
               let url = FitMatchProductURLRouting.firstSupportedURL(in: urls(in: text)) {
                return selectedURL(url, page: page)
            }
        }
        // The standalone representation never supplies options to another
        // attachment. Explicit supported URLs keep their original priority.
        return page ?? standalone
    }

    private static func isStandaloneProduct(_ url: URL) -> Bool {
        guard url.scheme == "https", url.user == nil, url.password == nil, url.port == nil,
              url.fragment == nil, let host = url.host,
              let provider = FitMatchProductURLRouting.provider(for: url),
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return false }
        let items = components.queryItems ?? []
        let path = components.percentEncodedPath
        switch provider {
        case .uniqlo:
            return isProductPage(url) && items.isEmpty
        case .eightSeconds:
            return items.isEmpty
        case .andar:
            return items.allSatisfy { ["product_no", "item_code"].contains($0.name) }
        case .topTen:
            return items.allSatisfy { $0.name.lowercased() == "godno" }
        case .musinsa:
            return ["musinsa.com", "www.musinsa.com", "m.musinsa.com"].contains(host)
                && path.range(of: #"^/(products|goods)/[0-9]+/?$"#, options: .regularExpression) != nil
                && items.count <= 1 && items.allSatisfy {
                    ["goodsno", "goods_no", "productid", "product_id"].contains($0.name.lowercased())
                        && $0.value?.range(of: #"^[0-9]+$"#, options: .regularExpression) != nil
                }
        case .zara:
            return ["zara.com", "www.zara.com"].contains(host)
                && path.range(of: #"^/kr/ko/[^/]+-p[0-9]+\.html$"#, options: .regularExpression) != nil
                && items.count <= 1 && items.allSatisfy {
                    $0.name == "v1" && $0.value?.range(of: #"^[0-9]{1,12}$"#, options: .regularExpression) != nil
                }
        }
    }

    private static func isProductPage(_ url: URL) -> Bool {
        url.scheme == "https" && url.user == nil && url.password == nil && url.port == nil
            && ["www.uniqlo.com", "store-kr.uniqlo.com"].contains(url.host)
            && url.path.range(of: #"^/kr/ko/products/E[0-9]{6}(-[0-9]{3})?(/[0-9]{2})?/?$"#, options: .regularExpression) != nil
    }

    private static func selectedURL(_ direct: URL, page: URL?) -> URL? {
        guard let page else { return direct }
        guard isProductPage(direct), direct.path == page.path else { return nil }
        return page
    }

    private static func urls(in text: String) -> [URL] {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let detector = try? NSDataDetector(
            types: NSTextCheckingResult.CheckingType.link.rawValue
        ) else {
            return []
        }
        return detector.matches(in: text, range: range).compactMap(\.url)
    }

    private static func text(from item: Any?) -> String? {
        if let text = item as? String { return text }
        if let text = item as? NSString { return text as String }
        if let data = item as? Data { return String(data: data, encoding: .utf8) }
        return nil
    }

    private static func directURL(from item: Any?) -> URL? {
        if let url = item as? URL { return url }
        if let url = item as? NSURL { return url as URL }
        if let text = text(from: item) { return URL(string: text) }
        return nil
    }
}

/// UIKit adapter used only at the actual extension boundary. It lets the
/// shared production action remain testable without imitating the app's
/// provider/URL policy in XCTest.
@MainActor
private struct FitMatchNSItemProviderAttachment: FitMatchShareAttachmentLoading {
    let provider: NSItemProvider

    var hasURLItem: Bool {
        provider.hasItemConformingToTypeIdentifier(UTType.url.identifier)
    }

    var hasPlainTextItem: Bool {
        provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier)
    }

    func loadSafariItem() async -> Any? {
        let type = UTType.propertyList.identifier
        guard provider.hasItemConformingToTypeIdentifier(type) else { return nil }
        return await loadItem(for: type)
    }

    func loadURLItem() async -> Any? {
        await loadItem(for: UTType.url.identifier)
    }

    func loadPlainTextItem() async -> Any? {
        await loadItem(for: UTType.plainText.identifier)
    }

    private func loadItem(for typeIdentifier: String) async -> Any? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: typeIdentifier, options: nil) { item, _ in
                continuation.resume(returning: item)
            }
        }
    }
}

enum FitMatchShareAttachmentExtractor {
    static func loadFirstSupportedURL(
        fromInputItems inputItems: [Any],
        completion: @escaping (URL?) -> Void
    ) {
        let attachments = inputItems.compactMap { $0 as? NSExtensionItem }
            .flatMap { $0.attachments ?? [] }
        loadFirstSupportedURL(from: attachments, completion: completion)
    }

    static func loadFirstSupportedURL(
        from attachments: [NSItemProvider],
        completion: @escaping (URL?) -> Void
    ) {
        let loaders: [any FitMatchShareAttachmentLoading] = attachments.map {
            FitMatchNSItemProviderAttachment(provider: $0)
        }
        Task { @MainActor in
            completion(await FitMatchShareAttachmentExtractionAction.firstSupportedURL(from: loaders))
        }
    }
}
