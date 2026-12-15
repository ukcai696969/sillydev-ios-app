import Foundation

// MARK: - Billing models
//
// Mapped from the Silly Development client API
// (https://sillydev.co.uk/docs/panel/openapi.json), Billing tag.
//
// MONEY UNITS: the spec is consistently in PENCE (minor units) —
// `price_pence`, `yearly_price_pence`, `balance_pence`, `pending_pence`,
// `amount_pence`, `charge_now_pence`, `refund_pence` are all integers.
// Nothing in billing is pounds-as-double, so no conversion is needed;
// every money field below is a pence `Int`, formatted with formatPence().
//
// Shapes (verified against the spec):
// - `GET /billing` is a Fractal item `{object: "billing", attributes: {...}}`
//   with plans/subscriptions/restorable/saved_card — but NO balance.
// - `GET /billing/credit` deviates: a flat object
//   `{balance_pence, pending_pence, view, data: [...], meta: {pagination}}`
//   where `data` entries are plain objects (not Fractal items).
//   `view=history` entries: uuid/type/amount_pence/description/created_at.
//   `view=pending` entries: uuid/kind/status/amount_pence/paid_pence/
//   cancel_reason/expected_at/cleared_at/cancelled_at/created_at.
// - `POST /billing/checkout` (and `/billing/databases/checkout`) is a
//   Fractal item `{object: "billing_checkout", attributes: {url, order_uuid}}`
//   where url is a Stripe Checkout page (or the panel billing page when a
//   saved card / account credit already covered it).
// - Subscription mutations return `{object: "server_subscription",
//   attributes: <BillingSubscriptionState>}` — note the state has no
//   server_uuid/server_name; those only appear in `GET /billing`'s
//   `subscriptions` array.

// MARK: Plan

/// A paid server plan from `plans` in `GET /billing`.
struct BillingPlan: Identifiable, Hashable {
    /// Plan key sent back when ordering, e.g. "standard", "plus", "ultra".
    var key: String
    var name: String
    /// Monthly price in pence.
    var pricePence: Int
    var currency: String
    /// A year's price in pence (10% less than twelve months).
    /// Nil while yearly billing is off.
    var yearlyPricePence: Int?
    /// Whether the plan can be paid yearly by card. Yearly from account
    /// credit works whenever `yearlyPricePence` is set.
    var yearlyByCard: Bool
    /// Limits: memory/disk in MiB, cpu in % of one core.
    var memoryMB: Int
    var diskMB: Int
    var cpuPercent: Int

    var id: String { key }

    /// Price for the chosen interval in pence. Yearly falls back to
    /// monthly × 12 × 0.9 when the API gives no yearly price.
    func pricePence(yearly: Bool) -> Int {
        guard yearly else { return pricePence }
        if let yearlyPricePence { return yearlyPricePence }
        return Int((Double(pricePence) * 12.0 * 0.9).rounded())
    }

    init(key: String, name: String, pricePence: Int, currency: String = "gbp",
         yearlyPricePence: Int? = nil, yearlyByCard: Bool = false,
         memoryMB: Int = 0, diskMB: Int = 0, cpuPercent: Int = 0) {
        self.key = key
        self.name = name
        self.pricePence = pricePence
        self.currency = currency
        self.yearlyPricePence = yearlyPricePence
        self.yearlyByCard = yearlyByCard
        self.memoryMB = memoryMB
        self.diskMB = diskMB
        self.cpuPercent = cpuPercent
    }
}

// MARK: Saved card / payment issue

struct SavedCard: Hashable {
    var brand: String
    var last4: String
    var expMonth: Int
    var expYear: Int

    var displayName: String {
        let prettyBrand = brand.isEmpty ? "Card" : brand.capitalized
        return "\(prettyBrand) •••• \(last4)"
    }

    init(brand: String = "", last4: String = "", expMonth: Int = 0, expYear: Int = 0) {
        self.brand = brand
        self.last4 = last4
        self.expMonth = expMonth
        self.expYear = expYear
    }
}

/// Set when a subscription's latest payment is outstanding and the
/// customer can act on it (`payment_issue`).
struct BillingPaymentIssue: Hashable {
    /// "requires_action" (bank wants 3D Secure) or "failed" (declined).
    var type: String
    /// Stripe page where a person can complete the payment.
    var urlString: String?
    /// When the server/database is suspended if still unpaid.
    var graceEndsAt: Date?

    var url: URL? { urlString.flatMap { URL(string: $0) } }

    init(type: String = "", urlString: String? = nil, graceEndsAt: Date? = nil) {
        self.type = type
        self.urlString = urlString
        self.graceEndsAt = graceEndsAt
    }
}

// MARK: Subscription

/// One entry of `plan_changes`: another paid plan a subscription can
/// move to, and roughly what moving up charges now.
struct PlanChangeOption: Identifiable, Hashable {
    var key: String
    /// "up" or "down".
    var direction: String
    var chargeNowPence: Int

    var id: String { key }
    var isUpgrade: Bool { direction == "up" }

    init(key: String, direction: String = "", chargeNowPence: Int = 0) {
        self.key = key
        self.direction = direction
        self.chargeNowPence = chargeNowPence
    }
}

/// `immediate_downgrade`: whether ending the plan now (with a pro-rata
/// refund) would be allowed, and what it would refund.
struct ImmediateDowngrade: Hashable {
    var available: Bool
    /// Why not, when unavailable (e.g. "blackout", "quota", "too_small").
    var reason: String?
    var refundPence: Int
    var feePence: Int
    var grossPence: Int
    var availableAt: Date?

    init(available: Bool = false, reason: String? = nil, refundPence: Int = 0,
         feePence: Int = 0, grossPence: Int = 0, availableAt: Date? = nil) {
        self.available = available
        self.reason = reason
        self.refundPence = refundPence
        self.feePence = feePence
        self.grossPence = grossPence
        self.availableAt = availableAt
    }
}

/// A server's paid plan. From `subscriptions` in `GET /billing`, or the
/// state returned by the subscription mutation endpoints (which omit
/// server_uuid/server_name — APIClient fills the uuid back in).
struct Subscription: Identifiable, Hashable {
    var serverUuid: String
    var serverName: String
    /// Stripe status ("active", "trialing", "past_due", "canceled"...),
    /// or "ended" once the plan is over.
    var status: String
    var plan: BillingPlan?
    /// A smaller plan it moves to at `currentPeriodEnd`, if scheduled.
    var scheduledPlanKey: String?
    var scheduledPlanName: String?
    /// "month" or "year".
    var interval: String
    /// Interval it switches to at `currentPeriodEnd`, if a switch is waiting.
    var scheduledInterval: String?
    /// What one period on `interval` costs, in pence.
    var periodPricePence: Int?
    /// Whether switching interval can be asked for now, and why not.
    var intervalSwitchAvailable: Bool
    var intervalSwitchReason: String?
    var cancelAtPeriodEnd: Bool
    var currentPeriodEnd: Date?
    var paymentIssue: BillingPaymentIssue?
    var planChanges: [PlanChangeOption]
    var immediateDowngrade: ImmediateDowngrade?
    var inFreeMonth: Bool
    /// Only in the answer to a plan change: a move up is waiting on payment.
    var upgradePending: Bool
    var upgradePaymentURLString: String?

    var id: String { serverUuid }
    var isYearly: Bool { interval == "year" }
    var upgradePaymentURL: URL? { upgradePaymentURLString.flatMap { URL(string: $0) } }

    init(serverUuid: String = "", serverName: String = "", status: String = "",
         plan: BillingPlan? = nil, scheduledPlanKey: String? = nil,
         scheduledPlanName: String? = nil, interval: String = "month",
         scheduledInterval: String? = nil, periodPricePence: Int? = nil,
         intervalSwitchAvailable: Bool = false, intervalSwitchReason: String? = nil,
         cancelAtPeriodEnd: Bool = false, currentPeriodEnd: Date? = nil,
         paymentIssue: BillingPaymentIssue? = nil,
         planChanges: [PlanChangeOption] = [],
         immediateDowngrade: ImmediateDowngrade? = nil,
         inFreeMonth: Bool = false, upgradePending: Bool = false,
         upgradePaymentURLString: String? = nil) {
        self.serverUuid = serverUuid
        self.serverName = serverName
        self.status = status
        self.plan = plan
        self.scheduledPlanKey = scheduledPlanKey
        self.scheduledPlanName = scheduledPlanName
        self.interval = interval
        self.scheduledInterval = scheduledInterval
        self.periodPricePence = periodPricePence
        self.intervalSwitchAvailable = intervalSwitchAvailable
        self.intervalSwitchReason = intervalSwitchReason
        self.cancelAtPeriodEnd = cancelAtPeriodEnd
        self.currentPeriodEnd = currentPeriodEnd
        self.paymentIssue = paymentIssue
        self.planChanges = planChanges
        self.immediateDowngrade = immediateDowngrade
        self.inFreeMonth = inFreeMonth
        self.upgradePending = upgradePending
        self.upgradePaymentURLString = upgradePaymentURLString
    }
}

/// A paid server suspended because its plan lapsed (`restorable`);
/// ordering again with its uuid restores it.
struct RestorableServer: Identifiable, Hashable {
    var serverUuid: String
    var serverName: String
    var deletionDueAt: Date?

    var id: String { serverUuid }

    init(serverUuid: String, serverName: String = "", deletionDueAt: Date? = nil) {
        self.serverUuid = serverUuid
        self.serverName = serverName
        self.deletionDueAt = deletionDueAt
    }
}

/// One of `database_subscriptions` in `GET /billing`.
struct DatabaseBillingSubscription: Identifiable, Hashable {
    var databaseId: Int
    var databaseLabel: String
    var subscription: DatabaseSubscriptionInfo

    var id: Int { databaseId }

    init(databaseId: Int, databaseLabel: String = "",
         subscription: DatabaseSubscriptionInfo) {
        self.databaseId = databaseId
        self.databaseLabel = databaseLabel
        self.subscription = subscription
    }
}

// MARK: Credit activity

/// One `view=history` entry from `GET /billing/credit`: a change to the
/// balance. `amountPence` is negative when spent.
struct CreditEntry: Identifiable, Hashable {
    var uuid: String
    /// e.g. "renewal", "adjustment" (an administrator's change, which has
    /// no description).
    var type: String
    var amountPence: Int
    var entryDescription: String?
    var createdAt: Date?

    var id: String { uuid }

    init(uuid: String, type: String = "", amountPence: Int = 0,
         entryDescription: String? = nil, createdAt: Date? = nil) {
        self.uuid = uuid
        self.type = type
        self.amountPence = amountPence
        self.entryDescription = entryDescription
        self.createdAt = createdAt
    }
}

/// One `view=pending` entry: a referral reward on its way, not credit yet.
struct PendingCreditEntry: Identifiable, Hashable {
    var uuid: String
    var kind: String
    var status: String
    var amountPence: Int
    var paidPence: Int
    var cancelReason: String?
    var expectedAt: Date?
    var clearedAt: Date?
    var cancelledAt: Date?
    var createdAt: Date?

    var id: String { uuid }

    init(uuid: String, kind: String = "", status: String = "",
         amountPence: Int = 0, paidPence: Int = 0, cancelReason: String? = nil,
         expectedAt: Date? = nil, clearedAt: Date? = nil,
         cancelledAt: Date? = nil, createdAt: Date? = nil) {
        self.uuid = uuid
        self.kind = kind
        self.status = status
        self.amountPence = amountPence
        self.paidPence = paidPence
        self.cancelReason = cancelReason
        self.expectedAt = expectedAt
        self.clearedAt = clearedAt
        self.cancelledAt = cancelledAt
        self.createdAt = createdAt
    }
}

/// Both credit views plus the balances, from `GET /billing/credit`.
struct CreditActivity: Hashable {
    /// Credit that can be spent now, in pence.
    var balancePence: Int
    /// Referral rewards not yet credit, in pence.
    var pendingPence: Int
    var history: [CreditEntry]
    var pending: [PendingCreditEntry]

    init(balancePence: Int = 0, pendingPence: Int = 0,
         history: [CreditEntry] = [], pending: [PendingCreditEntry] = []) {
        self.balancePence = balancePence
        self.pendingPence = pendingPence
        self.history = history
        self.pending = pending
    }
}

// MARK: Checkout

/// Result of `POST /billing/checkout` / `POST /billing/databases/checkout`.
/// The app never handles card details: `url` is opened in Safari.
struct CheckoutResult: Hashable {
    /// Stripe Checkout page to open, or the panel billing page when the
    /// order needed nothing more (saved card / account credit).
    var urlString: String
    var orderUuid: String

    var url: URL? { URL(string: urlString) }
    /// True when the URL is a Stripe page a person must pay on, rather
    /// than the panel page shown when the order is already covered.
    var needsPaymentInBrowser: Bool { urlString.contains("checkout.stripe.com") }

    init(urlString: String, orderUuid: String = "") {
        self.urlString = urlString
        self.orderUuid = orderUuid
    }
}

// MARK: Overview

/// Everything the Billing screen (and the Home dashboard balance card)
/// needs. `GET /billing` has no balance, so `balancePence` /
/// `pendingPence` are merged in from `GET /billing/credit` by
/// `APIClient.billingOverview()`.
struct BillingOverview: Hashable {
    /// Account credit that can be spent now, in pence.
    var balancePence: Int
    /// Referral rewards on their way ("On its way"), in pence.
    var pendingPence: Int
    /// Whether the account has ever started a checkout.
    var isCustomer: Bool
    /// Billing is on Stripe test keys (administrators only then).
    var sandbox: Bool
    /// Billing is limited to administrators.
    var restricted: Bool
    /// Every paid server plan on sale, smallest first.
    var plans: [BillingPlan]
    /// The default plan an order that names no plan buys.
    var defaultPlan: BillingPlan?
    var yearlyEnabled: Bool
    /// How much less a year costs than twelve monthly payments (e.g. 10).
    var yearlyDiscountPercent: Double
    var subscriptions: [Subscription]
    var restorable: [RestorableServer]
    var savedCard: SavedCard?
    /// Paid database plans on sale to the account.
    var databasePlans: [DatabasePlan]
    var databaseSubscriptions: [DatabaseBillingSubscription]
    /// The one-time free month offer, while it can be used.
    var freeMonthOfferExpiresAt: Date?
    var freeMonthOfferPlanName: String?

    init(balancePence: Int = 0, pendingPence: Int = 0,
         isCustomer: Bool = false, sandbox: Bool = false, restricted: Bool = false,
         plans: [BillingPlan] = [], defaultPlan: BillingPlan? = nil,
         yearlyEnabled: Bool = false, yearlyDiscountPercent: Double = 10,
         subscriptions: [Subscription] = [], restorable: [RestorableServer] = [],
         savedCard: SavedCard? = nil,
         databasePlans: [DatabasePlan] = [],
         databaseSubscriptions: [DatabaseBillingSubscription] = [],
         freeMonthOfferExpiresAt: Date? = nil,
         freeMonthOfferPlanName: String? = nil) {
        self.balancePence = balancePence
        self.pendingPence = pendingPence
        self.isCustomer = isCustomer
        self.sandbox = sandbox
        self.restricted = restricted
        self.plans = plans
        self.defaultPlan = defaultPlan
        self.yearlyEnabled = yearlyEnabled
        self.yearlyDiscountPercent = yearlyDiscountPercent
        self.subscriptions = subscriptions
        self.restorable = restorable
        self.savedCard = savedCard
        self.databasePlans = databasePlans
        self.databaseSubscriptions = databaseSubscriptions
        self.freeMonthOfferExpiresAt = freeMonthOfferExpiresAt
        self.freeMonthOfferPlanName = freeMonthOfferPlanName
    }
}
