#!/bin/bash
# WalletUI, StarsUI and ChatModeTypes with their tests on Linux.
# Ubuntu 24.04 with Swift 6.2.3 and rustup with Rust 1.100.0 and 1.100.1. Installs nothing and uses no sudo.
# Works only in ~/wallet-account-check, which must not exist yet. Starts nothing on GitHub.
set -eo pipefail
export RUSTUP_AUTO_INSTALL=0
HASH=5302429476ef02f0f6c4eebd4856b7cb06e5754b
for tool in git python3 gcc objcopy pkg-config swift cargo rustup; do command -v $tool > /dev/null || { echo "missing: $tool"; exit 1; }; done
for library in alsa zlib; do pkg-config --exists $library || { echo "missing: the $library headers"; exit 1; }; done
for rust in 1.100.0 1.100.1; do rustup toolchain list | grep -q "^$rust-" || { echo "missing: Rust $rust"; exit 1; }; done
W=$HOME/wallet-account-check; mkdir "$W"; cd "$W"
lap() { echo "== $1: exit ${2:-0} at $SECONDS s" | tee -a "$W/summary.txt"; }
{ uname -m; swift --version 2>&1 | head -2; } | tee summary.txt
git clone -q --filter=blob:none --single-branch --branch adirov/wallet-direct-account https://github.com/adirov/telegram-macos.git repo
cd repo
[ "$(git rev-parse HEAD)" = "$HASH" ] || { echo "wrong commit $(git rev-parse HEAD)"; exit 1; }
git -c url.https://github.com/.insteadOf=git@github.com: submodule update -q --init -- packages/Loom third-party/widget-sandbox third-party/twidget
git clone -q --filter=blob:none --single-branch --branch loom-macos-pin https://github.com/TelegramMessenger/Telegram-iOS.git submodules/telegram-ios
git -C submodules/telegram-ios checkout -q d97259c9d03100d284a1a1fe1da3428795872cfc
git -C submodules/telegram-ios -c url.https://github.com/.insteadOf=git@github.com: submodule update -q --init -- third-party/mtproto-engine third-party/wallet-engine/wallet-engine
echo "commit $(git rev-parse HEAD), Loom $(git -C packages/Loom rev-parse HEAD), telegram-ios $(git -C submodules/telegram-ios rev-parse HEAD)" | tee -a "$W/summary.txt"
export TELEGRAM_ENGINE="$W/engine" CLIENT_NATIVE_LIBRARY="$W/engine/native/target/release"
RUSTUP_TOOLCHAIN=1.100.0 bash core-xprojects/wallet-engine/wallet-engine/build.sh submodules/telegram-ios/third-party/wallet-engine/wallet-engine core-xprojects/wallet-engine/build packages/WalletEngine > "$W/wallet-engine.log" 2>&1; lap "wallet engine"
python3 -B tools/engine/stage.py "$W/engine" > "$W/stage.log" 2>&1; lap stage
grep "^let hasWalletEngine = true" "$W/engine/Package.swift" | tee -a "$W/summary.txt" | grep -q . || { echo "the staged engine has no wallet"; exit 1; }
(cd "$W/engine/native" && RUSTUP_TOOLCHAIN=1.100.1 cargo build --release) > "$W/cargo.log" 2>&1; lap cargo
common=(--build-system native -debug-info-format none --scratch-path "$W/build")
set +e
for p in WalletUI StarsUI ChatModeTypes; do
  swift build --package-path packages/$p --build-tests "${common[@]}" > "$W/build-$p.log" 2>&1; built=$?; lap "$p: swift build --build-tests" $built
  [ $built = 0 ] && { swift test --package-path packages/$p --skip-build "${common[@]}" > "$W/test-$p.log" 2>&1; lap "$p: swift test" $?; }
  rm -rf "$W/build"
done
cd "$W"; for f in build-* test-*; do echo "--- $f"; grep -aE "error:|failed|skipped|Test Suite '[^']*(xctest|Tests)' passed|Executed [1-9]" $f | cut -c1-240 | sort -u; done | tee -a summary.txt
echo "Send back $W/summary.txt; if a step stops the script, the last 40 lines of its log"
