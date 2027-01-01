import XCTest

/// Current visible UI, using the existing DEBUG test session and in-memory store.
/// These tests do not authenticate with Apple or prove remote persistence.
final class FitMatchReleaseCurrentUIAuditTests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    private func launch(onboarding: Bool = false, largerText: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-fitmatchUITesting"]
        app.launchArguments += onboarding
            ? ["-fitmatchResetOnboarding"]
            : ["-FitMatch.hasCompletedOnboarding", "YES"]
        if largerText {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXXL"]
        }
        app.launch()
        return app
    }

    @MainActor
    private func capture(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func testHomeAndSearchWithholdRawPercentForHistoryWithoutEvidence() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-fitmatchUITesting", "-fitmatchUITestOwnedHistory",
            "-FitMatch.hasCompletedOnboarding", "YES"
        ]
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["검색"].waitForExistence(timeout: 10))
        let partial = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@", "부분 비교")
        ).firstMatch
        let percentage = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@", "100%")
        ).firstMatch
        // Home summarizes the latest size. Search also presents its evidence.
        let referenceOnly = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@", "참고 사이즈")
        ).firstMatch
        XCTAssertTrue(app.staticTexts["최근 비교"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["기존 비교상품"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(referenceOnly.waitForExistence(timeout: 4))
        XCTAssertFalse(percentage.exists)
        capture(app, "Home without score evidence")
        app.buttons["검색"].tap()
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 4))
        XCTAssertTrue(partial.waitForExistence(timeout: 4))
        XCTAssertFalse(percentage.exists)
        capture(app, "Search without score evidence")
    }

    @MainActor
    func testDiscoveryUsesClosetAndHistoryWithoutClaimingASize() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-fitmatchUITesting", "-fitmatchUITestOwnedHistory",
            "-FitMatch.hasCompletedOnboarding", "YES"
        ]
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["추천"].waitForExistence(timeout: 10))
        app.buttons["추천"].tap()
        XCTAssertTrue(app.staticTexts["discovery.title"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["추천 상품"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["AI로 3개 고르기"].exists)
        XCTAssertTrue(app.buttons["discovery.recent"].isHittable)
        XCTAssertTrue(app.buttons["discovery.shop.zara"].exists)
        XCTAssertTrue(app.buttons["discovery.shop.musinsa"].exists)
        XCTAssertTrue(app.buttons["discovery.shop.uniqlo"].exists)
        XCTAssertFalse(app.staticTexts["가까운 사이즈"].exists)
        capture(app, "Discovery with closet and history")
    }

    #if FITMATCH_QA
    @MainActor
    func testAndarComparisonShortcut() {
        verifyShoppingShortcuts(largerText: false)
    }

    @MainActor
    func testShoppingShortcutsWithLargerText() {
        verifyShoppingShortcuts(largerText: true)
    }

    @MainActor
    private func verifyShoppingShortcuts(largerText: Bool) {
        let app = launch(largerText: largerText)
        defer { app.terminate() }
        let newTask = app.buttons["새 작업"]
        XCTAssertTrue(newTask.waitForExistence(timeout: 25))
        XCTAssertTrue(newTask.wait(for: \.isHittable, toEqual: true, timeout: 10))
        newTask.tap()
        let compare = app.buttons["상품 비교"]
        if !compare.waitForExistence(timeout: 5), newTask.isHittable { newTask.tap() }
        XCTAssertTrue(compare.waitForExistence(timeout: 10))
        compare.tap()
        XCTAssertTrue(app.textFields["상품 URL을 붙여넣어 주세요"].waitForExistence(timeout: 6))
        let row = app.scrollViews["compare.shop.shortcuts"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        let first = app.buttons["compare.shop.musinsa"]
        if !first.isHittable || row.frame.maxY > app.frame.maxY { app.swipeUp() }
        XCTAssertTrue(first.isHittable)
        let start = first.frame
        capture(app, "Shopping shortcuts start")

        let shops = [
            ("musinsa", "무신사"), ("uniqlo", "유니클로"), ("zara", "ZARA"),
            ("eightseconds", "에잇세컨즈"), ("andar", "안다르"), ("topten", "탑텐")
        ]
        for (id, title) in shops {
            let button = app.buttons["compare.shop.\(id)"]
            if !button.isHittable || button.frame.maxX > row.frame.maxX + 1 {
                let from = row.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5))
                let to = row.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
                from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.3)
            }
            XCTAssertTrue(button.isHittable, title)
            XCTAssertTrue(button.label.contains(title), title)
            XCTAssertEqual(button.frame.midY, start.midY, accuracy: 2, title)
            if id == "eightseconds" { capture(app, "Shopping shortcuts middle") }
        }
        let last = app.buttons["compare.shop.topten"]
        if last.frame.maxX > row.frame.maxX + 1 { row.swipeLeft() }
        XCTAssertLessThanOrEqual(last.frame.maxX, row.frame.maxX + 1)
        capture(app, "Shopping shortcuts end")
        for _ in 0..<3 {
            row.swipeRight()
            if first.isHittable && abs(first.frame.minX - start.minX) < 2 { break }
        }
        XCTAssertTrue(first.isHittable)
        XCTAssertEqual(first.frame.minX, start.minX, accuracy: 2)
    }

    @MainActor
    func testAndarLiveDiscovery() throws {
        try verifyDiscovery(shop: "andar", productID: "9500")
    }

    @MainActor
    func testTopTenLiveDiscovery() throws {
        try verifyDiscovery(shop: "topten", productID: "MSG1JP1006BK")
    }

    @MainActor
    private func verifyDiscovery(shop: String, productID: String) throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["FITMATCH_LIVE_DISCOVERY"] == "1")
        let app = XCUIApplication()
        app.launchArguments = ["-fitmatchUITesting", "-fitmatchLiveDiscovery",
                               "-FitMatch.hasCompletedOnboarding", "YES"]
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["추천"].waitForExistence(timeout: 15))
        app.buttons["추천"].tap()
        let filter = app.buttons["discovery.shop." + shop]
        XCTAssertTrue(app.buttons["discovery.shop.uniqlo"].waitForExistence(timeout: 8))
        app.buttons["discovery.shop.uniqlo"].swipeLeft()
        XCTAssertTrue(filter.waitForExistence(timeout: 5))
        filter.tap()
        let card = app.buttons["discovery.product." + productID]
        let offer = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND label CONTAINS %@", "원"), object: card)
        XCTAssertEqual(XCTWaiter.wait(for: [offer], timeout: 40), .completed)
        capture(app, shop + " offer")
        card.tap()
        XCTAssertTrue(app.staticTexts["discovery.detail.title"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["discovery.detail.compare"].isHittable)
        XCTAssertTrue(app.buttons["discovery.detail.shop"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["discovery.detail.inventory"].waitForExistence(timeout: 15))
        capture(app, shop + " inventory")
    }

    @MainActor
    func testEightSecondsLiveDiscovery() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["FITMATCH_LIVE_DISCOVERY"] == "1")
        let app = XCUIApplication()
        app.launchArguments = ["-fitmatchUITesting", "-fitmatchLiveDiscovery",
                               "-FitMatch.hasCompletedOnboarding", "YES"]
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["추천"].waitForExistence(timeout: 15))
        app.buttons["추천"].tap()
        let filter = app.buttons["discovery.shop.eight_seconds"]
        XCTAssertTrue(filter.waitForExistence(timeout: 6))
        if !filter.isHittable { app.buttons["discovery.shop.uniqlo"].swipeLeft() }
        filter.tap()
        let card = app.buttons["discovery.product.GM0025082219627"]
        let price = NSPredicate(format: "exists == true AND label CONTAINS %@", "원")
        let visible = XCTNSPredicateExpectation(predicate: price, object: card)
        let result = XCTWaiter.wait(for: [visible], timeout: 30)
        capture(app, "offers-eight-seconds")
        XCTAssertEqual(result, .completed)
        card.tap()
        XCTAssertTrue(app.staticTexts["discovery.detail.title"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["discovery.detail.compare"].isHittable)
        XCTAssertTrue(app.buttons["discovery.detail.shop"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["discovery.detail.inventory"].waitForExistence(timeout: 12))
        capture(app, "detail-eight-seconds")
    }

    // Check the original colour independently. A missing card alone cannot prove a sell-out.
    private func liveShirtIsSoldOut() async throws -> Bool {
        let slug = "스트라이프-셔츠".decomposedStringWithCanonicalMapping
        let url = try XCTUnwrap(URL(string: "https://www.zara.com/kr/ko/\(slug)-p08618829.html?v1=589824734&ajax=true"))
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("FitMatch/1.0 (iPhone; iOS 18.0)", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertEqual(response.url, url)
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let product = try XCTUnwrap(payload["product"] as? [String: Any])
        let detail = try XCTUnwrap(product["detail"] as? [String: Any])
        XCTAssertEqual((detail["reference"] as? String)?.split(separator: "-").first, "08618829")
        let colors = try XCTUnwrap(detail["colors"] as? [[String: Any]])
        let matching = colors.filter { $0["productId"] as? Int == 589824734 && $0["id"] as? String == "330" }
        XCTAssertEqual(matching.count, 1)
        let color = try XCTUnwrap(matching.first)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(color["price"] as? Int), 1000)
        let sizes = try XCTUnwrap(color["sizes"] as? [[String: Any]])
        XCTAssertFalse(sizes.isEmpty)
        let statuses = try sizes.map { try XCTUnwrap($0["availability"] as? String) }
        XCTAssertTrue(statuses.allSatisfy { ["in_stock", "low_stock", "low_on_stock", "out_of_stock"].contains($0) })
        return statuses.allSatisfy { $0 == "out_of_stock" }
    }

    @MainActor
    func testDiscoveryLiveStorefrontCards() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["FITMATCH_LIVE_DISCOVERY"] == "1")
        let soldOut = try await liveShirtIsSoldOut()
        let app = XCUIApplication()
        app.launchArguments = ["-fitmatchUITesting", "-fitmatchLiveDiscovery",
                               "-FitMatch.hasCompletedOnboarding", "YES"]
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["추천"].waitForExistence(timeout: 15))
        app.buttons["추천"].tap()
        let shirt = app.buttons["discovery.product.08618829"]
        let zara = ["00774360", "04424807"] + (soldOut ? [] : ["08618829"])
        // Stop the scroll before tapping a shop. A fling past the header triggers refresh.
        func revealFilters(_ filter: XCUIElement) {
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.49, dy: 0.32))
            let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.49, dy: 0.73))
            for _ in 0..<12 {
                if filter.exists && filter.isHittable && filter.frame.midY > app.frame.height * 0.17 { return }
                from.press(forDuration: 0.08, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.25)
            }
            XCTAssertTrue(filter.isHittable)
        }
        for (shop, ids) in [("musinsa", ["996178", "854337"]), ("uniqlo", ["E482514", "E450259"]),
                            ("zara", zara)] {
            let filter = app.buttons["discovery.shop.\(shop)"]
            revealFilters(filter)
            for _ in 0..<2 where !filter.isSelected {
                filter.tap()
                if filter.wait(for: \.isSelected, toEqual: true, timeout: 3) { break }
            }
            XCTAssertTrue(filter.isSelected, "Shop filter not selected: \(shop)")
            for id in ids {
                let card = app.buttons["discovery.product.\(id)"]
                revealFilters(filter)
                for _ in 0..<8 {
                    if card.exists && card.isHittable { break }
                    app.swipeUp(velocity: .slow)
                }
                XCTAssertTrue(card.isHittable, "Product card is offscreen: \(id)")
                let price = NSPredicate(format: "exists == true AND label CONTAINS %@", "원")
                let visible = XCTNSPredicateExpectation(predicate: price, object: card)
                let result = await XCTWaiter.fulfillment(of: [visible], timeout: 22)
                if result != .completed { capture(app, "unverified-\(id)") }
                XCTAssertEqual(result, .completed, "No verified price on \(id)")
                if shop == "zara" && soldOut { XCTAssertFalse(shirt.exists) }
            }
            XCTAssertTrue(app.staticTexts["재고 있음"].exists)
            capture(app, "offers-\(shop)")
            revealFilters(filter)
        }
        if soldOut {
            XCTAssertFalse(shirt.exists)
            capture(app, "offers-zara-shirt-excluded")
            return
        }
        for _ in 0..<5 {
            if shirt.exists && shirt.isHittable && shirt.frame.maxY < app.frame.height - 80 { break }
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(shirt.isHittable)
        capture(app, "offers-zara-shirt")
    }
    #endif

    @MainActor
    func testSavingAProductShowsPriceHistoryUntilRemoved() {
        let app = launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["추천"].waitForExistence(timeout: 15))
        app.buttons["추천"].tap()
        XCTAssertTrue(app.buttons["discovery.shop.musinsa"].waitForExistence(timeout: 6))
        app.buttons["discovery.shop.musinsa"].tap()
        let heart = app.buttons["discovery.favorite.854337"]
        XCTAssertTrue(heart.waitForExistence(timeout: 5))
        if heart.label.contains("관심 해제") { heart.tap() }
        heart.tap()
        app.buttons["discovery.favorites"].tap()
        let product = app.buttons["discovery.product.854337"]
        XCTAssertTrue(product.waitForExistence(timeout: 5))
        product.tap()
        XCTAssertTrue(app.staticTexts["discovery.detail.title"].waitForExistence(timeout: 5))
        let history = app.descendants(matching: .any)["discovery.offer.history"].firstMatch
        XCTAssertTrue(history.waitForExistence(timeout: 6))
        if !history.isHittable { app.swipeUp() }
        history.tap()
        let detail = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "최근 90일")).firstMatch
        XCTAssertTrue(detail.waitForExistence(timeout: 4))
        if !detail.isHittable { app.swipeUp() }
        capture(app, "saved-price-history")
        app.buttons["discovery.detail.close"].tap()
        XCTAssertTrue(heart.waitForExistence(timeout: 5))
        heart.tap()
        XCTAssertTrue(product.waitForNonExistence(timeout: 5))
    }

    @MainActor
    func testInterestPromptAcceptsOnTabEntry() {
        verifyInterestPrompt(accept: true, largerText: false)
    }

    @MainActor
    func testInterestPromptDeclinesWithoutChangingFeed() {
        verifyInterestPrompt(accept: false, largerText: true)
    }

    @MainActor
    private func verifyInterestPrompt(accept: Bool, largerText: Bool) {
        let app = launch(largerText: largerText)
        defer { app.terminate() }
        let tab = app.buttons["추천"]
        let prompt = app.alerts.firstMatch
        let chosen = app.descendants(matching: .any)["qa.intent.chosen"].firstMatch
        let cards = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "discovery.product."))
        let shirt = "discovery.product.qa-fixture-shirt"
        XCTAssertTrue(tab.waitForExistence(timeout: 20))
        tab.tap()
        let musinsa = app.buttons["discovery.shop.musinsa"]
        XCTAssertTrue(musinsa.waitForExistence(timeout: 8))
        XCTAssertFalse(prompt.exists)
        musinsa.tap()
        let heart = app.buttons["discovery.favorite.854337"]
        XCTAssertTrue(heart.waitForExistence(timeout: 5))
        let alreadySaved = heart.label.contains("관심 해제")
        if !alreadySaved { heart.tap() }
        app.buttons["discovery.product.854337"].tap()
        let close = app.buttons["discovery.detail.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        close.tap()

        // This shop has no other shirt. Neither a tab tap here nor changing the filter may ask.
        XCTAssertTrue(app.buttons["discovery.product.3210261"].waitForExistence(timeout: 5))
        tab.tap()
        XCTAssertFalse(prompt.exists)
        app.buttons["discovery.shop.all"].tap()
        XCTAssertTrue(app.buttons[shirt].waitForExistence(timeout: 5))
        XCTAssertFalse(prompt.exists)
        XCTAssertFalse(app.staticTexts["요즘 셔츠를 찾으세요?"].exists)
        XCTAssertFalse(app.buttons["맞아요"].exists)
        XCTAssertFalse(app.buttons["다른 옷 찾기"].exists)
        let before = cards.allElementsBoundByIndex.map(\.identifier)
        if accept { app.buttons["홈"].tap() }
        tab.tap()
        XCTAssertTrue(prompt.waitForExistence(timeout: 5))
        XCTAssertTrue(prompt.staticTexts["요즘 셔츠에 관심이 있으신 것 같아요."].exists)
        XCTAssertTrue(prompt.buttons["예"].isHittable)
        XCTAssertTrue(prompt.buttons["아니요"].isHittable)
        capture(app, accept ? "interest-question" : "interest-question-large")
        prompt.buttons[accept ? "예" : "아니요"].tap()
        XCTAssertTrue(prompt.waitForNonExistence(timeout: 5))
        if accept {
            XCTAssertTrue(chosen.waitForExistence(timeout: 5))
            XCTAssertTrue(app.buttons["qa.intent.clear"].exists)
            XCTAssertEqual(cards.firstMatch.identifier, shirt)
            XCTAssertTrue(app.staticTexts["선택한 관심사 · 셔츠"].exists)
            XCTAssertFalse(app.staticTexts["discovery.recent.anchor"].exists)
        } else {
            XCTAssertFalse(chosen.exists)
            XCTAssertTrue(app.staticTexts["discovery.recent.anchor"].exists)
            XCTAssertEqual(cards.allElementsBoundByIndex.map(\.identifier), before)
        }
        capture(app, accept ? "interest-accepted" : "interest-declined")
        app.buttons["홈"].tap()
        tab.tap()
        XCTAssertTrue(app.buttons[shirt].waitForExistence(timeout: 5))
        XCTAssertFalse(prompt.exists)
        XCTAssertEqual(chosen.exists, accept)
        if !alreadySaved {
            app.buttons["discovery.favorites"].tap()
            XCTAssertTrue(heart.waitForExistence(timeout: 5))
            heart.tap()
        }
    }

    @MainActor
    func testOpenedDiscoveryProductBecomesRecentAndRefinesRecommendations() {
        let app = launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["추천"].waitForExistence(timeout: 10))
        app.buttons["추천"].tap()
        XCTAssertTrue(app.staticTexts["쇼핑몰별 둘러보기"].waitForExistence(timeout: 5))

        app.buttons["discovery.shop.musinsa"].tap()
        let product = app.buttons["discovery.product.854337"]
        XCTAssertTrue(product.waitForExistence(timeout: 5))
        product.tap()
        XCTAssertTrue(app.staticTexts["discovery.detail.title"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["discovery.detail.price"].exists)
        XCTAssertTrue(app.staticTexts["discovery.detail.price"].label.contains("35,990원"))
        XCTAssertTrue(app.staticTexts["정가 39,900원"].exists)
        XCTAssertTrue(app.staticTexts["discovery.detail.stock"].exists)
        XCTAssertTrue(app.buttons["discovery.detail.compare"].exists)
        XCTAssertTrue(app.links["discovery.detail.shop"].exists || app.buttons["discovery.detail.shop"].exists)
        capture(app, "Discovery product details")
        app.buttons["discovery.detail.close"].tap()

        app.buttons["discovery.shop.all"].tap()
        let anchor = app.staticTexts["discovery.recent.anchor"]
        XCTAssertTrue(anchor.waitForExistence(timeout: 5))
        XCTAssertTrue(anchor.label.contains("옥스포드 셔츠"))
        XCTAssertTrue(app.buttons["discovery.product.qa-fixture-shirt"].exists)
        capture(app, "Discovery after opening a product")

        app.buttons["discovery.recent"].tap()
        XCTAssertTrue(app.buttons["discovery.recent.item.854337"].waitForExistence(timeout: 4))
    }

    @MainActor
    private func launchHistory(largerText: Bool = false, scoped: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-fitmatchUITesting", "-fitmatchUITestOwnedHistory",
            "-FitMatch.hasCompletedOnboarding", "YES"
        ]
        if scoped { app.launchArguments.append("-fitmatchScopedScoreFixture") }
        if largerText {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXXL"]
        }
        app.launch()
        // A cold launch can still be transitioning to the populated home screen.
        XCTAssertTrue(app.staticTexts["내 옷장"].waitForExistence(timeout: 20))
        let tab = app.buttons["기록"]
        XCTAssertTrue(tab.waitForExistence(timeout: 10))
        XCTAssertTrue(tab.isHittable)
        tab.tap()
        return app
    }

    @MainActor
    func testScopedResult() {
        for large in [false, true] {
            let app = launchHistory(largerText: large, scoped: true)
            defer { app.terminate() }
            selectHistoryLayout("작은 목록", in: app)
            let product = app.staticTexts["기존 비교상품"].firstMatch
            XCTAssertTrue(product.waitForExistence(timeout: 8))
            product.tap()
            let explanation = app.staticTexts["sizeDecisionExplanation"].firstMatch
            XCTAssertTrue(explanation.waitForExistence(timeout: 8))
            capture(app, large ? "Scoped large" : "Scoped regular")
            XCTAssertTrue(explanation.label.contains("가슴단면 0.5cm 큼"))
            XCTAssertTrue(explanation.label.contains("어깨 1.5cm 큼"))
            XCTAssertTrue(explanation.label.contains("옷 길이 제외"))
            // Reading a saved comparison must not offer fresh advice over its saved evidence.
            XCTAssertFalse(app.buttons["AI로 비교 포인트 보기"].exists)
            for text in ["L (KR 77)", "2항목 96점"] {
                XCTAssertTrue(app.descendants(matching: .any).matching(
                    NSPredicate(format: "label CONTAINS %@", text)).firstMatch.exists)
            }
        }
    }

    @MainActor
    private func selectHistoryLayout(_ title: String, in app: XCUIApplication) {
        let control = app.buttons["보기 방식 변경"].firstMatch
        guard control.waitForExistence(timeout: 5) else {
            XCTFail("기록 보기 방식 버튼을 찾을 수 없어요.")
            return
        }
        for _ in 0..<4 {
            if control.value as? String == title { return }
            let old = control.value as? String ?? ""
            control.tap()
            let changed = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "value != %@", old), object: control
            )
            guard XCTWaiter.wait(for: [changed], timeout: 3) == .completed else { break }
        }
        XCTAssertEqual(control.value as? String, title)
    }

    @MainActor
    private func savedHistoryCard(in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "기존 비교상품", "참고 사이즈")
        ).firstMatch
    }

    @MainActor
    func testHistoryFavoriteTracksDetailFromListAndGrid() {
        let app = launchHistory()
        defer { app.terminate() }
        selectHistoryLayout("작은 목록", in: app)
        let product = app.staticTexts["기존 비교상품"].firstMatch
        guard product.waitForExistence(timeout: 5) else {
            XCTFail("기록에 비교 상품이 표시되지 않았어요.")
            return
        }
        // A previous interrupted run may have left this synthetic product starred.
        if app.buttons["관심 해제"].firstMatch.exists {
            app.buttons["관심 해제"].firstMatch.tap()
            XCTAssertTrue(app.buttons["관심 등록"].firstMatch.waitForExistence(timeout: 3))
        }
        product.tap()
        let detail = app.navigationBars["비교 결과"]
        XCTAssertTrue(detail.waitForExistence(timeout: 5))
        let partialComparison = app.buttons["치수 비교 기준, 치수 유사도 부분 비교"].firstMatch
        XCTAssertTrue(partialComparison.waitForExistence(timeout: 5))
        app.buttons["관심 등록"].firstMatch.tap()
        XCTAssertTrue(app.buttons["관심 해제"].firstMatch.waitForExistence(timeout: 3))
        capture(app, "Favorite added in result")
        detail.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["전체 기록"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["관심 해제"].firstMatch.exists)
        XCTAssertTrue(savedHistoryCard(in: app).waitForExistence(timeout: 5))
        capture(app, "Updated history list")

        app.buttons["전체 기록"].tap()
        app.buttons["관심상품"].firstMatch.tap()
        XCTAssertTrue(product.waitForExistence(timeout: 3))
        selectHistoryLayout("2열 격자", in: app)
        let gridCard = savedHistoryCard(in: app)
        XCTAssertTrue(gridCard.waitForExistence(timeout: 3))
        capture(app, "Favorites grid")
        gridCard.tap()
        XCTAssertTrue(detail.waitForExistence(timeout: 5))
        app.buttons["관심 해제"].firstMatch.tap()
        XCTAssertTrue(app.buttons["관심 등록"].firstMatch.waitForExistence(timeout: 3))
        detail.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["관심상품"].waitForExistence(timeout: 5))
        XCTAssertTrue(gridCard.waitForNonExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["이 조건에 맞는 기록이 없어요."].waitForExistence(timeout: 3))
        app.buttons["관심상품"].tap()
        app.buttons["전체 기록"].firstMatch.tap()
        XCTAssertTrue(gridCard.waitForExistence(timeout: 3))
        selectHistoryLayout("작은 목록", in: app)
    }

    @MainActor
    func testHistoryReferenceSizeWithLargerText() {
        let app = launchHistory(largerText: true)
        defer { app.terminate() }
        selectHistoryLayout("작은 목록", in: app)
        let card = savedHistoryCard(in: app)
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        XCTAssertTrue(card.isHittable)
        capture(app, "Large text history list")
        selectHistoryLayout("2열 격자", in: app)
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        XCTAssertTrue(card.isHittable)
        capture(app, "Large text history grid")
        selectHistoryLayout("작은 목록", in: app)
    }

    @MainActor
    func testCurrentOnboardingNextReachHome() {
        let app = launch(onboarding: true)
        XCTAssertTrue(app.staticTexts["onboarding.title.0"].waitForExistence(timeout: 8))
        capture(app, "Onboarding first page")
        app.buttons["onboarding.next"].tap()
        XCTAssertTrue(app.staticTexts["onboarding.title.1"].waitForExistence(timeout: 3))
        app.buttons["onboarding.next"].tap()
        XCTAssertTrue(app.staticTexts["onboarding.title.2"].waitForExistence(timeout: 3))
        app.buttons["onboarding.next"].tap()
        XCTAssertTrue(app.staticTexts["onboarding.title.3"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["onboarding.manual"].exists)
        capture(app, "Alternative input guide")
        app.buttons["onboarding.next"].tap()
        XCTAssertTrue(app.buttons["새 작업"].waitForExistence(timeout: 5))
        capture(app, "Home after guide")
        app.terminate()
        app.launchArguments = ["-fitmatchUITesting"]
        app.launch()
        XCTAssertTrue(app.buttons["새 작업"].waitForExistence(timeout: 8))
        app.terminate()
    }

    @MainActor
    func testCurrentTabsAndPrivacySupportNavigation() {
        let app = launch()
        XCTAssertTrue(app.buttons["새 작업"].waitForExistence(timeout: 8))
        app.buttons["기록"].tap()
        XCTAssertTrue(app.staticTexts["아직 비교한 상품이 없어요."].waitForExistence(timeout: 3))
        app.buttons["추천"].tap()
        XCTAssertTrue(app.staticTexts["쇼핑몰별 둘러보기"].waitForExistence(timeout: 5))
        let item = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "discovery.product."))
        XCTAssertTrue(item.firstMatch.waitForExistence(timeout: 5))
        capture(app, "Discovery without prior results")
        app.buttons["내 옷장"].tap()
        XCTAssertTrue(app.staticTexts["아직 등록된 옷이 없어요."].waitForExistence(timeout: 3))
        capture(app, "Empty Closet")
        app.buttons["홈"].tap()
        app.buttons["내 정보"].tap()
        app.buttons["개인정보처리방침"].tap()
        XCTAssertTrue(app.staticTexts["기기와 서버에 저장하는 정보"].waitForExistence(timeout: 3))
        capture(app, "Current privacy policy")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["문의 및 지원"].tap()
        XCTAssertTrue(app.staticTexts["상품을 불러오지 못할 때"].waitForExistence(timeout: 3))
        capture(app, "Support")
        app.terminate()
    }

    @MainActor
    func testMalformedComparisonLinkShowsActionableMessage() {
        let app = launch()
        XCTAssertTrue(app.buttons["새 작업"].waitForExistence(timeout: 8))
        app.buttons["새 작업"].tap()
        app.buttons["상품 비교"].tap()
        let field = app.textFields["상품 URL을 붙여넣어 주세요"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("http://")
        app.buttons["내 사이즈 찾기"].tap()
        XCTAssertTrue(app.staticTexts["올바른 상품 URL을 입력해 주세요."].waitForExistence(timeout: 3))
        capture(app, "Malformed link recovery")
        app.terminate()
    }

    @MainActor
    func testLinkedClosetEmptyInputCannotLoadOrAdvance() {
        let app = launch(onboarding: true)
        XCTAssertTrue(app.buttons["onboarding.next"].waitForExistence(timeout: 8))
        for _ in 0..<3 { app.buttons["onboarding.next"].tap() }
        app.buttons["onboarding.next"].tap()
        XCTAssertTrue(app.buttons["새 작업"].waitForExistence(timeout: 5))
        app.buttons["새 작업"].tap()
        app.buttons["내 옷장에 추가"].tap()
        let linkButton = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@", "상품 링크로 불러오기")
        ).firstMatch
        XCTAssertTrue(linkButton.waitForExistence(timeout: 3))
        linkButton.tap()
        XCTAssertTrue(app.textFields["closet.linkURL"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["closet.linkLoad"].isEnabled)
        XCTAssertFalse(app.buttons["closet.linkNext"].exists)
        capture(app, "Linked Closet empty input")
        app.terminate()
    }
}
