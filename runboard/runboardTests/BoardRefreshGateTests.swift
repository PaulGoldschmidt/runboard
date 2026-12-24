//
//  BoardRefreshGateTests.swift
//  runboardTests
//

import Foundation
import Testing
@testable import runboard

@MainActor
struct BoardRefreshGateTests {
    /// A refresh that runs until the test lets it finish.
    @MainActor
    final class Refresh {
        private(set) var started = false
        private(set) var finished = false
        private var released = false

        func run() async {
            started = true
            while !released { try? await Task.sleep(for: .milliseconds(5)) }
            finished = true
        }

        func release() { released = true }

        func waitUntilStarted() async {
            for _ in 0..<6_000 where !started { try? await Task.sleep(for: .milliseconds(5)) }
        }
    }

    @Test(.timeLimit(.minutes(2)))
    func sameMembershipSharesTheRunningRefresh() async {
        let gate = BoardRefreshGate()
        let refresh = Refresh()
        var extraRuns = 0

        let first = Task { await gate.run(membership: { "A_1" }) { await refresh.run() } }
        await refresh.waitUntilStarted()
        let second = Task { await gate.run(membership: { "A_1" }) { extraRuns += 1 } }
        try? await Task.sleep(for: .milliseconds(50))
        refresh.release()
        await first.value
        await second.value

        #expect(extraRuns == 0)
    }

    // Leaving a board and joining another while the old one was still loading
    // left the new dashboard on "LOADING...": it joined the old refresh, whose
    // result is dropped. "A_2" is a rejoin of the same board.
    @Test(.timeLimit(.minutes(2)), arguments: ["B_1", "A_2"])
    func newMembershipGetsItsOwnRefresh(next: String) async {
        let gate = BoardRefreshGate()
        let old = Refresh()
        var oldFinishedFirst: [Bool] = []

        let first = Task { await gate.run(membership: { "A_1" }) { await old.run() } }
        await old.waitUntilStarted()
        // Two callers for the new board still share a single refresh.
        let callers = (0..<2).map { _ in
            Task {
                await gate.run(membership: { next }) {
                    oldFinishedFirst.append(old.finished)
                    try? await Task.sleep(for: .milliseconds(50))
                }
            }
        }
        try? await Task.sleep(for: .milliseconds(50))
        old.release()
        await first.value
        for caller in callers { await caller.value }

        #expect(oldFinishedFirst == [true])
    }

    @Test(.timeLimit(.minutes(2)))
    func laterRefreshRunsAgain() async {
        let gate = BoardRefreshGate()
        var runs = 0
        await gate.run(membership: { "A_1" }) { runs += 1 }
        await gate.run(membership: { "A_1" }) { runs += 1 }
        #expect(runs == 2)
    }

    @Test(.timeLimit(.minutes(2)))
    func cancelledCallerDoesNotAbortTheRefresh() async {
        let gate = BoardRefreshGate()
        let refresh = Refresh()
        var sawCancellation = false

        let caller = Task {
            await gate.run(membership: { "A_1" }) {
                await refresh.run()
                sawCancellation = Task.isCancelled
            }
        }
        await refresh.waitUntilStarted()
        caller.cancel()
        refresh.release()
        await caller.value

        #expect(refresh.finished)
        #expect(!sawCancellation)
    }
}
