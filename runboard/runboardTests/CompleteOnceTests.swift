//
//  CompleteOnceTests.swift
//  runboardTests
//

import Testing
import Foundation
import os
@testable import runboard

struct CompleteOnceTests {

    // The BGTask expiration handler reports failure first; the work finishing
    // afterwards must not complete the task a second time.
    @Test func onlyTheFirstCompletionIsReported() {
        let reported = OSAllocatedUnfairLock(initialState: [Bool]())
        let once = CompleteOnce { success in reported.withLock { $0.append(success) } }

        #expect(once.complete(success: false))
        #expect(!once.complete(success: true))
        #expect(reported.withLock { $0 } == [false])
    }

    @Test func racingCompletionsReportExactlyOnce() async {
        let count = OSAllocatedUnfairLock(initialState: 0)
        let once = CompleteOnce { _ in count.withLock { $0 += 1 } }

        await withTaskGroup(of: Void.self) { group in
            for index in 0..<200 {
                group.addTask { _ = once.complete(success: index.isMultiple(of: 2)) }
            }
        }

        #expect(count.withLock { $0 } == 1)
    }
}
