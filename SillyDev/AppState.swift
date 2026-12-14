import Foundation
import Combine

// MARK: - AppState
//
// Owns authentication state for the app. On launch it loads any saved API
// key from the Keychain into APIClient.shared and considers the user
// signed in (the account itself is fetched lazily / on sign-in; a stale
// key will surface as APIError.unauthorized on the first request).

@MainActor
final class AppState: ObservableObject {
    @Published private(set) var isAuthenticated: Bool
    @Published private(set) var account: Account?

    init() {
        if let key = KeychainStore.load() {
            APIClient.shared.setKey(key)
            isAuthenticated = true
        } else {
            isAuthenticated = false
        }
        account = nil
    }

    /// Validates the key against the panel (`GET /account`) and, only if
    /// it is accepted, saves it to the Keychain and signs in.
    /// Throws `APIError` (e.g. `.unauthorized` for a bad key) and leaves
    /// any previous sign-in untouched on failure.
    func signIn(key: String) async throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        // validateKey(_:) restores the previous key if this one fails,
        // and leaves the new key set on APIClient.shared if it succeeds.
        let validatedAccount = try await APIClient.shared.validateKey(trimmed)
        KeychainStore.save(apiKey: trimmed)
        account = validatedAccount
        isAuthenticated = true
    }

    /// Clears the saved key and returns to the signed-out state.
    func signOut() {
        KeychainStore.delete()
        APIClient.shared.setKey(nil)
        account = nil
        isAuthenticated = false
    }

    /// Re-fetches the account for the current key (e.g. after launch,
    /// when `account` is still nil). Signs out if the key is rejected.
    func refreshAccount() async {
        guard isAuthenticated else { return }
        do {
            account = try await APIClient.shared.account()
        } catch APIError.unauthorized {
            signOut()
        } catch {
            // Transient failure (offline, rate limited...): keep the
            // session and whatever account info we already have.
        }
    }
}
