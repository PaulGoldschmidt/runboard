//
//  BackgroundSyncCoordinator.swift
//  runboard
//

import BackgroundTasks
import CloudKit
import Foundation
import HealthKit
import os

@MainActor
final class BackgroundSyncCoordinator {
    static let shared = BackgroundSyncCoordinator()

    nonisolated enum Trigger {
        case foreground
        case observer(HKSampleType)
        case bgAppRefresh

        var isForeground: Bool {
            if case .foreground = self { return true }
            return false
        }

        var isBackgroundTask: Bool {
            if case .bgAppRefresh = self { return true }
            return false
        }
    }

    nonisolated static let appRefreshIdentifier = "p3g3.runboard.refresh"
    private static let foregroundDebounce: TimeInterval = 5
    private static let bgAppRefreshInterval: TimeInterval = 4 * 60 * 60

    /// The app's only instances, shared with the UI through AppState, so the
    /// sync and the screen always agree on the board and HealthKit state.
    let healthKit = HealthKitManager()
    let cloudKit = CloudKitManager()

    /// App Store screenshot mode: demo data in memory, nothing is synced.
    nonisolated static let isSeeded = CommandLine.arguments.contains("--seeded")

    private var observerQueries: [HKObserverQuery] = []
    private var didEnableBackgroundDelivery = false
    private var lastSyncAt: Date = .distantPast
    /// The member record the last sync wrote to: a sync to a board that was
    /// just left must not debounce the first one to the next board.
    private var lastSyncedRecordName: String?
    /// Re-reading a year of workouts is only needed when past weeks may have
    /// changed: once per process, then when HealthKit reports deleted or
    /// back-dated workouts.
    private var needsHistoryRecompute = true
    private let cycles = UploadCycleGate()

    private init() {}

    // MARK: - Bootstrap

    /// Must be called synchronously from `AppDelegate.didFinishLaunchingWithOptions`
    /// so the BGTaskScheduler handler is registered before iOS queries it.
    ///
    /// The launch handler is delivered on the main queue. Its SDK type isn't
    /// Sendable, so this closure inherits the class's main-actor isolation;
    /// with `using: nil` iOS called it on a background queue anyway (a data
    /// race today, a runtime isolation trap in Swift 6 mode). On main it can
    /// also install the expiration handler immediately instead of after a hop.
    func registerBackgroundTasks() {
        let registered = BGTaskScheduler.shared.register(
            forTaskWithIdentifier: Self.appRefreshIdentifier,
            using: .main
        ) { [weak self] task in
            guard let self, let task = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            self.handleAppRefresh(task: task)
        }
        SyncLog.bootstrap.info("BGTaskScheduler handler registered: \(registered, privacy: .public)")
    }

    /// Sets up HealthKit observation (if authorization has been asked for)
    /// and makes sure an app-refresh request is pending. Safe to call more
    /// than once.
    func bootstrap() {
        Task { @MainActor in
            await setUpHealthKitObservation()
            await scheduleAppRefreshIfNeeded()
        }
    }

    /// Enables background delivery and attaches the observer queries;
    /// idempotent. Skipped at launch until the HealthKit prompt has been
    /// answered on some launch; `HealthKitManager.requestAuthorization()`
    /// calls it again once the prompt resolves, which covers first launch.
    func setUpHealthKitObservation() async {
        guard healthKit.isAvailable else { return }
        guard await healthKit.hasRequestedAuthorization() else {
            SyncLog.bootstrap.info("HealthKit authorization not requested yet — deferring observation setup")
            return
        }
        if !didEnableBackgroundDelivery {
            didEnableBackgroundDelivery = await healthKit.enableBackgroundDelivery()
        }
        attachObserversIfNeeded()
    }

    private func attachObserversIfNeeded() {
        guard observerQueries.isEmpty, healthKit.isAvailable else { return }
        observerQueries = healthKit.attachObservers { [weak self] type, completion in
            Task { @MainActor [weak self] in
                defer { completion() }
                guard let self else { return }
                SyncLog.observer.info("wake for \(type.identifier, privacy: .public)")
                await self.runUploadCycle(trigger: .observer(type))
            }
        }
        SyncLog.bootstrap.info("attached \(self.observerQueries.count, privacy: .public) observer queries")
    }

    // MARK: - BGTask handler

    private func handleAppRefresh(task: BGAppRefreshTask) {
        SyncLog.bgtask.info("BGAppRefresh fired")
        // The request that launched this task is no longer pending.
        scheduleNextAppRefresh()

        let completion = Self.completion(for: task)
        let work = Task { @MainActor in
            let succeeded = await runUploadCycle(trigger: .bgAppRefresh)
            if completion.complete(success: succeeded && !Task.isCancelled) {
                SyncLog.bgtask.info("BGAppRefresh finished (success=\(succeeded, privacy: .public))")
            }
        }
        Self.installExpirationHandler(on: task, cancelling: work, completion: completion)
    }

    // The two helpers below are nonisolated on purpose: BGTask's handler types
    // aren't Sendable, so closures formed on the main actor would be
    // main-actor-isolated, yet iOS may call the expiration handler on any queue.

    nonisolated private static func completion(for task: BGTask) -> CompleteOnce {
        CompleteOnce { success in task.setTaskCompleted(success: success) }
    }

    nonisolated private static func installExpirationHandler(
        on task: BGTask,
        cancelling work: Task<Void, Never>,
        completion: CompleteOnce
    ) {
        task.expirationHandler = {
            SyncLog.bgtask.fault("BGAppRefresh expired")
            work.cancel()
            completion.complete(success: false)
        }
    }

    /// Submitting replaces a pending request and restarts its delay, so a
    /// launch (including a HealthKit background relaunch) only submits when
    /// none is pending. The refresh handler always resubmits.
    private func scheduleAppRefreshIfNeeded() async {
        let pending = await Self.isAppRefreshPending()
        guard !pending else {
            SyncLog.bgtask.debug("BGAppRefresh already pending")
            return
        }
        scheduleNextAppRefresh()
    }

    nonisolated private static func isAppRefreshPending() async -> Bool {
        let requests = await BGTaskScheduler.shared.pendingTaskRequests()
        return requests.contains { $0.identifier == appRefreshIdentifier }
    }

    func scheduleNextAppRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: Self.appRefreshIdentifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: Self.bgAppRefreshInterval)
        do {
            try BGTaskScheduler.shared.submit(request)
            SyncLog.bgtask.info("scheduled next BGAppRefresh")
        } catch {
            SyncLog.bgtask.error("failed to schedule BGAppRefresh: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - Upload cycle

    /// Returns whether this caller's own cycle got its numbers to CloudKit
    /// (or had nothing to upload). A foreground call that is debounced or
    /// joins a running cycle returns true.
    @discardableResult
    func runUploadCycle(trigger: Trigger) async -> Bool {
        if case .foreground = trigger,
           lastSyncedRecordName == cloudKit.myRecordName,
           Date().timeIntervalSince(lastSyncAt) < Self.foregroundDebounce {
            return true
        }

        // A foreground refresh only needs the result of *a* cycle, so it joins
        // one already in flight; observer wakes and BGTask runs each get their
        // own cycle behind it so newly delivered samples are never skipped.
        var succeeded = true
        // Only an expiring BGTask may cut a cycle short; foreground callers
        // are cancelled by SwiftUI on any layout change.
        await cycles.run(joinRunning: trigger.isForeground, forwardsCancellation: trigger.isBackgroundTask) { [self] in
            succeeded = await performUpload(trigger: trigger)
        }
        return succeeded
    }

    private func performUpload(trigger: Trigger) async -> Bool {
        guard !Self.isSeeded, cloudKit.hasBoard else {
            SyncLog.cloudkit.debug("no board joined — skipping upload")
            return true
        }

        var pastWeeksChanged: Bool
        do {
            pastWeeksChanged = try await advanceAnchors(for: trigger)
        } catch {
            SyncLog.hk.error("anchor advance failed: \(error.localizedDescription, privacy: .public)")
            pastWeeksChanged = true
        }
        // The anchors have moved on, so remember a past-week change until an
        // upload carrying the corrected history succeeds.
        if pastWeeksChanged { needsHistoryRecompute = true }
        let includeHistory = needsHistoryRecompute

        let outcome = await healthKit.refreshAll(includeHistory: includeHistory)

        // Expired BGTask: don't start network work the system is about to cut off.
        guard !Task.isCancelled else { return false }

        // A failed distance read (locked device, auth pending, transient error)
        // must not be published as 0 km. Give any queued good snapshot a chance
        // instead and try again next cycle.
        guard outcome.distanceSucceeded else {
            SyncLog.hk.error("weekly distance read failed — skipping upload this cycle")
            await drainRetryQueue()
            return false
        }

        // Same rule for VO2: on a failed read, push nil, which updateMyStats
        // treats as "leave the server value alone".
        let vo2 = outcome.vo2Succeeded ? healthKit.vo2Max : nil
        let km = healthKit.weeklyRunningKilometers
        let weekStart = healthKit.lastDistanceWeekStart ?? CloudKitManager.currentWeekStart()

        let recordName = cloudKit.myRecordName
        do {
            try await cloudKit.updateMyStats(
                vo2Max: vo2,
                weeklyKilometers: km,
                weekStart: weekStart,
                recomputedWeeks: healthKit.recentWeeks
            )
            await RetryQueue.shared.clear()
            lastSyncAt = Date()
            lastSyncedRecordName = recordName
            if includeHistory { needsHistoryRecompute = false }
            // A foreground refresh reloads the board itself (AppState.refresh).
            // Otherwise this refreshes the widget cache, and is where a removal
            // from the board is noticed, which stops all later uploads.
            if !trigger.isForeground && !Task.isCancelled {
                await cloudKit.fetchBoardMembers()
            }
            SyncLog.cloudkit.info("upload cycle complete (km=\(km, privacy: .public))")
            return true
        } catch {
            SyncLog.cloudkit.error("upload failed — enqueueing: \(error.localizedDescription, privacy: .public)")
            await RetryQueue.shared.enqueue(vo2Max: vo2, weeklyKilometers: km, weekStart: weekStart)
            // Our member record is gone: the creator probably removed us. The
            // board says for sure, and a removal also clears the retry queue.
            if Self.shouldCheckMembership(after: error, trigger: trigger) && !Task.isCancelled {
                await cloudKit.fetchBoardMembers()
            }
            return false
        }
    }

    /// Advances the HealthKit anchors and returns whether workouts from
    /// before this week were deleted or added (a correction to past weeks).
    private func advanceAnchors(for trigger: Trigger) async throws -> Bool {
        let types: [HKSampleType]
        switch trigger {
        case .observer(let type): types = [type]
        default: types = HealthKitManager.observedTypes
        }

        let weekStart = CloudKitManager.currentWeekStart()
        var pastWorkoutsChanged = false
        for type in types {
            let previous = SharedDataStore.hkAnchorData(for: type.identifier)
            let next = try await healthKit.advanceAnchor(for: type, from: previous, changesBefore: weekStart)
            SharedDataStore.setHkAnchorData(next.anchorData, for: type.identifier)
            if type == HKObjectType.workoutType() && next.changedBeforeCutoff {
                pastWorkoutsChanged = true
            }
        }
        return pastWorkoutsChanged
    }

    private func drainRetryQueue() async {
        let pending = await RetryQueue.shared.snapshot()
        guard !pending.isEmpty else { return }

        // Only the newest snapshot from the current week is worth replaying:
        // older entries are superseded by it, and entries from a previous week
        // must never be written under the current week's stamp.
        guard let entry = Self.newestCurrentWeekEntry(
            in: pending,
            currentWeek: CloudKitManager.currentWeekStart()
        ) else {
            SyncLog.queue.info("dropping \(pending.count, privacy: .public) stale pending uploads")
            await RetryQueue.shared.clear()
            return
        }

        SyncLog.queue.info("replaying newest of \(pending.count, privacy: .public) pending uploads")
        do {
            try await cloudKit.updateMyStats(vo2Max: entry.vo2Max, weeklyKilometers: entry.weeklyKilometers, weekStart: entry.weekStart)
            await RetryQueue.shared.clear()
        } catch {
            SyncLog.queue.error("retry still failing; leaving in queue: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - Testable policy

    /// Whether a failed upload should be followed by a look at the board. Only
    /// a missing member record hints at a removal; offline or throttled errors
    /// don't. A foreground refresh reloads the board itself (AppState.refresh).
    nonisolated static func shouldCheckMembership(after error: any Error, trigger: Trigger) -> Bool {
        error.isUnknownItem && !trigger.isForeground
    }

    /// Matched by week rather than exact date: a time zone change shifts the
    /// local week start by hours, but it is still the same week.
    nonisolated static func newestCurrentWeekEntry(
        in entries: [PendingUpload],
        currentWeek: Date
    ) -> PendingUpload? {
        let week = WeekKey(weekStart: currentWeek)
        return entries.last { WeekKey(weekStart: $0.weekStart) == week }
    }
}
