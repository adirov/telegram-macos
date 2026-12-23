@testable import ClientApp
import LoomCore
import Postbox
import TelegramCore
import XCTest

final class ClientCreationTests: XCTestCase {
    func testAGroupErrorKeepsItsMeaning() {
        XCTAssertEqual([.privacy, .tooMuchJoined, .serverProvided("Wait a day"), .generic, .restricted].map { ClientRefusal($0 as CreateGroupError) }, [.privacy, .limit, .message("Wait a day"), .unknown, .unknown])
        XCTAssertEqual([.tooMuchJoined, .serverProvided("Wait a day"), .generic, .restricted].map { ClientRefusal($0 as CreateChannelError) }, [.limit, .message("Wait a day"), .unknown, .unknown])
    }

    func testTheDocumentsGetTheErrorsTheyKnow() {
        XCTAssertEqual([.privacy, .limit, .unknown, .message("Wait a day")].map { (refusal: ClientRefusal) in refusal.answer() }, ["privacy", "limit", "failed", ["message": "Wait a day"]])
        XCTAssertEqual(ClientRefusal.limit.answer(limit: ["message": "Too many"]), ["message": "Too many"])
    }

    private func found(_ text: String) -> [PeerId] {
        let people = [ClientSample.user(1, "Mira Lindqvist", phone: "15550100145", username: "mira").peer, ClientSample.user(2, "Ada Park", username: "park_lane").peer, ClientSample.user(3, "Noor Haddad").peer]
        return ClientContacts.found(people.map { ClientContacts.Person(peer: $0, presence: nil) }, text) { peer in ["Mira Lindqvist", "Ada Park", "Noor Haddad"][Int(peer.id.id._internalGetInt64Value()) - 1] }.map(\.peer.id)
    }

    func testContactsAreFoundByTheStartOfANameAUsernameOrAPhoneNumber() {
        let ids = (1 ... 3).map { SamplePeers.id($0) }
        XCTAssertEqual(found("  "), ids)
        XCTAssertEqual(found("ADA"), [ids[1]])
        XCTAssertEqual(found("had"), [ids[2]])
        XCTAssertEqual(found("add"), [])
        XCTAssertEqual(found("@par"), [ids[1]])
        XCTAssertEqual(found("+1 555 010-01"), [ids[0]])
        XCTAssertEqual(found("55"), [])
        XCTAssertEqual(found("@"), [])
    }

    func testAContactIsOnlineUntilItsTime() {
        func presence(_ status: UserPresenceStatus) -> Value? {
            let person = ClientContacts.Person(peer: SamplePeers.user(1), presence: TelegramUserPresence(status: status, lastActivity: 70))
            return ClientContacts.record(person, title: "Person", avatar: "peer:1").fields?["presence"]
        }
        XCTAssertEqual(presence(.present(until: 90)), ["status": "online", "at": 90])
        XCTAssertEqual(presence(.recently(isHidden: false)), ["status": "recently", "at": 70])
        XCTAssertEqual(presence(.lastWeek(isHidden: false)), ["status": "lastWeek"])
        XCTAssertEqual(presence(.none), ["status": "longAgo"])
    }
}
