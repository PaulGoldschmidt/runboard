//
//  RunboardTimelineProvider.swift
//  RunboardWidget
//
//  Created by Paul Goldschmidt on 06.04.26.
//

import WidgetKit
import CloudKit
import SwiftUI

struct RunboardEntry: TimelineEntry {
    let date: Date
    /// Every cached member, unranked. Inactive members are filtered out of
    /// `ranked` but still count for colour slots, matching the app.
    let members: [BoardMember]
    let boardCode: String?
    let statType: WidgetStatType
    let isPlaceholder: Bool

    /// Ranked as of the entry's date, so an entry at the week boundary shows
    /// the reset board.
    var ranked: [RankedMember] {
        members.activeMembers(asOf: date).ranked(by: statType.statType, asOf: date)
    }

    var memberColors: [String: Color] {
        Theme.memberColors(for: members)
    }
}

struct RunboardTimelineProvider: AppIntentTimelineProvider {
    private let container = CKContainer(identifier: SharedDataStore.cloudKitContainerID)

    func placeholder(in context: Context) -> RunboardEntry {
        RunboardEntry(
            date: .now,
            members: Self.placeholderMembers,
            boardCode: "ABC123",
            statType: .weeklyKm,
            isPlaceholder: true
        )
    }

    func snapshot(for configuration: RunboardWidgetIntent, in context: Context) async -> RunboardEntry {
        // The widget gallery shows sample data rather than "open app" to
        // people who haven't joined a board yet.
        if context.isPreview && SharedDataStore.boardCode == nil {
            return RunboardEntry(
                date: .now,
                members: Self.placeholderMembers,
                boardCode: "ABC123",
                statType: configuration.statType,
                isPlaceholder: false
            )
        }
        return RunboardEntry(
            date: .now,
            members: SharedDataStore.loadCachedMembers(),
            boardCode: SharedDataStore.boardCode,
            statType: configuration.statType,
            isPlaceholder: false
        )
    }

    func timeline(for configuration: RunboardWidgetIntent, in context: Context) async -> Timeline<RunboardEntry> {
        let members = await fetchMembers()
        let now = Date.now
        let boardCode = SharedDataStore.boardCode

        func entry(at date: Date) -> RunboardEntry {
            RunboardEntry(date: date, members: members, boardCode: boardCode, statType: configuration.statType, isPlaceholder: false)
        }

        var entries = [entry(at: now)]
        let nextUpdate = Calendar.current.date(byAdding: .minute, value: 30, to: now)!
        // Weekly km reset at the ISO week start; show that without waiting
        // for the next reload.
        let weekStart = BoardMember.weekStart(containing: now)
        if let nextWeekStart = Calendar(identifier: .iso8601).date(byAdding: .weekOfYear, value: 1, to: weekStart),
           nextWeekStart > now && nextWeekStart < nextUpdate {
            entries.append(entry(at: nextWeekStart))
        }
        return Timeline(entries: entries, policy: .after(nextUpdate))
    }

    // MARK: - CloudKit Fetch

    private func fetchMembers() async -> [BoardMember] {
        guard let code = SharedDataStore.boardCode else {
            return SharedDataStore.loadCachedMembers()
        }

        do {
            // Same batched fetch as the app: a transient error keeps the
            // cache instead of caching a board that is missing members.
            let board = try await BoardMemberFetcher.fetchBoard(
                code: code,
                currentRecordName: SharedDataStore.myRecordName,
                database: container.publicCloudDatabase
            )
            let members = board.members
                .deduplicatedByNameAndStats()
                .map { $0.backfillingVo2FromHistory() }
            // The user may have left or switched boards while this ran.
            guard SharedDataStore.boardCode == code else { return SharedDataStore.loadCachedMembers() }
            SharedDataStore.cacheMembers(members)
            return members
        } catch {
            return SharedDataStore.loadCachedMembers()
        }
    }

    // MARK: - Placeholder Data

    static let placeholderMembers: [BoardMember] = [
        BoardMember(id: "1", displayName: "RUNNER A", weeklyKilometers: 42.5, lastUpdated: .now, isCurrentUser: true),
        BoardMember(id: "2", displayName: "RUNNER B", weeklyKilometers: 38.2, lastUpdated: .now),
        BoardMember(id: "3", displayName: "RUNNER C", weeklyKilometers: 27.1, lastUpdated: .now),
        BoardMember(id: "4", displayName: "RUNNER D", weeklyKilometers: 21.0, lastUpdated: .now),
        BoardMember(id: "5", displayName: "RUNNER E", weeklyKilometers: 15.3, lastUpdated: .now),
    ]
}
