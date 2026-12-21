//
//  StatsGraphView.swift
//  runboard
//
//  Created by Paul Goldschmidt on 06.04.26.
//

import SwiftUI
import Charts

struct StatsGraphView: View {
    let members: [BoardMember]
    let statType: StatType
    let memberColors: [String: Color]
    /// Fixed chart height; nil lets the chart fill the space it is offered
    /// (the insights pane of the two-pane layout).
    var chartHeight: CGFloat? = 200

    /// Whether any member has enough history for this stat to draw a line.
    static func hasData(members: [BoardMember], statType: StatType) -> Bool {
        members.contains { member in
            member.statsHistory.lazy.filter { Self.value(of: $0, for: statType) != nil }.prefix(2).count == 2
        }
    }

    var body: some View {
        let data = chartData
        VStack(spacing: 8) {
            chart(data)
            legend(memberIDs: Set(data.map(\.memberID)))
        }
        .padding(16)
        .background(Theme.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Theme.cardBorder, lineWidth: 1)
        )
    }

    // MARK: - Chart

    private var yLabel: String {
        statType == .weeklyKm ? "KM" : "VO2"
    }

    private func chart(_ data: [ChartPoint]) -> some View {
        // Members with a single week have no line to draw; give every point
        // a symbol only then, so a lone week is still visible.
        let singlePointMembers = Dictionary(grouping: data, by: \.memberID).filter { $0.value.count == 1 }.keys
        return Chart(data) { point in
            LineMark(
                x: .value("Week", point.weekStart),
                y: .value(yLabel, point.value),
                series: .value("Member", point.memberID)
            )
            .foregroundStyle(point.color)
            // Monotone never overshoots, so a line can't dip below 0 km.
            .interpolationMethod(.monotone)
            .lineStyle(StrokeStyle(lineWidth: 2))
            .symbol {
                if singlePointMembers.contains(point.memberID) {
                    Circle().fill(point.color).frame(width: 6, height: 6)
                }
            }
            .accessibilityLabel(point.memberName)
            .accessibilityValue("\(point.value.formatted(.number.precision(.fractionLength(1)))) \(yLabel)")
        }
        // Distance starts at zero; VO2 Max (roughly 30-60) would otherwise be
        // squashed into the top band of the chart.
        .chartYScale(domain: .automatic(includesZero: statType == .weeklyKm))
        .chartXAxis {
            AxisMarks(values: .automatic) { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                    .foregroundStyle(Theme.cardBorder)
                AxisValueLabel()
                    .font(Theme.font(10))
                    .foregroundStyle(Theme.dimText)
            }
        }
        .chartYAxis {
            AxisMarks(values: .automatic) { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                    .foregroundStyle(Theme.cardBorder)
                AxisValueLabel()
                    .font(Theme.font(10))
                    .foregroundStyle(Theme.dimText)
            }
        }
        .chartLegend(.hidden)
        .frame(height: chartHeight)
        .frame(minHeight: chartHeight == nil ? 180 : nil, maxHeight: chartHeight == nil ? .infinity : nil)
        // New identity per stat type: crossfade between the two datasets
        // instead of morphing one into the other.
        .id(statType)
        .transition(.opacity)
    }

    // MARK: - Legend

    private func legend(memberIDs: Set<String>) -> some View {
        FlowLayout(spacing: 12) {
            ForEach(members.filter { memberIDs.contains($0.id) }) { member in
                HStack(spacing: 6) {
                    Circle()
                        .fill(color(for: member))
                        .frame(width: 8, height: 8)
                    Text(member.displayName.uppercased())
                        .font(Theme.font(10))
                        .foregroundStyle(Theme.dimText)
                        .tracking(1)
                        .lineLimit(1)
                }
            }
        }
        .accessibilityHidden(true)
    }

    // MARK: - Data

    private struct ChartPoint: Identifiable {
        let id: String
        let weekStart: Date
        let value: Double
        let memberID: String
        let memberName: String
        let color: Color
    }

    private func color(for member: BoardMember) -> Color {
        memberColors[member.id] ?? Theme.dimText
    }

    private static func value(of snapshot: WeeklySnapshot, for statType: StatType) -> Double? {
        switch statType {
        case .weeklyKm: return snapshot.weeklyKilometers
        case .vo2Max: return snapshot.vo2Max
        }
    }

    private var chartData: [ChartPoint] {
        members.flatMap { member in
            let color = color(for: member)
            return member.statsHistory.compactMap { snapshot -> ChartPoint? in
                guard let v = Self.value(of: snapshot, for: statType) else { return nil }
                return ChartPoint(
                    id: "\(member.id)_\(snapshot.weekStart.timeIntervalSince1970)",
                    weekStart: snapshot.weekStart,
                    value: v,
                    memberID: member.id,
                    memberName: member.displayName,
                    color: color
                )
            }
        }
    }
}

// MARK: - Flow Layout

fileprivate struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    struct CacheData {
        let rows: [[Int]]
        let sizes: [CGSize]
    }

    func makeCache(subviews: Subviews) -> CacheData {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        return CacheData(rows: [], sizes: sizes)
    }

    func updateCache(_ cache: inout CacheData, subviews: Subviews) {
        cache = CacheData(rows: cache.rows, sizes: subviews.map { $0.sizeThatFits(.unspecified) })
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout CacheData) -> CGSize {
        let rows = computeRows(maxWidth: proposal.width ?? .infinity, sizes: cache.sizes)
        var height: CGFloat = 0
        var widest: CGFloat = 0
        for (index, row) in rows.enumerated() {
            let rowHeight = row.map { cache.sizes[$0].height }.max() ?? 0
            height += rowHeight
            if index < rows.count - 1 { height += spacing }
            let rowWidth = row.map { cache.sizes[$0].width }.reduce(0, +) + spacing * CGFloat(max(row.count - 1, 0))
            widest = max(widest, rowWidth)
        }
        // An unconstrained proposal (ideal size) gets the widest row, not 0.
        return CGSize(width: proposal.width ?? widest, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout CacheData) {
        let rows = computeRows(maxWidth: bounds.width, sizes: cache.sizes)
        var y = bounds.minY
        for row in rows {
            let rowHeight = row.map { cache.sizes[$0].height }.max() ?? 0
            var x = bounds.minX
            for idx in row {
                let size = cache.sizes[idx]
                subviews[idx].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += rowHeight + spacing
        }
    }

    private func computeRows(maxWidth: CGFloat, sizes: [CGSize]) -> [[Int]] {
        var rows: [[Int]] = [[]]
        var currentWidth: CGFloat = 0

        for (index, size) in sizes.enumerated() {
            if currentWidth + size.width > maxWidth && !rows[rows.count - 1].isEmpty {
                rows.append([])
                currentWidth = 0
            }
            rows[rows.count - 1].append(index)
            currentWidth += size.width + spacing
        }
        return rows
    }
}
