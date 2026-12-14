import SwiftUI

struct OnboardingView: View {
    @EnvironmentObject private var appState: AppState
    @State private var apiKey = ""
    @State private var isSigningIn = false
    @State private var errorMessage: String?

    private var trimmedKey: String {
        apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var keyLooksValid: Bool {
        trimmedKey.hasPrefix("sdevc_") && trimmedKey.count > 10
    }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()

            ScrollView {
                VStack(spacing: 24) {
                    header
                    keyCard
                    instructionsCard
                }
                .padding(20)
                .padding(.top, 40)
            }
        }
    }

    private var header: some View {
        VStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Theme.accent, Theme.accentSecondary],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 84, height: 84)
                Image(systemName: "server.rack")
                    .font(.system(size: 38, weight: .semibold))
                    .foregroundColor(.white)
            }
            Text("SillyDev")
                .font(.largeTitle.bold())
            Text("Manage your Silly Development servers from your phone.")
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
        }
    }

    private var keyCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("API key")
                .font(.headline)

            SecureField("sdevc_…", text: $apiKey)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.body.monospaced())
                .padding(12)
                .background(Color.white.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Theme.cardBorder, lineWidth: 1)
                )
                .submitLabel(.go)
                .onSubmit { Task { await signIn() } }

            if !trimmedKey.isEmpty && !trimmedKey.hasPrefix("sdevc_") {
                Label("Keys start with sdevc_ — check you copied the whole key.",
                      systemImage: "info.circle")
                    .font(.caption)
                    .foregroundColor(.orange)
            }

            if let errorMessage {
                ErrorBanner(message: errorMessage) { self.errorMessage = nil }
            }

            Button {
                Task { await signIn() }
            } label: {
                HStack {
                    if isSigningIn {
                        ProgressView().tint(.white)
                    }
                    Text(isSigningIn ? "Checking key…" : "Connect")
                        .font(.headline)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(keyLooksValid && !isSigningIn ? Theme.accent : Color.gray.opacity(0.4))
                .foregroundColor(.white)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .disabled(!keyLooksValid || isSigningIn)
        }
        .padding(18)
        .cardStyle()
    }

    private var instructionsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Where do I get a key?")
                .font(.headline)

            instructionRow(number: 1, text: "Open the Silly Development panel and sign in.")
            instructionRow(number: 2, text: "Go to Account, then API keys.")
            instructionRow(number: 3, text: "Create a key and copy it — it starts with sdevc_ and is only shown once.")
            instructionRow(number: 4, text: "Paste it above. It's stored securely on this device only.")

            Link(destination: URL(string: "https://sillydev.co.uk/panel")!) {
                Label("Open the panel", systemImage: "arrow.up.right.square")
                    .font(.subheadline.bold())
            }
            .padding(.top, 2)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    private func instructionRow(number: Int, text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(number)")
                .font(.caption.bold())
                .foregroundColor(.white)
                .frame(width: 20, height: 20)
                .background(Theme.accent)
                .clipShape(Circle())
            Text(text)
                .font(.subheadline)
                .foregroundColor(.secondary)
        }
    }

    private func signIn() async {
        guard keyLooksValid, !isSigningIn else { return }
        isSigningIn = true
        errorMessage = nil
        defer { isSigningIn = false }
        do {
            try await appState.signIn(key: trimmedKey)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
