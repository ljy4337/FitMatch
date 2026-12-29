import XCTest

final class PersonalSizeUITests: XCTestCase {
    #if targetEnvironment(simulator)
    @MainActor
    func testDifferentFitsAskOnceThenAlwaysShowOneSize() throws {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "com.ljy4337.fitmatch.qa")
        app.launchArguments = ["-fitmatchUITesting", "-fitmatchUITestOwnedHistory", "-qaPurchasePreview",
                               "-FitMatch.hasCompletedOnboarding", "YES"]
        let small = UUID().uuidString, large = UUID().uuidString
        let a = UUID().uuidString, b = UUID().uuidString
        func facts(_ width: Int, _ length: Int) -> String {
            """
            [{"code":"chest_width","unit":"cm","basis":"chest_pit_to_pit","mode":"CANONICAL","weight":1.5,"target":52,"owned":\(width),"size_id":"\(small)"},
             {"code":"back_length","unit":"cm","basis":"back_neck_to_hem","mode":"CANONICAL","weight":0.8,"target":68,"owned":\(length),"size_id":"\(small)"},
             {"code":"chest_width","unit":"cm","basis":"chest_pit_to_pit","mode":"CANONICAL","weight":1.5,"target":60,"owned":\(width),"size_id":"\(large)"},
             {"code":"back_length","unit":"cm","basis":"back_neck_to_hem","mode":"CANONICAL","weight":0.8,"target":72,"owned":\(length),"size_id":"\(large)"}]
            """
        }
        app.launchEnvironment["FITMATCH_UI_TEST_PERSONAL_SIZE_HISTORY"] = """
        [{"owner_id":"UI_TEST_OWNER","request_id":"\(UUID())","product_id":"\(UUID())",
          "variant_id":"\(UUID())","product_name":"코튼 오버셔츠","group_code":"A",
          "policy":"personal-size-v1","created_at":"2026-12-28",
          "sizes":[{"id":"\(small)","label":"M"},{"id":"\(large)","label":"XL"}],
          "status":"mixed_fit","used_ids":["\(a)","\(b)"],"excluded":[],"results":[],
          "garments":[{"id":"\(a)","name":"린넨 셔츠","size":"M","fit":"regular","comfort":"good","measurements":\(facts(52,68))},
                      {"id":"\(b)","name":"코튼 셔츠","size":"XL","fit":"over","comfort":"good","measurements":\(facts(60,72))}]}]
        """
        app.launch()
        defer { app.terminate() }
        func tap(_ button: XCUIElement) {
            XCTAssertTrue(button.waitForExistence(timeout: 15))
            button.tap()
        }
        // Wait for the home content as well as the in-memory session.
        // A tab can exist in the hierarchy while the initial splash is covering it.
        let home = app.buttons["새 작업"]
        XCTAssertTrue(home.waitForExistence(timeout: 25))
        let history = app.buttons["기록"]
        let entry = app.buttons["사이즈 추천 기록"]
        tap(history)
        if !entry.waitForExistence(timeout: 4), home.exists { tap(history) }
        tap(entry)
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "코튼 오버셔츠")).firstMatch)
        let buttons = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "shopping-size-answer-"))
        XCTAssertTrue(buttons.firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(buttons.count, 2)
        func capture(_ id: String) {
            let image = XCTAttachment(screenshot: app.screenshot())
            image.name = id
            image.lifetime = .keepAlways
            add(image)
        }
        capture("one-question")
        tap(app.buttons["shopping-size-answer-" + large])
        let heading = app.staticTexts["personal-size-decision"]
        XCTAssertTrue(heading.waitForExistence(timeout: 8))
        XCTAssertEqual(heading.label, "XL 사이즈를 추천해요")
        XCTAssertEqual(buttons.count, 0)
        capture("one-answer")
        tap(app.descendants(matching: .any).matching(identifier: "personal-size-evidence").firstMatch)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "코튼 셔츠")).firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(buttons.count, 0)
        XCTAssertEqual(heading.label, "XL 사이즈를 추천해요")
    }

    #endif
    @MainActor
    func testClosetFeedbackAndHistoryEntry() throws {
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
        XCTAssertTrue(app.buttons["기록"].waitForExistence(timeout: 12))
        app.buttons["기록"].tap()
        XCTAssertTrue(app.buttons["사이즈 추천 기록"].waitForExistence(timeout: 5))
        capture("separate-history")
        app.buttons["내 옷장"].tap()
        let analysis = app.buttons["qa.style.closet"].firstMatch
        XCTAssertTrue(analysis.waitForExistence(timeout: 5))
        analysis.tap()
        let feedbackButton = app.buttons["qa.style.edit"]
        XCTAssertTrue(feedbackButton.waitForExistence(timeout: 5))
        capture("closet-feedback")
        feedbackButton.tap()
        let garment = app.descendants(matching: .any).matching(identifier: "fitmatch-wear-item").firstMatch
        XCTAssertTrue(garment.waitForExistence(timeout: 6))
        garment.tap()
        let comfort = app.buttons["fitmatch-wear-comfort"]
        XCTAssertTrue(comfort.waitForExistence(timeout: 4))
        comfort.tap()
        XCTAssertTrue(app.buttons["잘 맞아요"].waitForExistence(timeout: 4))
        app.buttons["잘 맞아요"].tap()
        app.buttons["fitmatch-wear-fit"].tap()
        XCTAssertTrue(app.buttons["오버핏"].waitForExistence(timeout: 4))
        app.buttons["오버핏"].tap()
        XCTAssertTrue(app.buttons["저장"].waitForExistence(timeout: 4))
        capture("good-and-oversize")
        XCTAssertTrue(app.buttons["저장"].isEnabled)
    }

    @MainActor
    func testReferenceDecisionInHistoryAndSeparateSizeEvidence() throws {
        try openReferenceFixture(preview: false)
    }

    @MainActor
    func testPurchasePreviewUsesFrozenSizeAndReturnsToOriginal() throws {
        try openReferenceFixture(preview: true)
    }

    @MainActor
    private func openReferenceFixture(preview: Bool) throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-fitmatchUITesting", "-fitmatchUITestOwnedHistory",
                               "-FitMatch.hasCompletedOnboarding", "YES"]
        if preview { app.launchArguments.append("-qaPurchasePreview") }
        let smallerID = UUID().uuidString
        let selectedID = UUID().uuidString
        let itemIDs = [UUID().uuidString, UUID().uuidString]
        let measurements = """
        [{"code":"chest_width","unit":"cm","basis":"chest_pit_to_pit","mode":"CANONICAL",
          "weight":1.5,"target":70,"owned":70,"size_id":"\(selectedID)"},
         {"code":"back_length","unit":"cm","basis":"back_neck_to_hem","mode":"CANONICAL",
          "weight":0.8,"target":71.5,"owned":73.5,"size_id":"\(selectedID)"}]
        """
        let smallerMeasurements = measurements.replacingOccurrences(of: selectedID, with: smallerID)
            .replacingOccurrences(of: #""target":70"#, with: #""target":66"#)
            .replacingOccurrences(of: #""target":71.5"#, with: #""target":69.5"#)
        let facts = preview ? String(measurements.dropLast()) + "," + String(smallerMeasurements.dropFirst()) : measurements
        let smallerSize = preview ? #"{"id":"\#(smallerID)","label":"L"},"# : ""
        let smallerResult = preview ? """
        {"size_id":"\(smallerID)","label":"L","score":80,"ranking":2,"distance":4,
        "metrics":[{"code":"chest_width","basis":"chest_pit_to_pit","lo":70,"hi":70,"weight":1.5,
        "target":66,"center":70,"points":80,"delta":-4,"warning":false,"step":4},
        {"code":"back_length","basis":"back_neck_to_hem","lo":73.5,"hi":73.5,"weight":0.8,
        "target":69.5,"center":73.5,"points":80,"delta":-4,"warning":true,"step":2}]},
        """ : ""
        app.launchEnvironment["FITMATCH_UI_TEST_PERSONAL_SIZE_HISTORY"] = """
        [{"owner_id":"UI_TEST_OWNER","request_id":"\(UUID())","product_id":"\(UUID())",
          "variant_id":"\(UUID())","product_name":"합성 다운재킷","color":"19",
          "group_code":"B","policy":"personal-size-v1","created_at":"2026-12-23",
          "sizes":[\(smallerSize){"id":"\(selectedID)","label":"XL"}],
          "status":"reference","used_ids":["\(itemIDs[0])","\(itemIDs[1])"],"excluded":[],
          "garments":[{"id":"\(itemIDs[0])","name":"다운 파카","size":"L","measurements":\(facts)},
                      {"id":"\(itemIDs[1])","name":"데님 재킷","size":"XL","measurements":\(facts)}],
          "selected_size_id":"\(selectedID)",
          "matches":[{"id":"\(itemIDs[0])","size_id":"\(selectedID)","distance":0.6956521739130435}],
          "results":[\(smallerResult){"size_id":"\(selectedID)","label":"XL","score":97,"ranking":1,"distance":0.6956521739130435,
            "metrics":[{"code":"chest_width","basis":"chest_pit_to_pit","lo":70,"hi":70,"weight":1.5,
              "target":70,"center":70,"points":100,"delta":0,"warning":false,"step":4},
             {"code":"back_length","basis":"back_neck_to_hem","lo":73.5,"hi":73.5,"weight":0.8,
              "target":71.5,"center":73.5,"points":90,"delta":-2,"warning":false,"step":2}]}]}]
        """
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["기록"].waitForExistence(timeout: 12))
        XCTAssertFalse(app.buttons["home.latestPersonalSize"].exists)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "합성 다운재킷")).firstMatch.exists)
        app.buttons["기록"].tap()
        let entry = app.buttons["사이즈 추천 기록"]
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        entry.tap()
        if !preview {
            let saved = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "합성 다운재킷")).firstMatch
            XCTAssertTrue(saved.waitForExistence(timeout: 5))
            saved.tap()
            let recommending = app.navigationBars["추천 당시의 결과"]
            XCTAssertTrue(recommending.waitForExistence(timeout: 5))
            XCTAssertEqual(app.staticTexts["personal-size-decision"].label, "참고 사이즈 XL")
            let edits = app.buttons.matching(identifier: "purchase.feedback.edit")
            XCTAssertTrue(edits.firstMatch.waitForExistence(timeout: 5))
            XCTAssertEqual(edits.count, 1)
            if !edits.firstMatch.isHittable { app.swipeUp() }
            edits.firstMatch.tap()
            let save = app.buttons["purchase.feedback.save"]
            XCTAssertTrue(save.waitForExistence(timeout: 4))
            XCTAssertFalse(save.isEnabled)
            let choice = app.buttons["purchase.feedback.size"]
            if !choice.isHittable { app.swipeUp() }
            choice.tap()
            app.buttons["XL"].firstMatch.tap()
            XCTAssertFalse(save.isEnabled)
            app.segmentedControls.firstMatch.buttons["잘 맞아요"].tap()
            XCTAssertTrue(save.isEnabled)
            save.tap()
            let recorded = app.staticTexts["purchase.feedback.saved"]
            XCTAssertTrue(recorded.waitForExistence(timeout: 5))
            XCTAssertTrue(recorded.label.contains("XL") && recorded.label.contains("잘 맞아요"))
            let feedbackShot = XCTAttachment(screenshot: app.screenshot())
            feedbackShot.name = "qa27-purchase-feedback"
            feedbackShot.lifetime = .keepAlways
            add(feedbackShot)
            recommending.buttons.firstMatch.tap()
        }
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "합성 다운재킷")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.label.contains("참고 사이즈 XL"))
        row.tap()
        let verdict = app.staticTexts["personal-size-decision"]
        XCTAssertTrue(verdict.waitForExistence(timeout: 5))
        if preview {
            XCTAssertEqual(verdict.label, "XL 사이즈를 추천해요")
            func tap(_ id: String) {
                let target = app.buttons[id].firstMatch
                XCTAssertTrue(target.waitForExistence(timeout: 5), id)
                target.tap()
            }
            tap("preview-axis-chest_width")
            tap("한 사이즈 작게")
            XCTAssertTrue(app.staticTexts["추천은 XL"].waitForExistence(timeout: 4))
            // The original card stays mounted behind the sheet. Only tap the exposed menu.
            let menus = app.buttons.matching(identifier: "personal-size-illustration")
            try XCTUnwrap(menus.allElementsBoundByIndex.first(where: { $0.isHittable })).tap()
            tap("데님 재킷 XL")
            let changed = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "데님 재킷 XL 대비"))
            XCTAssertTrue(changed.firstMatch.waitForExistence(timeout: 5))
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "qa25-preview-interaction"
            shot.lifetime = .keepAlways
            add(shot)
            tap("전체 사이즈표")
            XCTAssertTrue(app.navigationBars["전체 사이즈표"].waitForExistence(timeout: 5))
            app.navigationBars["전체 사이즈표"].buttons.firstMatch.tap()
            let bar = app.navigationBars["사이즈 비교"]
            XCTAssertTrue(bar.waitForExistence(timeout: 5))
            bar.buttons["닫기"].tap()
            XCTAssertTrue(verdict.waitForExistence(timeout: 5))
            XCTAssertEqual(verdict.label, "XL 사이즈를 추천해요")
            XCTAssertTrue(changed.firstMatch.waitForExistence(timeout: 5))
            XCTAssertTrue(changed.firstMatch.isHittable)
            tap("personal-size-evidence")
            XCTAssertTrue(app.staticTexts["비교에 사용한 내 옷"].waitForExistence(timeout: 5))
            return
        }
        XCTAssertTrue(app.staticTexts["purchase.feedback.saved"].waitForExistence(timeout: 5))
        XCTAssertEqual(verdict.label, "참고 사이즈 XL")
        XCTAssertTrue(app.staticTexts["personal-size-fit-caution"].exists)
        XCTAssertTrue(app.staticTexts["뒷기장이 2cm 더 짧아요."].exists)

        let sizes = app.buttons["personal-size-other-sizes"]
        XCTAssertTrue(sizes.exists)
        // History shows the original garments inline, independently of the size table.
        let garment = app.staticTexts["다운 파카 L"]
        let heading = app.staticTexts["비교에 사용한 내 옷"]
        let measurement = app.staticTexts["가슴단면 70cm"]
        XCTAssertTrue(heading.exists && garment.exists)
        XCTAssertFalse(measurement.exists)
        sizes.tap()
        XCTAssertTrue(measurement.waitForExistence(timeout: 3))
        XCTAssertTrue(garment.exists && heading.exists)
        XCTAssertLessThan(measurement.frame.minY, heading.frame.minY)
        XCTAssertLessThan(heading.frame.minY, garment.frame.minY)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "qa22-reference-history"
        shot.lifetime = .keepAlways
        add(shot)
    }

}
