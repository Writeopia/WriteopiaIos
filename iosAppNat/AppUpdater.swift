#if DIRECT_DISTRIBUTION
import Combine
import Sparkle
import SwiftUI

/// Updates of the Mac build published outside the App Store (target `WriteopiaDirect`), with
/// Sparkle: it reads the appcast of `SUFeedURL` (writeopia.io/apps-download/mac, a GCP bucket), checks each update's EdDSA
/// signature against `SUPublicEDKey` and installs it through its sandboxed installer service.
/// The App Store build has no Sparkle: the App Store updates it.
///
/// A build without the public key (`SPARKLE_PUBLIC_ED_KEY` left empty, a local build) never
/// starts the updater, and "Check for Updates…" stays disabled.
@MainActor
final class AppUpdater: ObservableObject {
    @Published private(set) var canCheckForUpdates = false
    private let controller: SPUStandardUpdaterController?

    init(bundle: Bundle = .main) {
        let key = (bundle.object(forInfoDictionaryKey: "SUPublicEDKey") as? String)?
            .trimmingCharacters(in: .whitespaces) ?? ""
        guard !key.isEmpty else {
            controller = nil
            return
        }
        let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        self.controller = controller
        controller.updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheckForUpdates)
    }

    func checkForUpdates() {
        controller?.checkForUpdates(nil)
    }
}

/// "Check for Updates…" in the app menu, below "About Writeopia".
struct UpdateCommands: Commands {
    let updater: AppUpdater

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            CheckForUpdatesButton(updater: updater)
        }
    }
}

private struct CheckForUpdatesButton: View {
    @ObservedObject var updater: AppUpdater

    var body: some View {
        Button("Check for Updates…") { updater.checkForUpdates() }
            .disabled(!updater.canCheckForUpdates)
    }
}
#endif
