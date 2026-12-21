//
//  HealthKitManager.swift
//  runboard
//
//  Created by Paul Goldschmidt on 03.04.26.
//

import Foundation
import HealthKit
import Observation
import os

@Observable
final class HealthKitManager {
    enum Status {
        case notDetermined
        case authorized
        case denied
        case unavailable
    }

    var status: Status = .notDetermined
    var vo2Max: Double?
    var weeklyRunningKilometers: Double = 0.0
    /// Start of the week `weeklyRunningKilometers` was last summed over, so the
    /// sync layer can stamp a push with the week the data belongs to even if
    /// the push itself lands after a week rollover.
    private(set) var lastDistanceWeekStart: Date?
    /// Totals for each of the last `WeeklySnapshot.historyLimit` weeks (oldest
    /// first) from the last read that included history; empty otherwise, or
    /// when that read found no runs at all.
    private(set) var recentWeeks: [WeeklySnapshot] = []

    private let store = HKHealthStore()

    var isAvailable: Bool {
        HKHealthStore.isHealthDataAvailable()
    }

    func requestAuthorization() async {
        guard status == .notDetermined else { return }
        guard isAvailable else {
            status = .unavailable
            return
        }

        do {
            try await store.requestAuthorization(toShare: [], read: Self.readTypes)
            status = .authorized
        } catch {
            status = .denied
        }
    }

    private static let readTypes: Set<HKObjectType> = [
        HKQuantityType(.vo2Max),
        HKObjectType.workoutType()
    ]

    /// Whether the HealthKit permission prompt has been shown already, on
    /// this launch or an earlier one.
    func hasRequestedAuthorization() async -> Bool {
        guard isAvailable else { return false }
        do {
            return try await store.statusForAuthorizationRequest(toShare: [], read: Self.readTypes) == .unnecessary
        } catch {
            // Can't tell; fall back to setting up, as before this check existed.
            SyncLog.hk.error("authorization status check failed: \(error.localizedDescription, privacy: .public)")
            return true
        }
    }

    /// Outcome of a refreshAll pass. A `false` flag means the read FAILED
    /// (device locked, authorization not determined, transient HK error) and the
    /// corresponding stored value was left untouched — callers must not treat it
    /// as "user has no data" or publish it anywhere.
    struct RefreshOutcome {
        let vo2Succeeded: Bool
        let distanceSucceeded: Bool
    }

    @discardableResult
    func fetchLatestVO2Max() async -> Bool {
        guard isAvailable else { return false }

        let vo2MaxType = HKQuantityType(.vo2Max)
        let sortDescriptor = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: false)

        let result: Result<HKQuantitySample?, Error> = await withCheckedContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: vo2MaxType,
                predicate: nil,
                limit: 1,
                sortDescriptors: [sortDescriptor]
            ) { _, results, error in
                if let error {
                    continuation.resume(returning: .failure(error))
                } else {
                    continuation.resume(returning: .success(results?.first as? HKQuantitySample))
                }
            }
            store.execute(query)
        }

        switch result {
        case .failure(let error):
            SyncLog.hk.error("vo2Max query failed — keeping previous value: \(error.localizedDescription, privacy: .public)")
            return false
        case .success(let sample):
            if let sample {
                let unit = HKUnit.literUnit(with: .milli).unitDivided(by: HKUnit.gramUnit(with: .kilo).unitMultiplied(by: HKUnit.minute()))
                vo2Max = sample.quantity.doubleValue(for: unit)
            } else {
                // An error-free empty result: either genuinely no samples or
                // read access denied (HealthKit hides denial). Reflect it
                // locally, but the sync layer never clears the server from nil.
                vo2Max = nil
            }
            return true
        }
    }

    /// Reads this week's running distance. With `includeHistory`, the same
    /// query covers the last `WeeklySnapshot.historyLimit` weeks and fills
    /// `recentWeeks`, so a deleted run also leaves the chart.
    @discardableResult
    func fetchWeeklyRunningDistance(includeHistory: Bool = false) async -> Bool {
        guard isAvailable else { return false }

        // ISO week (Monday start) to match the board's week model everywhere
        // else; Calendar.current would start the week on Sunday in some locales.
        let calendar = Calendar(identifier: .iso8601)
        let weeksBack = includeHistory ? WeeklySnapshot.historyLimit - 1 : 0
        guard let weekInterval = calendar.dateInterval(of: .weekOfYear, for: Date()),
              let windowStart = calendar.date(byAdding: .weekOfYear, value: -weeksBack, to: weekInterval.start) else {
            return false
        }

        let predicate = HKQuery.predicateForSamples(
            withStart: windowStart,
            end: weekInterval.end,
            options: .strictStartDate
        )
        let workoutPredicate = HKQuery.predicateForWorkouts(with: .running)
        let compoundPredicate = NSCompoundPredicate(andPredicateWithSubpredicates: [predicate, workoutPredicate])

        let result: Result<[HKWorkout], Error> = await withCheckedContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: HKObjectType.workoutType(),
                predicate: compoundPredicate,
                limit: HKObjectQueryNoLimit,
                sortDescriptors: nil
            ) { _, results, error in
                if let error {
                    continuation.resume(returning: .failure(error))
                } else {
                    continuation.resume(returning: .success((results as? [HKWorkout]) ?? []))
                }
            }
            store.execute(query)
        }

        switch result {
        case .failure(let error):
            SyncLog.hk.error("workout query failed — keeping previous value: \(error.localizedDescription, privacy: .public)")
            return false
        case .success(let workouts):
            var metersByWeek: [Date: Double] = [:]
            for workout in workouts {
                guard let start = calendar.dateInterval(of: .weekOfYear, for: workout.startDate)?.start else { continue }
                metersByWeek[start, default: 0] += workout.totalDistance?.doubleValue(for: .meter()) ?? 0
            }
            weeklyRunningKilometers = (metersByWeek[weekInterval.start] ?? 0) / 1000.0
            lastDistanceWeekStart = weekInterval.start
            recentWeeks = includeHistory
                ? Self.weeklyTotals(
                    metersByWeek: metersByWeek,
                    from: windowStart,
                    through: weekInterval.start,
                    foundAnyRuns: !workouts.isEmpty,
                    calendar: calendar
                )
                : []
            return true
        }
    }

    /// One snapshot per week in the window, 0 km for weeks without runs, so
    /// a week whose runs were all deleted drops to 0 as well. Empty when the
    /// whole window has no runs: HealthKit reports revoked read access as "no
    /// data", which must not wipe a member's history.
    nonisolated static func weeklyTotals(
        metersByWeek: [Date: Double],
        from windowStart: Date,
        through lastWeekStart: Date,
        foundAnyRuns: Bool,
        calendar: Calendar
    ) -> [WeeklySnapshot] {
        guard foundAnyRuns else { return [] }
        let zone = TimeZone.current.identifier
        var weeks: [WeeklySnapshot] = []
        var cursor = windowStart
        while cursor <= lastWeekStart {
            weeks.append(WeeklySnapshot(
                weekStart: cursor,
                weeklyKilometers: (metersByWeek[cursor] ?? 0) / 1000.0,
                vo2Max: nil,
                timeZone: zone
            ))
            guard let next = calendar.date(byAdding: .weekOfYear, value: 1, to: cursor) else { break }
            cursor = next
        }
        return weeks
    }

    @discardableResult
    func refreshAll(includeHistory: Bool = false) async -> RefreshOutcome {
        async let vo2 = fetchLatestVO2Max()
        async let distance = fetchWeeklyRunningDistance(includeHistory: includeHistory)
        return await RefreshOutcome(vo2Succeeded: vo2, distanceSucceeded: distance)
    }

    // MARK: - Background delivery & anchored queries

    static let vo2MaxUnit: HKUnit = HKUnit.literUnit(with: .milli)
        .unitDivided(by: HKUnit.gramUnit(with: .kilo).unitMultiplied(by: HKUnit.minute()))

    static let observedTypes: [HKSampleType] = [
        HKQuantityType(.vo2Max),
        HKObjectType.workoutType()
    ]

    /// Registers the two observed sample types for iOS background delivery.
    /// Must be called after `requestAuthorization()` has resolved to `.authorized`.
    /// Returns whether every type was registered; safe to call again.
    @discardableResult
    func enableBackgroundDelivery() async -> Bool {
        guard isAvailable else { return false }
        var allEnabled = true
        for type in Self.observedTypes {
            do {
                try await store.enableBackgroundDelivery(for: type, frequency: .hourly)
                SyncLog.hk.info("background delivery enabled for \(type.identifier, privacy: .public)")
            } catch {
                allEnabled = false
                SyncLog.hk.error("background delivery failed for \(type.identifier, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
        return allEnabled
    }

    /// Runs an anchored query against the given sample type. Returns the new anchor.
    /// Used by the background coordinator — we don't need the sample payloads, just
    /// the anchor advance. The UI-facing weekly sum is re-aggregated separately.
    /// Advances the anchored query for `type` and reports whether anything
    /// was deleted or dated before `cutoff`, i.e. whether past weeks changed.
    func advanceAnchor(
        for type: HKSampleType,
        from anchorData: Data?,
        changesBefore cutoff: Date
    ) async throws -> (anchorData: Data, changedBeforeCutoff: Bool) {
        guard isAvailable else { return (anchorData ?? Data(), false) }

        let previousAnchor: HKQueryAnchor? = anchorData.flatMap {
            try? NSKeyedUnarchiver.unarchivedObject(ofClass: HKQueryAnchor.self, from: $0)
        }

        let (newAnchor, changed): (HKQueryAnchor, Bool) = try await withCheckedThrowingContinuation { continuation in
            let query = HKAnchoredObjectQuery(
                type: type,
                predicate: nil,
                anchor: previousAnchor,
                limit: HKObjectQueryNoLimit
            ) { _, samples, deleted, returnedAnchor, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    let changed = !(deleted ?? []).isEmpty || (samples ?? []).contains { $0.startDate < cutoff }
                    continuation.resume(returning: (returnedAnchor ?? HKQueryAnchor(fromValue: 0), changed))
                }
            }
            store.execute(query)
        }

        return (try NSKeyedArchiver.archivedData(withRootObject: newAnchor, requiringSecureCoding: true), changed)
    }

    /// Attaches an observer query for each observed type. The `handler` is invoked on a
    /// background queue when iOS wakes the app with new samples; it must call `completion`
    /// within ~30 seconds or iOS will throttle future deliveries. Retain the returned
    /// queries for the lifetime of observation.
    func attachObservers(handler: @escaping @Sendable (HKSampleType, @escaping @Sendable () -> Void) -> Void) -> [HKObserverQuery] {
        guard isAvailable else { return [] }
        var queries: [HKObserverQuery] = []
        for type in Self.observedTypes {
            let query = HKObserverQuery(sampleType: type, predicate: nil) { _, rawCompletion, error in
                // HealthKit's completion handler isn't annotated Sendable but may be
                // called from any thread; box it so it can cross a Task boundary.
                let box = UncheckedSendableBox(value: rawCompletion)
                let completion: @Sendable () -> Void = {
                    box.value()
                }
                if let error {
                    SyncLog.observer.error("observer error for \(type.identifier, privacy: .public): \(error.localizedDescription, privacy: .public)")
                    completion()
                    return
                }
                handler(type, completion)
            }
            store.execute(query)
            queries.append(query)
        }
        return queries
    }
}

/// Carries a value that is thread-safe in practice but not annotated
/// `Sendable` (such as HealthKit's observer completion handler) across
/// isolation boundaries.
nonisolated private struct UncheckedSendableBox<Value>: @unchecked Sendable {
    let value: Value
}
