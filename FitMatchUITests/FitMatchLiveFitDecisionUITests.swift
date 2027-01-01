#if targetEnvironment(simulator)
import XCTest

/// Real development UI. Expected evidence is derived from the authenticated
/// server record by the host, and this runner receives only its test manifest.
final class FitMatchLiveFitDecisionUITests: XCTestCase {
    private struct Manifest: Decodable {
        let request: UUID
        let productName: String
        let color: String?
        let title: String
        let summary: String
        let source: String
        let primary: String?
        let alternative: String?
        let previewOptions: [String]
        let reasonLines: [String]
        let riskLines: [String]
        let uncertaintyLines: [String]
        let alternativeLines: [String]
        let missingEvidenceLine: String?
        let guidance: String?
        let holdEvidenceLines: [String]
        let firstGarmentLabel: String?
        let firstGarmentMeasure: String?
        let measurements: [String: [String]]
        let originalMeasurements: [String: [String]]
        let ownerRecordIDs: [UUID]
        let observerRecordIDs: [UUID]?

        var historyID: String { "history.fit." + request.uuidString }
        var homeID: String { "home.fit." + request.uuidString }
    }

    @MainActor
    func testOwnerHomeHistoryTenPreviewsAndTenReopens() throws {
        let expected = try manifest()
        let app = launch()
        defer { app.terminate() }
        try ready(app)

        let home = app.buttons[expected.homeID]
        XCTAssertTrue(home.waitForExistence(timeout: 35), "The exact stored analysis must appear on Home.")
        XCTAssertTrue(home.label.contains(expected.summary))
        XCTAssertTrue(home.wait(for: \.isHittable, toEqual: true, timeout: 8))
        capture("live-home-exact-record", app)
        home.tap()
        try detail(expected, in: app, full: false)
        capture("live-home-detail-verdict", app)
        try detail(expected, in: app, full: true)
        capture("live-home-detail", app)
        try backFromDetail(app)

        try openHistory(app)
        try openRow(expected, in: app)
        try detail(expected, in: app, full: false)
        let labels = previewPair(expected)
        XCTAssertEqual(labels.count, 2)
        for turn in 0..<10 {
            let label = labels[turn % 2]
            let button = app.buttons["fitDecision.size." + label]
            try revealSize(button, near: labels, in: app)
            button.tap()
            XCTAssertTrue(app.staticTexts["fitDecision.measurements"].wait(
                for: \.label, toEqual: label + " 사이즈 실측", timeout: 8
            ))
            XCTAssertEqual(app.staticTexts["fitDecision.title"].label, expected.title)
            if let value = expected.measurements[label]?.first {
                XCTAssertTrue(contains(value, in: app).waitForExistence(timeout: 8), "Preview must use the selected size's saved evidence.")
            }
            let alternate = app.staticTexts["fitDecision.alternative"]
            if let name = expected.alternative { XCTAssertEqual(alternate.label, "대안 · " + name) }
            else { XCTAssertFalse(alternate.exists) }
        }
        capture("live-ten-previews-original-verdict", app)
        try openChart(expected, in: app)
        try openReadOnlyGarmentDetail(expected, in: app)
        try backFromDetail(app)
        for _ in 0..<10 {
            try openRow(expected, in: app)
            try detail(expected, in: app, full: false)
            try backFromDetail(app)
        }
        XCTAssertEqual(app.buttons.matching(identifier: expected.historyID).count, 1)
        capture("live-one-list-row-after-ten-reopens", app)

        app.terminate()
        app.launch()
        try ready(app)
        XCTAssertTrue(app.buttons[expected.homeID].waitForExistence(timeout: 35))
        app.buttons[expected.homeID].tap()
        try detail(expected, in: app, full: true)
        capture("live-owner-process-relaunch-snapshot", app)
    }

    @MainActor
    func testOwnerAfterNewAuthenticatedSession() throws {
        let expected = try manifest()
        let app = launch()
        defer { app.terminate() }
        try ready(app)
        try openHistory(app)
        try openRow(expected, in: app)
        try detail(expected, in: app, full: true)
        capture("live-owner-relogin-snapshot", app)
    }

    /// Negative control. The host must verify the dedicated session, closed
    /// budget and original receipt, then read back every ID after the test.
    @MainActor
    func testExplicitHistoryReanalysisWhileAIDisabled() throws {
        try XCTSkipUnless(env("FITMATCH_REAL_UI") == "1" &&
                          env("FITMATCH_QA_DISABLED_REANALYSIS") == "1")
        let request = try XCTUnwrap(UUID(uuidString: env("FITMATCH_QA_DISABLED_REQUEST") ?? ""))
        let name = try XCTUnwrap(env("FITMATCH_QA_DISABLED_PRODUCT"))
        let sizes = try XCTUnwrap(env("FITMATCH_QA_DISABLED_SIZES")).components(separatedBy: "|")
        XCTAssertFalse(name.isEmpty)
        XCTAssertTrue(sizes.count > 1 && sizes.allSatisfy { !$0.isEmpty })
        let app = launch()
        defer { app.terminate() }
        try ready(app)
        try openHistory(app)
        let rows = app.buttons.matching(identifier: "history.fit." + request.uuidString)
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 35))
        XCTAssertEqual(rows.count, 1)
        XCTAssertFalse(rows.firstMatch.label.contains("임시"))
        rows.firstMatch.tap()
        let detail = app.navigationBars["비교 당시 결과"]
        func verifyMeasurementsOnly() {
            XCTAssertTrue(app.staticTexts["fitDecision.measurements"].waitForExistence(timeout: 90))
            XCTAssertEqual(app.staticTexts["fitDecision.title"].label, "실측 비교")
            XCTAssertEqual(app.staticTexts["fitDecision.status"].label, "지금은 AI 분석을 사용할 수 없어요.")
            XCTAssertFalse(app.staticTexts["fitDecision.source"].exists)
            XCTAssertFalse(app.staticTexts["fitDecision.alternative"].exists)
            XCTAssertTrue(contains(name, in: app).exists)
            for size in sizes { XCTAssertTrue(app.buttons["fitDecision.size." + size].exists) }
        }
        XCTAssertTrue(detail.waitForExistence(timeout: 15))
        verifyMeasurementsOnly()
        let reanalyze = app.buttons["fitDecision.reanalyze"]
        try reveal(reanalyze, in: app)
        reanalyze.tap()
        let close = app.buttons["fitDecision.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 100))
        verifyMeasurementsOnly()
        capture("live-reanalysis-disabled", app)
        close.tap()
        XCTAssertTrue(detail.waitForExistence(timeout: 20))
        verifyMeasurementsOnly()
        try backFromDetail(app)
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 12))
        XCTAssertEqual(rows.count, 1)
    }

    /// Read-only regression. A short result can fit visually while the last
    /// action on a longer result remains under the fixed tab bar.
    @MainActor
    func testSavedReanalysisButtonClearsTabBarWithoutSubmitting() throws {
        let expected = try manifest()
        let large = env("FITMATCH_REAL_UI_LARGE_TEXT") == "1"
        let app = launch(largeText: large)
        defer { app.terminate() }
        try ready(app)
        try openHistory(app)
        try openRow(expected, in: app)
        XCTAssertTrue(app.navigationBars["비교 당시 결과"].waitForExistence(timeout: 12))
        XCTAssertEqual(app.staticTexts["fitDecision.title"].label, expected.title)
        let button = app.buttons["fitDecision.reanalyze"]
        try reveal(button, in: app)
        XCTAssertTrue(button.isEnabled && button.isHittable)
        XCTAssertTrue(button.label.contains("다시 분석하기"))
        let tabs = app.buttons["기록"]
        if tabs.exists && tabs.isHittable {
            XCTAssertLessThanOrEqual(button.frame.maxY, tabs.frame.minY)
        }
        capture(large ? "reanalysis-visible-large" : "reanalysis-visible", app)
    }

    /// Separately opted in. The host compares the one new row and model usage
    /// with its baseline after the app requests a fresh analysis explicitly.
    @MainActor
    func testExplicitHistoryReanalysisPreservesOriginalRecord() throws {
        let expected = try manifest()
        try XCTSkipUnless(env("FITMATCH_REAL_UI_ALLOW_REANALYSIS") == "1")
        let app = launch()
        defer { app.terminate() }
        try ready(app)
        try openHistory(app)
        try openRow(expected, in: app)
        try detail(expected, in: app, full: false)

        let previousGeneration = app.navigationBars["비교 당시 결과"]
        XCTAssertTrue(previousGeneration.exists)
        let button = app.buttons["fitDecision.reanalyze"]
        try reveal(button, in: app)
        button.tap()
        let sheet = app.buttons["fitDecision.close"]
        let consent = app.alerts.buttons["동의하고 AI 추천 켜기"].firstMatch
        try waitForEither(sheet, consent, timeout: 100)
        if consent.exists {
            guard env("FITMATCH_REAL_UI_ALLOW_CONSENT") == "1" else {
                throw XCTSkip("Consent approval has not been separately authorized.")
            }
            consent.tap()
        }
        XCTAssertTrue(sheet.waitForExistence(timeout: 90))
        // A sheet already has a close button while it is loading. The saved
        // detail underneath can still expose its own source and title to AX.
        let ready = NSPredicate { _, _ in
            guard sheet.isHittable,
                  !app.progressIndicators.firstMatch.exists else { return false }
            let sources = app.staticTexts.matching(identifier: "fitDecision.source")
            let titles = app.staticTexts.matching(identifier: "fitDecision.title")
            return sources.allElementsBoundByIndex.contains {
                $0.isHittable && $0.label == "OpenAI 판단" && $0.frame.minY > sheet.frame.maxY
            } && titles.allElementsBoundByIndex.contains {
                $0.isHittable && !$0.label.isEmpty && $0.frame.minY > sheet.frame.maxY
            }
        }
        let rendered = XCTNSPredicateExpectation(predicate: ready, object: nil)
        guard XCTWaiter.wait(for: [rendered], timeout: 100) == .completed else {
            capture("live-reanalysis-not-ready", app)
            return XCTFail("The new AI result did not become visible in the foreground sheet.")
        }
        capture("live-explicit-reanalysis", app)
        sheet.tap()
        XCTAssertTrue(previousGeneration.waitForExistence(timeout: 20))
        try detail(expected, in: app, full: false)
        try backFromDetail(app)
        XCTAssertEqual(app.buttons.matching(identifier: expected.historyID).count, 1)
    }

    @MainActor
    func testNormalAppLogoutReturnsToLogin() throws {
        _ = try manifest()
        let app = launch()
        defer { app.terminate() }
        try ready(app)
        let my = app.buttons["내 정보"].firstMatch
        XCTAssertTrue(my.waitForExistence(timeout: 14))
        my.tap()
        let logout = app.buttons["로그아웃"].firstMatch
        try reveal(logout, in: app)
        logout.tap()
        let confirmation = app.alerts.buttons["로그아웃"].firstMatch
        if confirmation.exists { confirmation.tap() }
        XCTAssertTrue(app.staticTexts["FIT MATCH"].waitForExistence(timeout: 30))
        XCTAssertFalse(app.buttons["새 작업"].exists)
    }

    @MainActor
    func testOtherDedicatedAccountSeesOnlyItsOwnHistory() throws {
        let expected = try manifest()
        let observer = try XCTUnwrap(expected.observerRecordIDs, "Authenticate the other dedicated account before this stage.")
        let app = launch()
        defer { app.terminate() }
        try ready(app)
        if observer.isEmpty {
            XCTAssertTrue(app.buttons["새 작업"].exists)
        }
        XCTAssertFalse(app.buttons[expected.homeID].exists)
        try openHistory(app)
        if let observerID = observer.first {
            let ownRow = app.buttons["history.fit." + observerID.uuidString]
            try reveal(ownRow, in: app, verticalAttempts: 9)
            XCTAssertTrue(ownRow.exists)
        } else {
            let empty = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "아직 비교한 상품이 없어요")).firstMatch
            XCTAssertTrue(empty.waitForExistence(timeout: 35), "An empty dedicated account must show confirmed empty history.")
        }
        for id in expected.ownerRecordIDs {
            XCTAssertFalse(app.buttons["history.fit." + id.uuidString].exists)
        }
        capture("live-other-dedicated-account-history", app)
    }

    /// This optional test is a new analysis and may use OpenAI. It is separate
    /// from the replay run and never saves a purchased-garment registration.
    @MainActor
    func testAuthorizedInitialProductAndPurchaseEntryWithoutCommit() throws {
        let expected = try manifest()
        try XCTSkipUnless(env("FITMATCH_REAL_UI_ALLOW_ANALYSIS") == "1")
        let rawURL = try XCTUnwrap(env("FITMATCH_REAL_UI_OFFICIAL_URL"))
        let url = try XCTUnwrap(URLComponents(string: rawURL))
        guard url.scheme == "https", url.host == "www.uniqlo.com",
              url.path.hasPrefix("/kr/ko/products/E492561-"),
              url.queryItems?.filter({ $0.name == "colorDisplayCode" }).map(\.value) == ["19"] else {
            XCTFail("Only the authorized public E492561 color 19 product URL is permitted.")
            return
        }
        let app = launch()
        defer { app.terminate() }
        try ready(app)
        app.buttons["새 작업"].tap()
        let compare = app.buttons["상품 비교"].firstMatch
        XCTAssertTrue(compare.waitForExistence(timeout: 12))
        compare.tap()
        let text = app.textFields["상품 URL을 붙여넣어 주세요"]
        XCTAssertTrue(text.waitForExistence(timeout: 12))
        text.tap()
        text.typeText(rawURL)
        app.buttons["내 사이즈 찾기"].tap()

        let title = app.staticTexts["fitDecision.title"]
        let consent = app.alerts.buttons["동의하고 AI 추천 켜기"].firstMatch
        try waitForEither(title, consent, timeout: 90)
        if consent.exists {
            guard env("FITMATCH_REAL_UI_ALLOW_CONSENT") == "1" else {
                throw XCTSkip("Consent approval has not been separately authorized.")
            }
            consent.tap()
        }
        XCTAssertTrue(title.waitForExistence(timeout: 90))
        XCTAssertTrue(app.staticTexts["fitDecision.source"].exists, "This optional stage requires an actual AI decision.")
        XCTAssertTrue(contains(expected.productName, in: app).exists)
        // This is another authorized request. Verify its own server row, since
        // the model may choose a different valid result than the earlier run.
        capture("live-initial-analysis", app)

        let purchase = app.buttons["fitGuide.purchase"]
        try reveal(purchase, in: app)
        purchase.tap()
        let action = app.buttons["closet.confirmAction"].firstMatch
        let selector = app.buttons["closet.sizeSelector"].firstMatch
        try waitForEither(action, selector, timeout: 25)
        capture("live-purchase-entry-without-registration", app)
    }

    /// Run after the host verifies the dedicated, empty observer account.
    /// Registers a QA closet item only. Never open the retailer checkout.
    @MainActor
    func testEmptyWardrobeFavoriteAndPurchaseRegistration() throws {
        let expected = try manifest()
        try XCTSkipUnless(env("FITMATCH_REAL_UI_QA_PURCHASE") == "1")
        XCTAssertEqual(expected.observerRecordIDs, [])
        let app = launch()
        defer { app.terminate() }
        try ready(app)
        XCTAssertFalse(app.buttons[expected.homeID].exists)
        app.buttons["내 옷장"].tap()
        XCTAssertTrue(contains("아직 등록된 옷이 없어요", in: app).waitForExistence(timeout: 20))
        app.buttons["새 작업"].tap()
        app.buttons["상품 비교"].tap()
        let field = app.textFields["상품 URL을 붙여넣어 주세요"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("https://www.uniqlo.com/kr/ko/products/E492561-000/00?colorDisplayCode=19")
        app.buttons["내 사이즈 찾기"].tap()
        let purchase = app.buttons["fitGuide.purchase"]
        XCTAssertTrue(purchase.waitForExistence(timeout: 85))
        XCTAssertTrue(contains(expected.productName, in: app).waitForExistence(timeout: 15))
        XCTAssertFalse(app.staticTexts["fitDecision.source"].exists)
        let add = app.buttons["관심 등록"]
        let remove = app.buttons["관심 해제"]
        XCTAssertTrue(add.waitForExistence(timeout: 8))
        add.tap()
        XCTAssertTrue(remove.waitForExistence(timeout: 8))
        capture("live-favorite", app)
        remove.tap()
        XCTAssertTrue(add.waitForExistence(timeout: 8))
        purchase.tap()
        let save = app.buttons["closet.confirmAction"]
        XCTAssertTrue(save.waitForExistence(timeout: 20))
        XCTAssertFalse(save.isEnabled)
        let sizes = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH 'closet.purchaseSize.' AND label IN %@", ["XXL", "더블 엑스라지"]))
        XCTAssertTrue(sizes.firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(sizes.count, 1)
        XCTAssertFalse(sizes.element.isSelected)
        sizes.element.tap()
        XCTAssertTrue(sizes.element.wait(for: \.isSelected, toEqual: true, timeout: 8))
        XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 12))
        save.tap()
        XCTAssertTrue(app.staticTexts["closet.purchaseSuccess"].waitForExistence(timeout: 45))
        capture("live-closet-receipt", app)
        app.buttons["closet.purchaseOpenCloset"].tap()
        let product = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", expected.productName))
        XCTAssertTrue(product.firstMatch.waitForExistence(timeout: 20))
        XCTAssertEqual(product.count, 1)
    }

    @MainActor
    func testDedicatedPurchasedItemFeedbackAndRelaunch() throws {
        let expected = try manifest()
        try XCTSkipUnless(env("FITMATCH_REAL_UI_QA_PURCHASE") == "1")
        XCTAssertEqual(expected.observerRecordIDs, [])
        let app = launch()
        defer { app.terminate() }
        func openPurchasedItem() throws {
            try ready(app)
            XCTAssertFalse(app.buttons[expected.homeID].exists)
            app.buttons["내 옷장"].tap()
            let product = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", expected.productName))
            XCTAssertTrue(product.firstMatch.waitForExistence(timeout: 20))
            XCTAssertEqual(product.count, 1)
            product.element.tap()
            XCTAssertTrue(app.buttons["closet.wear.edit"].waitForExistence(timeout: 12))
        }
        try openPurchasedItem()
        let edit = app.buttons["closet.wear.edit"]
        try reveal(edit, in: app)
        XCTAssertEqual(edit.label, "기록하기")
        edit.tap()
        let comfort = app.buttons["fitmatch-wear-comfort"]
        XCTAssertTrue(comfort.waitForExistence(timeout: 10))
        comfort.tap()
        app.buttons["잘 맞아요"].tap()
        app.buttons["fitmatch-wear-fit"].tap()
        app.buttons["정핏"].tap()
        app.buttons["저장"].tap()
        XCTAssertTrue(edit.wait(for: \.label, toEqual: "수정", timeout: 35))
        app.terminate()
        app.launch()
        try openPurchasedItem()
        try reveal(edit, in: app)
        XCTAssertEqual(edit.label, "수정")
        XCTAssertTrue(contains("잘 맞아요", in: app).exists)
        XCTAssertTrue(contains("정핏", in: app).exists)
        capture("live-wear-saved", app)
        app.terminate()
        app.launch()
        try ready(app)
        app.buttons["추천"].tap()
        XCTAssertTrue(app.staticTexts["추천"].waitForExistence(timeout: 15))
        capture("live-recommend-tab", app)
    }

    private func env(_ key: String) -> String? {
        let values = ProcessInfo.processInfo.environment
        return values[key] ?? values["TEST_RUNNER_" + key]
    }

    private func manifest() throws -> Manifest {
        try XCTSkipUnless(env("FITMATCH_REAL_UI") == "1")
        guard let path = env("FITMATCH_REAL_UI_MANIFEST"), ["/private/tmp/fit-real.", "/private/tmp/fit-hard."].contains(where: path.hasPrefix),
              !path.split(separator: "/").contains("..") else {
            throw XCTSkip("The protected verified read-back manifest is required.")
        }
        do { return try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: URL(fileURLWithPath: path))) }
        catch { throw XCTSkip("The verified read-back manifest has not been produced.") }
    }

    @MainActor
    private func launch(largeText: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "com.ljy4337.fitmatch.qa")
        app.launchEnvironment = [:]
        app.launchArguments = ["-AppleLanguages", "(ko)", "-AppleLocale", "ko_KR"]
        if largeText {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        }
        app.launch()
        return app
    }

    @MainActor
    private func ready(_ app: XCUIApplication) throws {
        let home = app.buttons["새 작업"]
        let next = app.buttons["onboarding.next"]
        try waitForEither(home, next, timeout: 35)
        for _ in 0..<4 where next.exists && !home.exists { next.tap() }
        XCTAssertTrue(home.waitForExistence(timeout: 25), "A normal authenticated QA session is required.")
    }

    @MainActor
    private func openHistory(_ app: XCUIApplication) throws {
        let tab = app.buttons["기록"]
        XCTAssertTrue(tab.waitForExistence(timeout: 12))
        tab.tap()
        XCTAssertTrue(app.staticTexts["비교 기록"].waitForExistence(timeout: 12))
    }

    @MainActor
    private func openRow(_ expected: Manifest, in app: XCUIApplication) throws {
        let rows = app.buttons.matching(identifier: expected.historyID)
        let row = rows.firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 35), "The exact request ID must be present in real history.")
        XCTAssertEqual(rows.count, 1)
        XCTAssertTrue(row.label.contains(expected.summary))
        XCTAssertFalse(row.label.contains("임시"))
        if let color = expected.color { XCTAssertTrue(row.label.contains(color)) }
        if let primary = expected.primary { XCTAssertTrue(row.label.contains(primary)) }
        // Lazy grids can expose the next row to accessibility before its
        // center has cleared the pinned tabs. Use a bounded scroll, then
        // confirm the same server request remains unique before tapping it.
        for _ in 0..<8 where !isVisible(row, in: app) {
            let center = app.frame.midY
            let distance = max(-0.36, min(0.36, (row.frame.midY - center) / app.frame.height))
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.48, dy: 0.5 + distance / 2))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.48, dy: 0.5 - distance / 2))
            start.press(forDuration: 0.08, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.25)
        }
        XCTAssertTrue(isVisible(row, in: app))
        XCTAssertEqual(rows.count, 1)
        row.tap()
    }

    @MainActor
    private func detail(_ expected: Manifest, in app: XCUIApplication, full: Bool) throws {
        XCTAssertTrue(app.navigationBars["비교 당시 결과"].waitForExistence(timeout: 12))
        let title = app.staticTexts["fitDecision.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        XCTAssertEqual(title.label, expected.title)
        XCTAssertEqual(app.staticTexts["fitDecision.source"].label, expected.source)
        XCTAssertTrue(contains(expected.productName, in: app).exists)
        if let color = expected.color {
            XCTAssertTrue(contains(color, in: app).exists)
        }
        let alternative = app.staticTexts["fitDecision.alternative"]
        if let label = expected.alternative {
            XCTAssertEqual(alternative.label, "대안 · " + label)
        } else {
            XCTAssertFalse(alternative.exists)
        }
        let initial = try XCTUnwrap(expected.primary ?? expected.previewOptions.first)
        XCTAssertEqual(app.staticTexts["fitDecision.measurements"].label, initial + " 사이즈 실측")
        if !full { return }

        let more = app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@",
                                                    "fitDecision.moreEvidence", "추가 근거와 주의점")).firstMatch
        let hasMore = expected.reasonLines.count > 2 || expected.riskLines.count > 1 || expected.uncertaintyLines.count > 1
        if hasMore {
            try reveal(more, in: app)
            more.tap()
        }
        var evidence = expected.reasonLines + expected.riskLines + expected.uncertaintyLines + expected.alternativeLines
        if let missing = expected.missingEvidenceLine { evidence.append(missing) }
        if let guidance = expected.guidance { evidence.append(guidance) }
        for line in Set(evidence) {
            XCTAssertTrue(contains(line, in: app).waitForExistence(timeout: 8), "The exact stored reason, caveat or alternative must be available.")
        }
        if !expected.holdEvidenceLines.isEmpty {
            let held = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "사이즈별로 확인한 차이")).firstMatch
            try reveal(held, in: app)
            held.tap()
            for line in Set(expected.holdEvidenceLines) {
                XCTAssertTrue(contains(line, in: app).waitForExistence(timeout: 8))
            }
        }
        let measurements = app.staticTexts["fitDecision.measurements"]
        try reveal(measurements, in: app)
        for line in expected.measurements[initial] ?? [] {
            XCTAssertTrue(contains(line, in: app).waitForExistence(timeout: 8), "A saved target measurement or signed difference is missing.")
        }
        if let originals = expected.originalMeasurements[initial], !originals.isEmpty {
            let disclosure = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "쇼핑몰 원본 실측")).firstMatch
            try reveal(disclosure, in: app)
            disclosure.tap()
            for line in originals { XCTAssertTrue(contains(line, in: app).waitForExistence(timeout: 8)) }
            capture("live-saved-original-measurements", app)
        }
    }

    @MainActor
    private func openChart(_ expected: Manifest, in app: XCUIApplication) throws {
        let chart = app.buttons["fitDecision.allMeasurements"]
        try reveal(chart, in: app)
        chart.tap()
        XCTAssertTrue(app.navigationBars["전체 실측표"].waitForExistence(timeout: 10))
        for size in expected.previewOptions {
            let header = app.staticTexts[size].firstMatch
            try reveal(header, in: app, verticalAttempts: 12)
        }
        capture("live-read-only-size-table", app)
        app.navigationBars["전체 실측표"].buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["비교 당시 결과"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["fitDecision.title"].label, expected.title)
    }

    @MainActor
    private func openReadOnlyGarmentDetail(_ expected: Manifest, in app: XCUIApplication) throws {
        let owned = app.buttons.matching(NSPredicate(format: "identifier == %@ OR label CONTAINS %@",
            "fitDecision.garments", "비교에 사용한 내 옷")).firstMatch
        try reveal(owned, in: app)
        owned.tap()
        let garmentLabel = try XCTUnwrap(expected.firstGarmentLabel, "The actual E492561 analysis must cite a test-closet garment.")
        let garment = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", garmentLabel)).firstMatch
        // SwiftUI may report a newly expanded row behind the fixed tabs as hittable.
        // Reveal the bottom of the scroll content before tapping that child.
        app.swipeUp()
        try reveal(garment, in: app)
        let tabs = app.buttons["기록"]
        if tabs.exists {
            XCTAssertLessThan(garment.frame.midY, tabs.frame.minY)
        }
        garment.tap()
        if let value = expected.firstGarmentMeasure {
            let measurement = contains("내 옷 " + value, in: app)
            try reveal(measurement, in: app)
            XCTAssertTrue(measurement.exists)
        }
        XCTAssertTrue(app.navigationBars["비교 당시 결과"].exists)
        capture("live-read-only-wardrobe-evidence", app)
    }

    @MainActor
    private func backFromDetail(_ app: XCUIApplication) throws {
        let close = app.navigationBars["비교 당시 결과"].buttons.firstMatch
        try reveal(close, in: app)
        close.tap()
    }

    private func previewPair(_ expected: Manifest) -> [String] {
        let others = expected.previewOptions.filter { $0 != expected.primary }
        if others.contains("XL"), others.contains("3XL") { return ["XL", "3XL"] }
        let options = others.count >= 2 ? others : expected.previewOptions
        return Array(options.prefix(2))
    }

    @MainActor
    private func revealSize(_ button: XCUIElement, near labels: [String], in app: XCUIApplication) throws {
        let heading = app.staticTexts["fitDecision.measurements"]
        try reveal(heading, in: app)
        for _ in 0..<4 where !isVisible(button, in: app) {
            let visible = labels.lazy.map { app.buttons["fitDecision.size." + $0] }
                .first { isVisible($0, in: app) }
            let strip = visible?.frame.midY ?? max(app.frame.minY + 80, heading.frame.midY - 47)
            let y = (strip - app.frame.minY) / max(app.frame.height, 1)
            guard y > 0.10, y < 0.90 else { break }
            let targetX = button.exists ? button.frame.midX : app.frame.maxX + 1
            let towardsRight = targetX >= app.frame.midX
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: towardsRight ? 0.83 : 0.20, dy: y))
            let to = app.coordinate(withNormalizedOffset: CGVector(dx: towardsRight ? 0.20 : 0.83, dy: y))
            from.press(forDuration: 0.08, thenDragTo: to)
        }
        XCTAssertTrue(isVisible(button, in: app), "The stored size option must be selectable.")
    }

    @MainActor
    private func reveal(_ element: XCUIElement, in app: XCUIApplication, verticalAttempts: Int = 8) throws {
        for i in 0..<verticalAttempts {
            if isVisible(element, in: app) { return }
            if element.exists && !element.frame.isEmpty {
                if element.frame.midY < app.frame.midY { app.swipeDown() } else { app.swipeUp() }
            } else if i < verticalAttempts / 2 {
                app.swipeUp()
            } else {
                app.swipeDown()
            }
        }
        XCTAssertTrue(isVisible(element, in: app), "The required element must be visible.")
    }

    @MainActor
    private func isVisible(_ item: XCUIElement, in app: XCUIApplication) -> Bool {
        guard item.exists, item.isHittable else { return false }
        let bounds = app.frame
        let frame = item.frame
        guard !frame.isEmpty, bounds.contains(frame.midpoint) else { return false }
        // SwiftUI reports a hit even below the fixed tabs, inside the home
        // indicator inset. Scroll the control above the tabs before tapping.
        let tabs = app.buttons["기록"]
        if frame.midY > bounds.midY, tabs.exists, tabs.isHittable {
            return frame.maxY <= tabs.frame.minY
        }
        return true
    }

    @MainActor
    private func contains(_ fragment: String, in app: XCUIApplication) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", fragment)).firstMatch
    }

    @MainActor
    private func waitForEither(_ first: XCUIElement, _ second: XCUIElement, timeout: TimeInterval) throws {
        let any = NSPredicate { _, _ in first.exists || second.exists }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: any, object: nil)],
                                      timeout: timeout), .completed)
    }

    @MainActor
    private func capture(_ name: String, _ app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}

private extension CGRect {
    var midpoint: CGPoint { CGPoint(x: midX, y: midY) }
}
#endif
