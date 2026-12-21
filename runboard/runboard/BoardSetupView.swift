//
//  BoardSetupView.swift
//  runboard
//
//  Created by Paul Goldschmidt on 03.04.26.
//

import SwiftUI

struct BoardSetupView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Binding var isPresentingNewBoard: Bool
    @State private var displayName = ""
    @State private var joinCode = ""
    @State private var mode: Mode = .none
    @State private var isLoading = false
    @State private var errorMessage: String?
    @FocusState private var focusedField: Field?

    /// The new board's code while its share screen is up.
    private var createdCode: String? {
        isPresentingNewBoard ? appState.cloudKit.currentBoardCode : nil
    }

    enum Mode {
        case none, create, join
    }

    enum Field {
        case code, name
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            switch ScreenLayout(horizontal: horizontalSizeClass, vertical: verticalSizeClass) {
            case .split:
                // Wide window (iPhone Duo open): brand on one side, form on
                // the other, each kept on its own side of the fold.
                TwoPaneLayout(horizontalRatio: 0.5, verticalRatio: 0.4) {
                    logo
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } secondary: {
                    scrollingForm(showsLogo: false)
                }
            case .stacked, .scrolling:
                scrollingForm(showsLogo: true)
            }
        }
        .preferredColorScheme(.dark)
    }

    private var logo: some View {
        VStack(spacing: 8) {
            Text("RUNBOARD")
                .font(Theme.title)
                .foregroundStyle(Theme.accent)
                .tracking(4)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .accessibilityAddTraits(.isHeader)

            Text("COMPETE WITH FRIENDS")
                .font(Theme.caption)
                .foregroundStyle(Theme.dimText)
                .tracking(2)
        }
    }

    /// Scrolls so the fields and buttons stay reachable with the keyboard up,
    /// in landscape and at large text sizes; centred while everything fits.
    private func scrollingForm(showsLogo: Bool) -> some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 32) {
                    Spacer(minLength: 0)
                    if showsLogo {
                        logo
                        Spacer(minLength: 0)
                    }
                    if let notice = appState.cloudKit.removalNotice, createdCode == nil {
                        removalBanner(notice)
                    }
                    formContent
                    Spacer(minLength: 0)
                }
                .padding(24)
                .frame(maxWidth: Theme.formWidth)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    /// Tells a member who was dropped from their board why they're back here.
    private func removalBanner(_ notice: RemovalNotice) -> some View {
        let removed = notice.reason == .removedByCreator
        return VStack(spacing: 10) {
            Text(removed ? "REMOVED FROM BOARD \(notice.boardCode)" : "BOARD \(notice.boardCode) IS GONE")
                .font(Theme.caption)
                .foregroundStyle(Color.orange)
                .tracking(1)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            Text(removed
                 ? "The board's creator removed you, so your runs are no longer shared there. Create or join another board."
                 : "This board no longer exists, so your runs are no longer shared. Create or join another board.")
                .font(Theme.caption)
                .foregroundStyle(Theme.dimText)
                .multilineTextAlignment(.center)
            Button {
                withAnimation { appState.cloudKit.dismissRemovalNotice() }
            } label: {
                Text("OK")
                    .font(Theme.caption)
                    .tracking(2)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 28)
                    .padding(.vertical, 8)
                    .cardStyle(cornerRadius: 8)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(16)
        .cardStyle(fill: Color.orange.opacity(0.08), border: Color.orange.opacity(0.35))
        .transition(.opacity)
    }

    @ViewBuilder
    private var formContent: some View {
        if let createdCode {
            boardCreatedView(code: createdCode)
        } else {
            switch mode {
            case .none:
                modeSelectionView
            case .create:
                createBoardView
            case .join:
                joinBoardView
            }
        }
    }

    // MARK: - Mode Selection

    private var modeSelectionView: some View {
        VStack(spacing: 16) {
            Button {
                withAnimation { mode = .create }
            } label: {
                wideLabel("CREATE BOARD", filled: true)
            }

            Button {
                withAnimation { mode = .join }
            } label: {
                wideLabel("JOIN BOARD", filled: false)
            }
        }
    }

    // MARK: - Create Board

    private var createBoardView: some View {
        VStack(spacing: 20) {
            Text("YOUR NAME")
                .sectionLabelStyle()
            nameField(submitLabel: .go) { Task { await createBoard() } }
            errorText
            primaryButton("CREATE", enabled: canCreate) { await createBoard() }
            backButton
        }
    }

    // MARK: - Join Board

    private var joinBoardView: some View {
        VStack(spacing: 20) {
            Text("BOARD CODE")
                .sectionLabelStyle()

            TextField("", text: $joinCode, prompt: Text("XXXXXX").foregroundStyle(Theme.dimText))
                .font(Theme.headline)
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .padding(14)
                .cardStyle(cornerRadius: 10)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.characters)
                .focused($focusedField, equals: .code)
                .submitLabel(.next)
                .onSubmit { focusedField = .name }
                .onChange(of: joinCode) { _, newValue in
                    let cleaned = String(newValue.filter { !$0.isWhitespace }.prefix(6)).uppercased()
                    if cleaned != newValue { joinCode = cleaned }
                }
                .accessibilityLabel("Board code")

            Text("YOUR NAME")
                .sectionLabelStyle()
            nameField(submitLabel: .join) { Task { await joinBoard() } }
            errorText
            primaryButton("JOIN", enabled: canJoin) { await joinBoard() }
            backButton
        }
    }

    // MARK: - Board Created

    private func boardCreatedView(code: String) -> some View {
        VStack(spacing: 20) {
            Text("YOUR BOARD CODE")
                .sectionLabelStyle()

            Text(code)
                .font(Theme.font(48))
                .foregroundStyle(Theme.accent)
                .tracking(8)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .textSelection(.enabled)
                .accessibilityLabel(BoardCode.spokenLabel(code))

            Text("Share this code with your friends so they can join your board.")
                .font(Theme.caption)
                .foregroundStyle(Theme.dimText)
                .multilineTextAlignment(.center)

            ShareLink(item: BoardCode.shareText(code)) {
                wideLabel("SHARE CODE", filled: false, font: Theme.body)
            }

            Button {
                // Hand over to the dashboard (ContentView gates on this).
                isPresentingNewBoard = false
            } label: {
                wideLabel("CONTINUE", filled: true)
            }
        }
    }

    // MARK: - Controls

    private func nameField(submitLabel: SubmitLabel, onSubmit: @escaping () -> Void) -> some View {
        TextField("", text: $displayName, prompt: Text("Enter name").foregroundStyle(Theme.dimText))
            .font(Theme.body)
            .foregroundStyle(.white)
            .padding(14)
            .cardStyle(cornerRadius: 10)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.words)
            .textContentType(.givenName)
            .focused($focusedField, equals: .name)
            .submitLabel(submitLabel)
            .onSubmit(onSubmit)
    }

    @ViewBuilder
    private var errorText: some View {
        if let errorMessage {
            Text(errorMessage)
                .font(Theme.caption)
                .foregroundStyle(.red)
                .multilineTextAlignment(.center)
        }
    }

    /// The form's action: accent when it can run, a spinner while it runs.
    private func primaryButton(_ title: String, enabled: Bool, action: @escaping () async -> Void) -> some View {
        Button {
            Task { await action() }
        } label: {
            Group {
                if isLoading {
                    ProgressView()
                        .tint(.black)
                } else {
                    Text(title)
                        .font(Theme.headline)
                        .tracking(2)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(enabled ? Theme.accent : Theme.dimText, in: RoundedRectangle(cornerRadius: 12))
            .foregroundStyle(.black)
        }
        .disabled(!enabled || isLoading)
    }

    /// A full-width button label: accent-filled for the main action, a card
    /// for the secondary one.
    @ViewBuilder
    private func wideLabel(_ title: String, filled: Bool, font: Font = Theme.headline) -> some View {
        let text = Text(title)
            .font(font)
            .tracking(2)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
        if filled {
            text
                .foregroundStyle(.black)
                .background(Theme.accent, in: RoundedRectangle(cornerRadius: 12))
        } else {
            text
                .foregroundStyle(.white)
                .cardStyle()
        }
    }

    // MARK: - Helpers

    private var backButton: some View {
        Button {
            withAnimation {
                mode = .none
                errorMessage = nil
            }
        } label: {
            Text("BACK")
                .font(Theme.caption)
                .foregroundStyle(Theme.dimText)
                .tracking(2)
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
                .contentShape(Rectangle())
        }
    }

    private var trimmedName: String {
        displayName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canCreate: Bool {
        !trimmedName.isEmpty
    }

    private var canJoin: Bool {
        joinCode.count == 6 && !trimmedName.isEmpty
    }

    private func createBoard() async {
        guard canCreate, !isLoading else { return }
        focusedField = nil
        isLoading = true
        errorMessage = nil
        // Keep this screen up through the board-code handover below.
        isPresentingNewBoard = true
        do {
            try await appState.cloudKit.createBoard(displayName: trimmedName)
        } catch let error as BoardError {
            isPresentingNewBoard = false
            errorMessage = error.localizedDescription
        } catch {
            isPresentingNewBoard = false
            errorMessage = "Failed to create board. Check your connection."
        }
        isLoading = false
    }

    private func joinBoard() async {
        guard canJoin, !isLoading else { return }
        focusedField = nil
        isLoading = true
        errorMessage = nil
        do {
            try await appState.cloudKit.joinBoard(code: joinCode, displayName: trimmedName)
        } catch let error as BoardError {
            errorMessage = error.localizedDescription
        } catch {
            errorMessage = "Failed to join board. Check your connection."
        }
        isLoading = false
    }
}

#Preview {
    BoardSetupView(isPresentingNewBoard: .constant(false))
        .environment(AppState())
}
