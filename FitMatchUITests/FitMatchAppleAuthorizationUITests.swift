#if targetEnvironment(simulator)
import XCTest

@MainActor
final class FitMatchAppleAuthorizationUITests: XCTestCase {
    // This test opens Apple's authorization UI on a signed-out simulator.
    // It never supplies an Apple ID or approves the system prompt.
    func testOpenAndCancelSystemAppleAuthorization() throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment["FITMATCH_NATIVE_APPLE_CANCEL"] == "1" ||
                          environment["TEST_RUNNER_FITMATCH_NATIVE_APPLE_CANCEL"] == "1")
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "com.ljy4337.fitmatch.qa")
        app.launchArguments = ["-AppleLanguages", "(ko)", "-AppleLocale", "ko_KR"]
        app.launch()
        defer { app.terminate() }
        let login = app.staticTexts["FIT MATCH"]
        XCTAssertTrue(login.waitForExistence(timeout: 18), "A signed-out QA app is required")
        let apple = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "Apple")).firstMatch
        XCTAssertTrue(apple.waitForExistence(timeout: 10))
        apple.tap()

        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let authentication = XCUIApplication(bundleIdentifier: "com.apple.AuthenticationServicesUI")
        let systemButtons = NSPredicate(format: "label IN %@", ["취소", "Cancel"])
        let hosts = [app, springboard, authentication]
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline {
            for host in hosts where host.state != .notRunning {
                if let cancel = host.buttons.matching(systemButtons).allElementsBoundByIndex.first(where: \.isHittable) {
                    cancel.tap()
                    XCTAssertTrue(login.waitForExistence(timeout: 10))
                    XCTAssertTrue(apple.isEnabled)
                    XCTAssertFalse(app.buttons["새 작업"].exists)
                    XCTAssertFalse(app.staticTexts["login.error"].exists)
                    return
                }
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        if app.staticTexts["login.error"].exists {
            XCTFail("The system returned an error before a native cancel action was available.")
        } else {
            XCTFail("The native Apple authorization cancel action did not appear.")
        }
    }
}
#endif
