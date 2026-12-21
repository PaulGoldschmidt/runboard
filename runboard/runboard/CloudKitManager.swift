//
//  CloudKitManager.swift
//  runboard
//
//  Created by Paul Goldschmidt on 03.04.26.
//

import Foundation
import CloudKit
import Observation
import os
import WidgetKit

@Observable
final class CloudKitManager {
    var members: [BoardMember] = []
    var currentBoardCode: String?
    var myRecordName: String?
    var myDisplayName: String?
    var boardCreatorName: String?
    var boardCreatorRecordName: String?
    var boardCreatedDate: Date?
    var isLoading = false
    var hasFetched = false
    var errorMessage: String?

    @ObservationIgnored private var isLeaving = false

    private let container = CKContainer(identifier: SharedDataStore.cloudKitContainerID)
    private var database: CKDatabase { container.publicCloudDatabase }

    var hasBoard: Bool { currentBoardCode != nil }
    var isCreator: Bool { myRecordName != nil && myRecordName == boardCreatorRecordName }

    init() {
        currentBoardCode = SharedDataStore.boardCode
        myRecordName = SharedDataStore.myRecordName
        myDisplayName = SharedDataStore.displayName
        // Show the last known board on the first frame instead of a spinner;
        // hasFetched stays false until a live fetch lands.
        if currentBoardCode != nil {
            members = SharedDataStore.loadCachedMembers()
        }
    }

    private func persist() {
        SharedDataStore.boardCode = currentBoardCode
        SharedDataStore.myRecordName = myRecordName
        SharedDataStore.displayName = myDisplayName
    }

    /// Re-reads board identity from the shared store. The sync coordinator holds
    /// its own instance whose init-time snapshot goes stale when the user joins,
    /// creates, or leaves a board through the UI's instance mid-session.
    func reloadIdentityFromStore() {
        currentBoardCode = SharedDataStore.boardCode
        myRecordName = SharedDataStore.myRecordName
        myDisplayName = SharedDataStore.displayName
    }

    // MARK: - Board Operations

    func createBoard(displayName: String) async throws {
        try await requireICloudAccount()
        let code = generateBoardCode()

        let memberID = CKRecord.ID(recordName: "\(code)_\(UUID().uuidString)")
        let memberRecord = makeMemberRecord(id: memberID, displayName: displayName)

        let boardID = CKRecord.ID(recordName: code)
        let boardRecord = CKRecord(recordType: "Board", recordID: boardID)
        boardRecord[RecordField.creatorName] = displayName
        boardRecord[RecordField.creatorRecordName] = memberID.recordName
        boardRecord[RecordField.memberRecordNames] = [memberID.recordName] as [String]

        async let saveMember: Void = { _ = try await self.database.save(memberRecord) }()
        async let saveBoard: Void = { _ = try await self.database.save(boardRecord) }()
        _ = try await (saveMember, saveBoard)

        // Start the dashboard from a loading state, not a previous board.
        members = []
        hasFetched = false
        currentBoardCode = code
        myRecordName = memberID.recordName
        myDisplayName = displayName
        boardCreatorName = displayName
        boardCreatorRecordName = memberID.recordName
        boardCreatedDate = Date()
        persist()
    }

    func joinBoard(code: String, displayName: String) async throws {
        try await requireICloudAccount()

        let upperCode = code.uppercased()
        let boardID = CKRecord.ID(recordName: upperCode)

        // Only a board that doesn't exist is "not found"; offline, signed-out
        // or throttled errors propagate as themselves.
        do {
            _ = try await database.record(for: boardID)
        } catch let error as CKError where error.code == .unknownItem {
            throw BoardError.boardNotFound
        }

        let memberID = CKRecord.ID(recordName: "\(upperCode)_\(UUID().uuidString)")
        let memberRecord = makeMemberRecord(id: memberID, displayName: displayName)
        _ = try await database.save(memberRecord)

        // Merge into the latest Board record so concurrent joins don't
        // overwrite each other; the append is idempotent across retries.
        let memberName = memberID.recordName
        do {
            try await saveWithMerge(recordID: boardID) { record in
                var names = BoardMemberFetcher.memberRecordNames(of: record)
                guard !names.contains(memberName) else { return }
                names.append(memberName)
                record[RecordField.memberRecordNames] = names as [String]
            }
        } catch {
            SyncLog.cloudkit.error("joinBoard: board update failed: \(error.localizedDescription, privacy: .public)")
            // Don't leave a member record behind that no board lists.
            do {
                try await database.deleteRecord(withID: memberID)
            } catch let cleanupError {
                SyncLog.cloudkit.error("joinBoard: member cleanup failed: \(cleanupError.localizedDescription, privacy: .public)")
            }
            if let ckError = error as? CKError, ckError.code == .unknownItem {
                throw BoardError.boardNotFound
            }
            throw error
        }

        members = []
        hasFetched = false
        currentBoardCode = upperCode
        myRecordName = memberID.recordName
        myDisplayName = displayName
        persist()
    }

    func fetchBoardMembers() async {
        guard let code = currentBoardCode else { return }

        isLoading = true
        defer {
            // A fetch that outlived its board (left or switched mid-flight)
            // must not mark the next board as loaded.
            if currentBoardCode == code {
                isLoading = false
                hasFetched = true
            }
        }

        do {
            let board = try await BoardMemberFetcher.fetchBoard(
                code: code,
                currentRecordName: myRecordName,
                database: database
            )
            // Don't resurrect a board that was left while this was in flight.
            guard isStillOnBoard(code) else { return }

            boardCreatorName = board.creatorName
            boardCreatorRecordName = board.creatorRecordName
            boardCreatedDate = board.createdDate

            let fetched = board.members
                .deduplicatedByNameAndStats()
                .map { $0.backfillingVo2FromHistory() }

            if members != fetched {
                members = fetched
                SharedDataStore.cacheMembers(fetched)
                WidgetCenter.shared.reloadAllTimelines()
            }
            errorMessage = nil
        } catch {
            guard isStillOnBoard(code) else { return }
            SyncLog.cloudkit.error("fetchBoardMembers failed: \(error.localizedDescription, privacy: .public)")
            errorMessage = "Could not load board."
            members = SharedDataStore.loadCachedMembers()
        }
    }

    /// True while both this instance and the shared store (written by
    /// whichever instance last created, joined or left) are still on `code`.
    private func isStillOnBoard(_ code: String) -> Bool {
        currentBoardCode == code && SharedDataStore.boardCode == code
    }

    func updateMyStats(vo2Max: Double?, weeklyKilometers: Double, weekStart: Date? = nil) async throws {
        guard let recordName = myRecordName else { return }
        let recordID = CKRecord.ID(recordName: recordName)
        // Callers pass the week the kilometers were actually summed over, so a
        // push that lands after a week rollover is still filed under its week.
        let weekStart = weekStart ?? Self.currentWeekStart()

        do {
            try await saveWithMerge(recordID: recordID) { record in
                Self.applyStatsUpdate(
                    to: record,
                    vo2Max: vo2Max,
                    weeklyKilometers: weeklyKilometers,
                    weekStart: weekStart
                )
            }
            errorMessage = nil
        } catch {
            SyncLog.cloudkit.error("updateMyStats failed: \(error.localizedDescription, privacy: .public)")
            errorMessage = "Could not sync your stats."
            throw error
        }
    }

    private func saveWithMerge(
        recordID: CKRecord.ID,
        maxRetries: Int = 3,
        mutate: @escaping @Sendable (CKRecord) -> Void
    ) async throws {
        let db = database
        var attempt = 0

        while true {
            attempt += 1
            try Task.checkCancellation()
            let record: CKRecord
            do {
                record = try await db.record(for: recordID)
            } catch {
                SyncLog.cloudkit.error("fetch before merge failed: \(error.localizedDescription, privacy: .public)")
                throw error
            }

            mutate(record)

            // The async API reports the record's own outcome, and has no
            // non-Sendable callback that would inherit this actor's isolation
            // while CloudKit runs it on one of its own queues.
            do {
                let (saveResults, _) = try await db.modifyRecords(
                    saving: [record],
                    deleting: [],
                    savePolicy: .ifServerRecordUnchanged
                )
                guard let result = saveResults[recordID] else { throw CKError(.internalError) }
                _ = try result.get()
                return
            } catch {
                let recordError = Self.recordError(error, for: recordID)
                guard (recordError as? CKError)?.code == .serverRecordChanged else { throw recordError }
                guard attempt < maxRetries else {
                    SyncLog.cloudkit.fault("serverRecordChanged retries exhausted")
                    throw recordError
                }
                SyncLog.cloudkit.info("serverRecordChanged — retry \(attempt, privacy: .public)")
            }
        }
    }

    /// The error that applies to `recordID` itself. A per-record failure can
    /// arrive wrapped in `.partialFailure`, with the real error (such as
    /// `.serverRecordChanged`) keyed by record ID; the old code never looked
    /// inside, so its conflict retry could not fire.
    nonisolated static func recordError(_ error: any Error, for recordID: CKRecord.ID) -> any Error {
        guard let ckError = error as? CKError, ckError.code == .partialFailure,
              let itemError = ckError.partialErrorsByItemID?[recordID] else { return error }
        return itemError
    }

    nonisolated static func applyStatsUpdate(
        to record: CKRecord,
        vo2Max: Double?,
        weeklyKilometers: Double,
        weekStart: Date
    ) {
        // nil means "no VO2 reading this cycle", never "delete": a failed or
        // empty HealthKit read must not wipe the last known server value.
        if let vo2Max {
            record[RecordField.vo2Max] = vo2Max as CKRecordValue
        }
        record[RecordField.weeklyKilometers] = weeklyKilometers
        record[RecordField.lastUpdated] = Date()

        var history = Self.decodeHistoryRaw(record)
        let incoming = WeeklySnapshot(weekStart: weekStart, weeklyKilometers: weeklyKilometers, vo2Max: vo2Max)
        history = Self.mergeHistory(history, with: incoming)

        if let data = try? JSONEncoder().encode(history), let json = String(data: data, encoding: .utf8) {
            record[RecordField.statsHistory] = json
        }
    }

    /// Union by `weekStart`. For the incoming week, take `max(weeklyKilometers)` across client & server
    /// (weekly distance is monotonic within an open week), and prefer a non-nil incoming vo2Max.
    /// Sorted descending by weekStart, capped to the most recent 52 entries.
    nonisolated static func mergeHistory(_ existing: [WeeklySnapshot], with incoming: WeeklySnapshot) -> [WeeklySnapshot] {
        var byWeek: [Date: WeeklySnapshot] = [:]
        for snap in existing { byWeek[snap.weekStart] = snap }

        if let current = byWeek[incoming.weekStart] {
            byWeek[incoming.weekStart] = WeeklySnapshot(
                weekStart: incoming.weekStart,
                weeklyKilometers: max(current.weeklyKilometers, incoming.weeklyKilometers),
                vo2Max: incoming.vo2Max ?? current.vo2Max
            )
        } else {
            byWeek[incoming.weekStart] = incoming
        }

        let sorted = byWeek.values.sorted { $0.weekStart > $1.weekStart }
        return Array(sorted.prefix(52))
    }

    nonisolated private static func decodeHistoryRaw(_ record: CKRecord) -> [WeeklySnapshot] {
        guard let json = record["statsHistory"] as? String,
              let data = json.data(using: .utf8),
              let history = try? JSONDecoder().decode([WeeklySnapshot].self, from: data) else {
            return []
        }
        return history
    }

    func leaveBoard() async {
        // A second tap while the first leave is still talking to CloudKit
        // must not run the removal twice or clear state under it.
        guard !isLeaving else { return }
        isLeaving = true
        defer { isLeaving = false }

        if let code = currentBoardCode, let recordName = myRecordName {
            do {
                try await removeMemberFromBoard(memberRecordName: recordName, boardCode: code)
            } catch {
                // Leaving is the user's decision; clear local state regardless.
                SyncLog.cloudkit.error("leaveBoard: remote removal failed: \(error.localizedDescription, privacy: .public)")
            }
        }

        currentBoardCode = nil
        myRecordName = nil
        myDisplayName = nil
        boardCreatorName = nil
        boardCreatorRecordName = nil
        boardCreatedDate = nil
        persist()
        members = []
        hasFetched = false
        errorMessage = nil
        isLoading = false
        SharedDataStore.clearCache()
        WidgetCenter.shared.reloadAllTimelines()
    }

    func removeMember(_ member: BoardMember) async {
        guard isCreator, !member.isCurrentUser, let code = currentBoardCode else { return }

        do {
            try await removeMemberFromBoard(memberRecordName: member.id, boardCode: code)
        } catch {
            SyncLog.cloudkit.error("removeMember failed: \(error.localizedDescription, privacy: .public)")
            errorMessage = "Could not remove \(member.displayName). Try again."
            return
        }

        guard currentBoardCode == code else { return }
        errorMessage = nil
        members.removeAll { $0.id == member.id }
        SharedDataStore.cacheMembers(members)
        WidgetCenter.shared.reloadAllTimelines()
    }

    // MARK: - Private Helpers

    private func makeMemberRecord(id: CKRecord.ID, displayName: String) -> CKRecord {
        let record = CKRecord(recordType: "BoardMember", recordID: id)
        record[RecordField.displayName] = displayName
        record[RecordField.weeklyKilometers] = 0.0
        record[RecordField.lastUpdated] = Date()
        return record
    }

    /// Removes a member from the board's list, merged against the latest
    /// server copy, then deletes their member record on a best-effort basis.
    /// Throws when the board list could not be updated.
    private func removeMemberFromBoard(memberRecordName: String, boardCode: String) async throws {
        let boardID = CKRecord.ID(recordName: boardCode)
        do {
            try await saveWithMerge(recordID: boardID) { record in
                var names = BoardMemberFetcher.memberRecordNames(of: record)
                names.removeAll { $0 == memberRecordName }
                record[RecordField.memberRecordNames] = names as [String]
            }
        } catch let error as CKError where error.code == .unknownItem {
            // The board itself is gone, so there is no list to remove from.
            SyncLog.cloudkit.info("board no longer exists; nothing to remove from")
        }

        // The board list is what matters: a member record left behind is
        // invisible. Deleting can fail, e.g. when it belongs to another user.
        do {
            try await database.deleteRecord(withID: CKRecord.ID(recordName: memberRecordName))
        } catch {
            SyncLog.cloudkit.error("member record delete failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Writing to the public database needs a signed-in iCloud account
    /// (reading doesn't), so create and join check up front.
    private func requireICloudAccount() async throws {
        let status = try await container.accountStatus()
        guard status == .available else {
            SyncLog.cloudkit.error("iCloud account unavailable (status \(status.rawValue, privacy: .public))")
            throw BoardError.iCloudUnavailable
        }
    }

    nonisolated static func currentWeekStart() -> Date {
        BoardMember.weekStart(containing: Date())
    }

    private func generateBoardCode() -> String {
        let chars = "ABCDEFGHJKMNPQRSTUVWXYZ23456789"
        return String((0..<6).map { _ in chars.randomElement()! })
    }

}

nonisolated enum BoardError: LocalizedError {
    case boardNotFound
    case iCloudUnavailable

    var errorDescription: String? {
        switch self {
        case .boardNotFound:
            return "No board found with that code."
        case .iCloudUnavailable:
            return "Sign in to iCloud in Settings to create or join a board."
        }
    }
}
