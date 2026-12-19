# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""Paired exact repair and full rebuild measurements for successive corpus editions."""
import argparse
import hashlib
import importlib
import subprocess
from dataclasses import dataclass
from pathlib import Path

import numpy as np
import pyarrow.parquet as pq

frontier = importlib.import_module("image-page-frontier")
base = frontier.base
clock, emit = frontier.clock, frontier.emit
CONTRACT = "infovqa/public/MAXSIM-dyadic-55/descending-score-ascending-public-id"
PARENT = base.SHA["corpus"]


def fingerprint(q):
    return hashlib.sha256(memoryview(np.ascontiguousarray(q))).digest()


@dataclass(frozen=True)
class Receipt:
    parent: str
    query: bytes
    contract: str
    ids: np.ndarray
    scores: np.ndarray


@dataclass(frozen=True)
class Edition:
    parent: str
    revision: str
    changes: tuple
    public: np.ndarray
    index: object
    scan: object


def full(edition, q, k):
    (ans,), _, _ = edition.scan.run(edition.index, [q], "device", clock(), k)
    return edition.public[ans[0]], ans[1]


def capture(edition, q, k=base.K + 1):
    ids, scores = full(edition, q, k)
    return Receipt(edition.revision, fingerprint(q), CONTRACT, ids, scores)


class SchemePrefix:
    def __init__(self):
        self.child = subprocess.Popen(
            [
                "gxi",
                str(Path(__file__).with_name("image-page-plan.ss")),
                "--revision-worker",
            ],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            text=True,
            bufsize=1,
        )
        assert self.child.stdout.readline().strip() == "ready"
        self.seq = 0

    def select(self, receipt, changes):
        self.seq += 1
        prefix = " ".join(
            f"({i} {s})" for i, s in zip(receipt.ids, receipt.scores, strict=True)
        )
        delta = " ".join(f"({i} {v if v is not None else '#f'})" for i, v in changes)
        self.child.stdin.write(f"({self.seq} {base.K} ({prefix}) ({delta}))\n")
        row = self.child.stdout.readline().split()
        assert int(row[0]) == self.seq
        if row[1:] == ["scan"]:
            return None
        result = np.array([int(x) for x in row[1:]], dtype="i8").reshape(base.K, 2)
        return result[:, 0], result[:, 1]

    def close(self):
        self.child.stdin.write("stop\n")
        self.child.stdin.close()
        assert self.child.wait() == 0


def repair(receipt, edition, q, requested, contract, minimal=False, owner=None):
    # Edition is supplied by the corpus writer. Its full inventory represents
    # all changes from its parent. A new operation needs a new coverage check.
    if (
        receipt.parent != edition.parent
        or edition.revision != requested
        or receipt.query != fingerprint(q)
        or receipt.contract != contract
        or len(receipt.ids) < base.K + (0 if minimal else len(edition.changes))
    ):
        raise ValueError("ineligible retained result")
    candidates = dict(zip(receipt.ids.tolist(), receipt.scores.tolist()))
    exact_cells, code_bytes = 0, 0
    changes = dict.fromkeys(i for i, _ in edition.changes)
    for public_id, loc in edition.changes:
        candidates.pop(public_id, None)
        if loc is None:
            continue
        page = edition.index.source[loc]
        start = edition.index.page_start[loc] * base.TILE
        f = edition.index.original_f[start : start + len(page)]
        dots = f @ (q.astype("f4") * 2.0**-26).T
        code_bytes += f.nbytes
        peak = dots.max(0)
        upper = np.rint(peak.astype("f8") * 2.0**55).astype("i8").sum() + len(q) * (
            (1 << 42) + 1
        )
        if (
            len(candidates) >= base.K
            and upper < sorted(candidates.values(), reverse=True)[base.K - 1]
        ):
            continue
        p, t = np.nonzero(dots.astype("f8") >= peak.astype("f8") - 2.0**-12)
        values = np.einsum("ij,ij->i", page[p], q[t], dtype="i8")
        maxima = np.full(len(q), np.iinfo("i8").min, "i8")
        np.maximum.at(maxima, t, values)
        assert (maxima != np.iinfo("i8").min).all()
        candidates[public_id] = changes[public_id] = int(maxima.sum())
        exact_cells += len(p)
    if owner is not None:
        picked = owner.select(receipt, changes.items())
    else:
        ids = sorted(candidates, key=lambda i: (-candidates[i], i))[: base.K]
        floor = (-int(receipt.scores[-1]), int(receipt.ids[-1]))
        qualifies = len(ids) == base.K and (-candidates[ids[-1]], ids[-1]) <= floor
        picked = (
            (np.array(ids), np.array([candidates[i] for i in ids]))
            if qualifies
            else None
        )
    fallback = picked is None
    if fallback:
        assert minimal
        picked = full(edition, q, base.K)
        code_bytes += edition.index.original_f.nbytes
    return *picked, dict(
        code_bytes=code_bytes, exact_cells=exact_cells, fallback=int(fallback)
    )


def build(docs, mode):
    start = clock()
    rows = dict(docs)
    if mode == "delete":
        del rows[0]
    if mode == "replace":
        rows[0] = docs[1]
    public = np.array(sorted(rows))
    # Contiguous local positions retain stable public-ID order.
    idx = base.Index({loc: rows[i] for loc, i in enumerate(public)})
    scan = frontier.Scan(idx)
    changes = () if mode == "parent" else ((0, None if mode == "delete" else 0),)
    rev = (
        PARENT
        if mode == "parent"
        else hashlib.sha256((PARENT + "/" + mode + "/0/1").encode()).hexdigest()
    )
    emit(
        "edition",
        mode=mode,
        rev=rev,
        pages=len(rows),
        build_s=clock() - start,
        scan_bytes=idx.original_f.nbytes,
    )
    return Edition(PARENT, rev, changes, public, idx, scan)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("directory", type=Path)
    args = ap.parse_args()
    for n, sha in base.SHA.items():
        with (args.directory / (n + ".parquet")).open("rb") as f:
            assert hashlib.file_digest(f, "sha256").hexdigest() == sha
    assert frontier.mx.device_info()["device_name"] == "Apple M2 Pro"
    docs = base.read_vectors(args.directory, "corpus", "corpus-id")
    queries = base.read_vectors(args.directory, "queries", "query-id")
    rel = pq.read_table(
        args.directory / "qrels.parquet", columns=["query-id", "corpus-id"]
    ).to_pylist()
    chosen = sorted(
        queries,
        key=lambda i: hashlib.sha256(f"kontinuum-infovqa-v1/{i}".encode()).digest(),
    )[80:96]
    targets = sorted(
        {
            min(r["query-id"] for r in rel if r["corpus-id"] == p)
            for p in (0, 1)
            if any(r["corpus-id"] == p for r in rel)
        }
        - set(chosen)
    )
    emit("revision_manifest", chosen=chosen, targets=targets, sha=base.SHA, repeats=5)
    parent = build(docs, "parent")
    qs, receipts, small = {}, {}, {}
    worker = SchemePrefix()
    for i in chosen + targets:
        raw = base.fixed(queries[i], 26)
        assert len(raw) < 64 and base.norm_up(raw).max() < 2**27
        q = qs[i] = raw[raw.any(1)]
        scores = parent.index.exact(raw, parent.index.ids, original=True)
        ids = base.top(scores, parent.public, 6)
        emit(
            "edition_oracle",
            mode="parent",
            qid=i,
            ids=ids.tolist(),
            scores=scores[ids].tolist(),
        )
        for trial in range(-1, 5):
            for slot in range(3):
                cap = (slot + trial + i) % 3
                start = clock()
                if cap:
                    receipt = capture(parent, q, base.K + (cap == 2))
                    (receipts if cap == 2 else small)[i] = receipt
                    actual, values = receipt.ids, receipt.scores
                else:
                    actual, values = full(parent, q, 5)
                ms = (clock() - start) * 1000
                assert np.array_equal(actual, ids[: len(actual)]) and np.array_equal(
                    values, scores[actual]
                )
                if trial >= 0:
                    emit(
                        "edition_run",
                        mode=("parent", "capture5", "capture")[cap],
                        qid=i,
                        trial=trial,
                        ms=ms,
                        ids=actual.tolist(),
                        scores=values.tolist(),
                    )
    del parent
    for mode in ("delete", "replace"):
        edition = build(docs, mode)
        for i in chosen + targets:
            raw = base.fixed(queries[i], 26)
            scores = edition.index.exact(raw, edition.index.ids, original=True)
            ids = base.top(scores, edition.index.ids)
            expected, values = edition.public[ids], scores[ids]
            emit(
                "edition_oracle",
                mode=mode,
                qid=i,
                ids=expected.tolist(),
                scores=values.tolist(),
            )
            for trial in range(-1, 5):
                policies = ("full", "repair", "minimal", "scheme5")
                for slot in range(len(policies)):
                    policy = policies[(slot + trial + i) % len(policies)]
                    start = clock()
                    if policy == "full":
                        actual, v = full(edition, qs[i], 5)
                        stats = dict(code_bytes=edition.index.original_f.nbytes)
                    else:
                        minimal = policy != "repair"
                        actual, v, stats = repair(
                            (small if minimal else receipts)[i],
                            edition,
                            qs[i],
                            edition.revision,
                            CONTRACT,
                            minimal,
                            worker if policy == "scheme5" else None,
                        )
                    ms = (clock() - start) * 1000
                    assert np.array_equal(actual, expected) and np.array_equal(
                        v, values
                    )
                    if trial >= 0:
                        emit(
                            "edition_run",
                            mode=mode + "-" + policy,
                            qid=i,
                            trial=trial,
                            ms=ms,
                            ids=actual.tolist(),
                            scores=v.tolist(),
                            **stats,
                        )
        # Exercise scope, query and version bindings through the real entry point.
        a, b = chosen[:2]
        from dataclasses import replace

        for r, e, q, rev, c in [
            (receipts[a], edition, qs[b], edition.revision, CONTRACT),
            (receipts[a], edition, qs[a], "stale", CONTRACT),
            (
                receipts[a],
                replace(edition, parent="other"),
                qs[a],
                edition.revision,
                CONTRACT,
            ),
            (receipts[a], edition, qs[a], edition.revision, "other"),
            (
                replace(receipts[a], ids=receipts[a].ids[:5]),
                edition,
                qs[a],
                edition.revision,
                CONTRACT,
            ),
        ]:
            try:
                repair(r, e, q, rev, c)
            except ValueError:
                continue
            raise AssertionError("accepted an invalid revision receipt")
        del edition
    worker.close()


if __name__ == "__main__":
    main()
