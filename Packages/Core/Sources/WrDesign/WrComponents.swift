import SwiftUI

// The app's components. Each one matches a component of the Figma library with the same name
// without the `Wr` prefix: `WrPill` is `Pill`.
// They draw with `WrTheme` tokens only, so light and dark come from the appearance.

public extension EnvironmentValues {
    /// Whether the keyboard is up over a phone's onboarding step and leaves too little room for
    /// it, as on an iPhone SE (see `WrOnboardingScreen`).
    @Entry var wrOnboardingCrowdedByKeyboard: Bool = false
    /// Where a phone's onboarding step keeps the bottom of its main action (`wrKeyboardAnchor()`).
    @Entry var wrKeyboardAnchorBox: WrKeyboardAnchorBox? = nil
}
