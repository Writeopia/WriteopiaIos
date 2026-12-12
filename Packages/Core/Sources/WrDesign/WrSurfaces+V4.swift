import SwiftUI
import WrTheme
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Surfaces

/// The card the onboarding screens sit in: raised, bordered, 32 pt inside.
public struct WrCard<Content: View>: View {
    private let padding: CGFloat
    @ViewBuilder private let content: Content

    public init(padding: CGFloat = WrTheme.Space.s400, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.content = content()
    }

    public var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(WrTheme.Colors.bgRaised, in: RoundedRectangle(cornerRadius: WrTheme.Radius.xl))
            .overlay {
                RoundedRectangle(cornerRadius: WrTheme.Radius.xl)
                    .strokeBorder(WrTheme.Colors.borderSubtle)
            }
            .wrElevation(.raised)
    }
}

/// A full-window onboarding step: the app background, an optional way back at the top and a
/// card in the middle. Scrolls when the window is short.
///
/// Where the width is compact (iPhone, iPad in Slide Over or a narrow split) there is no card:
/// the step fills the screen on the raised background, and the `footer` (the main action) stays
/// at the bottom, above the keyboard. Elsewhere the footer ends the card.
public struct WrOnboardingScreen<Content: View, Footer: View>: View {
    private let width: CGFloat
    private let back: (title: LocalizedStringKey, action: () -> Void)?
    @ViewBuilder private let content: Content
    @ViewBuilder private let footer: Footer
    private let footerSpacing: CGFloat
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    /// The phone's footer follows the content, and is pinned above the keyboard while it shows.
    @State private var isKeyboardShown = false
    /// The keyboard leaves less height than the step needs (iPhone SE). Decided when it opens,
    /// from the step's height without it, so leaving the logo out doesn't undo the decision.
    @State private var isCrowdedByKeyboard = false
    @State private var contentHeight: CGFloat = 0
    @State private var restingHeight: CGFloat = 0
    @State private var restingBottomInset: CGFloat = 0
    @State private var anchorBox = WrKeyboardAnchorBox()
    #endif

    public init(
        width: CGFloat = 520,
        back: (title: LocalizedStringKey, action: () -> Void)? = nil,
        footerSpacing: CGFloat = WrTheme.Space.s200,
        @ViewBuilder content: () -> Content,
        @ViewBuilder footer: () -> Footer
    ) {
        self.width = width
        self.back = back
        self.footerSpacing = footerSpacing
        self.content = content()
        self.footer = footer()
    }

    public var body: some View {
        Group {
            if isCompact {
                compact
            } else {
                regular
            }
        }
        .wrV4()
    }

    private var isCompact: Bool {
        #if os(iOS)
        horizontalSizeClass == .compact
        #else
        false
        #endif
    }

    private var hasFooter: Bool { Footer.self != EmptyView.self }

    private var regular: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    // The Mac window keeps the way back in its top corner, like the design.
                    #if os(macOS)
                    if let back {
                        WrBackButton(back.title, action: back.action)
                            .padding(.bottom, WrTheme.Space.s300)
                    }
                    // The Mac centers the card in its window; iOS anchors every step at the
                    // top (M3), with the space left below it.
                    Spacer(minLength: WrTheme.Space.s300)
                    #else
                    Spacer()
                        .frame(height: WrTheme.Space.s600)
                    #endif
                    VStack(alignment: .leading, spacing: WrTheme.Space.s200) {
                        // On an iPad's big screen the corner is far from the card: the way
                        // back sits right above it.
                        #if os(iOS)
                        if let back {
                            WrBackButton(back.title, action: back.action)
                        }
                        #endif
                        card
                    }
                    .frame(maxWidth: width)
                    .frame(maxWidth: .infinity)
                    Spacer(minLength: WrTheme.Space.s300)
                }
                .padding(WrTheme.Space.s300)
                // At least the window's height, so the card sits in the middle.
                .frame(minHeight: proxy.size.height)
                .background { KeyboardDismissArea() }
            }
            .keyboardDismissing()
            #if os(macOS)
            // A tall step (Set up AI with Manual configuration open) scrolls the window. The
            // content stops at the title bar instead of sliding half-visible under it (D13).
            .clipped()
            #endif
        }
        .background(WrTheme.Colors.bgApp)
    }

    @ViewBuilder
    private var card: some View {
        if hasFooter {
            WrCard {
                VStack(alignment: .leading, spacing: footerSpacing) {
                    content
                    VStack(spacing: WrTheme.Space.s100) {
                        footer
                    }
                }
            }
        } else {
            WrCard { content }
        }
    }

    /// The phone: the step is the screen, anchored at the top. 20 pt margins like the system's
    /// readable width. The footer (the main action) comes right after the content (M3); while
    /// the keyboard shows it is pinned above it instead, so it stays in sight.
    private var compact: some View {
        GeometryReader { proxy in
            ScrollViewReader { scroller in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if let back {
                            WrBackButton(back.title, action: back.action)
                                .padding(.bottom, WrTheme.Space.s200)
                        }
                        content
                            .environment(\.wrOnboardingCrowdedByKeyboard, crowdedByKeyboard)
                        if hasFooter, !pinsFooter {
                            VStack(spacing: WrTheme.Space.s100) {
                                footer
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.top, footerSpacing + WrTheme.Space.s100)
                        }
                    }
                    .padding(.horizontal, Self.compactMargin)
                    .padding(.vertical, WrTheme.Space.s300)
                    #if os(iOS)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                        if !isKeyboardShown { contentHeight = height }
                    }
                    .coordinateSpace(.named(WrKeyboardAnchor.space))
                    .environment(\.wrKeyboardAnchorBox, anchorBox)
                    #endif
                    .frame(maxWidth: .infinity, minHeight: proxy.size.height, alignment: .topLeading)
                    .background { KeyboardDismissArea() }
                }
                .keyboardDismissing()
                #if os(iOS)
                .onChange(of: proxy.size.height, initial: true) { _, height in
                    guard !isKeyboardShown else { return }
                    restingHeight = height
                    restingBottomInset = proxy.safeAreaInsets.bottom
                }
                // Content scrolled up (above the keyboard, M7) stops at the navigation bar instead
                // of showing through it, like the Mac window (D13).
                .clipped()
                // A step whose main action is in its content (Welcome back) marks it with
                // `wrKeyboardAnchor()`: when the keyboard opens, it is scrolled into sight above it,
                // under the focused field (M7).
                .onChange(of: isKeyboardShown) { _, isShown in
                    guard isShown else { return }
                    Task {
                        try? await Task.sleep(for: .milliseconds(300))
                        withAnimation(.easeOut(duration: 0.2)) {
                            scroller.scrollTo(WrKeyboardAnchor.id, anchor: .bottom)
                        }
                    }
                }
                #endif
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if hasFooter, pinsFooter {
                VStack(spacing: WrTheme.Space.s100) {
                    footer
                }
                .padding(.horizontal, Self.compactMargin)
                .padding(.top, WrTheme.Space.s150)
                .padding(.bottom, WrTheme.Space.s200)
                .frame(maxWidth: .infinity)
                .background(WrTheme.Colors.bgRaised)
            }
        }
        .background(WrTheme.Colors.bgRaised.ignoresSafeArea())
        #if os(iOS)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { note in
            if !isKeyboardShown {
                let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect
                let keyboard = max(0, (frame?.height ?? 0) - restingBottomInset)
                // What must fit is the step down to its main action (Sign in), not the links
                // under it, which may stay under the keyboard.
                let needed = anchorBox.bottom.map { $0 + WrTheme.Space.s200 } ?? contentHeight
                isCrowdedByKeyboard = needed > restingHeight - keyboard
            }
            isKeyboardShown = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            isKeyboardShown = false
            isCrowdedByKeyboard = false
        }
        #endif
    }

    private var crowdedByKeyboard: Bool {
        #if os(iOS)
        isKeyboardShown && isCrowdedByKeyboard
        #else
        false
        #endif
    }

    private var pinsFooter: Bool {
        #if os(iOS)
        isKeyboardShown
        #else
        true
        #endif
    }

    private static var compactMargin: CGFloat { WrTheme.Space.s200 + WrTheme.Space.s50 }
}

/// Marks the main action of an onboarding step that sits in its content, so the phone keeps it
/// in sight above the keyboard (see `WrOnboardingScreen`).
public enum WrKeyboardAnchor {
    public static let id = "wr.keyboardAnchor"
    static let space = "wr.onboardingStep"
}

/// The bottom of the step's main action, measured while the keyboard is down.
public final class WrKeyboardAnchorBox: @unchecked Sendable {
    var bottom: CGFloat?
}

public extension View {
    func wrKeyboardAnchor() -> some View {
        modifier(KeyboardAnchor())
    }

    /// Leaves out a decoration of an onboarding step (the logo) while the keyboard is up and the
    /// step doesn't fit above it (iPhone SE), so the fields and the main action get the room
    /// instead of scrolling the logo under the bar. Larger phones keep it.
    func wrHiddenWhenCrowdedByKeyboard() -> some View {
        modifier(HiddenWhenCrowdedByKeyboard())
    }
}

private struct KeyboardAnchor: ViewModifier {
    @Environment(\.wrKeyboardAnchorBox) private var box

    func body(content: Content) -> some View {
        content
            .id(WrKeyboardAnchor.id)
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.frame(in: .named(WrKeyboardAnchor.space)).maxY
            } action: { bottom in
                box?.bottom = bottom
            }
    }
}

private struct HiddenWhenCrowdedByKeyboard: ViewModifier {
    @Environment(\.wrOnboardingCrowdedByKeyboard) private var isCrowded

    func body(content: Content) -> some View {
        if !isCrowded {
            content
        }
    }
}

/// The empty part of an onboarding step: a tap there puts the keyboard away, like tapping
/// outside a form in the system's own screens. It sits behind the fields, which keep their taps.
private struct KeyboardDismissArea: View {
    var body: some View {
        #if os(iOS)
        Color.clear
            .contentShape(Rectangle())
            .onTapGesture { WrKeyboard.dismiss() }
        #else
        Color.clear
        #endif
    }
}

private extension View {
    /// The keyboard goes away as soon as the step is dragged, even when it is short enough not
    /// to scroll (it still bounces, so the drag registers).
    @ViewBuilder
    func keyboardDismissing() -> some View {
        #if os(iOS)
        scrollDismissesKeyboard(.immediately)
            .scrollBounceBehavior(.always, axes: .vertical)
        #else
        self
        #endif
    }
}

/// Puts the keyboard away, whichever field has it.
public enum WrKeyboard {
    @MainActor
    public static func dismiss() {
        #if canImport(UIKit)
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        #endif
    }
}

public extension WrOnboardingScreen where Footer == EmptyView {
    init(
        width: CGFloat = 520,
        back: (title: LocalizedStringKey, action: () -> Void)? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.init(width: width, back: back, content: content, footer: { EmptyView() })
    }
}
