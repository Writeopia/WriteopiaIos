import Observation
import StoreKit
import SwiftUI
import WrBilling
import WrDesign
import WrModels
import WrNetwork
import WrTheme

/// The part of `BillingAPI` the account settings use; the tests have their own.
protocol SubscriptionManaging {
    func billingSubscription(languages: [String], timeZone: String) async throws -> BillingSubscription
    func payments(languages: [String], timeZone: String) async throws -> [BillingPayment]
    func portalURL() async throws -> URL
}

extension BillingAPI: SubscriptionManaging {}

/// The subscription in the account settings, like `SubscriptionController` and
/// `PaymentsController` of the Compose app. A Stripe one is managed here; an App Store one in the
/// App Store's own subscription settings.
@Observable
final class ManageSubscriptionModel {
    enum Loadable<Value: Equatable>: Equatable {
        case loading
        case failed
        case loaded(Value)
    }

    private(set) var subscription: Loadable<BillingSubscription> = .loading
    private(set) var payments: Loadable<[BillingPayment]> = .loading
    private(set) var isOpeningPortal = false
    private(set) var portalFailed = false
    /// The Stripe page was opened: the subscription may have changed there.
    private var leftToManage = false

    private let source: any SubscriptionManaging
    private let languages: [String]
    private let timeZone: String

    init(
        source: any SubscriptionManaging,
        languages: [String] = Locale.preferredLanguages,
        timeZone: String = TimeZone.current.identifier
    ) {
        self.source = source
        self.languages = languages
        self.timeZone = timeZone
    }

    /// Read, and paid through the App Store: Apple alone can cancel it.
    var paidWithAppStore: Bool {
        if case .loaded(let subscription) = subscription { return subscription.source == BillingSubscription.appStore }
        return false
    }

    /// The App Store's subscription settings were opened: the subscription may have changed there.
    func openedAppStore() {
        leftToManage = true
    }

    /// False once read with nothing paying (free, or premium given by hand): nothing is shown.
    var isVisible: Bool {
        if case .loaded(let subscription) = subscription { return subscription.source != nil }
        return true
    }

    func load() async {
        subscription = .loading
        do {
            subscription = .loaded(try await source.billingSubscription(languages: languages, timeZone: timeZone))
        } catch {
            guard !Task.isCancelled else { return }
            subscription = .failed
        }
    }

    func loadPayments() async {
        payments = .loading
        do {
            payments = .loaded(try await source.payments(languages: languages, timeZone: timeZone))
        } catch {
            guard !Task.isCancelled else { return }
            payments = .failed
        }
    }

    /// The Stripe page to open in the browser; nil when it can't be made, or once the task is
    /// cancelled (the sheet was closed meanwhile).
    func portalURL() async -> URL? {
        guard !isOpeningPortal else { return nil }
        isOpeningPortal = true
        portalFailed = false
        defer { isOpeningPortal = false }

        do {
            let url = try await source.portalURL()
            guard !Task.isCancelled else { return nil }
            leftToManage = true
            return url
        } catch {
            portalFailed = !Task.isCancelled
            return nil
        }
    }

    /// Back in the app: reads the subscription again if the Stripe page was opened. What is shown
    /// stays meanwhile, and stays if it can't be read.
    func refreshAfterManaging() async {
        guard leftToManage else { return }
        leftToManage = false
        if let fresh = try? await source.billingSubscription(languages: languages, timeZone: timeZone) {
            subscription = .loaded(fresh)
        }
    }
}

/// The subscription in the account settings: its status, and the way to `ManageSubscriptionSheet`.
struct SubscriptionSection: View {
    let model: ManageSubscriptionModel
    let onManage: () -> Void

    var body: some View {
        if model.isVisible {
            Section("Subscription") {
                switch model.subscription {
                case .loading:
                    ProgressView()
                        .controlSize(.small)
                        .frame(maxWidth: .infinity)
                case .failed:
                    Text("Could not load the subscription.")
                        .foregroundStyle(.secondary)
                    Button("Try again") {
                        Task { await model.load() }
                    }
                case .loaded(let subscription):
                    SubscriptionStatusRows(subscription: subscription)
                    if subscription.source == BillingSubscription.stripe {
                        WrSheetRow("Manage subscription", systemImage: "creditcard", action: onManage)
                            .accessibilityIdentifier("account.manageSubscription")
                    } else if subscription.source == BillingSubscription.appStore {
                        ManageInAppStoreRow(model: model)
                    }
                }
            }
        }
    }
}

/// Opens the App Store's subscription settings, where an App Store subscription is changed or
/// cancelled: Apple's sheet on iOS, the App Store app on the Mac.
struct ManageInAppStoreRow: View {
    let model: ManageSubscriptionModel
    @Environment(\.openURL) private var openURL
    @State private var showingSheet = false

    /// Apple's page of the subscriptions of the signed-in Apple ID.
    static let subscriptionsURL = URL(string: "https://apps.apple.com/account/subscriptions")!

    var body: some View {
        WrSheetRow("Manage in the App Store", systemImage: "apple.logo") {
            model.openedAppStore()
            #if os(iOS)
            showingSheet = true
            #else
            openURL(Self.subscriptionsURL)
            #endif
        }
        .accessibilityIdentifier("account.manageInAppStore")
        #if os(iOS)
        .manageSubscriptionsSheet(isPresented: $showingSheet)
        .onChange(of: showingSheet) { _, showing in
            if !showing { Task { await model.refreshAfterManaging() } }
        }
        #endif
    }
}

/// Active or cancelled, when it renews or ends, and whether Google Play or the App Store charges it.
private struct SubscriptionStatusRows: View {
    let subscription: BillingSubscription

    var body: some View {
        if subscription.renews {
            Text("Active")
            if let day = subscription.periodEndText {
                Text("Renews on \(day)")
            }
        } else if let day = subscription.periodEndText {
            Text("Cancelled. Premium until \(day)")
        }
        if subscription.source == BillingSubscription.googlePlay {
            Text("Paid through Google Play")
                .foregroundStyle(.secondary)
        }
        if subscription.source == BillingSubscription.appStore {
            Text("Paid through the App Store")
                .foregroundStyle(.secondary)
        }
    }
}

/// The status, the payments made, and "Manage payment", which opens Stripe's page in the browser.
struct ManageSubscriptionSheet: View {
    let model: ManageSubscriptionModel
    @State private var opening: Task<Void, Never>?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationStack {
            WrForm {
                if case .loaded(let subscription) = model.subscription {
                    Section("Subscription") {
                        SubscriptionStatusRows(subscription: subscription)
                    }
                }

                Section("Payment history") {
                    paymentRows
                }

                Section {
                    Button {
                        opening = Task {
                            if let url = await model.portalURL() { openURL(url) }
                        }
                    } label: {
                        HStack {
                            Text("Manage payment")
                            if model.isOpeningPortal {
                                Spacer()
                                ProgressView().controlSize(.small)
                            }
                        }
                    }
                    .disabled(model.isOpeningPortal)
                    .accessibilityIdentifier("subscription.managePayment")
                } footer: {
                    if model.portalFailed {
                        Text("Could not open the payment page. Please try again.")
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("Manage subscription")
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .task { await model.loadPayments() }
        // Closed while the page is made: it must not open the browser later.
        .onDisappear { opening?.cancel() }
    }

    @ViewBuilder
    private var paymentRows: some View {
        switch model.payments {
        case .loading:
            ProgressView()
                .controlSize(.small)
                .frame(maxWidth: .infinity)
        case .failed:
            Text("Could not load the payments.")
                .foregroundStyle(.secondary)
            Button("Try again") {
                Task { await model.loadPayments() }
            }
        case .loaded(let payments) where payments.isEmpty:
            Text("No payments yet.")
                .foregroundStyle(.secondary)
        case .loaded(let payments):
            ForEach(payments) { payment in
                LabeledContent {
                    Text(verbatim: payment.amountText)
                } label: {
                    Text(verbatim: payment.paidAtText)
                }
            }
        }
    }
}
