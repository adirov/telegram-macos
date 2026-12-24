import Postbox
import TelegramCore
@testable import TelegramEngineBackend
import XCTest

private func one(_ key: String, _ name: String?, _ extra: String = "") -> String { name.map { "chat.\(key)(\($0)\(extra))" } ?? "user.\(key)\(extra)" }

private func oldSingle(_ activity: PeerInputActivity, name: String?) -> (String, String) {
    switch activity {
    case .recordingVoice: return ("recording", one("RecordingAudio", name))
    case .uploadingFile: return ("uploading", one("SendingFile", name))
    case .uploadingVideo: return ("uploading", one("SendingVideo", name))
    case .uploadingPhoto: return ("uploading", one("SendingPhoto", name))
    case .choosingSticker: return ("choosingSticker", one("ChoosingSticker", name))
    case let .seeingEmojiInteraction(e): return ("choosingSticker", one("Enjoying", name, "," + e))
    case .recordingInstantVideo: return ("recording", one("RecordingVideo", name))
    case .playingGame: return ("text", one("PlayingGame", name))
    default: return ("text", one("Typing", name))
    }
}
private func multi(_ key: String) -> (String, Int) -> String { { "multi.\(key)(\($0),\($1))" } }

private func old(_ activities: (PeerId, [(Peer, PeerInputActivity)]), includesCompactTitle: Bool, displayTitle: (Peer) -> String, compactDisplayTitle: (Peer) -> String) -> [String?]? {
    guard !activities.1.isEmpty else { return nil }
    let firstActivity = activities.1[0].1
    if activities.1.count == 1 {
        let isDirect = activities.0.namespace == Namespaces.Peer.CloudUser || activities.0.namespace == Namespaces.Peer.SecretChat
        let (anim, text) = oldSingle(firstActivity, name: isDirect ? nil : compactDisplayTitle(activities.1[0].0))
        return [anim, text, nil, oldSingle(firstActivity, name: nil).1]
    }
    var anim = "text", fallback: PeerInputActivity = firstActivity
    let same: Bool = { if case .typingText = firstActivity { return false }; return activities.1.dropFirst().allSatisfy { $0.1 == firstActivity } }()
    let format: ((String, Int) -> String)?
    if same {
        switch firstActivity {
        case .recordingVoice: anim = "recording"; format = multi("RecordingAudio")
        case .uploadingFile: anim = "uploading"; format = multi("SendingFile")
        case .uploadingPhoto: anim = "uploading"; format = multi("SendingPhoto")
        case .uploadingVideo: anim = "uploading"; format = multi("SendingVideo")
        case .recordingInstantVideo: anim = "recording"; format = multi("RecordingVideo")
        case .choosingSticker: anim = "choosingSticker"; format = multi("ChoosingSticker")
        case .playingGame: format = multi("PlayingGame")
        default: fallback = .typingText; format = multi("Typing")
        }
    } else {
        fallback = .typingText; format = activities.1.count > 2 ? multi("Typing") : nil
    }
    let first = activities.1[0].0, others = activities.1.count - 1
    let text = format?(displayTitle(first), others) ?? activities.1.map { compactDisplayTitle($0.0) }.joined(separator: ", ")
    let compact = (includesCompactTitle && compactDisplayTitle(first) != displayTitle(first)) ? format?(compactDisplayTitle(first), others) : nil
    return [anim, text, compact, oldSingle(fallback, name: nil).1]
}

private func animation(_ kind: ChatActivityKind) -> String {
    switch kind {
    case .recordingVoice, .recordingInstantVideo: "recording"
    case .uploadingFile, .uploadingPhoto, .uploadingVideo: "uploading"
    case .choosingSticker, .seeingEmojiInteraction: "choosingSticker"
    case .playingGame, .typing: "text"
    }
}
private func key(_ kind: ChatActivityKind) -> (String, String) {
    switch kind {
    case .recordingVoice: ("RecordingAudio", "")
    case .uploadingFile: ("SendingFile", "")
    case .uploadingVideo: ("SendingVideo", "")
    case .uploadingPhoto: ("SendingPhoto", "")
    case .choosingSticker: ("ChoosingSticker", "")
    case let .seeingEmojiInteraction(e): ("Enjoying", "," + e)
    case .recordingInstantVideo: ("RecordingVideo", "")
    case .playingGame: ("PlayingGame", "")
    case .typing: ("Typing", "")
    }
}
private func text(_ value: ChatActivitySummary.Text) -> String {
    switch value {
    case let .one(kind, name): one(key(kind).0, name, key(kind).1)
    case let .several(kind, first, others): { if case .seeingEmojiInteraction = kind { multi("Typing")(first, others) } else { multi(key(kind).0)(first, others) } }()
    case let .names(names): names
    }
}

final class OldActivityComparisonTests: XCTestCase {
    func testRandomActivities() {
        var random = SystemRandomNumberGenerator()
        let kinds: [() -> PeerInputActivity] = [
            { .typingText }, { .uploadingFile(progress: .random(in: 0...1)) }, { .recordingVoice }, { .uploadingPhoto(progress: .random(in: 0...1)) }, { .uploadingVideo(progress: .random(in: 0...1)) },
            { .playingGame }, { .recordingInstantVideo }, { .uploadingInstantVideo(progress: 0) }, { .speakingInGroupCall(timestamp: 0) }, { .choosingSticker },
            { .interactingWithEmoji(emoticon: "a", messageId: MessageId(peerId: PeerId(1), namespace: 0, id: 1), interaction: nil) }, { .seeingEmojiInteraction(emoticon: ["a", "b"].randomElement()!) },
        ]
        let names: [String?] = [nil, "", "Anna", "Boris", " "]
        let full: (Peer) -> String = { [($0 as? TelegramUser)?.firstName, ($0 as? TelegramUser)?.lastName].compactMap { $0 }.joined(separator: " ") }
        let short: (Peer) -> String = { ($0 as? TelegramUser)?.firstName ?? "-" }
        let spaces = [Namespaces.Peer.CloudUser, Namespaces.Peer.SecretChat, Namespaces.Peer.CloudGroup, Namespaces.Peer.CloudChannel]
        var seen: [String: Int] = [:]
        for _ in 0..<300_000 {
            let same = Bool.random(using: &random) ? kinds.randomElement()!() : nil
            let list = (0..<Int.random(in: 0...4)).map { i in (PickerPeers.user(Int64(i + 1), names.randomElement()!, last: names.randomElement()!) as Peer, same ?? kinds.randomElement()!()) }
            let id = PickerPeers.id(5, spaces.randomElement()!), compact = Bool.random()
            let before = old((id, list), includesCompactTitle: compact, displayTitle: full, compactDisplayTitle: short)
            let after = ChatActivitySummary(list, in: id, includesCompactTitle: compact, title: full, compactTitle: short).map { s -> [String?] in
                let shown: ChatActivityKind = if case let .one(kind, _) = s.text { kind } else { s.fallback }
                return [animation(shown), text(s.text), s.compactTitle.map(text), text(.one(s.fallback, name: nil))]
            }
            guard before == after else { return XCTFail("\(list.map(\.1)) \(String(describing: before)) \(String(describing: after))") }
            seen["\(before?[0] ?? "none")/\(list.count)", default: 0] += 1
        }
        print("COMPARED 300000", seen)
    }
}
