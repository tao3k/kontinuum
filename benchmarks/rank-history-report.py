# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""Check complete archived schedules and reconstruct their cost and coverage tables."""
from collections import Counter
from itertools import product
import json
import hashlib
import math
from statistics import median
import sys
import zipfile

BASE = (
    "full",
    "postings",
    "five",
    "six",
    "shards",
    "bits",
    "term-view",
    "defer-bits",
    "defer-view",
)
FRAG = (
    "full",
    "patch-full",
    "bits",
    "patch-bits",
    "defer-full",
    "patch-defer-full",
    "defer-bits",
    "patch-defer-bits",
)


def p95(rows):
    return sorted(rows)[math.ceil(0.95 * len(rows)) - 1]


def total(r):
    return r["init"] + sum(r["writes"]) + sum(x[0] for x in r["reads"])


def load(z, name):
    return [json.loads(x) for x in z.read(name).splitlines()]


def audit(raw, plans, events):
    oracle = {r["cohort"]: r["gold"] for r in raw if r["kind"] == "oracle"}
    records = {
        (r["cohort"], r["trial"], r["plan"]): r for r in raw if r["kind"] == "trial"
    }
    assert len(records) + len(oracle) == len(raw)
    assert set(records) == {
        (c, t, p)
        for c in ("standing", "followup", "grant-control")
        for t in range(1 if c == "grant-control" else 5)
        for p in plans
    }
    read_events = [e for e in events if e["type"] == "read"]
    for (cohort, trial, plan), r in records.items():
        assert len(r["reads"]) == len(oracle[cohort]) == len(read_events)
        assert len(r["writes"]) == len(events) - len(read_events)
        assert min([r["init"]] + r["writes"] + [x[0] for x in r["reads"]]) > 0
        assert r["index_peak"] <= 8 * 1024**2 and r["reader_peak"] <= 65536
        for i, (expected, read) in enumerate(
            zip(oracle[cohort], r["reads"], strict=True)
        ):
            assert len(expected) == 5 and expected == sorted(expected)
            assert len({item[1] for item in expected}) == 5
            assert read[3] == (
                None if cohort == "grant-control" and i % 11 == 0 else expected
            )
    print(
        "verified",
        len(records),
        "traces",
        sum(len(r["reads"]) for r in records.values()),
        "reads",
    )
    for cohort in ("standing", "followup"):
        for plan in plans:
            rs = [records[cohort, t, plan] for t in range(5)]
            one = rs[0]
            ms = lambda x: round(x / 1e6, 3)
            wall = [total(r) for r in rs]
            times = [x[0] for r in rs for x in r["reads"]]
            print(
                cohort,
                plan,
                "total_ms",
                ms(median(wall)),
                "paired",
                round(
                    median(
                        total(records[cohort, t, "full"]) / wall[t] for t in range(5)
                    ),
                    3,
                ),
                "init",
                ms(median(r["init"] for r in rs)),
                "writes",
                ms(median(sum(r["writes"]) for r in rs)),
                "reads",
                ms(median(sum(x[0] for x in r["reads"]) for r in rs)),
                "p95",
                ms(p95(times)),
                "first",
                ms(median(r["reads"][0][0] for r in rs)),
                "peak_index",
                one["index_peak"],
                "peak_reader",
                one["reader_peak"],
                "evictions",
                one["evictions"],
                "states",
                dict(Counter(x[1] for x in one["reads"])),
            )
        # Optimistically give all repeated query execution away for free;
        # the writer and cold preparations continue to cost their original amounts.
        score = []
        for t in range(5):
            r = records[cohort, t, "full"]
            keys = set()
            saved = 0
            for event, read in zip(read_events, r["reads"], strict=True):
                q = tuple(
                    sorted(
                        event["title"]
                        + (event["extra"] if cohort == "followup" else [])
                    )
                )
                if q in keys:
                    saved += read[0]
                keys.add(q)
            score.append(
                (
                    saved / total(r),
                    saved / sum(x[0] for x in r["reads"]),
                    total(r) / (total(r) - saved),
                )
            )
        print(
            "free-repeat ceiling",
            cohort,
            *[round(median(row[j] for row in score), 4) for j in range(3)]
        )
    return oracle


def audit_idle(rows, gold):
    plans = ("eager", "quiet60", "quiet300", "read")
    runs = {(r["compression"], r["trial"], r["plan"]): r for r in rows}
    assert len(rows) == len(runs) == 16
    assert set(runs) == {
        (c, t, p) for c, n in ((1, 3), (1000000, 1)) for t in range(n) for p in plans
    }
    for r in rows:
        assert len(r["reads"]) == len(gold)
        for (response, wait, service, answer), expected in zip(
            r["reads"], gold, strict=True
        ):
            assert response == wait + service and answer == expected
    for c, n in ((1, 3), (1000000, 1)):
        for plan in plans:
            rs = [runs[c, t, plan] for t in range(n)]
            print(
                "timer",
                c,
                plan,
                "service_ms",
                round(median(sum(r["cost"].values()) for r in rs) / 1e6, 3),
                "writer_ms",
                round(median(r["cost"]["writer"] for r in rs) / 1e6, 3),
                "background_ms",
                round(median(r["cost"]["background"] for r in rs) / 1e6, 3),
                "p95_ms",
                round(p95([x[0] for r in rs for x in r["reads"]]) / 1e6, 3),
                "max_ms",
                round(max(x[0] for r in rs for x in r["reads"]) / 1e6, 3),
                "batches",
                rs[0]["flushes"],
                "compiled",
                rs[0]["compiled"],
                "dirty_at_end",
                rs[0]["dirty_at_end"],
            )


def main():
    with zipfile.ZipFile(sys.argv[1]) as z:
        assert z.testzip() is None
        tr = json.loads(z.read("trace.json"))
        assert (
            hashlib.sha256(z.read("trace.json")).hexdigest()
            == "5a9511429efc005a490eb794f05f248e406882a548650d4ce15e269b1dbce8d2"
        )
        initial = load(z, "runs.jsonl")
        final = load(z, "main-final.jsonl")
        a = audit(initial, BASE, tr["events"])
        assert audit(final, BASE, tr["events"]) == a
        for left, right in zip(initial, final, strict=True):
            if left["kind"] == "trial":
                for f in (
                    "plan",
                    "cohort",
                    "trial",
                    "stats",
                    "evictions",
                    "reader_peak",
                ):
                    assert left[f] == right[f]
                assert [x[1:] for x in left["reads"]] == [x[1:] for x in right["reads"]]
        b = audit(load(z, "fragments.jsonl"), FRAG, tr["events"])
        assert a == b
        audit_idle(load(z, "idle.jsonl"), a["followup"])
        rss = load(z, "rss.jsonl")
        assert len(rss) == 6 and {r["plan"] for r in rss} == {
            "full",
            "five",
            "bits",
            "defer-bits",
            "patch-bits",
            "patch-defer-bits",
        }
        for r in rss:
            assert r["peak_rss"] >= r["prepared_rss"] > 0
            print("rss", r["plan"], r["peak_rss"], r["prepared_rss"])


if __name__ == "__main__":
    main()
