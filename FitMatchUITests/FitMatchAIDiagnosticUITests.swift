#if FITMATCH_QA
import XCTest

final class FitMatchAIDiagnosticUITests: XCTestCase {
    @MainActor
    func testInspectProfileRankAndFallback() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-fitmatchUITesting", "-fitmatchUITestOwnedHistory",
                               "-FitMatch.hasCompletedOnboarding", "YES"]
        app.launch()
        defer { app.terminate() }
        func capture(_ name: String) {
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
        }
        func tap(_ name: String) {
            let button = app.descendants(matching: .any).matching(identifier: name).firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 8), name)
            if !button.isHittable { app.swipeUp() }
            button.tap()
        }
        XCTAssertFalse(app.buttons["qa.style.home"].exists)
        XCTAssertTrue(app.buttons["추천"].waitForExistence(timeout: 14))
        app.buttons["추천"].tap()
        XCTAssertTrue(app.buttons["discovery.recent"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["qa.ai.open"].exists)
        capture("qa26-discovery")
        app.buttons["내 정보"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["설정"].waitForExistence(timeout: 6))
        capture("qa26-settings")
        tap("qa.ai.open")
        XCTAssertTrue(app.buttons["qa.ai.probe"].waitForExistence(timeout: 6))
        capture("ai-dashboard")
        XCTAssertFalse(app.buttons["qa.ai.profile"].exists)
        tap("qa.ai.size")
        XCTAssertTrue(app.staticTexts["가슴단면 · 내 옷보다 2.0cm 작아요"].waitForExistence(timeout: 6))
        capture("ai-size")
        let rejected = app.switches["qa.ai.badIndex"]
        XCTAssertTrue(rejected.waitForExistence(timeout: 3))
        rejected.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertTrue(app.staticTexts["qa.ai.rejected"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        tap("qa.ai.shopping")
        XCTAssertTrue(app.buttons["추천 다시 계산"].waitForExistence(timeout: 5))
        app.buttons["추천 다시 계산"].tap()
        XCTAssertFalse(app.buttons["qa.intent.enable"].exists)
        XCTAssertFalse(app.buttons["qa.intent.manage"].exists)
        capture("ai-shopping")
        app.navigationBars.buttons.firstMatch.tap()
        app.swipeUp()
        tap("qa.ai.simulate")
        XCTAssertTrue(app.staticTexts["qa.ai.simulated"].waitForExistence(timeout: 5))
        capture("ai-fallback")
        app.buttons["닫기"].tap()
        XCTAssertTrue(app.buttons["qa.ai.open"].waitForExistence(timeout: 5))
    }
    @MainActor
    func testClosetDetailsOfferFeedbackWithoutEditingMeasurements() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-fitmatchUITesting", "-fitmatchUITestOwnedHistory",
                               "-FitMatch.hasCompletedOnboarding", "YES"]
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["내 옷장"].waitForExistence(timeout: 18))
        app.buttons["내 옷장"].tap()
        let item = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "기존 상의")).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 6))
        if !item.isHittable { app.swipeUp() }
        item.tap()
        let edit = app.buttons["closet.wear.edit"]
        XCTAssertTrue(edit.waitForExistence(timeout: 6))
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "qa26-closet-item"
        shot.lifetime = .keepAlways
        add(shot)
        edit.tap()
        XCTAssertTrue(app.buttons["fitmatch-wear-comfort"].waitForExistence(timeout: 5))
        app.buttons["닫기"].tap()
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
    }

    @MainActor
    func testClosetAnalysisHiddenOnHomeWithMultipleGarments() {
        let app = XCUIApplication()
        app.launchArguments = ["-fitmatchUITesting", "-fitmatchUITestOwnedHistory", "-qaClosetGuideSamples",
                               "-FitMatch.hasCompletedOnboarding", "YES"]
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["내 옷장"].firstMatch.waitForExistence(timeout: 18))
        XCTAssertFalse(app.buttons["qa.style.home"].exists)
        XCTAssertFalse(app.staticTexts["옷장 분석"].exists)
    }

    @MainActor
    func testClosetAnalysisLinkInList() {
        verifyClosetAnalysisLink(layout: "list")
    }

    @MainActor
    func testClosetAnalysisLinkInGridWithLargeText() {
        verifyClosetAnalysisLink(layout: "grid", largeText: true)
    }

    @MainActor
    private func verifyClosetAnalysisLink(layout: String, largeText: Bool = false) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-fitmatchUITesting", "-fitmatchUITestOwnedHistory",
                               "-FitMatch.hasCompletedOnboarding", "YES", "-FitMatch.closetViewLayout", layout]
        if largeText {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXXL"]
        }
        app.launch()
        defer { app.terminate() }
        let tab = app.buttons["내 옷장"].firstMatch
        XCTAssertTrue(tab.wait(for: \.isHittable, toEqual: true, timeout: 35))
        tab.tap()
        XCTAssertTrue(app.buttons["보기 방식 변경"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["qa.style.closet"].exists)
        XCTAssertFalse(app.staticTexts["옷장 분석"].exists)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "closet-header-" + layout
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    func testStyleAndInterestRoundTrip() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-fitmatchUITesting", "-fitmatchUITestOwnedHistory",
                               "-FitMatch.hasCompletedOnboarding", "YES"]
        app.launch()
        defer { app.terminate() }
        func capture(_ name: String) {
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
        }
        func element(_ key: String) -> XCUIElement {
            app.descendants(matching: .any).matching(identifier: key).firstMatch
        }
        func tap(_ key: String) {
            let view = element(key)
            XCTAssertTrue(view.waitForExistence(timeout: 10), key)
            if !view.isHittable { app.swipeUp() }
            view.tap()
        }
        XCTAssertTrue(app.buttons["추천"].waitForExistence(timeout: 18))
        XCTAssertFalse(element("qa.style.home").exists)
        capture("home-without-analysis")
        app.buttons["추천"].tap()
        if element("qa.intent.clear").waitForExistence(timeout: 2) { tap("qa.intent.clear") }
        tap("qa.intent.pick")
        app.buttons["상의"].tap()
        tap("qa.intent.shirt")
        XCTAssertTrue(element("qa.intent.clear").waitForExistence(timeout: 6))
        app.buttons["무신사"].firstMatch.tap()
        XCTAssertTrue(element("qa.intent.chosen").exists)
        capture("qa22-feedback")
        tap("qa.intent.clear")
        XCTAssertTrue(element("qa.intent.pick").waitForExistence(timeout: 4))
        app.buttons["내 옷장"].tap()
        XCTAssertTrue(app.buttons["보기 방식 변경"].firstMatch.waitForExistence(timeout: 6))
        XCTAssertFalse(element("qa.style.closet").exists)
    }

    @MainActor
    func testCollectionLayoutsAndDeletionConfirmation() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "-fitmatchUITesting", "-fitmatchUITestOwnedHistory",
            "-fitmatchScopedScoreFixture", "-FitMatch.hasCompletedOnboarding", "YES"
        ]
        app.launch()
        defer { app.terminate() }

        let closet = app.buttons["내 옷장"].firstMatch
        XCTAssertTrue(closet.waitForExistence(timeout: 10))
        closet.tap()
        let layout = app.buttons["보기 방식 변경"].firstMatch
        if !layout.waitForExistence(timeout: 4) { closet.tap() }
        XCTAssertTrue(layout.waitForExistence(timeout: 8))
        let cycle = ["작은 목록", "큰 목록", "2열 격자", "3열 격자"]
        func verifyLayoutCycle() throws {
            let initial = try XCTUnwrap(cycle.firstIndex(of: layout.value as? String ?? ""))
            for offset in 1...cycle.count {
                layout.tap()
                let expected = cycle[(initial + offset) % cycle.count]
                let changed = XCTNSPredicateExpectation(
                    predicate: NSPredicate(format: "value == %@", expected),
                    object: layout
                )
                XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 4), .completed)
            }
            for _ in 0..<cycle.count where layout.value as? String != cycle[0] {
                layout.tap()
            }
            XCTAssertEqual(layout.value as? String, cycle[0])
        }
        try verifyLayoutCycle()

        let garment = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "기존 상의")).firstMatch
        XCTAssertTrue(garment.waitForExistence(timeout: 5))
        garment.tap()
        let detail = app.navigationBars["내 옷 정보"]
        XCTAssertTrue(detail.waitForExistence(timeout: 5))
        XCTAssertTrue(detail.buttons["편집"].exists)
        detail.buttons.firstMatch.tap()
        XCTAssertTrue(garment.waitForExistence(timeout: 5))

        garment.press(forDuration: 0.8)
        XCTAssertTrue(app.staticTexts["1개 선택"].waitForExistence(timeout: 4))
        app.buttons["삭제"].firstMatch.tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 3))
        XCTAssertTrue(app.alerts.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "직접 비교한 기록")).firstMatch.exists)
        app.alerts.buttons["취소"].tap()
        app.buttons["취소"].firstMatch.tap()

        app.buttons["기록"].firstMatch.tap()
        XCTAssertTrue(layout.waitForExistence(timeout: 5))
        try verifyLayoutCycle()
        let history = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "기존 비교상품")).firstMatch
        XCTAssertTrue(history.waitForExistence(timeout: 6))
        history.swipeLeft()
        let delete = app.buttons["삭제"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 4))
        delete.tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 3))
        app.alerts.buttons["취소"].tap()
        XCTAssertTrue(history.exists)
    }

}
#endif
