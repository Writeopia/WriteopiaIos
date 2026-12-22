import Foundation
import Testing
import WrModels
import WrNetwork
import WrStorage
@testable import WrPresentations

private let contentJSON =
    #"{"slides":[{"id":"s1","fields":[{"key":"title","text":"Create your fight club!"},{"key":"point1","text":"Every Friday at 15:00!"}]},{"id":"s2","fields":[{"key":"title","text":"Rules"}]}]}"#

private let presentationJSON =
    #"{"id":"p1","documentId":"d1","folderId":"f1","title":"Sky","url":"https://pages.test/p1","sizeBytes":1,"createdAt":1,"updatedAt":3}"#

@Suite struct WebPresentationContentTests {
    private func api(_ transport: ScriptedTransport) -> WebPresentationsAPI {
        let client = APIClient(transport: transport, tokenStore: InMemoryTokenStore(accessToken: "a"), baseURL: URL(string: "https://x.io")!)
        return WebPresentationsAPI(client: client, workspaceId: "w1")
    }

    @Test func theContentDecodesInOrder() throws {
        let content = try JSONDecoder().decode(WebPresentationContent.self, from: Data(contentJSON.utf8))

        #expect(content.slides.map(\.id) == ["s1", "s2"])
        #expect(content.slides[0].fields.map(\.key) == ["title", "point1"])
        #expect(content.slides[0].fields[1].text == "Every Friday at 15:00!")
    }

    @Test func fieldsHaveReadableLabels() {
        #expect(WebPresentationField(key: "title", text: "").label == "Title")
        #expect(WebPresentationField(key: "point1", text: "").label == "Point 1")
        #expect(WebPresentationField(key: "sub_title", text: "").label == "Sub title")
        #expect(WebPresentationField(key: "callToAction", text: "").label == "Call to action")
    }

    @Test func readsTheTextsOfAnEditablePresentation() async throws {
        let transport = ScriptedTransport([.json(200, #"{"editable":true,"content":\#(contentJSON)}"#)])

        let content = try await api(transport).content(id: "p1")

        #expect(content?.slides.count == 2)
        #expect(transport.requests.first?.url?.path == "/api/docs/workspace/w1/web-presentation/p1/content")
        #expect(transport.requests.first?.httpMethod == "GET")
    }

    @Test func aPageWithoutContentIsNotEditable() async throws {
        let transport = ScriptedTransport([.json(200, #"{"editable":false}"#)])

        #expect(try await api(transport).content(id: "p1") == nil)
    }

    @Test func aPresentationGoneIsSaidSo() async {
        let transport = ScriptedTransport([.json(404, "")])

        await #expect(throws: WebPresentationError("The presentation was not found. It may have been deleted.")) {
            try await api(transport).content(id: "p1")
        }
    }

    private func card(url: String) -> WebPresentation {
        WebPresentation(id: "p1", documentId: "d1", title: "Sky", url: url, updatedAt: 1)
    }

    @Test(arguments: ["", "https://pages.test/p1"])
    func aPresentationOpensWhereTheBackendSaysEvenWithAPublicLinkKeptHere(kept: String) async throws {
        let transport = ScriptedTransport([.json(200, #"{"url":"https://signed.test/p1?key=1"}"#)])

        #expect(try await api(transport).link(for: card(url: kept)) == "https://signed.test/p1?key=1")
        #expect(transport.requests.first?.url?.path == "/api/docs/workspace/w1/web-presentation/p1/link")
    }

    @Test func thePublicLinkKeptHereOpensOnlyWhenTheBackendDoesNotAnswer() async throws {
        let shown = card(url: "https://pages.test/p1")

        #expect(try await api(ScriptedTransport([.json(502, "")])).link(for: shown) == "https://pages.test/p1")
        await #expect(throws: (any Error).self) {
            try await api(ScriptedTransport([.json(502, "")])).link(for: card(url: ""))
        }
        await #expect(throws: WebPresentationError("The presentation was not found. It may have been deleted.")) {
            try await api(ScriptedTransport([.json(404, "")])).link(for: shown)
        }
    }

    @Test func publishingSendsOnlyTheFlag() async throws {
        let transport = ScriptedTransport([.json(200, #"{"presentation":\#(presentationJSON)}"#)])

        let presentation = try await api(transport).setPublished(id: "p1", published: true)

        #expect(presentation.isPublished)
        #expect(transport.requests.first?.httpMethod == "PUT")
        #expect(transport.requests.first?.url?.path == "/api/docs/workspace/w1/web-presentation/p1")
        #expect(transport.requests.first?.httpBody.map { String(decoding: $0, as: UTF8.self) } == #"{"published":true}"#)
    }

    @Test func sharingSendsTheEmailAndAnswersWhoMayOpenIt() async throws {
        let json = #"{"visibility":"workspace","link":"https://app.test/p1","people":[{"id":"a1","email":"bob@example.com","createdAt":1}]}"#
        let transport = ScriptedTransport([.json(200, json), .json(200, json)])
        let api = api(transport)

        let access = try await api.share(id: "p1", email: "bob@example.com")
        _ = try await api.removeAccess(id: "p1", personId: "a1")

        #expect(!access.isPublic)
        #expect(access.people == [ItemAccess.Person(id: "a1", email: "bob@example.com")])
        #expect(transport.requests.map(\.httpMethod) == ["POST", "DELETE"])
        #expect(transport.requests.map { $0.url?.path } == [
            "/api/docs/workspace/w1/web-presentation/p1/access",
            "/api/docs/workspace/w1/web-presentation/p1/access/a1",
        ])
        #expect(transport.requests[0].httpBody.map { String(decoding: $0, as: UTF8.self) } == #"{"email":"bob@example.com"}"#)
    }

    @Test func aRefusedEmailSaysWhy() async {
        let transport = ScriptedTransport([.json(400, #"{"error":"Enter a valid email address."}"#)])

        await #expect(throws: WebPresentationError("Enter a valid email address.")) {
            try await api(transport).share(id: "p1", email: "bob")
        }
    }

    @Test func updatesTheTextsAndAnswersThePresentation() async throws {
        let transport = ScriptedTransport([.json(200, #"{"editable":true,"content":\#(contentJSON),"presentation":\#(presentationJSON)}"#)])
        var content = try JSONDecoder().decode(WebPresentationContent.self, from: Data(contentJSON.utf8))
        content.slides[0].fields[0].text = "Start your club"

        let presentation = try await api(transport).updateContent(id: "p1", content: content)

        #expect(presentation.updatedAt == 3)
        let request = try #require(transport.requests.first)
        #expect(request.httpMethod == "PUT")
        let body = try JSONDecoder().decode([String: WebPresentationContent].self, from: try #require(request.httpBody))
        #expect(body["content"]?.slides[0].fields[0].text == "Start your club")
    }

    @Test func theBackendsReasonIsShownAsIs() async {
        let transport = ScriptedTransport([.json(400, #"{"error":"The slides of the presentation changed."}"#)])

        await #expect(throws: WebPresentationError("The slides of the presentation changed.")) {
            try await api(transport).updateContent(id: "p1", content: WebPresentationContent(slides: []))
        }
    }
}
