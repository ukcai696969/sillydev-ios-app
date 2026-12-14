import SwiftUI

// Console protocol (from https://sillydev.co.uk/docs/panel/openapi.json,
// GET /servers/{server}/websocket):
//  - Credentials return { token, socket, sessions }; token lasts 10 minutes.
//  - Non-browser clients MUST send `Origin: https://sillydev.co.uk` or the
//    node rejects the upgrade.
//  - Frames are JSON text: {"event": "<name>", "args": ["..."]} (args always
//    a list of strings, may be omitted).
//  - First send {"event":"auth","args":[token]}; node replies "auth success"
//    then "status" (offline/starting/running/stopping), plus "stats" if offline.
//  - Send: "send logs" (recent history as "console output" lines, running
//    only), "send command" (args[0] = command, needs control.console),
//    "set state" (start/stop/restart/kill), "send stats".
//  - Receive: "console output", "status", "stats" (args[0] is a JSON string),
//    "daemon message", install/backup/transfer events, "token expiring"
//    (~1 min before expiry) / "token expired" -> fetch fresh credentials and
//    re-send "auth" on the SAME connection; "jwt error", "daemon error",
//    "throttled" (args[0] = event name).
//  - Rate limits: auth/send logs 2 per 5s, send command 10/s, others 4/s.
//  - Close codes: 4409 = suspended (do not reconnect), 4410 = node still
//    loading the server (wait a few seconds, reconnect).
//  - Credentials endpoint itself: 5 requests/min per server, shared — so we
//    only refetch on token events / reconnect, never on a timer.
// REST fallback: GET .../logs for initial lines, POST .../command to send.

struct ConsoleLine: Identifiable {
    let id = UUID()
    let text: String
    let isSystem: Bool
}

@MainActor
final class ConsoleConnection: ObservableObject {
    enum ConnectionState: Equatable {
        case disconnected
        case connecting
        case connected
        case fallback   // websocket unavailable; REST logs polling + command
        case suspended
    }

    @Published private(set) var lines: [ConsoleLine] = []
    @Published private(set) var connectionState: ConnectionState = .disconnected
    @Published private(set) var serverState: String = ""
    @Published private(set) var statsSummary: String?
    @Published var errorMessage: String?

    private let serverId: String
    private var task: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?
    private var fallbackPollTask: Task<Void, Never>?
    private var reconnectAttempts = 0
    private var tokenRefreshAttempts = 0
    private var userDisconnected = false
    private var loadedInitialLogs = false
    private var onUnauthorized: (() -> Void)?

    private static let maxLines = 500
    private static let maxReconnectAttempts = 5

    init(serverId: String) {
        self.serverId = serverId
    }

    func start(onUnauthorized: @escaping () -> Void) {
        self.onUnauthorized = onUnauthorized
        userDisconnected = false
        Task { await connect() }
    }

    func stop() {
        userDisconnected = true
        receiveTask?.cancel()
        fallbackPollTask?.cancel()
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
        connectionState = .disconnected
    }

    func reconnect() {
        reconnectAttempts = 0
        userDisconnected = false
        Task { await connect() }
    }

    // MARK: - Connect

    private func connect() async {
        guard !userDisconnected else { return }
        connectionState = .connecting
        errorMessage = nil

        if !loadedInitialLogs {
            await loadInitialLogs()
        }

        do {
            let credentials = try await APIClient.shared.websocketCredentials(serverId: serverId)
            guard let url = URL(string: credentials.url) else {
                throw APIError.decoding
            }
            var request = URLRequest(url: url)
            // Required by the node for non-browser clients.
            request.setValue("https://sillydev.co.uk", forHTTPHeaderField: "Origin")

            let socket = URLSession.shared.webSocketTask(with: request)
            task = socket
            socket.resume()
            send(event: "auth", args: [credentials.token])
            startReceiving(on: socket)
        } catch {
            if handleUnauthorized(error) { return }
            appendSystem("Couldn't open the live console (\(error.localizedDescription)). Using fallback.")
            startFallback()
        }
    }

    private func loadInitialLogs() async {
        loadedInitialLogs = true
        do {
            let history = try await APIClient.shared.logs(serverId: serverId)
            for line in history {
                append(line, isSystem: false)
            }
        } catch {
            _ = handleUnauthorized(error)
            // Non-fatal: "send logs" over the socket will fill history in.
        }
    }

    // MARK: - Receiving

    private func startReceiving(on socket: URLSessionWebSocketTask) {
        receiveTask?.cancel()
        receiveTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    let message = try await socket.receive()
                    guard let self else { return }
                    switch message {
                    case .string(let text):
                        self.handleFrame(text)
                    case .data(let data):
                        if let text = String(data: data, encoding: .utf8) {
                            self.handleFrame(text)
                        }
                    @unknown default:
                        break
                    }
                } catch {
                    guard let self else { return }
                    await self.handleDisconnect(socket: socket)
                    return
                }
            }
        }
    }

    private func handleFrame(_ text: String) {
        guard let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let event = object["event"] as? String else {
            return
        }
        let args = (object["args"] as? [String]) ?? []
        let first = args.first ?? ""

        switch event {
        case "auth success":
            connectionState = .connected
            reconnectAttempts = 0
            tokenRefreshAttempts = 0
            // History already loaded over REST; only ask the node if we have none.
            if lines.allSatisfy({ $0.isSystem }) {
                send(event: "send logs", args: [])
            }
            send(event: "send stats", args: [])
        case "console output", "install output", "transfer logs":
            append(first, isSystem: false)
        case "status":
            serverState = first
        case "stats":
            statsSummary = Self.summarizeStats(first)
            if let state = Self.statsState(first) { serverState = state }
        case "daemon message", "install started", "install completed",
             "backup restore completed", "transfer status":
            if !first.isEmpty { appendSystem(first) }
        case "token expiring", "token expired":
            Task { await refreshToken() }
        case "jwt error":
            appendSystem("Console token rejected\(first.isEmpty ? "" : ": \(first)")")
            Task { await refreshToken() }
        case "daemon error":
            appendSystem("Node error: \(first)")
        case "throttled":
            appendSystem("Sending too fast — \(first) messages are being dropped.")
        default:
            if event.hasPrefix("backup completed") {
                appendSystem("Backup completed.")
            }
            // Unknown events are ignored.
        }
    }

    /// Token is expiring/expired/rejected: fetch fresh credentials and
    /// re-auth on the same connection (no reconnect needed).
    private func refreshToken() async {
        guard tokenRefreshAttempts < 3 else {
            appendSystem("Couldn't refresh the console token.")
            return
        }
        tokenRefreshAttempts += 1
        do {
            let credentials = try await APIClient.shared.websocketCredentials(serverId: serverId)
            send(event: "auth", args: [credentials.token])
        } catch {
            if handleUnauthorized(error) { return }
            appendSystem("Token refresh failed: \(error.localizedDescription)")
        }
    }

    private func handleDisconnect(socket: URLSessionWebSocketTask) async {
        guard task === socket else { return }
        task = nil
        if userDisconnected {
            connectionState = .disconnected
            return
        }
        // 4409 = suspended (never reconnect), 4410 = node still loading.
        switch socket.closeCode.rawValue {
        case 4409:
            connectionState = .suspended
            appendSystem("Server is suspended — console unavailable.")
            return
        case 4410:
            appendSystem("Node is still loading this server, retrying…")
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            await connect()
            return
        default:
            break
        }
        reconnectAttempts += 1
        if reconnectAttempts <= Self.maxReconnectAttempts {
            connectionState = .connecting
            let delay = UInt64(min(reconnectAttempts * 2, 10))
            appendSystem("Connection lost, reconnecting in \(delay)s…")
            try? await Task.sleep(nanoseconds: delay * 1_000_000_000)
            await connect()
        } else {
            appendSystem("Live console unavailable. Using fallback (refreshes every few seconds).")
            startFallback()
        }
    }

    // MARK: - REST fallback

    private func startFallback() {
        connectionState = .fallback
        fallbackPollTask?.cancel()
        fallbackPollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard let self, !Task.isCancelled else { return }
                if let history = try? await APIClient.shared.logs(serverId: self.serverId) {
                    let systemLines = self.lines.filter { $0.isSystem }
                    self.lines = systemLines + history.map {
                        ConsoleLine(text: Self.stripANSI($0), isSystem: false)
                    }
                    self.trimLines()
                }
            }
        }
    }

    // MARK: - Sending

    func sendCommand(_ command: String) {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        append("> \(trimmed)", isSystem: true)

        if connectionState == .connected, task != nil {
            send(event: "send command", args: [trimmed])
        } else {
            // Socket down (or not yet authed): REST command endpoint.
            Task {
                do {
                    try await APIClient.shared.command(serverId: serverId, command: trimmed)
                } catch {
                    if handleUnauthorized(error) { return }
                    appendSystem("Command failed: \(error.localizedDescription)")
                }
            }
        }
    }

    private func send(event: String, args: [String]) {
        guard let task else { return }
        let payload: [String: Any] = ["event": event, "args": args]
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let text = String(data: data, encoding: .utf8) else { return }
        task.send(.string(text)) { [weak self] error in
            guard let error else { return }
            Task { @MainActor [weak self] in
                self?.appendSystem("Send failed: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - Lines

    private func append(_ text: String, isSystem: Bool) {
        for part in Self.stripANSI(text).components(separatedBy: "\n") where !part.isEmpty {
            lines.append(ConsoleLine(text: part, isSystem: isSystem))
        }
        trimLines()
    }

    private func appendSystem(_ text: String) {
        append(text, isSystem: true)
    }

    private func trimLines() {
        if lines.count > Self.maxLines {
            lines.removeFirst(lines.count - Self.maxLines)
        }
    }

    private func handleUnauthorized(_ error: Error) -> Bool {
        if let apiError = error as? APIError, case .unauthorized = apiError {
            onUnauthorized?()
            return true
        }
        return false
    }

    // MARK: - Helpers

    static func stripANSI(_ text: String) -> String {
        // CSI escape sequences, e.g. ESC[32m
        text.replacingOccurrences(
            of: "\u{001B}\\[[0-9;]*[A-Za-z]",
            with: "",
            options: .regularExpression
        )
    }

    private static func statsState(_ json: String) -> String? {
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return object["state"] as? String
    }

    private static func summarizeStats(_ json: String) -> String? {
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        var parts: [String] = []
        if let cpu = object["cpu_absolute"] as? Double {
            parts.append("CPU \(formatPercent(cpu))")
        }
        if let memory = object["memory_bytes"] as? NSNumber {
            parts.append("RAM \(formatBytes(memory.int64Value))")
        }
        if let uptime = object["uptime"] as? NSNumber, uptime.int64Value > 0 {
            parts.append("up \(formatUptime(ms: uptime.int64Value))")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

// MARK: - View

struct ConsoleView: View {
    let server: Server

    @EnvironmentObject private var appState: AppState
    @StateObject private var connection: ConsoleConnection
    @State private var commandText = ""
    @FocusState private var commandFocused: Bool

    init(server: Server) {
        self.server = server
        _connection = StateObject(wrappedValue: ConsoleConnection(serverId: server.id))
    }

    var body: some View {
        VStack(spacing: 0) {
            statusBar
            consoleOutput
            Divider().overlay(Theme.cardBorder)
            commandBar
        }
        .background(Color.black.ignoresSafeArea())
        .navigationTitle("Console")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            connection.start { appState.signOut() }
        }
        .onDisappear {
            connection.stop()
        }
    }

    private var statusBar: some View {
        HStack(spacing: 8) {
            StatusDot(state: statusDotState, size: 9)
            Text(statusText)
                .font(.caption.bold())
                .foregroundColor(.secondary)
            if let stats = connection.statsSummary {
                Text(stats)
                    .font(.caption.monospacedDigit())
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            if connection.connectionState == .fallback
                || connection.connectionState == .disconnected {
                Button("Reconnect") { connection.reconnect() }
                    .font(.caption.bold())
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Theme.card)
    }

    private var statusDotState: String {
        if connection.connectionState == .suspended { return "suspended" }
        if !connection.serverState.isEmpty { return connection.serverState }
        return connection.connectionState == .connected ? "running" : "offline"
    }

    private var statusText: String {
        switch connection.connectionState {
        case .connecting: return "Connecting…"
        case .connected:
            return connection.serverState.isEmpty ? "Connected" : connection.serverState.capitalized
        case .fallback: return "Fallback mode"
        case .suspended: return "Suspended"
        case .disconnected: return "Disconnected"
        }
    }

    private var consoleOutput: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if connection.lines.isEmpty {
                        Text(connection.connectionState == .connecting
                             ? "Connecting to console…"
                             : "No output yet. If the server is offline, start it first.")
                            .font(.system(.footnote, design: .monospaced))
                            .foregroundColor(.gray)
                            .padding(.top, 8)
                    }
                    ForEach(connection.lines) { line in
                        Text(line.text)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundColor(line.isSystem ? .orange : Color(red: 0.85, green: 0.9, blue: 0.85))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                            .id(line.id)
                    }
                    Color.clear.frame(height: 1).id("console-bottom")
                }
                .padding(12)
            }
            .onChange(of: connection.lines.count) { _ in
                withAnimation(.easeOut(duration: 0.2)) {
                    proxy.scrollTo("console-bottom", anchor: .bottom)
                }
            }
            .onTapGesture { commandFocused = false }
        }
    }

    private var commandBar: some View {
        HStack(spacing: 10) {
            Text(">")
                .font(.body.monospaced().bold())
                .foregroundColor(Theme.accentSecondary)
            TextField("Type a command…", text: $commandText)
                .font(.body.monospaced())
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.send)
                .focused($commandFocused)
                .onSubmit(sendCommand)
            Button(action: sendCommand) {
                Image(systemName: "paperplane.fill")
                    .foregroundColor(commandText.isEmpty ? .gray : Theme.accent)
            }
            .disabled(commandText.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.card)
    }

    private func sendCommand() {
        connection.sendCommand(commandText)
        commandText = ""
        commandFocused = true
    }
}
