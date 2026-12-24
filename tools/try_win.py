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
SHARDS = os.environ.get("TRY_SHARDS", "1 2").split()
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
need("mtproto-engine", ["git", "-C", str(ios), "submodule", "update", "--init", "--", "third-party/mtproto-engine"])
need("stage", [sys.executable, "-B", "tools/engine/stage.py", str(ENGINE)])
os.environ["TELEGRAM_ENGINE"] = ENGINE.as_posix()
os.environ["CLIENT_NATIVE_LIBRARY"] = (ENGINE / "native/target/release").as_posix()
os.environ["PATH"] = str(ENGINE / "native/target/release") + os.pathsep + os.environ["PATH"]
rust = []


def cargo():
    rust.append(run("rust toolchain", ["rustup", "toolchain", "install", "1.96.1", "--profile", "minimal"]) or run("cargo", ["cargo", "+1.96.1", "build", "--release", "--manifest-path", "native/Cargo.toml"], cwd=ENGINE))


worker = threading.Thread(target=cargo)
worker.start()
common = ["--package-path", "packages/TelegramCoreBackend", "--scratch-path", SCRATCH, "--build-system", "native", "-Xcxx", "-D_ALLOW_COMPILER_AND_STL_VERSION_MISMATCH", "-debug-info-format", "none"]
if shard == "2":
    manifest = ROOT / "packages/TelegramCoreBackend/Package.swift"
    manifest.write_text(manifest.read_text(encoding="utf-8") + '\nfor target in package.targets where ["TelegramEngineBackend", "TelegramScreenBackend"].contains(target.name) { target.swiftSettings = (target.swiftSettings ?? []) + [.unsafeFlags(["-driver-batch-size-limit", "4", "-continue-building-after-errors"])] }\n', encoding="utf-8")
need("swift build --build-tests", ["swift", "build", "--build-tests", *common], keep=r"error:|warning: unre|Assertion failed|SIL function|IRGenRequest")
say(f"rust results {rust}")
code = run("swift test", ["swift", "test", "--skip-build", *common], keep=r"error:|Executed|Test Suite .*(passed|failed)|' failed|skipped")
say("DONE")
sys.exit(1 if code else 0)
