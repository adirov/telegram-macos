import LocalAuthentication
import XCTest
@testable import PasscodeCore
@testable import WalletContext

private final class Items: PasscodeStorage {
    var values: [String: Data] = [:]
    func read(_ account: String, context: LAContext?) throws -> Data? { self.values[account] }
    func write(_ data: Data, account: String, biometric: Bool) throws { self.values[account] = data }
    func remove(_ account: String) throws { self.values[account] = nil }
}

final class MakeWalletFixture: XCTestCase {
    func testMake() throws {
        PasscodeSession.setApplicationAvailable(true)
        let items = Items()
        let store = PasscodeCredentialStore(storage: items)
        _ = try store.setPasscode("made up ключ", kind: .alphanumeric, session: nil)
        let envelope = try WalletSecretEnvelope.encrypt(Data("made up words that are no phrase".utf8), vaultId: "wallet", access: store.verify("made up ключ", scope: .resource(namespace: "wallet")))
        for item in [items.values["credential"]!, items.values["device"]!, try JSONEncoder().encode(envelope)] { print("FIXTURE", item.base64EncodedString()) }
    }
}
