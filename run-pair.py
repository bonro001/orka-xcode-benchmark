#!/usr/bin/env python3
"""Run two jobs, from the first VM, using one benchmark configuration."""

import argparse
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone
import json
from pathlib import Path
import re
import shlex
import subprocess
import time

ROOT = Path(__file__).resolve().parent


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=["serial", "independent", "split"])
    parser.add_argument("trial", type=Path, help="New trial directory, at the same absolute path on both VMs")
    parser.add_argument("--device", required=True, help="Local benchmark simulator UDID")
    parser.add_argument("--peer", help="SSH alias for the second guest")
    parser.add_argument("--peer-device", help="Second guest's simulator UDID")
    parser.add_argument("--ui-workers", type=int, default=1)
    parser.add_argument("--ui-iterations", type=int, default=5)
    args = parser.parse_args()
    trial = args.trial.resolve()
    if args.mode != "serial" and (
        not args.peer or not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9_.-]*", args.peer)
        or not args.peer_device
    ):
        parser.error("two-VM runs require an SSH host alias and --peer-device")
    if args.ui_workers < 1 or args.ui_iterations < 1 or not re.fullmatch(r"/[A-Za-z0-9_./-]+", str(trial)):
        parser.error("use positive worker and iteration counts, and a trial path without shell characters")

    def remote(command):
        subprocess.run(["ssh", "-o", "BatchMode=yes", "-o", "StrictHostKeyChecking=yes", args.peer, shlex.join(command)], check=True)

    def run(stage, job=None, on_peer=False):
        command = ["python3", str(ROOT / "benchmark.py"), stage, "--device",
                   args.peer_device if on_peer else args.device]
        if job:
            command += ["--job", str(trial / job)]
        if stage == "ui":
            command += ["--workers", str(args.ui_workers), "--iterations", str(args.ui_iterations)]
        if on_peer:
            remote(command)
        else:
            subprocess.run(command, check=True)

    def whole_job(job, on_peer=False):
        for stage in ("build", "fixture", "unit", "ui"):
            run(stage, job, on_peer)

    transfers = {}
    trial.mkdir(parents=True, exist_ok=False)
    if args.peer and args.mode != "serial":
        remote(["mkdir", "-p", str(trial.parent)])
        remote(["mkdir", str(trial)])
    run("boot")
    if args.mode != "serial":
        run("boot", on_peer=True)
    started = datetime.now(timezone.utc).isoformat()
    began = time.monotonic()
    completed = {}

    def finish(job, action):
        action()
        completed[job] = time.monotonic() - began

    def handoff(job):
        products = trial / job / "fixture/DerivedData/Build/Products"
        remote(["mkdir", "-p", str(products)])
        begin = time.monotonic()
        subprocess.run(["rsync", "-a", "-e", "ssh -o BatchMode=yes -o StrictHostKeyChecking=yes", str(products) + "/",
                        f"{args.peer}:{products}/"], check=True)
        transfers[job] = time.monotonic() - begin

    success = False
    try:
        if args.mode == "serial":
            finish("job-1", lambda: whole_job("job-1"))
            finish("job-2", lambda: whole_job("job-2"))
        elif args.mode == "independent":
            with ThreadPoolExecutor(max_workers=2) as pool:
                peer_run = pool.submit(finish, "job-2", lambda: whole_job("job-2", True))
                finish("job-1", lambda: whole_job("job-1"))
                peer_run.result()
        else:
            with ThreadPoolExecutor(max_workers=1) as pool:
                run("build", "job-1")
                run("fixture", "job-1")
                run("unit", "job-1")
                handoff("job-1")
                first_ui = pool.submit(finish, "job-1", lambda: run("ui", "job-1", True))
                run("build", "job-2")
                run("fixture", "job-2")
                run("unit", "job-2")
                handoff("job-2")
                first_ui.result()
                finish("job-2", lambda: run("ui", "job-2", True))
        success = True
    finally:
        (trial / "pair.json").write_text(json.dumps({
            "mode": args.mode, "started_utc": started, "success": success, "ui_workers": args.ui_workers,
            "ui_iterations": args.ui_iterations,
            "makespan_seconds": time.monotonic() - began, "job_completion_seconds": completed,
            "rsync_seconds": transfers, "peer": args.peer,
        }, indent=2) + "\n")


if __name__ == "__main__":
    main()
