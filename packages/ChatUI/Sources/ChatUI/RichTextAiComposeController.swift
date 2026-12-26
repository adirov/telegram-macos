import AppAnalytics
import Foundation
import InputDataUI
import LoomCore
import LoomTelegramAPI
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend

public final class RichMessageDraft: LoomScreenLibrary, LoomPageBackend {
    let page = Atomic<(Int, InstantPage)?>(value: nil)
    let origin: AnalyticsContext
    private let context: any AccountContextProtocol
    private var cache = RichTextPreviewLayoutCache<Int>()

    init(_ context: any AccountContextProtocol, _ inherited: AnalyticsContext?) {
        self.context = context
        origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: inherited ?? Analytics.shared.unresolvedContext())
        cache.account = context
    }

    public func observe(_ read: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        guard case let .composeRich(payload, edited) = read.fields else { return nil }
        if edited { origin.scope?.exclude() }
        guard case let .record(request) = payload, let id = request["id"]?.asInt, let prompt = request["prompt"]?.asString else { return {} }
        _ = page.swap(nil)
        let ancestry = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: origin)
        let result = Signal<Value, NoError> { [context, page] subscriber in
            var received = false
            return (context.engine.messages.composeRichMessageWithAI(instantPage: nil, customPrompt: prompt) |> take(1) |> deliverOnMainQueue).start(next: { preview in
                received = true
                _ = page.swap((id, preview))
                subscriber.putNext(["id": .int(id), "hasPage": true])
            }, error: { subscriber.putNext(["id": .int(id), "error": .string(String(describing: $0))]) }, completed: {
                if !received { subscriber.putNext(["id": .int(id)]) }
            })
        }
        return ancestry.preservingPresentation(result).start(next: { emit(LoomAppDataUpdate($0)) }).dispose
    }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        screen.media = { [weak self] element, _ in
            guard let self, let slot = RichTextPreviewControl.slot(element) else { return nil }
            return RichTextPreviewControl(context: context, key: slot.id, inline: slot.inline) { [weak self] in self?.preview($0, $1) }
        }
        screen.mediaMeasure = { [weak self] element, width in
            guard let slot = RichTextPreviewControl.slot(element), let layout = self?.preview(slot.id, width) else { return nil }
            return CGSize(width: width, height: slot.inline == (layout.inlineHeight != nil) ? ceil(layout.height) : 0)
        }
    }

    public func attach(_ screen: LoomScreenController) {
        screen.analyticsContext = origin
        screen.hostModal?.analyticsContext = origin
    }

    private func preview(_ key: Int, _ width: CGFloat) -> RichTextPreviewLayout? {
        guard let (id, value) = page.with({ $0 }), key == id else { return nil }
        return cache.layout(key: key, width: width) { value }
    }
}
