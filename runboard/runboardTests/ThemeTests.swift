//
//  ThemeTests.swift
//  runboardTests
//
//  Created by Paul Goldschmidt on 06.04.26.
//

import Testing
import SwiftUI
@testable import runboard

struct ThemeTests {

    @Test func chartColorsCount() {
        #expect(Theme.chartColors.count == 12)
    }

    @Test func firstSlotsUseTheAccents() {
        #expect(Theme.chartColor(forIndex: 0) == Theme.accent)
        #expect(Theme.chartColor(forIndex: 1) == Theme.secondaryAccent)
    }

    @Test func chartColorWrapsAround() {
        #expect(Theme.chartColor(forIndex: 12) == Theme.chartColor(forIndex: 0))
        #expect(Theme.chartColor(forIndex: 13) == Theme.chartColor(forIndex: 1))
        #expect(Theme.chartColor(forIndex: 24) == Theme.chartColor(forIndex: 0))
    }
}
