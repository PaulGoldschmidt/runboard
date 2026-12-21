//
//  SharedModels.swift
//  runboard
//
//  Created by Paul Goldschmidt on 03.04.26.
//

import Foundation

nonisolated struct WeeklySnapshot: Codable, Equatable, Identifiable {
    /// Monday 00:00 of the week, in the sender's time zone at the time.
    let weekStart: Date
    var weeklyKilometers: Double
    var vo2Max: Double?
    /// The sender's time zone identifier when this week was written. Lets
    /// every viewer judge "is this still their week" by the sender's clock.
    /// nil for weeks written by app versions before 1.0.5.
    var timeZone: String? = nil
    var id: Date { weekStart }

    var weekKey: WeekKey { WeekKey(weekStart: weekStart) }
}

/// An ISO week (year + week number), the same whichever time zone its start
/// was computed in.
nonisolated struct WeekKey: Hashable, Comparable, Sendable {
    let year: Int
    let week: Int

    private static let utcCalendar: Calendar = {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    /// The week that starts at `weekStart` (Monday 00:00 in any time zone).
    /// Midweek of every zone's week (UTC-12 to UTC+14) falls in the same
    /// UTC ISO week, so starts from different zones get the same key.
    init(weekStart: Date) {
        let midweek = weekStart.addingTimeInterval(3.5 * 86_400)
        let components = Self.utcCalendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: midweek)
        year = components.yearForWeekOfYear ?? 0
        week = components.weekOfYear ?? 0
    }

    /// The week `date` falls in, by the clock of `timeZone`.
    init(containing date: Date, in timeZone: TimeZone) {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = timeZone
        let components = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
        year = components.yearForWeekOfYear ?? 0
        week = components.weekOfYear ?? 0
    }

    static func < (a: WeekKey, b: WeekKey) -> Bool {
        (a.year, a.week) < (b.year, b.week)
    }
}

nonisolated struct BoardMember: Identifiable, Codable, Equatable {
    let id: String
    var displayName: String
    var vo2Max: Double?
    var weeklyKilometers: Double
    var lastUpdated: Date
    var isCurrentUser: Bool = false
    var statsHistory: [WeeklySnapshot] = []
    var joinedDate: Date?
}

nonisolated enum StatType: String, CaseIterable, Sendable {
    case weeklyKm = "WEEKLY KM"
    case vo2Max = "VO2 MAX"

    /// The value a member is ranked by, or nil when they have no data for it.
    func value(for member: BoardMember, asOf now: Date = Date()) -> Double? {
        switch self {
        case .weeklyKm: return member.currentWeekKilometers(asOf: now)
        case .vo2Max: return member.vo2Max
        }
    }

    /// One decimal in the user's locale ("47,2" in German), "---" for no data.
    func formatted(_ value: Double?, fractionDigits: Int = 1) -> String {
        guard let value else { return "---" }
        // Same rule as the ranking key (roundedToTenth), so values that read
        // the same always share a rank.
        return value.formatted(
            .number.precision(.fractionLength(fractionDigits)).rounded(rule: .toNearestOrAwayFromZero)
        )
    }

    var unitLabel: String {
        switch self {
        case .weeklyKm: return "KM"
        case .vo2Max: return "ML/KG/MIN"
        }
    }
}

nonisolated private func roundedToTenth(_ value: Double) -> Double {
    (value * 10).rounded() / 10
}

nonisolated private struct DedupBucketKey: Hashable {
    let name: String
    let weeklyKm: Double
}

nonisolated extension Array where Element == BoardMember {
    /// Merges entries that share the same normalized name and weeklyKm (rounded to 1 decimal).
    /// VO2 Max is treated as a wildcard when nil — `nil` merges with any non-nil value.
    /// If two entries in the same name+km group carry distinct non-nil VO2 values, the group
    /// is treated as a real conflict and all entries are preserved.
    func deduplicatedByNameAndStats() -> [BoardMember] {
        guard count > 1 else { return self }

        let keyFor: (BoardMember) -> DedupBucketKey = { member in
            DedupBucketKey(
                name: member.displayName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                weeklyKm: roundedToTenth(member.weeklyKilometers)
            )
        }
        let groups = Dictionary(grouping: self, by: keyFor)

        // Emit groups in first-occurrence order; iterating groups.values directly
        // would randomize the order per process (seeded dictionary hashing).
        var emitted = Set<DedupBucketKey>()
        var result: [BoardMember] = []
        result.reserveCapacity(groups.count)
        for member in self {
            let key = keyFor(member)
            guard emitted.insert(key).inserted, let group = groups[key] else { continue }
            if group.count == 1 {
                result.append(group[0])
                continue
            }
            let distinctVo2s = Set(group.compactMap { $0.vo2Max.map(roundedToTenth) })
            if distinctVo2s.count <= 1 {
                result.append(BoardMember.merge(group))
            } else {
                result.append(contentsOf: group)
            }
        }
        return result
    }
}

nonisolated extension Array where Element == WeeklySnapshot {
    /// Decodes the statsHistory JSON stored on a member record, sorted by week
    /// ascending. Returns [] for missing or undecodable payloads.
    static func decodedHistory(fromJSON json: String?) -> [WeeklySnapshot] {
        guard let json,
              let data = json.data(using: .utf8),
              let history = try? JSONDecoder().decode([WeeklySnapshot].self, from: data) else {
            return []
        }
        return history.sorted { $0.weekStart < $1.weekStart }
    }
}

nonisolated extension BoardMember {
    /// Fills a missing flat vo2Max from the newest history entry, for members
    /// whose flat field was wiped by an app version that cleared it on failed
    /// HealthKit reads. Must run AFTER deduplication: dedup treats a nil vo2 as
    /// a merge wildcard, and backfilling first would turn wiped ghost records
    /// into false vo2 conflicts that resurface as duplicate rows.
    func backfillingVo2FromHistory() -> BoardMember {
        guard vo2Max == nil,
              let historic = statsHistory.last(where: { $0.vo2Max != nil })?.vo2Max else { return self }
        var filled = self
        filled.vo2Max = historic
        return filled
    }
}

nonisolated extension BoardMember {
    /// Kilometers to show for the running week. `weeklyKilometers` is whatever
    /// this member's own device last pushed, for the week of their newest
    /// history entry. It counts while that is still the current week by the
    /// sender's own clock (so a friend in another time zone keeps their total
    /// until their Monday, not the viewer's), and as 0 once their week is over
    /// until they sync again.
    func currentWeekKilometers(asOf now: Date = Date()) -> Double {
        if let latest = statsHistory.max(by: { $0.weekStart < $1.weekStart }),
           let identifier = latest.timeZone,
           let senderZone = TimeZone(identifier: identifier) {
            return latest.weekKey == WeekKey(containing: now, in: senderZone) ? weeklyKilometers : 0
        }
        // Records from app versions that didn't store the sender's time zone:
        // judge by the viewer's week.
        return lastUpdated >= Self.weekStart(containing: now) ? weeklyKilometers : 0
    }

    static func weekStart(containing date: Date, in timeZone: TimeZone = .current) -> Date {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = timeZone
        let components = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
        return calendar.date(from: components) ?? date
    }
}

nonisolated extension Array where Element == BoardMember {
    /// Members whose data is fresh enough to show on the board. Members who
    /// haven't submitted anything for `days` days (default: two weeks) are
    /// hidden; the current user is always kept so their own row stays visible.
    func activeMembers(within days: Int = 14, asOf now: Date = Date()) -> [BoardMember] {
        let cutoff = now.addingTimeInterval(-Double(days) * 86_400)
        return filter { $0.isCurrentUser || $0.lastUpdated > cutoff }
    }
}

// MARK: - Ranking

/// One leaderboard row: a member, the value they are ranked by, and their rank.
nonisolated struct RankedMember: Identifiable, Equatable, Sendable {
    /// Standard competition rank (1, 1, 3): members whose values are equal at
    /// the displayed precision share a rank. Members without data rank last.
    let rank: Int
    let member: BoardMember
    /// nil when the member has no data for the stat (e.g. no VO2 Max reading).
    let value: Double?

    var id: String { member.id }

    /// Only an actual lead earns the trophy: a 0 km Monday tie or a board
    /// without VO2 data has no leader.
    var isLeader: Bool { rank == 1 && (value ?? 0) > 0 }
}

nonisolated extension Array where Element == BoardMember {
    /// Shared by the app and the widget so both show the same order and ranks.
    /// Order: higher value first, members without data last, then by name and
    /// record id, so equal values never reshuffle between refreshes.
    func ranked(by stat: StatType, asOf now: Date = Date()) -> [RankedMember] {
        // Ranks compare values at the precision the UI shows (one decimal).
        let entries = map { (member: $0, value: stat.value(for: $0, asOf: now), key: stat.value(for: $0, asOf: now).map(roundedToTenth)) }
        let sorted = entries.sorted { a, b in
            switch (a.key, b.key) {
            case let (x?, y?) where x != y: return x > y
            case (.some, nil): return true
            case (nil, .some): return false
            default:
                let byName = a.member.displayName.localizedCaseInsensitiveCompare(b.member.displayName)
                if byName != .orderedSame { return byName == .orderedAscending }
                return a.member.id < b.member.id
            }
        }

        var result: [RankedMember] = []
        result.reserveCapacity(sorted.count)
        for (index, entry) in sorted.enumerated() {
            let rank: Int
            if index > 0, let previous = result.last, sorted[index - 1].key == entry.key {
                rank = previous.rank
            } else {
                rank = index + 1
            }
            result.append(RankedMember(rank: rank, member: entry.member, value: entry.value))
        }
        return result
    }

    /// Chart/legend colour slots in join order over the full member list, so a
    /// member keeps their colour when ranks change or inactive members hide.
    func colorSlots() -> [String: Int] {
        let stableOrder = sorted {
            ($0.joinedDate ?? .distantPast, $0.id) < ($1.joinedDate ?? .distantPast, $1.id)
        }
        var slots: [String: Int] = [:]
        for (index, member) in stableOrder.enumerated() {
            slots[member.id] = index
        }
        return slots
    }
}

nonisolated extension BoardMember {
    fileprivate static func merge(_ group: [BoardMember]) -> BoardMember {
        let canonical = group.max { a, b in
            if a.isCurrentUser != b.isCurrentUser { return b.isCurrentUser }
            if a.lastUpdated != b.lastUpdated { return a.lastUpdated < b.lastUpdated }
            return a.id > b.id
        }!

        let vo2 = group
            .filter { $0.vo2Max != nil }
            .max { $0.lastUpdated < $1.lastUpdated }
            .flatMap { $0.vo2Max }

        var historyByWeek: [Date: (snapshot: WeeklySnapshot, updated: Date)] = [:]
        for member in group {
            for snap in member.statsHistory {
                if let existing = historyByWeek[snap.weekStart], existing.updated >= member.lastUpdated {
                    continue
                }
                historyByWeek[snap.weekStart] = (snap, member.lastUpdated)
            }
        }

        return BoardMember(
            id: canonical.id,
            displayName: canonical.displayName,
            vo2Max: vo2,
            weeklyKilometers: canonical.weeklyKilometers,
            lastUpdated: group.lazy.map(\.lastUpdated).max()!,
            isCurrentUser: group.contains { $0.isCurrentUser },
            statsHistory: historyByWeek.values.map(\.snapshot).sorted { $0.weekStart < $1.weekStart },
            joinedDate: group.compactMap(\.joinedDate).min()
        )
    }
}
