import Foundation
import LocalAgent
import LoomCore
import XCTest
@testable import TelegramCoreBackend

final class AssistantRecordsTests: XCTestCase {
    private typealias Records = LoomAppDataAIAssistant

    func testAnAgentComesBackAsItWasSent() {
        let agent = LocalAgentCustomAgent(id: 7, name: "Cook", instructions: "Plan dinner", speed: "fast", created: Date(timeIntervalSince1970: 1_800_000_000),
                                          avatar: LocalAgentAvatar(emoji: "🍲", palette: 3, shape: 2), role: "Kitchen", routines: 4)
        XCTAssertEqual(Records.agentFrom(Records.agentValue(agent)), agent)
        XCTAssertNil(Records.agentFrom(["id": .int(7)]))
        XCTAssertNil(Records.avatarFrom(["emoji": .string(""), "palette": .int(3)]))
    }

    func testRoutinesComeBackAsTheyWereSent() {
        let next = Date(timeIntervalSince1970: 1_800_000_000)
        let routines: [LocalAgentRoutine] = [
            .automation(LocalAgentAutomation(id: 1, kind: .schedule, title: "News", instructions: "Sum up", everyMinutes: 60, paused: true, nextRun: next, lastResult: "Done", chatKey: "main", agent: 7)),
            .automation(LocalAgentAutomation(id: 2, kind: .watch, title: "Price", instructions: "Look", everyMinutes: 5, paused: false, nextRun: nil, lastResult: nil, chatKey: "")),
            .hook(LocalAgentHook(id: 3, event: "message", title: "Reply", instructions: "Answer", chats: [5, -1_000_000_000_001], paused: false, runs: 9, agent: nil, lastRun: next)),
            .hook(LocalAgentHook(id: 4, event: "message", title: "All", instructions: "Read", chats: nil, paused: true, runs: 0, agent: 7)),
        ]
        for routine in routines {
            XCTAssertEqual(Records.routineFrom(Records.routineValue(routine)), routine)
        }
        XCTAssertNil(Records.routineFrom(["id": .int(1), "kind": .string("unknown")]))
    }

    func testErrorsNameTheirKind() {
        XCTAssertEqual(Records.errorValue(.unavailable), ["kind": .string("unavailable")])
        XCTAssertEqual(Records.errorValue(.stopped), ["kind": .string("stopped")])
        XCTAssertEqual(Records.errorValue(.transport("closed")), ["kind": .string("transport"), "message": .string("closed")])
        XCTAssertEqual(Records.errorValue(.agent("busy")), ["kind": .string("agent"), "message": .string("busy")])
    }

    func testAMissingTaskAnswersWithItsError() {
        XCTAssertEqual(Records.taskReply(revision: .int(2), detail: nil, error: .stopped, now: 10),
                       ["revision": .int(2), "detail": .null, "error": ["kind": .string("stopped")]])
    }
}
