import SwiftUI
import UIKit

// MARK: - Server extras views (v2)
//
// Subusers, allocation management, activity/history and server
// settings (rename, Docker image, reinstall, alerts). All take the
// same `server: Server` the existing detail rows pass.

private func extrasFormatDate(_ date: Date) -> String {
    date.formatted(date: .abbreviated, time: .shortened)
}

private struct ExtrasSuccessBanner: View {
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

// MARK: - Subusers

struct SubusersView: View {
    let server: Server

    @EnvironmentObject private var appState: AppState

    @State private var subusers: [Subuser] = []
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var infoMessage: String?
    @State private var sheet: SubuserSheet?
    @State private var subuserToRemove: Subuser?

    private enum SubuserSheet: Identifiable {
        case add
        case edit(Subuser)

        var id: String {
            switch self {
            case .add: return "add"
            case .edit(let subuser): return "edit:\(subuser.uuid)"
            }
        }
    }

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
                    ExtrasSuccessBanner(message: infoMessage) { self.infoMessage = nil }
                        .padding(.horizontal, 16)
                        .padding(.top, 12)
                }
                content
            }
        }
        .navigationTitle("Subusers")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    sheet = .add
                } label: {
                    Image(systemName: "person.badge.plus")
                }
                .accessibilityLabel("Add subuser")
            }
        }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .add:
                SubuserEditorView(server: server, existing: nil) { message in
                    infoMessage = message
                    Task { await load() }
                }
            case .edit(let subuser):
                SubuserEditorView(server: server, existing: subuser) { message in
                    infoMessage = message
                    Task { await load() }
                }
            }
        }
        .confirmationDialog(
            "Remove \(subuserToRemove?.username ?? "subuser")?",
            isPresented: removeBinding,
            titleVisibility: .visible
        ) {
            Button("Remove Access", role: .destructive) {
                if let subuserToRemove {
                    Task { await remove(subuserToRemove) }
                }
            }
            Button("Cancel", role: .cancel) { subuserToRemove = nil }
        } message: {
            Text("They will lose access to \(server.name) straight away. Their account itself is not deleted.")
        }
        .task { await load() }
    }

    @ViewBuilder
    private var content: some View {
        if isLoading && subusers.isEmpty {
            LoadingView(message: "Loading subusers…")
        } else if subusers.isEmpty {
            ScrollView {
                EmptyStateView(
                    systemImage: "person.2",
                    title: "No subusers",
                    message: "Give someone else access to \(server.name) with the + button. You choose exactly what they can do."
                )
                .padding(.top, 40)
            }
            .refreshable { await load() }
        } else {
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(subusers) { subuser in
                        subuserRow(subuser)
                    }
                }
                .padding(16)
            }
            .refreshable { await load() }
        }
    }

    private func subuserRow(_ subuser: Subuser) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "person.crop.circle.fill")
                .font(.title2)
                .foregroundColor(Theme.accentSecondary)
                .frame(width: 36, height: 36)
                .background(Color.white.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(subuser.username.isEmpty ? subuser.email : subuser.username)
                    .font(.subheadline.weight(.medium))
                    .foregroundColor(.primary)
                    .lineLimit(1)
                Text(subuser.email)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                Text(permissionSummary(subuser))
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(2)
                if let expiresAt = subuser.expiresAt {
                    Text("Access ends \(extrasFormatDate(expiresAt))")
                        .font(.caption)
                        .foregroundColor(.orange)
                }
            }

            Spacer()

            Menu {
                Button {
                    sheet = .edit(subuser)
                } label: {
                    Label("Edit Permissions", systemImage: "key.fill")
                }
                Divider()
                Button(role: .destructive) {
                    subuserToRemove = subuser
                } label: {
                    Label("Remove Access", systemImage: "person.badge.minus")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .foregroundColor(.secondary)
                    .padding(.vertical, 8)
            }
            .accessibilityLabel("Actions for \(subuser.username)")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .cardStyle()
    }

    private func permissionSummary(_ subuser: Subuser) -> String {
        let count = subuser.permissions.count
        if count == 0 { return "No permissions" }
        return "\(count) permission\(count == 1 ? "" : "s"): "
            + subuser.permissions.sorted().joined(separator: ", ")
    }

    private var removeBinding: Binding<Bool> {
        Binding(
            get: { subuserToRemove != nil },
            set: { if !$0 { subuserToRemove = nil } }
        )
    }

    @MainActor
    private func load() async {
        if subusers.isEmpty { isLoading = true }
        defer { isLoading = false }
        do {
            subusers = try await APIClient.shared.subusers(serverId: server.id)
                .sorted {
                    $0.username.localizedCaseInsensitiveCompare($1.username) == .orderedAscending
                }
            errorMessage = nil
        } catch {
            handle(error)
        }
    }

    @MainActor
    private func remove(_ subuser: Subuser) async {
        subuserToRemove = nil
        do {
            try await APIClient.shared.removeSubuser(serverId: server.id,
                                                     userUuid: subuser.uuid)
            infoMessage = "\(subuser.username) no longer has access."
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

/// Add a subuser by email, or edit an existing one's permissions.
/// The permission list comes from `GET /permissions`; if that fails a
/// small built-in set of common permissions is offered instead.
private struct SubuserEditorView: View {
    let server: Server
    let existing: Subuser?
    var onSaved: (String) -> Void

    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var email = ""
    @State private var groups: [PermissionGroup] = []
    @State private var selected: Set<String> = []
    @State private var isLoadingPermissions = true
    @State private var isWorking = false
    @State private var errorMessage: String?

    private var trimmedEmail: String {
        email.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSave: Bool {
        !isWorking && (existing != nil || trimmedEmail.contains("@"))
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if let errorMessage {
                            ErrorBanner(message: errorMessage) { self.errorMessage = nil }
                        }

                        if let existing {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(existing.username)
                                    .font(.headline)
                                Text(existing.email)
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .cardStyle()
                        } else {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("EMAIL")
                                    .font(.caption.bold())
                                    .foregroundColor(.secondary)
                                TextField("name@example.com", text: $email)
                                    .keyboardType(.emailAddress)
                                    .autocorrectionDisabled(true)
                                    .textInputAutocapitalization(.never)
                                    .padding(14)
                                    .cardStyle()
                                Text("If they don't have an account yet, one is created and they're emailed a link to set a password.")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }

                        Text("PERMISSIONS")
                            .font(.caption.bold())
                            .foregroundColor(.secondary)

                        if isLoadingPermissions {
                            HStack(spacing: 10) {
                                ProgressView().tint(Theme.accent)
                                Text("Loading permissions…")
                                    .font(.subheadline)
                                    .foregroundColor(.secondary)
                            }
                        } else {
                            ForEach(groups) { group in
                                permissionGroupCard(group)
                            }
                            Text("Console viewing (websocket.connect) is always included.")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }

                        Button {
                            Task { await save() }
                        } label: {
                            HStack {
                                if isWorking { ProgressView().tint(.white) }
                                Text(existing == nil ? "Add Subuser" : "Save Permissions").bold()
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                        }
                        .background(canSave ? Theme.accent : Color.gray.opacity(0.4))
                        .foregroundColor(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .disabled(!canSave)
                    }
                    .padding(16)
                }
            }
            .navigationTitle(existing == nil ? "Add Subuser" : "Edit Permissions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { dismiss() }
                        .disabled(isWorking)
                }
            }
            .task { await loadPermissions() }
        }
    }

    private func permissionGroupCard(_ group: PermissionGroup) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(group.name.capitalized)
                .font(.subheadline.bold())
            if !group.description.isEmpty {
                Text(group.description)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            ForEach(group.entries) { entry in
                Toggle(isOn: permissionBinding(entry.permission)) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(entry.permission)
                            .font(.caption.monospaced())
                        if !entry.description.isEmpty {
                            Text(entry.description)
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                    }
                }
                .tint(Theme.accent)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    private func permissionBinding(_ permission: String) -> Binding<Bool> {
        Binding(
            get: { selected.contains(permission) },
            set: { isOn in
                if isOn {
                    selected.insert(permission)
                } else {
                    selected.remove(permission)
                }
            }
        )
    }

    @MainActor
    private func loadPermissions() async {
        if let existing {
            selected = Set(existing.permissions)
        }
        defer { isLoadingPermissions = false }
        do {
            let fetched = try await APIClient.shared.permissionGroups()
            groups = fetched.isEmpty ? Self.fallbackGroups : fetched
        } catch {
            if let apiError = error as? APIError, case .unauthorized = apiError {
                appState.signOut()
                return
            }
            groups = Self.fallbackGroups
        }
    }

    @MainActor
    private func save() async {
        guard canSave else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            let permissions = Array(selected).sorted()
            if let existing {
                try await APIClient.shared.updateSubuser(
                    serverId: server.id, userUuid: existing.uuid,
                    permissions: permissions
                )
                onSaved("Permissions updated for \(existing.username).")
            } else {
                let added = try await APIClient.shared.addSubuser(
                    serverId: server.id, email: trimmedEmail,
                    permissions: permissions
                )
                onSaved("\(added.username.isEmpty ? trimmedEmail : added.username) now has access.")
            }
            dismiss()
        } catch {
            if let apiError = error as? APIError, case .unauthorized = apiError {
                appState.signOut()
                return
            }
            errorMessage = error.localizedDescription
        }
    }

    /// Used only if `GET /permissions` cannot be read.
    private static var fallbackGroups: [PermissionGroup] {
        func group(_ name: String, _ keys: [String]) -> PermissionGroup {
            PermissionGroup(
                name: name, description: "",
                entries: keys.map {
                    PermissionGroup.Entry(permission: "\(name).\($0)", description: "")
                }
            )
        }
        return [
            group("control", ["console", "start", "stop", "restart"]),
            group("file", ["read", "read-content", "create", "update", "delete", "archive", "sftp"]),
            group("backup", ["read", "create", "delete", "download", "restore"]),
            group("allocation", ["read", "create", "update", "delete"]),
            group("startup", ["read", "update"]),
            group("database", ["read", "create", "update", "delete", "view_password"]),
            group("schedule", ["read", "create", "update", "delete"]),
            group("user", ["read", "create", "update", "delete"]),
            group("settings", ["rename", "reinstall"]),
            group("activity", ["read"]),
        ]
    }
}

// MARK: - Allocations

struct AllocationsView: View {
    let server: Server

    @EnvironmentObject private var appState: AppState

    @State private var allocations: [Allocation] = []
    @State private var isLoading = true
    @State private var isWorking = false
    @State private var errorMessage: String?
    @State private var infoMessage: String?
    @State private var allocationToDelete: Allocation?
    @State private var notesTarget: Allocation?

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
                    ExtrasSuccessBanner(message: infoMessage) { self.infoMessage = nil }
                        .padding(.horizontal, 16)
                        .padding(.top, 12)
                }
                content
            }
        }
        .navigationTitle("Addresses")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    Task { await addAllocation() }
                } label: {
                    if isWorking {
                        ProgressView()
                    } else {
                        Image(systemName: "plus.circle.fill")
                    }
                }
                .disabled(isWorking)
                .accessibilityLabel("Add address")
            }
        }
        .sheet(item: $notesTarget) { allocation in
            AllocationNotesView(server: server, allocation: allocation) { message in
                infoMessage = message
                Task { await load() }
            }
        }
        .confirmationDialog(
            "Remove \(allocationToDelete?.address ?? "address")?",
            isPresented: deleteBinding,
            titleVisibility: .visible
        ) {
            Button("Remove Address", role: .destructive) {
                if let allocationToDelete {
                    Task { await delete(allocationToDelete) }
                }
            }
            Button("Cancel", role: .cancel) { allocationToDelete = nil }
        } message: {
            Text("This port will no longer be assigned to \(server.name). Anything connecting to it will stop working.")
        }
        .task { await load() }
    }

    @ViewBuilder
    private var content: some View {
        if isLoading && allocations.isEmpty {
            LoadingView(message: "Loading addresses…")
        } else if allocations.isEmpty {
            ScrollView {
                EmptyStateView(
                    systemImage: "network",
                    title: "No addresses",
                    message: "This server has no IP/port allocations the app can see."
                )
                .padding(.top, 40)
            }
            .refreshable { await load() }
        } else {
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(allocations) { allocation in
                        allocationRow(allocation)
                    }
                    Text("The primary address is the one the server listens on by default. A new primary takes effect the next time the server starts. Adding addresses only works where the panel allows extra allocations.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 4)
                }
                .padding(16)
            }
            .refreshable { await load() }
        }
    }

    private func allocationRow(_ allocation: Allocation) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "network")
                .font(.title3)
                .foregroundColor(allocation.isPrimary ? Theme.accentSecondary : .secondary)
                .frame(width: 36, height: 36)
                .background(Color.white.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(allocation.address)
                        .font(.subheadline.monospaced())
                        .foregroundColor(.primary)
                        .lineLimit(1)
                    if allocation.isPrimary {
                        Text("Primary")
                            .font(.caption2.bold())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Theme.accent.opacity(0.25))
                            .foregroundColor(Theme.accent)
                            .clipShape(Capsule())
                    }
                }
                let notes = allocation.notes ?? ""
                if !notes.isEmpty {
                    Text(notes)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(2)
                }
            }

            Spacer()

            Menu {
                Button {
                    UIPasteboard.general.string = allocation.address
                    infoMessage = "Copied \(allocation.address)."
                } label: {
                    Label("Copy Address", systemImage: "doc.on.doc")
                }
                if !allocation.isPrimary {
                    Button {
                        Task { await makePrimary(allocation) }
                    } label: {
                        Label("Make Primary", systemImage: "star.fill")
                    }
                }
                Button {
                    notesTarget = allocation
                } label: {
                    Label("Edit Notes", systemImage: "note.text")
                }
                if !allocation.isPrimary {
                    Divider()
                    Button(role: .destructive) {
                        allocationToDelete = allocation
                    } label: {
                        Label("Remove Address", systemImage: "trash")
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .foregroundColor(.secondary)
                    .padding(.vertical, 8)
            }
            .disabled(isWorking)
            .accessibilityLabel("Actions for \(allocation.address)")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .cardStyle()
    }

    private var deleteBinding: Binding<Bool> {
        Binding(
            get: { allocationToDelete != nil },
            set: { if !$0 { allocationToDelete = nil } }
        )
    }

    @MainActor
    private func load() async {
        if allocations.isEmpty { isLoading = true }
        defer { isLoading = false }
        do {
            allocations = try await APIClient.shared.allocations(serverId: server.id)
                .sorted {
                    if $0.isPrimary != $1.isPrimary { return $0.isPrimary }
                    return $0.port < $1.port
                }
            errorMessage = nil
        } catch {
            handle(error)
        }
    }

    @MainActor
    private func addAllocation() async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            let created = try await APIClient.shared.createAllocation(serverId: server.id)
            infoMessage = "Added \(created.address)."
            errorMessage = nil
            await load()
        } catch {
            handle(error)
        }
    }

    @MainActor
    private func makePrimary(_ allocation: Allocation) async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            let updated = try await APIClient.shared.setPrimaryAllocation(
                serverId: server.id, allocationId: allocation.id
            )
            infoMessage = "\(updated.address) is now the primary address (applies on next start)."
            errorMessage = nil
            await load()
        } catch {
            handle(error)
        }
    }

    @MainActor
    private func delete(_ allocation: Allocation) async {
        allocationToDelete = nil
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            try await APIClient.shared.deleteAllocation(
                serverId: server.id, allocationId: allocation.id
            )
            infoMessage = "Removed \(allocation.address)."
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

private struct AllocationNotesView: View {
    let server: Server
    let allocation: Allocation
    var onSaved: (String) -> Void

    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @FocusState private var isFieldFocused: Bool

    @State private var notes: String
    @State private var isWorking = false
    @State private var errorMessage: String?

    init(server: Server, allocation: Allocation,
         onSaved: @escaping (String) -> Void) {
        self.server = server
        self.allocation = allocation
        self.onSaved = onSaved
        _notes = State(initialValue: allocation.notes ?? "")
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()

                VStack(alignment: .leading, spacing: 14) {
                    if let errorMessage {
                        ErrorBanner(message: errorMessage) { self.errorMessage = nil }
                    }
                    Text("Notes for \(allocation.address)")
                        .font(.caption.bold())
                        .foregroundColor(.secondary)
                        .textCase(.uppercase)
                    TextField("e.g. Query port", text: $notes)
                        .autocorrectionDisabled(true)
                        .focused($isFieldFocused)
                        .onSubmit { Task { await save() } }
                        .padding(14)
                        .cardStyle()
                    Text("Leave empty to clear the notes.")
                        .font(.caption)
                        .foregroundColor(.secondary)

                    Button {
                        Task { await save() }
                    } label: {
                        HStack {
                            if isWorking { ProgressView().tint(.white) }
                            Text("Save Notes").bold()
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                    }
                    .background(Theme.accent)
                    .foregroundColor(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .disabled(isWorking)

                    Spacer()
                }
                .padding(16)
            }
            .navigationTitle("Edit Notes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { dismiss() }
                        .disabled(isWorking)
                }
            }
            .onAppear { isFieldFocused = true }
        }
        .presentationDetents([.medium])
    }

    @MainActor
    private func save() async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        let trimmed = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try await APIClient.shared.setAllocationNotes(
                serverId: server.id, allocationId: allocation.id,
                notes: trimmed.isEmpty ? nil : trimmed
            )
            onSaved("Notes updated for \(allocation.address).")
            dismiss()
        } catch {
            if let apiError = error as? APIError, case .unauthorized = apiError {
                appState.signOut()
                return
            }
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Activity & history

struct ServerActivityView: View {
    let server: Server

    @EnvironmentObject private var appState: AppState

    @State private var tab = 0
    @State private var entries: [ServerActivityEntry] = []
    @State private var history: ServerHistory?
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var historyError: String?

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()

            VStack(spacing: 0) {
                Picker("View", selection: $tab) {
                    Text("Activity").tag(0)
                    Text("History").tag(1)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.top, 12)

                if let errorMessage {
                    ErrorBanner(message: errorMessage) { self.errorMessage = nil }
                        .padding(.horizontal, 16)
                        .padding(.top, 12)
                }

                if tab == 0 {
                    activityContent
                } else {
                    historyContent
                }
            }
        }
        .navigationTitle("Activity")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    @ViewBuilder
    private var activityContent: some View {
        if isLoading && entries.isEmpty {
            LoadingView(message: "Loading activity…")
        } else if entries.isEmpty {
            ScrollView {
                EmptyStateView(
                    systemImage: "list.bullet.rectangle",
                    title: "No activity yet",
                    message: "Power actions, commands, file changes and settings changes on \(server.name) will show up here."
                )
                .padding(.top, 40)
            }
            .refreshable { await load() }
        } else {
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(entries) { entry in
                        activityRow(entry)
                    }
                }
                .padding(16)
            }
            .refreshable { await load() }
        }
    }

    private func activityRow(_ entry: ServerActivityEntry) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: iconName(for: entry.event))
                .font(.title3)
                .foregroundColor(Theme.accentSecondary)
                .frame(width: 36, height: 36)
                .background(Color.white.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(entry.displayEvent)
                    .font(.subheadline.weight(.medium))
                    .foregroundColor(.primary)
                let description = entry.descriptionText ?? ""
                if !description.isEmpty {
                    Text(description)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                HStack(spacing: 6) {
                    if let timestamp = entry.timestamp {
                        Text(extrasFormatDate(timestamp))
                    }
                    if entry.isApi {
                        Text("via API")
                    }
                    if let ip = entry.ip, !ip.isEmpty {
                        Text(ip)
                    }
                }
                .font(.caption2)
                .foregroundColor(.secondary)
            }

            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .cardStyle()
    }

    private func iconName(for event: String) -> String {
        if event.contains("power") { return "power" }
        if event.contains("file") { return "folder.fill" }
        if event.contains("backup") { return "archivebox.fill" }
        if event.contains("schedule") { return "calendar.badge.clock" }
        if event.contains("user") { return "person.2.fill" }
        if event.contains("console") || event.contains("command") { return "terminal.fill" }
        if event.contains("settings") || event.contains("rename") { return "gearshape.fill" }
        return "list.bullet"
    }

    @ViewBuilder
    private var historyContent: some View {
        if isLoading && history == nil {
            LoadingView(message: "Loading history…")
        } else if let history, !history.points.isEmpty || !history.events.isEmpty {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    historyStats(history)
                    if history.points.count > 1 {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("CPU over time")
                                .font(.subheadline.bold())
                            ExtrasLineChart(
                                values: history.points.map { $0.cpuAvg },
                                color: Theme.accent
                            )
                            .frame(height: 80)
                            Text("Memory over time")
                                .font(.subheadline.bold())
                            ExtrasLineChart(
                                values: history.points.map { $0.memoryAvg },
                                color: Theme.accentSecondary
                            )
                            .frame(height: 80)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .cardStyle()
                    }
                    if !history.events.isEmpty {
                        Text("Events")
                            .font(.headline)
                        ForEach(Array(history.events.reversed())) { event in
                            HStack(spacing: 10) {
                                Image(systemName: historyEventIcon(event.name))
                                    .foregroundColor(historyEventColor(event.name))
                                Text(event.name.capitalized)
                                    .font(.subheadline)
                                Spacer()
                                Text(extrasFormatDate(event.date))
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .cardStyle()
                        }
                        if history.eventsTruncated {
                            Text("Only the most recent events are shown.")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                }
                .padding(16)
            }
            .refreshable { await load() }
        } else {
            ScrollView {
                EmptyStateView(
                    systemImage: "chart.xyaxis.line",
                    title: "No history yet",
                    message: historyError
                        ?? "Resource history appears once the node has recorded some usage for \(server.name)."
                )
                .padding(.top, 40)
            }
            .refreshable { await load() }
        }
    }

    private func historyStats(_ history: ServerHistory) -> some View {
        let peakCpu = history.points.map { $0.cpuMax }.max() ?? 0
        let peakMemory = history.points.map { $0.memoryMax }.max() ?? 0
        let latest = history.points.last
        return VStack(alignment: .leading, spacing: 10) {
            Text("Resource history")
                .font(.headline)
            HStack(spacing: 16) {
                stat(label: "Peak CPU", value: formatPercent(peakCpu))
                stat(label: "Peak memory", value: formatBytes(Int64(peakMemory)))
                if let latest {
                    stat(label: "Latest CPU", value: formatPercent(latest.cpuAvg))
                }
            }
            if let latest {
                Text("Last recorded \(extrasFormatDate(latest.date)) · \(history.points.count) points")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    private func stat(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label.uppercased())
                .font(.caption2.bold())
                .foregroundColor(.secondary)
            Text(value)
                .font(.subheadline.bold().monospacedDigit())
        }
    }

    private func historyEventIcon(_ name: String) -> String {
        switch name.lowercased() {
        case "crashed", "oom", "out_of_memory": return "exclamationmark.triangle.fill"
        case "started": return "play.fill"
        case "stopped": return "stop.fill"
        default: return "circle.fill"
        }
    }

    private func historyEventColor(_ name: String) -> Color {
        switch name.lowercased() {
        case "crashed", "oom", "out_of_memory": return .red
        case "started": return .green
        case "stopped": return .gray
        default: return .secondary
        }
    }

    @MainActor
    private func load() async {
        if entries.isEmpty && history == nil { isLoading = true }
        defer { isLoading = false }
        do {
            entries = try await APIClient.shared.serverActivity(serverId: server.id)
            errorMessage = nil
        } catch {
            handle(error)
        }
        // History is best-effort: 404 just means nothing recorded yet.
        do {
            history = try await APIClient.shared.serverHistory(serverId: server.id)
            historyError = nil
        } catch {
            if let apiError = error as? APIError, case .unauthorized = apiError {
                appState.signOut()
                return
            }
            history = nil
            historyError = "No resource history is available for this server yet. It appears once the node has recorded some usage."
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

private struct ExtrasLineChart: View {
    let values: [Double]
    var color: Color = Theme.accent

    var body: some View {
        GeometryReader { geo in
            let maxValue = max(values.max() ?? 1, 0.0001)
            let stepX = values.count > 1
                ? geo.size.width / CGFloat(values.count - 1)
                : geo.size.width
            Path { path in
                for (index, value) in values.enumerated() {
                    let x = CGFloat(index) * stepX
                    let y = geo.size.height
                        - CGFloat(max(value, 0) / maxValue) * (geo.size.height - 4)
                        - 2
                    if index == 0 {
                        path.move(to: CGPoint(x: x, y: y))
                    } else {
                        path.addLine(to: CGPoint(x: x, y: y))
                    }
                }
            }
            .stroke(color, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }
    }
}

// MARK: - Server settings (rename / Docker image / reinstall / alerts)

struct ServerSettingsView: View {
    let server: Server

    @EnvironmentObject private var appState: AppState

    // Rename
    @State private var name: String
    @State private var descriptionText: String
    // Docker image
    @State private var dockerOptions: [DockerImageOption] = []
    @State private var selectedImage = ""
    @State private var dockerLoadFailed = false
    // Reinstall
    @State private var deleteFilesOnReinstall = false
    @State private var showingReinstallConfirm = false
    // Alerts
    @State private var alerts: ServerAlertSettings?
    @State private var alertsUnavailable: String?
    @State private var webhookUrl = ""
    @State private var removeWebhook = false
    // Shared
    @State private var busySection: String?
    @State private var errorMessage: String?
    @State private var infoMessage: String?

    init(server: Server) {
        self.server = server
        _name = State(initialValue: server.name)
        _descriptionText = State(initialValue: server.description ?? "")
        _selectedImage = State(initialValue: server.dockerImage ?? "")
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()

            ScrollView {
                VStack(spacing: 16) {
                    if let errorMessage {
                        ErrorBanner(message: errorMessage) { self.errorMessage = nil }
                    }
                    if let infoMessage {
                        ExtrasSuccessBanner(message: infoMessage) { self.infoMessage = nil }
                    }
                    renameCard
                    dockerCard
                    alertsCard
                    reinstallCard
                }
                .padding(16)
            }
        }
        .navigationTitle("Server Settings")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(
            "Reinstall \(server.name)?",
            isPresented: $showingReinstallConfirm,
            titleVisibility: .visible
        ) {
            Button(deleteFilesOnReinstall ? "Delete Files & Reinstall" : "Reinstall",
                   role: .destructive) {
                Task { await reinstall() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(deleteFilesOnReinstall
                 ? "The server will stop, EVERY file will be deleted, and the install script will run again. Backups are not touched. This cannot be undone."
                 : "The server will stop and its install script will run again. Your files are kept, but anything the install script overwrites will change.")
        }
        .task { await loadExtras() }
    }

    // MARK: Rename

    private var renameCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Name & Description")
                .font(.headline)

            TextField("Server name", text: $name)
                .autocorrectionDisabled(true)
                .padding(12)
                .background(Color.white.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            TextField("Description (optional)", text: $descriptionText)
                .padding(12)
                .background(Color.white.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            Button {
                Task { await rename() }
            } label: {
                HStack {
                    if busySection == "rename" { ProgressView().tint(.white) }
                    Text("Save Name").bold()
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            }
            .background(trimmedName.isEmpty ? Color.gray.opacity(0.4) : Theme.accent)
            .foregroundColor(.white)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .disabled(trimmedName.isEmpty || busySection != nil)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    // MARK: Docker image

    private var dockerCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Docker Image")
                .font(.headline)

            if dockerOptions.isEmpty {
                Text(dockerLoadFailed
                     ? "Couldn't load the images this server can switch to."
                     : "Loading available images…")
                    .font(.caption)
                    .foregroundColor(.secondary)
                if let current = server.dockerImage, !current.isEmpty {
                    Text("Current: \(current)")
                        .font(.caption.monospaced())
                        .foregroundColor(.secondary)
                }
            } else {
                Picker("Image", selection: $selectedImage) {
                    ForEach(dockerOptions) { option in
                        Text(option.name).tag(option.image)
                    }
                }
                .pickerStyle(.menu)
                .tint(Theme.accentSecondary)

                if !selectedImage.isEmpty {
                    Text(selectedImage)
                        .font(.caption.monospaced())
                        .foregroundColor(.secondary)
                }
                Text("Takes effect the next time the server starts.")
                    .font(.caption)
                    .foregroundColor(.secondary)

                Button {
                    Task { await applyDockerImage() }
                } label: {
                    HStack {
                        if busySection == "docker" { ProgressView().tint(.white) }
                        Text("Change Image").bold()
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                }
                .background(selectedImage.isEmpty || selectedImage == server.dockerImage
                            ? Color.gray.opacity(0.4) : Theme.accent)
                .foregroundColor(.white)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .disabled(selectedImage.isEmpty
                          || selectedImage == server.dockerImage
                          || busySection != nil)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    // MARK: Alerts

    @ViewBuilder
    private var alertsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Alerts")
                .font(.headline)

            if let alerts {
                Toggle("Email alerts", isOn: alertsBinding(\.email))
                    .tint(Theme.accent)
                Toggle("Server crashed", isOn: alertsBinding(\.crash))
                    .tint(Theme.accent)
                Toggle("Crash loop", isOn: alertsBinding(\.crashLoop))
                    .tint(Theme.accent)
                Toggle("Out of memory", isOn: alertsBinding(\.oom))
                    .tint(Theme.accent)
                Toggle("Disk nearly full", isOn: alertsBinding(\.disk))
                    .tint(Theme.accent)

                if alerts.diskPercentEditable {
                    Stepper(
                        "Disk alert at \(alerts.diskPercent)% full",
                        value: diskPercentBinding,
                        in: 50...99
                    )
                } else {
                    Text("Disk alert at \(alerts.diskPercent)% full (fixed on free servers).")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                if alerts.webhooksAvailable {
                    Divider().overlay(Theme.cardBorder)
                    if alerts.webhookSet {
                        Text("Webhook: \(alerts.webhookType ?? "set") · \(alerts.webhookMasked ?? "")")
                            .font(.caption.monospaced())
                            .foregroundColor(.secondary)
                        Toggle("Remove webhook on save", isOn: $removeWebhook)
                            .tint(.red)
                    }
                    TextField("New webhook URL (https://…)", text: $webhookUrl)
                        .keyboardType(.URL)
                        .autocorrectionDisabled(true)
                        .textInputAutocapitalization(.never)
                        .font(.caption.monospaced())
                        .padding(12)
                        .background(Color.white.opacity(0.06))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    Text("Discord webhook addresses get Discord messages; anything else gets signed JSON. Leave empty to keep the current webhook.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                Text("At most \(alerts.dailyLimit) alerts a day, at least \(alerts.cooldownMinutes) minutes apart per kind.")
                    .font(.caption)
                    .foregroundColor(.secondary)

                Button {
                    Task { await saveAlerts() }
                } label: {
                    HStack {
                        if busySection == "alerts" { ProgressView().tint(.white) }
                        Text("Save Alerts").bold()
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                }
                .background(Theme.accent)
                .foregroundColor(.white)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .disabled(busySection != nil)
            } else {
                Text(alertsUnavailable ?? "Loading alert settings…")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    private func alertsBinding(_ keyPath: WritableKeyPath<ServerAlertSettings, Bool>) -> Binding<Bool> {
        Binding(
            get: { alerts?[keyPath: keyPath] ?? false },
            set: { newValue in
                guard var current = alerts else { return }
                current[keyPath: keyPath] = newValue
                alerts = current
            }
        )
    }

    private var diskPercentBinding: Binding<Int> {
        Binding(
            get: { alerts?.diskPercent ?? 90 },
            set: { newValue in
                guard var current = alerts else { return }
                current.diskPercent = newValue
                alerts = current
            }
        )
    }

    // MARK: Reinstall

    private var reinstallCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Reinstall")
                .font(.headline)
                .foregroundColor(.red)

            Text("Stops the server and runs its install script again. Most panel actions are unavailable until it finishes.")
                .font(.caption)
                .foregroundColor(.secondary)

            Toggle("Delete every file first", isOn: $deleteFilesOnReinstall)
                .tint(.red)
            if deleteFilesOnReinstall {
                Text("All files will be permanently deleted. Backups are not touched.")
                    .font(.caption.bold())
                    .foregroundColor(.red)
            }

            Button(role: .destructive) {
                showingReinstallConfirm = true
            } label: {
                HStack {
                    if busySection == "reinstall" { ProgressView().tint(.white) }
                    Text("Reinstall Server").bold()
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            }
            .background(Color.red.opacity(0.85))
            .foregroundColor(.white)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .disabled(busySection != nil)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    // MARK: Actions

    @MainActor
    private func loadExtras() async {
        do {
            dockerOptions = try await APIClient.shared.dockerImages(serverId: server.id)
            if let current = server.dockerImage, !current.isEmpty,
               !dockerOptions.contains(where: { $0.image == current }) {
                dockerOptions.insert(
                    DockerImageOption(name: "Current image", image: current), at: 0
                )
            }
            if selectedImage.isEmpty
                || !dockerOptions.contains(where: { $0.image == selectedImage }) {
                // Keep the current image selectable even if unlisted.
                if let current = server.dockerImage, !current.isEmpty {
                    selectedImage = current
                } else {
                    selectedImage = dockerOptions.first?.image ?? ""
                }
            }
        } catch {
            if let apiError = error as? APIError, case .unauthorized = apiError {
                appState.signOut()
                return
            }
            dockerLoadFailed = true
        }
        do {
            alerts = try await APIClient.shared.alertSettings(serverId: server.id)
            alertsUnavailable = nil
        } catch {
            if let apiError = error as? APIError, case .unauthorized = apiError {
                appState.signOut()
                return
            }
            alerts = nil
            alertsUnavailable = "Alert settings aren't available for this server right now."
        }
    }

    @MainActor
    private func rename() async {
        guard busySection == nil, !trimmedName.isEmpty else { return }
        busySection = "rename"
        defer { busySection = nil }
        do {
            // Empty description clears it (per spec); the field was
            // prefilled with the current one, so this is intentional.
            try await APIClient.shared.renameServer(
                serverId: server.id, name: trimmedName,
                description: descriptionText.trimmingCharacters(in: .whitespacesAndNewlines)
            )
            infoMessage = "Server renamed to \"\(trimmedName)\". Go back to see the new name."
            errorMessage = nil
        } catch {
            handle(error)
        }
    }

    @MainActor
    private func applyDockerImage() async {
        guard busySection == nil, !selectedImage.isEmpty else { return }
        busySection = "docker"
        defer { busySection = nil }
        do {
            try await APIClient.shared.setDockerImage(serverId: server.id,
                                                      image: selectedImage)
            let label = dockerOptions.first(where: { $0.image == selectedImage })?.name
                ?? selectedImage
            infoMessage = "Docker image set to \(label). It applies on next start."
            errorMessage = nil
        } catch {
            handle(error)
        }
    }

    @MainActor
    private func saveAlerts() async {
        guard busySection == nil, let alerts else { return }
        busySection = "alerts"
        defer { busySection = nil }
        let trimmedUrl = webhookUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        let webhook: AlertWebhookChange = !trimmedUrl.isEmpty
            ? .set(trimmedUrl)
            : (removeWebhook ? .remove : .keep)
        do {
            self.alerts = try await APIClient.shared.updateAlertSettings(
                serverId: server.id, settings: alerts, webhook: webhook
            )
            webhookUrl = ""
            removeWebhook = false
            infoMessage = "Alert settings saved."
            errorMessage = nil
        } catch {
            handle(error)
        }
    }

    @MainActor
    private func reinstall() async {
        guard busySection == nil else { return }
        busySection = "reinstall"
        defer { busySection = nil }
        do {
            try await APIClient.shared.reinstallServer(
                serverId: server.id, deleteFiles: deleteFilesOnReinstall
            )
            infoMessage = "Reinstall started. The server will be unavailable until it finishes."
            errorMessage = nil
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
