import Testing
@testable import PresentationsFeature
import WrModels
import WrPresentations

private final class FakeSharing: @MainActor WebPresentationSharing {
    var current = ItemAccess(visibility: "workspace", link: "https://app.test/p1", people: [])
    var error: Error?

    func setPublished(id: String, published: Bool) async throws -> WebPresentation {
        current.visibility = published ? "public" : "workspace"
        return WebPresentation(id: id, documentId: "d1", title: "Sky", url: published ? "https://pages.test/p1" : "", updatedAt: 1)
    }

    func access(id: String) async throws -> ItemAccess {
        if let error { throw error }
        return current
    }

    func share(id: String, email: String) async throws -> ItemAccess {
        if let error { throw error }
        current.people.append(ItemAccess.Person(id: "a-\(email)", email: email))
        return current
    }

    func removeAccess(id: String, personId: String) async throws -> ItemAccess {
        current.people.removeAll { $0.id == personId }
        return current
    }
}

@MainActor
@Suite struct ShareViewModelTests {
    private let api = FakeSharing()

    private func loaded() async -> ShareViewModel {
        let viewModel = ShareViewModel(
            presentation: WebPresentation(id: "p1", documentId: "d1", title: "Sky", url: "", updatedAt: 1), api: api
        )
        await viewModel.load()
        return viewModel
    }

    @Test func invitesAPersonAndTakesThemOut() async throws {
        let viewModel = await loaded()
        viewModel.email = " bob@example.com "
        await viewModel.invite()

        #expect(viewModel.email.isEmpty)
        let person = try #require(viewModel.access?.people.first)
        #expect(person.email == "bob@example.com")

        await viewModel.remove(person)
        #expect(viewModel.access?.people.isEmpty == true)
    }

    @Test func aRefusedEmailStaysToBeCorrected() async {
        let viewModel = await loaded()
        api.error = WebPresentationError("Enter a valid email address.")
        viewModel.email = "bob"
        await viewModel.invite()

        #expect(viewModel.error == "Enter a valid email address.")
        #expect(viewModel.email == "bob")
        #expect(viewModel.access != nil)
    }

    @Test func theVisibilityIsTheBackends() async {
        let viewModel = await loaded()
        await viewModel.setPublic(true)
        #expect(viewModel.access?.isPublic == true)
        await viewModel.setPublic(false)
        #expect(viewModel.access?.isPublic == false)
    }
}
