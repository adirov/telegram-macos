#!/usr/bin/env python3
import os
import re
import subprocess
import sys
import threading
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ENGINE = Path("C:/e")
SCRATCH = "C:/b"
START = time.time()
shard = sys.argv[sys.argv.index("--shard") + 1] if "--shard" in sys.argv else "1"
SHARDS = os.environ.get("TRY_SHARDS", "1").split()
if "--submodules" in sys.argv:
    if shard in SHARDS:
        print("packages/Loom")
    sys.exit(0)
if shard not in SHARDS:
    sys.exit(0)
sys.stdout.reconfigure(encoding="utf-8", errors="replace")


def say(text):
    print(f"[{time.strftime('%H:%M:%S', time.gmtime())} +{(time.time() - START) / 60:.1f}m] {text}", flush=True)


def run(name, command, cwd=ROOT, keep=None):
    say(f"START {name}")
    process = subprocess.Popen(command, cwd=cwd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, encoding="utf-8", errors="replace")
    lines, last = [], time.time()
    for line in process.stdout:
        lines.append(line.rstrip())
        if keep and re.search(keep, line):
            print(line.rstrip()[:600], flush=True)
        elif time.time() - last > 60:
            last = time.time()
            say(f"{name}: {line.strip()[:160]}")
    code = process.wait()
    say(f"END {name}: exit {code}")
    if code:
        crash = re.compile(r"Stack dump|exception|Assertion|Please submit|^\d+\.\s|error:|unresolved|undefined")
        shown = set()
        for at, line in enumerate(lines):
            if crash.search(line):
                shown.update(range(max(0, at - 3), min(len(lines), at + 25)))
        print("\n".join(f"{at}: {lines[at][:1500]}" for at in sorted(shown)[:1500]), flush=True)
        print("---- last lines", flush=True)
        print("\n".join(line[:600] for line in lines[-40:]), flush=True)
    return code


def need(*arguments, **options):
    if run(*arguments, **options):
        sys.exit(1)


ios = ROOT / "submodules/telegram-ios"
need("long paths", ["git", "config", "--global", "core.longpaths", "true"])
need("clone telegram-ios", ["git", "clone", "-q", "--filter=blob:none", "--single-branch", "--branch", "loom-macos-pin", "https://github.com/TelegramMessenger/Telegram-iOS.git", str(ios)])
need("engine submodules", ["git", "-C", str(ios), "submodule", "update", "--init", "--", "third-party/mtproto-engine", "third-party/wallet-engine/wallet-engine"])
os.environ["RUSTUP_TOOLCHAIN"] = "1.96.1"
os.environ["PYTHON"] = "python"
need("rust toolchain", ["rustup", "toolchain", "install", "1.96.1", "--profile", "minimal"])
need("wallet engine", ["C:/Program Files/Git/bin/bash.exe", "core-xprojects/wallet-engine/wallet-engine/build.sh", "submodules/telegram-ios/third-party/wallet-engine/wallet-engine", "core-xprojects/wallet-engine/build", "packages/WalletEngine"])
need("stage", [sys.executable, "-B", "tools/engine/stage.py", str(ENGINE)])
if "let hasWalletEngine = true" not in (ENGINE / "Package.swift").read_text(encoding="utf-8"):
    sys.exit("the staged engine has no wallet")
os.environ["TELEGRAM_ENGINE"] = ENGINE.as_posix()
os.environ["CLIENT_NATIVE_LIBRARY"] = (ENGINE / "native/target/release").as_posix()
os.environ["PATH"] = str(ENGINE / "native/target/release") + os.pathsep + os.environ["PATH"]
rust = []


def cargo():
    rust.append(run("cargo", ["cargo", "build", "--release", "--manifest-path", "native/Cargo.toml"], cwd=ENGINE))


worker = threading.Thread(target=cargo)
worker.start()
if shard == "1":
    package = ROOT / "packages/TelegramCoreBackend"
    trim = 'let kept: Set = ["TelegramEngineBackend", "TelegramWalletBackend", "TelegramWalletBackendTests"]\npackage.targets.removeAll { !kept.contains($0.name) }\npackage.products.removeAll { !kept.contains($0.name) }\n'
else:
    package = ENGINE
    trim = 'package.targets.removeAll { $0.name == "EngineTests" }\n'
manifest = package / "Package.swift"
manifest.write_text(manifest.read_text(encoding="utf-8") + "\n" + trim, encoding="utf-8")
common = ["--package-path", str(package), "--scratch-path", SCRATCH, "--build-system", "native", "-Xcxx", "-D_ALLOW_COMPILER_AND_STL_VERSION_MISMATCH", "-Xswiftc", "-continue-building-after-errors", "-debug-info-format", "none"]
built = run("swift build --build-tests", ["swift", "build", "--build-tests", *common], keep=r"error:|Assertion failed|SIL function|IRGenRequest")
worker.join()
say(f"rust results {rust}")
if built:
    sys.exit(1)
code = run("swift test", ["swift", "test", "--skip-build", *common], keep=r"error:|Executed|Test Suite .*(passed|failed)|' failed|skipped")
say("DONE")
sys.exit(1 if code else 0)
