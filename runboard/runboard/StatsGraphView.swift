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
    var chartHeight: CGFloat? = nil

    /// Whether any member has enough history for this stat to draw a line.
    static func hasData(members: [BoardMember], statType: StatType) -> Bool {
        members.contains { member in
            member.statsHistory.lazy.filter { statType.value(for: $0) != nil }.prefix(2).count == 2
        }
    }

    var body: some View {
        let (data, pointsPerMember) = chartData
        VStack(spacing: 8) {
            chart(data, pointsPerMember: pointsPerMember)
            legend(memberIDs: Set(pointsPerMember.keys))
        }
        .padding(16)
        .cardStyle()
    }

    // MARK: - Chart

    private func chart(_ data: [ChartPoint], pointsPerMember: [String: Int]) -> some View {
        let yLabel = statType.shortLabel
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
                // A member with a single week has no line to draw; give that
                // point a symbol so it is still visible.
                if pointsPerMember[point.memberID] == 1 {
                    Circle().fill(point.color).frame(width: 6, height: 6)
                }
            }
            .accessibilityLabel(point.memberName)
            .accessibilityValue("\(statType.formatted(point.value)) \(yLabel)")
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
        .frame(minHeight: chartHeight ?? 180, maxHeight: chartHeight ?? .infinity)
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

    /// The points to plot, and how many each member has.
    private var chartData: (points: [ChartPoint], pointsPerMember: [String: Int]) {
        var points: [ChartPoint] = []
        var pointsPerMember: [String: Int] = [:]
        for member in members {
            let color = color(for: member)
            for snapshot in member.statsHistory {
                guard let value = statType.value(for: snapshot) else { continue }
                points.append(ChartPoint(
                    id: "\(member.id)_\(snapshot.weekStart.timeIntervalSince1970)",
                    weekStart: snapshot.weekStart,
                    value: value,
                    memberID: member.id,
                    memberName: member.displayName,
                    color: color
                ))
                pointsPerMember[member.id, default: 0] += 1
            }
        }
        return (points, pointsPerMember)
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
