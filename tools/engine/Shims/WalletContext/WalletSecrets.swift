import Foundation
import PasscodeCore
import PlatformServices

extension WalletEngineStorageError {
    init(_ error: PlatformSecretsError) {
        switch error {
        case .unavailable:
            self = .keychainStatus(-25291)
        case .cancelled:
            self = .keychainStatus(-128)
        case .duplicate:
            self = .keychainStatus(-25299)
        case .failed:
            self = .keychainStatus(-1)
        }
    }
}

struct WalletSecrets {
    private let secrets: () -> PlatformSecrets

    init(secrets: @escaping () -> PlatformSecrets = { Platform.current.secrets }) {
        self.secrets = secrets
    }

    func contains(service: String, account: String) throws -> Bool {
        return try self.perform { try $0.accounts(service: service).contains(account) }
    }

    func read(service: String, account: String) throws -> Data? {
        return try self.perform { try $0.read(service: service, account: account) }
    }

    func write(_ data: Data, service: String, account: String) throws {
        try self.perform { secrets in
            let previous = try secrets.read(service: service, account: account)
            var failure = PlatformSecretsError.failed
            do {
                if try !secrets.replace(data, service: service, account: account) {
                    try secrets.add(data, service: service, account: account)
                }
            } catch let error as PlatformSecretsError where error == .failed || error == .unavailable {
                failure = error
            }
            let stored = try? secrets.read(service: service, account: account)
            guard stored != data else {
                return
            }
            if let previous, stored != previous {
                _ = try? secrets.replace(previous, service: service, account: account)
            }
            throw failure
        }
    }

    func remove(service: String, account: String) throws {
        try self.perform { try $0.remove(service: service, account: account) }
    }

    func removeAll(servicePrefix: String) throws {
        do {
            try self.secrets().removeAll(servicePrefix: servicePrefix)
        } catch let error as PlatformSecretsError {
            throw PasscodeError(error)
        }
    }

    private func perform<Value>(_ body: (PlatformSecrets) throws -> Value) throws -> Value {
        do {
            return try body(self.secrets())
        } catch let error as PlatformSecretsError {
            throw WalletEngineStorageError(error)
        }
    }
}
