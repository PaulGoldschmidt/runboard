//
//  CompleteOnce.swift
//  runboard
//

import os

/// Delivers an outcome exactly once, however many times and from whichever
/// threads `complete(success:)` is called.
///
/// A BGTask must be completed exactly once, but two paths race to do it: the
/// work finishing normally and the system's expiration handler, which may run
/// on any thread. The first caller wins; later calls are ignored.
nonisolated final class CompleteOnce: @unchecked Sendable {
    // @unchecked: `report` is invoked at most once, by whichever caller flips
    // `completed` under the lock. The wrapped BGTask.setTaskCompleted is
    // thread-safe but not annotated Sendable.
    private let completed = OSAllocatedUnfairLock(initialState: false)
    private let report: (Bool) -> Void

    init(_ report: @escaping (Bool) -> Void) {
        self.report = report
    }

    /// Returns true for the call that actually reported.
    @discardableResult
    func complete(success: Bool) -> Bool {
        let isFirst = completed.withLock { done in
            guard !done else { return false }
            done = true
            return true
        }
        if isFirst { report(success) }
        return isFirst
    }
}
