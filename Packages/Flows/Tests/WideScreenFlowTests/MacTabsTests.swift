#if os(macOS)
import Foundation
import Testing
import WrNavigation
@testable import WideScreenFlow

@Suite struct MacTabsTests {
    @Test func startsWithOneTabAtTheRoot() {
        let tabs = MacTabs()

        #expect(tabs.tabs.count == 1)
        #expect(tabs.active.id == tabs.tabs[0].id)
        #expect(tabs.active.pendingPlace == nil)
        #expect(tabs.active.title == "Home")
        #expect(tabs.active.symbol == "house")
    }

    @Test func opensANewTabRightAfterTheActiveOneAndShowsIt() {
        let tabs = MacTabs()
        let first = tabs.active
        let second = tabs.open(.favorites)
        tabs.activate(first.id)
        let third = tabs.open(.graph)

        #expect(tabs.tabs.map(\.id) == [first.id, third.id, second.id])
        #expect(tabs.activeId == third.id)
    }

    @Test func aNewTabIsNamedAfterItsPlaceBeforeItGoesThere() {
        let tabs = MacTabs()

        let document = tabs.open(.document(id: "d1", title: "Roadmap"))
        #expect(document.title == "Roadmap")
        #expect(document.symbol == "doc.text")

        let untitled = tabs.open(.document(id: "d2", title: ""))
        #expect(untitled.title == "Untitled")

        #expect(tabs.open(.folder(id: "f1")).symbol == "folder")
        #expect(tabs.open(.favorites).symbol == "star")
    }

    @Test func searchAndSettingsNameTheTabWhateverItsPlace() {
        let tab = MacTabs().open(.document(id: "d1", title: "Roadmap"))

        tab.selection = .search
        #expect(tab.title == "Search")
        #expect(tab.symbol == "magnifyingglass")

        tab.selection = .settings
        #expect(tab.title == "Settings")
        #expect(tab.symbol == "gearshape")
    }

    @Test func closingTheActiveTabShowsItsRightNeighbourElseItsLeftOne() {
        let tabs = MacTabs()
        let first = tabs.active
        let second = tabs.open(.favorites)
        let third = tabs.open(.graph)

        tabs.activate(second.id)
        tabs.close(second.id)
        #expect(tabs.activeId == third.id)

        tabs.close(third.id)
        #expect(tabs.activeId == first.id)
        #expect(tabs.tabs.map(\.id) == [first.id])
    }

    @Test func closingAnotherTabKeepsTheActiveOne() {
        let tabs = MacTabs()
        let first = tabs.active
        let second = tabs.open(.favorites)

        tabs.close(first.id)

        #expect(tabs.activeId == second.id)
        #expect(tabs.tabs.map(\.id) == [second.id])
    }

    @Test func closingTheLastTabLeavesANewOneAtTheRoot() {
        let tabs = MacTabs()
        let only = tabs.open(.favorites)
        tabs.close(tabs.tabs[0].id)

        tabs.close(only.id)

        #expect(tabs.tabs.count == 1)
        #expect(tabs.active.id != only.id)
        #expect(tabs.active.pendingPlace == nil)
    }

    @Test func movesATabToWhereAnotherIs() {
        let tabs = MacTabs()
        let first = tabs.active
        let second = tabs.open(.favorites)
        let third = tabs.open(.graph)

        tabs.move(third.id, to: first.id)
        #expect(tabs.tabs.map(\.id) == [third.id, first.id, second.id])

        tabs.move(third.id, to: second.id)
        #expect(tabs.tabs.map(\.id) == [first.id, second.id, third.id])
    }

    @Test func nextAndPreviousGoRoundTheStrip() {
        let tabs = MacTabs()
        let first = tabs.active
        let second = tabs.open(.favorites)

        tabs.showNext()
        #expect(tabs.activeId == first.id)
        tabs.showPrevious()
        #expect(tabs.activeId == second.id)
    }

    @Test func ignoresIdsOfTabsItDoesntHave() {
        let tabs = MacTabs()
        let first = tabs.active
        tabs.open(.favorites)

        tabs.activate(first.id)
        tabs.activate(UUID())
        tabs.close(UUID())
        tabs.move(UUID(), to: first.id)

        #expect(tabs.activeId == first.id)
        #expect(tabs.tabs.count == 2)
    }

    // MARK: - Saving

    @Test func savesNothingWithoutAWorkspace() {
        #expect(MacTabs().stored(workspaceId: nil) == nil)
    }

    @Test func savesThePlaceOfEachTabAndTheActiveOne() {
        let tabs = MacTabs()
        tabs.open(.document(id: "d1", title: "Roadmap"))
        tabs.open(.favorites)
        tabs.showNext()

        let stored = tabs.stored(workspaceId: "w1")

        #expect(stored == StoredTabs(workspaceId: "w1", places: [nil, .document(id: "d1", title: "Roadmap"), .favorites], active: 0))
    }

    @Test func restoresTheTabsSavedInThisWorkspace() {
        let saved = StoredTabs(workspaceId: "w1", places: [.folder(id: "f1"), nil, .graph], active: 2)
        let tabs = MacTabs()

        tabs.restore(saved, workspaceId: "w1")

        #expect(tabs.tabs.map(\.pendingPlace) == [.folder(id: "f1"), nil, .graph])
        #expect(tabs.activeIndex == 2)
        #expect(tabs.stored(workspaceId: "w1") == saved)
    }

    @Test func ignoresTabsSavedInAnotherWorkspaceOrNoneAtAll() {
        let tabs = MacTabs()
        let first = tabs.active

        tabs.restore(StoredTabs(workspaceId: "w1", places: [.graph], active: 0), workspaceId: "w2")
        tabs.restore(StoredTabs(workspaceId: "w1", places: [], active: 0), workspaceId: "w1")

        #expect(tabs.tabs.map(\.id) == [first.id])
    }

    @Test func keepsTheActiveIndexInsideTheStrip() {
        let tabs = MacTabs()

        tabs.restore(StoredTabs(workspaceId: "w1", places: [nil, .graph], active: 9), workspaceId: "w1")
        #expect(tabs.activeIndex == 1)

        tabs.restore(StoredTabs(workspaceId: "w1", places: [nil, .graph], active: -3), workspaceId: "w1")
        #expect(tabs.activeIndex == 0)
    }
}

@Suite struct StoredTabsTests {
    @Test func comesBackFromItsJson() throws {
        let stored = StoredTabs(workspaceId: "w1", places: [nil, .document(id: "d1", title: "Roadmap"), .folder(id: "f1")], active: 1)

        let json = try #require(stored.json)

        #expect(StoredTabs(json: json) == stored)
    }

    @Test func isNilForJsonItCantRead() {
        #expect(StoredTabs(json: "") == nil)
        #expect(StoredTabs(json: "{\"places\": []}") == nil)
    }

    @Test func readsThePlaceAWindowSavedWhenItWasASingleTab() {
        let legacy = #"{"workspaceId":"w1","place":{"folder":{"id":"f1"}}}"#

        #expect(StoredTabs(legacyJson: legacy) == StoredTabs(workspaceId: "w1", places: [.folder(id: "f1")], active: 0))
        #expect(StoredTabs(legacyJson: "not json") == nil)
    }
}
#endif
