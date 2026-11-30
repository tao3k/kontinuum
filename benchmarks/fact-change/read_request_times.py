#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""Reconcile serial 2048/24 client requests, scheduler boundaries and device clocks."""

import argparse
import json
from pathlib import Path
from statistics import median


def report(directory):
    rows = [json.loads(s) for s in (directory / "requests.jsonl").read_text().splitlines()]
    requests = {r["response"]["id"]: r for r in rows if "phase" in r}
    expected = [(2047, 0, 2046, 0, 0)] + [(1, p, p, 0, 1) for p in range(2047, 2071)]
    waves = []
    trials = {}
    for line in (directory / "server.log").read_text().splitlines():
        words = line.split()
        if words[:1] == ["AUDIT_GPU"]:
            size, first, last, mask, logits = map(int, words[1:6])
            start, end = map(float, words[6:])
            if (end <= start or start <= 0 or (waves and start < waves[-1][2])
                    or (size, first, last, mask, logits) != expected[len(waves)]):
                raise ValueError(f"unexpected GPU dispatch: {line}")
            waves.append(((end - start) * 1000, start, end))
        elif words[:1] == ["AUDIT_REQUEST"]:
            rid = words[1]
            if rid in trials or len(waves) != len(expected):
                raise ValueError(f"incomplete/duplicate trace for {rid}")
            queued, admitted, finishing, published, native = map(float, words[2:])
            if not queued <= admitted <= finishing <= published:
                raise ValueError(f"invalid scheduler boundaries: {line}")
            req = requests[rid]
            if req["response"]["usage"] != dict(prompt_tokens=2048, completion_tokens=24,
                                                total_tokens=2072) or req["response"]["kontinuum"]["radix_ttl_hit"]:
                raise ValueError("unexpected token count or cache hit")
            wall = req["seconds"] * 1000
            native *= 1000
            durations = [w[0] for w in waves]
            phases = {
                "prefill_gpu": durations[0] + durations[1],
                "decode_gpu": sum(durations[2:]),
                "native_outside_gpu": native - sum(durations),
                "queue": (admitted - queued) * 1000,
                "scheduler_outside_native": (finishing - admitted) * 1000 - native,
                "finish": (published - finishing) * 1000,
                "outside_queue_to_publish": wall - (published - queued) * 1000,
            }
            if min(phases.values()) < 0 or abs(sum(phases.values()) - wall) > 0.001:
                raise ValueError(f"unreconciled request {rid}: {phases}")
            trials[rid] = dict(phase=req["phase"], request=req["request"], wall_ms=wall,
                               times_ms=phases, first_output_wave_gpu_ms=durations[1])
            waves.clear()
        elif words[:1] == ["AUDIT_IDS"]:
            rid = words[1]
            ids = [int(i) for i in line.split("(", 1)[1].rstrip(")").split()]
            if len(ids) != 24 or "ids" in trials[rid]:
                raise ValueError(f"invalid token trace for {rid}")
            trials[rid]["ids"] = ids
    if waves or trials.keys() != requests.keys() or any("ids" not in t for t in trials.values()):
        raise ValueError("unattributed or missing request data")
    measured = [t for t in trials.values() if t["phase"] == "measured"]
    if len(measured) != 5:
        raise ValueError("expected five measured requests")
    middle = median(r["wall_ms"] for r in measured)
    return dict(trials=list(trials.values()), median_wall_trial=next(t for t in measured if t["wall_ms"] == middle))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    print(json.dumps(report(parser.parse_args().directory), indent=2))
