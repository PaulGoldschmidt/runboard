//
//  UploadCycleGate.swift
//  runboard
//

import Foundation

/// Serializes upload cycles so at most one runs at a time.
///
/// Callers that arrive while a cycle is running either queue their own cycle
/// behind it (HealthKit observer wakes, BGTask — new samples must never be
/// skipped) or, with `joinRunning`, just wait for the running one and return
/// (foreground refreshes only need *a* fresh result, not their own).
@MainActor
final class UploadCycleGate {
    private var inflight: Task<Void, Never>?

    /// - Parameter forwardsCancellation: Cancel the cycle this caller starts
    ///   when the caller is cancelled. Only for a caller whose cancellation
    ///   means "stop now" (an expiring BGTask). A UI refresh is cancelled by
    ///   SwiftUI whenever its view is replaced (rotating, folding, resizing),
    ///   which must not abort an upload that is already under way.
    func run(
        joinRunning: Bool = false,
        forwardsCancellation: Bool = false,
        _ work: @escaping @MainActor () async -> Void
    ) async {
        if joinRunning, let existing = inflight {
            await existing.value
            return
        }

        // Every task stored in `inflight` clears it as its own last step, before
        // it completes, so a non-nil value is always a still-running cycle and
        // this await genuinely suspends. Awaiting an already-finished task
        // returns without yielding the main actor; when the owner was the one
        // responsible for clearing `inflight`, a waiter that resumed before it
        // re-awaited the finished task forever and hung the main thread.
        while let existing = inflight {
            await existing.value
        }

        // A BGTask that expired while it waited has no use for a cycle of its own.
        if forwardsCancellation && Task.isCancelled { return }

        let task = Task { @MainActor [self] in
            await work()
            inflight = nil
        }
        inflight = task
        guard forwardsCancellation else {
            await task.value
            return
        }
        // The cycle runs in its own unstructured task so joiners can share
        // it, which cuts it off from the owner's cancellation; forward it.
        // Joiners never cancel a cycle they didn't start.
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
    }
}
