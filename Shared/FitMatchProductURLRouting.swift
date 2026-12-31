import Foundation

/// The official user-facing provider boundary shared by the containing app
/// and Share Extension.  Parsers may retain experimental/internal support,
/// but a URL only reaches a normal user entry flow when this contract accepts
/// it.
enum FitMatchProductURLRouting {
    enum Provider: String, CaseIterable, Sendable {
        case musinsa
        case uniqlo
        case zara
        case eightSeconds = "eight_seconds"
        case andar
        case topTen = "topten"
    }

    // The colour suffix belongs to the product key. The shared mall also
    // lists other brands, so the parser verifies the brand on the response.
    nonisolated static func topTenProductID(_ url: URL) -> String? {
        guard url.scheme?.lowercased() == "https", url.port == nil,
              url.user == nil, url.password == nil,
              let host = url.host?.lowercased(),
              host == "topten10.goodwearmall.com" || host == "www.goodwearmall.com",
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.percentEncodedPath.range(
                of: #"\A/(?:m/)?product/M[SB][A-Z][0-9][A-Z]{2}[0-9]{4}[A-Z0-9]{2,3}/detail/?\z"#,
                options: .regularExpression
              ) != nil else { return nil }
        guard let segment = parts.percentEncodedPath.split(separator: "/").dropLast().last else { return nil }
        let key = String(segment)
        let fields = parts.queryItems ?? []
        let keys = fields.filter { $0.name.lowercased() == "godno" }
        guard keys.count <= 1, keys.isEmpty || keys.first?.value == key,
              !fields.contains(where: { $0.name.lowercased() == "itmno" }) else { return nil }
        return key
    }

    nonisolated static func andarProductID(_ url: URL) -> String? {
        andarSelection(url)?.product
    }

    nonisolated static func andarItemCode(_ url: URL) -> String? {
        andarSelection(url)?.item
    }

    /// Only Korean product pages. A malformed or duplicated option must not
    /// turn a link for one item into a link for all colors and lengths.
    private nonisolated static func andarSelection(_ url: URL) -> (product: String, item: String?)? {
        guard url.scheme?.lowercased() == "https", url.port == nil,
              url.user == nil, url.password == nil,
              let host = url.host?.lowercased(),
              ["andar.co.kr", "www.andar.co.kr", "m.andar.co.kr"].contains(host),
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return nil }
        let query = components.queryItems ?? []
        let product = query.filter { $0.name == "product_no" }
        let item = query.filter { $0.name == "item_code" }
        guard product.count <= 1, item.count <= 1 else { return nil }
        if let field = item.first {
            guard let value = field.value, value.range(of: #"\AP[A-Z0-9]{11}\z"#, options: .regularExpression) != nil
            else { return nil }
        }
        let path = components.percentEncodedPath
        let id: String
        if path == "/product/detail.html" {
            guard let number = product.first?.value else { return nil }
            id = number
        } else {
            guard path.range(of: #"\A/product/[^/]+/[1-9][0-9]*(?:/category/[0-9]+(?:/display/[0-9]+)?)?/?\z"#,
                             options: .regularExpression) != nil,
                  let slug = path.split(separator: "/")[1].removingPercentEncoding,
                  !slug.contains("/"), !slug.contains("\\"), slug != ".", slug != ".." else { return nil }
            id = String(path.split(separator: "/")[2])
            guard product.isEmpty || product.first?.value == id else { return nil }
        }
        guard id.range(of: #"\A[1-9][0-9]{0,11}\z"#, options: .regularExpression) != nil else { return nil }
        return (id, item.first?.value)
    }

    // Only 8 seconds' own Korean product pages. Other SSF brands do not
    // share this source identity. Never forward query or tracking metadata.
    nonisolated static func eightSecondsProductID(_ url: URL) -> String? {
        guard url.scheme?.lowercased() == "https", url.user == nil, url.password == nil,
              url.port == nil, let host = url.host?.lowercased(),
              host == "www.ssfshop.com" || host == "m.ssfshop.com",
              let path = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath,
              path.range(of: #"^/8-seconds/GM[0-9]{13}/good/?$"#, options: .regularExpression) != nil
        else { return nil }
        return String(path.split(separator: "/")[1])
    }

    static func provider(
        for url: URL,
        zaraEnabled: Bool = true
    ) -> Provider? {
        guard let host = url.host?.lowercased() else {
            return nil
        }

        if topTenProductID(url) != nil { return .topTen }
        if andarProductID(url) != nil { return .andar }
        if eightSecondsProductID(url) != nil { return .eightSeconds }
        if matches(host: host, domain: "musinsa.com") || host == "musinsa.onelink.me" {
            return .musinsa
        }
        if matches(host: host, domain: "uniqlo.com") {
            return .uniqlo
        }
        if zaraEnabled, matches(host: host, domain: "zara.com") {
            return .zara
        }
        return nil
    }

    static func firstSupportedURL(
        in candidates: [URL],
        zaraEnabled: Bool = true
    ) -> URL? {
        candidates.first { provider(for: $0, zaraEnabled: zaraEnabled) != nil }
    }

    private static func matches(host: String, domain: String) -> Bool {
        host == domain || host.hasSuffix(".\(domain)")
    }
}
