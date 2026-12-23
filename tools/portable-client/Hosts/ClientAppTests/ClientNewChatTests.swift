@testable import ClientApp
import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientNewChatTests: XCTestCase {
    private func start() throws -> SampleApp {
        let sample = try SampleApp(self)
        try sample.tap("settings-close")
        try sample.open("new-chat", "New Chat")
        try sample.settle("contacts") { sample.shows("contacts") }
        return sample
    }

    private func names(_ sample: SampleApp) -> [String] { sample.page?.value("directory").fields?["items"]?.asList?.compactMap { $0.fields?["title"]?.asString }.sorted() ?? [] }

    private func opened(_ sample: SampleApp, _ title: String) throws {
        try sample.settle("chat \(title)") { sample.app.window?.value("chat").fields?["title"]?.asString == title && sample.page == nil && sample.sheet.isEmpty }
    }

    private func peer(_ sample: SampleApp, _ title: String) throws -> Peer {
        try XCTUnwrap(first(sample.account.postbox.transaction { transaction in
            (3001 ..< 3010).flatMap { [SamplePeers.id($0, Namespaces.Peer.CloudGroup), SamplePeers.id($0, Namespaces.Peer.CloudChannel)] }.compactMap(transaction.getPeer).first { $0.debugDisplayTitle == title }
        }) ?? nil)
    }

    private func pick(_ sample: SampleApp, _ people: Int64...) throws {
        try sample.tap("new-group")
        try sample.settle("people") { sample.sheet == "Select Users" && sample.app.screens["modal"]?.value("list").fields?["items"]?.asList?.count == 7 }
        for person in people { sample.app.screens["modal"]?.send("togglePeer", [.string(String(SamplePeers.id(person).toInt64()))]) }
        try sample.tap("modal-primary")
        try sample.settle("group") { sample.title == "New Group" && sample.sheet.isEmpty }
    }

    private func write(_ sample: SampleApp, _ field: String, _ text: String) throws {
        try sample.tap(field)
        sample.type(text)
        sample.draw(2)
    }

    func testAContactWithoutAChatIsFoundAndOpened() throws {
        let sample = try start()
        XCTAssertEqual(names(sample), ["Ada Park", "Iris Vale", "Jonas Weber", "Mira Lindqvist", "Noor Haddad", "Oskar Holm", "Tomas Berg"])
        try write(sample, "search", "iri")
        try sample.settle("one contact") { self.names(sample) == ["Iris Vale"] }
        XCTAssertFalse(sample.shows("new-group"))
        try sample.tap(String(SamplePeers.id(2001).toInt64()), in: "contacts")
        try opened(sample, "Iris Vale")
    }

    func testASearchWithoutResultsSaysSo() throws {
        let sample = try start()
        try write(sample, "search", "zzz")
        try sample.settle("nothing") { sample.shows("No Results") }
        XCTAssertFalse(sample.shows("contacts"))
    }

    func testANewContactOpensItsChatAndAnUnknownNumberIsExplained() throws {
        let sample = try start()
        try sample.tap("new-contact")
        try sample.settle("form") { sample.sheet == "Add Contact" && sample.shows("firstName") }
        try write(sample, "firstName", "Lena")
        try write(sample, "phone", "4915550000000")
        try sample.tap("modal-primary")
        try sample.settle("reason") { sample.app.screens["modal"]?.value("phoneError") == "Contacts.PhoneNumber.NotRegistred" }
        XCTAssertEqual(sample.app.screens["modal"]?.value("saving"), false)
        sample.app.screens["modal"]?.show(["phone": "15550100177"])
        sample.draw(2)
        try sample.tap("modal-primary")
        try opened(sample, "Lena")
    }

    func testAGroupIsCreatedWithItsMembersAndOpened() throws {
        let sample = try start()
        try pick(sample, 2, 2001)
        try sample.settle("name of the members") { sample.page?.value("name") == "Alex & Mira, Iris" }
        sample.page?.show(["name": "Kite Repairs"])
        sample.draw(2)
        try sample.act("Create")
        try opened(sample, "Kite Repairs")
        XCTAssertEqual((try peer(sample, "Kite Repairs") as? TelegramGroup)?.participantCount, 3)
        XCTAssertEqual(sample.dialog, "")
    }

    func testAPersonWhoRefusesInvitationsIsNamedAfterwards() throws {
        let sample = try start()
        try pick(sample, 3, 6)
        sample.page?.show(["name": "Two Friends"])
        sample.draw(2)
        try sample.act("Create")
        try sample.settle("notice") { sample.dialog.hasPrefix("Oskar Holm restricts adding them to groups") }
        try sample.tap("dialog-ok")
        try opened(sample, "Two Friends")
        XCTAssertEqual((try peer(sample, "Two Friends") as? TelegramGroup)?.participantCount, 2)
    }

    func testAGroupOfRefusingPeopleIsNotCreated() throws {
        let sample = try start()
        try pick(sample, 6)
        sample.page?.show(["name": "Nobody"])
        sample.draw(2)
        try sample.act("Create")
        try sample.settle("reason") { sample.dialog == "Sorry, you can't create a group with these users due to their privacy settings." }
        XCTAssertEqual(sample.title, "New Group")
        XCTAssertEqual(sample.page?.value("creating"), false)
    }

    private func channel(_ sample: SampleApp, _ title: String) throws {
        try sample.open("new-channel", "New Channel")
        sample.page?.show(["name": .string(title), "about": "Every cloud has a name"])
        sample.draw(2)
        try sample.act("Next")
        try sample.settle("access") { sample.page?.value("data").fields?["kind"] == "broadcast" }
    }

    func testAPrivateChannelIsCreatedAndOpened() throws {
        let sample = try start()
        try channel(sample, "Fog Notes")
        XCTAssertEqual(sample.page?.value("data").fields?["link"]?.fields?["url"], "https://t.me/+sample-3001")
        try sample.act("Done")
        try opened(sample, "Fog Notes")
        XCTAssertNil(try peer(sample, "Fog Notes").addressName)
    }

    func testAPublicChannelGetsItsLink() throws {
        let sample = try start()
        try channel(sample, "Fog Notes")
        sample.page?.send("open", ["public"])
        sample.page?.send("typed", ["fog_notes_sample"])
        try sample.settle("free link") { sample.page?.value("bar").fields?["enabled"]?.isTruthy == true && sample.page?.value("rawCheck").fields?["availability"] == "available" }
        try sample.act("Done")
        try opened(sample, "Fog Notes")
        XCTAssertEqual(try peer(sample, "Fog Notes").addressName, "fog_notes_sample")
    }

    func testBackFromTheLinkDoesNotCreateTheChannelAgain() throws {
        let sample = try start()
        try channel(sample, "Fog Notes")
        try sample.back("New Chat")
        XCTAssertEqual(try peer(sample, "Fog Notes").debugDisplayTitle, "Fog Notes")
    }
}
