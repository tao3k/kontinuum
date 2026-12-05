# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""Check archived integration coverage and print costs with matched trial denominators."""
import json
from pathlib import Path
from statistics import median
import sys
from zipfile import ZipFile


def paired(before, after):
    return median(x / y for x, y in zip(before, after))


FILES = ("results.json", "slice.json", "slice-no-hinting.json", "joint.json")


def read(path):
    if path.is_dir():
        return tuple(json.loads((path / name).read_text()) for name in FILES)
    with ZipFile(path) as archive:
        assert archive.testzip() is None
        return tuple(json.loads(archive.read(name)) for name in FILES)


def identity(data, slices, corrected, joint):
    inputs = [(r["source"], r["sha256"], r["pages"]) for r in data["manifest"]["editions"]]
    outcomes = [(r["corpus"],r["edition"],r["arm"],r["trial"],r["calls"],r["hits"]) for r in data["runs"]]
    rendered = [(r["trial"], r["arm"], r["edition"], [(p["rgb_sha"],p["rgb_diff"],p["resized_diff"])
                for p in r["pages"]]) for r in slices + corrected]
    delivered = [(r["trial"],r["arm"],r["edition"],[(p["hit"],p["exact"],p["sha"]) for p in r["pages"]]) for r in joint]
    return inputs, data["reference"], outcomes, rendered, delivered


def report(path, frozen=None):
    data, slices, corrected, joint = read(path)
    if frozen is not None:
        assert identity(data, slices, corrected, joint) == identity(*read(frozen)), "frozen observation drift"
    print(data["versions"])
    arms = ["full", "previous", "lru", "four", "batch4", "one", "one-lru"]
    counts = {"pdf": [15,16,16,15,15,15,15], "svg": [1]*8}
    seen = set()
    for corpus, sizes in counts.items():
        reference = data["reference"][corpus]
        manifest = [x for x in data["manifest"]["editions"] if x["corpus"] == corpus]
        assert [len(x["pages"]) for x in manifest] == sizes
        expected = [(ed, p) for ed,n in enumerate(sizes,1) for p in range(1,n+1)]
        assert [(r["edition"],r["page"]) for r in reference["receipts"]] == expected
        assert [(r["edition"],r["page"],r["quadrant"]) for r in reference["batches"]] == [
            (ed,p,q) for ed,p in expected for q in range(4)]
        for row, rec in zip(reference["batches"], (r for r in reference["receipts"] for _ in range(4))):
            q = row["quadrant"]
            assert row["exact"] == (rec["crops"][q] == rec["batch4"][q])
        pairs = reference["pairs"]
        assert [(r["edition"],r["page"]) for r in pairs] == [
            (ed,p) for ed,n in enumerate(sizes[1:],2) for p in range(1,1+min(n,sizes[ed-2]))]
        for r in pairs:
            assert all(0 <= r[k] <= r["same"] <= 196 for k in ("embed_diff","first_diff","final_diff"))
            assert ("witness" in r) == (r["final_diff"] > 0)
        print(corpus, "paired pages, identical pages, unchanged patches, projection/first/final/CLS differences:",
              len(pairs), sum(r["same"] == 196 for r in pairs), sum(r["same"] for r in pairs),
              *[sum(r[k] for r in pairs) for k in ("embed_diff","first_diff","final_diff","cls_diff")])
        totals = {}
        shared = sum(r["render_s"] * 1000 + r["stage_ns"] / 1e6 for r in manifest)
        print("One-time staged rendering + decode/manifest (ms)", round(shared, 2))
        for arm in arms:
            all_ns, seed_ns, warm_ns, pre_ns = [], [], [], []
            for t in range(5):
                rows = [r for r in data["runs"] if (r["corpus"],r["arm"],r["trial"]) == (corpus,arm,t)]
                assert [(r["edition"],len(r["ns"])) for r in rows] == list(enumerate(sizes,1))
                for r in rows:
                    key = (corpus,arm,t,r["edition"])
                    assert key not in seen
                    seen.add(key)
                    assert r["calls"] + r["hits"] == len(r["ns"]) * (4 if arm == "four" else 1)
                    assert min(r["ns"]) > 0 and r["preprocess_ns"] <= sum(r["ns"])
                trace = [sum(r["ns"]) / 1e6 for r in rows]
                all_ns.append(sum(trace))
                seed_ns.append(trace[0])
                warm_ns.append(sum(trace[1:]))
                pre_ns.append(sum(r["preprocess_ns"] for r in rows) / 1e6)
            totals[arm] = all_ns
            print(f"{arm:8} ms total/seed/revisions/resize {median(all_ns):8.2f} {median(seed_ns):7.2f} "
                  f"{median(warm_ns):8.2f} {median(pre_ns):7.2f}, hits {sum(r['hits'] for r in rows)}, "
                  f"peak retained input+output {max(r['retained_payload_peak'] for r in rows)} bytes")
        for a,b in (("full","previous"), ("full","lru"), ("four","one-lru"), ("batch4","one-lru"), ("one","one-lru")):
            print(f"{a}/{b} paired {paired(totals[a],totals[b]):.3f}, "
                  f"including shared acquisition (modeled) "
                  f"{paired([shared+x for x in totals[a]],[shared+y for y in totals[b]]):.3f}")
    assert len(seen) == len(data["runs"]) == 525
    for mode, observations in (("hinting on", slices), ("hinting off", corrected)):
        print(mode)
        report_slices(observations, counts["pdf"])
    report_joint(joint, data["reference"]["pdf"]["receipts"], counts["pdf"])


def report_slices(slices, sizes):
    assert len(slices) == 105
    rates = {}
    signatures = {}
    for arm in ("full","slice","halo16"):
        costs = []
        pattern = None
        for trial in range(5):
            rows = [r for r in slices if r["arm"] == arm and r["trial"] == trial]
            assert [(r["edition"], len(r["pages"])) for r in rows] == list(enumerate(sizes,1))
            for r in rows:
                assert [p["page"] for p in r["pages"]] == list(range(1,len(r["pages"])+1))
            current = [(p["rgb_sha"], p["rgb_diff"], p["resized_diff"]) for r in rows for p in r["pages"]]
            if pattern is not None:
                assert current == pattern
            pattern = current
            costs.append(sum(r["open_ns"] + r["close_ns"] + sum(p["ns"] for p in r["pages"]) for r in rows) / 1e6)
        rates[arm] = costs
        signatures[arm] = [sha for sha,_,_ in pattern]
        print("resident", arm, "all editions ms", round(median(costs),2), "mismatched pages RGB/resized",
              sum(raw > 0 for _,raw,_ in pattern),sum(n > 0 for _,_,n in pattern),
              "different from native full", sum(a != b for a,b in zip(signatures["full"], signatures[arm])),
              "paired full/route", round(paired(rates["full"], costs),3))


def report_joint(records, receipts, sizes):
    refs = {(r["edition"],r["page"]):r["crops"][(r["page"]-1)%4] for r in receipts}
    totals = {}
    assert len(records) == 105
    for route in ("full-batch4","full-one-lru","slice-one-lru"):
        elapsed, seeds, warm = [], [], []
        for t in range(5):
            rows = [r for r in records if r["trial"] == t and r["arm"] == route]
            assert [(r["edition"], len(r["pages"])) for r in rows] == list(enumerate(sizes,1))
            for r in rows:
                for index,p in enumerate(r["pages"],1):
                    assert p["page"] == index and 0 <= p["entries"] <= 32
                    assert p["exact"] == (p["sha"] == refs[r["edition"],index])
            times = [(r["open_ns"]+r["close_ns"]+sum(p["ns"] for p in r["pages"]))/1e6 for r in rows]
            elapsed.append(sum(times))
            seeds.append(times[0])
            warm.append(sum(times[1:]))
        totals[route] = elapsed
        bad = sum(not p["exact"] for r in records if r["arm"] == route for p in r["pages"])
        print("joint",route,"ms total/seed/later",*[round(median(a),2) for a in (elapsed,seeds,warm)],
              "mismatches",bad,"paired eager/route",round(paired(totals["full-batch4"],elapsed),3))
    print("joint full-one-lru/slice-one-lru",round(paired(totals["full-one-lru"],totals["slice-one-lru"]),3))


if __name__ == "__main__":
    report(Path(sys.argv[1]), Path(sys.argv[2]) if len(sys.argv) == 3 else None)
