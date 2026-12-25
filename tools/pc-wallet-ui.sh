#!/bin/bash
# WalletUI and its tests on Linux, on a throwaway branch with a placeholder instead of the old Metal diamond.
# Ubuntu 24.04 with Swift 6.2.3 and rustup with Rust 1.100.0 and 1.100.1. Installs nothing and uses no sudo.
# Works only in ~/wallet-ui-check, which must not exist yet. Starts nothing on GitHub.
# Usage: bash pc-wallet-ui.sh <full commit hash>
set -eo pipefail
export RUSTUP_AUTO_INSTALL=0
HASH=${1:?full commit hash}
LOOM=5b4996026f149d80a22a91003c4aceae8bc9d79e
for tool in git python3 gcc objcopy pkg-config swift cargo rustup; do command -v $tool > /dev/null || { echo "missing: $tool"; exit 1; }; done
for library in alsa zlib; do pkg-config --exists $library || { echo "missing: the $library headers"; exit 1; }; done
for rust in 1.100.0 1.100.1; do rustup toolchain list | grep -q "^$rust-" || { echo "missing: Rust $rust"; exit 1; }; done
W=$HOME/wallet-ui-check; mkdir "$W"; cd "$W"
lap() { echo "== $1: exit ${2:-0} at $SECONDS s" | tee -a "$W/summary.txt"; }
{ uname -m; swift --version 2>&1 | head -2; } | tee summary.txt
git clone -q --filter=blob:none --single-branch --branch adirov/wallet-ui-try https://github.com/adirov/telegram-macos.git repo
cd repo
[ "$(git rev-parse HEAD)" = "$HASH" ] || { echo "wrong commit $(git rev-parse HEAD)"; exit 1; }
git -c url.https://github.com/.insteadOf=git@github.com: submodule update -q --init -- packages/Loom third-party/widget-sandbox third-party/twidget
[ "$(git -C packages/Loom rev-parse HEAD)" = "$LOOM" ] || { echo "wrong Loom $(git -C packages/Loom rev-parse HEAD)"; exit 1; }
git clone -q --filter=blob:none --single-branch --branch loom-macos-pin https://github.com/TelegramMessenger/Telegram-iOS.git submodules/telegram-ios
git -C submodules/telegram-ios checkout -q d97259c9d03100d284a1a1fe1da3428795872cfc
git -C submodules/telegram-ios -c url.https://github.com/.insteadOf=git@github.com: submodule update -q --init -- third-party/mtproto-engine third-party/wallet-engine/wallet-engine
echo "commit $(git rev-parse HEAD), telegram-ios $(git -C submodules/telegram-ios rev-parse HEAD)" | tee -a "$W/summary.txt"
export TELEGRAM_ENGINE="$W/engine" CLIENT_NATIVE_LIBRARY="$W/engine/native/target/release"
RUSTUP_TOOLCHAIN=1.100.0 bash core-xprojects/wallet-engine/wallet-engine/build.sh submodules/telegram-ios/third-party/wallet-engine/wallet-engine core-xprojects/wallet-engine/build packages/WalletEngine > "$W/wallet-engine.log" 2>&1; lap "wallet engine"
python3 -B tools/engine/stage.py "$W/engine" > "$W/stage.log" 2>&1; lap stage
grep "^let hasWalletEngine = true" "$W/engine/Package.swift" | tee -a "$W/summary.txt" | grep -q . || { echo "the staged engine has no wallet"; exit 1; }
(cd "$W/engine/native" && RUSTUP_TOOLCHAIN=1.100.1 cargo build --release) > "$W/cargo.log" 2>&1; lap cargo
common=(--package-path packages/WalletUI --scratch-path "$W/build" --build-system native -debug-info-format none)
set +e
swift build --target WalletUI "${common[@]}" > "$W/build.log" 2>&1; built=$?; lap "swift build WalletUI" $built
[ $built = 0 ] && { swift build --build-tests "${common[@]}" > "$W/tests-build.log" 2>&1; built=$?; lap "swift build --build-tests" $built; }
[ $built = 0 ] && { swift test --skip-build "${common[@]}" > "$W/test.log" 2>&1; lap "swift test" $?; }
cd "$W"; for f in build tests-build test; do [ -f $f.log ] && { echo "--- $f"; grep -aE "error:|failed|skipped|Test Suite '[^']*(xctest|Tests)' passed|Executed [1-9]" $f.log | cut -c1-300 | sort -u; }; done | tee -a summary.txt
echo "Send back $W/summary.txt; if a step stops the script, the last 40 lines of its log"
