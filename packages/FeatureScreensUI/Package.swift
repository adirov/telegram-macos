// swift-tools-version:5.9

import PackageDescription

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let engine = Context.environment["TELEGRAM_ENGINE"] ?? ""

let crashSignalMarker: [Target] = [
    .target(name: "CrashSignalMarker"),
    .executableTarget(name: "CrashSignalMarkerChild", dependencies: ["CrashSignalMarkerCrashes"], path: "Tests/CrashSignalMarkerChild"),
    .target(name: "CrashSignalMarkerCrashes", dependencies: ["CrashSignalMarker"], path: "Tests/CrashSignalMarkerCrashes"),
    .testTarget(name: "CrashSignalMarkerTests", dependencies: ["CrashSignalMarkerChild"]),
]
let macCrashSignalMarker: [Target] = [
    .target(name: "CrashSignalMarker"),
    .target(name: "CrashSignalMarkerTestSupport", dependencies: ["CrashSignalMarker"], path: "Tests/CrashSignalMarkerTestSupport"),
]

let package: Package
if !portableOnly || !engine.isEmpty {
let deps = [
    "AppAnalytics", "ApiCredentials", "HiddenChats", "ChatHistoryModel", "ChatModeTypes", "FeatureNavigation", "TelegramMedia", "HostedRows",
    "InlineStickerLayer", "InputDataUI", "InputView", "LocalAnimations", "LoomTelegram", "LoomTelegramAPI", "MediaRecorder", "SharedCore", "TelegramContext",
    "TelegramMediaImages", "TelegramTheme", "TelegramUtils", "OnDeviceSpeech", "PlatformServices",
]
let testDeps = [
    "AppAnalytics", "ChatModeTypes", "FeatureNavigation", "InputDataUI", "InputView", "LocalAnimations", "LoomTelegram", "MediaRecorder", "PlatformServices",
    "SharedCore", "TelegramContext", "TelegramMedia", "TelegramTheme",
]
let macPackages = portableOnly ? [] : ["LoomAppKit", "PlatformMac"]
let macTests: [Target.Dependency] = portableOnly ? [.product(name: "LoomSignalBridge", package: "SharedCore")] : ["CrashSignalMarkerTestSupport"]

package = Package(
    name: "FeatureScreensUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "FeatureScreensUI", targets: ["FeatureScreensUI"]),
    ],
    dependencies: [
        .package(name: "LockdownMode", path: "../LockdownMode"),
        .package(name: "Loom", path: "../Loom"),
        portableOnly
            ? .package(name: "TelegramEngine", path: engine)
            : .package(name: "RichTextEditor", path: "../../submodules/telegram-ios/submodules/TelegramUI/Components/RichTextEditor"),
        .package(name: "TelegramCoreBackend", path: "../TelegramCoreBackend"),
    ] + (deps + macPackages).map { .package(name: $0, path: "../" + $0) },
    targets: (portableOnly ? crashSignalMarker : macCrashSignalMarker) + [
        .target(name: "AdminLogFacts", dependencies: ["SharedCore"]),
        .testTarget(name: "AdminLogFactsTests", dependencies: ["AdminLogFacts", "SharedCore"]),
        .target(name: "AppRecovery", dependencies: ["CrashSignalMarker", "SharedCore"]),
        .testTarget(name: "AppRecoveryTests", dependencies: ["AppRecovery", "SharedCore"] + (portableOnly ? ["CrashSignalMarkerChild"] : [])),
        .target(name: "NotificationRules", dependencies: ["PlatformServices", "SharedCore"]),
        .testTarget(name: "NotificationRulesTests", dependencies: ["NotificationRules", "PlatformServices", "SharedCore"]),
        .target(
            name: "FeatureScreensUI",
            dependencies: [
                "AdminLogFacts", "AppRecovery", "NotificationRules",
                .product(name: "LockdownDialogs", package: "LockdownMode"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "RichTextEditorCore", package: portableOnly ? "TelegramEngine" : "RichTextEditor"),
                .product(name: "TelegramEngineBackend", package: "TelegramCoreBackend"),
                .product(name: "TelegramScreenBackend", package: "TelegramCoreBackend"),
            ] + deps.map { .product(name: $0, package: $0) },
            path: "Sources/FeatureScreensUI",
            exclude: ["Loom"],
            plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "FeatureScreensUITests",
            dependencies: [
                "FeatureScreensUI", "NotificationRules",
                .product(name: "LoomCompiler", package: "Loom"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
            ] + macTests + (testDeps + macPackages).map { .product(name: $0, package: $0) },
            path: "Tests/FeatureScreensUITests",
            exclude: portableOnly ? ["CrashRecoveryUI/CrashMarkerTests.swift", "MediaRecorderUI/VideoRecorderPreviewTests.swift"] : [],
            linkerSettings: [.unsafeFlags(["-Xlinker", "/STACK:8388608"], .when(platforms: [.windows]))]),
    ]
)
} else {
package = Package(name: "FeatureScreensUI", targets: crashSignalMarker + [
    .target(name: "FeatureScreensUI", path: "Sources/FeatureScreensUI/Portable"),
    .testTarget(name: "FeatureScreensUITests", dependencies: ["FeatureScreensUI"], path: "Tests/FeatureScreensUITests/Portable"),
])
}
