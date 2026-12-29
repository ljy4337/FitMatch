import Foundation
import CoreFoundation
import WebKit

enum ZARAIntegrationAvailability {
    /// ZARA URL import is part of the supported product-link flow. Runtime
    /// parsing still fails closed when identity, variant, category, or verified
    /// garment measurements cannot be established.
    static let isEnabled = true
}

struct ZARAProductIdentity: Equatable, Sendable {
    enum ResolutionSource: String, Equatable, Sendable {
        case urlVariantVerifiedByEmbeddedAnalytics = "url_variant_verified_by_embedded_analytics"
        case embeddedAnalyticsSelectedVariant = "embedded_analytics_selected_variant"
    }

    let styleNumber: String
    /// Color/catalog-entry identity published as URL `v1` and analytics
    /// `catentryId`. This is the identifier accepted by size-measure-guide.
    let catentryID: String
    let internalProductID: String
    let productReference: String
    let resolutionSource: ResolutionSource
    var colorCode: String? = nil
}

/// ZARA KR publishes actual garment measurements in `measureGuideInfo`.
/// `sizeGuideInfo` contains body-size guidance and is intentionally never
/// converted into FitMatch comparison measurements.
struct ZARAParser: ProductURLParsing, ZARACategoryResumableParsing {
    private let pageLoader: ZARAProductPageLoading
    private let fallbackPageLoader: ZARAProductPageLoading?
    private let sizeGuideLoader: ZARASizeGuideLoading
    private let productDetailsLoader: (any ZARAProductDetailsLoading)?

    init() {
        pageLoader = ZARAProductPageLoader()
        fallbackPageLoader = ZARAWebViewProductPageLoader()
        sizeGuideLoader = ZARASizeGuideLoader()
        productDetailsLoader = ZARAProductDetailsLoader()
    }

    init(
        pageLoader: ZARAProductPageLoading,
        sizeGuideLoader: ZARASizeGuideLoading,
        fallbackPageLoader: ZARAProductPageLoading? = nil,
        productDetailsLoader: (any ZARAProductDetailsLoading)? = nil
    ) {
        self.pageLoader = pageLoader
        self.fallbackPageLoader = fallbackPageLoader
        self.sizeGuideLoader = sizeGuideLoader
        self.productDetailsLoader = productDetailsLoader
    }

    func canParse(_ url: URL) -> Bool {
        ProductURLSupport.isZARAURL(url)
    }

    func parse(from url: URL) async throws -> ParsedProductInfo {
        try await parse(from: url, onProgress: { _ in })
    }

    func parse(
        from url: URL,
        onProgress: @escaping (ProductAnalysisPhase) -> Void
    ) async throws -> ParsedProductInfo {
        try await parseResolved(
            from: url,
            confirmedCategory: nil,
            confirmedDetailCategory: nil,
            onProgress: onProgress
        )
    }

    func parse(
        from url: URL,
        confirmedCategory: ClothingCategory,
        confirmedDetailCategory: ClosetDetailCategory,
        onProgress: @escaping (ProductAnalysisPhase) -> Void
    ) async throws -> ParsedProductInfo {
        guard confirmedCategory != .other,
              confirmedDetailCategory != .other,
              ParsedClosetClassification.resolve(
                category: confirmedCategory,
                detailCategory: confirmedDetailCategory,
                sourceDepths: [],
                sourcePath: nil,
                productName: ""
              )?.isValid == true else {
            throw ProductURLParserError.automaticParsingUnavailable
        }
        return try await parseResolved(
            from: url,
            confirmedCategory: confirmedCategory,
            confirmedDetailCategory: confirmedDetailCategory,
            onProgress: onProgress
        )
    }

    private func parseResolved(
        from url: URL,
        confirmedCategory: ClothingCategory?,
        confirmedDetailCategory: ClosetDetailCategory?,
        onProgress: @escaping (ProductAnalysisPhase) -> Void
    ) async throws -> ParsedProductInfo {
        guard ZARAProductPageParser.styleNumber(from: url) != nil else {
            throw ProductURLParserError.unsupportedURL
        }

        // A shared ZARA URL often publishes the selected colour/catalog entry
        // as `v1`. Ask the official measurement endpoint with that ID first;
        // do not wait for product-page metadata just to rediscover the same ID.
        // The response is only consumed after page structure independently
        // corroborates the style and selected variant.
        let requestedVariantID = ZARAProductPageParser.variantID(from: url)
        if requestedVariantID != nil {
            onProgress(.loadingSizeChart)
        }
        // `v1` is the selected ZARA catalog-entry ID. Its official garment
        // table and the product page have no data dependency, so fetch them
        // together. The size guide is still discarded unless the verified
        // page independently confirms the same selected catalog entry.
        // A redirect can verify a different selected catalog entry. Keep the
        // speculative URL-v1 read independently cancellable so an obsolete
        // guide cannot hold the exact post-verification guide at this scope.
        let prefetchedSizeGuideTask = Task {
            try await prefetchSizeGuide(productID: requestedVariantID)
        }
        defer { prefetchedSizeGuideTask.cancel() }
        async let verifiedPage: (ZARAProductPage, ZARAProductIdentity) =
            withTaskCancellationHandler {
                try await loadVerifiedProductPage(from: url)
            } onCancel: {
                prefetchedSizeGuideTask.cancel()
            }
        let (page, identity) = try await verifiedPage
        try Task.checkCancellation()

        // The page has now independently verified the selected catalog entry.
        // Start details immediately; a slow selected-v1 guide still cannot
        // decide the identity and is only consumed below through the existing
        // verified-guide path.
        async let detailsCaptureTask = loadProductDetails(
            sourceURL: page.url,
            selectedVariantID: identity.catentryID
        )
        let requestedSizeGuide: FitMatchRetailerAPIResponseCapture?
        if identity.catentryID == requestedVariantID {
            requestedSizeGuide = try await withTaskCancellationHandler {
                try await prefetchedSizeGuideTask.value
            } onCancel: {
                prefetchedSizeGuideTask.cancel()
            }
        } else {
            // This task was requested from the pre-redirect URL and cannot be
            // used for the verified catalog entry. Cancel it before starting
            // the exact guide; no scope exit waits on its ignored result.
            prefetchedSizeGuideTask.cancel()
            requestedSizeGuide = nil
        }
        try Task.checkCancellation()

        var info = ZARAProductPageParser.parse(
            html: page.html,
            sourceURL: page.url,
            identity: identity
        )
        guard !info.productName.isEmpty else {
            throw ProductURLParserError.automaticParsingUnavailable
        }

        // After identity verification the detail and (when v1 was absent or
        // mismatched) size-guide requests are independent. Both retain their
        // existing best-effort recovery behavior.
        async let resolvedSizeGuide = loadVerifiedSizeGuide(
            identity: identity,
            requestedVariantID: requestedVariantID,
            prefetchedSizeGuide: requestedSizeGuide
        )
        let (detailsCapture, sizeGuideCapture) = await (
            detailsCaptureTask,
            resolvedSizeGuide
        )
        try Task.checkCancellation()
        if let detailsCapture, detailsCapture.jsonObject != nil {
            info.retailerAPIEvidence = FitMatchRetailerAPIEvidence(
                contractVersion: FitMatchRetailerAPIEvidence.zaraParentVariantContract,
                sourceCode: "zara",
                sourceProductKey: identity.internalProductID,
                identityScheme: FitMatchRetailerAPIEvidence
                    .zaraParentVariantIdentityScheme,
                selectedVariantKey: identity.catentryID,
                details: detailsCapture,
                measurements: sizeGuideCapture
            )
        }

        if let confirmedCategory, let confirmedDetailCategory {
            info.category = confirmedCategory
            info.detailCategory = confirmedDetailCategory
            info.recoveryAction = nil
            info.parserNotice = "사용자가 선택한 상품 종류로 ZARA 실측표를 다시 확인했어요."
        }
        // Detailed classification is not a prerequisite for retailer facts.
        // Preserve the official garment table; the server owns group eligibility.

        onProgress(.loadingSizeChart)
        do {
            guard let sizeGuideCapture,
                  (200..<300).contains(sizeGuideCapture.httpStatus) else {
                throw ProductURLParserError.automaticParsingUnavailable
            }
            let sizes = try ZARASizeGuideParser.parseActualGarmentMeasurements(
                data: sizeGuideCapture.body,
                category: info.category
            )
            guard !sizes.isEmpty else { throw ProductURLParserError.automaticParsingUnavailable }

            var resolved = info
            resolved.sizes = ZARAProductPageParser.applyingAvailability(
                to: sizes, from: detailsCapture, identity: identity
            )
            // This parser reports garment facts. Server group policy decides
            // whether these measurements can be compared with the selected Closet item.
            resolved.measurementAvailability = .actualMeasurements
            return resolved
        } catch is CancellationError {
            throw CancellationError()
        } catch let partialError as ProductURLParserPartialError {
            throw partialError
        } catch {
            var unresolved = info
            unresolved.measurementAvailability = .unavailable
            unresolved.recoveryAction = .enterMeasurementsManually
            throw ProductURLParserPartialError(
                productInfo: unresolved.withNotice(
                    "상품 정보는 불러왔지만 ZARA 공식 의류 실측표를 확인하지 못했어요. 사이즈를 직접 입력해 주세요."
                )
            )
        }
    }

    private func prefetchSizeGuide(
        productID: String?
    ) async throws -> FitMatchRetailerAPIResponseCapture? {
        guard let productID else { return nil }
#if DEBUG
        let startedAt = Date()
        defer {
            FitMatchDebugLogger.duration(
                stage: "ZARA v1 실측표 HTTP",
                startedAt: startedAt,
                state: "종료"
            )
        }
#endif
        do {
            return try await sizeGuideLoader.loadResponse(productID: productID)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // The verified page remains useful. Never substitute a different
            // colour/catalog-entry ID for this failed selected-variant read.
            return nil
        }
    }

    private func loadProductDetails(
        sourceURL: URL,
        selectedVariantID: String
    ) async -> FitMatchRetailerAPIResponseCapture? {
        guard let productDetailsLoader else { return nil }
#if DEBUG
        let startedAt = Date()
        defer {
            FitMatchDebugLogger.duration(
                stage: "ZARA 상품 상세 HTTP",
                startedAt: startedAt,
                state: "종료"
            )
        }
#endif
        return try? await productDetailsLoader.loadResponse(
            sourceURL: sourceURL,
            selectedVariantID: selectedVariantID
        )
    }

    private func loadVerifiedSizeGuide(
        identity: ZARAProductIdentity,
        requestedVariantID: String?,
        prefetchedSizeGuide: FitMatchRetailerAPIResponseCapture?
    ) async -> FitMatchRetailerAPIResponseCapture? {
        if identity.catentryID == requestedVariantID,
           let prefetchedSizeGuide {
            return prefetchedSizeGuide
        }
#if DEBUG
        let startedAt = Date()
        defer {
            FitMatchDebugLogger.duration(
                stage: "ZARA 선택 색상 실측표 HTTP",
                startedAt: startedAt,
                state: "종료"
            )
        }
#endif
        return try? await sizeGuideLoader.loadResponse(productID: identity.catentryID)
    }

    private func loadVerifiedProductPage(
        from requestedURL: URL
    ) async throws -> (ZARAProductPage, ZARAProductIdentity) {
#if DEBUG
        let startedAt = Date()
        defer {
            FitMatchDebugLogger.duration(
                stage: "ZARA 상품 페이지 HTTP/WebView",
                startedAt: startedAt,
                state: "종료"
            )
        }
#endif
        do {
            let page = try await pageLoader.load(url: requestedURL)
            if let identity = verifiedIdentity(for: page, requestedURL: requestedURL) {
                return (page, identity)
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // Continue to the ordinary WebKit fallback below. The fallback
            // uses an ephemeral browser context and stops if the visible page
            // is an access-denied/challenge response.
        }

        guard let fallbackPageLoader else {
            throw ProductURLParserError.automaticParsingUnavailable
        }
        let fallbackPage = try await fallbackPageLoader.load(url: requestedURL)
        guard let identity = verifiedIdentity(
            for: fallbackPage,
            requestedURL: requestedURL
        ) else {
            throw ProductURLParserError.automaticParsingUnavailable
        }
        return (fallbackPage, identity)
    }

    private func verifiedIdentity(
        for page: ZARAProductPage,
        requestedURL: URL
    ) -> ZARAProductIdentity? {
        guard page.statusCode == 200,
              !ZARAProductPageParser.isBotChallenge(page.html) else {
            return nil
        }
        return ZARAProductPageParser.identity(
            requestedURL: requestedURL,
            resolvedURL: page.url,
            html: page.html
        )
    }
}

protocol ZARAProductPageLoading: Sendable {
    func load(url: URL) async throws -> ZARAProductPage
}

struct ZARAProductPage: Sendable {
    let url: URL
    let statusCode: Int
    let html: String
}

struct ZARAProductPageLoader: ZARAProductPageLoading {
    func load(url: URL) async throws -> ZARAProductPage {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 15
        request.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        request.setValue("ko-KR,ko;q=0.9", forHTTPHeaderField: "Accept-Language")
        request.setValue(ZARARequestHeaders.userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        let httpResponse = response as? HTTPURLResponse
        return ZARAProductPage(
            url: response.url ?? url,
            statusCode: httpResponse?.statusCode ?? -1,
            html: String(data: data, encoding: .utf8) ?? ""
        )
    }
}

/// Browser-compatible fallback for ZARA pages whose public structured product
/// data is created by JavaScript or is not returned to a plain URLSession.
/// It uses an ephemeral WebKit data store, follows only official ZARA hosts,
/// captures structured scripts instead of DOM copy, and never attempts to
/// solve or bypass an access challenge.
struct ZARAWebViewProductPageLoader: ZARAProductPageLoading {
    func load(url: URL) async throws -> ZARAProductPage {
        try await ZARAWebViewPageCaptureOperation.capture(url: url)
    }
}

@MainActor
private final class ZARAWebViewPageCaptureOperation: NSObject, WKNavigationDelegate {
    /// Keep the browser session ephemeral, but reuse it for ZARA imports during
    /// this app process. ZARA's normal interstitial sets short-lived cookies;
    /// discarding them after every product made consecutive legitimate imports
    /// look like unrelated new browsers and repeatedly trigger the challenge.
    private static let sharedEphemeralDataStore = WKWebsiteDataStore.nonPersistent()

    private struct Snapshot: Decodable {
        let url: String
        let title: String
        let bodyExcerpt: String
        let analyticsScript: String
        let analyticsJSON: String
        let jsonLD: [String]
    }

    private var webView: WKWebView?
    private var continuation: CheckedContinuation<ZARAProductPage, Error>?
    private var timeoutTask: Task<Void, Never>?
    private var requestedURL: URL?

    static func capture(url: URL) async throws -> ZARAProductPage {
        let operation = ZARAWebViewPageCaptureOperation()
        return try await operation.start(url: url)
    }

    private func start(url: URL) async throws -> ZARAProductPage {
        guard ProductURLSupport.isZARAURL(url) else {
            throw ProductURLParserError.unsupportedURL
        }
        requestedURL = url
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                let configuration = WKWebViewConfiguration()
                configuration.websiteDataStore = Self.sharedEphemeralDataStore
                configuration.defaultWebpagePreferences.allowsContentJavaScript = true
                let webView = WKWebView(frame: .zero, configuration: configuration)
                webView.navigationDelegate = self
                self.webView = webView
                timeoutTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(45))
                    self?.finish(.failure(ProductURLParserError.automaticParsingUnavailable))
                }
                webView.load(URLRequest(url: url, timeoutInterval: 45))
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.finish(.failure(CancellationError()))
            }
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        scheduleCapture(after: .milliseconds(600))
    }

    func webView(
        _ webView: WKWebView,
        didFail navigation: WKNavigation!,
        withError error: Error
    ) {
        guard !Self.isCancelledNavigation(error) else { return }
        finish(.failure(error))
    }

    func webView(
        _ webView: WKWebView,
        didFailProvisionalNavigation navigation: WKNavigation!,
        withError error: Error
    ) {
        // WKWebView reports the superseded navigation as NSURLErrorCancelled
        // when ZARA replaces a short `/item-p...` URL with its canonical
        // localized product URL. The replacement navigation continues and is
        // not an access failure.
        guard !Self.isCancelledNavigation(error) else { return }
        finish(.failure(error))
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        guard navigationAction.targetFrame?.isMainFrame == true,
              let url = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }
        decisionHandler(ProductURLSupport.isZARAURL(url) ? .allow : .cancel)
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationResponse: WKNavigationResponse,
        decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void
    ) {
        if let response = navigationResponse.response as? HTTPURLResponse,
           [401, 403, 429].contains(response.statusCode) {
            decisionHandler(.cancel)
            finish(.failure(ProductURLParserError.automaticParsingUnavailable))
            return
        }
        decisionHandler(.allow)
    }

    private func scheduleCapture(after delay: Duration) {
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: delay)
            self?.captureStructuredPage()
        }
    }

    private func captureStructuredPage() {
        guard continuation != nil, let webView else { return }
        let script = #"""
        (() => JSON.stringify({
          url: window.location.href,
          title: document.title || '',
          bodyExcerpt: (document.body?.innerText || '').slice(0, 4000),
          analyticsScript: Array.from(document.scripts)
            .map(node => node.textContent || '')
            .find(text => /zara\.analyticsData\s*=\s*\{/.test(text)) || '',
          analyticsJSON: (() => {
            try {
              const analytics = window.zara && window.zara.analyticsData;
              return analytics && typeof analytics === 'object'
                ? JSON.stringify(analytics)
                : '';
            } catch (_) {
              return '';
            }
          })(),
          jsonLD: Array.from(document.querySelectorAll('script[type="application/ld+json"]'))
            .map(node => node.textContent || '')
        }))();
        """#
        webView.evaluateJavaScript(script) { [weak self] value, error in
            Task { @MainActor in
                guard let self, self.continuation != nil else { return }
                guard error == nil,
                      let text = value as? String,
                      let data = text.data(using: .utf8),
                      let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data),
                      let resolvedURL = URL(string: snapshot.url),
                      ProductURLSupport.isZARAURL(resolvedURL) else {
                    self.retryOrFail()
                    return
                }

                let visibleText = "\(snapshot.title) \(snapshot.bodyExcerpt)".lowercased()
                if resolvedURL.absoluteString.lowercased().contains("bm-verify=")
                    || visibleText.contains("access denied") {
                    // Let ZARA's ordinary browser interstitial finish on its
                    // own. We do not click, solve, or bypass it; the same hard
                    // The 45-second operation timeout remains the fail-closed end.
                    self.retryOrFail()
                    return
                }

                var fragments: [String] = []
                if !snapshot.analyticsScript.isEmpty {
                    fragments.append("<script>\(snapshot.analyticsScript)</script>")
                } else if !snapshot.analyticsJSON.isEmpty {
                    let safeAnalytics = snapshot.analyticsJSON.replacingOccurrences(
                        of: "</script",
                        with: "<\\/script"
                    )
                    fragments.append("<script>zara.analyticsData = \(safeAnalytics);</script>")
                }
                for rawJSON in snapshot.jsonLD {
                    let safeJSON = rawJSON.replacingOccurrences(of: "</script", with: "<\\/script")
                    fragments.append("<script type=\"application/ld+json\">\(safeJSON)</script>")
                }
                fragments.append("<title>\(snapshot.title)</title>")
                let page = ZARAProductPage(
                    url: resolvedURL,
                    statusCode: 200,
                    html: fragments.joined()
                )
                if let requestedURL = self.requestedURL,
                   ZARAProductPageParser.identity(
                    requestedURL: requestedURL,
                    resolvedURL: resolvedURL,
                    html: page.html
                   ) != nil {
                    self.finish(.success(page))
                } else {
                    self.retryOrFail()
                }
            }
        }
    }

    private func retryOrFail() {
        // ZARA's JavaScript shell can finish its main-frame navigation several
        // seconds before the official analytics/product payload is installed.
        // Keep observing the same page until the operation's 45-second timeout
        // decides the terminal failure; an arbitrary five-snapshot cutoff made
        // valid product pages fail nondeterministically.
        scheduleCapture(after: .milliseconds(500))
    }

    private func finish(_ result: Result<ZARAProductPage, Error>) {
        guard let continuation else { return }
        self.continuation = nil
        timeoutTask?.cancel()
        timeoutTask = nil
        webView?.stopLoading()
        webView?.navigationDelegate = nil
        webView = nil
        continuation.resume(with: result)
    }

    private static func isCancelledNavigation(_ error: Error) -> Bool {
        let nsError = error as NSError
        return nsError.domain == NSURLErrorDomain
            && nsError.code == NSURLErrorCancelled
    }
}

protocol ZARASizeGuideLoading: Sendable {
    func load(productID: String) async throws -> Data
    func loadResponse(
        productID: String
    ) async throws -> FitMatchRetailerAPIResponseCapture
}

extension ZARASizeGuideLoading {
    func loadResponse(
        productID: String
    ) async throws -> FitMatchRetailerAPIResponseCapture {
        guard let url = ZARASizeGuideLoader.requestURL(productID: productID) else {
            throw ProductURLParserError.automaticParsingUnavailable
        }
        return FitMatchRetailerAPIResponseCapture(
            requestURL: url,
            httpStatus: 200,
            body: try await load(productID: productID)
        )
    }
}

struct ZARASizeGuideLoader: ZARASizeGuideLoading {
    func load(productID: String) async throws -> Data {
        let response = try await loadResponse(productID: productID)
        guard (200...299).contains(response.httpStatus) else {
            throw ProductURLParserError.automaticParsingUnavailable
        }
        return response.body
    }

    func loadResponse(
        productID: String
    ) async throws -> FitMatchRetailerAPIResponseCapture {
        guard let url = Self.requestURL(productID: productID) else {
            throw ProductURLParserError.automaticParsingUnavailable
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("ko-KR,ko;q=0.9", forHTTPHeaderField: "Accept-Language")
        request.setValue(ZARARequestHeaders.userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw ProductURLParserError.automaticParsingUnavailable
        }
        return FitMatchRetailerAPIResponseCapture(
            requestURL: response.url ?? url,
            httpStatus: httpResponse.statusCode,
            body: data
        )
    }

    static func requestURL(productID: String) -> URL? {
        guard productID.range(of: #"^\d+$"#, options: .regularExpression) != nil else {
            return nil
        }
        return URL(string: "https://www.zara.com/itxrest/4/catalog/store/11717/product/\(productID)/size-measure-guide?locale=ko_KR")
    }
}

protocol ZARAProductDetailsLoading: Sendable {
    func loadResponse(
        sourceURL: URL,
        selectedVariantID: String
    ) async throws -> FitMatchRetailerAPIResponseCapture
}

struct ZARAProductDetailsLoader: ZARAProductDetailsLoading {
    static func requestURL(
        sourceURL: URL,
        selectedVariantID: String
    ) -> URL? {
        guard selectedVariantID.range(
            of: #"^\d+$"#,
            options: .regularExpression
        ) != nil,
        ProductURLSupport.isZARAURL(sourceURL),
        var components = URLComponents(
            url: sourceURL,
            resolvingAgainstBaseURL: false
        ) else {
            return nil
        }
        var queryItems = components.queryItems ?? []
        queryItems.removeAll { $0.name == "v1" || $0.name == "ajax" }
        queryItems.append(URLQueryItem(name: "v1", value: selectedVariantID))
        queryItems.append(URLQueryItem(name: "ajax", value: "true"))
        components.queryItems = queryItems
        return components.url
    }

    func loadResponse(
        sourceURL: URL,
        selectedVariantID: String
    ) async throws -> FitMatchRetailerAPIResponseCapture {
        guard let url = Self.requestURL(
            sourceURL: sourceURL,
            selectedVariantID: selectedVariantID
        ) else {
            throw ProductURLParserError.automaticParsingUnavailable
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("ko-KR,ko;q=0.9", forHTTPHeaderField: "Accept-Language")
        request.setValue(ZARARequestHeaders.userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw ProductURLParserError.automaticParsingUnavailable
        }
        return FitMatchRetailerAPIResponseCapture(
            requestURL: response.url ?? url,
            httpStatus: httpResponse.statusCode,
            body: data
        )
    }
}

private enum ZARARequestHeaders {
    // This endpoint returns 403 without a User-Agent. Keep the request
    // identity explicit and test it on a physical iPhone before release.
    static let userAgent = "FitMatch/1.0 (iPhone; iOS 18.0)"
}

enum ZARAProductPageParser {
    static func styleNumber(from url: URL) -> String? {
        firstMatch(in: url.path, pattern: #"-p(\d{8})\.html$"#)
    }

    static func variantID(from url: URL) -> String? {
        let selections = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.filter { $0.name == "v1" } ?? []
        guard selections.count == 1, let value = selections.first?.value,
              value.range(of: #"^\d+$"#, options: .regularExpression) != nil else {
            return nil
        }
        return value
    }

    static func identity(
        requestedURL: URL,
        resolvedURL: URL,
        html: String
    ) -> ZARAProductIdentity? {
        guard let requestedStyle = styleNumber(from: requestedURL) else { return nil }
        let resolvedStyle = styleNumber(from: resolvedURL) ?? requestedStyle
        guard requestedStyle == resolvedStyle,
              let analytics = analyticsObject(in: html),
              let internalProductID = firstMatch(
                in: analytics,
                pattern: #"\"productId\"\s*:\s*(\d+)"#
              ),
              let productReference = firstMatch(
                in: analytics,
                pattern: #"\"productRef\"\s*:\s*\"([^\"]+)\""#
              ),
              let analyticsVariantID = firstMatch(
                in: analytics,
                pattern: #"\"catentryId\"\s*:\s*(\d+)"#
              ) else {
            return nil
        }

        guard let productReferenceStyle = firstMatch(
            in: productReference,
            pattern: #"^(\d{8})(?:-|$)"#
        ), productReferenceStyle == resolvedStyle else {
            return nil
        }

        let requestedVariantID = variantID(from: resolvedURL) ?? variantID(from: requestedURL)
        if let requestedVariantID, requestedVariantID != analyticsVariantID {
            return nil
        }

        // Current ZARA KR product pages publish the same style/colour identity
        // independently in ProductGroup JSON-LD. When that richer structured
        // contract is present, use it as corroboration instead of trusting one
        // analytics object silently. Legacy captures without these fields stay
        // readable, but contradictory structured facts fail closed.
        if let jsonLD = productJSONLD(in: html) {
            if let structuredStyle = string(jsonLD["productGroupID"]),
               structuredStyle != resolvedStyle {
                return nil
            }

            let structuredVariantIDs = variantIDs(in: jsonLD["hasVariant"])
            if !structuredVariantIDs.isEmpty,
               !structuredVariantIDs.contains(analyticsVariantID) {
                return nil
            }
        }

        return ZARAProductIdentity(
            styleNumber: resolvedStyle,
            catentryID: analyticsVariantID,
            internalProductID: internalProductID,
            productReference: productReference,
            resolutionSource: requestedVariantID == nil
                ? .embeddedAnalyticsSelectedVariant
                : .urlVariantVerifiedByEmbeddedAnalytics,
            colorCode: firstMatch(in: analytics, pattern: #""colorCode"\s*:\s*"([0-9]{3})""#)
        )
    }

    static func isBotChallenge(_ html: String) -> Bool {
        let normalized = html.lowercased()
        if normalized.contains("bm-verify=")
            || normalized.contains("<title>access denied")
            || normalized.contains("<h1>access denied") {
            return true
        }

        // ZARA's normal product application bundles currently contain the
        // symbol `triggerInterstitialChallenge` even when the visible product
        // page loaded successfully. Treat it as a challenge only when the page
        // has no independently parseable product structure.
        return normalized.contains("triggerinterstitialchallenge")
            && analyticsObject(in: html) == nil
            && productJSONLD(in: html) == nil
    }

    static func parse(
        html: String,
        sourceURL: URL,
        identity: ZARAProductIdentity
    ) -> ParsedProductInfo {
        let analytics = analyticsObject(in: html) ?? ""
        let jsonLD = productJSONLD(in: html)
        let productName = string(jsonLD?["name"])
            ?? firstMatch(in: analytics, pattern: #"\"productName\"\s*:\s*\"([^\"]+)\""#)
            ?? ""
        let imageURL = stringArray(jsonLD?["image"]).first
        let price = firstMatch(in: analytics, pattern: #"\"mainPrice\"\s*:\s*(\d+)"#)
            .flatMap(Int.init)
            ?? offerPrice(jsonLD?["hasVariant"])
            ?? offerPrice(jsonLD?["offers"])
        let section = firstMatch(in: analytics, pattern: #"\"section\"\s*:\s*\"([^\"]+)\""#) ?? "UNKNOWN"
        let family = firstMatch(in: analytics, pattern: #"\"family\"\s*:\s*\"([^\"]+)\""#)
        let subfamily = firstMatch(in: analytics, pattern: #"\"subfamily\"\s*:\s*\"([^\"]+)\""#)
        let classification = ZARACategoryClassifier.classify(
            section: section,
            family: family,
            subfamily: subfamily,
            styleNumber: identity.styleNumber
        )

        var metadata = ProductMetadata()
        metadata.styleNo = identity.styleNumber
        metadata.externalVariantID = identity.catentryID
        metadata.externalProductReference = identity.productReference
        metadata.variantSelectionMethod = identity.resolutionSource.rawValue
        metadata.variantSelectionConfidence = identity.resolutionSource
            == .urlVariantVerifiedByEmbeddedAnalytics ? 1 : 0.9
        metadata.categoryMappingPolicyVersion = ZARACategoryClassifier.policyVersion
        metadata.brandCode = "zara"
        metadata.brandEnglishName = "ZARA"
        metadata.sourceCategoryPath = classification.path
        metadata.sourceCategoryDepth1 = classification.sectionName
        metadata.sourceCategoryDepth2 = family
        metadata.sourceCategoryDepth3 = subfamily
        metadata.categoryDepth1Code = section
        metadata.categoryDepth1Name = classification.sectionName
        metadata.categoryDepth2Code = family.map { "\(section):\($0)" }
        metadata.categoryDepth2Name = family
        metadata.categoryDepth3Code = subfamily.map { "\(section):\(family ?? "unknown"):\($0)" }
        metadata.categoryDepth3Name = subfamily
        metadata.structuredFacts = [
            "section": section,
            "family": family,
            "subfamily": subfamily
        ].compactMapValues { value in
            let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed?.isEmpty == false ? trimmed : nil
        }
        if let structureFact = retailerStructureFact(from: jsonLD) {
            metadata.structuredFacts.merge(
                structureFact.structuredFacts,
                uniquingKeysWith: { _, retailerFact in retailerFact }
            )
        }
        metadata.genderCodes = [classification.gender.taxonomyCode]
        metadata.imageURLStrings = imageURL.map { [$0] } ?? []
        metadata.finalPrice = price
        metadata.normalPrice = price
        metadata.currencyCode = "KRW"

        // A later storefront lookup must open the same selected colour.
        // Keep the observed source URL separately for retailer evidence.
        var canonicalURL = URLComponents(url: sourceURL, resolvingAgainstBaseURL: false)
        if variantID(from: sourceURL) != identity.catentryID {
            let query = (canonicalURL?.queryItems ?? []).filter { $0.name != "v1" }
            canonicalURL?.queryItems = query + [URLQueryItem(name: "v1", value: identity.catentryID)]
        }
        return ParsedProductInfo(
            sourceURL: sourceURL,
            sourceType: .officialStore,
            sourceName: "ZARA 공식몰",
            brandName: "ZARA",
            productName: productName,
            category: classification.category,
            detailCategory: classification.detailCategory,
            sizes: [],
            productID: identity.internalProductID,
            imageURLString: imageURL,
            price: price,
            canonicalURLString: canonicalURL?.url?.absoluteString ?? sourceURL.absoluteString,
            sourceCategoryPath: classification.path,
            sourceCategoryDepth1: classification.sectionName,
            sourceCategoryDepth2: family,
            sourceCategoryDepth3: subfamily,
            productTargetGender: classification.gender,
            productMetadata: metadata,
            measurementAvailability: .unavailable
        )
    }

    /// The product endpoint uses separate identifiers for the parent product,
    /// the selected colour entry, and the individual purchasable size.
    static func selectedOfferDetails(
        in payload: [String: Any], style: String, variant: String, verifiedPage: ZARAProductIdentity?
    ) -> (color: [String: Any], market: [String: Any], analytics: [String: Any])? {
        guard let analytics = payload["analyticsData"] as? [String: Any],
              let market = analytics["page"] as? [String: Any], market["shop"] as? String == "KR",
              let color = analytics["colorCode"] as? String,
              color.range(of: #"^[0-9]{3}$"#, options: .regularExpression) != nil,
              storefrontIdentifier(analytics["catentryId"]) == variant,
              let product = payload["product"] as? [String: Any],
              let internalID = storefrontIdentifier(product["id"]),
              internalID == storefrontIdentifier(analytics["productId"]),
              let detail = product["detail"] as? [String: Any],
              let reference = detail["reference"] as? String, reference.hasPrefix(style + "-"),
              analytics["productRef"] as? String == reference,
              let colors = detail["colors"] as? [[String: Any]] else { return nil }
        if let verifiedPage {
            guard verifiedPage.styleNumber == style, verifiedPage.catentryID == variant,
                  verifiedPage.internalProductID == internalID, verifiedPage.productReference == reference,
                  verifiedPage.colorCode.map({ $0 == color }) ?? true else { return nil }
        }
        let matches = colors.filter { $0["id"] as? String == color || storefrontIdentifier($0["productId"]) == variant }
        guard matches.count == 1, let selected = matches.first,
              selected["id"] as? String == color,
              storefrontIdentifier(selected["productId"]) == variant else { return nil }
        return (selected, market, analytics)
    }

    private static func storefrontIdentifier(_ value: Any?) -> String? {
        let text: String
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
            text = number.stringValue
        } else if let string = value as? String {
            text = string
        } else {
            return nil
        }
        guard let id = Int(text), id > 0 else { return nil }
        return String(id)
    }

    static func applyingAvailability(
        to sizes: [ParsedProductSize], from capture: FitMatchRetailerAPIResponseCapture?,
        identity: ZARAProductIdentity, now: Date = .now
    ) -> [ParsedProductSize] {
        guard let capture, capture.httpStatus == 200 else { return sizes }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard let url = URL(string: capture.requestURL), ProductURLSupport.isZARAURL(url),
              url.scheme == "https", url.path.hasPrefix("/kr/ko/"), styleNumber(from: url) == identity.styleNumber,
              variantID(from: url) == identity.catentryID, let observed = formatter.date(from: capture.collectedAt),
              (0..<300).contains(now.timeIntervalSince(observed)),
              let payload = (try? JSONSerialization.jsonObject(with: capture.body)) as? [String: Any],
              let detail = selectedOfferDetails(in: payload, style: identity.styleNumber,
                                                variant: identity.catentryID, verifiedPage: identity),
              let color = detail.color["id"] as? String, let options = detail.color["sizes"] as? [[String: Any]]
        else { return sizes }
        let optionIDs = options.compactMap { storefrontIdentifier($0["sku"]) }
        guard optionIDs.count == options.count, Set(optionIDs).count == optionIDs.count else { return sizes }
        let byName = Dictionary(grouping: options) { $0["name"] as? String ?? "" }
        let chartByName = Dictionary(grouping: sizes, by: \.name)
        return sizes.map { size in
            // The chart has no purchasable SKU. Require an exact, unique full
            // retailer label in both responses for this one verified colour.
            guard !size.name.isEmpty, chartByName[size.name]?.count == 1,
                  let matches = byName[size.name], matches.count == 1, let option = matches.first,
                  let sku = storefrontIdentifier(option["sku"]),
                  let raw = option["availability"] as? String else { return size }
            let status: String
            switch raw.lowercased() {
            case "in_stock", "low_in_stock", "low_on_stock": status = "AVAILABLE"
            case "out_of_stock", "sold_out": status = "SOLD_OUT"
            default: return size
            }
            var stocked = size
            stocked.availabilityStatus = status
            stocked.availabilityObservedAt = observed
            stocked.availabilityValidUntil = observed.addingTimeInterval(300)
            stocked.availabilityEvidence = [
                "provider": "zara_kr",
                "provider_entity": "product.detail.colors.sizes",
                "internal_product_id": identity.internalProductID,
                "catentry_id": identity.catentryID,
                "color_code": color,
                "sku": sku,
                "stock_status_code": raw
            ]
            return stocked
        }
    }

    /// KR storefront analytics publishes the selected offer in whole won.
    /// The storefront's ProductGroup JSON-LD can encode a different unit.
    static func selectedKRWPrice(in html: String, identity: ZARAProductIdentity) -> Int? {
        guard let analytics = analyticsObject(in: html),
              firstMatch(in: analytics, pattern: #""currency"\s*:\s*"([^"]+)""#) == "KRW",
              firstMatch(in: analytics, pattern: #""catentryId"\s*:\s*"?(\d+)"#) == identity.catentryID,
              let raw = firstMatch(in: analytics, pattern: #""mainPrice"\s*:\s*(\d+)\s*[,}]"#),
              let price = Int(raw), price > 0 else { return nil }
        return price
    }

    private static func analyticsObject(in html: String) -> String? {
        let source = html as NSString
        guard let regex = try? NSRegularExpression(
            pattern: #"zara\.analyticsData\s*=\s*\{"#,
            options: [.caseInsensitive]
        ),
              let match = regex.firstMatch(
                in: html,
                range: NSRange(html.startIndex..<html.endIndex, in: html)
              ) else {
            return nil
        }
        let objectStart = NSMaxRange(match.range) - 1
        var depth = 0
        var isInsideString = false
        var isEscaped = false
        for offset in objectStart..<source.length {
            let character = source.character(at: offset)
            if isInsideString {
                if isEscaped {
                    isEscaped = false
                } else if character == 92 { // backslash
                    isEscaped = true
                } else if character == 34 { // quote
                    isInsideString = false
                }
                continue
            }
            if character == 34 {
                isInsideString = true
            } else if character == 123 { // opening brace
                depth += 1
            } else if character == 125 { // closing brace
                depth -= 1
                if depth == 0 {
                    return source.substring(
                        with: NSRange(location: objectStart, length: offset - objectStart + 1)
                    )
                }
            }
        }
        return nil
    }

    private static func productJSONLD(in html: String) -> [String: Any]? {
        let scripts = matches(in: html, pattern: #"<script[^>]+type=[\"']application/ld\+json[\"'][^>]*>(.*?)</script>"#)
        for script in scripts {
            guard let data = script.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) else { continue }
            if let dictionary = object as? [String: Any],
               string(dictionary["@type"])?.localizedCaseInsensitiveContains("product") == true {
                return dictionary
            }
        }
        return nil
    }

    /// ZARA structure evidence must come from an official PDP composition or
    /// description field. The product title is intentionally excluded: names
    /// such as "라운지 세트" do not prove that distinct garment components
    /// are present.
    private static func retailerStructureFact(
        from jsonLD: [String: Any]?
    ) -> RetailerProductStructureFact? {
        guard let jsonLD else { return nil }

        var evidence: [(field: String, value: String)] = []
        if let description = string(jsonLD["description"]) {
            evidence.append(("json_ld_description", description))
        }
        if let properties = jsonLD["additionalProperty"] as? [[String: Any]] {
            for property in properties {
                guard let name = string(property["name"]),
                      let value = string(property["value"]) else { continue }
                let normalizedName = name.folding(
                    options: [.caseInsensitive, .diacriticInsensitive],
                    locale: .current
                ).lowercased()
                guard ["composition", "component", "구성", "구성품"].contains(where: {
                    normalizedName.contains($0)
                }) else { continue }
                evidence.append(("json_ld_additional_property", "\(name): \(value)"))
            }
        }

        for item in evidence {
            if let fact = RetailerProductStructureFact.explicitCompositeRetailerText(
                item.value,
                source: "zara_pdp_structured_data",
                evidenceField: item.field
            ) {
                return fact
            }
        }
        return nil
    }

    private static func offerPrice(_ value: Any?) -> Int? {
        if let dictionary = value as? [String: Any] {
            if let price = integer(dictionary["price"]) { return price }
            if let variants = dictionary["hasVariant"] as? [Any] {
                return variants.compactMap { offerPrice($0) }.first
            }
            if let offer = dictionary["offers"] { return offerPrice(offer) }
        }
        if let values = value as? [Any] { return values.compactMap { offerPrice($0) }.first }
        return nil
    }

    private static func variantIDs(in value: Any?) -> Set<String> {
        if let dictionary = value as? [String: Any] {
            var result = Set<String>()
            if let urlString = string(dictionary["url"]),
               let url = URL(string: urlString),
               let variantID = variantID(from: url) {
                result.insert(variantID)
            }
            for nestedKey in ["offers", "hasVariant"] {
                result.formUnion(variantIDs(in: dictionary[nestedKey]))
            }
            return result
        }
        if let values = value as? [Any] {
            return values.reduce(into: Set<String>()) { result, item in
                result.formUnion(variantIDs(in: item))
            }
        }
        return []
    }

    private static func integer(_ value: Any?) -> Int? {
        if let value = value as? Int { return value }
        if let value = value as? Double { return Int(value) }
        if let value = value as? String, let decimal = Double(value) { return Int(decimal) }
        return nil
    }

    nonisolated private static func string(_ value: Any?) -> String? {
        guard let value = value as? String else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func stringArray(_ value: Any?) -> [String] {
        if let value = string(value) { return [value] }
        return (value as? [Any])?.compactMap(string) ?? []
    }

    private static func firstMatch(in text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)),
              match.numberOfRanges > 1,
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range]).replacingOccurrences(of: #"\\\""#, with: "\"")
    }

    private static func matches(in text: String, pattern: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)).compactMap {
            guard $0.numberOfRanges > 1, let range = Range($0.range(at: 1), in: text) else { return nil }
            return String(text[range])
        }
    }
}

private enum ZARASizeGuideParser {
    private static let mappingVersion = "zara_kr_measure_guide_verified_subset_v6"

    static func parseActualGarmentMeasurements(
        data: Data,
        category: ClothingCategory
    ) throws -> [ParsedProductSize] {
        let response = try JSONDecoder().decode(Response.self, from: data)
        guard let guide = response.measureGuideInfo, !guide.sizes.isEmpty else {
            // `sizeGuideInfo` is intentionally not a fallback: its values are
            // body-size guidance, not product garment measurements.
            throw ProductURLParserError.automaticParsingUnavailable
        }

        return guide.sizes.compactMap { size in
            let records = size.measures.compactMap { measure -> ParsedMeasurement? in
                guard let dimension = measure.dimensions.first(where: { $0.unitID == "cm" }),
                      let value = Double(dimension.value), value.isFinite, value > 0 else { return nil }
                let mapping = verifiedMapping(
                    for: measure.tableTitleZone,
                    category: category.serviceGroup
                )
                let rawInfo = [
                    "raw_zone_id=\(measure.zoneID)",
                    measure.descriptionZone,
                    mapping.map {
                        "canonical=\($0.code.rawValue);basis_status=VERIFIED"
                    }
                ].compactMap { $0 }.joined(separator: ";")
                return ParsedMeasurement(
                    value: value,
                    measurementCode: mapping?.code ?? .unknown,
                    displayKind: mapping?.displayKind ?? .unknown,
                    methodSource: "zara",
                    methodProfile: guide.id.map { "zara_kr_measure_guide:\($0)" }
                        ?? "zara_kr_measure_guide",
                    inputSource: .importedSizeChart,
                    mappingVersion: mappingVersion,
                    // `zoneId` (A/B/C...) changes meaning by garment family.
                    // Keep the stable semantic key as rawCode and preserve the
                    // original zone ID in rawInfo.
                    rawCode: measure.tableTitleZone,
                    rawLabel: measure.tableTitleZone,
                    rawInfo: rawInfo.isEmpty ? nil : rawInfo,
                    rawValueText: dimension.value,
                    evidenceLevel: mapping == nil ? .unknown : .officialText,
                    semanticStatus: mapping == nil ? .unknownDefinition : .mapped
                )
            }
            guard !records.isEmpty else { return nil }
            return ParsedProductSize(
                id: ParsedProductSize.stableID(for: size.name),
                name: size.name,
                measurements: GarmentMeasurements(
                    shoulder: firstValue(.shoulder, records),
                    chest: firstValue(.chest, records),
                    totalLength: firstValue(.totalLength, records),
                    sleeveLength: firstValue(.sleeveLength, records),
                    waist: firstValue(.waist, records),
                    hip: firstValue(.hip, records),
                    thigh: firstValue(.thigh, records),
                    rise: firstValue(.rise, records),
                    hem: firstValue(.hem, records)
                ),
                measurementRecords: records
            )
        }
    }

    /// ZARA's official KR modal says these are garment measurements taken with
    /// the item laid flat. The reviewed upper-garment instructions define chest
    /// edge-to-edge at armhole height, back width between shoulder sleeve seams,
    /// and sleeve length from that seam to the cuff. Front length starts at a
    /// shoulder seam (not the existing HPS contract), while arm width has no
    /// canonical FitMatch code, so those two fields remain raw-only.
    private static func verifiedMapping(
        for rawCode: String,
        category: ClothingCategory
    ) -> (code: MeasurementCode, displayKind: MeasurementDisplayKind)? {
        switch (category, rawCode.lowercased()) {
        // These semantic zones retain their verified measurement meaning even
        // when local detailed classification is unresolved. This assigns no group.
        case (.top, "zone-name-chest"), (.outer, "zone-name-chest"),
             (.other, "zone-name-chest"):
            return (.chestWidthPitToPit, .chest)
        // `back-width` is a distinct back/armhole width, not shoulder width.
        // Preserve it as a raw fact until the local vocabulary exposes that axis.
        case (.top, "zone-name-sleeve-length"), (.outer, "zone-name-sleeve-length"),
             (.other, "zone-name-sleeve-length"):
            return (.sleeveShoulderSeamToCuff, .sleeveLength)
        case (.bottom, "zone-name-waist"):
            return (.waistWidthEdgeToEdge, .waist)
        case (.bottom, "zone-name-hips"):
            return (.hipWidthAtWidest, .hip)
        case (.bottom, "zone-name-front-rise"):
            return (.riseCrotchToWaistFront, .rise)
        case (.dress, "zone-name-chest"):
            return (.chestWidthPitToPit, .chest)
        case (.dress, "zone-name-waist-full-body"):
            return (.waistWidthEdgeToEdge, .waist)
        case (.dress, "zone-name-hips"):
            return (.hipWidthAtWidest, .hip)
        default:
            return nil
        }
    }

    private static func firstValue(_ kind: MeasurementDisplayKind, _ records: [ParsedMeasurement]) -> Double {
        records.first(where: { $0.displayKind == kind })?.value ?? 0
    }

    private struct Response: Decodable {
        let measureGuideInfo: Guide?
    }

    private struct Guide: Decodable {
        let id: String?
        let sizes: [Size]
    }

    private struct Size: Decodable {
        let name: String
        let measures: [Measure]
    }

    private struct Measure: Decodable {
        let zoneID: String
        let tableTitleZone: String
        let descriptionZone: String?
        let dimensions: [Dimension]

        enum CodingKeys: String, CodingKey {
            case zoneID = "zoneId"
            case tableTitleZone
            case descriptionZone
            case dimensions
        }
    }

    private struct Dimension: Decodable {
        let unitID: String
        let value: String

        enum CodingKeys: String, CodingKey {
            case unitID = "unitId"
            case value
        }
    }
}

enum ZARACategoryClassifier {
    /// Mirrors the reviewed ZARA source-category contract. Exact structured
    /// paths are authoritative; broad family inference remains a fail-closed
    /// embedded fallback for offline/new-category handling.
    static let policyVersion = "zara-kr-structured-category-2026-08-25-v5"

    private struct ExactMapping {
        let category: ClothingCategory
        let detail: ClosetDetailCategory
    }

    private static let exactMappings: [String: ExactMapping] = [
        "MAN|셔츠|B. Camisería": .init(category: .top, detail: .shirt),
        "MAN|셔츠|F. Camisería": .init(category: .top, detail: .shirt),
        "MAN|브레이저|Blasier": .init(category: .outer, detail: .blazer),
        "MAN|바지|F. Pant Resto": .init(category: .bottom, detail: .longPants),
        "MAN|바지|B. Pant Denim": .init(category: .bottom, detail: .denim),
        "MAN|스웨터|B. Jersey M/C": .init(category: .top, detail: .knitTop),
        "MAN|스포츠 재킷|B. Cazadora": .init(category: .outer, detail: .jacket),
        "MAN|버뮤다반바지|F.Bermuda Resto": .init(category: .bottom, detail: .shorts),
        "MAN|BERMUDA|ATH Bottoms": .init(category: .bottom, detail: .shorts),
        "MAN|BERMUDA|ATH Short": .init(category: .bottom, detail: .shorts),
        "MAN|BERMUDA|B. Bermuda Rest": .init(category: .bottom, detail: .shorts),
        "MAN|BERMUDA|Bermuda Denim": .init(category: .bottom, detail: .denim),
        "MAN|BERMUDA|F.Bermuda Rest": .init(category: .bottom, detail: .shorts),
        "MAN|PANTY/UNDERPANT|ATH Underwear": .init(category: .underwear, detail: .menBriefs),
        "MAN|PANTY/UNDERPANT|Underwear": .init(category: .underwear, detail: .menBriefs),
        "MAN|스웨트 셔츠|F. Sudadera": .init(category: .top, detail: .sweatshirt),
        "MAN|티셔츠|F. Camiseta": .init(category: .top, detail: .shortSleeve),
        "MAN|티셔츠|Camiseta M/L": .init(category: .top, detail: .longSleeve),
        "MAN|바지|Sastrería Pant.": .init(category: .bottom, detail: .longPants),
        "MAN|스포츠 재킷|F. Cazadora": .init(category: .outer, detail: .jacket),
        "WOMAN|티셔츠|C.CTAS BASICAS": .init(category: .top, detail: .shortSleeve),
        "WOMAN|티셔츠|C.CTAS FANTASI": .init(category: .top, detail: .shortSleeve),
        "WOMAN|티셔츠|C.CTAS POSICIO": .init(category: .top, detail: .shortSleeve),
        "WOMAN|드레스|C.VESTIDO FANTA": .init(category: .dress, detail: .onePiece),
        "WOMAN|드레스|B.DRESS": .init(category: .dress, detail: .onePiece),
        "WOMAN|드레스|W.DRESS": .init(category: .dress, detail: .onePiece),
        "WOMAN|셔츠|B.SHIRT": .init(category: .top, detail: .shirt),
        "WOMAN|가디건|KNIT CARDIGAN": .init(category: .outer, detail: .cardigan),
        "WOMAN|스포츠 재킷|T.SHORT-OUTWEAR": .init(category: .outer, detail: .jacket),
        "WOMAN|버뮤다반바지|T.BERMUDAS": .init(category: .bottom, detail: .shorts),
        "WOMAN|BERMUDA|C-LEGGING": .init(category: .bottom, detail: .shorts),
        "WOMAN|BERMUDA|ST. BERMUDA": .init(category: .bottom, detail: .shorts),
        "WOMAN|BERMUDA|W.BERMUDAS": .init(category: .bottom, detail: .shorts),
        "WOMAN|BRA|SUJE CON B": .init(category: .underwear, detail: .womenBra),
        "WOMAN|BRA|SUJETADOR": .init(category: .underwear, detail: .womenBra),
        "WOMAN|PANTY/UNDERPANT|BRAGA": .init(category: .underwear, detail: .womenPanty),
        "WOMAN|브레이저|B.BLAZER": .init(category: .outer, detail: .blazer),
        "WOMAN|치마|T.SKIRT": .init(category: .bottom, detail: .skirt),
        "WOMAN|바지|B.PANTS": .init(category: .bottom, detail: .longPants),
        "WOMAN|바지|C.PTON-LEGGING": .init(category: .bottom, detail: .longPants),
        "WOMAN|바지|L. PANT. PIJAMA": .init(category: .bottom, detail: .longPants),
        "WOMAN|스포츠 재킷|B.SHORT-OUTWEAR": .init(category: .outer, detail: .jacket)
    ]

    /// User-reviewed exceptions are scoped to the stable URL style number.
    /// The same ZARA subfamily can contain structurally different garments,
    /// so these decisions must not rewrite every product in that subfamily.
    private static let exactProductMappings: [String: ExactMapping] = [
        "01934230": .init(category: .bottom, detail: .denim),
        "07782343": .init(category: .outer, detail: .jacket)
    ]

    static func classify(
        section: String,
        family: String?,
        subfamily: String?,
        styleNumber: String? = nil
    ) -> Classification {
        let haystack = [family, subfamily].compactMap { $0 }.joined(separator: " ").lowercased()
        let gender: UserGender
        switch section.uppercased() {
        case "MAN": gender = .men
        case "WOMAN": gender = .women
        case "KID", "KIDS": gender = .kids
        case "BABY": gender = .baby
        default: gender = .unknown
        }
        let sectionName: String
        switch gender {
        case .men: sectionName = "남성"
        case .women: sectionName = "여성"
        case .kids: sectionName = "키즈"
        case .baby: sectionName = "베이비"
        case .unisex, .unknown: sectionName = section
        }
        let path = (["ZARA", sectionName, family, subfamily].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }).joined(separator: " > ")

        guard gender != .unknown,
              !isMixedFamily(haystack),
              !isExcludedFamily(haystack) else {
            return Classification(
                sectionName: sectionName,
                gender: gender,
                category: .other,
                detailCategory: .other,
                path: path
            )
        }

        if let styleNumber,
           let exact = exactProductMappings[styleNumber] {
            return Classification(
                sectionName: sectionName,
                gender: gender,
                category: exact.category,
                detailCategory: exact.detail,
                path: path
            )
        }

        if let family, let subfamily,
           let exact = exactMappings["\(section.uppercased())|\(family)|\(subfamily)"] {
            return Classification(
                sectionName: sectionName,
                gender: gender,
                category: exact.category,
                detailCategory: exact.detail,
                path: path
            )
        }

        // Generic fallback must not let a source family and leaf that describe
        // different garment domains silently choose whichever keyword happens
        // to be checked first. Reviewed exact mappings above remain authoritative.
        if hasStructuredDomainConflict(family: family, subfamily: subfamily) {
            return Classification(
                sectionName: sectionName,
                gender: gender,
                category: .other,
                detailCategory: .other,
                path: path
            )
        }

        let category: ClothingCategory
        let detail: ClosetDetailCategory

        if contains(haystack, ["dress", "드레스", "원피스"]) { category = .dress; detail = .onePiece }
        else if contains(haystack, ["skirt", "스커트", "치마"]) { category = .bottom; detail = .skirt }
        else if contains(haystack, ["coat", "코트"]) { category = .outer; detail = .coat }
        else if contains(haystack, ["blazer", "블레이저", "브레이저"]) { category = .outer; detail = .blazer }
        else if contains(haystack, ["jacket", "재킷", "자켓"]) { category = .outer; detail = .jacket }
        else if contains(haystack, ["cardigan", "가디건"]) { category = .outer; detail = .cardigan }
        // Do not match bare "short": it appears in terms such as "short sleeve".
        else if contains(haystack, ["shorts", "쇼츠", "반바지", "버뮤다"]) { category = .bottom; detail = .shorts }
        else if contains(haystack, ["jean", "denim", "진", "데님"]) { category = .bottom; detail = .denim }
        else if contains(haystack, ["trouser", "pants", "바지", "팬츠"]) { category = .bottom; detail = .longPants }
        else if contains(haystack, ["polo", "폴로"]) { category = .top; detail = .poloShirt }
        else if contains(haystack, ["tank", "sleeveless", "민소매", "탱크"]) { category = .top; detail = .sleeveless }
        else if contains(haystack, ["long sleeve", "긴팔"]) { category = .top; detail = .longSleeve }
        else if contains(haystack, ["t-shirt", "tshirt", "티셔츠"]) { category = .top; detail = .shortSleeve }
        else if contains(haystack, ["sweat", "스웨트", "맨투맨"]) { category = .top; detail = .sweatshirt }
        else if contains(haystack, ["hood", "후드"]) { category = .top; detail = .hoodie }
        else if contains(haystack, ["shirt", "셔츠"]) { category = .top; detail = .shirt }
        else if contains(haystack, ["knit", "sweater", "니트", "스웨터"]) { category = .top; detail = .knitTop }
        else { category = .other; detail = .other }

        return Classification(sectionName: sectionName, gender: gender, category: category, detailCategory: detail, path: path)
    }

    private static func isMixedFamily(_ value: String) -> Bool {
        contains(value, [
            "탑 | 바디수트", "top | bodysuit", "top | body",
            "스웨트셔츠 | 조거 팬츠", "sweatshirt | jogger",
            // Shadow corpus proves these source families span multiple FitMatch
            // domains or require a taxonomy decision that is still review-only.
            "tops and others", "overall", "jumpsuit", "점프수트",
            "overshirt", "오버셔츠", "waistcoat"
        ])
    }

    private static func hasStructuredDomainConflict(family: String?, subfamily: String?) -> Bool {
        guard let familyDomain = inferredDomain(from: family),
              let subfamilyDomain = inferredDomain(from: subfamily) else {
            return false
        }
        return familyDomain.serviceGroup != subfamilyDomain.serviceGroup
    }

    private static func inferredDomain(from value: String?) -> ClothingCategory? {
        guard let value else { return nil }
        let normalized = value.lowercased()

        if contains(normalized, ["dress", "드레스", "원피스"]) { return .dress }
        if contains(normalized, ["skirt", "스커트", "치마"]) { return .bottom }
        if contains(normalized, ["coat", "코트", "blazer", "블레이저", "브레이저",
                                 "jacket", "재킷", "자켓", "cardigan", "가디건"]) { return .outer }
        if contains(normalized, ["shorts", "쇼츠", "반바지", "버뮤다", "jean", "denim",
                                 "데님", "trouser", "pants", "바지", "팬츠", "legging"]) { return .bottom }
        if contains(normalized, ["polo", "폴로", "tank", "sleeveless", "민소매", "탱크",
                                 "t-shirt", "tshirt", "티셔츠", "sweat", "스웨트", "맨투맨",
                                 "hood", "후드", "shirt", "셔츠", "knit", "sweater", "니트", "스웨터"]) { return .top }
        return nil
    }

    private static func isExcludedFamily(_ value: String) -> Bool {
        contains(value, [
            "accessory", "액세서리", "perfume", "향수", "beauty", "뷰티",
            "home", "홈", "campaign", "캠페인", "view all", "모두 보기",
            "bag", "백", "shoe", "슈즈"
        ])
    }

    private static func contains(_ text: String, _ values: [String]) -> Bool {
        values.contains { text.contains($0) }
    }

    struct Classification {
        let sectionName: String
        let gender: UserGender
        let category: ClothingCategory
        let detailCategory: ClosetDetailCategory
        let path: String
    }
}

private extension ParsedProductInfo {
    func withNotice(_ notice: String) -> ParsedProductInfo {
        var copy = self
        copy.parserNotice = notice
        return copy
    }
}
