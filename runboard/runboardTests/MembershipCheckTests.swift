//
//  MembershipCheckTests.swift
//  runboardTests
//

import CloudKit
import HealthKit
import Testing
@testable import runboard

/// When the creator's removal also deleted the member's record, the upload
/// itself fails, so the check for a removal can't wait for one that succeeds.
struct MembershipCheckTests {
    @Test func missingRecordInTheBackgroundChecksTheBoard() {
        let error = CKError(.unknownItem)
        #expect(BackgroundSyncCoordinator.shouldCheckMembership(after: error, trigger: .bgAppRefresh))
        #expect(BackgroundSyncCoordinator.shouldCheckMembership(after: error, trigger: .observer(HKObjectType.workoutType())))
    }

    @Test func foregroundLeavesTheCheckToTheRefresh() {
        #expect(!BackgroundSyncCoordinator.shouldCheckMembership(after: CKError(.unknownItem), trigger: .foreground))
    }

    @Test(arguments: [CKError.Code.networkUnavailable, .networkFailure, .requestRateLimited, .notAuthenticated, .serverRecordChanged])
    func otherErrorsNeverHintAtARemoval(code: CKError.Code) {
        #expect(!BackgroundSyncCoordinator.shouldCheckMembership(after: CKError(code), trigger: .bgAppRefresh))
    }
}
