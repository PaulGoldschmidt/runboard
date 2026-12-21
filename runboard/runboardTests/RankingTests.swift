//
//  RankingTests.swift
//  runboardTests
//

import Testing
import Foundation
import SwiftUI
@testable import runboard

struct RankingTests {

    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func member(_ id: String, _ name: String, km: Double = 0, vo2: Double? = nil, joined: Date? = nil) -> BoardMember {
        BoardMember(id: id, displayName: name, vo2Max: vo2, weeklyKilometers: km, lastUpdated: now, joinedDate: joined)
    }

    @Test func ordersByValueDescending() {
        let members = [member("a", "A", km: 5), member("b", "B", km: 20), member("c", "C", km: 12)]
        let ranked = members.ranked(by: .weeklyKm, asOf: now)
        #expect(ranked.map(\.id) == ["b", "c", "a"])
        #expect(ranked.map(\.rank) == [1, 2, 3])
    }

    @Test func tiesShareCompetitionRank() {
        let members = [member("a", "Al", km: 10), member("b", "Bo", km: 10), member("c", "Cy", km: 4)]
        let ranked = members.ranked(by: .weeklyKm, asOf: now)
        #expect(ranked.map(\.rank) == [1, 1, 3])
    }

    @Test func tiesAtDisplayedPrecisionShareRank() {
        // 10.04 and 9.96 both display as "10.0"
        let members = [member("a", "A", km: 10.04), member("b", "B", km: 9.96)]
        #expect(members.ranked(by: .weeklyKm, asOf: now).map(\.rank) == [1, 1])
    }

    @Test func tieOrderIsStableRegardlessOfInputOrder() {
        let x = member("x", "zed", km: 3)
        let y = member("y", "Amy", km: 3)
        let z = member("z", "amy", km: 3)
        let forward = [x, y, z].ranked(by: .weeklyKm, asOf: now).map(\.id)
        let backward = [z, y, x].ranked(by: .weeklyKm, asOf: now).map(\.id)
        #expect(forward == backward)
        #expect(forward.last == "x")
    }

    @Test func membersWithoutDataRankLast() {
        let members = [member("a", "A", vo2: nil), member("b", "B", vo2: 48), member("c", "C", vo2: nil)]
        let ranked = members.ranked(by: .vo2Max, asOf: now)
        #expect(ranked.map(\.id) == ["b", "a", "c"])
        #expect(ranked.map(\.rank) == [1, 2, 2])
        #expect(ranked[1].value == nil)
    }

    @Test func noLeaderWhenNobodyHasRun() {
        let members = [member("a", "A", km: 0), member("b", "B", km: 0)]
        let ranked = members.ranked(by: .weeklyKm, asOf: now)
        #expect(ranked.allSatisfy { $0.rank == 1 })
        #expect(!ranked.contains { $0.isLeader })
    }

    @Test func noLeaderWithoutVo2Data() {
        let ranked = [member("a", "A")].ranked(by: .vo2Max, asOf: now)
        #expect(ranked.first?.isLeader == false)
    }

    @Test func tiedLeadersBothGetTrophy() {
        let ranked = [member("a", "A", km: 8), member("b", "B", km: 8)].ranked(by: .weeklyKm, asOf: now)
        #expect(ranked.allSatisfy { $0.isLeader })
    }

    @Test func colorSlotsFollowJoinOrder() {
        let members = [
            member("late", "L", joined: now),
            member("early", "E", joined: now.addingTimeInterval(-86_400)),
            member("unknown", "U", joined: nil),
        ]
        let slots = members.colorSlots()
        #expect(slots["unknown"] == 0)
        #expect(slots["early"] == 1)
        #expect(slots["late"] == 2)
    }

    @Test func displayedValuesMatchRankTies() {
        // 10.25 rounds up for both the rank key and the display.
        let ranked = [member("a", "A", km: 10.25), member("b", "B", km: 10.3)].ranked(by: .weeklyKm, asOf: now)
        #expect(ranked.map(\.rank) == [1, 1])
        #expect(StatType.weeklyKm.formatted(10.25) == StatType.weeklyKm.formatted(10.3))
        #expect(StatType.vo2Max.formatted(nil) == "---")
    }
}

struct ScreenLayoutTests {
    @Test func portraitPhoneStacks() {
        #expect(ScreenLayout(horizontal: .compact, vertical: .regular) == .stacked)
    }

    @Test func landscapePhonesScroll() {
        #expect(ScreenLayout(horizontal: .compact, vertical: .compact) == .scrolling)
        #expect(ScreenLayout(horizontal: .regular, vertical: .compact) == .scrolling)
    }

    @Test func regularWindowSplits() {
        #expect(ScreenLayout(horizontal: .regular, vertical: .regular) == .split)
    }
}
