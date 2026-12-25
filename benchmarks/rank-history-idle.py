# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""Virtual release times, measured single-worker service and exact delivered results."""
import argparse
from datetime import datetime
import importlib
import json
from pathlib import Path
import zipfile

rank = importlib.import_module("rank-history")
POLICIES = ("eager", "quiet60", "quiet300", "read")


def simulate(meta, stream, blobs, policy, compression, expected):
    base = int(datetime.fromisoformat(meta["start"]).timestamp())
    c = rank.Corpus("patch-bits" if policy == "eager" else "patch-defer-bits", blobs)
    worker = 0
    ticket = None
    acc = dict(writer=0, background=0, reader=0, drain=0)
    reads = []
    background_count = 0
    delay = {"quiet60": 60, "quiet300": 300}.get(policy)
    for e in [dict(type="write", ts=base, edits=meta["initial"].items())] + stream:
        arrival = (e["ts"] - base) * 10**9 // compression
        if ticket:
            deadline, generation = ticket
            begin = max(deadline, worker)
            if begin < arrival:
                assert generation == c.clock
                start = rank.now()
                c.flush()
                duration = rank.now() - start
                worker = begin + duration
                acc["background"] += duration
                background_count += 1
                ticket = None
        begin = max(arrival, worker)
        start = rank.now()
        if e["type"] == "write":
            c.publish(e["edits"])
            duration = rank.now() - start
            worker = begin + duration
            acc["writer"] += duration
            if delay is not None:
                ticket = (worker + delay * 10**9, c.clock)
        else:
            rows, _ = c.query(e["q"])
            pending = rank.Delivery(c.clock, 1, rows)
            delivered = rank.deliver(pending, c.clock, 1)
            duration = rank.now() - start
            worker = begin + duration
            acc["reader"] += duration
            ticket = None
            assert delivered == expected[len(reads)]
            reads.append([worker - arrival, begin - arrival, duration, delivered])
    dirty = len(c.pending)
    start = rank.now()
    c.flush()
    acc["drain"] = rank.now() - start
    assert c.material == c.desired
    return dict(
        cost=acc,
        reads=reads,
        flushes=background_count,
        dirty_at_end=dirty,
        compiled=c.stats["compiled_blobs"],
        source_bytes=c.stats["source_bytes"],
        fragment_peak=c.fragments.peak,
    )


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("repo", type=Path)
    ap.add_argument("archive", type=Path)
    args = ap.parse_args()
    with zipfile.ZipFile(args.archive) as z:
        data = json.loads(z.read("trace.json"))
    meta = data["meta"]
    assert meta["pin"] == rank.trace.PIN
    blobs = rank.trace.load_blobs(
        args.repo,
        list(meta["initial"].values())
        + [
            b
            for e in data["events"]
            if e["type"] == "write"
            for _, b in e["edits"]
            if b
        ],
    )
    stream = dict(rank.workloads(data))["followup"]
    gold = rank.oracle(args.repo, meta, stream, blobs, {}, {})
    for compression, repeats in [(1, 3), (1000000, 1)]:
        for t in range(repeats):
            for i in range(len(POLICIES)):
                p = POLICIES[(t + i) % len(POLICIES)]
                print(
                    json.dumps(
                        dict(
                            plan=p,
                            compression=compression,
                            trial=t,
                            **simulate(meta, stream, blobs, p, compression, gold)
                        ),
                        separators=(",", ":"),
                    ),
                    flush=True,
                )


if __name__ == "__main__":
    main()
