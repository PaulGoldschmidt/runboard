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
    /// Set when this device finds it is no longer on its board (the creator
    /// removed it, or the board is gone). Shown on the setup screen until
    /// dismissed; persisted so a removal found by a background sync is shown
    /// at the next launch.
    var removalNotice: RemovalNotice? {
        didSet { SharedDataStore.removalNotice = removalNotice }
    }

    private let container = CKContainer(identifier: SharedDataStore.cloudKitContainerID)
    private var database: CKDatabase { container.publicCloudDatabase }

    var hasBoard: Bool { currentBoardCode != nil }
    var isCreator: Bool { myRecordName != nil && myRecordName == boardCreatorRecordName }

    init() {
        currentBoardCode = SharedDataStore.boardCode
        myRecordName = SharedDataStore.myRecordName
        myDisplayName = SharedDataStore.displayName
        removalNotice = SharedDataStore.removalNotice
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

        adoptBoard(code: code, recordName: memberID.recordName, displayName: displayName)
        boardCreatorName = displayName
        boardCreatorRecordName = memberID.recordName
        boardCreatedDate = Date()
    }

    func joinBoard(code: String, displayName: String) async throws {
        try await requireICloudAccount()

        let upperCode = code.uppercased()
        let boardID = CKRecord.ID(recordName: upperCode)

        // Only a board that doesn't exist is "not found"; offline, signed-out
        // or throttled errors propagate as themselves.
        do {
            _ = try await database.record(for: boardID)
        } catch let error where error.isUnknownItem {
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
            throw error.isUnknownItem ? BoardError.boardNotFound : error
        }

        adoptBoard(code: upperCode, recordName: memberID.recordName, displayName: displayName)
    }

    /// Makes a just created or joined board this device's board, starting the
    /// dashboard from a loading state rather than a previous board.
    private func adoptBoard(code: String, recordName: String, displayName: String) {
        members = []
        hasFetched = false
        removalNotice = nil
        currentBoardCode = code
        myRecordName = recordName
        myDisplayName = displayName
        persist()
    }

    func fetchBoardMembers() async {
        guard let code = currentBoardCode else { return }
        let recordName = myRecordName

        isLoading = true
        defer {
            // A fetch that outlived its board (left or switched mid-flight)
            // must not mark the next board as loaded.
            if isStillOnBoard(code, as: recordName) {
                isLoading = false
                hasFetched = true
            }
        }

        do {
            let board = try await BoardMemberFetcher.fetchBoard(
                code: code,
                currentRecordName: recordName,
                database: database
            )
            // Don't resurrect a board that was left while this was in flight.
            guard isStillOnBoard(code, as: recordName) else { return }

            // The board loaded fine but no longer lists us: the creator
            // removed this member. Stop syncing to it and say so.
            if let me = recordName, !board.memberRecordNames.contains(me) {
                handleRemoval(from: code, reason: .removedByCreator)
                return
            }

            boardCreatorName = board.creatorName
            boardCreatorRecordName = board.creatorRecordName
            boardCreatedDate = board.createdDate

            let fetched = board.members

            if members != fetched {
                members = fetched
                SharedDataStore.cacheMembers(fetched)
                WidgetCenter.shared.reloadAllTimelines()
            }
            errorMessage = nil
        } catch {
            guard isStillOnBoard(code, as: recordName) else { return }
            // Only a definite "no such board" ends membership; offline,
            // throttled or signed-out errors never do.
            if error.isUnknownItem {
                handleRemoval(from: code, reason: .boardDeleted)
                return
            }
            SyncLog.cloudkit.error("fetchBoardMembers failed: \(error.localizedDescription, privacy: .public)")
            errorMessage = "Could not load board."
            members = SharedDataStore.loadCachedMembers()
        }
    }

    /// False once the board was left, switched or dropped while a request
    /// for it was in flight; its result must then be discarded. The member
    /// record tells a rejoin of the same board apart: a member list read before
    /// the rejoin lacks the new record, which would look like a removal.
    private func isStillOnBoard(_ code: String, as recordName: String?) -> Bool {
        currentBoardCode == code && myRecordName == recordName
    }

    // MARK: - Removal

    /// Ends membership locally after the board dropped this member: clears
    /// the board (so no further uploads go to it), the cache, the widget and
    /// pending retries, and leaves a notice for the setup screen (persisted,
    /// so one found by a background sync shows at the next launch).
    private func handleRemoval(from code: String, reason: RemovalNotice.Reason) {
        SyncLog.cloudkit.info("no longer on board \(code, privacy: .public): \(reason.rawValue, privacy: .public)")
        removalNotice = RemovalNotice(boardCode: code, reason: reason, date: Date())
        clearLocalBoard()
        Task { await RetryQueue.shared.clear() }
    }

    func dismissRemovalNotice() {
        removalNotice = nil
    }

    /// - Parameter recomputedWeeks: fresh HealthKit totals for past weeks, to
    ///   correct weeks already in the history (deleted or edited runs).
    func updateMyStats(
        vo2Max: Double?,
        weeklyKilometers: Double,
        weekStart: Date? = nil,
        recomputedWeeks: [WeeklySnapshot] = []
    ) async throws {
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
                    weekStart: weekStart,
                    recomputedWeeks: recomputedWeeks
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
        weekStart: Date,
        timeZone: TimeZone = .current,
        recomputedWeeks: [WeeklySnapshot] = []
    ) {
        // nil means "no VO2 reading this cycle", never "delete": a failed or
        // empty HealthKit read must not wipe the last known server value.
        if let vo2Max {
            record[RecordField.vo2Max] = vo2Max as CKRecordValue
        }
        record[RecordField.weeklyKilometers] = weeklyKilometers
        record[RecordField.lastUpdated] = Date()

        var history = [WeeklySnapshot].decodedHistory(fromJSON: record[RecordField.statsHistory] as? String)
        // The sender's time zone rides along with the week, so viewers in
        // other zones can tell when this week ends on the sender's clock.
        let incoming = WeeklySnapshot(
            weekStart: weekStart,
            weeklyKilometers: weeklyKilometers,
            vo2Max: vo2Max,
            timeZone: timeZone.identifier
        )
        history = Self.mergeHistory(history, with: incoming, recomputed: recomputedWeeks)

        if let json = history.encodedJSON() {
            record[RecordField.statsHistory] = json
        }
    }

    /// Merges by week (`WeekKey`, so a week written from two time zones is
    /// still one week). The incoming week replaces the stored one: a member
    /// record has a single writer, its member's own device, whose HealthKit
    /// total is authoritative, so deleting a run lowers the week again.
    /// `recomputed` carries that device's fresh totals for past weeks; they
    /// correct weeks already in the history (deleted or edited runs) but never
    /// add weeks, so a chart doesn't suddenly backfill a year. VO2 Max is kept
    /// unless the incoming week brings a reading. Newest first, at most 52.
    nonisolated static func mergeHistory(
        _ existing: [WeeklySnapshot],
        with incoming: WeeklySnapshot,
        recomputed: [WeeklySnapshot] = []
    ) -> [WeeklySnapshot] {
        var byWeek: [WeekKey: WeeklySnapshot] = [:]
        for snap in existing {
            guard let other = byWeek[snap.weekKey] else {
                byWeek[snap.weekKey] = snap
                continue
            }
            // Older versions keyed weeks by exact date, so travel could store
            // one week twice; keep the fuller entry.
            var kept = snap.weeklyKilometers >= other.weeklyKilometers ? snap : other
            kept.vo2Max = kept.vo2Max ?? snap.vo2Max ?? other.vo2Max
            byWeek[snap.weekKey] = kept
        }

        for fresh in recomputed where fresh.weekKey != incoming.weekKey {
            guard var stored = byWeek[fresh.weekKey] else { continue }
            stored.weeklyKilometers = fresh.weeklyKilometers
            byWeek[fresh.weekKey] = stored
        }

        var current = incoming
        current.vo2Max = incoming.vo2Max ?? byWeek[incoming.weekKey]?.vo2Max
        byWeek[incoming.weekKey] = current

        let sorted = byWeek.values.sorted { $0.weekStart > $1.weekStart }
        return Array(sorted.prefix(WeeklySnapshot.historyLimit))
    }

    func leaveBoard() async {
        let code = currentBoardCode
        let recordName = myRecordName
        // Forget the board first: a request still in flight for it then sees
        // it's no longer this device's board and drops its result, rather
        // than reading our own departure as a removal. Leaving is the user's
        // decision, so a failed remote update doesn't undo it.
        clearLocalBoard()
        removalNotice = nil
        guard let code, let recordName else { return }
        do {
            try await removeMemberFromBoard(memberRecordName: recordName, boardCode: code)
        } catch {
            SyncLog.cloudkit.error("leaveBoard: remote removal failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Forgets the board on this device: identity, cache and widget.
    private func clearLocalBoard() {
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
        } catch let error where error.isUnknownItem {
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
