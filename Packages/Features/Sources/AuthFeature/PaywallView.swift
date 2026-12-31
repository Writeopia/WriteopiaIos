import Observation
import SwiftUI
import WrAuthCore
import WrBilling
import WrDesign
import WrModels
import WrNetwork
import WrTheme

@Observable
final class PaywallViewModel {
    private(set) var isChecking = false
    private(set) var errorMessage: String?
    /// The user asked again and the backend still says the account isn't premium.
    private(set) var stillNotPremium = false
    private(set) var isLeaving = false
    /// The subscription as the App Store sells it; nil until read, or where it isn't sold, which
    /// hides "Subscribe".
    private(set) var product: StoreProduct?
    private(set) var isPurchasing = false
    private(set) var isRestoring = false
    private(set) var purchaseMessage: PurchaseMessage?
    /// The Stripe price in the currency Checkout will ask for ("R$ 24,90"), in the build sold
    /// outside the App Store; nil while unknown, which hides the price line.
    private(set) var stripePrice: BillingPrice?
    /// Asking the backend for the Checkout page.
    private(set) var isOpeningCheckout = false
    /// The Checkout page is open in the browser: the paywall asks the backend now and then, and
    /// goes on by itself once the payment made the account premium.
    private(set) var checkoutOpened = false
    /// The Checkout page couldn't be had or opened.
    private(set) var checkoutFailed = false
    /// The legal document a sheet shows.
    var legalDocument: LegalDocumentRoute?

    /// What came of the last purchase or restore, when it wasn't the subscription.
    enum PurchaseMessage: Equatable {
        /// Waiting for an approval (Ask to Buy) or a payment.
        case pending
        /// The App Store took the payment, the backend couldn't confirm it yet.
        case notConfirmedYet
        /// This Apple ID's subscription is used by another Writeopia account.
        case ownedElsewhere
        case failed(String)
    }

    private let session: any AuthSession
    private let dependencies: AuthDependencies
    private let languages: [String]
    private let paymentCheckInterval: Duration
    private let paymentWait: Duration
    /// The prices from Stripe, read once; nil inside when they couldn't be read.
    private var prices: Task<BillingPrices?, Never>?
    /// The currency Checkout asks to pay in: the one the server suggests, or the one Checkout
    /// imposes (paid before in it).
    private var currency: String?
    private var paymentWaitTask: Task<Void, Never>?

    init(
        session: any AuthSession,
        dependencies: AuthDependencies,
        languages: [String] = Locale.preferredLanguages,
        paymentCheckInterval: Duration = .seconds(5),
        paymentWait: Duration = .seconds(30 * 60)
    ) {
        self.session = session
        self.dependencies = dependencies
        self.languages = languages
        self.paymentCheckInterval = paymentCheckInterval
        self.paymentWait = paymentWait
    }

    /// The paywall waits for an answer of the backend before showing itself, so a premium user
    /// asked at launch only sees the check.
    var isWaitingForFirstAnswer: Bool { session.subscription == nil && errorMessage == nil }

    /// "R$ 24,90": the price the App Store sells the subscription at, in the storefront of the
    /// Apple ID. Only the App Store's: the Stripe price of the web (`/api/billing/prices`) can
    /// differ from it and is never shown here. Nil while unknown or where the App Store doesn't
    /// sell it, so the price line is hidden.
    /// In the build sold outside the App Store, Stripe's price, written by the server.
    var monthlyPrice: String? { sellsWithStripe ? stripePrice?.formatted : product?.displayPrice }

    /// The App Store sells the subscription here.
    var canSubscribe: Bool { product != nil }

    /// The subscription is paid with Stripe Checkout in the browser here (the Mac build sold
    /// outside the App Store).
    var sellsWithStripe: Bool { dependencies.stripe != nil }

    /// "Subscribe" shows: the App Store has the product, or Stripe sells it.
    var canBuy: Bool { canSubscribe || sellsWithStripe }

    /// "Subscribe" is working: the App Store's sheet, or the Checkout page being asked for.
    var isSubscribing: Bool { isPurchasing || isOpeningCheckout }

    private var isBusy: Bool { isChecking || isPurchasing || isRestoring || isLeaving || isOpeningCheckout }

    /// Reads the App Store's product, and asks the backend about the subscription when nothing is
    /// known yet: at launch, or after a failed check at login.
    func start() async {
        if session.subscription == nil, !isChecking {
            await check()
        }
        await loadProduct()
        await loadStripePrice()
    }

    /// Stripe's price in the currency the server suggests for the device languages.
    private func loadStripePrice() async {
        guard let stripe = dependencies.stripe else { return }
        let prices = stripePrices(stripe)
        guard let prices = await prices.value else { return }
        // A currency imposed by Checkout meanwhile stays.
        if let currency = currency ?? prices.suggestedPrice?.currency {
            show(currency: currency, from: prices)
        }
    }

    private func stripePrices(_ stripe: any StripeCheckout) -> Task<BillingPrices?, Never> {
        if let prices { return prices }
        let languages = languages
        let task = Task { try? await stripe.billingPrices(languages: languages) }
        prices = task
        return task
    }

    /// Shows the price in `currency`, and pays in it from now on.
    private func show(currency: String, from prices: BillingPrices?) {
        self.currency = currency
        stripePrice = prices?.prices.first { $0.currency == currency }
    }

    private func loadProduct() async {
        guard product == nil, let appStore = dependencies.appStore else { return }
        product = await appStore.store.product()
    }

    /// "I've subscribed – check again". Reports first what this Apple ID bought (a purchase the
    /// app couldn't report), then asks the backend. Premium: the session goes on past the paywall.
    func check() async {
        isChecking = true
        errorMessage = nil
        stillNotPremium = false
        // What the person does now replaces an older failure to open the payment page.
        checkoutFailed = false
        defer { isChecking = false }

        await dependencies.appStore?.reportCurrent()
        do {
            let status = try await session.checkSubscription()
            stillNotPremium = !status.premium
        } catch {
            errorMessage = error.userMessage
        }
    }

    /// "Subscribe": buys the subscription on the App Store for this user, then reports it.
    func subscribe() async {
        guard let appStore = dependencies.appStore, let product, !isBusy else { return }
        isPurchasing = true
        purchaseMessage = nil
        defer { isPurchasing = false }

        // The backend requires the purchase to carry the user it is for; an id that isn't a
        // UUID can't be sent, and the purchase then counts for whoever reports it first (this user).
        let accountToken = session.user.flatMap { UUID(uuidString: $0.id) }
        switch await appStore.store.purchase(product, appAccountToken: accountToken) {
        case .purchased(let transaction):
            await confirm(transaction, with: appStore)
        case .pending:
            purchaseMessage = .pending
        case .cancelled:
            break
        case .failed(let message):
            purchaseMessage = .failed(message)
        }
    }

    /// "Subscribe" in the build sold outside the App Store: asks the backend for the Stripe Checkout
    /// page in the currency of the price shown and opens it with `open` (the browser), then waits
    /// for the payment. Paying there proves nothing here: only the backend, told by Stripe, makes
    /// the user premium. Like `subscribeWithStripe` of the Compose desktop app.
    func subscribeWithStripe(open: (URL) -> Bool) async {
        guard let stripe = dependencies.stripe, !isBusy else { return }
        isOpeningCheckout = true
        checkoutFailed = false
        stillNotPremium = false
        errorMessage = nil
        defer { isOpeningCheckout = false }

        // The currency of the price shown: wait for the prices rather than pay in another.
        let prices = await stripePrices(stripe).value
        let chosen = currency ?? prices?.suggestedPrice?.currency
        if let chosen { show(currency: chosen, from: prices) }

        let url: URL
        do {
            url = try await checkout(stripe, currency: chosen, prices: prices)
        } catch StripeCheckoutError.alreadyPremium {
            // Paid already, maybe on another device: the check lets the user through.
            await check()
            return
        } catch {
            checkoutFailed = true
            return
        }

        guard open(url) else {
            // No browser to open it in.
            checkoutFailed = true
            return
        }
        checkoutOpened = true
        waitForPayment()
    }

    private func checkout(_ stripe: any StripeCheckout, currency: String?, prices: BillingPrices?) async throws -> URL {
        do {
            return try await stripe.checkoutURL(currency: currency)
        } catch StripeCheckoutError.currencyLocked(let locked) {
            // Paid before in another currency: the only one Stripe takes from this user.
            show(currency: locked, from: prices)
            return try await stripe.checkoutURL(currency: locked)
        }
    }

    /// Asks the backend every `paymentCheckInterval` whether the user is premium yet, for
    /// `paymentWait` at most; the session goes on past the paywall as soon as Stripe's webhook made
    /// them premium. After that the paywall no longer says it goes on by itself.
    private func waitForPayment() {
        guard paymentWaitTask == nil else { return }
        let interval = paymentCheckInterval
        let checks = max(1, Int(paymentWait / interval))
        paymentWaitTask = Task { [weak self] in
            for _ in 0..<checks {
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled, let self else { return }
                if let status = try? await self.session.checkSubscription(), status.premium {
                    self.paymentWaitTask = nil
                    return
                }
            }
            self?.checkoutOpened = false
            self?.paymentWaitTask = nil
        }
    }

    /// Back in the app (the browser closed after paying): asks at once rather than at the next tick.
    func becameActive() async {
        guard checkoutOpened, !isChecking else { return }
        _ = try? await session.checkSubscription()
    }

    private func confirm(_ transaction: StoreTransaction, with appStore: AppStorePurchases) async {
        do {
            switch try await appStore.report(transaction) {
            case .confirmed(let status) where status.premium:
                await check()
            case .confirmed:
                purchaseMessage = .notConfirmedYet
            case .ownedElsewhere:
                purchaseMessage = .ownedElsewhere
            case .invalid:
                purchaseMessage = .failed(String(localized: "The App Store purchase isn't the Writeopia subscription."))
            }
        } catch {
            // Left unfinished: reported again on "check again" and at the next launch.
            purchaseMessage = .notConfirmedYet
        }
    }

    /// "Restore purchases": asks the App Store again for this Apple ID's purchases, reports them
    /// and checks.
    func restore() async {
        guard let appStore = dependencies.appStore, !isBusy else { return }
        isRestoring = true
        purchaseMessage = nil
        defer { isRestoring = false }

        do {
            try await appStore.store.restore()
        } catch {
            purchaseMessage = .failed(error.localizedDescription)
            return
        }
        await check()
    }

    func loadLegalDocument(_ type: String) async throws -> LegalDocument {
        try await dependencies.authAPI.legalDocument(type)
    }

    /// Signs out and goes back to the space choice, like signing out from the settings.
    func signOut() async {
        // A late answer must not let the account that leaves through.
        paymentWaitTask?.cancel()
        paymentWaitTask = nil
        checkoutOpened = false
        isLeaving = true
        defer { isLeaving = false }
        await session.logout()
    }
}

/// Shown after signing in, or at launch, while the backend doesn't say the user is premium: the
/// cloud account needs a subscription. Offers to check again, the private space, or another account.
public struct PaywallView: View {
    @State private var viewModel: PaywallViewModel
    @Environment(\.scenePhase) private var scenePhase

    public init(session: any AuthSession, dependencies: AuthDependencies) {
        _viewModel = State(initialValue: PaywallViewModel(session: session, dependencies: dependencies))
    }

    public var body: some View {
        Group {
            if viewModel.isWaitingForFirstAnswer {
                PaywallCheckingView()
            } else {
                PaywallContent(viewModel: viewModel)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task { await viewModel.start() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await viewModel.becameActive() } }
        }
    }
}

private struct PaywallCheckingView: View {
    var body: some View {
        VStack(spacing: WrTheme.Space.s200) {
            WrBrandMark()
            WrStatusBanner("Checking your subscription…")
                .fixedSize()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(WrTheme.Colors.bgApp.ignoresSafeArea())
        .accessibilityIdentifier("paywall.checking")
    }
}

private struct PaywallContent: View {
    let viewModel: PaywallViewModel
    @Environment(\.openURL) private var openURL

    var body: some View {
        WrOnboardingScreen(width: 480, footerSpacing: WrTheme.Space.s300) {
            VStack(alignment: .leading, spacing: WrTheme.Space.s300) {
                VStack(alignment: .leading, spacing: WrTheme.Space.s200) {
                    WrBrandMark()
                        .padding(.bottom, WrTheme.Space.s50)
                    PaywallHeader(monthlyPrice: viewModel.monthlyPrice)
                }

                WrDivider()

                PaywallBenefits()

                PaywallMessages(viewModel: viewModel)

                if viewModel.sellsWithStripe {
                    PaywallStripeTerms(viewModel: viewModel)
                } else if viewModel.canSubscribe {
                    PaywallStoreTerms(viewModel: viewModel)
                }
            }
        } footer: {
            if viewModel.canBuy {
                WrPrimaryButton("Subscribe", isLoading: viewModel.isSubscribing) {
                    Task {
                        if viewModel.sellsWithStripe {
                            await viewModel.subscribeWithStripe { url in
                                openURL(url)
                                return true
                            }
                        } else {
                            await viewModel.subscribe()
                        }
                    }
                }
                .disabled(viewModel.isChecking || viewModel.isRestoring || viewModel.isLeaving)
                .accessibilityIdentifier("paywall.subscribe")
            }

            WrButton("Sign out", kind: .ghost, size: .large, fillsWidth: true, isLoading: viewModel.isLeaving) {
                Task { await viewModel.signOut() }
            }
            .disabled(viewModel.isLeaving)
            .accessibilityIdentifier("paywall.signOut")
        }
        .animation(.default, value: viewModel.errorMessage)
        .animation(.default, value: viewModel.stillNotPremium)
        .animation(.default, value: viewModel.purchaseMessage)
        .animation(.default, value: viewModel.checkoutOpened)
        .animation(.default, value: viewModel.checkoutFailed)
        .overlay(alignment: .topTrailing) {
            PaywallHelpMenu(viewModel: viewModel)
                .padding(WrTheme.Space.s200)
        }
        .sheet(item: Binding(get: { viewModel.legalDocument }, set: { viewModel.legalDocument = $0 })) { route in
            LegalDocumentView(type: route.type) { type in
                try await viewModel.loadLegalDocument(type)
            }
        }
    }
}

/// The "?" in the top corner. It opens, morphing its glass, into a small popup with the ways to
/// get past the paywall after buying elsewhere: restore the App Store purchases, check again.
private struct PaywallHelpMenu: View {
    let viewModel: PaywallViewModel
    @State private var isExpanded = false
    @Namespace private var glass

    var body: some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            // One glass, two shapes: the circle of "?" and the popup share their id, so the
            // container morphs one into the other.
            GlassEffectContainer {
                if isExpanded {
                    popup
                        .glassEffect(.regular, in: .rect(cornerRadius: WrTheme.Radius.xxl))
                        .glassEffectID("paywall.help", in: glass)
                } else {
                    questionButton
                        .glassEffect(.regular.interactive(), in: .circle)
                        .glassEffectID("paywall.help", in: glass)
                }
            }
        } else {
            Group {
                if isExpanded {
                    popup
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: WrTheme.Radius.xxl))
                        .transition(.scale(scale: 0.3, anchor: .topTrailing).combined(with: .opacity))
                } else {
                    questionButton
                        .background(.regularMaterial, in: Circle())
                        .transition(.scale(scale: 0.6, anchor: .topTrailing).combined(with: .opacity))
                }
            }
            .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
        }
    }

    private var questionButton: some View {
        Button { toggle() } label: {
            Image(systemName: "questionmark")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(WrTheme.Colors.textPrimary)
                .frame(width: 40, height: 40)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Help with your subscription")
        .accessibilityIdentifier("paywall.help")
    }

    private var popup: some View {
        VStack(alignment: .trailing, spacing: WrTheme.Space.s100) {
            Button { toggle() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(WrTheme.Colors.textSecondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
            .accessibilityIdentifier("paywall.help.close")

            VStack(alignment: .leading, spacing: WrTheme.Space.s50) {
                if viewModel.canSubscribe {
                    WrButton("Restore purchases", kind: .ghost, fillsWidth: true, isLoading: viewModel.isRestoring) {
                        run { await viewModel.restore() }
                    }
                    .disabled(viewModel.isChecking || viewModel.isPurchasing || viewModel.isLeaving)
                    .accessibilityIdentifier("paywall.restore")
                }

                WrButton("I've subscribed – check again", kind: .ghost, fillsWidth: true, isLoading: viewModel.isChecking) {
                    run { await viewModel.check() }
                }
                .disabled(viewModel.isChecking || viewModel.isSubscribing || viewModel.isRestoring || viewModel.isLeaving)
                .accessibilityIdentifier("paywall.checkAgain")
            }
        }
        .padding(WrTheme.Space.s100)
        .fixedSize()
    }

    private func toggle() {
        withAnimation(.bouncy) { isExpanded.toggle() }
    }

    /// Runs the action with the popup open, so its spinner shows, then closes it: what came of
    /// it shows in the paywall's messages.
    private func run(_ action: @escaping () async -> Void) {
        Task {
            await action()
            withAnimation(.bouncy) { isExpanded = false }
        }
    }
}

private struct PaywallHeader: View {
    let monthlyPrice: String?

    var body: some View {
        VStack(alignment: .leading, spacing: WrTheme.Space.s150) {
            WrTitleBlock(
                eyebrow: "Open space",
                title: "Subscribe to use your cloud account",
                subtitle: "Your account is ready. Subscribe to get everything the Writeopia cloud offers:",
                eyebrowColor: WrTheme.Colors.accent
            )

            if let monthlyPrice {
                Text("\(monthlyPrice) per month")
                    .wrTextStyle(.headingMedium)
                    .foregroundStyle(WrTheme.Colors.accent)
                    .accessibilityIdentifier("paywall.price")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// What the subscription brings: the reasons to subscribe.
private struct PaywallBenefits: View {
    var body: some View {
        VStack(alignment: .leading, spacing: WrTheme.Space.s200) {
            PaywallBenefit(
                systemImage: "arrow.triangle.2.circlepath",
                title: "Sync across all platforms",
                detail: "Write on your computer and keep going on your phone, tablet or the web. Your documents are always up to date, everywhere."
            )
            PaywallBenefit(
                systemImage: "sparkles",
                title: "Cloud AI",
                detail: "Writing suggestions, commands on your text, summaries and header pictures, with nothing to install."
            )
            PaywallBenefit(
                systemImage: "person.2",
                title: "Work as a team",
                detail: "Share workspaces and write together with your team."
            )
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("paywall.benefits")
    }
}

private struct PaywallBenefit: View {
    let systemImage: String
    let title: LocalizedStringKey
    let detail: LocalizedStringKey

    var body: some View {
        HStack(alignment: .top, spacing: WrTheme.Space.s150) {
            Image(systemName: systemImage)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(WrTheme.Colors.accent)
                .frame(width: 32, height: 32)
                .background(WrTheme.Colors.accentSubtle, in: RoundedRectangle(cornerRadius: WrTheme.Radius.md))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: WrTheme.Space.s50) {
                Text(title)
                    .wrTextStyle(.labelLarge)
                    .foregroundStyle(WrTheme.Colors.textPrimary)
                Text(detail)
                    .wrTextStyle(.bodySmall)
                    .foregroundStyle(WrTheme.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// What the App Store asks every subscription screen to say: the renewal, how to cancel, and the
/// links to the Terms and the Privacy Policy (App Review guideline 3.1.2).
private struct PaywallStoreTerms: View {
    let viewModel: PaywallViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: WrTheme.Space.s100) {
            Text("Renews every month until you cancel. Cancel anytime in your App Store settings, at least a day before it renews.")
                .wrTextStyle(.bodySmall)
                .foregroundStyle(WrTheme.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: WrTheme.Space.s200) {
                AuthLinkButton("Terms of Service") { viewModel.legalDocument = .terms }
                    .accessibilityIdentifier("paywall.terms")
                AuthLinkButton("Privacy Policy") { viewModel.legalDocument = .privacy }
                    .accessibilityIdentifier("paywall.privacy")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The build sold outside the App Store: Stripe bills the card, cancelled in the account settings.
/// The words of `paywall_stripe_terms` in the Compose desktop app.
private struct PaywallStripeTerms: View {
    let viewModel: PaywallViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: WrTheme.Space.s100) {
            Text("Billed monthly by card through Stripe. Renews automatically until you cancel it in the account settings.")
                .wrTextStyle(.bodySmall)
                .foregroundStyle(WrTheme.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: WrTheme.Space.s200) {
                AuthLinkButton("Terms of Service") { viewModel.legalDocument = .terms }
                    .accessibilityIdentifier("paywall.terms")
                AuthLinkButton("Privacy Policy") { viewModel.legalDocument = .privacy }
                    .accessibilityIdentifier("paywall.privacy")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The error of the last check with a retry, what came of a purchase, or that the account still
/// isn't premium.
private struct PaywallMessages: View {
    let viewModel: PaywallViewModel

    var body: some View {
        if let purchaseMessage = viewModel.purchaseMessage {
            PaywallPurchaseMessage(message: purchaseMessage)
        } else if viewModel.checkoutFailed {
            WrErrorText(String(localized: "Couldn't open the payment page. Check your connection and try again."))
                .padding(WrTheme.Space.s200)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(WrTheme.Colors.dangerSubtle, in: RoundedRectangle(cornerRadius: WrTheme.Radius.lg))
                .accessibilityIdentifier("paywall.checkoutFailed")
        } else if let errorMessage = viewModel.errorMessage {
            VStack(alignment: .leading, spacing: WrTheme.Space.s100) {
                Text("We couldn't check your subscription.")
                    .wrTextStyle(.labelMedium)
                    .foregroundStyle(WrTheme.Colors.danger)
                WrErrorText(errorMessage)
                AuthLinkButton("Try again") {
                    Task { await viewModel.check() }
                }
                .disabled(viewModel.isChecking)
            }
            .padding(WrTheme.Space.s200)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(WrTheme.Colors.dangerSubtle, in: RoundedRectangle(cornerRadius: WrTheme.Radius.lg))
            .accessibilityIdentifier("paywall.error")
        } else if viewModel.stillNotPremium {
            Label("This account doesn't have a subscription yet.", systemImage: "info.circle")
                .wrTextStyle(.bodySmall)
                .foregroundStyle(WrTheme.Colors.textSecondary)
                .padding(WrTheme.Space.s200)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(WrTheme.Colors.infoSubtle, in: RoundedRectangle(cornerRadius: WrTheme.Radius.lg))
                .accessibilityIdentifier("paywall.stillFree")
        } else if viewModel.checkoutOpened {
            Label("Finish paying in your browser. Writeopia continues by itself once the payment is confirmed.", systemImage: "safari")
                .wrTextStyle(.bodySmall)
                .foregroundStyle(WrTheme.Colors.textSecondary)
                .padding(WrTheme.Space.s200)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(WrTheme.Colors.infoSubtle, in: RoundedRectangle(cornerRadius: WrTheme.Radius.lg))
                .accessibilityIdentifier("paywall.checkoutOpened")
        }
    }
}

private struct PaywallPurchaseMessage: View {
    let message: PaywallViewModel.PurchaseMessage

    var body: some View {
        switch message {
        case .pending:
            info("Your purchase is waiting for approval. The cloud opens as soon as it's approved.", systemImage: "hourglass")
        case .notConfirmedYet:
            info("The App Store took your purchase, but we couldn't confirm it yet. Check again in a moment.", systemImage: "clock.arrow.circlepath")
        case .ownedElsewhere:
            danger(String(localized: "The subscription of this Apple ID is used by another Writeopia account. Sign in with that account, or use another Apple ID."))
        case .failed(let text):
            danger(text)
        }
    }

    private func info(_ text: LocalizedStringKey, systemImage: String) -> some View {
        Label(text, systemImage: systemImage)
            .wrTextStyle(.bodySmall)
            .foregroundStyle(WrTheme.Colors.textSecondary)
            .padding(WrTheme.Space.s200)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(WrTheme.Colors.infoSubtle, in: RoundedRectangle(cornerRadius: WrTheme.Radius.lg))
            .accessibilityIdentifier("paywall.purchaseInfo")
    }

    private func danger(_ text: String) -> some View {
        WrErrorText(text)
            .padding(WrTheme.Space.s200)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(WrTheme.Colors.dangerSubtle, in: RoundedRectangle(cornerRadius: WrTheme.Radius.lg))
            .accessibilityIdentifier("paywall.purchaseError")
    }
}
