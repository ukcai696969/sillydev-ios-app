import Foundation

// MARK: - Billing API
//
// Endpoints (spec: https://sillydev.co.uk/docs/panel/openapi.json):
// - GET  /billing                                          (billing.read)
// - GET  /billing/credit?view=history|pending&page=        (billing.read)
// - POST /billing/checkout                                 (billing.purchase)
// - POST /billing/subscriptions/{serverUuid}/cancel|resume|interval|plan|
//        plan/keep|cancel-immediately                      (billing.purchase)
// - POST /billing/databases/checkout                       (billing.purchase)
// - POST /billing/databases/{database}/interval|plan|plan/keep
// - DELETE /billing/orders/{orderUuid}
//
// All money is pence. Checkout never touches card details here: it
// returns a Stripe Checkout URL (or the panel billing page when a saved
// card / account credit covered the order) for the view to open.
// There is no "top up credit" endpoint in the spec — credit only arrives
// via referral rewards / adjustments, so no top-up call exists here.
//
// Every DTO decodes through DecodingHelpers' flex* helpers: nulls,
// missing fields and string-numbers degrade to defaults instead of
// failing the screen (the v1 sign-in lesson).

extension APIClient {

    /// `GET /billing` merged with the balances from `GET /billing/credit`
    /// (the overview endpoint itself carries no balance).
    func billingOverview() async throws -> BillingOverview {
        async let overviewItem: FractalItem<BillingOverviewDTO> = get("billing")
        async let credit: CreditResponseDTO = get(
            "billing/credit",
            query: [URLQueryItem(name: "view", value: "history"),
                    URLQueryItem(name: "page", value: "1")]
        )
        let overview = try await overviewItem.attributes.model
        let creditDTO = try await credit
        var merged = overview
        merged.balancePence = creditDTO.balancePence
        merged.pendingPence = creditDTO.pendingPence
        return merged
    }

    /// `GET /billing/credit` for both views: balance history and pending
    /// referral rewards (25 entries a page, newest first).
    func creditActivity(page: Int = 1) async throws -> CreditActivity {
        async let history: CreditResponseDTO = get(
            "billing/credit",
            query: [URLQueryItem(name: "view", value: "history"),
                    URLQueryItem(name: "page", value: String(max(page, 1)))]
        )
        async let pending: CreditResponseDTO = get(
            "billing/credit",
            query: [URLQueryItem(name: "view", value: "pending"),
                    URLQueryItem(name: "page", value: String(max(page, 1)))]
        )
        let historyDTO = try await history
        let pendingDTO = try await pending
        return CreditActivity(
            balancePence: historyDTO.balancePence,
            pendingPence: historyDTO.pendingPence,
            history: historyDTO.entries.map { $0.historyModel },
            pending: pendingDTO.entries.map { $0.pendingModel }
        )
    }

    // MARK: Checkout (paid servers)

    /// `POST /billing/checkout` — order a paid server or upgrade a free
    /// one. Send `serverUuid` to upgrade, or `runtime` (nodejs, python,
    /// bun, ruby, lua) for a new server. Returns the URL to open: a
    /// Stripe Checkout page, unless `useSavedCard` / `payWithCredit`
    /// already covered it. Needs the `billing.purchase` scope; keys are
    /// limited to 2 orders per rolling 24 hours.
    func checkout(serverUuid: String? = nil,
                  name: String? = nil,
                  runtime: String? = nil,
                  version: String? = nil,
                  plan: String? = nil,
                  interval: String = "month",
                  useSavedCard: Bool = false,
                  payWithCredit: Bool = false,
                  promotionCode: String? = nil) async throws -> CheckoutResult {
        let body = CheckoutRequest(
            serverUuid: serverUuid, name: name, runtime: runtime,
            version: version, plan: plan, interval: interval,
            useSavedCard: useSavedCard, payWithCredit: payWithCredit,
            promotionCode: promotionCode
        )
        let item: FractalItem<CheckoutDTO> = try await postJSON("billing/checkout", body: body)
        return item.attributes.model
    }

    // MARK: Server subscriptions

    /// `POST /billing/subscriptions/{serverUuid}/cancel` — the plan ends
    /// at the period end; reversible with `resumeSubscription`.
    func cancelSubscription(serverUuid: String) async throws -> Subscription {
        try await subscriptionMutation(serverUuid: serverUuid, action: "cancel")
    }

    /// `POST /billing/subscriptions/{serverUuid}/resume` — undo a cancel.
    func resumeSubscription(serverUuid: String) async throws -> Subscription {
        try await subscriptionMutation(serverUuid: serverUuid, action: "resume")
    }

    /// `POST /billing/subscriptions/{serverUuid}/cancel-immediately` —
    /// end the plan now with a pro-rata refund (check
    /// `Subscription.immediateDowngrade` first).
    func cancelSubscriptionImmediately(serverUuid: String) async throws -> Subscription {
        try await subscriptionMutation(serverUuid: serverUuid, action: "cancel-immediately")
    }

    /// `POST /billing/subscriptions/{serverUuid}/plan/keep` — undo a
    /// scheduled move to a smaller plan.
    func keepSubscriptionPlan(serverUuid: String) async throws -> Subscription {
        try await subscriptionMutation(serverUuid: serverUuid, action: "plan/keep")
    }

    /// `POST /billing/subscriptions/{serverUuid}/interval`
    /// body `{"interval": "month"|"year"}`. Takes effect at the next
    /// renewal; asking for the current interval undoes a waiting switch.
    func setSubscriptionInterval(serverUuid: String, interval: String) async throws -> Subscription {
        let item: FractalItem<SubscriptionDTO> = try await postJSON(
            "billing/subscriptions/\(escapeSegment(serverUuid))/interval",
            body: IntervalRequest(interval: interval)
        )
        return item.attributes.model(serverUuid: serverUuid)
    }

    /// `POST /billing/subscriptions/{serverUuid}/plan`
    /// body `{"plan": <key>, "when": "next_bill"|"now", "refund_to": ...}`.
    /// Moving up charges the difference now (and may answer with
    /// `upgradePending` + an invoice URL to open); moving down waits for
    /// the next bill unless `when` is "now".
    func changeSubscriptionPlan(serverUuid: String, plan: String,
                                when: String? = nil,
                                refundTo: String? = nil) async throws -> Subscription {
        let item: FractalItem<SubscriptionDTO> = try await postJSON(
            "billing/subscriptions/\(escapeSegment(serverUuid))/plan",
            body: ChangePlanRequest(plan: plan, when: when, refundTo: refundTo)
        )
        return item.attributes.model(serverUuid: serverUuid)
    }

    /// `DELETE /billing/orders/{orderUuid}` — cancel an unfulfilled order.
    func cancelOrder(orderUuid: String) async throws {
        try await send(method: "DELETE",
                       path: "billing/orders/\(escapeSegment(orderUuid))")
    }

    private func subscriptionMutation(serverUuid: String, action: String) async throws -> Subscription {
        // These POSTs take no body; perform() with no body sends none.
        let data = try await perform(
            method: "POST",
            path: "billing/subscriptions/\(escapeSegment(serverUuid))/\(action)"
        )
        let item: FractalItem<SubscriptionDTO> = try decode(data)
        return item.attributes.model(serverUuid: serverUuid)
    }

    // MARK: Database billing

    /// `POST /billing/databases/checkout` — order a paid database
    /// (`label` + `versionId`) or put a free one on a paid plan
    /// (`databaseId`). Returns the URL to open, like `checkout`.
    func databaseCheckout(plan: String,
                          databaseId: Int? = nil,
                          label: String? = nil,
                          versionId: Int? = nil,
                          interval: String = "month",
                          useSavedCard: Bool = false,
                          payWithCredit: Bool = false) async throws -> CheckoutResult {
        let body = DatabaseCheckoutRequest(
            plan: plan, databaseId: databaseId, label: label,
            versionId: versionId, interval: interval,
            useSavedCard: useSavedCard, payWithCredit: payWithCredit
        )
        let item: FractalItem<CheckoutDTO> = try await postJSON(
            "billing/databases/checkout", body: body
        )
        return item.attributes.model
    }

    /// `POST /billing/databases/{database}/interval` — monthly/yearly
    /// from the next renewal. Returns the database's new plan state.
    func setDatabaseBillingInterval(databaseId: Int, interval: String) async throws -> DatabaseSubscriptionInfo? {
        let item: FractalItem<DatabasePlanChangeDTO> = try await postJSON(
            "billing/databases/\(databaseId)/interval",
            body: IntervalRequest(interval: interval)
        )
        return item.attributes.subscription?.model
    }

    /// `POST /billing/databases/{database}/plan` — move to another paid
    /// plan, or back to free with plan "free" (waits for the next bill).
    func changeDatabasePlan(databaseId: Int, plan: String) async throws -> DatabaseSubscriptionInfo? {
        let item: FractalItem<DatabasePlanChangeDTO> = try await postJSON(
            "billing/databases/\(databaseId)/plan",
            body: ChangeDatabasePlanRequest(plan: plan)
        )
        return item.attributes.subscription?.model
    }

    /// `POST /billing/databases/{database}/plan/keep` — undo a scheduled
    /// move to a smaller plan / free.
    func keepDatabasePlan(databaseId: Int) async throws -> DatabaseSubscriptionInfo? {
        let data = try await perform(
            method: "POST",
            path: "billing/databases/\(databaseId)/plan/keep"
        )
        let item: FractalItem<DatabasePlanChangeDTO> = try decode(data)
        return item.attributes.subscription?.model
    }

    // MARK: Shared plumbing for the billing/database extensions

    /// POSTs a JSON body and decodes the JSON response. (`send` in
    /// APIClient.swift ignores the response body; these endpoints return
    /// the new state, so they need this.)
    func postJSON<Response: Decodable, Body: Encodable>(_ path: String, body: Body) async throws -> Response {
        let data: Data
        do {
            data = try JSONEncoder().encode(body)
        } catch {
            throw APIError.decoding
        }
        let responseData = try await perform(
            method: "POST", path: path, body: data,
            contentType: "application/json"
        )
        return try decode(responseData)
    }
}

// MARK: - Tolerant date decoding

extension KeyedDecodingContainer {
    /// Decodes an ISO-8601 date, tolerating null/missing/garbage values
    /// (the shared decoder throws on an unrecognised format; here that
    /// just means "no date" instead of failing the whole response).
    func flexDate(_ key: Key) -> Date? {
        ((try? decodeIfPresent(Date.self, forKey: key)) ?? nil)
    }
}

// MARK: - Request bodies

private struct CheckoutRequest: Encodable {
    var serverUuid: String?
    var name: String?
    var runtime: String?
    var version: String?
    var plan: String?
    var interval: String
    var useSavedCard: Bool
    var payWithCredit: Bool
    var promotionCode: String?

    enum CodingKeys: String, CodingKey {
        case name, runtime, version, plan, interval
        case serverUuid = "server_uuid"
        case useSavedCard = "use_saved_card"
        case payWithCredit = "pay_with_credit"
        case promotionCode = "promotion_code"
    }
}

private struct DatabaseCheckoutRequest: Encodable {
    var plan: String
    var databaseId: Int?
    var label: String?
    var versionId: Int?
    var interval: String
    var useSavedCard: Bool
    var payWithCredit: Bool

    enum CodingKeys: String, CodingKey {
        case plan, label, interval
        case databaseId = "database_id"
        case versionId = "version_id"
        case useSavedCard = "use_saved_card"
        case payWithCredit = "pay_with_credit"
    }
}

private struct IntervalRequest: Encodable {
    var interval: String
}

private struct ChangePlanRequest: Encodable {
    var plan: String
    var when: String?
    var refundTo: String?

    enum CodingKeys: String, CodingKey {
        case plan, when
        case refundTo = "refund_to"
    }
}

private struct ChangeDatabasePlanRequest: Encodable {
    var plan: String
}

// MARK: - Wire DTOs (tolerant; shared with APIClient+Databases.swift)

struct BillingPlanDTO: Decodable {
    var model: BillingPlan

    private enum CodingKeys: String, CodingKey {
        case key, name, currency, limits
        case pricePence = "price_pence"
        case yearlyPricePence = "yearly_price_pence"
        case yearlyByCard = "yearly_by_card"
    }

    private enum LimitKeys: String, CodingKey {
        case memory, disk, cpu
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        var memory = 0
        var disk = 0
        var cpu = 0
        if let limits = try? c.nestedContainer(keyedBy: LimitKeys.self, forKey: .limits) {
            memory = limits.flexInt(.memory)
            disk = limits.flexInt(.disk)
            cpu = limits.flexInt(.cpu)
        }
        model = BillingPlan(
            key: c.flexString(.key),
            name: c.flexString(.name),
            pricePence: c.flexInt(.pricePence),
            currency: c.flexString(.currency, default: "gbp"),
            yearlyPricePence: c.flexIntOpt(.yearlyPricePence),
            yearlyByCard: c.flexBool(.yearlyByCard),
            memoryMB: memory, diskMB: disk, cpuPercent: cpu
        )
    }
}

struct PaymentIssueDTO: Decodable {
    var model: BillingPaymentIssue

    private enum CodingKeys: String, CodingKey {
        case type, url
        case graceEndsAt = "grace_ends_at"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        model = BillingPaymentIssue(
            type: c.flexString(.type),
            urlString: c.flexStringOpt(.url),
            graceEndsAt: c.flexDate(.graceEndsAt)
        )
    }
}

struct SubscriptionDTO: Decodable {
    private var serverUuid: String
    private var serverName: String
    private var status: String
    private var plan: BillingPlan?
    private var scheduledPlanKey: String?
    private var scheduledPlanName: String?
    private var interval: String
    private var scheduledInterval: String?
    private var periodPricePence: Int?
    private var intervalSwitchAvailable: Bool
    private var intervalSwitchReason: String?
    private var cancelAtPeriodEnd: Bool
    private var currentPeriodEnd: Date?
    private var paymentIssue: BillingPaymentIssue?
    private var planChanges: [PlanChangeOption]
    private var immediateDowngrade: ImmediateDowngrade?
    private var inFreeMonth: Bool
    private var upgradePending: Bool
    private var upgradePaymentURLString: String?

    private enum CodingKeys: String, CodingKey {
        case status, plan, interval
        case serverUuid = "server_uuid"
        case serverName = "server_name"
        case scheduledPlan = "scheduled_plan"
        case scheduledInterval = "scheduled_interval"
        case periodPricePence = "period_price_pence"
        case intervalSwitch = "interval_switch"
        case cancelAtPeriodEnd = "cancel_at_period_end"
        case currentPeriodEnd = "current_period_end"
        case paymentIssue = "payment_issue"
        case planChanges = "plan_changes"
        case immediateDowngrade = "immediate_downgrade"
        case inFreeMonth = "in_free_month"
        case upgradePending = "upgrade_pending"
        case upgradePaymentURL = "upgrade_payment_url"
    }

    private enum ScheduledPlanKeys: String, CodingKey {
        case key, name
    }

    private enum IntervalSwitchKeys: String, CodingKey {
        case available, reason
    }

    private struct PlanChangeDTO: Decodable {
        var model: PlanChangeOption
        private enum CodingKeys: String, CodingKey {
            case key, direction
            case chargeNowPence = "charge_now_pence"
        }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            model = PlanChangeOption(
                key: c.flexString(.key),
                direction: c.flexString(.direction),
                chargeNowPence: c.flexInt(.chargeNowPence)
            )
        }
    }

    private struct ImmediateDowngradeDTO: Decodable {
        var model: ImmediateDowngrade
        private enum CodingKeys: String, CodingKey {
            case available, reason
            case refundPence = "refund_pence"
            case feePence = "fee_pence"
            case grossPence = "gross_pence"
            case availableAt = "available_at"
        }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            model = ImmediateDowngrade(
                available: c.flexBool(.available),
                reason: c.flexStringOpt(.reason),
                refundPence: c.flexInt(.refundPence),
                feePence: c.flexInt(.feePence),
                grossPence: c.flexInt(.grossPence),
                availableAt: c.flexDate(.availableAt)
            )
        }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        serverUuid = c.flexString(.serverUuid)
        serverName = c.flexString(.serverName)
        status = c.flexString(.status)
        plan = ((try? c.decodeIfPresent(BillingPlanDTO.self, forKey: .plan)) ?? nil)?.model
        if let scheduled = try? c.nestedContainer(keyedBy: ScheduledPlanKeys.self, forKey: .scheduledPlan) {
            scheduledPlanKey = scheduled.flexStringOpt(.key)
            scheduledPlanName = scheduled.flexStringOpt(.name)
        } else {
            scheduledPlanKey = nil
            scheduledPlanName = nil
        }
        interval = c.flexString(.interval, default: "month")
        scheduledInterval = c.flexStringOpt(.scheduledInterval)
        periodPricePence = c.flexIntOpt(.periodPricePence)
        if let intervalSwitch = try? c.nestedContainer(keyedBy: IntervalSwitchKeys.self, forKey: .intervalSwitch) {
            intervalSwitchAvailable = intervalSwitch.flexBool(.available)
            intervalSwitchReason = intervalSwitch.flexStringOpt(.reason)
        } else {
            intervalSwitchAvailable = false
            intervalSwitchReason = nil
        }
        cancelAtPeriodEnd = c.flexBool(.cancelAtPeriodEnd)
        currentPeriodEnd = c.flexDate(.currentPeriodEnd)
        paymentIssue = ((try? c.decodeIfPresent(PaymentIssueDTO.self, forKey: .paymentIssue)) ?? nil)?.model
        planChanges = (((try? c.decodeIfPresent([PlanChangeDTO].self, forKey: .planChanges)) ?? nil) ?? [])
            .map { $0.model }
        immediateDowngrade = ((try? c.decodeIfPresent(ImmediateDowngradeDTO.self, forKey: .immediateDowngrade)) ?? nil)?.model
        inFreeMonth = c.flexBool(.inFreeMonth)
        upgradePending = c.flexBool(.upgradePending)
        upgradePaymentURLString = c.flexStringOpt(.upgradePaymentURL)
    }

    /// Mutation responses omit server_uuid/server_name; the caller passes
    /// the uuid it acted on so the model keeps its identity.
    func model(serverUuid fallbackUuid: String = "") -> Subscription {
        Subscription(
            serverUuid: serverUuid.isEmpty ? fallbackUuid : serverUuid,
            serverName: serverName,
            status: status,
            plan: plan,
            scheduledPlanKey: scheduledPlanKey,
            scheduledPlanName: scheduledPlanName,
            interval: interval,
            scheduledInterval: scheduledInterval,
            periodPricePence: periodPricePence,
            intervalSwitchAvailable: intervalSwitchAvailable,
            intervalSwitchReason: intervalSwitchReason,
            cancelAtPeriodEnd: cancelAtPeriodEnd,
            currentPeriodEnd: currentPeriodEnd,
            paymentIssue: paymentIssue,
            planChanges: planChanges,
            immediateDowngrade: immediateDowngrade,
            inFreeMonth: inFreeMonth,
            upgradePending: upgradePending,
            upgradePaymentURLString: upgradePaymentURLString
        )
    }
}

struct DatabasePlanDTO: Decodable {
    var model: DatabasePlan

    private enum CodingKeys: String, CodingKey {
        case key, name, size
        case pricePence = "price_pence"
        case quotaMB = "quota_mb"
        case quotaBytes = "quota_bytes"
        case yearlyPricePence = "yearly_price_pence"
        case yearlyByCard = "yearly_by_card"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        model = DatabasePlan(
            key: c.flexString(.key),
            name: c.flexString(.name),
            pricePence: c.flexInt(.pricePence),
            quotaMB: c.flexInt(.quotaMB),
            quotaBytes: Int64(c.flexInt(.quotaBytes)),
            size: c.flexString(.size),
            yearlyPricePence: c.flexIntOpt(.yearlyPricePence),
            yearlyByCard: c.flexBool(.yearlyByCard)
        )
    }
}

struct DatabaseSubscriptionDTO: Decodable {
    var model: DatabaseSubscriptionInfo

    private enum CodingKeys: String, CodingKey {
        case status, plan, interval
        case scheduledInterval = "scheduled_interval"
        case periodPricePence = "period_price_pence"
        case intervalSwitch = "interval_switch"
        case scheduledPlan = "scheduled_plan"
        case currentPeriodEnd = "current_period_end"
        case paymentIssue = "payment_issue"
    }

    private enum PlanKeys: String, CodingKey {
        case key, name, size
        case pricePence = "price_pence"
        case periodPricePence = "period_price_pence"
    }

    private enum IntervalSwitchKeys: String, CodingKey {
        case available, reason
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        var planKey = ""
        var planName = ""
        var planPrice: Int? = nil
        var planSize: String? = nil
        var planPeriodPrice: Int? = nil
        if let plan = try? c.nestedContainer(keyedBy: PlanKeys.self, forKey: .plan) {
            planKey = plan.flexString(.key)
            planName = plan.flexString(.name)
            planPrice = plan.flexIntOpt(.pricePence)
            planSize = plan.flexStringOpt(.size)
            planPeriodPrice = plan.flexIntOpt(.periodPricePence)
        }
        var switchAvailable = false
        var switchReason: String? = nil
        if let intervalSwitch = try? c.nestedContainer(keyedBy: IntervalSwitchKeys.self, forKey: .intervalSwitch) {
            switchAvailable = intervalSwitch.flexBool(.available)
            switchReason = intervalSwitch.flexStringOpt(.reason)
        }
        model = DatabaseSubscriptionInfo(
            status: c.flexString(.status),
            planKey: planKey,
            planName: planName,
            planPricePence: planPrice,
            planSize: planSize,
            interval: c.flexString(.interval, default: "month"),
            scheduledInterval: c.flexStringOpt(.scheduledInterval),
            periodPricePence: c.flexIntOpt(.periodPricePence) ?? planPeriodPrice,
            intervalSwitchAvailable: switchAvailable,
            intervalSwitchReason: switchReason,
            scheduledPlan: c.flexStringOpt(.scheduledPlan),
            currentPeriodEnd: c.flexDate(.currentPeriodEnd),
            paymentIssue: ((try? c.decodeIfPresent(PaymentIssueDTO.self, forKey: .paymentIssue)) ?? nil)?.model
        )
    }
}

/// `attributes` of a `user_database_plan` item (database plan/interval
/// changes): `{database_id, subscription, order}`.
struct DatabasePlanChangeDTO: Decodable {
    var databaseId: Int
    var subscription: DatabaseSubscriptionDTO?

    private enum CodingKeys: String, CodingKey {
        case subscription
        case databaseId = "database_id"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        databaseId = c.flexInt(.databaseId)
        subscription = (try? c.decodeIfPresent(DatabaseSubscriptionDTO.self, forKey: .subscription)) ?? nil
    }
}

private struct CheckoutDTO: Decodable {
    var model: CheckoutResult

    private enum CodingKeys: String, CodingKey {
        case url
        case orderUuid = "order_uuid"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        model = CheckoutResult(
            urlString: c.flexString(.url),
            orderUuid: c.flexString(.orderUuid)
        )
    }
}

/// `GET /billing/credit` — flat object, not Fractal. `data` entries are
/// plain objects whose fields differ between the history/pending views,
/// so one tolerant entry DTO covers both.
private struct CreditResponseDTO: Decodable {
    var balancePence: Int
    var pendingPence: Int
    var entries: [CreditEntryDTO]

    private enum CodingKeys: String, CodingKey {
        case data
        case balancePence = "balance_pence"
        case pendingPence = "pending_pence"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        balancePence = c.flexInt(.balancePence)
        pendingPence = c.flexInt(.pendingPence)
        entries = ((try? c.decodeIfPresent([CreditEntryDTO].self, forKey: .data)) ?? nil) ?? []
    }
}

private struct CreditEntryDTO: Decodable {
    var uuid: String
    var type: String
    var kind: String
    var status: String
    var amountPence: Int
    var paidPence: Int
    var entryDescription: String?
    var cancelReason: String?
    var expectedAt: Date?
    var clearedAt: Date?
    var cancelledAt: Date?
    var createdAt: Date?

    private enum CodingKeys: String, CodingKey {
        case uuid, type, kind, status, description
        case amountPence = "amount_pence"
        case paidPence = "paid_pence"
        case cancelReason = "cancel_reason"
        case expectedAt = "expected_at"
        case clearedAt = "cleared_at"
        case cancelledAt = "cancelled_at"
        case createdAt = "created_at"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uuid = c.flexString(.uuid)
        type = c.flexString(.type)
        kind = c.flexString(.kind)
        status = c.flexString(.status)
        amountPence = c.flexInt(.amountPence)
        paidPence = c.flexInt(.paidPence)
        entryDescription = c.flexStringOpt(.description)
        cancelReason = c.flexStringOpt(.cancelReason)
        expectedAt = c.flexDate(.expectedAt)
        clearedAt = c.flexDate(.clearedAt)
        cancelledAt = c.flexDate(.cancelledAt)
        createdAt = c.flexDate(.createdAt)
    }

    var historyModel: CreditEntry {
        CreditEntry(uuid: uuid, type: type, amountPence: amountPence,
                    entryDescription: entryDescription, createdAt: createdAt)
    }

    var pendingModel: PendingCreditEntry {
        PendingCreditEntry(uuid: uuid, kind: kind, status: status,
                           amountPence: amountPence, paidPence: paidPence,
                           cancelReason: cancelReason, expectedAt: expectedAt,
                           clearedAt: clearedAt, cancelledAt: cancelledAt,
                           createdAt: createdAt)
    }
}

/// `attributes` of `GET /billing`. Balance fields are filled in by
/// `billingOverview()` from the credit endpoint.
private struct BillingOverviewDTO: Decodable {
    var model: BillingOverview

    private enum CodingKeys: String, CodingKey {
        case plan, plans, yearly, subscriptions, restorable
        case isCustomer = "is_customer"
        case sandbox, restricted
        case databasePlans = "database_plans"
        case databaseSubscriptions = "database_subscriptions"
        case savedCard = "saved_card"
        case freeMonthOffer = "free_month_offer"
    }

    private enum YearlyKeys: String, CodingKey {
        case enabled
        case discountPercent = "discount_percent"
    }

    private struct SavedCardDTO: Decodable {
        var model: SavedCard
        private enum CodingKeys: String, CodingKey {
            case brand, last4
            case expMonth = "exp_month"
            case expYear = "exp_year"
        }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            model = SavedCard(
                brand: c.flexString(.brand),
                last4: c.flexString(.last4),
                expMonth: c.flexInt(.expMonth),
                expYear: c.flexInt(.expYear)
            )
        }
    }

    private struct RestorableDTO: Decodable {
        var model: RestorableServer
        private enum CodingKeys: String, CodingKey {
            case serverUuid = "server_uuid"
            case serverName = "server_name"
            case deletionDueAt = "deletion_due_at"
        }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            model = RestorableServer(
                serverUuid: c.flexString(.serverUuid),
                serverName: c.flexString(.serverName),
                deletionDueAt: c.flexDate(.deletionDueAt)
            )
        }
    }

    private struct DatabaseSubscriptionSummaryDTO: Decodable {
        var model: DatabaseBillingSubscription
        private enum CodingKeys: String, CodingKey {
            case databaseId = "database_id"
            case databaseLabel = "database_label"
        }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            // The summary merges database_id/label with the subscription
            // fields at the same level, so decode the whole object again
            // as a subscription.
            let subscription = try DatabaseSubscriptionDTO(from: decoder)
            model = DatabaseBillingSubscription(
                databaseId: c.flexInt(.databaseId),
                databaseLabel: c.flexString(.databaseLabel),
                subscription: subscription.model
            )
        }
    }

    private enum FreeMonthKeys: String, CodingKey {
        case plan
        case expiresAt = "expires_at"
    }

    private enum FreeMonthPlanKeys: String, CodingKey {
        case name
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        var yearlyEnabled = false
        var yearlyDiscount = 10.0
        if let yearly = try? c.nestedContainer(keyedBy: YearlyKeys.self, forKey: .yearly) {
            yearlyEnabled = yearly.flexBool(.enabled)
            yearlyDiscount = yearly.flexDouble(.discountPercent, default: 10)
        }
        var freeMonthExpiry: Date? = nil
        var freeMonthPlanName: String? = nil
        if let offer = try? c.nestedContainer(keyedBy: FreeMonthKeys.self, forKey: .freeMonthOffer) {
            freeMonthExpiry = offer.flexDate(.expiresAt)
            if let plan = try? offer.nestedContainer(keyedBy: FreeMonthPlanKeys.self, forKey: .plan) {
                freeMonthPlanName = plan.flexStringOpt(.name)
            }
        }
        model = BillingOverview(
            isCustomer: c.flexBool(.isCustomer),
            sandbox: c.flexBool(.sandbox),
            restricted: c.flexBool(.restricted),
            plans: (((try? c.decodeIfPresent([BillingPlanDTO].self, forKey: .plans)) ?? nil) ?? [])
                .map { $0.model },
            defaultPlan: ((try? c.decodeIfPresent(BillingPlanDTO.self, forKey: .plan)) ?? nil)?.model,
            yearlyEnabled: yearlyEnabled,
            yearlyDiscountPercent: yearlyDiscount,
            subscriptions: (((try? c.decodeIfPresent([SubscriptionDTO].self, forKey: .subscriptions)) ?? nil) ?? [])
                .map { $0.model() },
            restorable: (((try? c.decodeIfPresent([RestorableDTO].self, forKey: .restorable)) ?? nil) ?? [])
                .map { $0.model },
            savedCard: ((try? c.decodeIfPresent(SavedCardDTO.self, forKey: .savedCard)) ?? nil)?.model,
            databasePlans: (((try? c.decodeIfPresent([DatabasePlanDTO].self, forKey: .databasePlans)) ?? nil) ?? [])
                .map { $0.model },
            databaseSubscriptions: (((try? c.decodeIfPresent([DatabaseSubscriptionSummaryDTO].self, forKey: .databaseSubscriptions)) ?? nil) ?? [])
                .map { $0.model },
            freeMonthOfferExpiresAt: freeMonthExpiry,
            freeMonthOfferPlanName: freeMonthPlanName
        )
    }
}
