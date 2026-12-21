//
//  ContentView.swift
//  runboard
//
//  Created by Paul Goldschmidt on 03.04.26.
//

import SwiftUI

struct ContentView: View {
    @Environment(AppState.self) private var appState
    /// True from tapping CREATE until the creator taps CONTINUE on the
    /// share-code screen. Creating a board sets the board code right away,
    /// which would otherwise swap to the dashboard before that screen shows.
    @State private var isPresentingNewBoard = false

    var body: some View {
        Group {
            if appState.hasCompletedOnboarding && !isPresentingNewBoard {
                DashboardView()
            } else {
                BoardSetupView(isPresentingNewBoard: $isPresentingNewBoard)
            }
        }
        .task {
            guard !appState.seeded else { return }
            await appState.healthKit.requestAuthorization()
        }
    }
}

#Preview {
    ContentView()
        .environment(AppState())
}
