import XCTest
@testable import NativeCore

final class AccountSyncDecisionTests: XCTestCase {
    func testUnchangedAppCopyDownloadsWebUpdate() {
        XCTAssertEqual(AccountSyncDecision.activeRecord(local: "base", remote: "web",
                                                        revision: 5, baselineHash: "base", baselineRevision: 4), .download)
    }

    func testUnchangedWebCopyReceivesAppUpdate() {
        XCTAssertEqual(AccountSyncDecision.activeRecord(local: "app", remote: "base",
                                                        revision: 4, baselineHash: "base", baselineRevision: 4), .upload)
    }

    func testBothChangedCopiesRequireReview() {
        XCTAssertEqual(AccountSyncDecision.activeRecord(local: "app", remote: "web",
                                                        revision: 5, baselineHash: "base", baselineRevision: 4), .review)
    }

    func testEqualContentEstablishesBaselineEvenWithoutHistory() {
        XCTAssertEqual(AccountSyncDecision.activeRecord(local: "same", remote: "same",
                                                        revision: 5, baselineHash: nil, baselineRevision: nil), .matched)
    }
}
