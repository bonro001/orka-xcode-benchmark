#!/usr/bin/env python3
"""Run the pinned XcodeBenchmark and the simulator test fixture."""

import argparse
from collections import Counter
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import platform
import plistlib
import re
import shlex
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parent
REVISION = "c1a951ac67aaaf05b558851de94c1f7dba2fa20f"
BASE = "https://github.com/devMEremenko/XcodeBenchmark.git"
FIXTURE = ROOT / "TestFixture"
TARGETS = {"unit": ("FixtureUnitTests", 12), "ui": ("FixtureUITests", 30)}
SIGNING = ["CODE_SIGNING_ALLOWED=NO", "CODE_SIGNING_REQUIRED=NO", "CODE_SIGN_IDENTITY="]


def output(command, cwd=None):
    return subprocess.check_output(command, cwd=cwd, text=True).strip()


def save(path, data):
    path.write_text(json.dumps(data, indent=2) + "\n")


def checked_source(source):
    revision = output(["git", "rev-parse", "HEAD"], source)
    if revision != REVISION or output(["git", "status", "--porcelain", "--untracked-files=no"], source):
        raise SystemExit("Use the clean, pinned XcodeBenchmark source checkout.")
    return source


def fetch(source):
    if not source.exists():
        source.parent.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(prefix=".benchmark-fetch-", dir=source.parent) as directory:
            staging = Path(directory)
            subprocess.run(["git", "init", str(staging)], check=True)
            git = ["git", "-C", str(staging)]
            subprocess.run([*git, "config", "core.hooksPath", str(ROOT / "hooks")], check=True)
            subprocess.run([*git, "remote", "add", "origin", BASE], check=True)
            subprocess.run([*git, "remote", "set-url", "--push", "origin", "disabled://benchmark-source"], check=True)
            subprocess.run([*git, "fetch", "--depth", "1", "origin", REVISION], check=True)
            subprocess.run([*git, "checkout", "--detach", "FETCH_HEAD"], check=True)
            checked_source(staging).rename(source)
    checked_source(source)


def environment():
    return {"arch": platform.machine(), "xcode": output(["xcodebuild", "-version"]),
            "macos": output(["sw_vers", "-buildVersion"]), "vcpu": output(["sysctl", "-n", "hw.ncpu"]),
            "memory_bytes": output(["sysctl", "-n", "hw.memsize"])}


def device_info(udid, booted=False):
    devices = json.loads(output(["xcrun", "simctl", "list", "devices", "available", "-j"]))["devices"]
    for runtime, instances in devices.items():
        for device in instances:
            if device["udid"].lower() == udid.lower():
                if booted and device["state"] != "Booted":
                    raise SystemExit("Boot the dedicated benchmark simulator before running tests.")
                runtimes = json.loads(output(["xcrun", "simctl", "list", "runtimes", "-j"]))["runtimes"]
                builds = {item["buildversion"] for item in runtimes
                          if item["identifier"] == runtime and item["isAvailable"]}
                if len(builds) != 1:
                    raise SystemExit(f"Use an image with one installed build of the chosen runtime ({runtime}).")
                return {"runtime": runtime, "runtime_build": builds.pop(), "type": device["deviceTypeIdentifier"]}
    raise SystemExit(f"Cannot find available simulator {udid}.")


def run_stage(command, directory, details, cwd=None):
    directory.mkdir(parents=True, exist_ok=False)
    print(f"{directory}: {shlex.join(command)}", flush=True)
    start = datetime.now(timezone.utc).isoformat()
    snapshots = [["vm_stat"], ["sysctl", "vm.swapusage"]]
    for tool in snapshots:
        with (directory / "memory-before.txt").open("a") as log:
            subprocess.run(tool, stdout=log, stderr=subprocess.STDOUT, check=False)
    began = time.monotonic()
    with (directory / "xcode.log").open("w") as log:
        code = subprocess.run(command, cwd=cwd, stdout=log, stderr=subprocess.STDOUT).returncode
    save(directory / "timing.json", {
        **details, "started_utc": start, "finished_utc": datetime.now(timezone.utc).isoformat(),
        "seconds": time.monotonic() - began, "xcode_exit": code, "command": command,
    })
    for tool in snapshots:
        with (directory / "memory-after.txt").open("a") as log:
            subprocess.run(tool, stdout=log, stderr=subprocess.STDOUT, check=False)
    if code:
        raise SystemExit(f"Xcode exited {code}. See {directory / 'xcode.log'}")


def plan_file(products):
    paths = sorted(products.glob("TestFixture_*.xctestrun"))
    if len(paths) != 1:
        raise SystemExit(f"Expected exactly one fixture xctestrun in {products}; found {len(paths)}.")
    return paths[0]


def checksum(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def fixture_digest():
    files = [*FIXTURE.glob("*/*.swift"), *FIXTURE.glob("*/*.plist"), *FIXTURE.glob("*.xcodeproj/project.pbxproj"),
             *FIXTURE.glob("*.xcodeproj/xcshareddata/xcschemes/*.xcscheme")]
    return hashlib.sha256("\n".join(f"{p.relative_to(FIXTURE)}={checksum(p)}"
                                   for p in sorted(files)).encode()).hexdigest()


def test_targets(bundle):
    configs = bundle.get("TestConfigurations", [])
    targets = [target for config in configs for target in config.get("TestTargets", [])]
    return targets or [entry for entry in bundle.values()
                       if isinstance(entry, dict) and "TestBundlePath" in entry]


def make_xctestrun_relocatable(path):
    bundle = plistlib.loads(path.read_bytes())
    for target in test_targets(bundle):
        environment = target.get("TestingEnvironmentVariables", {})
        libraries = environment.get("DYLD_INSERT_LIBRARIES", "").split(":")
        # The optional checker may point into a uniquely named runtime mount on the builder.
        portable = [library for library in libraries
                    if not (library.startswith(("/var/run/", "/private/var/run/"))
                            and library.endswith("/libMainThreadChecker.dylib"))]
        if portable != libraries:
            if portable:
                environment["DYLD_INSERT_LIBRARIES"] = ":".join(portable)
            else:
                environment.pop("DYLD_INSERT_LIBRARIES", None)
    path.write_bytes(plistlib.dumps(bundle))


def validate_xctestrun(path):
    targets = test_targets(plistlib.loads(path.read_bytes()))
    if not targets:
        raise SystemExit(f"No Xcode test targets found in {path}.")
    for target in targets:
        for key in ("TestBundlePath", "TestHostPath", "UITargetAppPath"):
            value = target.get(key)
            if value and Path(value).is_absolute():
                raise SystemExit(f"Non-relocatable {key} in {path}: {value}")
            if value and value.startswith("__TESTROOT__/"):
                if not (path.parent / value.removeprefix("__TESTROOT__/")).exists():
                    raise SystemExit(f"Missing {key} in {path}: {value}")


def build(args):
    checked_source(args.source)
    directory = args.job / "native"
    command = ["xcodebuild", "-workspace", str(args.source / "XcodeBenchmark.xcworkspace"),
               "-scheme", "XcodeBenchmark", "-destination", "generic/platform=iOS",
               "-derivedDataPath", str(directory / "DerivedData"),
               "-resultBundlePath", str(directory / "result.xcresult"), "build"]
    run_stage(command, directory, {"environment": environment(), "revision": REVISION}, args.source)


def fixture(args):
    env = environment()
    device = device_info(args.device)
    directory = args.job / "fixture"
    products = directory / "DerivedData/Build/Products"
    command = ["xcodebuild", "-project", str(FIXTURE / "TestFixture.xcodeproj"),
               "-scheme", "TestFixture", "-configuration", "Debug",
               "-destination", f"platform=iOS Simulator,id={args.device}",
               "-derivedDataPath", str(directory / "DerivedData"),
               "-resultBundlePath", str(directory / "result.xcresult"), *SIGNING, "build-for-testing"]
    digest = fixture_digest()
    run_stage(command, directory, {"environment": env, "device": device,
              "fixture_sha256": digest}, FIXTURE)
    path = plan_file(products)
    make_xctestrun_relocatable(path)
    validate_xctestrun(path)
    save(products / "benchmark-build.json", {
        "fixture_sha256": digest, "job": args.job.name, "device": device, "environment": env,
        "xctestrun": {"file": path.name, "sha256": checksum(path)},
    })


def test(args):
    env = environment()
    device = device_info(args.device, booted=True)
    products = args.job / "fixture/DerivedData/Build/Products"
    manifest = json.loads((products / "benchmark-build.json").read_text())
    if (manifest["fixture_sha256"] != fixture_digest() or manifest["job"] != args.job.name
            or manifest["device"] != device
            or any(manifest["environment"][key] != env[key] for key in ("arch", "xcode", "macos"))):
        raise SystemExit("Build and test must match fixture, job, OS, Xcode, architecture and Simulator model/runtime.")
    stage = args.action
    path = plan_file(products)
    if manifest["xctestrun"] != {"file": path.name, "sha256": checksum(path)}:
        raise SystemExit(f"Test plan manifest mismatch: {path}")
    validate_xctestrun(path)
    target, expected = TARGETS[stage]
    filters = [f"-only-testing:{identifier}" for identifier in (args.only or [target])]
    stage_name = f"{stage}-smoke" if args.only else stage
    if args.iterations > 1:
        stage_name += f"-repeat-{args.iterations}"
    directory = args.job / stage_name
    result = directory / "result.xcresult"
    parallel = (["-parallel-testing-enabled", "YES", "-parallel-testing-worker-count", str(args.workers)]
                if args.workers > 1 else ["-parallel-testing-enabled", "NO"])
    repetitions = (["-test-iterations", str(args.iterations), "-test-repetition-relaunch-enabled", "YES"]
                   if args.iterations > 1 else [])
    command = ["xcodebuild", "test-without-building", "-xctestrun", str(path),
               "-destination", f"platform=iOS Simulator,id={args.device}", "-resultBundlePath", str(result),
               "-test-timeouts-enabled", "YES", "-default-test-execution-time-allowance", "90",
               *parallel, *repetitions, *filters, *SIGNING]
    summary = {}
    try:
        run_stage(command, directory, {"environment": env, "job": args.job.name,
                  "device": device, "fixture_sha256": manifest["fixture_sha256"],
                  "workers": args.workers, "iterations": args.iterations, "filters": filters})
    finally:
        if result.is_dir():
            extraction = subprocess.run(
                ["xcrun", "xcresulttool", "get", "test-results", "summary", "--path", str(result)],
                capture_output=True, text=True,
            )
            if extraction.returncode == 0:
                summary = json.loads(extraction.stdout)
                save(directory / "tests.json", summary)
            else:
                (directory / "xcresulttool-error.txt").write_text(extraction.stderr)
    if (summary.get("passedTests", 0) < (1 if args.only else expected)
            or summary.get("failedTests", 0)):
        raise SystemExit(f"Expected the full passing test count with zero failures. Inspect {directory}.")
    if args.iterations > 1:
        pattern = rf"^Test Case '-\[({re.escape(target)}\.[^\]]+)\]' passed \("
        with (directory / "xcode.log").open() as log:
            passes = Counter(match[1] for line in log if (match := re.match(pattern, line)))
        save(directory / "executions.json", {"by_test": dict(passes), "total": sum(passes.values())})
        if len(passes) < (1 if args.only else expected) or set(passes.values()) != {args.iterations}:
            raise SystemExit(f"Expected each case to pass {args.iterations} times. Inspect {directory}.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=["fetch", "preflight", "build", "fixture", "boot", *TARGETS])
    parser.add_argument("--source", type=Path, default=ROOT / "xcodebenchmark-source")
    parser.add_argument("--job", type=Path)
    parser.add_argument("--device")
    parser.add_argument("--workers", type=int, default=1)
    parser.add_argument("--iterations", type=int, default=1)
    parser.add_argument("--only", action="append", default=[])
    args = parser.parse_args()
    args.source = args.source.resolve()
    temp = ROOT / ".benchmark-tmp"
    temp.mkdir(exist_ok=True)
    os.environ.update({key: str(temp) for key in ("TMPDIR", "TMP", "TEMP")})
    if args.action == "fetch":
        fetch(args.source)
        return
    if args.action != "build" and (not args.device or not re.fullmatch(r"[a-fA-F0-9-]{36}", args.device)):
        parser.error("--device must identify the dedicated benchmark simulator by UDID")
    if args.action == "preflight":
        print(json.dumps({"environment": environment(), "simulator": device_info(args.device),
                          "simulator_udid": args.device, "source_revision": REVISION}, indent=2))
        return
    if args.action == "boot":
        device_info(args.device)
        subprocess.run(["xcrun", "simctl", "bootstatus", args.device, "-b"], check=True)
        return
    if not args.job:
        parser.error("--job is required")
    if args.workers < 1 or args.iterations < 1:
        parser.error("--workers and --iterations must be at least 1")
    args.job = args.job.resolve()
    if args.action == "build":
        build(args)
    elif args.action == "fixture":
        fixture(args)
    else:
        test(args)


if __name__ == "__main__":
    main()
