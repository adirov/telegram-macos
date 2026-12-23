import LoomAppKit
import XCTest
@testable import TelegramHelpers

final class QRCodeTests: XCTestCase {
    private func rows(_ code: Value) throws -> [[Bool]] {
        guard case let .record(record) = code else { return [] }
        return try XCTUnwrap(record["rows"]?.asList).map { row in (row.asList ?? []).map { $0 == .int(1) } }
    }

    private func dark(_ image: PlatformImage) throws -> [[Bool]] {
        let bytes = [UInt8](try XCTUnwrap(image.pixels(width: image.width, height: image.height, colorSpace: .sRGB)).premultipliedRGBA)
        return stride(from: 0, to: bytes.count, by: image.width * 4).map { row in
            stride(from: row, to: row + image.width * 4, by: 4).map { bytes[$0] < 128 && bytes[$0 + 3] > 128 }
        }
    }

    func testDrawnCodesKeepEveryModuleAroundTheShield() throws {
        for payload in ["tg://login?token=AQJ0ZWxlZ3JhbS1sb2dpbi10b2tlbg", "https://t.me/proxy?server=proxy.example.org&port=443&secret=" + String(repeating: "dd", count: 60)] {
            let expected = try rows(QRCode.matrix(payload, scale: 2)), count = expected.count - 2
            for side in [CGFloat(186), 256, 768] {
                let image = PlatformImage(try XCTUnwrap(QRCode.image(payload, ink: .black, paper: .white, emblem: nil, side: side, radius: 10, scale: 2)))
                XCTAssertEqual([image.width, image.height], [Int(side * 2), Int(side * 2)])
                let ink = try dark(image)
                let top = try XCTUnwrap(ink.firstIndex { $0.contains(true) }), bottom = try XCTUnwrap(ink.lastIndex { $0.contains(true) })
                let left = try XCTUnwrap(ink.compactMap { $0.firstIndex(of: true) }.min()), right = try XCTUnwrap(ink.compactMap { $0.lastIndex(of: true) }.max())
                XCTAssertEqual(bottom - top, right - left)
                XCTAssertGreaterThanOrEqual(min(top, left) * count, bottom - top + 1)
                let shield = Double(expected.count) * 0.15 + 1
                var wrong: [[Int]] = []
                for y in 0 ..< count {
                    for x in 0 ..< count where max(abs(x * 2 - count + 1), abs(y * 2 - count + 1)) > Int(shield * 2) {
                        let point = (x: left + (x * 2 + 1) * (right - left + 1) / (count * 2), y: top + (y * 2 + 1) * (bottom - top + 1) / (count * 2))
                        if ink[point.y][point.x] != expected[y + 1][x + 1] { wrong.append([x, y]) }
                    }
                }
                XCTAssertEqual(wrong, [], "\(side) \(payload)")
            }
        }
        XCTAssertNil(QRCode.image("Привет", ink: .black, paper: .white, emblem: nil, side: 256))
        XCTAssertNil(QRCode.image("", ink: .black, paper: .white, emblem: nil, side: 256))
    }

    func testMatrixKeepsItsSizeAndMargin() throws {
        for (payload, level, size) in [("a", "L", 23), ("https://t.me/telegram", "M", 27), ("ton://transfer/UQAREREREREREREREREREREREREREREREREREREREREREbvW", "Q", 43)] {
            guard case let .record(code) = QRCode.matrix(payload, level: level, scale: 2), case let .list(rows)? = code["rows"] else { return XCTFail(payload) }
            let blank = Value.list([Value](repeating: .int(0), count: size))
            XCTAssertEqual(code["size"], .int(size))
            XCTAssertEqual(code["scale"], .double(2))
            XCTAssertEqual(rows.count, size)
            XCTAssertEqual([rows.first, rows.last], [blank, blank])
            for case let .list(row) in rows { XCTAssertEqual([row.count == size, row.first == .int(0), row.last == .int(0)], [true, true, true]) }
        }
        XCTAssertEqual(QRCode.matrix("a", level: "X", scale: 2), .null)
    }
}
