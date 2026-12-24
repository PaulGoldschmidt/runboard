//
//  BoardRefreshGate.swift
//  runboard
//

import Foundation

/// Lets callers share one running board refresh, as long as it is for the
/// same membership.
///
/// A refresh still running for a board that was just left can't serve the next
/// board: its result is dropped. A caller for the new board waits for it to
/// end, then runs its own.
@MainActor
final class BoardRefreshGate {
    private var inflight: (membership: String?, task: Task<Void, Never>)?

    /// - Parameter membership: This device's current member record name. Unique
    ///   per join, so rejoining the same board counts as a new membership.
    func run(membership: @MainActor () -> String?, _ work: @escaping @MainActor () async -> Void) async {
        // As in UploadCycleGate, the task clears `inflight` as its own last
        // step, so a non-nil value is always still running and this loop
        // genuinely suspends instead of spinning on a finished task.
        while let running = inflight {
            let isShared = running.membership == membership()
            await running.task.value
            if isShared { return }
        }

        // Its own task: a cancelled caller (SwiftUI replacing a view) must not
        // abort a refresh under way.
        let task = Task { @MainActor [self] in
            await work()
            inflight = nil
        }
        inflight = (membership(), task)
        await task.value
    }
}
