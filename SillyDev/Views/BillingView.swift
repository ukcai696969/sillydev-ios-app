import SwiftUI

// MARK: - BillingView
//
// Balance + "On its way" (pending referral credit), paid plans with a
// Monthly/Yearly toggle, subscriptions with cancel/resume/interval/plan
// actions, and credit activity (History/Pending).
//
// Ordering goes through POST /billing/checkout, which returns a Stripe
// Checkout URL opened in Safari — the app never sees card details.
// There is no credit top-up endpoint in the API, so there is no top-up
// button; credit arrives via referral rewards (the Pending tab).

struct BillingView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.openURL) private var openURL

    @State private var overview: BillingOverview?
    @State private var credit: CreditActivity?
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var infoMessage: String?
    @State private var yearly = false
    @State private var creditTab: CreditTab = .history
    @State private var busyServerUuid: String?
    @State private var pendingAction: PendingAction?
    @State private var checkoutContext: CheckoutContext?

    private enum CreditTab: String, CaseIterable {
        case history = "History"
        case pending = "Pending"
    }

    private struct CheckoutContext: Identifiable {
        var plan: BillingPlan
        var yearly: Bool
        var preselectedServerUuid: String?
        var id: String { plan.key + (preselectedServerUuid ?? "") }
    }

    private enum PendingAction {
        case cancel(Subscription)
        case resume(Subscription)
        case cancelImmediately(Subscription)
        case switchInterval(Subscription)
        case keepPlan(Subscription)
        case changePlan(Subscription, PlanChangeOption)

        var subscription: Subscription {
            switch self {
            case .cancel(let sub), .resume(let sub),
                 .cancelImmediately(let sub), .switchInterval(let sub),
                 .keepPlan(let sub), .changePlan(let sub, _):
                return sub
            }
        }

        var title: String {
            switch self {
            case .cancel(let sub):
                return "Cancel \(sub.plan?.name ?? "paid") plan for \(displayName(sub))?"
            case .resume(let sub):
                return "Keep \(sub.plan?.name ?? "paid") plan for \(displayName(sub))?"
            case .cancelImmediately(let sub):
                return "End plan for \(displayName(sub)) now?"
            case .switchInterval(let sub):
                return sub.isYearly ? "Switch \(displayName(sub)) to monthly billing?"
                                    : "Switch \(displayName(sub)) to yearly billing?"
            case .keepPlan(let sub):
                return "Keep current plan for \(displayName(sub))?"
            case .changePlan(let sub, let option):
                return "Move \(displayName(sub)) to the \(option.key.capitalized) plan?"
            }
        }

        var confirmTitle: String {
            switch self {
            case .cancel: return "Cancel at Period End"
            case .resume: return "Keep Plan"
            case .cancelImmediately: return "End Plan Now"
            case .switchInterval: return "Switch Billing"
            case .keepPlan: return "Keep Plan"
            case .changePlan: return "Change Plan"
            }
        }

        var isDestructive: Bool {
            switch self {
            case .cancel, .cancelImmediately: return true
            default: return false
            }
        }

        var message: String {
            let sub = subscription
            let periodEnd = sub.currentPeriodEnd.map { billingFormatDate($0) } ?? "the end of the current period"
            switch self {
            case .cancel:
                return "The server keeps its paid size until \(periodEnd), then drops to free. Nothing is refunded, and you can undo this until then."
            case .resume:
                return "The plan will renew as normal on \(periodEnd)."
            case .cancelImmediately:
                let refund = sub.immediateDowngrade?.refundPence ?? 0
                return "The plan ends straight away and \(formatPence(refund)) is refunded. The server becomes a free server if you have a free slot, and is suspended otherwise."
            case .switchInterval:
                return "Nothing changes until \(periodEnd). From then on the plan is billed \(sub.isYearly ? "monthly" : "yearly"). You can switch back before then at no cost."
            case .keepPlan:
                return "The scheduled move to \(sub.scheduledPlanName ?? "a smaller plan") is cancelled and the server stays on its current plan."
            case .changePlan(_, let option):
                if option.isUpgrade {
                    return "The server moves up straight away and is resized and restarted. About \(formatPence(option.chargeNowPence)) is charged now for the rest of the period."
                }
                return "The server moves down at the next bill (\(periodEnd)). Nothing is charged or refunded now."
            }
        }

        private func displayName(_ sub: Subscription) -> String {
            sub.serverName.isEmpty ? "this server" : sub.serverName
        }
    }

    /// Screenshot fallback, only used when the API returns no plans.
    private static let fallbackPlans: [BillingPlan] = [
        BillingPlan(key: "standard", name: "Standard", pricePence: 75,
                    memoryMB: 512, diskMB: 2048, cpuPercent: 50),
        BillingPlan(key: "plus", name: "Plus", pricePence: 175,
                    memoryMB: 1280, diskMB: 5120, cpuPercent: 125),
        BillingPlan(key: "ultra", name: "Ultra", pricePence: 350,
                    memoryMB: 2560, diskMB: 10240, cpuPercent: 250),
    ]

    private var plans: [BillingPlan] {
        if let overview, !overview.plans.isEmpty { return overview.plans }
        if let overview, let defaultPlan = overview.defaultPlan { return [defaultPlan] }
        return Self.fallbackPlans
    }

    private var usingFallbackPlans: Bool {
        guard let overview else { return false }
        return overview.plans.isEmpty && overview.defaultPlan == nil
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()
                content
            }
            .navigationTitle("Billing")
            .navigationBarTitleDisplayMode(.inline)
            .task { await load() }
            .sheet(item: $checkoutContext) { context in
                CheckoutSheet(
                    plan: context.plan,
                    yearly: context.yearly,
                    preselectedServerUuid: context.preselectedServerUuid,
                    savedCard: overview?.savedCard,
                    balancePence: overview?.balancePence ?? 0,
                    yearlyAvailable: (overview?.yearlyEnabled ?? false)
                        || context.plan.yearlyPricePence != nil
                ) { result in
                    checkoutContext = nil
                    handleCheckoutResult(result)
                } onError: { message in
                    errorMessage = message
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
                Text(pendingAction?.message ?? "")
            }
        }
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        if isLoading && overview == nil {
            LoadingView(message: "Loading billing…")
        } else if overview == nil {
            ScrollView {
                VStack(spacing: 16) {
                    EmptyStateView(
                        systemImage: "creditcard",
                        title: "Couldn't load billing",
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
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 20) {
                    if let errorMessage {
                        ErrorBanner(message: errorMessage) { self.errorMessage = nil }
                    }
                    if let infoMessage {
                        BillingSuccessBanner(message: infoMessage) { self.infoMessage = nil }
                    }
                    if let overview {
                        if overview.restricted || overview.sandbox {
                            ErrorBanner(message: overview.sandbox
                                ? "Billing is in sandbox (test) mode."
                                : "Billing is currently limited to administrators.")
                        }
                        balanceCard(overview)
                        if let expiry = overview.freeMonthOfferExpiresAt {
                            freeMonthBanner(overview, expiry: expiry)
                        }
                        plansSection(overview)
                        if !overview.subscriptions.isEmpty {
                            subscriptionsSection(overview)
                        }
                        if !overview.restorable.isEmpty {
                            restorableSection(overview)
                        }
                        if !overview.databaseSubscriptions.isEmpty {
                            databaseSubscriptionsSection(overview)
                        }
                        creditSection
                    }
                }
                .padding(16)
            }
            .refreshable { await load() }
        }
    }

    // MARK: Balance

    private func balanceCard(_ overview: BillingOverview) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Balance")
                        .font(.caption.bold())
                        .foregroundColor(.secondary)
                        .textCase(.uppercase)
                    Text(formatPence(overview.balancePence))
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                        .foregroundColor(.primary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    Text("On its way")
                        .font(.caption.bold())
                        .foregroundColor(.secondary)
                        .textCase(.uppercase)
                    Text(formatPence(overview.pendingPence))
                        .font(.title3.bold())
                        .foregroundColor(Theme.accentSecondary)
                    Text("referral credit")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            if let card = overview.savedCard {
                Divider().background(Color.white.opacity(0.08))
                HStack(spacing: 8) {
                    Image(systemName: "creditcard.fill")
                        .foregroundColor(.secondary)
                    Text(card.displayName)
                        .font(.subheadline)
                        .foregroundColor(.primary)
                    Spacer()
                    if card.expMonth > 0 {
                        Text(String(format: "Expires %02d/%d", card.expMonth, card.expYear))
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    private func freeMonthBanner(_ overview: BillingOverview, expiry: Date) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "gift.fill")
                .foregroundColor(Theme.accentSecondary)
            VStack(alignment: .leading, spacing: 2) {
                Text("Free month offer")
                    .font(.subheadline.bold())
                Text("A free month of \(overview.freeMonthOfferPlanName ?? "a paid plan") is available until \(billingFormatDate(expiry)). Claim it from the panel when ordering.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            Spacer()
        }
        .padding(12)
        .background(Theme.accentSecondary.opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: Plans

    private func plansSection(_ overview: BillingOverview) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader("Paid plans")
            Picker("Billing interval", selection: $yearly) {
                Text("Monthly").tag(false)
                Text("Yearly -\(Int(overview.yearlyDiscountPercent.rounded()))%").tag(true)
            }
            .pickerStyle(.segmented)

            ForEach(plans) { plan in
                planCard(plan)
            }

            if usingFallbackPlans {
                Text("The panel didn't return its plan list, so these are the standard prices. Ordering is unavailable until it does — pull to refresh.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            } else {
                Text("Prices are per server. Ordering opens Stripe Checkout in Safari; yearly is charged up front.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
    }

    private func planCard(_ plan: BillingPlan) -> some View {
        let price = plan.pricePence(yearly: yearly)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(plan.name)
                    .font(.headline)
                Spacer()
                Text(formatPence(price))
                    .font(.title3.bold())
                Text(yearly ? "/year" : "/month")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            HStack(spacing: 16) {
                planSpec(icon: "cpu", text: "\(plan.cpuPercent)% CPU")
                planSpec(icon: "memorychip", text: "\(billingFormatMB(plan.memoryMB)) RAM")
                planSpec(icon: "internaldrive", text: "\(billingFormatMB(plan.diskMB)) Disk")
            }
            if yearly {
                Text("That's \(formatPence(Int((Double(price) / 12.0).rounded()))) a month, billed yearly.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            Button {
                checkoutContext = CheckoutContext(plan: plan, yearly: yearly,
                                                  preselectedServerUuid: nil)
            } label: {
                Label("Order \(plan.name)", systemImage: "cart.fill")
                    .font(.subheadline.bold())
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
            }
            .background(Theme.accent)
            .foregroundColor(.white)
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .disabled(usingFallbackPlans)
            .opacity(usingFallbackPlans ? 0.5 : 1)
        }
        .padding(16)
        .cardStyle()
    }

    private func planSpec(icon: String, text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.caption)
                .foregroundColor(Theme.accentSecondary)
            Text(text)
                .font(.caption.weight(.medium))
                .foregroundColor(.primary)
        }
    }

    // MARK: Subscriptions

    private func subscriptionsSection(_ overview: BillingOverview) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader("Your subscriptions")
            ForEach(overview.subscriptions) { sub in
                subscriptionCard(sub)
            }
        }
    }

    private func subscriptionCard(_ sub: Subscription) -> some View {
        let isBusy = busyServerUuid == sub.serverUuid
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "server.rack")
                    .font(.title3)
                    .foregroundColor(Theme.accentSecondary)
                    .frame(width: 36, height: 36)
                    .background(Color.white.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(sub.serverName.isEmpty ? "Server" : sub.serverName)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                    Text(subscriptionDetailLine(sub))
                        .font(.caption)
                        .foregroundColor(.secondary)
                    if let end = sub.currentPeriodEnd {
                        Text(sub.cancelAtPeriodEnd
                             ? "Plan ends \(billingFormatDate(end))"
                             : "Renews \(billingFormatDate(end))")
                            .font(.caption)
                            .foregroundColor(sub.cancelAtPeriodEnd ? .orange : .secondary)
                    }
                    if let scheduledName = sub.scheduledPlanName {
                        Text("Moving to \(scheduledName) at the next bill")
                            .font(.caption)
                            .foregroundColor(.orange)
                    }
                    if let scheduledInterval = sub.scheduledInterval {
                        Text("Switching to \(scheduledInterval == "year" ? "yearly" : "monthly") billing at renewal")
                            .font(.caption)
                            .foregroundColor(.orange)
                    }
                    if sub.inFreeMonth {
                        Text("On its free month")
                            .font(.caption)
                            .foregroundColor(Theme.accentSecondary)
                    }
                }
                Spacer()
                billingBadge(text: sub.status.capitalized,
                             color: sub.status == "active" || sub.status == "trialing" ? .green : .orange)
            }

            if let issue = sub.paymentIssue {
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
                        if issue.url != nil {
                            Image(systemName: "arrow.up.forward.square")
                                .font(.caption)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .background(Color.orange.opacity(0.15))
                .foregroundColor(.primary)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .disabled(issue.url == nil)
            }

            HStack(spacing: 10) {
                if sub.cancelAtPeriodEnd {
                    actionButton(title: "Keep Plan", icon: "arrow.uturn.backward",
                                 isBusy: isBusy) {
                        pendingAction = .resume(sub)
                    }
                } else {
                    actionButton(title: "Cancel", icon: "xmark.circle",
                                 isBusy: isBusy, destructive: true) {
                        pendingAction = .cancel(sub)
                    }
                }
                Menu {
                    if sub.scheduledPlanKey != nil {
                        Button {
                            pendingAction = .keepPlan(sub)
                        } label: {
                            Label("Keep Current Plan", systemImage: "checkmark.circle")
                        }
                    }
                    Button {
                        pendingAction = .switchInterval(sub)
                    } label: {
                        Label(sub.isYearly ? "Bill Monthly Instead" : "Bill Yearly Instead",
                              systemImage: "calendar")
                    }
                    .disabled(!sub.intervalSwitchAvailable && sub.scheduledInterval == nil)
                    ForEach(sub.planChanges) { option in
                        Button {
                            pendingAction = .changePlan(sub, option)
                        } label: {
                            Label(option.isUpgrade
                                  ? "Upgrade to \(option.key.capitalized) (+\(formatPence(option.chargeNowPence)) now)"
                                  : "Move Down to \(option.key.capitalized)",
                                  systemImage: option.isUpgrade ? "arrow.up.circle" : "arrow.down.circle")
                        }
                    }
                    if sub.immediateDowngrade?.available == true {
                        Button(role: .destructive) {
                            pendingAction = .cancelImmediately(sub)
                        } label: {
                            Label("End Now (\(formatPence(sub.immediateDowngrade?.refundPence ?? 0)) refund)",
                                  systemImage: "bolt.slash")
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        if isBusy { ProgressView() }
                        Label("Manage", systemImage: "slider.horizontal.3")
                    }
                    .font(.subheadline.bold())
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                }
                .background(Color.white.opacity(0.08))
                .foregroundColor(.primary)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .disabled(isBusy)
            }
        }
        .padding(14)
        .cardStyle()
    }

    private func subscriptionDetailLine(_ sub: Subscription) -> String {
        var parts: [String] = []
        if let plan = sub.plan {
            parts.append("\(plan.name) plan")
        }
        if let periodPrice = sub.periodPricePence ?? sub.plan?.pricePence {
            parts.append("\(formatPence(periodPrice))/\(sub.isYearly ? "year" : "month")")
        }
        return parts.joined(separator: " · ")
    }

    private func actionButton(title: String, icon: String, isBusy: Bool,
                              destructive: Bool = false,
                              action: @escaping () -> Void) -> some View {
        Button(role: destructive ? .destructive : nil, action: action) {
            HStack(spacing: 6) {
                if isBusy { ProgressView() }
                Label(title, systemImage: icon)
            }
            .font(.subheadline.bold())
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
        }
        .background(destructive ? Color.red.opacity(0.15) : Color.white.opacity(0.08))
        .foregroundColor(destructive ? .red : .primary)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .disabled(isBusy)
    }

    // MARK: Restorable / database subscriptions

    private func restorableSection(_ overview: BillingOverview) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader("Lapsed servers")
            ForEach(overview.restorable) { server in
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Image(systemName: "pause.circle.fill")
                            .foregroundColor(.orange)
                        Text(server.serverName.isEmpty ? "Server" : server.serverName)
                            .font(.subheadline.weight(.medium))
                        Spacer()
                        billingBadge(text: "Suspended", color: .orange)
                    }
                    Text(server.deletionDueAt.map {
                        "Its paid plan lapsed. Subscribe again to restore it before \(billingFormatDate($0)), when it is deleted."
                    } ?? "Its paid plan lapsed. Subscribe again to restore it.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Button {
                        if let plan = overview.defaultPlan ?? overview.plans.first {
                            checkoutContext = CheckoutContext(
                                plan: plan, yearly: yearly,
                                preselectedServerUuid: server.serverUuid
                            )
                        }
                    } label: {
                        Label("Restore Server", systemImage: "arrow.counterclockwise")
                            .font(.subheadline.bold())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                    }
                    .background(Theme.accent)
                    .foregroundColor(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .disabled(overview.plans.isEmpty && overview.defaultPlan == nil)
                }
                .padding(14)
                .cardStyle()
            }
        }
    }

    private func databaseSubscriptionsSection(_ overview: BillingOverview) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader("Database plans")
            ForEach(overview.databaseSubscriptions) { entry in
                HStack(spacing: 12) {
                    Image(systemName: "cylinder.fill")
                        .foregroundColor(Theme.accentSecondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.databaseLabel.isEmpty ? "Database" : entry.databaseLabel)
                            .font(.subheadline.weight(.medium))
                        Text("\(entry.subscription.planName) · \(entry.subscription.status.capitalized)")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    if let price = entry.subscription.periodPricePence
                        ?? entry.subscription.planPricePence {
                        Text("\(formatPence(price))/\(entry.subscription.isYearly ? "year" : "month")")
                            .font(.caption.weight(.medium))
                    }
                }
                .padding(14)
                .cardStyle()
            }
            Text("Manage database plans from the Databases tab.")
                .font(.caption)
                .foregroundColor(.secondary)
        }
    }

    // MARK: Credit activity

    private var creditSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader("Credit activity")
            Picker("Credit activity", selection: $creditTab) {
                ForEach(CreditTab.allCases, id: \.self) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)

            switch creditTab {
            case .history:
                if let entries = credit?.history, !entries.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                            historyRow(entry)
                            if index < entries.count - 1 {
                                Divider().background(Color.white.opacity(0.06))
                                    .padding(.leading, 52)
                            }
                        }
                    }
                    .padding(.vertical, 6)
                    .cardStyle()
                } else {
                    emptyCreditRow("No credit activity yet.")
                }
            case .pending:
                if let entries = credit?.pending, !entries.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                            pendingRow(entry)
                            if index < entries.count - 1 {
                                Divider().background(Color.white.opacity(0.06))
                                    .padding(.leading, 52)
                            }
                        }
                    }
                    .padding(.vertical, 6)
                    .cardStyle()
                } else {
                    emptyCreditRow("Nothing on its way. Referral rewards will show here before they land.")
                }
            }
        }
    }

    private func historyRow(_ entry: CreditEntry) -> some View {
        HStack(spacing: 12) {
            Image(systemName: entry.amountPence >= 0 ? "arrow.down.circle.fill" : "arrow.up.circle.fill")
                .font(.title3)
                .foregroundColor(entry.amountPence >= 0 ? .green : .secondary)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.entryDescription ?? billingPrettify(entry.type))
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                Text([billingPrettify(entry.type),
                      entry.createdAt.map { billingRelativeDate($0) }]
                    .compactMap { $0 }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            Spacer()
            Text(entry.amountPence > 0
                 ? "+\(formatPence(entry.amountPence))"
                 : formatPence(entry.amountPence))
                .font(.subheadline.bold().monospacedDigit())
                .foregroundColor(entry.amountPence > 0 ? .green : .primary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func pendingRow(_ entry: PendingCreditEntry) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "clock.fill")
                .font(.title3)
                .foregroundColor(.orange)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(billingPrettify(entry.kind.isEmpty ? "Referral reward" : entry.kind))
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                Text(pendingDetailLine(entry))
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            Spacer()
            Text("+\(formatPence(entry.amountPence))")
                .font(.subheadline.bold().monospacedDigit())
                .foregroundColor(.green)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func pendingDetailLine(_ entry: PendingCreditEntry) -> String {
        var parts: [String] = []
        if !entry.status.isEmpty {
            parts.append(billingPrettify(entry.status))
        }
        if let expectedAt = entry.expectedAt {
            parts.append("expected \(billingRelativeDate(expectedAt))")
        } else if let createdAt = entry.createdAt {
            parts.append(billingRelativeDate(createdAt))
        }
        if let cancelReason = entry.cancelReason, !cancelReason.isEmpty {
            parts.append(cancelReason)
        }
        return parts.joined(separator: " · ")
    }

    private func emptyCreditRow(_ message: String) -> some View {
        Text(message)
            .font(.subheadline)
            .foregroundColor(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .cardStyle()
    }

    // MARK: Small helpers

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.caption.bold())
            .foregroundColor(.secondary)
            .textCase(.uppercase)
    }

    private func billingBadge(text: String, color: Color) -> some View {
        Text(text)
            .font(.caption2.bold())
            .foregroundColor(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(color.opacity(0.15))
            .clipShape(Capsule())
    }

    private var pendingActionBinding: Binding<Bool> {
        Binding(
            get: { pendingAction != nil },
            set: { if !$0 { pendingAction = nil } }
        )
    }

    // MARK: Actions

    @MainActor
    private func load() async {
        if overview == nil { isLoading = true }
        defer { isLoading = false }
        do {
            async let fetchedOverview = APIClient.shared.billingOverview()
            async let fetchedCredit = APIClient.shared.creditActivity()
            overview = try await fetchedOverview
            credit = try await fetchedCredit
            errorMessage = nil
        } catch {
            handle(error)
        }
    }

    @MainActor
    private func perform(_ action: PendingAction) async {
        let sub = action.subscription
        guard busyServerUuid == nil else { return }
        busyServerUuid = sub.serverUuid
        defer {
            busyServerUuid = nil
            pendingAction = nil
        }
        do {
            let updated: Subscription
            switch action {
            case .cancel:
                updated = try await APIClient.shared.cancelSubscription(serverUuid: sub.serverUuid)
                infoMessage = "Plan will end at the period end. You can undo this until then."
            case .resume:
                updated = try await APIClient.shared.resumeSubscription(serverUuid: sub.serverUuid)
                infoMessage = "Plan kept — it will renew as normal."
            case .cancelImmediately:
                updated = try await APIClient.shared.cancelSubscriptionImmediately(serverUuid: sub.serverUuid)
                infoMessage = "Plan ended now. Any refund is on its way to your card."
            case .switchInterval:
                updated = try await APIClient.shared.setSubscriptionInterval(
                    serverUuid: sub.serverUuid,
                    interval: sub.isYearly ? "month" : "year"
                )
                infoMessage = "Billing interval switch scheduled for the next renewal."
            case .keepPlan:
                updated = try await APIClient.shared.keepSubscriptionPlan(serverUuid: sub.serverUuid)
                infoMessage = "Scheduled plan change cancelled."
            case .changePlan(_, let option):
                updated = try await APIClient.shared.changeSubscriptionPlan(
                    serverUuid: sub.serverUuid, plan: option.key
                )
                if updated.upgradePending, let url = updated.upgradePaymentURL {
                    infoMessage = "The upgrade needs payment first — opening the invoice."
                    openURL(url)
                } else if option.isUpgrade {
                    infoMessage = "Upgraded to \(option.key.capitalized). The server is resizing."
                } else {
                    infoMessage = "Move to \(option.key.capitalized) scheduled for the next bill."
                }
            }
            // Mutation responses omit server_name; keep the one we have.
            if var current = overview,
               let index = current.subscriptions.firstIndex(where: { $0.serverUuid == sub.serverUuid }) {
                var merged = updated
                if merged.serverName.isEmpty { merged.serverName = sub.serverName }
                if merged.planChanges.isEmpty { merged.planChanges = sub.planChanges }
                current.subscriptions[index] = merged
                overview = current
            }
            errorMessage = nil
            await load()
        } catch {
            handle(error)
        }
    }

    private func handleCheckoutResult(_ result: CheckoutResult) {
        if result.needsPaymentInBrowser, let url = result.url {
            infoMessage = "Opening Stripe Checkout in Safari to finish paying."
            openURL(url)
        } else {
            infoMessage = "Order placed. The server will appear here once it's ready — pull to refresh."
        }
        Task { await load() }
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

// MARK: - Checkout sheet

/// Orders a plan: upgrade an existing free server, or create a new paid
/// one. Payment is by Stripe Checkout (Safari), the saved card, or
/// account credit. Card details are never entered in the app.
private struct CheckoutSheet: View {
    let plan: BillingPlan
    let yearly: Bool
    let preselectedServerUuid: String?
    let savedCard: SavedCard?
    let balancePence: Int
    let yearlyAvailable: Bool
    var onDone: (CheckoutResult) -> Void
    var onError: (String) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var mode: Mode = .upgrade
    @State private var servers: [Server] = []
    @State private var selectedServerUuid: String = ""
    @State private var isLoadingServers = true
    @State private var newServerName = ""
    @State private var runtime = "nodejs"
    @State private var payment: Payment = .card
    @State private var isOrdering = false
    @State private var localError: String?

    private enum Mode: String, CaseIterable {
        case upgrade = "Upgrade a server"
        case newServer = "New server"
    }

    private enum Payment: String, CaseIterable {
        case card = "Card (Stripe Checkout)"
        case savedCard = "Saved card"
        case credit = "Account credit"
    }

    private static let runtimes = ["nodejs", "python", "bun", "ruby", "lua"]

    private var pricePence: Int { plan.pricePence(yearly: yearly) }
    private var creditCovers: Bool { balancePence >= pricePence }
    private var yearlyByCardBlocked: Bool { yearly && !plan.yearlyByCard }

    private var canOrder: Bool {
        guard !isOrdering else { return false }
        switch mode {
        case .upgrade: return !selectedServerUuid.isEmpty
        case .newServer: return true
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        summaryCard
                        if let localError {
                            ErrorBanner(message: localError) { self.localError = nil }
                        }
                        if yearly && !yearlyAvailable {
                            ErrorBanner(message: "Yearly billing may not be switched on yet — the panel will say so if the order can't go through.")
                        }
                        if preselectedServerUuid == nil {
                            Picker("Order type", selection: $mode) {
                                ForEach(Mode.allCases, id: \.self) { mode in
                                    Text(mode.rawValue).tag(mode)
                                }
                            }
                            .pickerStyle(.segmented)
                        }
                        if mode == .upgrade {
                            upgradePicker
                        } else {
                            newServerFields
                        }
                        paymentPicker
                        orderButton
                        Text("Orders started with an API key are limited to 2 per day and the account owner is emailed. If your key doesn't have the billing purchase permission, order from the panel instead.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .padding(16)
                }
            }
            .navigationTitle("Order \(plan.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { dismiss() }
                        .disabled(isOrdering)
                }
            }
            .task { await loadServers() }
        }
    }

    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("\(plan.name) plan")
                    .font(.headline)
                Spacer()
                Text("\(formatPence(pricePence))/\(yearly ? "year" : "month")")
                    .font(.headline)
            }
            Text("\(plan.cpuPercent)% CPU · \(billingFormatMB(plan.memoryMB)) RAM · \(billingFormatMB(plan.diskMB)) Disk")
                .font(.caption)
                .foregroundColor(.secondary)
            Text("Balance \(formatPence(balancePence))")
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    @ViewBuilder
    private var upgradePicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Server to upgrade")
                .font(.caption.bold())
                .foregroundColor(.secondary)
                .textCase(.uppercase)
            if isLoadingServers {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Loading your servers…")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .cardStyle()
            } else if servers.isEmpty {
                Text("No free servers to upgrade. Switch to \"New server\" to order a fresh one.")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .cardStyle()
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(servers.enumerated()), id: \.element.id) { index, server in
                        Button {
                            selectedServerUuid = server.uuid
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: selectedServerUuid == server.uuid
                                      ? "checkmark.circle.fill" : "circle")
                                    .foregroundColor(selectedServerUuid == server.uuid
                                                     ? Theme.accent : .secondary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(server.name)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundColor(.primary)
                                    Text(server.eggName ?? server.node)
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                                Spacer()
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .contentShape(Rectangle())
                        }
                        if index < servers.count - 1 {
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

    private var newServerFields: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Server name (optional)")
                    .font(.caption.bold())
                    .foregroundColor(.secondary)
                    .textCase(.uppercase)
                TextField("Leave blank for a generated name", text: $newServerName)
                    .textFieldStyle(.plain)
                    .autocorrectionDisabled(true)
                    .padding(12)
                    .cardStyle()
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Runtime")
                    .font(.caption.bold())
                    .foregroundColor(.secondary)
                    .textCase(.uppercase)
                Picker("Runtime", selection: $runtime) {
                    ForEach(Self.runtimes, id: \.self) { runtime in
                        Text(runtime).tag(runtime)
                    }
                }
                .pickerStyle(.segmented)
            }
        }
    }

    private var paymentPicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Pay with")
                .font(.caption.bold())
                .foregroundColor(.secondary)
                .textCase(.uppercase)
            VStack(spacing: 0) {
                paymentRow(.card,
                           subtitle: yearlyByCardBlocked
                               ? "Yearly by card isn't available for this plan"
                               : "Opens Stripe Checkout in Safari",
                           enabled: !yearlyByCardBlocked)
                Divider().background(Color.white.opacity(0.06)).padding(.leading, 48)
                paymentRow(.savedCard,
                           subtitle: savedCard.map { $0.displayName } ?? "No card on file",
                           enabled: savedCard != nil && !yearlyByCardBlocked)
                Divider().background(Color.white.opacity(0.06)).padding(.leading, 48)
                paymentRow(.credit,
                           subtitle: creditCovers
                               ? "Balance \(formatPence(balancePence)) — renews from credit"
                               : "Balance \(formatPence(balancePence)) doesn't cover \(formatPence(pricePence))",
                           enabled: creditCovers)
            }
            .padding(.vertical, 4)
            .cardStyle()
        }
    }

    private func paymentRow(_ option: Payment, subtitle: String, enabled: Bool) -> some View {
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

    private var orderButton: some View {
        Button {
            Task { await order() }
        } label: {
            HStack {
                if isOrdering { ProgressView().tint(.white) }
                Label(isOrdering ? "Placing order…" : "Order — \(formatPence(pricePence))/\(yearly ? "year" : "month")",
                      systemImage: "cart.fill")
                    .bold()
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
        }
        .background(Theme.accent)
        .foregroundColor(.white)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .disabled(!canOrder)
        .opacity(canOrder ? 1 : 0.5)
    }

    @MainActor
    private func loadServers() async {
        defer { isLoadingServers = false }
        if let preselectedServerUuid {
            selectedServerUuid = preselectedServerUuid
        }
        do {
            let all = try await APIClient.shared.servers()
            servers = all.filter { !$0.isPaid || $0.uuid == preselectedServerUuid }
            if selectedServerUuid.isEmpty {
                selectedServerUuid = servers.first?.uuid ?? ""
            }
            if servers.isEmpty && preselectedServerUuid == nil {
                mode = .newServer
            }
        } catch {
            localError = error.localizedDescription
        }
        // Default to credit when it covers the price and card is blocked,
        // otherwise leave the card default.
        if yearlyByCardBlocked && creditCovers {
            payment = .credit
        }
    }

    @MainActor
    private func order() async {
        guard canOrder else { return }
        isOrdering = true
        defer { isOrdering = false }
        let trimmedName = newServerName.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let result = try await APIClient.shared.checkout(
                serverUuid: mode == .upgrade ? selectedServerUuid : nil,
                name: mode == .newServer && !trimmedName.isEmpty ? trimmedName : nil,
                runtime: mode == .newServer ? runtime : nil,
                plan: plan.key,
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

// MARK: - Shared billing view helpers

private struct BillingSuccessBanner: View {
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

private func billingFormatDate(_ date: Date) -> String {
    date.formatted(date: .abbreviated, time: .omitted)
}

private func billingRelativeDate(_ date: Date) -> String {
    let formatter = RelativeDateTimeFormatter()
    formatter.unitsStyle = .full
    return formatter.localizedString(for: date, relativeTo: Date())
}

/// "referral_reward" -> "Referral reward"
private func billingPrettify(_ raw: String) -> String {
    let spaced = raw.replacingOccurrences(of: "_", with: " ")
        .replacingOccurrences(of: "-", with: " ")
    guard let first = spaced.first else { return spaced }
    return first.uppercased() + spaced.dropFirst()
}

/// MiB -> "512MB" / "1.25GB" / "2.5GB" as in the panel.
private func billingFormatMB(_ mb: Int) -> String {
    if mb < 1024 { return "\(mb)MB" }
    let gb = Double(mb) / 1024.0
    if gb == gb.rounded() { return "\(Int(gb))GB" }
    return String(format: "%.2gGB", gb)
}
