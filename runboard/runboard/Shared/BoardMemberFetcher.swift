//
//  BoardMemberFetcher.swift
//  runboard
//
//  Compiled into both the app and the widget extension.
//

import CloudKit
import Foundation

/// Field names of the `Board` and `BoardMember` CloudKit record types.
nonisolated enum RecordField {
    static let displayName = "displayName"
    static let vo2Max = "vo2Max"
    static let weeklyKilometers = "weeklyKilometers"
    static let lastUpdated = "lastUpdated"
    static let creatorName = "creatorName"
    static let creatorRecordName = "creatorRecordName"
    static let memberRecordNames = "memberRecordNames"
    static let statsHistory = "statsHistory"
}

/// A board's metadata and its members, as currently stored in CloudKit.
nonisolated struct FetchedBoard: Sendable {
    let creatorName: String?
    let creatorRecordName: String?
    let createdDate: Date?
    /// Member record names in the order the Board record lists them.
    let memberRecordNames: [String]
    /// Members in `memberRecordNames` order, minus records that no longer
    /// exist, deduplicated and with VO2 Max backfilled, ready to show.
    let members: [BoardMember]
}

extension Error {
    /// CloudKit's "no such record": the one error that means a board or
    /// member is really gone rather than unreachable right now.
    nonisolated var isUnknownItem: Bool {
        (self as? CKError)?.code == .unknownItem
    }
}

/// Reads a board and its members from the public database.
nonisolated enum BoardMemberFetcher {
    enum FetchError: Error {
        /// CloudKit returned no result at all for a requested member record.
        case missingResult(recordName: String)
    }

    /// Member fields the board needs; `creationDate` is system metadata and
    /// always included.
    static let memberKeys: [CKRecord.FieldKey] = [
        RecordField.displayName,
        RecordField.vo2Max,
        RecordField.weeklyKilometers,
        RecordField.lastUpdated,
        RecordField.statsHistory,
    ]

    /// Fetches the Board record, then all of its members in one batched request.
    ///
    /// A member whose record no longer exists (`CKError.unknownItem`) is
    /// dropped. Any other per-record error, or a failure of either request,
    /// throws, so callers keep what they already have instead of caching a
    /// board that is missing members because of a transient error.
    static func fetchBoard(
        code: String,
        currentRecordName: String?,
        database: CKDatabase
    ) async throws -> FetchedBoard {
        let boardRecord = try await database.record(for: CKRecord.ID(recordName: code))
        let names = memberRecordNames(of: boardRecord)

        // Order and duplicates are handled by orderedMembers; the request
        // only needs each record once.
        let ids = Set(names).map { CKRecord.ID(recordName: $0) }
        let results = ids.isEmpty ? [:] : try await database.records(for: ids, desiredKeys: memberKeys)

        return FetchedBoard(
            creatorName: boardRecord[RecordField.creatorName] as? String,
            creatorRecordName: boardRecord[RecordField.creatorRecordName] as? String,
            createdDate: boardRecord.creationDate,
            memberRecordNames: names,
            members: try orderedMembers(names: names, results: results, currentRecordName: currentRecordName)
                .deduplicatedByNameAndStats()
                .map { $0.backfillingVo2FromHistory() }
        )
    }

    static func memberRecordNames(of boardRecord: CKRecord) -> [String] {
        (boardRecord[RecordField.memberRecordNames] as? [String]) ?? []
    }

    /// Turns a batched fetch result into members in `names` order. A name
    /// listed more than once yields one member.
    static func orderedMembers(
        names: [String],
        results: [CKRecord.ID: Result<CKRecord, any Error>],
        currentRecordName: String?
    ) throws -> [BoardMember] {
        var seen = Set<String>()
        var members: [BoardMember] = []
        members.reserveCapacity(names.count)

        for name in names where seen.insert(name).inserted {
            switch results[CKRecord.ID(recordName: name)] {
            case .success(let record):
                members.append(member(from: record, currentRecordName: currentRecordName))
            case .failure(let error) where error.isUnknownItem:
                continue
            case .failure(let error):
                throw error
            case nil:
                throw FetchError.missingResult(recordName: name)
            }
        }
        return members
    }

    static func member(from record: CKRecord, currentRecordName: String?) -> BoardMember {
        let recordName = record.recordID.recordName
        return BoardMember(
            id: recordName,
            displayName: record[RecordField.displayName] as? String ?? "Unknown",
            vo2Max: record[RecordField.vo2Max] as? Double,
            weeklyKilometers: record[RecordField.weeklyKilometers] as? Double ?? 0.0,
            lastUpdated: record[RecordField.lastUpdated] as? Date ?? Date(),
            isCurrentUser: recordName == currentRecordName,
            statsHistory: [WeeklySnapshot].decodedHistory(fromJSON: record[RecordField.statsHistory] as? String),
            joinedDate: record.creationDate
        )
    }
}
