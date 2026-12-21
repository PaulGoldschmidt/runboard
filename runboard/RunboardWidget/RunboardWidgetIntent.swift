//
//  RunboardWidgetIntent.swift
//  RunboardWidget
//
//  Created by Paul Goldschmidt on 06.04.26.
//

import AppIntents
import WidgetKit

enum WidgetStatType: String, AppEnum {
    case weeklyKm = "weeklyKm"
    case vo2Max = "vo2Max"

    static var typeDisplayRepresentation: TypeDisplayRepresentation {
        "Stat Type"
    }

    static var caseDisplayRepresentations: [WidgetStatType: DisplayRepresentation] {
        [
            .weeklyKm: "Weekly KM",
            .vo2Max: "VO2 Max"
        ]
    }

    var fullLabel: String {
        switch self {
        case .weeklyKm: return "WEEKLY KM"
        case .vo2Max: return "VO2 MAX"
        }
    }

    var shortLabel: String {
        switch self {
        case .weeklyKm: return "KM"
        case .vo2Max: return "VO2"
        }
    }

    var unitLabel: String {
        switch self {
        case .weeklyKm: return "KM"
        case .vo2Max: return "ML/KG/MIN"
        }
    }

    /// The app-side stat this widget option ranks by.
    var statType: StatType {
        switch self {
        case .weeklyKm: return .weeklyKm
        case .vo2Max: return .vo2Max
        }
    }

    /// Locale-aware ("47,2" in German). The small widget drops VO2's decimal.
    func formattedValue(_ value: Double?, compact: Bool = false) -> String {
        statType.formatted(value, fractionDigits: compact && self == .vo2Max ? 0 : 1)
    }
}

struct RunboardWidgetIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Runboard Leaderboard"
    static let description: IntentDescription = "Shows your running leaderboard."

    @Parameter(title: "Stat", default: .weeklyKm)
    var statType: WidgetStatType
}
