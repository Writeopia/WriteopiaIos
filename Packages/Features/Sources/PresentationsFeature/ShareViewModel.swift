import Foundation
import Observation
import WrModels
import WrNetwork
import WrPresentations

/// Who can open one item, read and changed by the share sheet. `ShareDialog.kt` in the Compose app.
@Observable
package final class ShareViewModel: Identifiable {
    package let title: String
    package private(set) var access: ItemAccess?
    package private(set) var isWorking = false
    package private(set) var error: String?
    package var email = ""

    @ObservationIgnored private let presentationId: String
    @ObservationIgnored private let api: WebPresentationSharing

    package init(presentation: WebPresentation, api: WebPresentationSharing) {
        title = presentation.title
        presentationId = presentation.id
        self.api = api
    }

    package func load() async {
        await run { try await $0.access(id: $1) }
    }

    /// Shares it with the person of `email`, who gets an invitation.
    package func invite() async {
        let address = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.isEmpty else { return }
        if await run({ try await $0.share(id: $1, email: address) }) { email = "" }
    }

    package func remove(_ person: ItemAccess.Person) async {
        await run { try await $0.removeAccess(id: $1, personId: person.id) }
    }

    package func setPublic(_ isPublic: Bool) async {
        guard let access, access.isPublic != isPublic else { return }
        await run {
            _ = try await $0.setPublished(id: $1, published: isPublic)
            // The link changes with it.
            return try await $0.access(id: $1)
        }
    }

    /// One request at a time, so an older answer can't be shown over a newer one.
    @discardableResult
    private func run(_ request: @MainActor (WebPresentationSharing, String) async throws -> ItemAccess) async -> Bool {
        guard !isWorking else { return false }
        isWorking = true
        error = nil
        defer { isWorking = false }
        do {
            access = try await request(api, presentationId)
            return true
        } catch {
            if !(error is CancellationError) {
                self.error = (error as? WebPresentationError)?.message ?? error.userMessage
            }
            return false
        }
    }
}
