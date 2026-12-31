import XCTest

final class PersonalSizeUITests: XCTestCase {
    #if targetEnvironment(simulator)
    @MainActor
    func testSizeGuidePreviewAndExplicitPurchaseSelection() async throws {
        try await verifySizeGuide(noGarments: false)
    }

    @MainActor
    func testSizeGuideWithoutGarmentsShowsOnlyOriginalMeasurements() async throws {
        try await verifySizeGuide(noGarments: true)
    }

    @MainActor
    private func verifySizeGuide(noGarments: Bool) async throws {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "com.ljy4337.fitmatch.qa")
        app.launchArguments = ["-fitmatchUITesting", "-fitmatchUITestOwnedHistory", "-qaPurchasePreview",
                               "-qaSizeGuide", "-FitMatch.hasCompletedOnboarding", "YES"]
        if noGarments { app.launchArguments.append("-qaSizeGuideNoGarment") }
        let labels = ["S", "M", "L", "XL"]
        let ids = labels.map { _ in UUID().uuidString }
        let items = [UUID().uuidString, UUID().uuidString]
        let inputs = [[52,44,70], [55,46,72], [58,48,74], [61,50,76]]
        let specs = [("chest_width","chest_pit_to_pit"), ("shoulder_width","shoulder_seam_to_seam"),
                     ("back_length","back_neck_to_hem")]
        let clothes: [[String: Any]] = items.indices.map { i in
            var rows = [[String: Any]]()
            let original = i == 0 ? [54,46,73] : [56,45,73]
            for j in ids.indices {
                for k in specs.indices {
                    rows.append(["code": specs[k].0, "basis": specs[k].1, "unit": "cm", "mode": "CANONICAL",
                                 "weight": k == 0 ? 2 : 1, "target": inputs[j][k], "owned": original[k], "size_id": ids[j]])
                }
            }
            return ["id": items[i], "name": i == 0 ? "무신사" : "ZARA", "size": i == 0 ? "M" : "L",
                    "comfort": "good", "measurements": rows]
        }
        let fixture: [String: Any] = [
            "owner_id": "UI_TEST_OWNER", "request_id": UUID().uuidString, "product_id": UUID().uuidString,
            "variant_id": UUID().uuidString, "product_name": "옥스퍼드 버튼다운 셔츠", "group_code": "A",
            "created_at": "2026-12-28", "policy": "personal-size-v1", "status": "dispersed",
            "sizes": ids.indices.map { ["id": ids[$0], "label": labels[$0]] },
            "used_ids": items, "excluded": [], "results": [], "garments": clothes]
        app.launchEnvironment["FITMATCH_UI_TEST_PERSONAL_SIZE_HISTORY"] = String(
            decoding: try JSONSerialization.data(withJSONObject: [fixture]), as: UTF8.self)
        app.launch()
        defer { app.terminate() }
        func capture(_ key: String) {
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "guide-" + key
            shot.lifetime = .keepAlways
            add(shot)
        }
        func tap(_ button: XCUIElement) {
            XCTAssertTrue(button.waitForExistence(timeout: 12))
            button.tap()
        }
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "옥스퍼드 버튼다운 셔츠")).firstMatch)
        if noGarments {
            let first = app.staticTexts["fitGuide.original." + ids[0]]
            let second = app.staticTexts["fitGuide.original." + ids[1]]
            XCTAssertTrue(first.waitForExistence(timeout: 8))
            XCTAssertFalse(app.staticTexts["personal-size-decision"].exists)
            XCTAssertFalse(app.buttons["fitGuide.size." + ids[1]].isSelected)
            tap(app.buttons["fitGuide.size." + ids[1]])
            XCTAssertTrue(second.waitForExistence(timeout: 5))
            XCTAssertFalse(first.exists)
            let chest = NSPredicate(format: "label CONTAINS '55.0' OR value CONTAINS '55.0'")
            XCTAssertTrue(app.descendants(matching: .any).matching(chest).firstMatch.waitForExistence(timeout: 4))
            capture("original-M")
            tap(app.buttons["fitGuide.allOriginals"])
            XCTAssertTrue(first.waitForExistence(timeout: 5))
            tap(app.buttons["fitGuide.purchase"])
            let m = app.buttons["closet.purchaseSize." + ids[1]]
            XCTAssertTrue(m.waitForExistence(timeout: 5))
            XCTAssertFalse(m.isSelected)
            XCTAssertFalse(app.buttons["closet.confirmAction"].isEnabled)
            return
        }
        let title = app.staticTexts["personal-size-decision"]
        XCTAssertTrue(title.waitForExistence(timeout: 20), "사이즈 결과가 표시되지 않았어요.")
        XCTAssertEqual(title.label, "M 사이즈를 추천해요")
        XCTAssertFalse(app.buttons["personal-size-direct"].exists)
        XCTAssertTrue(app.buttons["fitGuide.garment." + items[0]].exists)
        XCTAssertTrue(app.buttons["fitGuide.garment." + items[1]].exists)
        capture("size-M")
        tap(app.buttons["fitGuide.size." + ids[2]])
        XCTAssertTrue(title.label.contains("L"))
        XCTAssertTrue(app.staticTexts["fitGuide.insight"].label.contains("cm"))
        capture("size-L")
        let chart = app.buttons["fitGuide.chart"]
        let footer = app.buttons["fitGuide.purchase"]
        // The inset footer can cover a chart that XCTest reports as hittable.
        if !chart.isHittable || chart.frame.maxY > footer.frame.minY { app.swipeUp() }
        XCTAssertTrue(chart.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertLessThanOrEqual(chart.frame.maxY, footer.frame.minY)
        tap(chart)
        XCTAssertTrue(app.navigationBars["사이즈별 실측"].waitForExistence(timeout: 5))
        capture("chart")
        tap(app.buttons["확인"])
        tap(app.buttons["fitGuide.purchase"])
        let save = app.buttons["closet.confirmAction"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        XCTAssertFalse(save.isEnabled)
        let m = app.buttons["closet.purchaseSize." + ids[1]]
        let l = app.buttons["closet.purchaseSize." + ids[2]]
        XCTAssertFalse(m.isSelected)
        XCTAssertFalse(l.isSelected)
        tap(l)
        XCTAssertTrue(l.isSelected)
        XCTAssertTrue(app.staticTexts["L 사이즈 실측"].waitForExistence(timeout: 5))
        XCTAssertTrue(save.isEnabled)
        XCTAssertTrue(save.label.contains("L 사이즈"))
        try await Task.sleep(for: .milliseconds(500))
        capture("purchase-L")
        tap(m)
        XCTAssertTrue(m.isSelected)
        XCTAssertFalse(l.isSelected)
        XCTAssertTrue(save.label.contains("M 사이즈"))
        tap(app.buttons["닫기"])
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertTrue(title.label.contains("L"))
    }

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
        XCTAssertTrue(app.navigationBars["사이즈 추천 기록"].waitForExistence(timeout: 25))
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
    private func openHistoryTab(in app: XCUIApplication) {
        XCTAssertTrue(app.staticTexts["내 옷장"].waitForExistence(timeout: 25))
        XCTAssertFalse(app.buttons["home.latestPersonalSize"].exists)
        let tab = app.buttons["기록"]
        XCTAssertTrue(tab.wait(for: \.isHittable, toEqual: true, timeout: 10))
        tab.tap()
        let header = app.staticTexts["비교 기록"]
        if !header.waitForExistence(timeout: 5), tab.isHittable { tab.tap() }
        XCTAssertTrue(header.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["전체 기록"].exists)
        XCTAssertFalse(app.buttons["사이즈 추천 기록"].exists)
        XCTAssertFalse(app.navigationBars["사이즈 추천 기록"].exists)
    }

    @MainActor
    func testEmptyHistoryStartsDirectComparisonWithoutPersonalHistoryEntry() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-fitmatchUITesting", "-FitMatch.hasCompletedOnboarding", "YES"]
        app.launch()
        defer { app.terminate() }
        openHistoryTab(in: app)
        XCTAssertTrue(app.staticTexts["아직 비교한 상품이 없어요."].waitForExistence(timeout: 5))
        let start = app.buttons["비교 시작"]
        XCTAssertTrue(start.isHittable)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "empty-direct-history"
        shot.lifetime = .keepAlways
        add(shot)
        start.tap()
        XCTAssertTrue(app.textFields["상품 URL을 붙여넣어 주세요"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["내 사이즈 찾기"].exists)
    }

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
        openHistoryTab(in: app)
        XCTAssertTrue(app.staticTexts["기존 비교상품"].firstMatch.waitForExistence(timeout: 5))
        capture("saved-direct-history")
        app.buttons["내 옷장"].tap()
        XCTAssertTrue(app.buttons["보기 방식 변경"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["qa.style.closet"].exists)
        let item = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "기존 상의")).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        capture("closet-without-analysis")
        item.tap()
        XCTAssertTrue(app.navigationBars["내 옷 정보"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["closet.wear.edit"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testReferenceDecisionInHistoryAndSeparateSizeEvidence() throws {
        try openReferenceFixture(preview: false)
    }

    @MainActor
    func testPurchasePreviewUsesFrozenSizeAndReturnsToOriginal() throws {
        try openReferenceFixture(preview: true)
    }

    #if targetEnvironment(simulator)
    @MainActor
    func testHistoryShowsDirectAndSavedSizeResultsInTheSameTimeline() throws {
        try openReferenceFixture(preview: false, unifiedHistory: true)
    }
    #endif

    @MainActor
    private func openReferenceFixture(preview: Bool, unifiedHistory: Bool = false) throws {
        continueAfterFailure = false
        let app = unifiedHistory ? XCUIApplication(bundleIdentifier: "com.ljy4337.fitmatch.qa") : XCUIApplication()
        app.launchArguments = ["-fitmatchUITesting", "-fitmatchUITestOwnedHistory",
                               "-FitMatch.hasCompletedOnboarding", "YES"]
        if preview { app.launchArguments.append("-qaPurchasePreview") }
        if unifiedHistory { app.launchArguments.append("-qaUnifiedComparisonHistory") }
        let requestID = UUID().uuidString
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
        [{"owner_id":"UI_TEST_OWNER","request_id":"\(requestID)","product_id":"\(UUID())",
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
        if unifiedHistory {
            openHistoryTab(in: app)
            let direct = app.staticTexts["기존 비교상품"].firstMatch
            XCTAssertTrue(direct.waitForExistence(timeout: 6))
            let row = app.buttons["history.size." + requestID]
            let backup = app.descendants(matching: .any).matching(identifier: "history.size." + requestID).firstMatch
            if !row.waitForExistence(timeout: 4) { XCTAssertTrue(backup.exists) }
            let saved = row.exists ? row : backup
            XCTAssertTrue(saved.label.contains("참고 사이즈 XL"))
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "unified-comparison-history"
            shot.lifetime = .keepAlways
            add(shot)
            let layout = app.buttons["보기 방식 변경"]
            for _ in 0..<4 {
                if layout.value as? String == "2열 격자" { break }
                layout.tap()
            }
            XCTAssertEqual(layout.value as? String, "2열 격자")
            XCTAssertTrue(saved.waitForExistence(timeout: 4))
            saved.tap()
            XCTAssertTrue(app.navigationBars["비교 당시 결과"].waitForExistence(timeout: 5))
            XCTAssertEqual(app.staticTexts["personal-size-decision"].label, "참고 사이즈 XL")
            XCTAssertFalse(app.buttons["personal-size-direct"].exists)
            return
        }
        XCTAssertTrue(app.navigationBars["사이즈 추천 기록"].waitForExistence(timeout: 25))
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
