import SwiftUI

struct FilesView: View {
    let server: Server

    @EnvironmentObject private var appState: AppState

    @State private var directory = "/"
    @State private var files: [FileObject] = []
    @State private var isLoading = true
    @State private var isDeleting = false
    @State private var errorMessage: String?
    @State private var searchText = ""
    @State private var sheet: FilesSheet?
    @State private var fileToDelete: FileObject?
    @State private var infoMessage: String?
    @State private var isWorking = false
    @State private var isSelecting = false
    @State private var selectedNames: Set<String> = []

    private enum FilesSheet: Identifiable {
        case editor(name: String, path: String)
        case newFile
        case newFolder
        case rename(FileObject)
        case chmod(FileObject)
        case pull

        var id: String {
            switch self {
            case .editor(let name, let path): return "editor:\(path):\(name)"
            case .newFile: return "newFile"
            case .newFolder: return "newFolder"
            case .rename(let file): return "rename:\(file.name)"
            case .chmod(let file): return "chmod:\(file.name)"
            case .pull: return "pull"
            }
        }
    }

    private var filteredFiles: [FileObject] {
        let query = searchText.trimmingCharacters(in: .whitespaces).lowercased()
        guard !query.isEmpty else { return files }
        return files.filter { $0.name.lowercased().contains(query) }
    }

    private var pathSegments: [String] {
        directory.split(separator: "/").map(String.init)
    }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()

            VStack(spacing: 0) {
                breadcrumbBar

                if let errorMessage {
                    ErrorBanner(message: errorMessage) { self.errorMessage = nil }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 12)
                }
                if let infoMessage {
                    FilesSuccessBanner(message: infoMessage) { self.infoMessage = nil }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 12)
                }

                content

                if isSelecting {
                    selectionBar
                }
            }
        }
        .navigationTitle("Files")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchText, prompt: "Search this folder")
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Menu {
                    Button {
                        sheet = .newFile
                    } label: {
                        Label("New File", systemImage: "doc.badge.plus")
                    }
                    Button {
                        sheet = .newFolder
                    } label: {
                        Label("New Folder", systemImage: "folder.badge.plus")
                    }
                    Button {
                        sheet = .pull
                    } label: {
                        Label("Download from URL", systemImage: "arrow.down.circle")
                    }
                    Button {
                        isSelecting = true
                        selectedNames = []
                    } label: {
                        Label("Select to Compress", systemImage: "archivebox")
                    }
                    Divider()
                    Button {
                        Task { await load() }
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.title3)
                }
                .accessibilityLabel("Add or refresh")
            }
        }
        .sheet(item: $sheet) { sheet in
            sheetContent(for: sheet)
        }
        .confirmationDialog(
            "Delete \(fileToDelete?.name ?? "item")?",
            isPresented: deleteConfirmationBinding,
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let fileToDelete {
                    Task { await delete(fileToDelete) }
                }
            }
            Button("Cancel", role: .cancel) { fileToDelete = nil }
        } message: {
            Text(deleteWarning)
        }
        .task { await load() }
    }

    // MARK: - Subviews

    @ViewBuilder
    private var content: some View {
        if isLoading && files.isEmpty {
            LoadingView(message: "Loading files…")
        } else if filteredFiles.isEmpty {
            ScrollView {
                EmptyStateView(
                    systemImage: searchText.isEmpty ? "folder" : "magnifyingglass",
                    title: searchText.isEmpty ? "Empty folder" : "No matches",
                    message: searchText.isEmpty
                        ? "There is nothing in \(directory) yet. Tap + to create a file or folder."
                        : "No file or folder here matches \"\(searchText)\"."
                )
                .padding(.top, 40)
            }
            .refreshable { await load() }
        } else {
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(filteredFiles) { file in
                        fileRow(file)
                    }
                }
                .padding(16)
            }
            .refreshable { await load() }
        }
    }

    private var breadcrumbBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                if directory != "/" {
                    Button {
                        navigate(to: parentDirectory)
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.caption.bold())
                    }
                    .accessibilityLabel("Back to parent folder")
                }

                Button {
                    navigate(to: "/")
                } label: {
                    Label(server.name, systemImage: "house.fill")
                        .font(pathSegments.isEmpty ? .subheadline.bold() : .subheadline)
                        .lineLimit(1)
                }
                .foregroundColor(pathSegments.isEmpty ? .primary : Theme.accentSecondary)

                ForEach(Array(pathSegments.enumerated()), id: \.offset) { index, segment in
                    Image(systemName: "chevron.right")
                        .font(.caption2.bold())
                        .foregroundColor(.secondary)
                    Button(segment) {
                        navigate(to: "/" + pathSegments.prefix(index + 1).joined(separator: "/"))
                    }
                    .font(index == pathSegments.count - 1 ? .subheadline.bold() : .subheadline)
                    .foregroundColor(index == pathSegments.count - 1 ? .primary : Theme.accentSecondary)
                    .lineLimit(1)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }

    private func fileRow(_ file: FileObject) -> some View {
        HStack(spacing: 12) {
            if isSelecting {
                Image(systemName: selectedNames.contains(file.name)
                      ? "checkmark.circle.fill" : "circle")
                    .foregroundColor(selectedNames.contains(file.name)
                                     ? Theme.accent : .secondary)
            }
            Button {
                if isSelecting {
                    toggleSelection(file)
                } else {
                    open(file)
                }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: iconName(for: file))
                        .font(.title3)
                        .foregroundColor(file.isFile ? Theme.accentSecondary : .yellow)
                        .frame(width: 36, height: 36)
                        .background(Color.white.opacity(0.06))
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

                    VStack(alignment: .leading, spacing: 2) {
                        Text(file.name)
                            .font(.subheadline.weight(.medium))
                            .foregroundColor(.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(subtitle(for: file))
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }

                    Spacer()

                    if !file.isFile {
                        Image(systemName: "chevron.right")
                            .font(.caption.bold())
                            .foregroundColor(.secondary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Menu {
                if file.isFile {
                    Button {
                        open(file)
                    } label: {
                        Label("Open / Edit", systemImage: "pencil")
                    }
                }
                Button {
                    sheet = .rename(file)
                } label: {
                    Label("Rename", systemImage: "textformat")
                }
                if file.isFile {
                    Button {
                        Task { await copy(file) }
                    } label: {
                        Label("Copy", systemImage: "doc.on.doc")
                    }
                }
                Button {
                    Task { await compress([file.name]) }
                } label: {
                    Label("Compress", systemImage: "archivebox")
                }
                if isArchive(file) {
                    Button {
                        Task { await decompress(file) }
                    } label: {
                        Label("Decompress Here", systemImage: "archivebox.fill")
                    }
                }
                Button {
                    sheet = .chmod(file)
                } label: {
                    Label("Permissions…", systemImage: "lock.fill")
                }
                Divider()
                Button(role: .destructive) {
                    fileToDelete = file
                } label: {
                    Label("Delete", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .foregroundColor(.secondary)
                    .padding(.vertical, 8)
            }
            .disabled(isWorking)
            .accessibilityLabel("Actions for \(file.name)")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .cardStyle()
        .contextMenu {
            Button {
                sheet = .rename(file)
            } label: {
                Label("Rename", systemImage: "textformat")
            }
            if file.isFile {
                Button {
                    Task { await copy(file) }
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                }
            }
            Button {
                Task { await compress([file.name]) }
            } label: {
                Label("Compress", systemImage: "archivebox")
            }
            if isArchive(file) {
                Button {
                    Task { await decompress(file) }
                } label: {
                    Label("Decompress Here", systemImage: "archivebox.fill")
                }
            }
            Button(role: .destructive) {
                fileToDelete = file
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }

    @ViewBuilder
    private func sheetContent(for sheet: FilesSheet) -> some View {
        switch sheet {
        case .editor(let name, let path):
            FileEditorView(serverId: server.id, name: name, path: path) {
                Task { await load() }
            }
        case .newFile:
            NamePromptView(
                title: "New File",
                fieldLabel: "File name",
                placeholder: "e.g. config.yml",
                initialValue: "",
                confirmTitle: "Create"
            ) { name in
                try await APIClient.shared.writeFile(
                    serverId: server.id,
                    file: join(directory, name),
                    contents: ""
                )
                await load()
            }
        case .newFolder:
            NamePromptView(
                title: "New Folder",
                fieldLabel: "Folder name",
                placeholder: "e.g. backups",
                initialValue: "",
                confirmTitle: "Create"
            ) { name in
                try await APIClient.shared.createFolder(
                    serverId: server.id,
                    root: directory,
                    name: name
                )
                await load()
            }
        case .rename(let file):
            NamePromptView(
                title: "Rename",
                fieldLabel: "New name",
                placeholder: file.name,
                initialValue: file.name,
                confirmTitle: "Rename"
            ) { name in
                guard name != file.name else { return }
                try await APIClient.shared.renameFile(
                    serverId: server.id,
                    root: directory,
                    from: file.name,
                    to: name
                )
                await load()
            }
        case .chmod(let file):
            NamePromptView(
                title: "Permissions",
                fieldLabel: "Octal mode for \(file.name)",
                placeholder: "e.g. 755",
                initialValue: file.modeBits,
                confirmTitle: "Apply"
            ) { mode in
                try await APIClient.shared.chmodFile(
                    serverId: server.id,
                    root: directory,
                    file: file.name,
                    mode: mode
                )
                await load()
            }
        case .pull:
            PullFileView(serverId: server.id, directory: directory) { message in
                infoMessage = message
                Task { await load() }
            }
        }
    }

    private var selectionBar: some View {
        HStack(spacing: 12) {
            Button("Cancel") {
                isSelecting = false
                selectedNames = []
            }
            .foregroundColor(.secondary)
            Spacer()
            Text("\(selectedNames.count) selected")
                .font(.caption)
                .foregroundColor(.secondary)
            Button {
                Task { await compress(Array(selectedNames).sorted()) }
            } label: {
                HStack(spacing: 6) {
                    if isWorking { ProgressView().tint(.white) }
                    Label("Compress", systemImage: "archivebox")
                        .bold()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
            .background(selectedNames.isEmpty || isWorking
                        ? Color.gray.opacity(0.4) : Theme.accent)
            .foregroundColor(.white)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .disabled(selectedNames.isEmpty || isWorking)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Theme.card)
    }

    // MARK: - Helpers

    private var parentDirectory: String {
        let segments = pathSegments.dropLast()
        return segments.isEmpty ? "/" : "/" + segments.joined(separator: "/")
    }

    private var deleteWarning: String {
        guard let fileToDelete else { return "" }
        if fileToDelete.isFile {
            return "\"\(fileToDelete.name)\" will be permanently deleted. This cannot be undone."
        }
        return "The folder \"\(fileToDelete.name)\" and everything inside it will be permanently deleted. This cannot be undone."
    }

    private var deleteConfirmationBinding: Binding<Bool> {
        Binding(
            get: { fileToDelete != nil },
            set: { if !$0 { fileToDelete = nil } }
        )
    }

    private func join(_ directory: String, _ name: String) -> String {
        directory == "/" ? "/\(name)" : "\(directory)/\(name)"
    }

    private func subtitle(for file: FileObject) -> String {
        var parts: [String] = []
        if file.isFile {
            parts.append(formatBytes(file.size))
        } else {
            parts.append("Folder")
        }
        if let modifiedAt = file.modifiedAt {
            parts.append(formatDate(modifiedAt))
        }
        if !file.modeBits.isEmpty {
            parts.append(file.modeBits)
        }
        return parts.joined(separator: " · ")
    }

    private func iconName(for file: FileObject) -> String {
        guard file.isFile else { return "folder.fill" }
        let ext = (file.name as NSString).pathExtension.lowercased()
        switch ext {
        case "png", "jpg", "jpeg", "gif", "webp", "svg", "ico":
            return "photo"
        case "zip", "tar", "gz", "xz", "7z", "rar", "jar":
            return "archivebox.fill"
        case "json", "yml", "yaml", "toml", "xml", "ini", "cfg", "conf", "properties", "env":
            return "curlybraces"
        case "sh", "bash", "js", "ts", "py", "php", "lua", "java", "rb", "go", "rs":
            return "terminal.fill"
        case "mp3", "wav", "ogg", "flac":
            return "music.note"
        case "mp4", "mov", "mkv", "webm":
            return "film.fill"
        case "log", "txt", "md":
            return "doc.text.fill"
        default:
            return "doc.fill"
        }
    }

    // MARK: - Actions

    private func navigate(to newDirectory: String) {
        guard newDirectory != directory else {
            Task { await load() }
            return
        }
        directory = newDirectory
        files = []
        searchText = ""
        isSelecting = false
        selectedNames = []
        errorMessage = nil
        Task { await load() }
    }

    private func open(_ file: FileObject) {
        if file.isFile {
            sheet = .editor(name: file.name, path: join(directory, file.name))
        } else {
            navigate(to: join(directory, file.name))
        }
    }

    @MainActor
    private func load() async {
        let requestedDirectory = directory
        if files.isEmpty { isLoading = true }
        defer { isLoading = false }
        do {
            let fetched = try await APIClient.shared.files(
                serverId: server.id,
                directory: requestedDirectory
            )
            // Ignore a stale response if the user already moved elsewhere.
            guard requestedDirectory == directory else { return }
            files = fetched.sorted {
                if $0.isFile != $1.isFile { return !$0.isFile }
                return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
            errorMessage = nil
        } catch {
            guard requestedDirectory == directory else { return }
            handle(error)
        }
    }

    @MainActor
    private func delete(_ file: FileObject) async {
        guard !isDeleting else { return }
        isDeleting = true
        defer {
            isDeleting = false
            fileToDelete = nil
        }
        do {
            try await APIClient.shared.deleteFiles(
                serverId: server.id,
                root: directory,
                files: [file.name]
            )
            await load()
        } catch {
            handle(error)
        }
    }

    private func toggleSelection(_ file: FileObject) {
        if selectedNames.contains(file.name) {
            selectedNames.remove(file.name)
        } else {
            selectedNames.insert(file.name)
        }
    }

    private func isArchive(_ file: FileObject) -> Bool {
        guard file.isFile else { return false }
        let name = file.name.lowercased()
        return name.hasSuffix(".zip") || name.hasSuffix(".tar")
            || name.hasSuffix(".tar.gz") || name.hasSuffix(".tgz")
            || name.hasSuffix(".tar.xz") || name.hasSuffix(".tar.bz2")
            || name.hasSuffix(".gz") || name.hasSuffix(".xz")
            || name.hasSuffix(".bz2") || name.hasSuffix(".7z")
            || name.hasSuffix(".rar")
    }

    @MainActor
    private func compress(_ names: [String]) async {
        guard !names.isEmpty, !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            let archive = try await APIClient.shared.compressFiles(
                serverId: server.id, root: directory, files: names
            )
            infoMessage = "Created \(archive.name)."
            errorMessage = nil
            isSelecting = false
            selectedNames = []
            await load()
        } catch {
            handle(error)
        }
    }

    @MainActor
    private func decompress(_ file: FileObject) async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            try await APIClient.shared.decompressFile(
                serverId: server.id, root: directory, file: file.name
            )
            infoMessage = "Extracted \(file.name) here."
            errorMessage = nil
            await load()
        } catch {
            handle(error)
        }
    }

    @MainActor
    private func copy(_ file: FileObject) async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            try await APIClient.shared.copyFile(
                serverId: server.id, location: join(directory, file.name)
            )
            infoMessage = "Copied \(file.name)."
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

// MARK: - File editor

private struct FileEditorView: View {
    let serverId: String
    let name: String
    let path: String
    var onSaved: () -> Void

    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var contents = ""
    @State private var originalContents = ""
    @State private var isLoading = true
    @State private var isSaving = false
    @State private var justSaved = false
    @State private var errorMessage: String?
    @State private var showingDiscardConfirmation = false

    private var isDirty: Bool { contents != originalContents }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()

                VStack(spacing: 12) {
                    if let errorMessage {
                        ErrorBanner(message: errorMessage) { self.errorMessage = nil }
                    }

                    if isLoading {
                        LoadingView(message: "Loading \(name)…")
                    } else {
                        TextEditor(text: $contents)
                            .font(.system(.footnote, design: .monospaced))
                            .scrollContentBackground(.hidden)
                            .autocorrectionDisabled(true)
                            .textInputAutocapitalization(.never)
                            .padding(8)
                            .cardStyle()

                        footer
                    }
                }
                .padding(16)
            }
            .navigationTitle(name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Close") {
                        if isDirty {
                            showingDiscardConfirmation = true
                        } else {
                            dismiss()
                        }
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    if isSaving {
                        ProgressView()
                    } else {
                        Button("Save") {
                            Task { await save() }
                        }
                        .bold()
                        .disabled(!isDirty || isLoading)
                    }
                }
            }
            .confirmationDialog(
                "Discard unsaved changes?",
                isPresented: $showingDiscardConfirmation,
                titleVisibility: .visible
            ) {
                Button("Discard Changes", role: .destructive) { dismiss() }
                Button("Keep Editing", role: .cancel) {}
            } message: {
                Text("Your edits to \(name) have not been saved.")
            }
            .task { await load() }
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Text(path)
                .font(.caption.monospaced())
                .foregroundColor(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            if justSaved && !isDirty {
                Label("Saved", systemImage: "checkmark.circle.fill")
                    .font(.caption.bold())
                    .foregroundColor(.green)
            } else if isDirty {
                Text("Unsaved changes")
                    .font(.caption.bold())
                    .foregroundColor(.orange)
            }
            Text("\(contents.count) chars")
                .font(.caption.monospacedDigit())
                .foregroundColor(.secondary)
        }
    }

    @MainActor
    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let fetched = try await APIClient.shared.fileContents(
                serverId: serverId,
                file: path
            )
            contents = fetched
            originalContents = fetched
            errorMessage = nil
        } catch {
            handle(error)
        }
    }

    @MainActor
    private func save() async {
        guard !isSaving else { return }
        isSaving = true
        defer { isSaving = false }
        do {
            try await APIClient.shared.writeFile(
                serverId: serverId,
                file: path,
                contents: contents
            )
            originalContents = contents
            justSaved = true
            errorMessage = nil
            onSaved()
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

// MARK: - Name prompt (new file / new folder / rename)

private struct NamePromptView: View {
    let title: String
    let fieldLabel: String
    let placeholder: String
    let confirmTitle: String
    let onSubmit: (String) async throws -> Void

    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @FocusState private var isFieldFocused: Bool

    @State private var name: String
    @State private var isWorking = false
    @State private var errorMessage: String?

    init(
        title: String,
        fieldLabel: String,
        placeholder: String,
        initialValue: String,
        confirmTitle: String,
        onSubmit: @escaping (String) async throws -> Void
    ) {
        self.title = title
        self.fieldLabel = fieldLabel
        self.placeholder = placeholder
        self.confirmTitle = confirmTitle
        self.onSubmit = onSubmit
        _name = State(initialValue: initialValue)
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var validationMessage: String? {
        if trimmedName.isEmpty { return "Enter a name." }
        if trimmedName.contains("/") { return "Names can't contain \"/\"." }
        if trimmedName == "." || trimmedName == ".." { return "That name isn't allowed." }
        return nil
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()

                VStack(alignment: .leading, spacing: 14) {
                    if let errorMessage {
                        ErrorBanner(message: errorMessage) { self.errorMessage = nil }
                    }

                    Text(fieldLabel)
                        .font(.caption.bold())
                        .foregroundColor(.secondary)
                        .textCase(.uppercase)

                    TextField(placeholder, text: $name)
                        .font(.body.monospaced())
                        .autocorrectionDisabled(true)
                        .textInputAutocapitalization(.never)
                        .submitLabel(.done)
                        .focused($isFieldFocused)
                        .onSubmit { Task { await submit() } }
                        .padding(14)
                        .cardStyle()

                    if let validationMessage, !name.isEmpty {
                        Text(validationMessage)
                            .font(.caption)
                            .foregroundColor(.orange)
                    }

                    Button {
                        Task { await submit() }
                    } label: {
                        HStack {
                            if isWorking { ProgressView().tint(.white) }
                            Text(confirmTitle).bold()
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                    }
                    .background(validationMessage == nil ? Theme.accent : Color.gray.opacity(0.4))
                    .foregroundColor(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .disabled(validationMessage != nil || isWorking)

                    Spacer()
                }
                .padding(16)
            }
            .navigationTitle(title)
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
    private func submit() async {
        guard validationMessage == nil, !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            try await onSubmit(trimmedName)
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

// MARK: - Date formatting

private func formatDate(_ date: Date) -> String {
    date.formatted(date: .abbreviated, time: .shortened)
}

// MARK: - Download from URL (files/pull)

private struct PullFileView: View {
    let serverId: String
    let directory: String
    var onDone: (String) -> Void

    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @FocusState private var isUrlFocused: Bool

    @State private var urlText = ""
    @State private var filename = ""
    @State private var isWorking = false
    @State private var errorMessage: String?

    private var trimmedUrl: String {
        urlText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isValidUrl: Bool {
        trimmedUrl.hasPrefix("https://") || trimmedUrl.hasPrefix("http://")
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()

                VStack(alignment: .leading, spacing: 14) {
                    if let errorMessage {
                        ErrorBanner(message: errorMessage) { self.errorMessage = nil }
                    }

                    Text("URL")
                        .font(.caption.bold())
                        .foregroundColor(.secondary)
                    TextField("https://example.com/file.jar", text: $urlText)
                        .keyboardType(.URL)
                        .font(.body.monospaced())
                        .autocorrectionDisabled(true)
                        .textInputAutocapitalization(.never)
                        .focused($isUrlFocused)
                        .padding(14)
                        .cardStyle()

                    Text("SAVE AS (OPTIONAL)")
                        .font(.caption.bold())
                        .foregroundColor(.secondary)
                    TextField("Leave empty to use the URL's file name", text: $filename)
                        .font(.body.monospaced())
                        .autocorrectionDisabled(true)
                        .textInputAutocapitalization(.never)
                        .padding(14)
                        .cardStyle()

                    Text("The server downloads the file into \(directory). Large files can take a while.")
                        .font(.caption)
                        .foregroundColor(.secondary)

                    Button {
                        Task { await pull() }
                    } label: {
                        HStack {
                            if isWorking { ProgressView().tint(.white) }
                            Text(isWorking ? "Downloading…" : "Download").bold()
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                    }
                    .background(isValidUrl && !isWorking
                                ? Theme.accent : Color.gray.opacity(0.4))
                    .foregroundColor(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .disabled(!isValidUrl || isWorking)

                    Spacer()
                }
                .padding(16)
            }
            .navigationTitle("Download from URL")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { dismiss() }
                        .disabled(isWorking)
                }
            }
            .onAppear { isUrlFocused = true }
        }
        .presentationDetents([.medium, .large])
    }

    @MainActor
    private func pull() async {
        guard isValidUrl, !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        let trimmedName = filename.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try await APIClient.shared.pullFile(
                serverId: serverId, url: trimmedUrl, directory: directory,
                filename: trimmedName.isEmpty ? nil : trimmedName
            )
            onDone("Downloaded into \(directory).")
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

// MARK: - Success banner

private struct FilesSuccessBanner: View {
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
