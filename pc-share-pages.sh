#!/bin/bash
# Ubuntu 24.04, as a normal user, with Swift 6.2.3 and Rust 1.100.0 on PATH. Installs nothing and uses no sudo.
# Needs git, python3, gcc, pkg-config, libasound2-dev and zlib1g-dev; stops at once and says so if one is missing.
# Works only in ~/share-pages-check-3, which must not exist yet. Starts nothing on GitHub.
set -eo pipefail
export RUSTUP_AUTO_INSTALL=0
HASH=4cd44b713a258d89fcf56b68a02a400675620ea2
GIFTS=749db6b6441d935516b87410004b46c67266212c
LOOM=57fc184eccf4eab2705d6e1e40b7f1ccbf1c0167
for tool in git python3 gcc pkg-config swift cargo; do command -v $tool > /dev/null || { echo "missing: $tool"; exit 1; }; done
for library in alsa zlib; do pkg-config --exists $library || { echo "missing: the $library headers"; exit 1; }; done
W=$HOME/share-pages-check-3; mkdir "$W"; cd "$W"
lap() { echo "== $1: exit ${2:-0} at $SECONDS s" | tee -a "$W/summary.txt"; }
{ uname -m; swift --version 2>&1 | head -2; cargo --version; python3 --version; } | tee summary.txt
git clone -q --filter=blob:none --single-branch --branch adirov/share-pages-direct https://github.com/adirov/telegram-macos.git repo
cd repo
[ "$(git rev-parse HEAD)" = "$HASH" ] || { echo "wrong commit $(git rev-parse HEAD)"; exit 1; }
git -c url.https://github.com/.insteadOf=git@github.com: submodule update -q --init -- packages/Loom third-party/widget-sandbox third-party/twidget
[ "$(git -C packages/Loom rev-parse HEAD)" = "$LOOM" ] || { echo "wrong Loom $(git -C packages/Loom rev-parse HEAD)"; exit 1; }
git clone -q --filter=blob:none --single-branch --branch loom-macos-pin https://github.com/TelegramMessenger/Telegram-iOS.git submodules/telegram-ios
git -C submodules/telegram-ios checkout -q d97259c9d03100d284a1a1fe1da3428795872cfc
git -C submodules/telegram-ios -c url.https://github.com/.insteadOf=git@github.com: submodule update -q --init -- third-party/mtproto-engine
echo "commit $(git rev-parse HEAD), telegram-ios $(git -C submodules/telegram-ios rev-parse HEAD)" | tee -a "$W/summary.txt"
config=packages/ApiCredentials/Sources/ApiCredentials/Config.swift
grep -q ownFolder $config || { sed -i 's/^public final class ApiEnvironment {$/&\n    public static var ownFolder: URL?/' $config; echo "local change: ownFolder added to $config" | tee -a "$W/summary.txt"; }
export TELEGRAM_ENGINE="$W/engine" CLIENT_NATIVE_LIBRARY="$W/engine/native/target/release"
python3 -B tools/engine/stage.py "$W/engine" > "$W/stage.log" 2>&1; lap stage
(cd "$W/engine/native" && cargo build --release) > "$W/cargo.log" 2>&1; lap cargo
mkdir "$W/calls"; { grep -ohE '\bcall_engine_[a-z0-9_]+ *\(' packages/TelegramCallsCore/Sources/CCallEngine/include/call_engine.h | tr -d ' (' | sort -u | sed 's/.*/void &(void) { __builtin_trap(); }/; s/^void call_engine_version_count(void).*/int call_engine_version_count(void) { return 0; }/'; } > "$W/calls/stub.c"
gcc -shared -fPIC -o "$W/calls/libcall_engine.so" "$W/calls/stub.c"; lap "stand-in for the call library, $(grep -c trap "$W/calls/stub.c") functions"
export CLIENT_CALLS_LIBRARY="$W/calls"
common=(--build-system native -debug-info-format none --scratch-path "$W/build")
set +e
run() {
  swift build --package-path packages/$1 --build-tests "${common[@]}" > "$W/build-$1.log" 2>&1; local built=$?; lap "$1: swift build --build-tests" $built
  [ $built = 0 ] && { swift test --package-path packages/$1 --skip-build "${common[@]}" ${2:+--filter "$2"} > "$W/test-$1.log" 2>&1; lap "$1: swift test" $?; }
}
report() { (cd "$W"; for f in build-* test-*; do echo "--- $f"; grep -aE "error:|failed|skipped|Test Suite '[^']*(xctest|Tests)' passed|Executed [1-9]" $f | cut -c1-240; done | tee -a summary.txt); }
run FeatureScreensUI
rm -rf "$W/build"
run TelegramCoreBackend "TelegramEngineBackendTests"
rm -rf "$W/build"
run LoomTelegram
rm -rf "$W/build"
run AppWiring "SettingsWiringTests"
swift test --package-path packages/AppWiring --skip-build "${common[@]}" --skip SpotlightContextTests > "$W/test-AppWiring-all.log" 2>&1; lap "AppWiring: all tests" $?
report; echo "== SHARE DONE: send these lines back now, the rest is the next branch" | tee -a "$W/summary.txt"
git checkout -q -- packages/ApiCredentials
git fetch -q --filter=blob:none origin adirov/gift-pages-direct && git -c submodule.recurse=false checkout -q "$GIFTS" || { echo "no gifts commit"; exit 1; }
grep -q ownFolder $config || sed -i 's/^public final class ApiEnvironment {$/&\n    public static var ownFolder: URL?/' $config
mkdir "$W/share-logs"; mv "$W"/build-*.log "$W"/test-*.log "$W/share-logs/"
run AppWiring "SettingsWiringTests"
swift test --package-path packages/AppWiring --skip-build "${common[@]}" --skip SpotlightContextTests > "$W/test-AppWiring-all.log" 2>&1; lap "gifts, AppWiring: all tests" $?
rm -rf "$W/build"
run StarsUI
rm -rf "$W/build"
run TelegramCoreBackend "TelegramEngineBackendTests"
report
echo "Send back $W/summary.txt; if a step stops the script, the last 40 lines of its log"
