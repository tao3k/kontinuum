#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""Alternate 2048-to-24 HTTP requests to two resident Kontinuum services, one at a time."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import json
from pathlib import Path
import sys
from threading import Condition

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from sglang_qwen_request import measure, request


def compare(root, output, server, control, candidate, round_index):
    # Pair zero warms both servers. Reverse each successive pair and each round.
    roles = ("control", "candidate")
    order = [roles[(i // 2 + i % 2 + round_index) % 2] for i in range(12)]
    completed = []
    condition = Condition()
    failed = False

    def serve(role, library):
        nonlocal failed
        def scheduled_request(url, payload):
            with condition:
                ready = condition.wait_for(lambda: failed or order[len(completed)] == role, timeout=360)
                if failed or not ready:
                    raise RuntimeError("Paired server failed or timed out")
                response, elapsed = request(url, payload)
                completed.append((role, elapsed))
                condition.notify_all()
                return response, elapsed

        try:
            directory = output / f"{round_index}-{role}"
            directory.mkdir()
            with (directory / "requests.jsonl").open("x") as report:
                measure(root, directory, report, server, library, inference_request=scheduled_request)
        except BaseException:
            with condition:
                failed = True
                condition.notify_all()
            raise

    with ThreadPoolExecutor(max_workers=2) as pool:
        jobs = [pool.submit(serve, role, library) for role, library in zip(roles, (control, candidate))]
        for job in jobs:
            job.result()
    if [role for role, _ in completed] != order:
        raise RuntimeError("Incomplete paired run")
    (output / f"{round_index}-order.json").write_text(json.dumps(completed) + "\n")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("--server", type=Path, required=True)
    parser.add_argument("--control", type=Path, required=True)
    parser.add_argument("--candidate", type=Path, required=True)
    args = parser.parse_args()
    destination = args.output.resolve()
    destination.mkdir(exist_ok=True, parents=True)
    if any(destination.iterdir()):
        parser.error("Use an empty directory for the two service snapshots and timings")
    for i in range(4):
        compare(Path.cwd(), destination, args.server, args.control, args.candidate, i)
