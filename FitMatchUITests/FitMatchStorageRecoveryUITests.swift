#if DEBUG && targetEnvironment(simulator)
import XCTest

@MainActor
final class FitMatchStorageRecoveryUITests: XCTestCase {
    func testStartupPresentsRecoveryAndReopensAfterSimulatedOutOfSpace() {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "com.ljy4337.fitmatch.qa")
        let storeName = "FitMatchStorageRecovery-\(UUID().uuidString)"
        let arguments = ["-fitmatchUITesting", "-fitmatchUITestingPersistentStore", storeName,
                         "-FitMatch.hasCompletedOnboarding", "YES", "-AppleLanguages", "(ko)"]
        app.launchArguments = arguments
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["새 작업"].waitForExistence(timeout: 10))
        app.terminate()

        app.launchArguments = arguments + ["-fitmatchUITestingStorageOutOfSpace"]
        app.launch()
        let code = app.staticTexts["storeRecovery.code"]
        XCTAssertTrue(code.waitForExistence(timeout: 8))
        XCTAssertTrue(code.label.contains("DATA-STORE-002"))
        XCTAssertTrue(app.staticTexts["기기의 저장 공간을 확보한 뒤 다시 시도해 주세요."].exists)
        XCTAssertFalse(app.buttons["새 작업"].exists)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "simulated-storage-out-of-space"
        attachment.lifetime = .keepAlways
        add(attachment)

        app.buttons["storeRecovery.retry"].tap()
        XCTAssertTrue(app.buttons["새 작업"].waitForExistence(timeout: 10))
        XCTAssertFalse(code.exists)
        app.terminate()
        app.launchArguments = arguments
        app.launch()
        XCTAssertTrue(app.buttons["새 작업"].waitForExistence(timeout: 10))
    }
}
#endif
