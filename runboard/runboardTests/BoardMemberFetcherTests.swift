//
//  BoardMemberFetcherTests.swift
//  runboardTests
//

import Testing
import Foundation
import CloudKit
@testable import runboard

struct BoardMemberFetcherTests {

    private func memberRecord(_ recordName: String, displayName: String? = nil) -> CKRecord {
        let record = CKRecord(recordType: "BoardMember", recordID: CKRecord.ID(recordName: recordName))
        record[RecordField.displayName] = displayName ?? recordName.uppercased()
        record[RecordField.weeklyKilometers] = 5.0
        record[RecordField.lastUpdated] = Date(timeIntervalSince1970: 1_000_000)
        return record
    }

    private func results(
        _ entries: [(String, Result<CKRecord, any Error>)]
    ) -> [CKRecord.ID: Result<CKRecord, any Error>] {
        Dictionary(uniqueKeysWithValues: entries.map { (CKRecord.ID(recordName: $0.0), $0.1) })
    }

    // MARK: - Ordering and failure handling

    @Test func membersFollowBoardOrderNotResultOrder() throws {
        let names = ["c", "a", "d", "b"]
        let fetched = results(names.reversed().map { ($0, .success(memberRecord($0))) })

        let members = try BoardMemberFetcher.orderedMembers(names: names, results: fetched, currentRecordName: nil)

        #expect(members.map(\.id) == names)
    }

    @Test func deletedMemberIsDropped() throws {
        let fetched = results([
            ("a", .success(memberRecord("a"))),
            ("gone", .failure(CKError(.unknownItem))),
            ("b", .success(memberRecord("b"))),
        ])

        let members = try BoardMemberFetcher.orderedMembers(names: ["a", "gone", "b"], results: fetched, currentRecordName: nil)

        #expect(members.map(\.id) == ["a", "b"])
    }

    @Test func transientPerRecordErrorFailsTheWholeFetch() {
        let fetched = results([
            ("a", .success(memberRecord("a"))),
            ("b", .failure(CKError(.networkFailure))),
        ])

        let error = #expect(throws: CKError.self) {
            try BoardMemberFetcher.orderedMembers(names: ["a", "b"], results: fetched, currentRecordName: nil)
        }
        #expect(error?.code == .networkFailure)
    }

    @Test func nonCloudKitPerRecordErrorFailsTheWholeFetch() {
        struct Boom: Error {}
        let fetched = results([("a", .failure(Boom()))])

        #expect(throws: Boom.self) {
            try BoardMemberFetcher.orderedMembers(names: ["a"], results: fetched, currentRecordName: nil)
        }
    }

    @Test func missingResultFailsTheWholeFetch() {
        let fetched = results([("a", .success(memberRecord("a")))])

        #expect(throws: BoardMemberFetcher.FetchError.self) {
            try BoardMemberFetcher.orderedMembers(names: ["a", "b"], results: fetched, currentRecordName: nil)
        }
    }

    @Test func nameListedTwiceYieldsOneMember() throws {
        let fetched = results([("a", .success(memberRecord("a"))), ("b", .success(memberRecord("b")))])

        let members = try BoardMemberFetcher.orderedMembers(names: ["a", "b", "a"], results: fetched, currentRecordName: nil)

        #expect(members.map(\.id) == ["a", "b"])
    }

    @Test func emptyBoardYieldsNoMembers() throws {
        let members = try BoardMemberFetcher.orderedMembers(names: [], results: [:], currentRecordName: nil)
        #expect(members.isEmpty)
    }

    // MARK: - Parsing

    @Test func parsesMemberFields() {
        let record = memberRecord("BOARD1_me", displayName: "Paul")
        record[RecordField.vo2Max] = 52.5
        record[RecordField.weeklyKilometers] = 21.1
        // Default JSONDecoder dates are seconds since the 2001 reference date.
        record[RecordField.statsHistory] = """
            [{"weekStart":700604800,"weeklyKilometers":30,"vo2Max":51},
             {"weekStart":700000000,"weeklyKilometers":10}]
            """

        let member = BoardMemberFetcher.member(from: record, currentRecordName: "BOARD1_me")

        #expect(member.id == "BOARD1_me")
        #expect(member.displayName == "Paul")
        #expect(member.vo2Max == 52.5)
        #expect(member.weeklyKilometers == 21.1)
        #expect(member.lastUpdated == Date(timeIntervalSince1970: 1_000_000))
        #expect(member.isCurrentUser)
        #expect(member.statsHistory.map(\.weeklyKilometers) == [10, 30])
        // Never saved, so CloudKit hasn't stamped a creation date.
        #expect(member.joinedDate == nil)
    }

    @Test func missingFieldsFallBackToDefaults() {
        let record = CKRecord(recordType: "BoardMember", recordID: CKRecord.ID(recordName: "x"))

        let member = BoardMemberFetcher.member(from: record, currentRecordName: "someone-else")

        #expect(member.displayName == "Unknown")
        #expect(member.vo2Max == nil)
        #expect(member.weeklyKilometers == 0)
        #expect(!member.isCurrentUser)
        #expect(member.statsHistory.isEmpty)
    }

    @Test func readsMemberRecordNamesFromBoard() {
        let board = CKRecord(recordType: "Board", recordID: CKRecord.ID(recordName: "BOARD1"))
        #expect(BoardMemberFetcher.memberRecordNames(of: board).isEmpty)

        board[RecordField.memberRecordNames] = ["BOARD1_b", "BOARD1_a"] as [String]
        #expect(BoardMemberFetcher.memberRecordNames(of: board) == ["BOARD1_b", "BOARD1_a"])
    }
}
