import XCTest

/// Requires an empty, dedicated QA account verified by the release runner.
/// Never launch the fixture store or substitute another Closet candidate.
@MainActor
final class FitMatchGateJourneyUITests: XCTestCase {
    private let app = XCUIApplication(bundleIdentifier: "com.ljy4337.fitmatch.qa")

    private func start() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["FITMATCH_EMPTY_QA_JOURNEY"] == "1")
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
        tap(app.buttons["새 작업"])
        tap(app.buttons["상품 비교"])
        let link = app.textFields["상품 URL을 붙여넣어 주세요"]
        tap(link)
        link.typeText(base + "E492561-000/00?colorDisplayCode=19")
        tap(app.buttons["내 사이즈 찾기"])
        func chooseOwned(_ size: String) {
            let match = app.buttons.matching(NSPredicate(
                format: "label CONTAINS '커버롤' AND label CONTAINS %@", "보유 사이즈 \(size),"))
            if !match.firstMatch.waitForExistence(timeout: 2) {
                let others = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '다른 옷 '")).firstMatch
                if others.exists { tap(others) }
            }
            expect(match.firstMatch, timeout: 75)
            XCTAssertEqual(match.count, 1)
            tap(match.element)
        }
        expect(app.buttons["fitGuide.purchase"], timeout: 100)
        XCTAssertFalse(app.buttons["personal-size-direct"].exists)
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
        expect(app.staticTexts["심리스다운재킷"].firstMatch)
        snapshot("C-history")
    }
}
