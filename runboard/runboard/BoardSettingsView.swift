//
//  BoardSettingsView.swift
//  runboard
//

import SwiftUI

/// Board code, members and leave action. One scrolling list, so it fits any
/// member count, Dynamic Type size and window shape; system bars, so iPhone
/// Duo can place them around its cameras and the fold.
struct BoardSettingsView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @State private var confirmLeave = false
    @State private var isLeaving = false

    private var cloudKit: CloudKitManager { appState.cloudKit }

    var body: some View {
        NavigationStack {
            List {
                if let code = cloudKit.currentBoardCode {
                    Section {
                        codeBlock(code)
                    }
                    .listRowBackground(Theme.cardBackground)
                }

                if cloudKit.boardCreatorName != nil || cloudKit.boardCreatedDate != nil {
                    Section {
                        if let creator = cloudKit.boardCreatorName {
                            infoRow(label: "CREATED BY", value: creator.uppercased())
                        }
                        if let date = cloudKit.boardCreatedDate {
                            infoRow(label: "ON", value: date.formatted(date: .abbreviated, time: .omitted).uppercased())
                        }
                    }
                    .listRowBackground(Theme.cardBackground)
                }

                Section {
                    let activeIDs = Set(cloudKit.members.activeMembers().map(\.id))
                    ForEach(sortedMembers) { member in
                        memberRow(member, isActive: activeIDs.contains(member.id))
                            .swipeActions(edge: .trailing) {
                                if cloudKit.isCreator && !member.isCurrentUser {
                                    Button(role: .destructive) {
                                        Task { await cloudKit.removeMember(member) }
                                    } label: {
                                        Label("Remove", systemImage: "trash")
                                    }
                                }
                            }
                    }
                } header: {
                    sectionHeader("MEMBERS")
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        if let error = cloudKit.errorMessage {
                            Text(error)
                                .font(Theme.font(12))
                                .foregroundStyle(Color.orange.opacity(0.9))
                        }
                        if cloudKit.isCreator && cloudKit.members.count > 1 {
                            Text("Swipe left on a member to remove them.")
                                .font(Theme.font(12))
                                .foregroundStyle(Theme.dimText)
                        }
                    }
                }
                .listRowBackground(Theme.cardBackground)
                .listRowSeparatorTint(Theme.cardBorder)

                Section {
                    if let healthStatus = healthStatusText {
                        Text(healthStatus)
                            .font(Theme.caption)
                            .foregroundStyle(Theme.dimText)
                    }
                    leaveButton
                }
                .listRowBackground(Theme.cardBackground)
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Color.black)
            .readableWidth(Theme.readableWidth)
            .background(Color.black.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("BOARD SETTINGS")
                        .font(Theme.body)
                        .foregroundStyle(.white)
                        .tracking(2)
                        .accessibilityAddTraits(.isHeader)
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") {
                        dismiss()
                    }
                    .tint(Theme.dimText)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color.black, for: .navigationBar)
        }
        .presentationBackground(Color.black)
        .preferredColorScheme(.dark)
        .confirmationDialog("Leave this board?", isPresented: $confirmLeave, titleVisibility: .visible) {
            Button("Leave Board", role: .destructive) {
                Task { await leave() }
            }
        } message: {
            Text("Your stats are removed from the board. You can rejoin later with the code.")
        }
    }

    // MARK: - Rows

    private func codeBlock(_ code: String) -> some View {
        VStack(spacing: 10) {
            Text("BOARD CODE")
                .font(Theme.caption)
                .foregroundStyle(Theme.dimText)
                .tracking(2)

            Text(code)
                .font(Theme.font(40))
                .foregroundStyle(Theme.accent)
                .tracking(6)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .textSelection(.enabled)
                .accessibilityLabel("Board code \(code.map(String.init).joined(separator: " "))")

            ShareLink(item: "Join my Runboard! Code: \(code)") {
                Text("SHARE CODE")
                    .font(Theme.caption)
                    .tracking(2)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .background(Theme.cardBackground)
                    .foregroundStyle(.white)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Theme.cardBorder, lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
    }

    private func infoRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(Theme.caption)
                .foregroundStyle(Theme.dimText)
                .tracking(1)
            Spacer()
            Text(value)
                .font(Theme.caption)
                .foregroundStyle(.white)
                .tracking(1)
                .multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
    }

    private func memberRow(_ member: BoardMember, isActive: Bool) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(member.displayName.uppercased())
                    .font(Theme.body)
                    .foregroundStyle(isActive ? .white : Theme.dimText)
                    .tracking(1)
                    .lineLimit(1)
                Group {
                    if let joined = member.joinedDate {
                        Text("JOINED \(joined.formatted(date: .abbreviated, time: .omitted).uppercased())")
                    }
                    if !isActive {
                        Text("INACTIVE, HIDDEN FROM THE BOARD")
                    }
                }
                .font(Theme.font(12))
                .foregroundStyle(Theme.dimText)
                .tracking(1)
            }
            Spacer()
            if member.isCurrentUser {
                Text("YOU")
                    .font(Theme.font(12))
                    .foregroundStyle(Theme.accent)
                    .tracking(2)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(Theme.caption)
            .foregroundStyle(Theme.dimText)
            .tracking(2)
    }

    private var leaveButton: some View {
        Button(role: .destructive) {
            confirmLeave = true
        } label: {
            HStack {
                Spacer()
                if isLeaving {
                    ProgressView()
                        .tint(.red)
                } else {
                    Text("LEAVE BOARD")
                        .font(Theme.body)
                        .tracking(2)
                }
                Spacer()
            }
            .padding(.vertical, 6)
            .foregroundStyle(.red)
        }
        .disabled(isLeaving)
    }

    // MARK: - Data

    /// Join order, so the list doesn't jump around as rankings change.
    private var sortedMembers: [BoardMember] {
        cloudKit.members.sorted {
            ($0.joinedDate ?? .distantPast, $0.id) < ($1.joinedDate ?? .distantPast, $1.id)
        }
    }

    private func leave() async {
        guard !isLeaving else { return }
        isLeaving = true
        await cloudKit.leaveBoard()
        isLeaving = false
        dismiss()
    }

    private var healthStatusText: String? {
        switch appState.healthKit.status {
        case .unavailable:
            return "HealthKit is not available on this device."
        case .denied:
            return "HealthKit access denied. Enable in Settings > Privacy > Health."
        case .notDetermined:
            return "HealthKit access not yet requested."
        case .authorized:
            return nil
        }
    }
}
