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
    @State private var createdCode: String?
    @State private var isLoading = false
    @State private var errorMessage: String?
    @FocusState private var focusedField: Field?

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
                    .background(Theme.cardBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.cardBorder, lineWidth: 1))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(16)
        .background(Color.orange.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.orange.opacity(0.35), lineWidth: 1))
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
                Text("CREATE BOARD")
                    .font(Theme.headline)
                    .tracking(2)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(Theme.accent)
                    .foregroundStyle(.black)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }

            Button {
                withAnimation { mode = .join }
            } label: {
                Text("JOIN BOARD")
                    .font(Theme.headline)
                    .tracking(2)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(Theme.cardBackground)
                    .foregroundStyle(.white)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(Theme.cardBorder, lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }
        }
    }

    // MARK: - Create Board

    private var createBoardView: some View {
        VStack(spacing: 20) {
            Text("YOUR NAME")
                .font(Theme.caption)
                .foregroundStyle(Theme.dimText)
                .tracking(2)

            TextField("", text: $displayName, prompt: Text("Enter name").foregroundStyle(Theme.dimText))
                .font(Theme.body)
                .foregroundStyle(.white)
                .padding(14)
                .background(Theme.cardBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(Theme.cardBorder, lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .autocorrectionDisabled()
                .textInputAutocapitalization(.words)
                .textContentType(.givenName)
                .focused($focusedField, equals: .name)
                .submitLabel(.go)
                .onSubmit { if canCreate { Task { await createBoard() } } }

            if let errorMessage {
                Text(errorMessage)
                    .font(Theme.caption)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
            }

            Button {
                Task { await createBoard() }
            } label: {
                Group {
                    if isLoading {
                        ProgressView()
                            .tint(.black)
                    } else {
                        Text("CREATE")
                            .font(Theme.headline)
                            .tracking(2)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(canCreate ? Theme.accent : Theme.dimText)
                .foregroundStyle(.black)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .disabled(!canCreate || isLoading)

            backButton
        }
    }

    // MARK: - Join Board

    private var joinBoardView: some View {
        VStack(spacing: 20) {
            Text("BOARD CODE")
                .font(Theme.caption)
                .foregroundStyle(Theme.dimText)
                .tracking(2)

            TextField("", text: $joinCode, prompt: Text("XXXXXX").foregroundStyle(Theme.dimText))
                .font(Theme.headline)
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .padding(14)
                .background(Theme.cardBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(Theme.cardBorder, lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 10))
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
                .font(Theme.caption)
                .foregroundStyle(Theme.dimText)
                .tracking(2)

            TextField("", text: $displayName, prompt: Text("Enter name").foregroundStyle(Theme.dimText))
                .font(Theme.body)
                .foregroundStyle(.white)
                .padding(14)
                .background(Theme.cardBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(Theme.cardBorder, lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .autocorrectionDisabled()
                .textInputAutocapitalization(.words)
                .textContentType(.givenName)
                .focused($focusedField, equals: .name)
                .submitLabel(.join)
                .onSubmit { if canJoin { Task { await joinBoard() } } }

            if let errorMessage {
                Text(errorMessage)
                    .font(Theme.caption)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
            }

            Button {
                Task { await joinBoard() }
            } label: {
                Group {
                    if isLoading {
                        ProgressView()
                            .tint(.black)
                    } else {
                        Text("JOIN")
                            .font(Theme.headline)
                            .tracking(2)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(canJoin ? Theme.accent : Theme.dimText)
                .foregroundStyle(.black)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .disabled(!canJoin || isLoading)

            backButton
        }
    }

    // MARK: - Board Created

    private func boardCreatedView(code: String) -> some View {
        VStack(spacing: 20) {
            Text("YOUR BOARD CODE")
                .font(Theme.caption)
                .foregroundStyle(Theme.dimText)
                .tracking(2)

            Text(code)
                .font(Theme.font(48))
                .foregroundStyle(Theme.accent)
                .tracking(8)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .textSelection(.enabled)
                .accessibilityLabel("Board code \(code.map(String.init).joined(separator: " "))")

            Text("Share this code with your friends so they can join your board.")
                .font(Theme.caption)
                .foregroundStyle(Theme.dimText)
                .multilineTextAlignment(.center)

            ShareLink(item: "Join my Runboard! Code: \(code)") {
                Text("SHARE CODE")
                    .font(Theme.body)
                    .tracking(2)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(Theme.cardBackground)
                    .foregroundStyle(.white)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(Theme.cardBorder, lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            }

            Button {
                // Hand over to the dashboard (ContentView gates on this).
                isPresentingNewBoard = false
            } label: {
                Text("CONTINUE")
                    .font(Theme.headline)
                    .tracking(2)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(Theme.accent)
                    .foregroundStyle(.black)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }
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
            createdCode = appState.cloudKit.currentBoardCode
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
