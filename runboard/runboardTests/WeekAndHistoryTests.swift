//
//  WeekAndHistoryTests.swift
//  runboardTests
//

import Testing
import Foundation
import CloudKit
@testable import runboard

private let berlin = TimeZone(identifier: "Europe/Berlin")!
private let losAngeles = TimeZone(identifier: "America/Los_Angeles")!
private let kiritimati = TimeZone(identifier: "Pacific/Kiritimati")! // UTC+14
private let utcMinus12 = TimeZone(identifier: "Etc/GMT+12")!

/// Wednesday 2026-12-16 12:00 UTC.
private let midDecember = Date(timeIntervalSince1970: 1_797_422_400)

// MARK: - WeekKey

struct WeekKeyTests {

    @Test func weekStartsFromEveryZoneShareOneKey() {
        let keys = [berlin, losAngeles, kiritimati, utcMinus12, TimeZone(identifier: "UTC")!].map {
            WeekKey(weekStart: BoardMember.weekStart(containing: midDecember, in: $0))
        }
        #expect(Set(keys).count == 1)
    }

    @Test func keyOfAWeekStartMatchesTheWeekContainingIt() {
        for zone in [berlin, losAngeles, kiritimati, utcMinus12] {
            for offset in stride(from: 0.0, to: 14 * 86_400, by: 9 * 3_600) {
                let date = midDecember.addingTimeInterval(offset)
                let start = BoardMember.weekStart(containing: date, in: zone)
                #expect(WeekKey(weekStart: start) == WeekKey(containing: date, in: zone))
            }
        }
    }

    @Test func adjacentWeeksDiffer() {
        let start = BoardMember.weekStart(containing: midDecember, in: berlin)
        let next = Calendar(identifier: .iso8601).date(byAdding: .weekOfYear, value: 1, to: start)!
        #expect(WeekKey(weekStart: start) < WeekKey(weekStart: next))
    }
}

// MARK: - Sender's week

struct SenderTimeZoneWeekTests {

    /// Monday 2026-12-14 00:00 in Los Angeles.
    private let laWeekStart = BoardMember.weekStart(containing: midDecember, in: losAngeles)

    private func laMember(km: Double) -> BoardMember {
        BoardMember(
            id: "la", displayName: "LA", vo2Max: nil, weeklyKilometers: km,
            lastUpdated: laWeekStart.addingTimeInterval(6 * 86_400 + 18 * 3_600),
            statsHistory: [WeeklySnapshot(weekStart: laWeekStart, weeklyKilometers: km, vo2Max: nil, timeZone: losAngeles.identifier)]
        )
    }

    @Test func countsUntilTheSendersOwnMonday() {
        // Sunday 20:00 in LA is already Monday morning in Berlin.
        let sundayEveningLA = laWeekStart.addingTimeInterval(6 * 86_400 + 20 * 3_600)
        #expect(WeekKey(containing: sundayEveningLA, in: berlin) != WeekKey(containing: sundayEveningLA, in: losAngeles))
        #expect(laMember(km: 30).currentWeekKilometers(asOf: sundayEveningLA) == 30)
    }

    @Test func resetsAtTheSendersMonday() {
        let mondayLA = laWeekStart.addingTimeInterval(7 * 86_400 + 3_600)
        #expect(laMember(km: 30).currentWeekKilometers(asOf: mondayLA) == 0)
    }

    @Test func historyWithoutTimeZoneFallsBackToLastUpdated() {
        let start = BoardMember.weekStart(containing: midDecember)
        let member = BoardMember(
            id: "old", displayName: "Old", vo2Max: nil, weeklyKilometers: 12,
            lastUpdated: start.addingTimeInterval(3_600),
            statsHistory: [WeeklySnapshot(weekStart: start, weeklyKilometers: 12, vo2Max: nil)]
        )
        #expect(member.currentWeekKilometers(asOf: start.addingTimeInterval(86_400)) == 12)
        #expect(member.currentWeekKilometers(asOf: start.addingTimeInterval(8 * 86_400)) == 0)
    }
}

// MARK: - History merge

struct HistoryMergeTests {

    private let calendar = Calendar(identifier: .iso8601)
    private var thisWeek: Date { BoardMember.weekStart(containing: midDecember, in: berlin) }
    private func week(_ offset: Int) -> Date { calendar.date(byAdding: .weekOfYear, value: offset, to: thisWeek)! }
    private func snap(_ start: Date, _ km: Double, vo2: Double? = nil) -> WeeklySnapshot {
        WeeklySnapshot(weekStart: start, weeklyKilometers: km, vo2Max: vo2, timeZone: berlin.identifier)
    }

    @Test func deletedRunLowersTheCurrentWeek() {
        let merged = CloudKitManager.mergeHistory([snap(week(0), 20, vo2: 50)], with: snap(week(0), 15))
        #expect(merged.count == 1)
        #expect(merged[0].weeklyKilometers == 15)
        #expect(merged[0].vo2Max == 50)
    }

    @Test func recomputedTotalsCorrectPastWeeksWithoutBackfilling() {
        let existing = [snap(week(-1), 30, vo2: 48), snap(week(0), 10)]
        let recomputed = [snap(week(-2), 5), snap(week(-1), 22), snap(week(0), 999)]
        let merged = CloudKitManager.mergeHistory(existing, with: snap(week(0), 12), recomputed: recomputed)
        #expect(merged.map(\.weeklyKilometers) == [12, 22])
        #expect(merged[1].vo2Max == 48)
    }

    @Test func aWeekWrittenFromTwoTimeZonesIsOneWeek() {
        let laStart = BoardMember.weekStart(containing: midDecember, in: losAngeles)
        #expect(laStart != thisWeek)
        let merged = CloudKitManager.mergeHistory([snap(thisWeek, 10)], with: WeeklySnapshot(weekStart: laStart, weeklyKilometers: 12, vo2Max: nil, timeZone: losAngeles.identifier))
        #expect(merged.count == 1)
        #expect(merged[0].weeklyKilometers == 12)
    }

    @Test func legacyDuplicateWeeksCollapse() {
        let shifted = thisWeek.addingTimeInterval(-9 * 3_600)
        let existing = [
            WeeklySnapshot(weekStart: shifted, weeklyKilometers: 8, vo2Max: 51),
            WeeklySnapshot(weekStart: thisWeek, weeklyKilometers: 10, vo2Max: nil),
        ]
        let merged = CloudKitManager.mergeHistory(existing, with: snap(week(1), 3))
        #expect(merged.count == 2)
        #expect(merged[1].weeklyKilometers == 10)
        #expect(merged[1].vo2Max == 51)
    }

    @Test func keepsTheNewest52Weeks() {
        let existing = (-60 ... -1).map { snap(week($0), Double(-$0)) }
        let merged = CloudKitManager.mergeHistory(existing, with: snap(week(0), 1))
        #expect(merged.count == 52)
        #expect(merged.first?.weekStart == week(0))
    }

    @Test func pushStoresTheSendersTimeZone() throws {
        let record = CKRecord(recordType: "BoardMember", recordID: CKRecord.ID(recordName: "m"))
        CloudKitManager.applyStatsUpdate(to: record, vo2Max: nil, weeklyKilometers: 7, weekStart: thisWeek, timeZone: losAngeles)
        let history = [WeeklySnapshot].decodedHistory(fromJSON: record["statsHistory"] as? String)
        #expect(history.count == 1)
        #expect(history[0].timeZone == losAngeles.identifier)
    }
}

// MARK: - HealthKit weekly totals

struct WeeklyTotalsTests {

    private let calendar = Calendar(identifier: .iso8601)

    @Test func everyWeekInTheWindowGetsATotal() {
        let start = BoardMember.weekStart(containing: midDecember)
        let middle = calendar.date(byAdding: .weekOfYear, value: 1, to: start)!
        let last = calendar.date(byAdding: .weekOfYear, value: 2, to: start)!
        let weeks = HealthKitManager.weeklyTotals(
            metersByWeek: [middle: 12_500], from: start, through: last,
            foundAnyRuns: true, calendar: calendar
        )
        #expect(weeks.map(\.weekStart) == [start, middle, last])
        #expect(weeks.map(\.weeklyKilometers) == [0, 12.5, 0])
    }

    @Test func noRunsAtAllCorrectsNothing() {
        // Revoked read access looks like "no runs"; it must not zero a history.
        let start = BoardMember.weekStart(containing: midDecember)
        let weeks = HealthKitManager.weeklyTotals(
            metersByWeek: [:], from: start, through: start,
            foundAnyRuns: false, calendar: calendar
        )
        #expect(weeks.isEmpty)
    }
}

// MARK: - Removal notice

struct RemovalNoticeStoreTests {

    @Test func roundTripsAndClears() {
        let suite = "test.runboard.\(UUID().uuidString)"
        let original = SharedDataStore.defaults
        SharedDataStore.defaults = UserDefaults(suiteName: suite)!
        defer {
            SharedDataStore.defaults = original
            UserDefaults().removePersistentDomain(forName: suite)
        }

        #expect(SharedDataStore.removalNotice == nil)
        let notice = RemovalNotice(boardCode: "ABC123", reason: .removedByCreator, date: Date(timeIntervalSince1970: 1_000))
        SharedDataStore.removalNotice = notice
        #expect(SharedDataStore.removalNotice == notice)
        SharedDataStore.removalNotice = nil
        #expect(SharedDataStore.removalNotice == nil)
    }
}
