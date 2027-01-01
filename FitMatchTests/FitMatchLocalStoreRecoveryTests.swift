import CoreData
import SQLite3
import SwiftData
import XCTest
@testable import FitMatch

@MainActor
final class FitMatchLocalStoreRecoveryTests: XCTestCase {
    func testNestedSpaceErrorSelectsStorageSpaceRecovery() {
        let spaceError = NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))
        let sibling = NSError(domain: "NSSQLiteErrorDomain", code: 4618) // SQLITE_IOERR_SHMOPEN
        let coreDataError = NSError(domain: NSCocoaErrorDomain, code: 1,
                                    userInfo: [NSDetailedErrorsKey: [sibling, spaceError]])
        let outer = NSError(domain: "SwiftData", code: 1, userInfo: [NSUnderlyingErrorKey: coreDataError])
        XCTAssertEqual(FitMatchStartupAction.storeIssue(for: outer), .outOfSpace)
        XCTAssertEqual(FitMatchStartupAction.storeIssue(for: CocoaError(.fileWriteOutOfSpace)), .outOfSpace)
        XCTAssertEqual(FitMatchStartupAction.storeIssue(for: NSError(domain: "NSSQLiteErrorDomain", code: Int(SQLITE_FULL))), .outOfSpace)
    }

    func testSQLiteSharedMemoryErrorDoesNotClaimStorageIsFull() {
        let sharedMemoryError = NSError(domain: "NSSQLiteErrorDomain", code: 4618) // SQLITE_IOERR_SHMOPEN
        let permissionError = CocoaError(.fileWriteNoPermission)
        XCTAssertEqual(FitMatchStartupAction.storeIssue(for: sharedMemoryError), .cannotOpen)
        XCTAssertEqual(FitMatchStartupAction.storeIssue(for: permissionError), .cannotOpen)
    }

    func testRetryReopensSameStoreAndKeepsExistingRows() throws {
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: directory) }
        let storeURL = directory.appendingPathComponent("comparison.store")
        let schema = Schema(versionedSchema: FitMatchSchemaV2.self)
        func open() throws -> ModelContainer {
            try ModelContainer(for: schema, migrationPlan: FitMatchSchemaMigrationPlan.self,
                               configurations: [ModelConfiguration(schema: schema, url: storeURL)])
        }
        do {
            let existing = try open()
            existing.mainContext.insert(Brand(name: "저장소 검사용 브랜드"))
            try existing.mainContext.save()
        }

        let failed = FitMatchStartupAction.makeContainer { throw CocoaError(.fileWriteOutOfSpace) }
        guard case .failed(let issue) = failed else { return XCTFail("The open failure must reach recovery") }
        XCTAssertEqual(FitMatchStartupAction.storeIssue(for: issue), .outOfSpace)
        guard case .ready(let reopened) = FitMatchStartupAction.makeContainer(open) else {
            return XCTFail("The retry should open the original store")
        }
        XCTAssertEqual(try reopened.mainContext.fetch(FetchDescriptor<Brand>()).map(\.name), ["저장소 검사용 브랜드"])
    }
}
