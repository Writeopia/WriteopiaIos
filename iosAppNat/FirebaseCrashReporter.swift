#if os(iOS)
import FirebaseCore
import FirebaseCrashlytics
import Foundation
import WrSession

/// Firebase Crashlytics, linked on iOS only. The packages see the `CrashReporter` protocol.
final class FirebaseCrashReporter: CrashReporter {
    var isCollectionEnabled: Bool {
        get { Crashlytics.crashlytics().isCrashlyticsCollectionEnabled() }
        set { Crashlytics.crashlytics().setCrashlyticsCollectionEnabled(newValue) }
    }

    /// `GoogleService-Info.plist` isn't in the repository; `configure` would crash without it.
    /// Debug builds don't send reports, like on Android.
    func start() -> Bool {
        #if DEBUG
        return false
        #else
        guard Bundle.main.url(forResource: "GoogleService-Info", withExtension: "plist") != nil else { return false }
        FirebaseApp.configure()
        return true
        #endif
    }

    func discardUnsentReports(onDiscarded: @escaping @MainActor () -> Void) {
        // Crashlytics only takes the deletion as the answer for the old reports once it is waiting
        // for one, which is when this check completes.
        Crashlytics.crashlytics().checkForUnsentReports { _ in
            Task { @MainActor in
                Crashlytics.crashlytics().deleteUnsentReports()
                onDiscarded()
            }
        }
    }
}
#endif
