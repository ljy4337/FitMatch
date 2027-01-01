#if targetEnvironment(simulator)
import XCTest

@MainActor
final class Share400UITests: XCTestCase {
    let app = XCUIApplication(bundleIdentifier: "com.ljy4337.fitmatch.qa")
    let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
    let ui = XCUIApplication(bundleIdentifier: "com.apple.UIKitSystemApp")
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    func snap(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }
    func find(_ apps: [XCUIApplication], _ labels: [String], _ timeout: Double = 8) -> XCUIElement? {
        let end = Date().addingTimeInterval(timeout)
        repeat {
            for a in apps where a.state != .notRunning {
                let q = a.descendants(matching: .any).matching(NSPredicate(format:"label IN %@",labels))
                if let v = q.allElementsBoundByIndex.first(where: { $0.isHittable }) { return v }
            }
            Thread.sleep(forTimeInterval: 0.3)
        } while Date() < end
        return nil
    }
    private func compareFromSafari() throws {
        continueAfterFailure = false
        XCTAssertTrue(safari.wait(for: .runningForeground, timeout: 15))
        let apps = [safari, ui, springboard]
        snap(safari,"safari")
        // Retailer pages can have their own Share and Open actions. Use
        // Safari's page controls, and never follow a storefront app banner.
        if let share = find([safari], ["페이지 공유하기","Share Page"], 4) {
            share.tap()
        } else {
            let menu = try XCTUnwrap(find([safari], ["더 보기","More","페이지 메뉴","Page Menu"]))
            menu.tap()
            snap(safari,"safari-menu")
            try XCTUnwrap(find(apps,["공유","Share","Share Page","페이지 공유하기"])).tap()
        }
        Thread.sleep(forTimeInterval: 4.5)
        snap(safari,"sheet")
        let names = ["FitMatch QA", "FitMatch로 비교","FitMatch QA로 비교"]
        var icon: XCUIElement?
        for _ in 0..<6 {
            if let it = find(apps,names,8) { icon=it;break }
            var swiped=false
            for a in apps where a.state != .notRunning {
                if let row = a.collectionViews.allElementsBoundByIndex.first(where: { $0.isHittable && $0.frame.height < 220 && $0.frame.width > 240 }) {
                    row.swipeLeft()
                    swiped=true
                    break
                }
            }
            if !swiped { break }
        }
        if icon == nil {
            if let more=find(apps,["더 보기","More"],2) { more.tap() }
            snap(safari,"more")
            icon=find(apps,names,5)
        }
        try XCTUnwrap(icon).tap()
        let compare = find(apps,["상품 비교"],25)
        snap(safari,"extension")
        try XCTUnwrap(compare).tap()
        if app.wait(for: .runningForeground, timeout: 3) { return }
        for host in apps where host.state != .notRunning {
            let prompt = host.alerts.containing(NSPredicate(
                format: "label CONTAINS[c] %@", "FitMatch")).firstMatch
            guard prompt.exists else { continue }
            let open = prompt.buttons.matching(NSPredicate(format: "label IN %@", ["열기", "Open"])).firstMatch
            if open.exists && open.isHittable { open.tap(); break }
        }
        if !app.wait(for: .runningForeground, timeout: 25) {
            snap(safari, "after-compare")
            XCTFail("FitMatch QA did not open after the Safari extension action")
        }
    }

    /// Run only after opening the official product in Safari on the dedicated
    /// QA account. The model allowance must have expired before this test.
    func testMeasurementOnlyShareAfterRolloutClosed() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["FITMATCH_DEDICATED_SHARE_V2"] == "1" &&
                          env["FITMATCH_SHARE_QA_REF"] == "hnkplvyegonlhumlejst")
        let product = try XCTUnwrap(env["FITMATCH_SHARE_PRODUCT_NAME"])
        XCTAssertFalse(product.isEmpty)
        try compareFromSafari()
        try verifyOpenedProduct(product, env: env)
        snap(app, "live-share-measurements")
        if env["FITMATCH_SHARE_COMPARE_GROUP"] != nil {
            app.buttons["fitGuide.purchase"].tap()
            let heading = app.staticTexts["구매한 사이즈를 골라 주세요"]
            XCTAssertTrue(heading.waitForExistence(timeout: 20))
            let options = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'closet.purchaseSize.'"))
            XCTAssertTrue(options.firstMatch.waitForExistence(timeout: 15))
            XCTAssertTrue(options.allElementsBoundByIndex.allSatisfy { !$0.isSelected })
            let submit = app.buttons["closet.confirmAction"]
            XCTAssertTrue(submit.waitForExistence(timeout: 10))
            XCTAssertFalse(submit.isEnabled)
            snap(app, "live-share-purchase")
        }
    }

    /// Launches only after the harness injects the QA app's product URL.
    /// Evidence from this test cannot substitute for Safari or the extension.
    func testMeasurementOnlyInjectedLink() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["FITMATCH_DEDICATED_INJECTED_URL"] == "1" &&
                          env["FITMATCH_SHARE_QA_REF"] == "hnkplvyegonlhumlejst")
        continueAfterFailure = false
        let product = try XCTUnwrap(env["FITMATCH_SHARE_PRODUCT_NAME"])
        // A cold custom URL can require confirmation on SpringBoard. Never
        // tap an unscoped Open button, including a retailer's app banner.
        if !app.wait(for: .runningForeground, timeout: 3) {
            let prompt = springboard.alerts.containing(
                NSPredicate(format: "label CONTAINS %@", "FitMatch QA")
            ).firstMatch
            if prompt.waitForExistence(timeout: 8) {
                let open = prompt.buttons.matching(
                    NSPredicate(format: "label IN %@", ["열기", "Open"])
                ).firstMatch
                XCTAssertTrue(open.isHittable)
                open.tap()
            }
        }
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 25))
        try verifyOpenedProduct(product, env: env)
        snap(app, "injected-link-measurements")
    }

    private func verifyOpenedProduct(_ product: String, env: [String: String]) throws {
        let title = app.staticTexts["fitDecision.title"]
        if let expectedGroup = env["FITMATCH_SHARE_COMPARE_GROUP"] {
            let picker = app.buttons["비교할 그룹을 선택해 주세요"]
            let deadline = Date().addingTimeInterval(45)
            while !title.exists && !picker.exists && Date() < deadline {
                RunLoop.current.run(until: Date().addingTimeInterval(0.25))
            }
            if picker.exists && !title.exists {
                XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", product)).firstMatch.exists)
                picker.tap()
                app.buttons[expectedGroup].tap()
                app.buttons["비교할 내 옷 보기"].tap()
            }
        }
        XCTAssertTrue(title.waitForExistence(timeout: 85))
        XCTAssertEqual(title.label, "실측 비교")
        XCTAssertTrue(app.staticTexts.containing(
            NSPredicate(format: "label CONTAINS %@", product)
        ).firstMatch.exists)
        // Group selection can present the result title before the detail and
        // bottom actions appear. Both must be present on the same result.
        let measurements = app.staticTexts["fitDecision.measurements"]
        let purchase = app.buttons["fitGuide.purchase"]
        XCTAssertTrue(measurements.waitForExistence(timeout: 10))
        if !purchase.waitForExistence(timeout: 10) {
            snap(app, "missing-purchase")
            XCTFail("The measurement result has no purchase action")
            return
        }
        XCTAssertTrue(measurements.exists && purchase.isHittable)
        XCTAssertEqual(title.label, "실측 비교")
        XCTAssertFalse(app.staticTexts["fitDecision.source"].exists)
        XCTAssertFalse(app.staticTexts["personal-size-decision"].exists)
        if let color = env["FITMATCH_SHARE_PRODUCT_COLOR"] {
            XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS[c] %@", color)).firstMatch.exists)
        }
    }

    func testRealShare() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["FITMATCH_DEDICATED_SHARE"] == "1")
        try compareFromSafari()
        let decision = app.descendants(matching:.any)["personal-size-decision"]
        let next = app.descendants(matching:.any)["personal-size-next-action"]
        let end = Date().addingTimeInterval(80)
        repeat {
            if decision.exists || next.exists { break }
            Thread.sleep(forTimeInterval: 0.6)
        } while Date()<end
        Thread.sleep(forTimeInterval: 3)
        snap(app,"shopping-result")
        XCTAssertTrue(decision.exists || next.exists)
        if ProcessInfo.processInfo.environment["FITMATCH_EXPECT_SOLD_OUT_L"] == "1" {
            XCTAssertEqual(decision.label, "실측상 L이 가장 가까워요")
            let notice = app.descendants(matching: .any)["personal-size-stock"].firstMatch
            XCTAssertTrue(notice.waitForExistence(timeout: 5))
            XCTAssertTrue(notice.label.contains("L은 현재 품절이에요."))
        }
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "립니트후리스V넥T")).firstMatch.exists)
    }
}
#endif
