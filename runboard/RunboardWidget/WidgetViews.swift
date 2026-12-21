//
//  WidgetViews.swift
//  RunboardWidget
//
//  Created by Paul Goldschmidt on 06.04.26.
//

import SwiftUI
import WidgetKit

// MARK: - Leaderboard Slice

/// Returns up to `limit` rows with their real ranks. If the current user is outside the
/// top `limit`, the last slot is replaced with the user's own row so they always see themselves.
private func leaderboardRows(from ranked: [RankedMember], limit: Int) -> [RankedMember] {
    guard ranked.count > limit else { return ranked }
    let top = Array(ranked.prefix(limit))
    if top.contains(where: { $0.member.isCurrentUser }) { return top }
    guard let me = ranked.first(where: { $0.member.isCurrentUser }) else { return top }
    return Array(ranked.prefix(limit - 1)) + [me]
}

private func rowAccessibilityLabel(_ row: RankedMember, statType: WidgetStatType) -> String {
    var parts = ["Rank \(row.rank)", row.member.displayName]
    if row.member.isCurrentUser { parts.append("you") }
    if row.isLeader { parts.append("leader") }
    parts.append(row.value == nil ? "no data" : "\(statType.formattedValue(row.value)) \(statType.shortLabel)")
    return parts.joined(separator: ", ")
}

// MARK: - Entry View Router

struct RunboardWidgetEntryView: View {
    @Environment(\.widgetFamily) var family
    let entry: RunboardEntry

    var body: some View {
        if entry.boardCode == nil && !entry.isPlaceholder {
            noBoardView
        } else {
            switch family {
            case .systemSmall:
                SmallWidgetView(entry: entry)
            case .systemMedium:
                MediumWidgetView(entry: entry)
            case .systemLarge:
                LargeWidgetView(entry: entry)
            default:
                SmallWidgetView(entry: entry)
            }
        }
    }

    private var noBoardView: some View {
        VStack(spacing: 8) {
            Text("RUNBOARD")
                .font(Theme.font(16))
                .foregroundStyle(Theme.accent)
                .tracking(2)
            Text("OPEN APP\nTO GET STARTED")
                .font(Theme.font(11))
                .foregroundStyle(Theme.dimText)
                .tracking(1)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Small Widget

struct SmallWidgetView: View {
    let entry: RunboardEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("RUNBOARD")
                    .font(Theme.font(13))
                    .foregroundStyle(Theme.accent)
                    .tracking(2)
                Spacer()
                Text(entry.statType.shortLabel)
                    .font(Theme.font(9))
                    .foregroundStyle(Theme.dimText)
                    .tracking(1)
            }
            .padding(.bottom, 8)

            let rows = leaderboardRows(from: entry.ranked, limit: 5)
            let colors = entry.memberColors
            VStack(spacing: 6) {
                ForEach(rows) { row in
                    smallMemberRow(row, color: colors[row.id] ?? Theme.dimText)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(rowAccessibilityLabel(row, statType: entry.statType))
                }
            }

            Spacer(minLength: 0)
        }
        .redacted(reason: entry.isPlaceholder ? .placeholder : [])
    }

    private func smallMemberRow(_ row: RankedMember, color: Color) -> some View {
        let member = row.member
        return HStack(spacing: 6) {
            Text("\(row.rank)")
                .font(Theme.font(14))
                .foregroundStyle(color)
                .fixedSize()
                .frame(minWidth: 16, alignment: .leading)

            Text(member.displayName.uppercased())
                .font(Theme.font(11))
                .foregroundStyle(member.isCurrentUser ? Theme.accent : .white)
                .tracking(0.5)
                .lineLimit(1)

            if row.isLeader {
                Image("Trophy")
                    .resizable()
                    .scaledToFit()
                    .frame(height: 12)
            }

            Spacer(minLength: 0)

            Text(entry.statType.formattedValue(row.value, compact: true))
                .font(Theme.font(12))
                .foregroundStyle(.white)
        }
    }
}

// MARK: - Medium Widget

struct MediumWidgetView: View {
    let entry: RunboardEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("RUNBOARD")
                    .font(Theme.font(16))
                    .foregroundStyle(Theme.accent)
                    .tracking(2)
                if let code = entry.boardCode {
                    Text(code)
                        .font(Theme.font(10))
                        .foregroundStyle(Theme.dimText)
                        .tracking(1)
                }
                Spacer()
                Text(entry.statType.fullLabel)
                    .font(Theme.font(9))
                    .foregroundStyle(Theme.dimText)
                    .tracking(1)
            }
            .padding(.horizontal, 6)
            .padding(.bottom, 8)

            let rows = leaderboardRows(from: entry.ranked, limit: 5)
            let colors = entry.memberColors
            VStack(spacing: 5) {
                ForEach(rows) { row in
                    mediumMemberRow(row, color: colors[row.id] ?? Theme.dimText)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(rowAccessibilityLabel(row, statType: entry.statType))
                }
            }

            Spacer(minLength: 0)
        }
        .redacted(reason: entry.isPlaceholder ? .placeholder : [])
    }

    private func mediumMemberRow(_ row: RankedMember, color: Color) -> some View {
        let member = row.member
        return HStack(spacing: 8) {
            Text("\(row.rank)")
                .font(Theme.font(13))
                .foregroundStyle(color)
                .fixedSize()
                .frame(minWidth: 18, alignment: .leading)

            Text(member.displayName.uppercased())
                .font(Theme.font(12))
                .foregroundStyle(member.isCurrentUser ? Theme.accent : .white)
                .tracking(0.5)
                .lineLimit(1)

            if row.isLeader {
                Image("Trophy")
                    .resizable()
                    .scaledToFit()
                    .frame(height: 14)
            }

            if member.isCurrentUser {
                Text("YOU")
                    .font(Theme.font(8))
                    .foregroundStyle(Theme.accent)
                    .tracking(1)
            }

            Spacer(minLength: 0)

            Text(entry.statType.formattedValue(row.value))
                .font(Theme.font(13))
                .foregroundStyle(.white)

            Text(entry.statType.unitLabel)
                .font(Theme.font(8))
                .foregroundStyle(Theme.dimText)
                .tracking(0.5)
        }
        .padding(.vertical, 2)
        .padding(.horizontal, 6)
        .background(
            member.isCurrentUser
                ? RoundedRectangle(cornerRadius: 6).fill(Theme.accent.opacity(0.08))
                : nil
        )
        .overlay(
            member.isCurrentUser
                ? RoundedRectangle(cornerRadius: 6).stroke(Theme.accent.opacity(0.3), lineWidth: 0.5)
                : nil
        )
    }
}

// MARK: - Large Widget

struct LargeWidgetView: View {
    let entry: RunboardEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("RUNBOARD")
                        .font(Theme.font(20))
                        .foregroundStyle(Theme.accent)
                        .tracking(3)
                    if let code = entry.boardCode {
                        Text(code)
                            .font(Theme.font(10))
                            .foregroundStyle(Theme.dimText)
                            .tracking(2)
                    }
                }
                Spacer()
                Text(entry.statType.fullLabel)
                    .font(Theme.font(10))
                    .foregroundStyle(Theme.secondaryAccent)
                    .tracking(1)
            }
            .padding(.bottom, 12)

            let rows = leaderboardRows(from: entry.ranked, limit: 8)
            let colors = entry.memberColors
            VStack(spacing: 6) {
                ForEach(rows) { row in
                    largeMemberCard(row, color: colors[row.id] ?? Theme.dimText)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(rowAccessibilityLabel(row, statType: entry.statType))
                }
            }

            Spacer(minLength: 0)
        }
        .redacted(reason: entry.isPlaceholder ? .placeholder : [])
    }

    private func largeMemberCard(_ row: RankedMember, color: Color) -> some View {
        let member = row.member
        return HStack(spacing: 10) {
            Text("\(row.rank)")
                .font(Theme.font(16))
                .foregroundStyle(color)
                .fixedSize()
                .frame(minWidth: 24, alignment: .leading)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(member.displayName.uppercased())
                        .font(Theme.font(13))
                        .foregroundStyle(.white)
                        .tracking(0.5)
                        .lineLimit(1)

                    if row.isLeader {
                        Image("Trophy")
                            .resizable()
                            .scaledToFit()
                            .frame(height: 14)
                    }
                }

                if member.isCurrentUser {
                    Text("YOU")
                        .font(Theme.font(8))
                        .foregroundStyle(Theme.accent)
                        .tracking(2)
                }
            }

            Spacer(minLength: 0)

            VStack(alignment: .trailing, spacing: 1) {
                Text(entry.statType.formattedValue(row.value))
                    .font(Theme.font(15))
                    .foregroundStyle(.white)
                Text(entry.statType.unitLabel)
                    .font(Theme.font(8))
                    .foregroundStyle(Theme.dimText)
                    .tracking(1)
            }
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 10)
        .background(Theme.cardBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(
                    member.isCurrentUser ? Theme.accent.opacity(0.4) : Theme.cardBorder,
                    lineWidth: member.isCurrentUser ? 1 : 0.5
                )
        )
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

// MARK: - Previews

#Preview("Small", as: .systemSmall) {
    RunboardWidget()
} timeline: {
    RunboardEntry(
        date: .now,
        members: RunboardTimelineProvider.placeholderMembers,
        boardCode: "ABC123",
        statType: .weeklyKm,
        isPlaceholder: false
    )
}

#Preview("Medium", as: .systemMedium) {
    RunboardWidget()
} timeline: {
    RunboardEntry(
        date: .now,
        members: RunboardTimelineProvider.placeholderMembers,
        boardCode: "ABC123",
        statType: .weeklyKm,
        isPlaceholder: false
    )
}

#Preview("Large", as: .systemLarge) {
    RunboardWidget()
} timeline: {
    RunboardEntry(
        date: .now,
        members: RunboardTimelineProvider.placeholderMembers,
        boardCode: "ABC123",
        statType: .weeklyKm,
        isPlaceholder: false
    )
}
