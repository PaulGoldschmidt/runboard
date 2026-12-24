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

    // Everything that must survive a layout change (folding or unfolding
    // iPhone Duo, rotating, resizing in Split View) lives here, above the
    // layout switch. Scene storage also keeps the stat across relaunches.
    @SceneStorage("dashboard.selectedStat") private var selectedStat: StatType = .weeklyKm
    @State private var showBoardSettings = false

    var body: some View {
        let allMembers = appState.cloudKit.members
        let ranked = allMembers.activeMembers().ranked(by: selectedStat)
        let colors = Theme.memberColors(for: allMembers)
        let showsChart = StatsGraphView.hasData(members: ranked.map(\.member), statType: selectedStat)

        ZStack {
            Color.black.ignoresSafeArea()

            switch ScreenLayout(horizontal: horizontalSizeClass, vertical: verticalSizeClass) {
            case .stacked:
                VStack(spacing: 0) {
                    topSection
                    if showsChart {
                        chartSection(ranked, colors: colors)
                    }
                    ScrollView {
                        leaderboardSection(ranked, colors: colors)
                    }
                    .refreshable { await appState.refresh(force: true) }
                }

            case .scrolling:
                // Landscape on a phone: too short to pin anything, so the
                // header, chart and list scroll together in one column.
                ScrollView {
                    VStack(spacing: 0) {
                        topSection
                        if showsChart {
                            chartSection(ranked, colors: colors)
                        }
                        leaderboardSection(ranked, colors: colors)
                    }
                    .readableWidth()
                }
                .refreshable { await appState.refresh(force: true) }

            case .split:
                TwoPaneLayout {
                    VStack(spacing: 0) {
                        topSection
                            .readableWidth()
                        ScrollView {
                            leaderboardSection(ranked, colors: colors)
                                .readableWidth()
                        }
                        .refreshable { await appState.refresh(force: true) }
                    }
                } secondary: {
                    insightsPane(ranked, colors: colors, showsChart: showsChart)
                }
            }
        }
        .preferredColorScheme(.dark)
        .task {
            await appState.refresh(force: true)
        }
        .refreshingOnActivation(appState)
        .sheet(isPresented: $showBoardSettings) {
            BoardSettingsView()
        }
    }

    // MARK: - Sections

    /// Header, sync status and stat toggle.
    private var topSection: some View {
        VStack(spacing: 0) {
            header
            statusBanner
            statToggle
                .padding(.horizontal, 20)
                .padding(.bottom, 16)
        }
    }

    private func chartSection(_ ranked: [RankedMember], colors: [String: Color]) -> some View {
        StatsGraphView(members: ranked.map(\.member), statType: selectedStat, memberColors: colors, chartHeight: 200)
            .padding(.horizontal, 20)
            .padding(.bottom, 12)
    }

    private func leaderboardSection(_ ranked: [RankedMember], colors: [String: Color]) -> some View {
        leaderboard(ranked, colors: colors)
            .padding(.horizontal, 20)
            .padding(.bottom, 20)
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
                        .sectionLabelStyle()
                        .accessibilityLabel(BoardCode.spokenLabel(code))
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
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .cardStyle(cornerRadius: 10)
    }

    // MARK: - Leaderboard

    @ViewBuilder
    private func leaderboard(_ ranked: [RankedMember], colors: [String: Color]) -> some View {
        if !appState.cloudKit.hasFetched && appState.cloudKit.members.isEmpty {
            VStack(spacing: 12) {
                ProgressView()
                    .tint(Theme.accent)
                Text("LOADING...")
                    .sectionLabelStyle()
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
                .sectionLabelStyle()
                .accessibilityAddTraits(.isHeader)

            if showsChart {
                StatsGraphView(members: ranked.map(\.member), statType: selectedStat, memberColors: colors)
            } else {
                Text("Weekly history shows up here\nonce runs from two weeks are in.")
                    .font(Theme.caption)
                    .foregroundStyle(Theme.dimText)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .cardStyle()
            }

            boardSummary(ranked)
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .padding(.bottom, 16)
    }

    private func boardSummary(_ ranked: [RankedMember]) -> some View {
        let weekTotal = ranked.reduce(0) { total, entry in
            // The weekly-km ranking already holds this value.
            total + (selectedStat == .weeklyKm ? entry.value ?? 0 : entry.member.currentWeekKilometers())
        }
        let weekTotalText = StatType.weeklyKm.formatted(weekTotal)
        return HStack(alignment: .center, spacing: 20) {
            if let code = appState.cloudKit.currentBoardCode {
                summaryValue(label: "BOARD CODE", value: code, accent: true)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(BoardCode.spokenLabel(code))
            }
            summaryValue(label: "RUNNERS", value: "\(ranked.count)")
            summaryValue(label: "BOARD KM", value: weekTotalText)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Board total this week, \(weekTotalText) kilometers")

            Spacer(minLength: 0)

            if let code = appState.cloudKit.currentBoardCode {
                ShareLink(item: BoardCode.shareText(code)) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.title3)
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .cardStyle(cornerRadius: 10)
                }
                .accessibilityLabel("Share board code")
            }
        }
        .padding(16)
        .cardStyle()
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

// MARK: - Refresh on return

private struct RefreshOnActivation: ViewModifier {
    let appState: AppState
    // Read here, not in DashboardView, so scene phase changes (app switcher,
    // Control Center) don't re-render the dashboard and its chart.
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content.onChange(of: scenePhase) { _, phase in
            // Coming back to the app (also across the Monday rollover) shows a
            // current board without a manual pull-to-refresh.
            guard phase == .active else { return }
            Task { await appState.refresh() }
        }
    }
}

private extension View {
    func refreshingOnActivation(_ appState: AppState) -> some View {
        modifier(RefreshOnActivation(appState: appState))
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
        .cardStyle(
            border: member.isCurrentUser ? Theme.accent.opacity(0.4) : Theme.cardBorder,
            lineWidth: member.isCurrentUser ? 1.5 : 1
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(entry.accessibilityLabel(stat: stat))
    }
}

#Preview {
    DashboardView()
        .environment(AppState())
}
