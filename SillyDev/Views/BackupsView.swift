import SwiftUI

struct BackupsView: View {
    let server: Server

    @EnvironmentObject private var appState: AppState

    @State private var backups: [Backup] = []
    @State private var isLoading = true
    @State private var isCreating = false
    @State private var busyBackupUuid: String?
    @State private var errorMessage: String?
    @State private var infoMessage: String?
    @State private var showingCreatePrompt = false
    @State private var newBackupName = ""
    @State private var pendingAction: PendingAction?

    private enum PendingAction {
        case restore(Backup)
        case delete(Backup)

        var backup: Backup {
            switch self {
            case .restore(let backup), .delete(let backup): return backup
            }
        }

        var title: String {
            switch self {
            case .restore(let backup): return "Restore \"\(backup.name)\"?"
            case .delete(let backup): return "Delete \"\(backup.name)\"?"
            }
        }

        var confirmTitle: String {
            switch self {
            case .restore: return "Restore Backup"
            case .delete: return "Delete Backup"
            }
        }

        var message: String {
            switch self {
            case .restore:
                return "This will overwrite all current files on the server with the contents of this backup. Anything changed since the backup was made will be lost, and this cannot be undone."
            case .delete:
                return "This backup will be permanently deleted. This cannot be undone."
            }
        }

        var isDelete: Bool {
            if case .delete = self { return true }
            return false
        }
    }

    private var backupLimit: Int { server.featureLimits.backups }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()

            VStack(spacing: 0) {
                if let errorMessage {
                    ErrorBanner(message: errorMessage) { self.errorMessage = nil }
                        .padding(.horizontal, 16)
                        .padding(.top, 12)
                }
                if let infoMessage {
                    SuccessBanner(message: infoMessage) { self.infoMessage = nil }
                        .padding(.horizontal, 16)
                        .padding(.top, 12)
                }
                content
            }
        }
        .navigationTitle("Backups")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    newBackupName = ""
                    showingCreatePrompt = true
                } label: {
                    if isCreating {
                        ProgressView()
                    } else {
                        Image(systemName: "plus.circle.fill")
                            .font(.title3)
                    }
                }
                .disabled(isCreating)
                .accessibilityLabel("Create backup")
            }
        }
        .alert("Create Backup", isPresented: $showingCreatePrompt) {
            TextField("Name (optional)", text: $newBackupName)
                .autocorrectionDisabled(true)
            Button("Cancel", role: .cancel) {}
            Button("Create") {
                Task { await createBackup() }
            }
        } message: {
            Text(createPromptMessage)
        }
        .confirmationDialog(
            pendingAction?.title ?? "",
            isPresented: pendingActionBinding,
            titleVisibility: .visible
        ) {
            if let pendingAction {
                Button(
                    pendingAction.confirmTitle,
                    role: pendingAction.isDelete ? .destructive : nil
                ) {
                    Task { await perform(pendingAction) }
                }
            }
            Button("Cancel", role: .cancel) { pendingAction = nil }
        } message: {
            Text(pendingAction?.message ?? "")
        }
        .task { await load() }
    }

    // MARK: - Subviews

    @ViewBuilder
    private var content: some View {
        if isLoading && backups.isEmpty {
            LoadingView(message: "Loading backups…")
        } else if backups.isEmpty {
            ScrollView {
                VStack(spacing: 16) {
                    EmptyStateView(
                        systemImage: "archivebox",
                        title: "No backups",
                        message: "Create a backup so you can restore \(server.name) if something goes wrong."
                    )
                    createButton
                        .padding(.horizontal, 16)
                }
                .padding(.top, 40)
            }
            .refreshable { await load() }
        } else {
            ScrollView {
                LazyVStack(spacing: 10) {
                    headerRow
                    ForEach(backups) { backup in
                        backupRow(backup)
                    }
                    createButton
                        .padding(.top, 6)
                }
                .padding(16)
            }
            .refreshable { await load() }
        }
    }

    private var headerRow: some View {
        HStack {
            Text(backupLimit > 0
                 ? "\(backups.count) of \(backupLimit) backups"
                 : "\(backups.count) backup\(backups.count == 1 ? "" : "s")")
                .font(.caption.bold())
                .foregroundColor(.secondary)
                .textCase(.uppercase)
            Spacer()
            if backups.contains(where: { $0.isInProgress }) {
                Label("Backup in progress — pull to refresh", systemImage: "clock")
                    .font(.caption)
                    .foregroundColor(.orange)
            }
        }
    }

    private var createButton: some View {
        Button {
            newBackupName = ""
            showingCreatePrompt = true
        } label: {
            HStack {
                if isCreating { ProgressView().tint(.white) }
                Label(isCreating ? "Starting backup…" : "Create Backup",
                      systemImage: "plus.circle.fill")
                    .bold()
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
        }
        .background(Theme.accent)
        .foregroundColor(.white)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .disabled(isCreating)
    }

    private func backupRow(_ backup: Backup) -> some View {
        let isBusy = busyBackupUuid == backup.uuid

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: backup.isLocked ? "lock.archivebox.fill" : "archivebox.fill")
                    .font(.title3)
                    .foregroundColor(Theme.accentSecondary)
                    .frame(width: 36, height: 36)
                    .background(Color.white.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

                VStack(alignment: .leading, spacing: 3) {
                    Text(backup.name.isEmpty ? "Unnamed backup" : backup.name)
                        .font(.subheadline.weight(.medium))
                        .foregroundColor(.primary)
                        .lineLimit(2)

                    Text(detailLine(for: backup))
                        .font(.caption)
                        .foregroundColor(.secondary)

                    if let completedAt = backup.completedAt, !backup.isInProgress {
                        Text("Completed \(formatDate(completedAt))")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }

                Spacer()
                statusBadge(for: backup)
            }

            HStack(spacing: 10) {
                Button {
                    pendingAction = .restore(backup)
                } label: {
                    HStack(spacing: 6) {
                        if isBusy { ProgressView() }
                        Label("Restore", systemImage: "arrow.counterclockwise")
                    }
                    .font(.subheadline.bold())
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                }
                .background(Color.white.opacity(0.08))
                .foregroundColor(.primary)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .disabled(isBusy || backup.isInProgress || !backup.isSuccessful)

                Button(role: .destructive) {
                    pendingAction = .delete(backup)
                } label: {
                    Label("Delete", systemImage: "trash")
                        .font(.subheadline.bold())
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
                .background(Color.red.opacity(0.15))
                .foregroundColor(.red)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .disabled(isBusy || backup.isLocked || backup.isInProgress)
            }

            if backup.isLocked {
                Text("Locked backups can't be deleted. Unlock it in the panel first.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .padding(14)
        .cardStyle()
    }

    @ViewBuilder
    private func statusBadge(for backup: Backup) -> some View {
        if backup.isInProgress {
            badge(text: "In progress", systemImage: "clock.fill", color: .orange)
        } else if !backup.isSuccessful {
            badge(text: "Failed", systemImage: "xmark.circle.fill", color: .red)
        } else if backup.isLocked {
            badge(text: "Locked", systemImage: "lock.fill", color: .yellow)
        } else {
            badge(text: "Ready", systemImage: "checkmark.circle.fill", color: .green)
        }
    }

    private func badge(text: String, systemImage: String, color: Color) -> some View {
        Label(text, systemImage: systemImage)
            .font(.caption2.bold())
            .foregroundColor(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(color.opacity(0.15))
            .clipShape(Capsule())
    }

    // MARK: - Helpers

    private var createPromptMessage: String {
        if backupLimit > 0 {
            return "A snapshot of \(server.name)'s files will be saved. You have \(backups.count) of \(backupLimit) backups. Leave the name blank to use the date and time."
        }
        return "A snapshot of \(server.name)'s files will be saved. Leave the name blank to use the date and time."
    }

    private var pendingActionBinding: Binding<Bool> {
        Binding(
            get: { pendingAction != nil },
            set: { if !$0 { pendingAction = nil } }
        )
    }

    private func detailLine(for backup: Backup) -> String {
        var parts: [String] = []
        if backup.isInProgress {
            parts.append("Creating…")
        } else {
            parts.append(formatBytes(backup.bytes))
        }
        if let createdAt = backup.createdAt {
            parts.append(formatDate(createdAt))
        }
        if backup.isDaily {
            parts.append("Daily")
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - Actions

    @MainActor
    private func load() async {
        if backups.isEmpty { isLoading = true }
        defer { isLoading = false }
        do {
            let fetched = try await APIClient.shared.backups(serverId: server.id)
            backups = fetched.sorted {
                ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast)
            }
            errorMessage = nil
        } catch {
            handle(error)
        }
    }

    @MainActor
    private func createBackup() async {
        guard !isCreating else { return }
        isCreating = true
        defer { isCreating = false }
        let trimmed = newBackupName.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try await APIClient.shared.createBackup(
                serverId: server.id,
                name: trimmed.isEmpty ? nil : trimmed
            )
            infoMessage = "Backup started. It will show as ready once it finishes — pull to refresh."
            errorMessage = nil
            await load()
        } catch {
            handle(error)
        }
    }

    @MainActor
    private func perform(_ action: PendingAction) async {
        let backup = action.backup
        guard busyBackupUuid == nil else { return }
        busyBackupUuid = backup.uuid
        defer {
            busyBackupUuid = nil
            pendingAction = nil
        }
        do {
            switch action {
            case .restore:
                try await APIClient.shared.restoreBackup(
                    serverId: server.id,
                    backupUuid: backup.uuid
                )
                infoMessage = "Restoring \"\(backup.name)\" — the server's files are being overwritten from this backup."
            case .delete:
                try await APIClient.shared.deleteBackup(
                    serverId: server.id,
                    backupUuid: backup.uuid
                )
                infoMessage = "Backup \"\(backup.name)\" deleted."
            }
            errorMessage = nil
            await load()
        } catch {
            handle(error)
        }
    }

    @MainActor
    private func handle(_ error: Error) {
        if let apiError = error as? APIError, case .unauthorized = apiError {
            appState.signOut()
            return
        }
        errorMessage = error.localizedDescription
    }
}

// MARK: - Success banner

private struct SuccessBanner: View {
    let message: String
    var onDismiss: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundColor(.green)
            Text(message)
                .font(.subheadline)
                .foregroundColor(.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let onDismiss {
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.caption.bold())
                        .foregroundColor(.secondary)
                }
            }
        }
        .padding(12)
        .background(Color.green.opacity(0.15))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.green.opacity(0.4), lineWidth: 1)
        )
    }
}

private func formatDate(_ date: Date) -> String {
    date.formatted(date: .abbreviated, time: .shortened)
}
