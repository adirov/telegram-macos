import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomTools
import LoomUI
import XCTest

final class LiveLibrariesBuildTests: XCTestCase {
    func testEveryTelegramStubPathIsDebugOnly() throws {
        let checkout = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let files = [
            "packages/LoomTelegram/Sources/LoomTelegram/TelegramLibraries.swift",
            "Telegram-Mac/packages-integration/hooks/LoomUIInstall.swift",
            "Telegram-Mac/packages-integration/hooks/LoomDebugPreview.swift"
        ]
        var checked = 0
        for file in files {
            let lines = try String(contentsOf: checkout.appendingPathComponent(file), encoding: .utf8).replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
            for index in lines.indices where ["LoomLiveStubs", ".stubs", "registry(catalog", "repositoryPath = \"packages/LoomTelegram"].contains(where: { lines[index].contains($0) }) {
                checked += 1
                XCTAssertTrue(Self.isDebugOnly(lines, index), "\(file):\(index + 1) \(lines[index])")
            }
        }
        XCTAssertGreaterThanOrEqual(checked, 5)
    }

    static func isDebugOnly(_ lines: [String], _ target: Int) -> Bool {
        var stack: [Bool] = []
        for line in lines[..<target] {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("#if ") {
                stack.append(trimmed == "#if DEBUG")
            } else if trimmed.hasPrefix("#else") || trimmed.hasPrefix("#elseif") {
                if !stack.isEmpty { stack[stack.count - 1] = false }
            } else if trimmed.hasPrefix("#endif") {
                _ = stack.popLast()
            }
        }
        return stack.contains(true)
    }
}
