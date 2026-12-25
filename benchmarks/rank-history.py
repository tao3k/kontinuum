# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""Bounded exact ranking over the frozen document editions and demand schedule."""
import argparse
from collections import Counter, OrderedDict
from dataclasses import dataclass
import hashlib
import heapq
import importlib
import json
import re
from pathlib import Path
from time import perf_counter_ns as now
import zipfile

trace = importlib.import_module("rank-history-trace")
K, SHARDS, READER_CAP, INDEX_CAP = 5, 8, 65536, 8 * 1024 * 1024
PLANS = (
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
SPLIT = re.compile(rb"\n[ \t\r]*\n")
EMPTY = {}


def impacts(blob):
    out = {}
    for paragraph in SPLIT.split(blob.lower()):
        for term, count in Counter(trace.WORDS.findall(paragraph)).items():
            w = min(count, 7)
            if w > out.get(term, 0):
                out[term] = w
    return out


def before(rows, n):
    return heapq.nsmallest(n, rows)  # keys are (-score, stable public path)


def relevance(features, q):
    return sum(features.get(t, 0) for t in q)


class LRU:
    """Byte budget in a fixed portable representation, not Python heap bytes."""

    def __init__(self):
        self.entries = OrderedDict()
        self.bytes = self.peak = 0
        self.evictions = 0

    def get(self, key):
        item = self.entries.get(key)
        if item:
            self.entries.move_to_end(key)
            return item[0]

    def put(self, key, value, bytes_used):
        if key in self.entries:
            self.bytes -= self.entries.pop(key)[1]
        if bytes_used > READER_CAP:
            return
        while self.bytes + bytes_used > READER_CAP:
            self.bytes -= self.entries.popitem(last=False)[1][1]
            self.evictions += 1
        self.entries[key] = value, bytes_used
        self.bytes += bytes_used
        self.peak = max(self.bytes, self.peak)


class Corpus:
    def __init__(self, plan, blobs):
        self.fragments = None
        if plan.startswith("patch-"):
            self.fragments = importlib.import_module(
                "rank-history-fragments"
            ).Fragments()
            plan = plan.removeprefix("patch-")
        self.plan, self.blobs = plan, blobs
        self.deferred = plan.startswith("defer")
        self.bitmode = plan in ("bits", "term-view", "defer-bits", "defer-view")
        self.watch = plan in ("term-view", "defer-view")
        self.wants_stamps = plan in ("five", "six", "shards")
        self.clock = self.members = self.visible = self.narrow = 0
        self.desired, self.material, self.docs, self.ids = {}, {}, {}, {}
        self.ordered = []
        self.paths, self.changed, self.shard = [], [], []
        self.generations = [0] * SHARDS
        self.pending = set()
        self.material_version = 0
        self.columns, self.epochs = {}, {}
        self.lru = LRU()
        self.stats = Counter()

    def publish(self, edits):
        self.clock += 1
        for path, blob in edits:
            if blob is None:
                self.desired.pop(path)
            else:
                self.desired[path] = blob
            if self.deferred:
                self.pending.add(path)
            else:
                self.update(path, blob)
        if not self.deferred:
            self.ordered = sorted(self.docs)
        self.stats["writes"] += 1

    def flush(self):
        if self.pending:
            for p in sorted(self.pending):
                self.update(p, self.desired.get(p))
            self.pending.clear()
            self.ordered = sorted(self.docs)

    def update(self, p, blob):
        if self.material.get(p) == blob:
            self.stats["cancelled_write"] += 1
            return
        self.material_version += 1
        if p not in self.ids:
            self.ids[p] = len(self.paths)
            self.paths.append(p)
            self.changed.append(0)
            self.shard.append(hashlib.sha256(p.encode()).digest()[0] % SHARDS)
        i = self.ids[p]
        bit = 1 << i
        if self.wants_stamps:
            self.changed[i] = self.clock
            self.generations[self.shard[i]] = self.clock
        old = self.docs.get(p, EMPTY)
        if (p in self.docs) != (blob is not None):
            self.members = self.clock
        diff = None
        if blob is None:
            if self.fragments:
                self.fragments.pop(p)
            self.material.pop(p)
            self.docs.pop(p)
            self.visible &= ~bit
            self.narrow &= ~bit
            fresh = EMPTY
        else:
            b = self.blobs[blob]
            self.stats["source_bytes"] += len(b)
            self.stats["compiled_blobs"] += 1
            if self.fragments and p in self.material:
                fresh, diff = self.fragments.update(
                    p, b, self.material[p], blob, old, SPLIT, trace.WORDS
                )
            else:
                fresh = impacts(b)
            self.docs[p] = fresh
            self.material[p] = blob
            self.visible |= bit
            if not p.startswith("docs/bench-results/"):
                self.narrow |= bit
        if self.bitmode or self.plan == "postings":
            for term in old.keys() | fresh.keys() if diff is None else diff:
                a, b = old.get(term, 0), fresh.get(term, 0)
                if a == b:
                    continue
                if self.bitmode:
                    planes = self.columns.setdefault(term, [0, 0, 0])
                    flips = a ^ b
                    for j in range(3):
                        if flips & (1 << j):
                            planes[j] ^= bit
                    if not any(planes):
                        del self.columns[term]
                else:
                    posting = self.columns.setdefault(term, {})
                    if b:
                        posting[p] = b
                    else:
                        del posting[p]
                        if not posting:
                            del self.columns[term]
                if self.watch:
                    # Only live terms need epochs. Disappearance maps to zero;
                    # any reappearance receives a strictly newer generation.
                    if term in self.columns:
                        self.epochs[term] = self.clock
                    else:
                        self.epochs.pop(term, None)

    def index_bytes(self):
        # IDs and generations use 32 and 64 bits. Bitmaps use minimal byte
        # length per plane plus a length field. Source features are common.
        if self.bitmode:
            return sum(
                len(t)
                + 4
                + 12
                + sum((n.bit_length() + 7) // 8 for n in v)
                + (8 if self.watch else 0)
                for t, v in self.columns.items()
            )
        if self.plan == "postings":
            return sum(len(t) + 8 + 5 * len(v) for t, v in self.columns.items())
        if self.wants_stamps:
            return len(self.paths) * 9 + 8 * SHARDS
        return 0

    def score(self, p, q):
        self.stats["doc_scores"] += 1
        return -relevance(self.docs[p], q), p

    def physical(self, q, scope, n):
        def allowed(p):
            return not scope or not p.startswith("docs/bench-results/")

        if self.plan == "postings":
            scores = Counter()
            for t in q:
                scores.update(self.columns.get(t, EMPTY))
            rows = before(((-v, p) for p, v in scores.items() if allowed(p)), n)
            if len(rows) < n:
                for p in self.ordered:
                    if allowed(p) and p not in scores:
                        rows.append((0, p))
                        if len(rows) == n:
                            break
            return rows
        if not self.bitmode:
            return before((self.score(p, q) for p in self.docs if allowed(p)), n)
        # Exact integer addition on bit slices. A Python integer is a bitmap
        # over live stable IDs. Carries propagate disjointly for each document.
        sums = []
        for term in q:
            planes = self.columns.get(term, ())
            for j, bits in enumerate(planes):
                while bits:
                    if j >= len(sums):
                        sums.extend([0] * (j + 1 - len(sums)))
                    sums[j], bits = sums[j] ^ bits, sums[j] & bits
                    j += 1
        tied = self.narrow if scope else self.visible
        assert tied.bit_count() >= n
        better = 0
        remaining = n
        cutoff = 0
        for j in range(len(sums) - 1, -1, -1):
            high = tied & sums[j]
            count = high.bit_count()
            if count >= remaining:
                tied = high
                cutoff |= 1 << j
            else:
                better |= high
                tied ^= high
                remaining -= count
        rows = []
        while better:
            bit = better & -better
            p = self.paths[bit.bit_length() - 1]
            rows.append((-sum(1 << j for j, s in enumerate(sums) if s & bit), p))
            better ^= bit
        rows.sort()
        if tied.bit_count() <= 32:
            ties = []
            while tied:
                b = tied & -tied
                ties.append(self.paths[b.bit_length() - 1])
                tied ^= b
            rows.extend((-cutoff, p) for p in sorted(ties)[:remaining])
        else:
            for p in self.ordered:
                if tied & (1 << self.ids[p]):
                    rows.append((-cutoff, p))
                    if len(rows) == n:
                        break
        assert len(rows) == n
        return rows

    def query(self, q, scope=0):
        self.flush()
        if self.plan in ("full", "defer-full", "postings", "bits", "defer-bits"):
            return self.physical(q, scope, K), "fresh"
        key = scope, q
        extra = 12 + sum(2 + len(t) for t in q)
        entry = self.lru.get(key)
        if self.watch:
            stamps = tuple(self.epochs.get(t, 0) for t in q)
            if entry:
                old, topology, rows = entry
                if old == stamps and (rows[-1][0] < 0 or topology == self.members):
                    return rows, "proved"
            rows = self.physical(q, scope, K)
            self.lru.put(
                key,
                (stamps, self.members, rows),
                extra + len(q) * 8 + 8 + 12 * len(rows),
            )
            return rows, "refresh" if entry else "cold"
        if self.plan == "shards":
            pieces = {}
            refreshed = 0
            for part, generation in enumerate(self.generations):
                if entry and entry[part][0] == generation:
                    pieces[part] = entry[part]
                    continue
                refreshed += 1
                pieces[part] = (
                    generation,
                    before(
                        (
                            self.score(p, q)
                            for p in self.docs
                            if self.shard[self.ids[p]] == part
                            and (not scope or not p.startswith("docs/bench-results/"))
                        ),
                        K,
                    ),
                )
            self.lru.put(
                key, pieces, extra + sum(8 + len(x[1]) * 12 for x in pieces.values())
            )
            rows = before((r for _, items in pieces.values() for r in items), K)
            return rows, "cold" if not entry else "repair" if refreshed else "proved"
        width = K + (self.plan == "six")
        rows = None
        state = "cold"
        if entry:
            epoch, old = entry
            if epoch == self.clock:
                return old[:K], "proved"
            changed = {self.paths[i] for i, g in enumerate(self.changed) if g > epoch}
            candidates = [r for r in old if r[1] not in changed]
            candidates.extend(
                self.score(p, q)
                for p in changed
                if p in self.docs
                and (not scope or not p.startswith("docs/bench-results/"))
            )
            good = before((r for r in candidates if r <= old[-1]), width)
            if len(good) >= K:
                rows = good
            state = "repair" if rows is not None else "fallback"
        if rows is None:
            rows = self.physical(q, scope, width)
        self.lru.put(key, (self.clock, rows), extra + 8 + 12 * len(rows))
        return rows[:K], state


def oracle_features(blob):
    # Independent parser and accumulator. Consecutive nonempty lines form
    # one patch. Each row contributes the highest frequency over patches.
    result = {}
    patch = {}
    for line in blob.lower().split(b"\n") + [b""]:
        if line.strip(b" \r\t"):
            for word in re.findall(rb"[a-z0-9]{2,}", line):
                patch[word] = patch.get(word, 0) + 1
        elif patch:
            for word, count in patch.items():
                result[word] = min(7, max(count, result.get(word, 0)))
            patch = {}
    return result


def workloads(trace_data):
    events = trace_data["events"]
    for kind in ("standing", "followup", "grant-control"):
        seq = 0
        stream = []
        for e in events:
            if e["type"] == "write":
                stream.append(e)
                continue
            terms = e["title"] + (e["extra"] if kind == "followup" else [])
            q = tuple(sorted(t.encode() for t in terms))
            scope = int(kind == "grant-control" and seq % 3 == 1)
            revoked = kind == "grant-control" and seq % 11 == 0
            stream.append(dict(e, q=q, scope=scope, revoked=revoked))
            seq += 1
        yield kind, stream


def oracle(repo, meta, stream, blobs, features, trees):
    rev = meta["base"]
    expected = []
    active = meta["initial"].copy()
    for event in stream:
        if event["type"] == "write":
            rev = event["rev"]
            for p, b in event["edits"]:
                if b is None:
                    del active[p]
                else:
                    active[p] = b
            continue
        if rev not in trees:
            trees[rev] = trace.tree(repo, rev)
        inventory = trees[rev]
        assert inventory == active
        rows = []
        for path, b in inventory.items():
            if event["scope"] and path.startswith("docs/bench-results/"):
                continue
            if b not in features:
                features[b] = oracle_features(blobs[b])
            rows.append((-sum(features[b].get(t, 0) for t in event["q"]), path))
        expected.append(sorted(rows)[:K])
    return expected


@dataclass(frozen=True)
class Delivery:
    generation: int
    grant: int
    rows: list


def deliver(pending, current, grant):
    if pending.generation != current or pending.grant != grant:
        return None
    return pending.rows


def run(plan, meta, stream, blobs, expected):
    c = Corpus(plan, blobs)
    start = now()
    c.publish(meta["initial"].items())
    init = now() - start
    reads, writes = [], []
    seen = {}
    current_grant = 0
    current_scope = 0
    peak_index = 0

    accounting_version = -1
    packed_index = 0

    def storage():
        nonlocal peak_index, accounting_version, packed_index
        if accounting_version != c.material_version:
            packed_index = c.index_bytes() + (c.fragments.bytes if c.fragments else 0)
            accounting_version = c.material_version
        peak_index = max(peak_index, packed_index + 4 * len(c.pending))
        assert peak_index <= INDEX_CAP

    storage()
    for e in stream:
        if e["type"] == "write":
            t = now()
            c.publish(e["edits"])
            writes.append(now() - t)
            storage()
        else:
            seq = len(reads)
            key = e["scope"], e["q"]
            prior = seen.get(key)
            t = now()
            rows, state = c.query(e["q"], e["scope"])
            if current_scope != e["scope"]:
                current_grant += 1
                current_scope = e["scope"]
            pending = Delivery(c.clock, current_grant, rows)
            if e["revoked"]:
                current_grant += 1
            answer = deliver(pending, c.clock, current_grant)
            ns = now() - t
            assert rows == expected[seq] and answer == (
                None if e["revoked"] else expected[seq]
            )
            assert deliver(pending, c.clock + 1, current_grant) is None
            reads.append(
                [
                    ns,
                    state,
                    prior is not None and prior != c.clock,
                    rows if answer is not None else None,
                ]
            )
            seen[key] = c.clock
            storage()
    if c.fragments:
        c.stats.update(
            fragment_peak=c.fragments.peak,
            fragment_evictions=c.fragments.evicted,
            fragment_oversize=c.fragments.oversize,
        )
    return dict(
        init=init,
        writes=writes,
        reads=reads,
        stats=dict(c.stats),
        reader_peak=c.lru.peak,
        index_peak=peak_index,
        evictions=c.lru.evictions,
        unread_final_dirty=len(c.pending),
    )


def controls():
    raw = {"base": b"word", "other": b"else", "mixed": b"word word"}
    q = (b"word",)
    c = Corpus("defer-view", raw)
    c.publish([(p, "base") for p in "bcdef"])
    first, _ = c.query(q)
    c.publish([("a", "other")])
    rows, state = c.query(q)
    assert rows == first and state == "proved"
    empty = (b"absent",)
    old, _ = c.query(empty)
    c.publish([("0", "other")])
    rows, state = c.query(empty)
    assert rows != old and rows[0] == (0, "0") and state == "refresh"
    c.publish([("b", "mixed")])
    assert c.query(q)[0][0] == (-2, "b")
    c.publish([("b", "base")])
    assert c.query(q)[0] == first

    # Two equal winners, removal of one, removal of the last one and
    # restoration exercise exact multiset downdates in the compiled view.
    patches = importlib.import_module("rank-history-fragments").Fragments()
    old = {}
    prior = "initial"
    for i, (blob, weight) in enumerate(
        [
            (b"w0 w0\n\nw0 w0\n\nw0", 2),
            (b"w0 w0\n\nw0", 2),
            (b"w0", 1),
            (b"else", 0),
            (b"w0 w0", 2),
        ]
    ):
        rev = str(i)
        old, _ = patches.update("p", blob, prior, rev, old, SPLIT, trace.WORDS)
        assert old == oracle_features(blob) and old.get(b"w0", 0) == weight
        prior = rev
    marker = Delivery(8, 7, first)
    assert (
        deliver(marker, 8, 7) == first
        and deliver(marker, 8, 9) is None
        and deliver(marker, 9, 7) is None
    )


def main():
    controls()
    ap = argparse.ArgumentParser()
    ap.add_argument("repo", type=Path)
    ap.add_argument("trace", type=Path)
    ap.add_argument("--repeats", type=int, default=5)
    ap.add_argument("--fragments", action="store_true")
    ap.add_argument("--rss", help="run one standing-query plan in an isolated process")
    args = ap.parse_args()
    plans = (
        PLANS
        if not args.fragments
        else (
            "full",
            "patch-full",
            "bits",
            "patch-bits",
            "defer-full",
            "patch-defer-full",
            "defer-bits",
            "patch-defer-bits",
        )
    )
    if args.trace.suffix == ".zip":
        with zipfile.ZipFile(args.trace) as z:
            data = json.loads(z.read("trace.json"))
    else:
        data = json.loads(args.trace.read_text())
    meta = data["meta"]
    assert (
        meta["pin"] == trace.PIN
        and trace.tree(args.repo, meta["base"]) == meta["initial"]
    )
    blobs = trace.load_blobs(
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
    if args.rss:
        import resource
        import sys

        assert args.rss in set(PLANS) | {
            "patch-bits",
            "patch-defer-bits",
            "patch-full",
            "patch-defer-full",
            "defer-full",
        }
        assert sys.platform == "darwin" and args.trace.suffix == ".zip"
        with zipfile.ZipFile(args.trace) as z, z.open("runs.jsonl") as f:
            reference = json.loads(f.readline())
        assert reference["kind"] == "oracle" and reference["cohort"] == "standing"
        gold = [[tuple(item) for item in row] for row in reference["gold"]]
        _, stream = next(workloads(data))
        prepared = resource.getrusage(resource.RUSAGE_SELF).ru_maxrss
        record = run(args.rss, meta, stream, blobs, gold)
        print(
            json.dumps(
                dict(
                    plan=args.rss,
                    prepared_rss=prepared,
                    peak_rss=resource.getrusage(resource.RUSAGE_SELF).ru_maxrss,
                    index_peak=record["index_peak"],
                    reader_peak=record["reader_peak"],
                )
            )
        )
        return
    features, trees = {}, {}
    for cohort, stream in workloads(data):
        gold = oracle(args.repo, meta, stream, blobs, features, trees)
        print(json.dumps(dict(kind="oracle", cohort=cohort, gold=gold)), flush=True)
        for trial in range(1 if cohort == "grant-control" else args.repeats):
            for i in range(len(plans)):
                plan = plans[(i + trial) % len(plans)]
                record = run(plan, meta, stream, blobs, gold)
                print(
                    json.dumps(
                        dict(
                            kind="trial",
                            cohort=cohort,
                            plan=plan,
                            trial=trial,
                            **record
                        ),
                        separators=(",", ":"),
                    ),
                    flush=True,
                )


if __name__ == "__main__":
    main()
