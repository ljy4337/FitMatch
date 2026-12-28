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
    func testRealShare() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["FITMATCH_DEDICATED_SHARE"] == "1")
        continueAfterFailure = false
        XCTAssertTrue(safari.wait(for: .runningForeground, timeout: 15))
        let apps = [safari, ui, springboard]
        snap(safari,"safari")
        if let share = find([safari], ["페이지 공유하기","Share Page","Share","공유"], 4) {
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
        if let open=find(apps,["열기","Open"],4) { open.tap() }
        XCTAssertTrue(app.wait(for: .runningForeground,timeout:25))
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
