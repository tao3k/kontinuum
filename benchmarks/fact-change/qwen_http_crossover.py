#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""Compare scheduling and service residency with a current 2048-to-24 release and an explicit experimental control."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import json
import os
from pathlib import Path
import sys
from threading import Condition
import time

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from sglang_qwen_request import digest, measure, request

ROLES = ("control", "candidate")
# Each protocol visits each time slot once, with every predecessor represented.
SCHEDULE = (
    ("solo", "blocked", "sham", "adjacent"),
    ("blocked", "adjacent", "solo", "sham"),
    ("adjacent", "sham", "blocked", "solo"),
    ("sham", "solo", "adjacent", "blocked"),
)


def run_block(bundle, dest, round_index, mode, manifest, libraries, expected_hashes):
    dest.mkdir()
    roles = ROLES if round_index in (0, 3) else ROLES[::-1]
    solo = mode in ("solo", "solo-sham")
    if solo or mode == "blocked":
        order = [role for role in roles for _ in range(6)]
    else:
        order = [roles[(i // 2 + i % 2) % 2] for i in range(12)]
    condition = Condition()
    ready = set()
    completed = []
    failed = False

    def run_arm(role):
        nonlocal failed
        count = 0
        arm = "control" if mode in ("sham", "solo-sham") else role
        directory = dest / role
        directory.mkdir()
        def scheduled(url, payload):
            nonlocal count
            with condition:
                ready.add(role)
                condition.notify_all()
                def turn():
                    return failed or ((solo or len(ready) == 2)
                                      and order[len(completed)] == role)
                if not condition.wait_for(turn, timeout=360) or failed:
                    raise RuntimeError("Incomplete request schedule")
                start = time.time_ns()
                response, seconds = request(url, payload)
                completed.append(dict(role=role, arm=arm, ordinal=count, seconds=seconds,
                                      start_unix_ns=start, end_unix_ns=time.time_ns()))
                count += 1
                condition.notify_all()
                if not solo and count == 6:
                    if not condition.wait_for(lambda: failed or len(completed) == 12, timeout=360) or failed:
                        raise RuntimeError("Resident peer failed to finish")
                return response, seconds
        try:
            with (directory / "requests.jsonl").open("x") as report:
                measure(Path.cwd(), directory, report, bundle / "kontinuum-serve",
                        libraries[arm], inference_request=scheduled)
            rows = [json.loads(line) for line in (directory / "requests.jsonl").read_text().splitlines()]
            for file in ("kontinuum-serve", "libgambit.dylib", "libkontinuum_substrate.dylib"):
                expected = expected_hashes[arm] if file == "libkontinuum_substrate.dylib" else manifest["files"][file]
                if rows[0]["sha256"][file] != expected:
                    raise ValueError(f"Measured file differs from supplied {file}")
            for file, expected in manifest["model"].items():
                if rows[0]["sha256"][file] != expected:
                    raise ValueError(f"Changed model file {file}")
            if any(row["response"]["choices"][0]["text"] != manifest["output_text"]
                   for row in rows if "response" in row):
                raise ValueError("Unexpected completion")
        except BaseException:
            with condition:
                failed = True
                condition.notify_all()
            raise

    host_before = os.getloadavg()
    if solo:
        for role in roles:
            run_arm(role)
    else:
        with ThreadPoolExecutor(max_workers=2) as pool:
            jobs = [pool.submit(run_arm, role) for role in roles]
            for job in jobs:
                job.result()
    if [trial["role"] for trial in completed] != order:
        raise RuntimeError("Unexpected client order")
    (dest / "order.json").write_text(json.dumps(dict(round=round_index, mode=mode, order=completed,
        host_load_before=host_before, host_load_after=os.getloadavg()), indent=2) + "\n")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("bundle", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--control", type=Path, help="Experimental substrate used only for this test")
    parser.add_argument("--solo-sham", action="store_true",
                        help="Run four single-resident control/control blocks to measure process drift")
    args = parser.parse_args()
    bundle = args.bundle.resolve()
    manifest = json.loads((bundle / "manifest.json").read_text())
    for name, expected in manifest["files"].items():
        if digest(bundle / name) != expected:
            parser.error(f"Corrupt bundle file {name}")
    if not args.solo_sham and not args.control:
        parser.error("Pass --control for a two-implementation crossover")
    current = bundle / "libkontinuum_substrate.dylib"
    libraries = dict(control=args.control or current, candidate=current)
    expected_hashes = {role: digest(library) for role, library in libraries.items()}
    for key in ("DYLD_INSERT_LIBRARIES", "DYLD_PRINT_LIBRARIES", "KONTINUUM_MMA_PREFILL", "KONTINUUM_PROBE_MPS_PREFILL"):
        if os.getenv(key):
            parser.error(f"Unset {key} for release timing")
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=False)
    schedule = [("solo-sham",)] * 4 if args.solo_sham else SCHEDULE
    for i, block in enumerate(schedule):
        for mode in block:
            run_block(bundle, output / f"{i}-{mode}", i, mode, manifest, libraries, expected_hashes)
