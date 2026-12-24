set -e
rm -rf .client; mkdir -p .client/Sources/ClientSession .client/Tests/ClientSessionTests
cp tools/portable-client/Hosts/ClientSessionTests/ClientStorageTests.swift .client/Tests/ClientSessionTests/
sed -e '/^import ClientPlatform$/d' -e '/^import Postbox$/d' -e '/^import TelegramCore$/d' tools/portable-client/Hosts/ClientSession/ClientStorage.swift > .client/Sources/ClientSession/ClientStorage.swift
cat > .client/Sources/ClientSession/Stubs.swift <<'S'
import Foundation
struct ClientSessionError: Error { init(_ text: String) {} }
struct ValueBoxEncryptionParameters {
    struct Key { init?(data: Data) { guard data.count == 32 else { return nil } } }
    struct Salt { init?(data: Data) { guard data.count == 16 else { return nil } } }
    init(forceEncryptionIfNoSet: Bool, key: Key, salt: Salt) {}
}
func client_protect(_ data: [UInt8], _ count: Int32, _ result: inout [UInt8], _ capacity: Int32) -> Int32 { result.replaceSubrange(0 ..< data.count, with: data); return count }
func client_unprotect(_ data: [UInt8], _ count: Int32, _ result: inout [UInt8], _ capacity: Int32) -> Int32 { client_protect(data, count, &result, capacity) }
S
cat > .client/Package.swift <<'S'
// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "Client", dependencies: [.package(path: "../packages/PlatformServices")], targets: [
    .target(name: "ClientSession", dependencies: ["PlatformServices"]),
    .testTarget(name: "ClientSessionTests", dependencies: ["ClientSession", "PlatformServices"]),
])
S
