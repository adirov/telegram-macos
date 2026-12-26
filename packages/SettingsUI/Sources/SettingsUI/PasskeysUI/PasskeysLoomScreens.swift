import InputDataUI
import LoomCore
import LoomTelegramAPI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend

final class PasskeyList: LoomBoundLibrary, LoomPageBackend {
    private let context: any AccountContextProtocol, items: [TelegramPasskey]

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context else { return nil }
        (self.context, items) = (context, arguments.native("passkeys") ?? [])
    }

    func observe(_ read: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        func row(_ key: TelegramPasskey) -> Value { LoomAppData.passkeyRow(id: key.id, name: key.name, date: key.date, emojiId: key.emojiId) }
        if read.operation == .passkeys { emit(LoomAppDataUpdate(.list(items.map(row)))) }
        guard case let .createPasskey(attempt) = read.fields else { return read.operation == .passkeys ? {} : nil }
        guard attempt > 0 else { return {} }
        var settled = false
        func finish(_ status: String, _ key: TelegramPasskey? = nil) {
            guard !settled else { return }
            settled = true
            emit(LoomAppDataUpdate(LoomAppData.passkeyResult(attempt: attempt, status: status, passkey: key.map(row) ?? .null)))
        }
        let auth = context.engine.auth, screen = call.ownerScreen
        let registration = auth.requestPasskeyRegistration() |> take(1) |> deliverOnMainQueue
            |> mapToSignal { [weak screen] options -> Signal<PasskeyAuthorization.Outcome, NoError> in
                guard let options, let window = screen?.window else { return .single(.failed) }
                return PasskeyAuthorization.authorize(options, in: window)
            }
            |> deliverOnMainQueue |> mapToSignal { result -> Signal<TelegramPasskey?, NoError> in
                switch result {
                case let .authorized(id, clientData, attestation):
                    return auth.requestCreatePasskey(id: id, clientData: clientData, attestationObject: attestation) |> take(1)
                case .cancelled: finish("cancelled"); return .complete()
                case .failed: return .complete()
                }
            }
        let disposable = (registration |> deliverOnMainQueue).start(next: { finish($0 == nil ? "failed" : "created", $0) }, completed: { finish("failed") })
        return { settled = true; disposable.dispose() }
    }
}
