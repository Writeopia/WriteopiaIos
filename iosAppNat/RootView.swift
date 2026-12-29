import AuthFeature
import SwiftUI
#if os(macOS)
import WideScreenFlow
#else
import CompactFlow
#endif
import WrDesign
import WrSession
import WrTheme

/// Routes between the space choice, the auth flow and the main app based on the session phase.
struct RootView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Group {
            switch session.phase {
            case .spaceChoice:
                SpaceChoiceView(session: session)
            case .signedOut:
                AuthFlowView(session: session, dependencies: AppContainer(session: session).auth())
            case .emailConfirmation(let email):
                EmailConfirmationView(email: email, session: session, dependencies: AppContainer(session: session).auth())
            case .chooseWorkspace:
                ChooseWorkspaceView(session: session, dependencies: AppContainer(session: session).auth())
            case .paywall:
                PaywallView(session: session, dependencies: AppContainer(session: session).auth())
            case .syncingWorkspace:
                WorkspaceSyncView(session: session)
            case .offlineSetup(.localAi):
                LocalAiSetupView(session: session)
            case .offlineSetup(.localFolder):
                LocalFolderSetupView(session: session)
            case .ready:
                #if os(macOS)
                MacTabsView { AppContainer(session: session).wideScreen() }
                #else
                MainTabView { AppContainer(session: session).compact() }
                #endif
            }
        }
        .tint(WrTheme.Colors.accent)
        .animation(phaseAnimation, value: session.phase)
        .task { session.listenToAppStore() }
    }

    /// The crossfade between phases. On iOS it stays in dark mode, where it goes with the dark
    /// room of the space choice; in light mode the screens change without it, the standard way
    /// (M5). The Mac keeps it.
    private var phaseAnimation: Animation? {
        #if os(iOS)
        colorScheme == .dark ? .easeInOut(duration: 0.25) : nil
        #else
        .easeInOut(duration: 0.25)
        #endif
    }
}
