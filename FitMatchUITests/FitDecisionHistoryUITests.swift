import XCTest

#if targetEnvironment(simulator)
/// In-memory, deterministic fixtures. Actual RPC ownership and write counts are
/// exercised separately by the PostgreSQL suite, not inferred from these screens.
final class FitDecisionHistoryUITests: XCTestCase {
    @MainActor
    private func launch(_ mode: String, history: Bool = false, large: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "com.ljy4337.fitmatch.qa")
        app.launchArguments = ["-fitmatchUITesting", "-fitmatchUITestOwnedHistory", "-qaFitDecisionV2", mode,
                               "-FitMatch.hasCompletedOnboarding", "YES", "-AppleLanguages", "(ko)", "-AppleLocale", "ko_KR"]
        if history { app.launchArguments.append("-qaFitDecisionHistoryOnly") }
        if large {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL",
                                    "-qaFitDecisionDark"]
        }
        app.launch()
        return app
    }

    @MainActor
    private func capture(_ name: String, _ app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<4 {
            if element.isHittable && app.frame.contains(element.frame) { return }
            app.swipeUp()
        }
        XCTAssertTrue(element.isHittable)
    }

    @MainActor
    func testTenPreviewsAndChartPreserveTryOnThenReplayOriginalSize() {
        let app = launch("tryOn")
        defer { app.terminate() }
        let title = app.staticTexts["fitDecision.title"]
        let measurements = app.staticTexts["fitDecision.measurements"]
        let alternative = app.staticTexts["fitDecision.alternative"]
        XCTAssertTrue(title.waitForExistence(timeout: 30))
        XCTAssertEqual(title.label, "구매 전 XXL을 입어 보세요")
        XCTAssertEqual(alternative.label, "대안 · 3XL")
        XCTAssertEqual(measurements.label, "XXL 사이즈 실측")
        capture("XXL-first", app)
        let evidence = app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@",
                                                        "fitDecision.moreEvidence", "추가 근거와 주의점")).firstMatch
        XCTAssertTrue(evidence.waitForExistence(timeout: 4))
        evidence.tap()
        let structure = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "상품의 어깨 구조")).firstMatch
        XCTAssertTrue(structure.waitForExistence(timeout: 4))
        evidence.tap()
        for index in 0..<10 {
            let size = index.isMultiple(of: 2) ? "3XL" : "XL"
            let button = app.buttons["fitDecision.size." + size]
            reveal(button, in: app)
            button.tap()
            XCTAssertTrue(measurements.wait(for: \.label, toEqual: size + " 사이즈 실측", timeout: 4))
            XCTAssertEqual(title.label, "구매 전 XXL을 입어 보세요")
        }
        let chart = app.buttons["fitDecision.allMeasurements"]
        reveal(chart, in: app)
        chart.tap()
        XCTAssertTrue(app.navigationBars["전체 실측표"].waitForExistence(timeout: 6))
        app.navigationBars.buttons.firstMatch.tap()
        let replay = app.buttons["fitDecision.fixture.reopen"]
        reveal(replay, in: app)
        replay.tap()
        XCTAssertTrue(app.navigationBars["비교 당시 결과"].waitForExistence(timeout: 6))
        XCTAssertEqual(title.label, "구매 전 XXL을 입어 보세요")
        XCTAssertEqual(measurements.label, "XXL 사이즈 실측")
        XCTAssertEqual(alternative.label, "대안 · 3XL")
        capture("XXL-replay", app)
    }

    @MainActor
    func testRelaunchWithSameServerFixtureOpensOriginalResultFromHome() {
        // This relaunch checks view state against the same injected response.
        // Database persistence across sessions is tested in run_fit_http_v2.sh.
        let initial = launch("tryOn")
        let size = initial.buttons["fitDecision.size.3XL"]
        XCTAssertTrue(size.waitForExistence(timeout: 30))
        reveal(size, in: initial)
        size.tap()
        XCTAssertTrue(initial.staticTexts["fitDecision.measurements"].wait(
            for: \.label, toEqual: "3XL 사이즈 실측", timeout: 6))
        initial.terminate()
        let app = launch("tryOn", history: true)
        defer { app.terminate() }
        let entry = app.buttons["home.fit.A0000000-2222-0000-0000-000000000001"]
        XCTAssertTrue(entry.waitForExistence(timeout: 30))
        XCTAssertTrue(entry.label.contains("구매 전 XXL을 입어 보세요"), entry.label)
        entry.tap()
        let title = app.staticTexts["fitDecision.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        XCTAssertEqual(title.label, "구매 전 XXL을 입어 보세요")
        XCTAssertEqual(app.staticTexts["fitDecision.measurements"].label, "XXL 사이즈 실측")
        XCTAssertEqual(app.staticTexts["fitDecision.alternative"].label, "대안 · 3XL")
        capture("XXL-from-home-after-relaunch", app)
    }

    @MainActor
    func testHistoryListAndDetailAgreeForHoldTryOnAndRecommendation() {
        for (mode, expected) in [("hold", "이번 상품은 구매를 보류하세요"), ("tryOn", "구매 전 XXL을 입어 보세요"), ("recommend", "XXL 추천")] {
            let app = launch(mode, history: true)
            defer { app.terminate() }
            let tab = app.buttons["기록"]
            XCTAssertTrue(tab.waitForExistence(timeout: 30))
            tab.tap()
            let cards = app.buttons.matching(identifier: "history.fit.A0000000-2222-0000-0000-000000000001")
            let card = cards.firstMatch
            XCTAssertTrue(card.waitForExistence(timeout: 12))
            XCTAssertEqual(cards.count, 1)
            XCTAssertTrue(card.label.contains(expected), card.label)
            XCTAssertTrue(card.label.contains("네이비"), card.label)
            XCTAssertFalse(card.label.contains("임시"))
            if mode == "hold" {
                XCTAssertFalse(card.label.contains("XXL"))
                XCTAssertFalse(card.label.contains("3XL"))
            }
            capture(mode + "-list", app)
            card.tap()
            let title = app.staticTexts["fitDecision.title"]
            XCTAssertTrue(title.waitForExistence(timeout: 6))
            XCTAssertEqual(title.label, expected)
            capture(mode + "-saved", app)
        }
    }

    @MainActor
    func testEvidenceGuidanceMatchesTheSavedResult() {
        let app = launch("insufficientEvidence")
        defer { app.terminate() }
        let guidance = app.staticTexts["fitDecision.guidance"]
        XCTAssertTrue(guidance.waitForExistence(timeout: 25))
        let original = guidance.label
        XCTAssertEqual(original, "상품의 어깨 구조를 확인해 보세요. 비슷한 구조의 내 옷 실측을 추가하면 비교에 도움이 돼요.")
        let replay = app.buttons["fitDecision.fixture.reopen"]
        reveal(replay, in: app)
        replay.tap()
        XCTAssertTrue(app.navigationBars["비교 당시 결과"].waitForExistence(timeout: 8))
        XCTAssertEqual(guidance.label, original)
        capture("guidance-saved-detail", app)
    }

    @MainActor
    func testValidChangesNoAlternativeInsufficientEvidenceAndDisabled() {
        for (mode, expected, alternative) in [
            ("recommend", "XXL 추천", nil),
            ("conditional", "조금 더 여유 있게 입고 싶다면 3XL을 추천해요", "대안 · XXL"),
            ("tryOnNoAlternative", "구매 전 XXL을 입어 보세요", nil),
            ("insufficientEvidence", "사이즈를 판단할 정보가 부족해요", nil),
            ("disabled", "실측 비교", nil)
        ] {
            let app = launch(mode, large: mode == "conditional")
            defer { app.terminate() }
            let title = app.staticTexts["fitDecision.title"]
            XCTAssertTrue(title.waitForExistence(timeout: 30))
            XCTAssertEqual(title.label, expected)
            XCTAssertEqual(app.staticTexts["fitDecision.source"].exists, mode != "disabled")
            let alternate = app.staticTexts["fitDecision.alternative"]
            if let alternative { XCTAssertEqual(alternate.label, alternative) }
            else { XCTAssertFalse(alternate.exists) }
            if mode == "disabled" {
                XCTAssertTrue(app.staticTexts["fitDecision.status"].exists)
                XCTAssertFalse(app.buttons["fitDecision.size.XXL"].label.contains("추천"))
            }
            capture(mode, app)
        }
    }
}
#endif
