import SwiftUI

// Components of the v4 redesign. Each one matches a component of the Figma library (page
// "01 Components · v4") with the same name without the `Wr` prefix: `WrPill` is `v4/Pill`.
// They draw with `WrTheme` tokens only, so light and dark come from the appearance.

public extension EnvironmentValues {
    /// True inside screens already on the v4 redesign: the shared form pieces (`WrTextField`,
    /// `WrPrimaryButton`, `WrBackButton`, `WrScreenHeader`) switch to the v4 look.
    @Entry var wrUsesV4: Bool = false
    /// Whether the keyboard is up over a phone's onboarding step and leaves too little room for
    /// it, as on an iPhone SE (see `WrOnboardingScreen`).
    @Entry var wrOnboardingCrowdedByKeyboard: Bool = false
    /// Where a phone's onboarding step keeps the bottom of its main action (`wrKeyboardAnchor()`).
    @Entry var wrKeyboardAnchorBox: WrKeyboardAnchorBox? = nil
}

public extension View {
    /// Marks a screen as v4, see `EnvironmentValues.wrUsesV4`.
    func wrV4() -> some View {
        environment(\.wrUsesV4, true)
    }
}
