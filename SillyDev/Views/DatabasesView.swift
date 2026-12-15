import SwiftUI
import UIKit

// MARK: - DatabasesView
//
// The account's databases (MariaDB / PostgreSQL / Redis-Valkey) with
// connection details, password rotation, read-only logins, backups and
// paid-plan management.
//
// Paid ordering goes through POST /billing/databases/checkout, which
// returns a Stripe Checkout URL opened in Safari — card details are
// never entered in the app. Backup download streams a gzipped SQL dump
// behind the Authorization header, so it is downloaded in-app and
// offered through the share sheet instead of a URL.

struct DatabasesView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.openURL) private var openURL

    @State private var overview: DatabaseOverview?
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var infoMessage: String?
    @State private var showingCreate = false

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()
                VStack(spacing: 0) {
                    if let errorMessage {
                        ErrorBanner(message: errorMessage) { self.errorMessage = nil }
                            .padding(.horizontal, 16)
                            .padding(.top, 12)
                    }
                    if let infoMessage {
                        DatabaseSuccessBanner(message: infoMessage) { self.infoMessage = nil }
                            .padding(.horizontal, 16)
                            .padding(.top, 12)
                    }
                    content
                }
            }
            .navigationTitle("Databases")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showingCreate = true
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .font(.title3)
                    }
                    .disabled(overview == nil)
                    .accessibilityLabel("Create database")
                }
            }
            .sheet(isPresented: $showingCreate) {
                if let overview {
                    CreateDatabaseSheet(overview: overview) { result in
                        showingCreate = false
                        switch result {
                        case .created(let database):
                            infoMessage = "Database \"\(database.label)\" created. Tap it for connection details."
                        case .checkout(let checkout):
                            handleCheckoutResult(checkout)
                        }
                        Task { await load() }
                    } onError: { message in
                        errorMessage = message
                    }
                }
            }
            .task { await load() }
        }
    }

    @ViewBuilder
    private var content: some View {
        if isLoading && overview == nil {
            LoadingView(message: "Loading databases…")
        } else if overview == nil {
            ScrollView {
                VStack(spacing: 16) {
                    EmptyStateView(
                        systemImage: "cylinder",
                        title: "Couldn't load databases",
                        message: errorMessage ?? "Something went wrong."
                    )
                    Button("Try Again") { Task { await load() } }
                        .font(.subheadline.bold())
                        .padding(.horizontal, 24)
                        .padding(.vertical, 12)
                        .background(Theme.accent)
                        .foregroundColor(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .padding(.top, 40)
            }
            .refreshable { await load() }
        } else if let overview {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    headerRow(overview)
                    if overview.databases.isEmpty {
                        EmptyStateView(
                            systemImage: "cylinder",
                            title: "No databases",
                            message: "Create a free MariaDB, PostgreSQL or Redis database to use from your servers."
                        )
                        .padding(.top, 24)
                    } else {
                        ForEach(overview.databases) { database in
                            NavigationLink {
                                DatabaseDetailView(
                                    database: database,
                                    plans: overview.plans,
                                    onChanged: { Task { await load() } }
                                )
                            } label: {
                                databaseCard(database)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    if !overview.orders.isEmpty {
                        ordersSection(overview)
                    }
                    createButton(overview)
                        .padding(.top, 4)
                }
                .padding(16)
            }
            .refreshable { await load() }
        }
    }

    private func headerRow(_ overview: DatabaseOverview) -> some View {
        HStack {
            Text("\(overview.owned) of \(overview.limit) free databases")
                .font(.caption.bold())
                .foregroundColor(.secondary)
                .textCase(.uppercase)
            Spacer()
            if overview.quotaBytes > 0 {
                Text("\(formatBytes(overview.quotaBytes)) each")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
    }

    private func databaseCard(_ database: UserDatabase) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: database.isValkey ? "bolt.horizontal.circle.fill" : "cylinder.fill")
                    .font(.title3)
                    .foregroundColor(Theme.accentSecondary)
                    .frame(width: 36, height: 36)
                    .background(Color.white.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(database.label.isEmpty ? "Database" : database.label)
                        .font(.subheadline.weight(.medium))
                        .foregroundColor(.primary)
                        .lineLimit(1)
                    Text("\(database.versionDisplayName) · \(database.host):\(database.port)")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                databaseStatusBadge(database)
                Image(systemName: "chevron.right")
                    .font(.caption.bold())
                    .foregroundColor(.secondary)
            }
            if let fraction = database.quotaFraction, let size = database.sizeBytes {
                UsageBar(
                    label: "Disk",
                    valueText: "\(formatBytes(size)) of \(formatBytes(database.quotaBytes))",
                    fraction: fraction
                )
            }
            if database.suspended {
                Label(suspensionText(database), systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundColor(.orange)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    private func ordersSection(_ overview: DatabaseOverview) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Orders in progress")
                .font(.caption.bold())
                .foregroundColor(.secondary)
                .textCase(.uppercase)
            ForEach(overview.orders) { order in
                HStack(spacing: 12) {
                    ProgressView()
                    VStack(alignment: .leading, spacing: 2) {
                        Text(order.label.isEmpty ? "Database order" : order.label)
                            .font(.subheadline.weight(.medium))
                        Text("\(order.plan.capitalized) plan · \(databasePrettify(order.status))")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                }
                .padding(14)
                .cardStyle()
            }
        }
        .padding(.top, 8)
    }

    private func createButton(_ overview: DatabaseOverview) -> some View {
        Button {
            showingCreate = true
        } label: {
            Label(overview.canCreate ? "Create Database" : "Order Paid Database",
                  systemImage: "plus.circle.fill")
                .bold()
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
        }
        .background(Theme.accent)
        .foregroundColor(.white)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func handleCheckoutResult(_ result: CheckoutResult) {
        if result.needsPaymentInBrowser, let url = result.url {
            infoMessage = "Opening Stripe Checkout in Safari to finish paying."
            openURL(url)
        } else {
            infoMessage = "Order placed. The database will appear here once it's ready — pull to refresh."
        }
    }

    @MainActor
    private func load() async {
        if overview == nil { isLoading = true }
        defer { isLoading = false }
        do {
            overview = try await APIClient.shared.databaseOverview()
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

// MARK: - Database detail

private struct DatabaseDetailView: View {
    @State private var database: UserDatabase
    let plans: [DatabasePlan]
    var onChanged: () -> Void

    @EnvironmentObject private var appState: AppState
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss

    @State private var backupsInfo: DatabaseBackupsInfo?
    @State private var isLoadingBackups = false
    @State private var isBusy = false
    @State private var busyBackupId: String?
    @State private var errorMessage: String?
    @State private var infoMessage: String?
    @State private var copiedKey: String?
    @State private var showPassword = false
    @State private var showReadonlyPassword = false
    @State private var pendingAction: PendingAction?
    @State private var showingDelete = false
    @State private var deleteConfirmationText = ""
    @State private var upgradePlan: DatabasePlan?
    @State private var downloadedBackupURL: URL?

    init(database: UserDatabase, plans: [DatabasePlan], onChanged: @escaping () -> Void) {
        _database = State(initialValue: database)
        self.plans = plans
        self.onChanged = onChanged
    }

    private enum PendingAction {
        case rotatePassword
        case addReadonly
        case removeReadonly
        case rotateReadonlyPassword
        case restoreBackup(DatabaseBackupEntry)
        case switchInterval
        case changePlan(String) // plan key, or "free"
        case keepPlan

        var title: String {
            switch self {
            case .rotatePassword: return "Rotate password?"
            case .addReadonly: return "Add read-only login?"
            case .removeReadonly: return "Remove read-only login?"
            case .rotateReadonlyPassword: return "Rotate read-only password?"
            case .restoreBackup: return "Restore this backup?"
            case .switchInterval: return "Switch billing interval?"
            case .changePlan(let key):
                return key == "free" ? "Move back to free?"
                                     : "Move to the \(key.capitalized) plan?"
            case .keepPlan: return "Keep current plan?"
            }
        }

        var confirmTitle: String {
            switch self {
            case .rotatePassword, .rotateReadonlyPassword: return "Rotate Password"
            case .addReadonly: return "Add Login"
            case .removeReadonly: return "Remove Login"
            case .restoreBackup: return "Restore Backup"
            case .switchInterval: return "Switch Billing"
            case .changePlan: return "Change Plan"
            case .keepPlan: return "Keep Plan"
            }
        }

        var isDestructive: Bool {
            switch self {
            case .removeReadonly, .restoreBackup: return true
            default: return false
            }
        }

        func message(database: UserDatabase) -> String {
            switch self {
            case .rotatePassword:
                return "A new password is generated and the old one stops working at once. Anything connecting with the old password will need updating."
            case .addReadonly:
                return "A second login that can read everything but change nothing, on the same host, port and database."
            case .removeReadonly:
                return "Anything using the read-only login is disconnected and cannot connect again. The main login is not affected."
            case .rotateReadonlyPassword:
                return "The read-only login gets a new password and its open sessions are closed. The main login is not affected."
            case .restoreBackup(let backup):
                let when = backup.createdAt.map { databaseFormatDate($0) } ?? "this backup"
                return "The database's contents are replaced with \(when). It is offline for a few seconds, and what it holds now is backed up first so the restore can be undone for 7 days."
            case .switchInterval:
                let yearly = database.subscription?.isYearly ?? false
                return "From the next renewal the plan is billed \(yearly ? "monthly" : "yearly"). Nothing changes until then, and you can switch back before then."
            case .changePlan(let key):
                if key == "free" {
                    return "The database moves back to the free plan at the next bill. It is refused while it holds more than the free plan allows."
                }
                return "A bigger plan happens now and the difference for the rest of the month is charged straight away. A smaller plan waits for the next bill."
            case .keepPlan:
                return "The scheduled plan change is cancelled and the database stays on its current plan."
            }
        }
    }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 20) {
                    if let errorMessage {
                        ErrorBanner(message: errorMessage) { self.errorMessage = nil }
                    }
                    if let infoMessage {
                        DatabaseSuccessBanner(message: infoMessage) { self.infoMessage = nil }
                    }
                    headerCard
                    connectionSection
                    if !database.isValkey {
                        readonlySection
                    }
                    planSection
                    if !database.isValkey {
                        backupsSection
                    }
                    dangerSection
                }
                .padding(16)
            }
            .refreshable { await reload() }
        }
        .navigationTitle(database.label.isEmpty ? "Database" : database.label)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if !database.isValkey {
                await loadBackups()
            }
        }
        .confirmationDialog(
            pendingAction?.title ?? "",
            isPresented: pendingActionBinding,
            titleVisibility: .visible
        ) {
            if let pendingAction {
                Button(pendingAction.confirmTitle,
                       role: pendingAction.isDestructive ? .destructive : nil) {
                    Task { await perform(pendingAction) }
                }
            }
            Button("Cancel", role: .cancel) { pendingAction = nil }
        } message: {
            Text(pendingAction?.message(database: database) ?? "")
        }
        .sheet(isPresented: $showingDelete) {
            deleteSheet
        }
        .sheet(item: $upgradePlan) { plan in
            DatabaseUpgradeSheet(database: database, plan: plan) { result in
                upgradePlan = nil
                if result.needsPaymentInBrowser, let url = result.url {
                    infoMessage = "Opening Stripe Checkout in Safari to finish paying."
                    openURL(url)
                } else {
                    infoMessage = "Order placed. Pull to refresh to see the new plan."
                }
                onChanged()
                Task { await reload() }
            } onError: { message in
                errorMessage = message
            }
        }
    }

    // MARK: Header

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: database.isValkey ? "bolt.horizontal.circle.fill" : "cylinder.fill")
                    .font(.title2)
                    .foregroundColor(Theme.accentSecondary)
                    .frame(width: 44, height: 44)
                    .background(Color.white.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(database.label.isEmpty ? "Database" : database.label)
                        .font(.headline)
                    Text(database.versionDisplayName)
                        .font(.caption)
                        .foregroundColor(.secondary)
                    if let createdAt = database.createdAt {
                        Text("Created \(databaseFormatDate(createdAt))")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
                Spacer()
                databaseStatusBadge(database)
            }
            if let fraction = database.quotaFraction, let size = database.sizeBytes {
                UsageBar(
                    label: "Disk",
                    valueText: "\(formatBytes(size)) of \(formatBytes(database.quotaBytes))",
                    fraction: fraction
                )
            } else if database.quotaBytes > 0 {
                Text("Quota \(formatBytes(database.quotaBytes))")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            if database.suspended {
                Label(suspensionText(database), systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundColor(.orange)
            }
            if let error = database.lastRestoreError ?? database.lastDeleteError
                ?? database.lastMoveError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundColor(.red)
            }
            if let valkey = database.valkey {
                valkeyDetails(valkey)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    private func valkeyDetails(_ valkey: ValkeyInfo) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if valkey.memoryBytes > 0 {
                UsageBar(
                    label: "Memory",
                    valueText: "\(formatBytes(valkey.usedMemoryBytes)) of \(formatBytes(valkey.memoryBytes))",
                    fraction: Double(valkey.usedMemoryBytes) / Double(valkey.memoryBytes)
                )
            }
            HStack(spacing: 14) {
                if let keys = valkey.keys {
                    Text("\(keys) keys").font(.caption).foregroundColor(.secondary)
                }
                if let clients = valkey.clients {
                    Text("\(clients) clients").font(.caption).foregroundColor(.secondary)
                }
                if let policy = valkey.evictionPolicy {
                    Text(policy).font(.caption).foregroundColor(.secondary)
                }
                if let tlsPort = valkey.tlsPort {
                    Text("TLS port \(tlsPort)").font(.caption).foregroundColor(.secondary)
                }
            }
            if let idleDeletionAt = valkey.idleDeletionAt {
                Text("Deleted if unused until \(databaseFormatDate(idleDeletionAt)) — connecting keeps it.")
                    .font(.caption)
                    .foregroundColor(.orange)
            }
        }
    }

    // MARK: Connection

    private var connectionSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader("Connection")
            VStack(spacing: 0) {
                copyRow(key: "host", label: "Host", value: database.host)
                rowDivider
                copyRow(key: "port", label: "Port", value: String(database.port))
                if !database.isValkey && !database.name.isEmpty {
                    rowDivider
                    copyRow(key: "name", label: "Database", value: database.name)
                }
                rowDivider
                copyRow(key: "username", label: "Username", value: database.username)
                rowDivider
                passwordRow(
                    key: "password",
                    label: "Password",
                    password: database.password,
                    isRevealed: $showPassword
                )
            }
            .padding(.vertical, 4)
            .cardStyle()

            HStack(spacing: 10) {
                Button {
                    copy(database.connectionString, key: "connection")
                } label: {
                    Label(copiedKey == "connection" ? "Copied" : "Copy Connection String",
                          systemImage: copiedKey == "connection" ? "checkmark" : "link")
                        .font(.subheadline.bold())
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                }
                .background(Color.white.opacity(0.08))
                .foregroundColor(.primary)
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))

                Button {
                    pendingAction = .rotatePassword
                } label: {
                    HStack(spacing: 6) {
                        if isBusy { ProgressView() }
                        Label("Rotate Password", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .font(.subheadline.bold())
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                }
                .background(Color.orange.opacity(0.15))
                .foregroundColor(.orange)
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                .disabled(isBusy)
            }
        }
    }

    private var rowDivider: some View {
        Divider().background(Color.white.opacity(0.06)).padding(.leading, 16)
    }

    private func copyRow(key: String, label: String, value: String) -> some View {
        HStack(spacing: 12) {
            Text(label)
                .font(.subheadline)
                .foregroundColor(.secondary)
                .frame(width: 86, alignment: .leading)
            Text(value.isEmpty ? "—" : value)
                .font(.subheadline.monospaced())
                .foregroundColor(.primary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            Button {
                copy(value, key: key)
            } label: {
                Image(systemName: copiedKey == key ? "checkmark" : "doc.on.doc")
                    .font(.subheadline)
                    .foregroundColor(copiedKey == key ? .green : Theme.accentSecondary)
            }
            .disabled(value.isEmpty)
            .accessibilityLabel("Copy \(label)")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
    }

    private func passwordRow(key: String, label: String, password: String,
                             isRevealed: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            Text(label)
                .font(.subheadline)
                .foregroundColor(.secondary)
                .frame(width: 86, alignment: .leading)
            Text(isRevealed.wrappedValue ? password : String(repeating: "•", count: 12))
                .font(.subheadline.monospaced())
                .foregroundColor(.primary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            Button {
                isRevealed.wrappedValue.toggle()
            } label: {
                Image(systemName: isRevealed.wrappedValue ? "eye.slash" : "eye")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
            }
            .accessibilityLabel(isRevealed.wrappedValue ? "Hide \(label)" : "Show \(label)")
            Button {
                copy(password, key: key)
            } label: {
                Image(systemName: copiedKey == key ? "checkmark" : "doc.on.doc")
                    .font(.subheadline)
                    .foregroundColor(copiedKey == key ? .green : Theme.accentSecondary)
            }
            .disabled(password.isEmpty)
            .accessibilityLabel("Copy \(label)")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
    }

    private func copy(_ value: String, key: String) {
        UIPasteboard.general.string = value
        copiedKey = key
    }

    // MARK: Read-only login

    private var readonlySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader("Read-only login")
            if let readonly = database.readonly {
                VStack(spacing: 0) {
                    copyRow(key: "ro-username", label: "Username",
                            value: readonly.username ?? "")
                    rowDivider
                    passwordRow(key: "ro-password", label: "Password",
                                password: readonly.password ?? "",
                                isRevealed: $showReadonlyPassword)
                }
                .padding(.vertical, 4)
                .cardStyle()
                HStack(spacing: 10) {
                    Button {
                        pendingAction = .rotateReadonlyPassword
                    } label: {
                        Label("Rotate Password", systemImage: "arrow.triangle.2.circlepath")
                            .font(.subheadline.bold())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                    }
                    .background(Color.white.opacity(0.08))
                    .foregroundColor(.primary)
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .disabled(isBusy)

                    Button(role: .destructive) {
                        pendingAction = .removeReadonly
                    } label: {
                        Label("Remove", systemImage: "trash")
                            .font(.subheadline.bold())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                    }
                    .background(Color.red.opacity(0.15))
                    .foregroundColor(.red)
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .disabled(isBusy)
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    Text("A second login that can read every table but change nothing — handy for dashboards and reporting.")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                    Button {
                        pendingAction = .addReadonly
                    } label: {
                        HStack {
                            if isBusy { ProgressView() }
                            Label("Add Read-only Login", systemImage: "eye.fill")
                                .bold()
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                    }
                    .background(Color.white.opacity(0.08))
                    .foregroundColor(.primary)
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .disabled(isBusy)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .cardStyle()
            }
        }
    }

    // MARK: Plan

    private var planSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader("Plan")
            if let subscription = database.subscription {
                paidPlanCard(subscription)
            } else {
                freePlanCard
            }
        }
    }

    private func paidPlanCard(_ subscription: DatabaseSubscriptionInfo) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(subscription.planName.isEmpty ? "Paid" : subscription.planName) plan")
                        .font(.subheadline.weight(.medium))
                    Text(paidPlanDetailLine(subscription))
                        .font(.caption)
                        .foregroundColor(.secondary)
                    if let end = subscription.currentPeriodEnd {
                        Text("Renews \(databaseFormatDate(end))")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    if let scheduled = subscription.scheduledPlan {
                        Text(scheduled == "free"
                             ? "Moving back to free at the next bill"
                             : "Moving to \(scheduled.capitalized) at the next bill")
                            .font(.caption)
                            .foregroundColor(.orange)
                    }
                    if let scheduledInterval = subscription.scheduledInterval {
                        Text("Switching to \(scheduledInterval == "year" ? "yearly" : "monthly") billing at renewal")
                            .font(.caption)
                            .foregroundColor(.orange)
                    }
                }
                Spacer()
                databaseBadge(text: subscription.status.capitalized,
                              color: subscription.status == "active" ? .green : .orange)
            }
            if let issue = subscription.paymentIssue {
                Button {
                    if let url = issue.url { openURL(url) }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundColor(.orange)
                        Text(issue.type == "requires_action"
                             ? "Your bank needs you to confirm the payment"
                             : "The last payment failed — tap to fix it")
                            .font(.caption.weight(.medium))
                            .multilineTextAlignment(.leading)
                        Spacer()
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .background(Color.orange.opacity(0.15))
                .foregroundColor(.primary)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .disabled(issue.url == nil)
            }
            Menu {
                if subscription.scheduledPlan != nil {
                    Button {
                        pendingAction = .keepPlan
                    } label: {
                        Label("Keep Current Plan", systemImage: "checkmark.circle")
                    }
                }
                Button {
                    pendingAction = .switchInterval
                } label: {
                    Label(subscription.isYearly ? "Bill Monthly Instead" : "Bill Yearly Instead",
                          systemImage: "calendar")
                }
                .disabled(!subscription.intervalSwitchAvailable
                          && subscription.scheduledInterval == nil)
                ForEach(plans.filter { $0.key != subscription.planKey }) { plan in
                    Button {
                        pendingAction = .changePlan(plan.key)
                    } label: {
                        Label("\(plan.name) — \(plan.size) (\(formatPence(plan.pricePence))/month)",
                              systemImage: "arrow.up.arrow.down.circle")
                    }
                }
                Button(role: .destructive) {
                    pendingAction = .changePlan("free")
                } label: {
                    Label("Move Back to Free", systemImage: "arrow.down.circle")
                }
            } label: {
                HStack(spacing: 6) {
                    if isBusy { ProgressView() }
                    Label("Manage Plan", systemImage: "slider.horizontal.3")
                }
                .font(.subheadline.bold())
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
            }
            .background(Color.white.opacity(0.08))
            .foregroundColor(.primary)
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .disabled(isBusy)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    private func paidPlanDetailLine(_ subscription: DatabaseSubscriptionInfo) -> String {
        var parts: [String] = []
        if let size = subscription.planSize, !size.isEmpty {
            parts.append(size)
        }
        if let price = subscription.periodPricePence ?? subscription.planPricePence {
            parts.append("\(formatPence(price))/\(subscription.isYearly ? "year" : "month")")
        }
        return parts.joined(separator: " · ")
    }

    private var freePlanCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Free plan")
                        .font(.subheadline.weight(.medium))
                    Text(database.quotaBytes > 0
                         ? "\(formatBytes(database.quotaBytes)) disk quota"
                         : "Free disk quota")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
                databaseBadge(text: "Free", color: .gray)
            }
            if plans.isEmpty {
                Text("Paid plans aren't on sale right now.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            } else {
                ForEach(plans) { plan in
                    Button {
                        upgradePlan = plan
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "arrow.up.circle.fill")
                                .foregroundColor(Theme.accentSecondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Upgrade to \(plan.name) — \(plan.size)")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundColor(.primary)
                                Text("\(formatPence(plan.pricePence))/month"
                                     + (plan.yearlyPricePence.map {
                                         " · \(formatPence($0))/year"
                                       } ?? ""))
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.bold())
                                .foregroundColor(.secondary)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.white.opacity(0.05))
                        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    // MARK: Backups

    private var backupsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                sectionHeader("Backups")
                Spacer()
                if let backupsInfo, backupsInfo.retentionDays > 0 {
                    Text("Kept \(backupsInfo.retentionDays) days")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            if isLoadingBackups && backupsInfo == nil {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Loading backups…")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .cardStyle()
            } else if let backupsInfo {
                if !backupsInfo.enabled {
                    Text("Daily backups are switched off. Backups already taken are kept.")
                        .font(.caption)
                        .foregroundColor(.orange)
                }
                if backupsInfo.backingUp {
                    Label("A backup is being taken — pull to refresh", systemImage: "clock")
                        .font(.caption)
                        .foregroundColor(.orange)
                }
                if let error = backupsInfo.lastManualError {
                    Label("Last backup failed: \(error)", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundColor(.red)
                }
                if backupsInfo.backups.isEmpty {
                    Text("No backups yet. One is taken every day, and you can take one now.")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .cardStyle()
                } else {
                    ForEach(backupsInfo.backups) { backup in
                        backupRow(backup, info: backupsInfo)
                    }
                }
                Button {
                    Task { await createBackup() }
                } label: {
                    HStack {
                        if isBusy { ProgressView().tint(.white) }
                        Label(backupsInfo.manualLeftToday > 0
                              ? "Back Up Now (\(backupsInfo.manualLeftToday) left today)"
                              : "Back Up Now (none left today)",
                              systemImage: "archivebox.fill")
                            .bold()
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                }
                .background(Theme.accent)
                .foregroundColor(.white)
                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                .disabled(isBusy || backupsInfo.backingUp
                          || backupsInfo.manualLeftToday <= 0)
                .opacity(backupsInfo.manualLeftToday <= 0 ? 0.5 : 1)

                if let downloadedBackupURL {
                    ShareLink(item: downloadedBackupURL) {
                        Label("Share Downloaded Backup", systemImage: "square.and.arrow.up")
                            .font(.subheadline.bold())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .background(Color.white.opacity(0.08))
                    .foregroundColor(.primary)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            } else {
                Button("Load Backups") { Task { await loadBackups() } }
                    .font(.subheadline.bold())
                    .padding(.horizontal, 20)
                    .padding(.vertical, 11)
                    .background(Color.white.opacity(0.08))
                    .foregroundColor(.primary)
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            }
        }
    }

    private func backupRow(_ backup: DatabaseBackupEntry, info: DatabaseBackupsInfo) -> some View {
        let isRowBusy = busyBackupId == backup.id
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: backup.pinned ? "pin.fill" : "archivebox.fill")
                    .font(.title3)
                    .foregroundColor(backup.pinned ? .yellow : Theme.accentSecondary)
                    .frame(width: 36, height: 36)
                    .background(Color.white.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(backup.createdAt.map { databaseFormatDateTime($0) } ?? backup.id)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                    Text(backupDetailLine(backup))
                        .font(.caption)
                        .foregroundColor(.secondary)
                    if let keepUntil = backup.keepUntil {
                        Text("Kept until at least \(databaseFormatDate(keepUntil))")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
                Spacer()
                databaseBadge(text: backup.kindDisplayName, color: .gray)
            }
            HStack(spacing: 10) {
                Button {
                    pendingAction = .restoreBackup(backup)
                } label: {
                    HStack(spacing: 6) {
                        if isRowBusy { ProgressView() }
                        Label("Restore", systemImage: "arrow.counterclockwise")
                    }
                    .font(.subheadline.bold())
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                }
                .background(Color.white.opacity(0.08))
                .foregroundColor(.primary)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .disabled(isRowBusy || isBusy)

                Button {
                    Task { await downloadBackup(backup) }
                } label: {
                    Label("Download", systemImage: "arrow.down.circle")
                        .font(.subheadline.bold())
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
                .background(Color.white.opacity(0.08))
                .foregroundColor(.primary)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .disabled(isRowBusy || isBusy)

                Button {
                    Task { await togglePin(backup) }
                } label: {
                    Image(systemName: backup.pinned ? "pin.slash" : "pin")
                        .font(.subheadline.bold())
                        .padding(.vertical, 10)
                        .padding(.horizontal, 14)
                }
                .background(backup.pinned ? Color.yellow.opacity(0.15) : Color.white.opacity(0.08))
                .foregroundColor(backup.pinned ? .yellow : .primary)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .disabled(isRowBusy || isBusy || (!backup.pinned && info.pins <= 0))
                .accessibilityLabel(backup.pinned ? "Unpin backup" : "Pin backup")
            }
            if info.pins <= 0 && !backup.pinned {
                Text("Pinning backups past retention is a paid-plan feature.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .padding(14)
        .cardStyle()
    }

    private func backupDetailLine(_ backup: DatabaseBackupEntry) -> String {
        var parts = [formatBytes(backup.sizeBytes)]
        if let version = backup.version, !version.isEmpty {
            parts.append(version)
        }
        if backup.pinned {
            parts.append("Pinned")
        }
        return parts.joined(separator: " · ")
    }

    // MARK: Danger zone / delete

    private var dangerSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader("Danger zone")
            Button(role: .destructive) {
                deleteConfirmationText = ""
                showingDelete = true
            } label: {
                Label("Delete Database", systemImage: "trash.fill")
                    .font(.subheadline.bold())
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
            }
            .background(Color.red.opacity(0.15))
            .foregroundColor(.red)
            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
            .disabled(isBusy)
        }
    }

    private var deleteSheet: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()
                VStack(alignment: .leading, spacing: 16) {
                    Label("Delete \"\(database.label)\"?", systemImage: "exclamationmark.triangle.fill")
                        .font(.headline)
                        .foregroundColor(.red)
                    Text("The database and all its data are deleted. A final backup is kept for 7 days, but anything connecting to it stops working. This cannot be undone from the app.")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                    Text("Type the database name to confirm:")
                        .font(.caption.bold())
                        .foregroundColor(.secondary)
                        .textCase(.uppercase)
                    TextField(database.label, text: $deleteConfirmationText)
                        .textFieldStyle(.plain)
                        .autocorrectionDisabled(true)
                        .textInputAutocapitalization(.never)
                        .padding(12)
                        .cardStyle()
                    Button(role: .destructive) {
                        Task { await deleteDatabase() }
                    } label: {
                        HStack {
                            if isBusy { ProgressView().tint(.white) }
                            Label("Delete Database", systemImage: "trash.fill")
                                .bold()
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                    }
                    .background(Color.red)
                    .foregroundColor(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .disabled(isBusy || deleteConfirmationText != database.label)
                    .opacity(deleteConfirmationText == database.label ? 1 : 0.5)
                    Spacer()
                }
                .padding(16)
            }
            .navigationTitle("Delete Database")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { showingDelete = false }
                        .disabled(isBusy)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    // MARK: Small helpers

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.caption.bold())
            .foregroundColor(.secondary)
            .textCase(.uppercase)
    }

    private var pendingActionBinding: Binding<Bool> {
        Binding(
            get: { pendingAction != nil },
            set: { if !$0 { pendingAction = nil } }
        )
    }

    // MARK: Actions

    @MainActor
    private func reload() async {
        do {
            let overview = try await APIClient.shared.databaseOverview()
            if let fresh = overview.databases.first(where: { $0.id == database.id }) {
                database = fresh
            }
            errorMessage = nil
        } catch {
            handle(error)
        }
        if !database.isValkey {
            await loadBackups()
        }
    }

    @MainActor
    private func loadBackups() async {
        if backupsInfo == nil { isLoadingBackups = true }
        defer { isLoadingBackups = false }
        do {
            let info = try await APIClient.shared.databaseBackups(id: database.id)
            backupsInfo = DatabaseBackupsInfo(
                enabled: info.enabled,
                retentionDays: info.retentionDays,
                manualPerDay: info.manualPerDay,
                pins: info.pins,
                manualLeftToday: info.manualLeftToday,
                failures: info.failures,
                backingUp: info.backingUp,
                lastManualError: info.lastManualError,
                backups: info.backups.sorted {
                    ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast)
                }
            )
        } catch {
            handle(error)
        }
    }

    @MainActor
    private func perform(_ action: PendingAction) async {
        guard !isBusy else { return }
        isBusy = true
        defer {
            isBusy = false
            pendingAction = nil
        }
        do {
            switch action {
            case .rotatePassword:
                database = try await APIClient.shared.rotateDatabasePassword(id: database.id)
                showPassword = true
                infoMessage = "Password rotated. The new password is shown in Connection — update anything that connects with the old one."
            case .addReadonly:
                database = try await APIClient.shared.addDatabaseReadonlyLogin(id: database.id)
                showReadonlyPassword = true
                infoMessage = "Read-only login added. Its password is shown below."
            case .removeReadonly:
                database = try await APIClient.shared.removeDatabaseReadonlyLogin(id: database.id)
                infoMessage = "Read-only login removed."
            case .rotateReadonlyPassword:
                database = try await APIClient.shared.rotateDatabaseReadonlyPassword(id: database.id)
                showReadonlyPassword = true
                infoMessage = "Read-only password rotated. The new password is shown below."
            case .restoreBackup(let backup):
                database = try await APIClient.shared.restoreDatabaseBackup(
                    id: database.id, backupId: backup.id
                )
                infoMessage = "Restoring the backup — the database is offline until it finishes. Pull to refresh."
            case .switchInterval:
                let yearly = database.subscription?.isYearly ?? false
                _ = try await APIClient.shared.setDatabaseBillingInterval(
                    databaseId: database.id, interval: yearly ? "month" : "year"
                )
                infoMessage = "Billing interval switch scheduled for the next renewal."
                await reload()
            case .changePlan(let key):
                _ = try await APIClient.shared.changeDatabasePlan(
                    databaseId: database.id, plan: key
                )
                infoMessage = key == "free"
                    ? "Move back to free scheduled for the next bill."
                    : "Plan change requested. A bigger plan applies now; a smaller one at the next bill."
                await reload()
            case .keepPlan:
                _ = try await APIClient.shared.keepDatabasePlan(databaseId: database.id)
                infoMessage = "Scheduled plan change cancelled."
                await reload()
            }
            errorMessage = nil
            onChanged()
        } catch {
            handle(error)
        }
    }

    @MainActor
    private func createBackup() async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            try await APIClient.shared.createDatabaseBackup(id: database.id)
            infoMessage = "Backup started. It will appear in the list once it finishes — pull to refresh."
            errorMessage = nil
            await loadBackups()
        } catch {
            handle(error)
        }
    }

    @MainActor
    private func togglePin(_ backup: DatabaseBackupEntry) async {
        guard busyBackupId == nil else { return }
        busyBackupId = backup.id
        defer { busyBackupId = nil }
        do {
            if backup.pinned {
                try await APIClient.shared.unpinDatabaseBackup(id: database.id, backupId: backup.id)
                infoMessage = "Backup unpinned — retention can delete it again."
            } else {
                try await APIClient.shared.pinDatabaseBackup(id: database.id, backupId: backup.id)
                infoMessage = "Backup pinned — it is kept past retention."
            }
            errorMessage = nil
            await loadBackups()
        } catch {
            handle(error)
        }
    }

    @MainActor
    private func downloadBackup(_ backup: DatabaseBackupEntry) async {
        guard busyBackupId == nil else { return }
        busyBackupId = backup.id
        defer { busyBackupId = nil }
        do {
            let data = try await APIClient.shared.downloadDatabaseBackup(
                id: database.id, backupId: backup.id
            )
            let fileName = "\(database.label.isEmpty ? "database" : database.label)-\(backup.id).sql.gz"
                .replacingOccurrences(of: "/", with: "-")
                .replacingOccurrences(of: " ", with: "-")
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent(fileName)
            try data.write(to: url, options: .atomic)
            downloadedBackupURL = url
            infoMessage = "Backup downloaded (\(formatBytes(Int64(data.count)))). Use Share Downloaded Backup to save it."
            errorMessage = nil
        } catch {
            handle(error)
        }
    }

    @MainActor
    private func deleteDatabase() async {
        guard !isBusy, deleteConfirmationText == database.label else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            _ = try await APIClient.shared.deleteDatabase(id: database.id)
            showingDelete = false
            onChanged()
            dismiss()
        } catch {
            showingDelete = false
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

// MARK: - Create database sheet

private enum CreateDatabaseResult {
    case created(UserDatabase)
    case checkout(CheckoutResult)
}

/// Creates a free database, or orders a paid one (label + version +
/// plan through database checkout, paid in Safari / saved card / credit).
private struct CreateDatabaseSheet: View {
    let overview: DatabaseOverview
    var onDone: (CreateDatabaseResult) -> Void
    var onError: (String) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var label = ""
    @State private var versionId: Int = 0
    /// Plan key; "" means free.
    @State private var planKey = ""
    @State private var yearly = false
    @State private var payment: DatabasePayment = .card
    @State private var billing: BillingOverview?
    @State private var isOrdering = false
    @State private var localError: String?

    private var selectedPlan: DatabasePlan? {
        overview.plans.first { $0.key == planKey }
    }

    private var canCreate: Bool {
        !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && versionId != 0
            && !isOrdering
            && (selectedPlan != nil || overview.canCreate)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if let localError {
                            ErrorBanner(message: localError) { self.localError = nil }
                        }
                        if !overview.canCreate {
                            ErrorBanner(message: "You've used all \(overview.limit) free databases. Choose a paid plan below, or delete a free one first.")
                        }
                        labelField
                        versionPicker
                        planPicker
                        if let plan = selectedPlan {
                            intervalPicker
                            DatabasePaymentPicker(
                                pricePence: plan.pricePence(yearly: yearly),
                                yearlyByCardBlocked: yearly && !plan.yearlyByCard,
                                savedCard: billing?.savedCard,
                                balancePence: billing?.balancePence ?? 0,
                                payment: $payment
                            )
                        }
                        createButton
                    }
                    .padding(16)
                }
            }
            .navigationTitle("Create Database")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { dismiss() }
                        .disabled(isOrdering)
                }
            }
            .task { await prepare() }
        }
    }

    private var labelField: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Name")
                .font(.caption.bold())
                .foregroundColor(.secondary)
                .textCase(.uppercase)
            TextField("e.g. Discord bot", text: $label)
                .textFieldStyle(.plain)
                .autocorrectionDisabled(true)
                .padding(12)
                .cardStyle()
            Text("The database name, username and password are generated for you.")
                .font(.caption)
                .foregroundColor(.secondary)
        }
    }

    private var versionPicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Engine & version")
                .font(.caption.bold())
                .foregroundColor(.secondary)
                .textCase(.uppercase)
            if overview.activeVersions.isEmpty {
                Text("No versions are available for new databases right now.")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .cardStyle()
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(overview.activeVersions.enumerated()), id: \.element.id) { index, version in
                        Button {
                            versionId = version.id
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: versionId == version.id
                                      ? "checkmark.circle.fill" : "circle")
                                    .foregroundColor(versionId == version.id
                                                     ? Theme.accent : .secondary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(version.name)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundColor(.primary)
                                    Text(version.engineDisplayName
                                         + (version.label == "recommended" ? " · Recommended" : ""))
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                                Spacer()
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .contentShape(Rectangle())
                        }
                        if index < overview.activeVersions.count - 1 {
                            Divider().background(Color.white.opacity(0.06))
                                .padding(.leading, 48)
                        }
                    }
                }
                .padding(.vertical, 4)
                .cardStyle()
            }
        }
    }

    private var planPicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Plan")
                .font(.caption.bold())
                .foregroundColor(.secondary)
                .textCase(.uppercase)
            VStack(spacing: 0) {
                planRow(key: "", title: "Free",
                        subtitle: overview.quotaBytes > 0
                            ? "\(formatBytes(overview.quotaBytes)) disk"
                            : "Free disk quota",
                        enabled: overview.canCreate)
                ForEach(overview.plans) { plan in
                    Divider().background(Color.white.opacity(0.06)).padding(.leading, 48)
                    planRow(key: plan.key,
                            title: "\(plan.name) — \(plan.size)",
                            subtitle: "\(formatPence(plan.pricePence))/month"
                                + (plan.yearlyPricePence.map {
                                    " · \(formatPence($0))/year"
                                  } ?? ""),
                            enabled: true)
                }
            }
            .padding(.vertical, 4)
            .cardStyle()
        }
    }

    private func planRow(key: String, title: String, subtitle: String, enabled: Bool) -> some View {
        Button {
            planKey = key
        } label: {
            HStack(spacing: 12) {
                Image(systemName: planKey == key ? "checkmark.circle.fill" : "circle")
                    .foregroundColor(planKey == key ? Theme.accent : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.medium))
                        .foregroundColor(.primary)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
    }

    private var intervalPicker: some View {
        Picker("Billing interval", selection: $yearly) {
            Text("Monthly").tag(false)
            Text("Yearly -10%").tag(true)
        }
        .pickerStyle(.segmented)
    }

    private var createButton: some View {
        Button {
            Task { await create() }
        } label: {
            HStack {
                if isOrdering { ProgressView().tint(.white) }
                Label(buttonTitle, systemImage: "plus.circle.fill")
                    .bold()
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
        }
        .background(Theme.accent)
        .foregroundColor(.white)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .disabled(!canCreate)
        .opacity(canCreate ? 1 : 0.5)
    }

    private var buttonTitle: String {
        if isOrdering { return "Working…" }
        if let plan = selectedPlan {
            return "Order — \(formatPence(plan.pricePence(yearly: yearly)))/\(yearly ? "year" : "month")"
        }
        return "Create Database"
    }

    @MainActor
    private func prepare() async {
        if versionId == 0 {
            versionId = overview.activeVersions.first {
                $0.label == "recommended"
            }?.id ?? overview.activeVersions.first?.id ?? 0
        }
        if !overview.canCreate, let firstPlan = overview.plans.first {
            planKey = firstPlan.key
        }
        // Balance / saved card for the paid options; failure just means
        // those options show as unavailable and card checkout still works.
        billing = try? await APIClient.shared.billingOverview()
    }

    @MainActor
    private func create() async {
        guard canCreate else { return }
        isOrdering = true
        defer { isOrdering = false }
        let trimmedLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            if let plan = selectedPlan {
                let result = try await APIClient.shared.databaseCheckout(
                    plan: plan.key,
                    label: trimmedLabel,
                    versionId: versionId,
                    interval: yearly ? "year" : "month",
                    useSavedCard: payment == .savedCard,
                    payWithCredit: payment == .credit
                )
                onDone(.checkout(result))
            } else {
                let database = try await APIClient.shared.createDatabase(
                    label: trimmedLabel, versionId: versionId
                )
                onDone(.created(database))
            }
        } catch {
            localError = error.localizedDescription
            onError(error.localizedDescription)
        }
    }
}

// MARK: - Upgrade sheet

/// Puts an existing free database on a paid plan.
private struct DatabaseUpgradeSheet: View {
    let database: UserDatabase
    let plan: DatabasePlan
    var onDone: (CheckoutResult) -> Void
    var onError: (String) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var yearly = false
    @State private var payment: DatabasePayment = .card
    @State private var billing: BillingOverview?
    @State private var isOrdering = false
    @State private var localError: String?

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if let localError {
                            ErrorBanner(message: localError) { self.localError = nil }
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("\(plan.name) plan — \(plan.size)")
                                    .font(.headline)
                                Spacer()
                                Text("\(formatPence(plan.pricePence(yearly: yearly)))/\(yearly ? "year" : "month")")
                                    .font(.headline)
                            }
                            Text("For \"\(database.label)\" (\(database.versionDisplayName)). Paid databases don't count towards your free limit.")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .cardStyle()

                        Picker("Billing interval", selection: $yearly) {
                            Text("Monthly").tag(false)
                            Text("Yearly -10%").tag(true)
                        }
                        .pickerStyle(.segmented)

                        DatabasePaymentPicker(
                            pricePence: plan.pricePence(yearly: yearly),
                            yearlyByCardBlocked: yearly && !plan.yearlyByCard,
                            savedCard: billing?.savedCard,
                            balancePence: billing?.balancePence ?? 0,
                            payment: $payment
                        )

                        Button {
                            Task { await order() }
                        } label: {
                            HStack {
                                if isOrdering { ProgressView().tint(.white) }
                                Label(isOrdering
                                      ? "Placing order…"
                                      : "Upgrade — \(formatPence(plan.pricePence(yearly: yearly)))/\(yearly ? "year" : "month")",
                                      systemImage: "arrow.up.circle.fill")
                                    .bold()
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                        }
                        .background(Theme.accent)
                        .foregroundColor(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .disabled(isOrdering)
                    }
                    .padding(16)
                }
            }
            .navigationTitle("Upgrade Database")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { dismiss() }
                        .disabled(isOrdering)
                }
            }
            .task {
                billing = try? await APIClient.shared.billingOverview()
            }
        }
    }

    @MainActor
    private func order() async {
        guard !isOrdering else { return }
        isOrdering = true
        defer { isOrdering = false }
        do {
            let result = try await APIClient.shared.databaseCheckout(
                plan: plan.key,
                databaseId: database.id,
                interval: yearly ? "year" : "month",
                useSavedCard: payment == .savedCard,
                payWithCredit: payment == .credit
            )
            onDone(result)
        } catch {
            localError = error.localizedDescription
            onError(error.localizedDescription)
        }
    }
}

// MARK: - Payment picker (database checkout)

private enum DatabasePayment: String, CaseIterable {
    case card = "Card (Stripe Checkout)"
    case savedCard = "Saved card"
    case credit = "Account credit"
}

private struct DatabasePaymentPicker: View {
    let pricePence: Int
    let yearlyByCardBlocked: Bool
    let savedCard: SavedCard?
    let balancePence: Int
    @Binding var payment: DatabasePayment

    private var creditCovers: Bool { balancePence >= pricePence }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Pay with")
                .font(.caption.bold())
                .foregroundColor(.secondary)
                .textCase(.uppercase)
            VStack(spacing: 0) {
                row(.card,
                    subtitle: yearlyByCardBlocked
                        ? "Yearly by card isn't available for this plan"
                        : "Opens Stripe Checkout in Safari",
                    enabled: !yearlyByCardBlocked)
                Divider().background(Color.white.opacity(0.06)).padding(.leading, 48)
                row(.savedCard,
                    subtitle: savedCard.map { $0.displayName } ?? "No card on file",
                    enabled: savedCard != nil && !yearlyByCardBlocked)
                Divider().background(Color.white.opacity(0.06)).padding(.leading, 48)
                row(.credit,
                    subtitle: creditCovers
                        ? "Balance \(formatPence(balancePence)) — renews from credit"
                        : "Balance \(formatPence(balancePence)) doesn't cover \(formatPence(pricePence))",
                    enabled: creditCovers)
            }
            .padding(.vertical, 4)
            .cardStyle()
        }
    }

    private func row(_ option: DatabasePayment, subtitle: String, enabled: Bool) -> some View {
        Button {
            payment = option
        } label: {
            HStack(spacing: 12) {
                Image(systemName: payment == option ? "checkmark.circle.fill" : "circle")
                    .foregroundColor(payment == option ? Theme.accent : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(option.rawValue)
                        .font(.subheadline.weight(.medium))
                        .foregroundColor(.primary)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
    }
}

// MARK: - Shared database view helpers

private struct DatabaseSuccessBanner: View {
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

private func databaseStatusBadge(_ database: UserDatabase) -> some View {
    if database.suspended {
        return databaseBadge(text: "Suspended", color: .red)
    }
    switch database.status.lowercased() {
    case "ready":
        return databaseBadge(text: database.isPaid ? "Paid" : "Ready",
                             color: database.isPaid ? Theme.accentSecondary : .green)
    case "moving", "restoring", "deleting":
        return databaseBadge(text: database.status.capitalized, color: .orange)
    default:
        return databaseBadge(text: database.status.isEmpty ? "Unknown" : database.status.capitalized,
                             color: .gray)
    }
}

private func databaseBadge(text: String, color: Color) -> some View {
    Text(text)
        .font(.caption2.bold())
        .foregroundColor(color)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(color.opacity(0.15))
        .clipShape(Capsule())
}

private func suspensionText(_ database: UserDatabase) -> String {
    if let message = database.suspensionMessage, !message.isEmpty {
        return "Suspended: \(message)"
    }
    switch database.suspensionReason {
    case "unpaid":
        return "Suspended — its plan's latest payment is outstanding. Paying lifts it."
    case "over_quota":
        return "Suspended — it holds more than its plan allows. Upgrade or delete data."
    case "plan_ended":
        return database.deletionDueAt.map {
            "Suspended — its plan ended. Subscribe again before \(databaseFormatDate($0)) to restore it."
        } ?? "Suspended — its plan ended. Subscribe again to restore it."
    case "abuse":
        return "Suspended with the rest of the account."
    default:
        return "Suspended — connections are blocked, data is kept."
    }
}

private func databaseFormatDate(_ date: Date) -> String {
    date.formatted(date: .abbreviated, time: .omitted)
}

private func databaseFormatDateTime(_ date: Date) -> String {
    date.formatted(date: .abbreviated, time: .shortened)
}

/// "awaiting_payment" -> "Awaiting payment"
private func databasePrettify(_ raw: String) -> String {
    let spaced = raw.replacingOccurrences(of: "_", with: " ")
        .replacingOccurrences(of: "-", with: " ")
    guard let first = spaced.first else { return spaced }
    return first.uppercased() + spaced.dropFirst()
}
