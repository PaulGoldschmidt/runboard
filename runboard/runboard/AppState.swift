//
//  AppState.swift
//  runboard
//
//  Created by Paul Goldschmidt on 03.04.26.
//

import Foundation
import Observation

@Observable
final class AppState {
    /// The background sync's instances: one source of truth for the board
    /// and HealthKit state, whether a screen or a background wake changes it.
    let healthKit: HealthKitManager
    let cloudKit: CloudKitManager
    let seeded: Bool

    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var lastRefresh: Date?

    var hasCompletedOnboarding: Bool {
        cloudKit.hasBoard
    }

    init() {
        let sync = BackgroundSyncCoordinator.shared
        healthKit = sync.healthKit
        cloudKit = sync.cloudKit
        seeded = BackgroundSyncCoordinator.isSeeded
        if seeded {
            ScreenshotData.seed(cloudKit: cloudKit)
        }
    }

    /// Asks for HealthKit access, then lets the sync start observing it (it
    /// holds off until the permission prompt has been answered).
    func requestHealthAccess() async {
        guard !seeded else { return }
        await healthKit.requestAuthorization()
        await BackgroundSyncCoordinator.shared.setUpHealthKitObservation()
    }

    /// Uploads this device's stats, then reloads the board. Callers share a
    /// running refresh; unforced ones (returning to the app) skip it within a
    /// minute of the last. The work runs in its own task, so SwiftUI
    /// cancelling a caller, e.g. a pull-to-refresh replaced by a layout
    /// change, can't abort it.
    func refresh(force: Bool = false) async {
        guard !seeded else { return }
        if let refreshTask {
            await refreshTask.value
            return
        }
        if !force, let lastRefresh, Date().timeIntervalSince(lastRefresh) < 60 { return }
        lastRefresh = Date()
        let task = Task {
            await BackgroundSyncCoordinator.shared.runUploadCycle(trigger: .foreground)
            await cloudKit.fetchBoardMembers()
        }
        refreshTask = task
        await task.value
        refreshTask = nil
    }
}
