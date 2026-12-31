#if os(macOS)
import AppKit
import WideScreenFlow
#endif
import DocumentsFeature
import SwiftUI
import WrDesign
import WrSession
import WrBilling
import WrTheme

@main
struct WriteopiaNativeApp: App {
    @State private var session: AppSession

    #if os(iOS)
    /// Crash reports, only while a connected workspace is open: nothing is sent from the private
    /// space, nor before a space is chosen or after signing out.
    private let crashReports = CrashReportsGate(reporter: FirebaseCrashReporter())

    init() {
        let session = Self.makeSession()
        _session = State(initialValue: session)
        // Here and not only when the workspace changes, to catch a crash of the first screen.
        crashReports.setAllowed(session.onlineWorkspaceId != nil)
    }
    #else
    #if DIRECT_DISTRIBUTION
    /// Sparkle, in the build published outside the App Store.
    private let updater = AppUpdater()
    #endif

    init() {
        _session = State(initialValue: Self.makeSession())
        // The tabs come back at the next launch. The system setting "Close windows when quitting
        // an application" is on by default and would drop them; registered as a default, this
        // only applies until the person picks otherwise for the app.
        UserDefaults.standard.register(defaults: ["NSQuitAlwaysKeepsWindows": true])
        // The tabs are drawn by the app (`MacTabsView`), inside each window: no AppKit window
        // tabs, which take the whole width and would show over the space choice and the setup.
        NSWindow.allowsAutomaticWindowTabbing = false
    }
    #endif

    var body: some Scene {
        #if os(macOS)
        // Each window has tabs of its own (`MacTabsView`) once the app is ready.
        WindowGroup(id: MainWindow.id) {
            RootView()
                .environment(session)
                .colorTheme(session.colorTheme)
                .frame(minWidth: 900, minHeight: 600)
        }
        .defaultSize(width: 1100, height: 800)
        .commands {
            SidebarCommands()
            TabCommands()
            #if DIRECT_DISTRIBUTION
            UpdateCommands(updater: updater)
            #endif
        }
        #else
        WindowGroup {
            RootView()
                .environment(session)
                .colorTheme(session.colorTheme)
                .onChange(of: session.onlineWorkspaceId != nil) { _, isConnected in
                    crashReports.setAllowed(isConnected)
                }
        }
        #endif
    }

    /// The Mac app walks the first-run setup of the desktop app after choosing the private
    /// space (local AI, then the folder of the workspace). iPhone and iPad only set up the AI,
    /// which there is Apple Intelligence: no local server runs on them and the documents stay
    /// in the app's own folder.
    ///
    /// The Mac build published outside the App Store (`DIRECT_DISTRIBUTION`) sells the
    /// subscription with Stripe Checkout; every other build with the App Store.
    private static func makeSession() -> AppSession {
        #if os(macOS)
        AppSession(offlineSetupSteps: [.localAi, .localFolder], salesChannel: salesChannel)
        #else
        AppSession(offlineSetupSteps: [.localAi])
        #endif
    }

    private static var salesChannel: SalesChannel {
        #if DIRECT_DISTRIBUTION
        .stripe
        #else
        .appStore
        #endif
    }
}
