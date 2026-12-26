#!/bin/bash
# Continues in ~/share-pages-check-3 after pc-share-pages.sh has ended there: same engine, same tools, another commit.
# Installs nothing and uses no sudo. Starts nothing on GitHub.
set -eo pipefail
export RUSTUP_AUTO_INSTALL=0
HASH=aecdce3c33070d7b2f6b61d6a4b5b09465572437
W=$HOME/share-pages-check-3; cd "$W/repo"
lap() { echo "== $1: exit ${2:-0} at $SECONDS s" | tee -a "$W/summary.txt"; }
mkdir "$W/gift-logs"; mv "$W"/build-*.log "$W"/test-*.log "$W/gift-logs/"; mv "$W/summary.txt" "$W/gift-logs/"
config=packages/ApiCredentials/Sources/ApiCredentials/Config.swift
git checkout -q -- packages/ApiCredentials
git fetch -q --filter=blob:none origin adirov/settings-pages-direct && git -c submodule.recurse=false checkout -q "$HASH"
echo "commit $(git rev-parse HEAD), telegram-ios $(git -C submodules/telegram-ios rev-parse HEAD)" | tee "$W/summary.txt"
grep -q ownFolder $config || sed -i 's/^public final class ApiEnvironment {$/&\n    public static var ownFolder: URL?/' $config
export TELEGRAM_ENGINE="$W/engine" CLIENT_NATIVE_LIBRARY="$W/engine/native/target/release" CLIENT_CALLS_LIBRARY="$W/calls"
common=(--build-system native -debug-info-format none --scratch-path "$W/build")
set +e
rm -rf "$W/build"
run() {
  swift build --package-path packages/$1 --build-tests "${common[@]}" > "$W/build-$1.log" 2>&1; local built=$?; lap "$1: swift build --build-tests" $built
  [ $built = 0 ] && { swift test --package-path packages/$1 --skip-build "${common[@]}" ${2:+--filter "$2"} > "$W/test-$1.log" 2>&1; lap "$1: swift test" $?; }
}
report() { (cd "$W"; for f in build-* test-*; do echo "--- $f"; grep -aE "error:|failed|skipped|Test Suite '[^']*(xctest|Tests)' passed|Executed [1-9]" $f | cut -c1-240; done | tee -a summary.txt); }
run AppWiring "SettingsWiringTests"
swift test --package-path packages/AppWiring --skip-build "${common[@]}" --skip SpotlightContextTests > "$W/test-AppWiring-all.log" 2>&1; lap "AppWiring: all tests" $?
rm -rf "$W/build"
run SettingsUI
rm -rf "$W/build"
run TelegramCoreBackend "TelegramEngineBackendTests"
rm -rf "$W/build"
run PeerInfoUI
report
echo "Send back $W/summary.txt; if a step stops the script, the last 40 lines of its log"
