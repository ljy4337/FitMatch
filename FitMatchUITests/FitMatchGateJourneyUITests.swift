import XCTest

/// Requires a dedicated account verified by the QA runner. Only the explicit
/// linked recheck starts with the two previously registered options.
/// Never launch the fixture store or substitute another Closet candidate.
@MainActor
final class FitMatchGateJourneyUITests: XCTestCase {
    private let app = XCUIApplication(bundleIdentifier: "com.ljy4337.fitmatch.qa")

    private func start(linkedRecheck: Bool = false) throws {
        let env = ProcessInfo.processInfo.environment
        let flag = linkedRecheck ? "FITMATCH_QA_RECHECK_LINKED_PAIR" : "FITMATCH_EMPTY_QA_JOURNEY"
        try XCTSkipUnless(env[flag] == "1")
        continueAfterFailure = false
        app.launchArguments = []
        app.launchEnvironment = [:]
        app.launch()
        let next = app.buttons["onboarding.next"]
        if next.waitForExistence(timeout: 3) {
            for _ in 0..<6 where next.exists { next.tap() }
        }
        expect(app.buttons["새 작업"])
    }

    private func snapshot(_ name: String) {
        let file = XCTAttachment(screenshot: app.screenshot())
        file.name = name
        file.lifetime = .keepAlways
        add(file)
    }

    private func expect(_ element: XCUIElement, timeout: TimeInterval = 20,
                        file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.exists || element.waitForExistence(timeout: timeout), "Expected \(element)",
                      file: file, line: line)
    }

    private func tap(_ element: XCUIElement, timeout: TimeInterval = 15,
                     file: StaticString = #filePath, line: UInt = #line) {
        expect(element, timeout: timeout, file: file, line: line)
        if !element.isEnabled {
            let enabled = NSPredicate(format: "enabled == true")
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: enabled, object: element)],
                                          timeout: timeout), .completed, file: file, line: line)
        }
        if !element.isHittable {
            let ready = NSPredicate(format: "hittable == true")
            _ = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: ready, object: element)], timeout: 2)
        }
        for _ in 0..<5 where !element.isHittable { app.swipeUp() }
        XCTAssertTrue(element.isHittable, file: file, line: line)
        element.tap()
    }

    private func button(_ part: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", part)).firstMatch
    }

    private func registration(_ method: String) {
        tap(app.buttons["새 작업"])
        tap(app.buttons["내 옷장에 추가"])
        tap(button(method))
    }

    private func selectSize(_ size: String) {
        tap(app.buttons["closet.sizeSelector"])
        let choice = app.buttons[size]
        expect(choice)
        choice.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let save = app.buttons["closet.confirmAction"]
        expect(save)
        if save.label.contains("다음") {
            tap(save, timeout: 45)
            let confirm = NSPredicate(format: "label CONTAINS '보유한 옷으로 등록'")
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: confirm, object: save)],
                                          timeout: 12), .completed)
        }
        XCTAssertTrue(save.label.contains("등록"))
        tap(save, timeout: 45)
    }

    private func linked(_ url: String, size: String) {
        registration("상품 링크로 불러오기")
        let link = app.textFields["closet.linkURL"]
        tap(link)
        link.typeText(url)
        tap(app.buttons["closet.linkLoad"])
        tap(app.buttons["closet.linkNext"], timeout: 75)
        selectSize(size)
        expect(app.staticTexts["내 옷장에 추가했어요."], timeout: 30)
    }

    private func reopenCloset() {
        app.terminate()
        app.launch()
        tap(app.buttons["내 옷장"])
    }

    func testManualLifecycle() throws {
        try start()
        defer { snapshot("manual-final"); app.terminate() }
        registration("직접 입력하기")
        let save = app.buttons["closet.manualSave"]
        expect(save)
        XCTAssertFalse(save.isEnabled)
        let length = app.textFields["closet.measurement.총장"]
        tap(length)
        length.typeText("68")
        tap(save)
        XCTAssertTrue(save.waitForNonExistence(timeout: 30))
        reopenCloset()
        snapshot("manual-reopened")
        tap(button("Manual item"))
        tap(app.buttons["편집"])
        let brand = app.textFields["브랜드명 입력"]
        tap(brand)
        brand.typeText("FitMatchQA27")
        let enteredBrand = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "FitMatchQA27"), object: brand
        )
        XCTAssertEqual(XCTWaiter.wait(for: [enteredBrand], timeout: 8), .completed)
        tap(save)
        expect(app.buttons["편집"])
        expect(app.staticTexts["FitMatchQA27"].firstMatch)
        reopenCloset()
        tap(button("Manual item"))
        expect(app.staticTexts["FitMatchQA27"].firstMatch)
        tap(app.buttons["편집"])
        tap(app.buttons["삭제"])
        if app.alerts.buttons["삭제"].waitForExistence(timeout: 2) { app.alerts.buttons["삭제"].tap() }
        expect(app.buttons["새 작업"])
        reopenCloset()
        expect(app.staticTexts["아직 등록된 옷이 없어요."])
        XCTAssertFalse(button("QA27").exists)
    }

    /// Reuse a dedicated account after the linked registration stage. No new
    /// closet item, purchase or AI consent is needed to verify the fix.
    func testAutomaticComparisonOfRegisteredPair() throws {
        try start(linkedRecheck: true)
        defer { snapshot("registered-pair-final"); app.terminate() }
        verifyAutomaticComparison(
            link: app.textFields["상품 URL을 붙여넣어 주세요"],
            targetURL: "https://www.uniqlo.com/kr/ko/products/E492561-000/00?colorDisplayCode=19"
        )
    }

    /// Scoped to a dedicated QA closet. The runner checks the original
    /// snapshot and the exact option on the development server before and after.
    func testPurchaseDoesNotRewriteEarlierMeasurementsOrAllowDuplicate() throws {
        let values = ProcessInfo.processInfo.environment
        try XCTSkipUnless(values["FITMATCH_QA_VERIFY_OWNED_OPTION"] == "1")
        let original = try XCTUnwrap(UUID(uuidString: values["FITMATCH_QA_EARLIER_MEASUREMENTS"] ?? ""))
        let url = try XCTUnwrap(values["FITMATCH_QA_CONFIRMED_PRODUCT_URL"])
        let initialCount = try XCTUnwrap(Int(values["FITMATCH_QA_TARGET_OPTIONS"] ?? ""))
        XCTAssertTrue([0, 1].contains(initialCount))
        try start(linkedRecheck: true)
        defer { snapshot("E-after-duplicate-check"); app.terminate() }
        let save = app.buttons["closet.confirmAction"]
        let openCloset = app.buttons["closet.purchaseOpenCloset"]
        let options = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH 'closet.purchaseSize.' AND label IN %@", ["XXL", "더블 엑스라지"]))
        func prepare(owned: Bool) {
            tap(app.buttons["새 작업"])
            tap(app.buttons["상품 비교"])
            let link = app.textFields["상품 URL을 붙여넣어 주세요"]
            tap(link)
            link.typeText(url)
            tap(app.buttons["내 사이즈 찾기"])
            expect(app.staticTexts["fitDecision.measurements"], timeout: 100)
            XCTAssertFalse(app.staticTexts["fitDecision.source"].exists)
            tap(app.buttons["fitGuide.purchase"])
            expect(options.firstMatch, timeout: 55)
            XCTAssertEqual(options.count, 1)
            XCTAssertEqual(options.element.value as? String == "등록됨", owned)
            tap(options.element)
            XCTAssertTrue(options.element.wait(for: \.isSelected, toEqual: true, timeout: 10))
        }
        if initialCount == 0 {
            prepare(owned: false)
            tap(save, timeout: 40)
            expect(app.staticTexts["closet.purchaseSuccess"], timeout: 40)
            tap(openCloset)
            reopenCloset()
            expect(button("심리스다운재킷"))
        }
        prepare(owned: true)
        expect(openCloset)
        XCTAssertFalse(save.exists)
        XCTAssertFalse(app.staticTexts["closet.purchaseSuccess"].exists)
        expect(app.staticTexts.containing(NSPredicate(format: "label CONTAINS '이미 내 옷장에 있어요'")).firstMatch)
        snapshot("E-already-owned")
        tap(openCloset)
        reopenCloset()
        tap(app.buttons["기록"])
        expect(app.staticTexts["비교 기록"])
        let saved = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'history.fit.'"))
        expect(saved.firstMatch, timeout: 25)
        let row = app.buttons.matching(identifier: "history.fit." + original.uuidString)
        // The original receipt may be outside the lazy grid after a sequence
        // of other comparisons. Scroll to its exact ID, never a product title.
        for _ in 0..<16 {
            let target = row.firstMatch
            let point = target.exists ? target.frame.midY : app.frame.maxY
            if target.exists && target.isHittable &&
                point > app.frame.height * 0.17 && point < app.frame.height * 0.83 { break }
            let direction = point < app.frame.midY ? -1.0 : 1.0
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.48, dy: 0.50 + direction * 0.18))
            let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.48, dy: 0.50 - direction * 0.18))
            from.press(forDuration: 0.08, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.25)
        }
        snapshot("E-before-original-receipt")
        XCTAssertEqual(row.count, 1)
        XCTAssertTrue(row.element.isHittable)
        tap(row.element)
        expect(app.navigationBars["비교 당시 결과"])
        XCTAssertEqual(app.staticTexts["fitDecision.title"].label, "실측 비교")
        XCTAssertFalse(app.staticTexts["fitDecision.source"].exists)
        verifyOwnedPair()
    }

    private func verifyAutomaticComparison(link: XCUIElement, targetURL: String) {
        tap(app.buttons["새 작업"])
        tap(app.buttons["상품 비교"])
        tap(link)
        link.typeText(targetURL)
        tap(app.buttons["내 사이즈 찾기"])
        expect(app.staticTexts["fitDecision.title"], timeout: 100)
        expect(app.staticTexts["fitDecision.measurements"], timeout: 100)
        XCTAssertEqual(app.staticTexts["fitDecision.title"].label, "실측 비교")
        XCTAssertFalse(app.staticTexts["fitDecision.source"].exists)
        XCTAssertFalse(app.buttons["personal-size-direct"].exists)
        XCTAssertEqual(app.staticTexts["fitDecision.status"].label, "지금은 AI 분석을 사용할 수 없어요.")
        for size in ["S", "M", "L", "XL", "XXL", "3XL", "4XL"] {
            XCTAssertTrue(app.buttons["fitDecision.size." + size].exists)
        }
        snapshot("B-automatic-measurements-only")
        verifyOwnedPair()
    }

    private func verifyOwnedPair() {
        // SwiftUI also assigns this identifier to the garment rows when the
        // group opens. Only the labelled header owns the expanded indicator.
        let disclosure = app.buttons.matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@",
            "fitDecision.garments", "비교에 사용한 내 옷")).firstMatch
        // The fixed shopping controls cover the bottom of the scroll view on compact screens.
        app.swipeUp()
        expect(disclosure)
        XCTAssertTrue(disclosure.isHittable)
        disclosure.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5)).tap()
        let expanded = disclosure.images["expanded"]
        expect(expanded, timeout: 5)
        app.swipeUp()
        for size in ["XL", "3XL"] {
            let candidate = app.buttons.matching(NSPredicate(
                format: "label CONTAINS %@ AND label ENDSWITH %@", "커버롤", " · " + size))
            expect(candidate.firstMatch)
            XCTAssertEqual(candidate.count, 1)
        }
        XCTAssertFalse(app.buttons.matching(NSPredicate(
            format: "label CONTAINS %@ AND label ENDSWITH %@", "심리스다운재킷", " · XXL")).firstMatch.exists)
        snapshot("B-verified-linked-options")
    }

    func testLinkedComparisonJourney() throws {
        try start()
        defer { snapshot("linked-final"); app.terminate() }
        let base = "https://www.uniqlo.com/kr/ko/products/"
        linked(base + "E487688-000/00?colorDisplayCode=31", size: "엑스라지")
        reopenCloset()
        expect(button("커버롤"))
        linked(base + "E487688-000/00?colorDisplayCode=31", size: "트리플 엑스라지")
        reopenCloset()
        let coveralls = app.buttons.matching(NSPredicate(format: "label CONTAINS '커버롤'"))
        expect(coveralls.matching(NSPredicate(format: "label CONTAINS '트리플 엑스라지'")).firstMatch)
        XCTAssertEqual(coveralls.count, 2)
        snapshot("linked-reopened")
        let link = app.textFields["상품 URL을 붙여넣어 주세요"]
        let targetURL = base + "E492561-000/00?colorDisplayCode=19"
        verifyAutomaticComparison(link: link, targetURL: targetURL)
        // Reading the last garment scrolls the close control above the viewport.
        let close = app.buttons["fitDecision.close"]
        for _ in 0..<3 where !close.isHittable { app.swipeDown(velocity: .slow) }
        tap(close)

        tap(app.buttons["새 작업"])
        tap(app.buttons["상품 비교"])
        tap(link)
        link.typeText(targetURL)
        tap(app.buttons["compare.standaloneDirect"])
        func chooseOwned(_ size: String) {
            // A standalone candidate combines the retailer and the owned size.
            // Include both boundaries so XL cannot select the 3XL row.
            let match = app.buttons.matching(NSPredicate(
                format: "label CONTAINS '커버롤' AND label CONTAINS %@", "유니클로 공식몰 · \(size),"))
            if !match.firstMatch.waitForExistence(timeout: 2) {
                let others = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '다른 옷 '")).firstMatch
                if others.exists { tap(others) }
            }
            expect(match.firstMatch, timeout: 75)
            XCTAssertEqual(match.count, 1)
            tap(match.element)
        }
        chooseOwned("XL")
        expect(app.navigationBars["비교 결과"], timeout: 75)
        snapshot("B-live-result")
        let alt = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH 'fitGuide.size.' AND label == 'M 사이즈'"))
        expect(alt.firstMatch)
        XCTAssertEqual(alt.count, 1)
        tap(alt.element)
        XCTAssertTrue(alt.element.wait(for: \.isSelected, toEqual: true, timeout: 6))
        snapshot("C-M")
        let changeCloset = app.buttons["result.changeCloset"]
        let registerCloset = app.buttons["fitGuide.purchase"]
        expect(changeCloset)
        expect(registerCloset)
        // A control can be in the accessibility tree below the fixed register button.
        for _ in 0..<5 where changeCloset.frame.maxY > registerCloset.frame.minY {
            app.swipeUp(velocity: .slow)
        }
        XCTAssertLessThanOrEqual(changeCloset.frame.maxY, registerCloset.frame.minY)
        tap(changeCloset)
        chooseOwned("3XL")
        expect(app.navigationBars["비교 결과"], timeout: 75)
        snapshot("D-3XL")
        tap(app.buttons["fitGuide.purchase"])
        let buy = app.buttons["closet.confirmAction"]
        expect(buy, timeout: 60)
        XCTAssertFalse(buy.isEnabled)
        let xxl = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH 'closet.purchaseSize.' AND label IN %@", ["XXL","더블 엑스라지"]))
        expect(xxl.firstMatch)
        XCTAssertEqual(xxl.count, 1)
        tap(xxl.element)
        tap(buy)
        expect(app.staticTexts["closet.purchaseSuccess"], timeout: 30)
        tap(app.buttons["closet.purchaseOpenCloset"])
        expect(button("심리스다운재킷"))
        reopenCloset()
        expect(button("심리스다운재킷"))
        snapshot("E-reopened")
        tap(app.buttons["기록"])
        // The automatic request is independent of standalone direct comparisons.
        // Previous automatic snapshots must survive reruns on the dedicated account.
        let entries = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH 'history.' AND label CONTAINS %@", "심리스다운재킷"))
        let direct = entries.matching(NSPredicate(format: "identifier BEGINSWITH 'history.direct.'"))
        let automatic = entries.matching(NSPredicate(format: "identifier BEGINSWITH 'history.fit.'"))
        expect(direct.firstMatch)
        expect(automatic.firstMatch)
        XCTAssertEqual(direct.count, 1)
        XCTAssertEqual(entries.count, 1 + automatic.count)
        let ids = automatic.allElementsBoundByIndex.map(\.identifier)
        XCTAssertEqual(Set(ids).count, ids.count)
        snapshot("C-history")
    }
}
