//
//  DashboardView.swift
//  runboard
//
//  Created by Paul Goldschmidt on 03.04.26.
//

import SwiftUI

struct DashboardView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.scenePhase) private var scenePhase

    // Everything that must survive a layout change (folding or unfolding
    // iPhone Duo, rotating, resizing in Split View) lives here, above the
    // layout switch. Scene storage also keeps the stat across relaunches.
    @SceneStorage("dashboard.selectedStat") private var selectedStat: StatType = .weeklyKm
    @State private var showBoardSettings = false
    @State private var lastRefresh: Date?

    private var layout: ScreenLayout {
        ScreenLayout(horizontal: horizontalSizeClass, vertical: verticalSizeClass)
    }

    var body: some View {
        let allMembers = appState.cloudKit.members
        let ranked = allMembers.activeMembers().ranked(by: selectedStat)
        let colors = Theme.memberColors(for: allMembers)
        let rankedMembers = ranked.map(\.member)
        let showsChart = StatsGraphView.hasData(members: rankedMembers, statType: selectedStat)

        ZStack {
            Color.black.ignoresSafeArea()

            switch layout {
            case .stacked:
                VStack(spacing: 0) {
                    header
                    statusBanner
                    statToggle
                        .padding(.horizontal, 20)
                        .padding(.bottom, 16)
                    if showsChart {
                        chart(rankedMembers, colors: colors, height: 200)
                            .padding(.horizontal, 20)
                            .padding(.bottom, 12)
                    }
                    ScrollView {
                        leaderboard(ranked, colors: colors)
                            .padding(.horizontal, 20)
                            .padding(.bottom, 20)
                    }
                    .refreshable { await refresh(force: true) }
                }

            case .scrolling:
                // Landscape on a phone: too short to pin anything, so the
                // header, chart and list scroll together in one column.
                ScrollView {
                    VStack(spacing: 0) {
                        header
                        statusBanner
                        VStack(spacing: 0) {
                            statToggle
                                .padding(.bottom, 16)
                            if showsChart {
                                chart(rankedMembers, colors: colors, height: 200)
                                    .padding(.bottom, 12)
                            }
                            leaderboard(ranked, colors: colors)
                        }
                        .padding(.horizontal, 20)
                        .padding(.bottom, 20)
                    }
                    .readableWidth()
                }
                .refreshable { await refresh(force: true) }

            case .split:
                TwoPaneLayout {
                    VStack(spacing: 0) {
                        Group {
                            header
                            statusBanner
                            statToggle
                                .padding(.horizontal, 20)
                                .padding(.bottom, 16)
                        }
                        .readableWidth()
                        ScrollView {
                            leaderboard(ranked, colors: colors)
                                .padding(.horizontal, 20)
                                .padding(.bottom, 20)
                                .readableWidth()
                        }
                        .refreshable { await refresh(force: true) }
                    }
                } secondary: {
                    insightsPane(ranked, colors: colors, showsChart: showsChart)
                }
            }
        }
        .preferredColorScheme(.dark)
        .task {
            await refresh(force: true)
        }
        .onChange(of: scenePhase) { _, phase in
            // Coming back to the app (also across the Monday rollover) should
            // show a current board without a manual pull-to-refresh.
            guard phase == .active else { return }
            Task { await refresh(force: false) }
        }
        .sheet(isPresented: $showBoardSettings) {
            BoardSettingsView()
        }
    }

    /// `force` is for explicit requests (first appearance, pull-to-refresh);
    /// automatic ones are skipped within a minute of the last refresh.
    private func refresh(force: Bool) async {
        if !force, let lastRefresh, Date().timeIntervalSince(lastRefresh) < 60 { return }
        lastRefresh = Date()
        // Each layout has its own pull-to-refresh, and SwiftUI cancels a
        // refresh when its view is replaced (rotating, folding). Run the sync
        // outside that task so a layout change can't abort it half way; the
        // spinner still waits for it.
        let appState = appState
        await Task { await appState.refreshAndSync() }.value
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 4) {
                Text("RUNBOARD")
                    .font(Theme.title)
                    .foregroundStyle(Theme.accent)
                    .tracking(4)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .accessibilityAddTraits(.isHeader)

                if let code = appState.cloudKit.currentBoardCode {
                    Text(code)
                        .font(Theme.caption)
                        .foregroundStyle(Theme.dimText)
                        .tracking(2)
                        .accessibilityLabel("Board code \(code.map(String.init).joined(separator: " "))")
                }
            }

            Spacer()

            Button {
                showBoardSettings = true
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.title3)
                    .foregroundStyle(Theme.dimText)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Board settings")
        }
        .padding(.leading, 20)
        .padding(.trailing, 8)
        .padding(.top, 12)
        .padding(.bottom, 8)
    }

    @ViewBuilder
    private var statusBanner: some View {
        if let message = appState.cloudKit.errorMessage {
            Text(message.uppercased())
                .font(Theme.font(12))
                .foregroundStyle(Color.orange.opacity(0.9))
                .tracking(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.bottom, 8)
                .transition(.opacity)
        }
    }

    // MARK: - Stat Toggle

    private var statToggle: some View {
        HStack(spacing: 2) {
            ForEach(StatType.allCases, id: \.self) { stat in
                let isSelected = selectedStat == stat
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        selectedStat = stat
                    }
                } label: {
                    Text(stat.rawValue)
                        .font(Theme.caption)
                        .tracking(1)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(isSelected ? Theme.accent.opacity(0.15) : .clear)
                        .foregroundStyle(isSelected ? Theme.accent : Theme.dimText)
                        .contentShape(Rectangle())
                }
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .background(Theme.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Theme.cardBorder, lineWidth: 1)
        )
    }

    // MARK: - Chart

    private func chart(_ members: [BoardMember], colors: [String: Color], height: CGFloat?) -> some View {
        StatsGraphView(members: members, statType: selectedStat, memberColors: colors, chartHeight: height)
    }

    // MARK: - Leaderboard

    @ViewBuilder
    private func leaderboard(_ ranked: [RankedMember], colors: [String: Color]) -> some View {
        if !appState.cloudKit.hasFetched && appState.cloudKit.members.isEmpty {
            VStack(spacing: 12) {
                ProgressView()
                    .tint(Theme.accent)
                Text("LOADING...")
                    .font(Theme.caption)
                    .foregroundStyle(Theme.dimText)
                    .tracking(2)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 60)
        } else if ranked.isEmpty {
            VStack(spacing: 12) {
                Text("NO MEMBERS YET")
                    .font(Theme.body)
                    .foregroundStyle(Theme.dimText)
                    .tracking(2)
                Text("Share your board code\nto invite friends")
                    .font(Theme.caption)
                    .foregroundStyle(Theme.dimText)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 60)
        } else {
            LazyVStack(spacing: 10) {
                ForEach(ranked) { entry in
                    MemberCard(entry: entry, stat: selectedStat, rankColor: colors[entry.id] ?? Theme.dimText)
                }
            }
        }
    }

    // MARK: - Insights Pane (two-pane layout)

    private func insightsPane(_ ranked: [RankedMember], colors: [String: Color], showsChart: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("HISTORY")
                .font(Theme.caption)
                .foregroundStyle(Theme.dimText)
                .tracking(2)
                .accessibilityAddTraits(.isHeader)

            if showsChart {
                chart(ranked.map(\.member), colors: colors, height: nil)
            } else {
                Text("Weekly history shows up here\nonce runs from two weeks are in.")
                    .font(Theme.caption)
                    .foregroundStyle(Theme.dimText)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.cardBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(Theme.cardBorder, lineWidth: 1)
                    )
            }

            boardSummary(ranked)
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .padding(.bottom, 16)
    }

    private func boardSummary(_ ranked: [RankedMember]) -> some View {
        let weekTotal = ranked.reduce(0) { $0 + $1.member.currentWeekKilometers() }
        return HStack(alignment: .center, spacing: 20) {
            if let code = appState.cloudKit.currentBoardCode {
                summaryValue(label: "BOARD CODE", value: code, accent: true)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Board code \(code.map(String.init).joined(separator: " "))")
            }
            summaryValue(label: "RUNNERS", value: "\(ranked.count)")
            summaryValue(label: "BOARD KM", value: StatType.weeklyKm.formatted(weekTotal))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Board total this week, \(StatType.weeklyKm.formatted(weekTotal)) kilometers")

            Spacer(minLength: 0)

            if let code = appState.cloudKit.currentBoardCode {
                ShareLink(item: "Join my Runboard! Code: \(code)") {
                    Image(systemName: "square.and.arrow.up")
                        .font(.title3)
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(Theme.cardBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .stroke(Theme.cardBorder, lineWidth: 1)
                        )
                }
                .accessibilityLabel("Share board code")
            }
        }
        .padding(16)
        .background(Theme.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Theme.cardBorder, lineWidth: 1)
        )
    }

    private func summaryValue(label: String, value: String, accent: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(Theme.font(10))
                .foregroundStyle(Theme.dimText)
                .tracking(1)
            Text(value)
                .font(Theme.headline)
                .foregroundStyle(accent ? Theme.accent : .white)
                .tracking(accent ? 3 : 0)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
    }
}

// MARK: - Member Card

private struct MemberCard: View {
    let entry: RankedMember
    let stat: StatType
    /// The member's chart colour, so the rank matches their line and legend.
    let rankColor: Color

    @ScaledMetric(relativeTo: .title2) private var rankWidth: CGFloat = 32
    @ScaledMetric(relativeTo: .body) private var trophyHeight: CGFloat = 20

    private var member: BoardMember { entry.member }

    var body: some View {
        HStack(spacing: 14) {
            Text("\(entry.rank)")
                .font(Theme.headline)
                .foregroundStyle(rankColor)
                .lineLimit(1)
                .fixedSize()
                .frame(minWidth: rankWidth)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(member.displayName.uppercased())
                        .font(Theme.body)
                        .foregroundStyle(.white)
                        .tracking(1)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)

                    if entry.isLeader {
                        Image("Trophy")
                            .resizable()
                            .scaledToFit()
                            .frame(height: trophyHeight)
                    }
                }

                if member.isCurrentUser {
                    Text("YOU")
                        .font(Theme.font(12))
                        .foregroundStyle(Theme.accent)
                        .tracking(2)
                }
            }
            .layoutPriority(1)

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 2) {
                Text(stat.formatted(entry.value))
                    .font(Theme.headline)
                    .foregroundStyle(entry.value == nil ? Theme.dimText : .white)
                    .lineLimit(1)
                Text(entry.value == nil ? "NO DATA" : stat.unitLabel)
                    .font(Theme.font(12))
                    .foregroundStyle(Theme.dimText)
                    .tracking(1)
                    .lineLimit(1)
            }
        }
        .padding(16)
        .background(Theme.cardBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(member.isCurrentUser ? Theme.accent.opacity(0.4) : Theme.cardBorder, lineWidth: member.isCurrentUser ? 1.5 : 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        var parts = ["Rank \(entry.rank)", member.displayName]
        if member.isCurrentUser { parts.append("you") }
        if entry.isLeader { parts.append("leader") }
        switch (stat, entry.value) {
        case (.weeklyKm, let value?): parts.append("\(stat.formatted(value)) kilometers this week")
        case (.vo2Max, let value?): parts.append("VO2 Max \(stat.formatted(value))")
        case (_, nil): parts.append("no data")
        }
        return parts.joined(separator: ", ")
    }
}

#Preview {
    DashboardView()
        .environment(AppState())
}
