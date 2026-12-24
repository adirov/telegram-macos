#!/usr/bin/env python3
import os
import re
import subprocess
import sys
import threading
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ENGINE = Path("/tmp/e")
SCRATCH = "/tmp/b"
START = time.time()
shard = sys.argv[sys.argv.index("--shard") + 1] if "--shard" in sys.argv else "1"
if "--submodules" in sys.argv:
    if shard == "1":
        print("packages/Loom")
    sys.exit(0)
if shard != "1":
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



IMAGE = os.environ["SWIFT_IMAGE"]
ENGINE.mkdir(exist_ok=True)
Path(SCRATCH).mkdir(exist_ok=True)
BOX = ["docker", "exec", "-e", f"TELEGRAM_ENGINE={ENGINE}", "-e", f"CLIENT_NATIVE_LIBRARY={ENGINE}/native/target/release", "-w", str(ROOT), "box"]
results = {}


def background(name, *commands, cwd=ROOT):
    def work():
        results[name] = next((code for code in (run(f"{name} {at}", command, cwd=cwd) for at, command in enumerate(commands)) if code), 0)
    thread = threading.Thread(target=work)
    thread.start()
    return thread


box = background("container", ["docker", "run", "-d", "--name", "box", "-v", f"{ROOT}:{ROOT}", "-v", "/tmp:/tmp", IMAGE, "sleep", "infinity"],
                 ["docker", "exec", "box", "bash", "-c", "apt-get update -q && apt-get install -yq libasound2-dev python3 && git config --global --add safe.directory '*' && swift --version"])
ios = ROOT / "submodules/telegram-ios"
need("clone telegram-ios", ["git", "clone", "-q", "--filter=blob:none", "--single-branch", "--branch", "loom-macos-pin", "https://github.com/TelegramMessenger/Telegram-iOS.git", str(ios)])
need("mtproto-engine", ["git", "-C", str(ios), "submodule", "update", "--init", "--", "third-party/mtproto-engine"])
need("stage", [sys.executable, "-B", "tools/engine/stage.py", str(ENGINE)])
cargo = background("cargo", ["rustup", "toolchain", "install", "1.96.1", "--profile", "minimal"], ["sudo", "apt-get", "install", "-yq", "libasound2-dev"],
                   ["cargo", "+1.96.1", "build", "--release", "--manifest-path", "native/Cargo.toml"], cwd=ENGINE)
box.join()
if results["container"]:
    sys.exit(1)
common = ["--package-path", "packages/TelegramCoreBackend", "--scratch-path", SCRATCH, "--build-system", "native", "-debug-info-format", "none"]
need("swift build --build-tests", [*BOX, "swift", "build", "--build-tests", *common], keep=r"error:|warning: unre")
cargo.join()
say(f"results {results}")
code = run("swift test", [*BOX, "swift", "test", "--skip-build", *common], keep=r"error:|Executed|COMPARED|Test Suite .*(passed|failed)|' failed|skipped")
say("DONE")
sys.exit(1 if code else 0)
