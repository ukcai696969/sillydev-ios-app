import SwiftUI
import UIKit

struct StartupView: View {
    let server: Server

    @EnvironmentObject private var appState: AppState

    @State private var command = ""
    @State private var variables: [StartupVariable] = []
    /// Current text-field values, keyed by env variable name.
    @State private var values: [String: String] = [:]
    /// Last saved values, used to tell whether a field has been edited.
    @State private var savedValues: [String: String] = [:]
    @State private var isLoading = true
    @State private var hasLoaded = false
    @State private var savingKeys: Set<String> = []
    @State private var errorMessage: String?
    @State private var infoMessage: String?
    @State private var copiedCommand = false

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
        .navigationTitle("Startup")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    // MARK: - Subviews

    @ViewBuilder
    private var content: some View {
        if isLoading && !hasLoaded {
            LoadingView(message: "Loading startup settings…")
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    commandCard

                    Label(
                        "Changes take effect the next time the server starts. Restart \(server.name) after saving.",
                        systemImage: "info.circle.fill"
                    )
                    .font(.caption)
                    .foregroundColor(.secondary)

                    sectionHeader("Variables")

                    if variables.isEmpty {
                        EmptyStateView(
                            systemImage: "slider.horizontal.3",
                            title: "No variables",
                            message: "This server's startup command has no configurable variables."
                        )
                        .padding(.vertical, 12)
                    } else {
                        ForEach(variables) { variable in
                            variableCard(variable)
                        }
                    }
                }
                .padding(16)
            }
            .refreshable { await load() }
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.caption.bold())
            .foregroundColor(.secondary)
            .textCase(.uppercase)
            .padding(.top, 6)
    }

    private var commandCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Startup Command", systemImage: "terminal.fill")
                    .font(.subheadline.bold())
                    .foregroundColor(.primary)
                Spacer()
                Button {
                    UIPasteboard.general.string = command
                    copiedCommand = true
                } label: {
                    Label(copiedCommand ? "Copied" : "Copy",
                          systemImage: copiedCommand ? "checkmark" : "doc.on.doc")
                        .font(.caption.bold())
                }
                .disabled(command.isEmpty)
            }

            Text(command.isEmpty ? "No startup command reported by the panel." : command)
                .font(.system(.footnote, design: .monospaced))
                .foregroundColor(command.isEmpty ? .secondary : .primary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(Color.black.opacity(0.35))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .padding(14)
        .cardStyle()
    }

    private func variableCard(_ variable: StartupVariable) -> some View {
        let key = variable.envVariable
        let isSaving = savingKeys.contains(key)
        let isEdited = (values[key] ?? "") != (savedValues[key] ?? "")

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Text(variable.name)
                    .font(.subheadline.weight(.medium))
                    .foregroundColor(.primary)
                Spacer()
                Text(key)
                    .font(.caption2.monospaced().bold())
                    .foregroundColor(Theme.accentSecondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Theme.accentSecondary.opacity(0.12))
                    .clipShape(Capsule())
                    .lineLimit(1)
            }

            if let description = variable.description, !description.isEmpty {
                Text(description)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            if variable.isEditable {
                TextField("Value", text: valueBinding(for: key))
                    .font(.body.monospaced())
                    .autocorrectionDisabled(true)
                    .textInputAutocapitalization(.never)
                    .padding(12)
                    .background(Color.black.opacity(0.35))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .disabled(isSaving)

                if !variable.rules.isEmpty {
                    Text(variable.rules)
                        .font(.caption2.monospaced())
                        .foregroundColor(.secondary)
                        .lineLimit(2)
                }

                if isEdited {
                    HStack(spacing: 10) {
                        Button {
                            values[key] = savedValues[key] ?? ""
                        } label: {
                            Text("Reset")
                                .font(.subheadline.bold())
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                        }
                        .background(Color.white.opacity(0.08))
                        .foregroundColor(.primary)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .disabled(isSaving)

                        Button {
                            Task { await save(variable) }
                        } label: {
                            HStack(spacing: 6) {
                                if isSaving { ProgressView().tint(.white) }
                                Text("Save").bold()
                            }
                            .font(.subheadline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                        }
                        .background(Theme.accent)
                        .foregroundColor(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .disabled(isSaving)
                    }
                }
            } else {
                HStack(spacing: 8) {
                    Text(displayValue(for: variable))
                        .font(.body.monospaced())
                        .foregroundColor(.secondary)
                        .textSelection(.enabled)
                        .lineLimit(3)
                    Spacer()
                    Label("Read-only", systemImage: "lock.fill")
                        .font(.caption2.bold())
                        .foregroundColor(.secondary)
                }
                .padding(12)
                .background(Color.white.opacity(0.04))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
        .padding(14)
        .cardStyle()
    }

    // MARK: - Helpers

    private func valueBinding(for key: String) -> Binding<String> {
        Binding(
            get: { values[key] ?? "" },
            set: { values[key] = $0 }
        )
    }

    private func displayValue(for variable: StartupVariable) -> String {
        let value = variable.serverValue ?? variable.defaultValue ?? ""
        return value.isEmpty ? "—" : value
    }

    // MARK: - Actions

    @MainActor
    private func load() async {
        if !hasLoaded { isLoading = true }
        defer { isLoading = false }
        do {
            let result = try await APIClient.shared.startup(serverId: server.id)
            command = result.0
            variables = result.1
            var loaded: [String: String] = [:]
            for variable in result.1 {
                loaded[variable.envVariable] =
                    variable.serverValue ?? variable.defaultValue ?? ""
            }
            values = loaded
            savedValues = loaded
            copiedCommand = false
            hasLoaded = true
            errorMessage = nil
        } catch {
            handle(error)
        }
    }

    @MainActor
    private func save(_ variable: StartupVariable) async {
        let key = variable.envVariable
        guard !savingKeys.contains(key) else { return }
        let newValue = values[key] ?? ""
        savingKeys.insert(key)
        defer { savingKeys.remove(key) }
        do {
            try await APIClient.shared.updateStartupVariable(
                serverId: server.id,
                key: key,
                value: newValue
            )
            savedValues[key] = newValue
            infoMessage = "\(variable.name) saved. Restart the server to apply it."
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
