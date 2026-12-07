import XCTest
@testable import NativeCore

final class AccountSessionRecoveryTests: XCTestCase {
    func testInvalidRefreshTokenRequiresSignIn() {
        XCTAssertTrue(AccountSessionRecovery.requiresSignIn(status: 400, code: "refresh_token_not_found", message: nil))
        XCTAssertTrue(AccountSessionRecovery.requiresSignIn(status: 400, code: nil,
                                                            message: "Invalid Refresh Token: Refresh Token Not Found"))
        XCTAssertTrue(AccountSessionRecovery.requiresSignIn(status: 403, code: "session_expired", message: nil))
    }

    func testTemporaryServerErrorsKeepSession() {
        XCTAssertFalse(AccountSessionRecovery.requiresSignIn(status: 429, code: "over_request_rate_limit", message: nil))
        XCTAssertFalse(AccountSessionRecovery.requiresSignIn(status: 503, code: nil,
                                                             message: "Invalid Refresh Token: Refresh Token Not Found"))
        XCTAssertFalse(AccountSessionRecovery.requiresSignIn(status: 401, code: "unexpected_failure", message: nil))
    }
}
