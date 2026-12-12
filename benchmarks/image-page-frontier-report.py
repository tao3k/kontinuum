# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""Verify archived trial coverage and exact scores, then print paired timing tables."""
import argparse
import json
import math
import statistics
import zipfile
from itertools import product

median = statistics.median


def p95(values):
    ordered = sorted(values)
    return ordered[math.ceil(0.95 * len(ordered)) - 1]


def keyed(rows, fields):
    by_key = {tuple(r[f] for f in fields): r for r in rows}
    assert len(by_key) == len(rows), "duplicate trial or oracle"
    return by_key


def same(row, oracle, k=5):
    assert row["ids"] == oracle["ids"][:k] and row["scores"] == oracle["scores"][:k]
    assert row["ids"] == sorted(
        set(row["ids"]), key=lambda i: (-row["scores"][row["ids"].index(i)], i)
    )


def study(rows):
    manifest = rows[0]
    chosen = manifest["chosen"]
    assert len(chosen) == len(set(chosen)) == 32 and manifest["repeats"] == 5
    hold = chosen[8:]
    gold = keyed([r for r in rows if r["kind"] == "oracle"], ["qid"])
    assert set(gold) == {(q,) for q in chosen}
    runs = keyed([r for r in rows if r["kind"] == "single"], ["qid", "trial", "mode"])
    modes = ["baseline", "host", "device", "simd32", "simd16", "post16", "post64"]
    assert set(runs) == set(product(chosen, range(5), modes))
    for (q, _, _), r in runs.items():
        same(r, gold[q,])
    for mode in modes:
        rs = [runs[q, t, mode] for q, t in product(hold, range(5))]
        ms = [r["ms"] for r in rs]
        print(
            "single",
            mode,
            round(median(ms), 3),
            round(p95(ms), 3),
            round(
                median(
                    runs[r["qid"], r["trial"], "baseline"]["ms"] / r["ms"] for r in rs
                ),
                3,
            ),
        )
        if mode.startswith("post"):
            print(
                "post counts",
                mode,
                {
                    k: median(r[k] for r in rs)
                    for k in (
                        "pages",
                        "lists",
                        "rows",
                        "cells",
                        "pairs",
                        "summary_bytes",
                    )
                },
                "dense",
                sum(r["dense"] for r in rs),
            )
    diag = [r for r in rows if r["kind"] == "diagnostic" and r["qid"] in hold]
    for c in (16, 64):
        d = [r for r in diag if r["count"] == c]
        assert len(d) == len(hold)
        for assumption in ("incumbent", "witness"):
            print(
                "diagnostic",
                c,
                assumption,
                {
                    k: median(r[assumption][k] for r in d)
                    for k in ("pages", "lists", "rows")
                },
            )
    cheapest = next(r["winner"] for r in rows if r["kind"] == "calibration")
    policies = [(m, w) for w in (1, 2, 4, 8) for m in ("host", "device")] + [
        ("baseline", 1)
    ]
    if cheapest not in ("host", "device", "baseline"):
        policies.append((cheapest, 1))
    batches = keyed(
        [r for r in rows if r["kind"] == "cohort"], ["cohort", "trial", "mode", "width"]
    )
    assert set(batches) == {
        (c, t, m, w) for c, t in product(range(3), range(5)) for m, w in policies
    }
    for (c, _, _, _), r in batches.items():
        assert len(r["steps"]) == len(r["results"]) == 8 and r["steps"] == sorted(
            r["steps"]
        )
        for q, result in zip(hold[c * 8 : c * 8 + 8], r["results"], strict=True):
            same(result, gold[q,])
    for m, w in policies:
        rs = [batches[c, t, m, w] for c, t in product(range(3), range(5))]
        ms = [r["ms"] for r in rs]
        print(
            "cohort",
            m,
            w,
            *(
                round(x, 3)
                for x in [
                    median(r["steps"][0] for r in rs),
                    median(ms),
                    p95(ms),
                    8000 / median(ms),
                    median(
                        batches[r["cohort"], r["trial"], "baseline", 1]["ms"] / r["ms"]
                        for r in rs
                    ),
                ]
            ),
            int(median(r["operand_bytes"] for r in rs)),
            int(median(r["host_bytes"] for r in rs))
        )
    print("exact responses", len(runs) + 8 * len(batches))
    return set(chosen)


def editions(rows, initial):
    chosen, targets = rows[0]["chosen"], rows[0]["targets"]
    assert len(set(chosen)) == len(chosen) == 16 and not set(chosen) & set(targets)
    gold = keyed([r for r in rows if r["kind"] == "edition_oracle"], ["qid", "mode"])
    runs = keyed(
        [r for r in rows if r["kind"] == "edition_run"], ["qid", "trial", "mode"]
    )
    plans = ["parent", "capture"]
    if not initial:
        plans.append("capture5")
    for edit in ("delete", "replace"):
        plans += [
            edit + "-" + arm
            for arm in (
                ("full", "repair")
                if initial
                else ("full", "repair", "minimal", "scheme5")
            )
        ]
    assert set(gold) == set(product(chosen + targets, ("parent", "delete", "replace")))
    assert set(runs) == set(product(chosen + targets, range(5), plans))
    for (q, _, mode), r in runs.items():
        e = mode.split("-")[0] if "-" in mode else "parent"
        same(r, gold[q, e], 6 if mode == "capture" else 5)
    for mode in plans:
        baseline = mode.split("-")[0] + "-full" if "-" in mode else "parent"
        rs = [runs[q, t, mode] for q, t in product(chosen, range(5))]
        print(
            "revision",
            mode,
            *(
                round(x, 4)
                for x in [
                    median(r["ms"] for r in rs),
                    p95([r["ms"] for r in rs]),
                    median(
                        runs[r["qid"], r["trial"], baseline]["ms"] / r["ms"] for r in rs
                    ),
                    median(
                        r["ms"] - runs[r["qid"], r["trial"], baseline]["ms"] for r in rs
                    ),
                ]
            ),
            "fallbacks",
            sum(r.get("fallback", 0) for r in rs),
            "target_fallbacks",
            sum(
                runs[q, t, mode].get("fallback", 0)
                for q, t in product(targets, range(5))
            )
        )
    for edit in ("delete", "replace"):
        for q in targets:
            print(
                "target",
                q,
                edit,
                "before",
                gold[q, "parent"]["ids"][:5],
                "after",
                gold[q, edit]["ids"],
            )
        if not initial:
            keys = list(product(chosen, range(5)))
            for arm, cap in (
                ("repair", "capture"),
                ("minimal", "capture5"),
                ("scheme5", "capture5"),
            ):
                ratio = median(
                    (runs[q, t, "parent"]["ms"] + runs[q, t, edit + "-full"]["ms"])
                    / (runs[q, t, cap]["ms"] + runs[q, t, edit + "-" + arm]["ms"])
                    for q, t in keys
                )
                print("parent+child", edit, arm, round(ratio, 3))
    print("exact revision responses", len(runs))
    return set(chosen)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("archive")
    args = parser.parse_args()
    with zipfile.ZipFile(args.archive) as z:
        assert z.testzip() is None

        def read(name):
            return [json.loads(line) for line in z.read(name).splitlines()]

        used = study(read("run.jsonl"))
        a = editions(read("revision-initial.jsonl"), True)
        b = editions(read("revision.jsonl"), False)
        assert a == b and not a & used


if __name__ == "__main__":
    main()
