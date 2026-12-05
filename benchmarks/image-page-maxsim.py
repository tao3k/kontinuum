# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""Exact top-k over stored ColQwen2 page and query embeddings on Apple silicon."""
import argparse
import hashlib
import json
import math
import subprocess
import time
from pathlib import Path

import mlx.core as mx
import numpy as np
import pyarrow.parquet as pq

REV = "753deb3c1ce3e314d4ed3f0c78256f61fda4a3cc"
SHA = {
    "corpus": "2486dd6f3e121efe4b8fc90c763850777aaf31d1a809de73e7aec6fa0c672986",
    "queries": "5e368d30e9f917765ed707865725f13ccb39d09a62598c01077cb24978df8c98",
    "qrels": "0ca92bd81953935a0ea88f647f68b7a3e969ebc0c6b16397117e4ee0f98aa568",
}
K, TILE, DIM = 5, 32, 128
ARMS = (
    "cpu11-page",
    "metal11-page",
    "cpu11-patch",
    "metal11-patch",
    "metal7-patch",
    "cpu-f32",
    "metal-f32",
    "page-box",
    "tile-box",
)
NOW = time.perf_counter


def read_vectors(root, name, key):
    out = {}
    for b in pq.ParquetFile(root / (name + ".parquet")).iter_batches(
        batch_size=16, columns=[key, "embeddings"]
    ):
        for ident, value in zip(b.column(0).to_pylist(), b.column(1)):
            a = value.values.flatten().to_numpy().reshape(-1, DIM)
            f = a.astype("f4")
            assert np.array_equal(a, f) and np.isfinite(f).all() and ident not in out
            assert not (f.view("u4") & 65535).any()
            out[ident] = f
    return out


def fixed(f, shift):
    scaled = f * (2.0**shift)
    assert np.array_equal(scaled, np.rint(scaled))
    return scaled.astype("i4")


def norm_up(a):
    sq = np.einsum("ij,ij->i", a, a, dtype="i8")
    return np.array([math.isqrt(int(n)) + (int(n) != math.isqrt(int(n)) ** 2) for n in sq], "i8")


def top(scores, ids, k=K):
    return ids[np.lexsort((ids, -scores))[:k]]


@mx.compile
def metal_tiles(docs, q):
    vals = docs.astype(mx.float32) @ q.T
    return mx.max(vals.reshape((-1, TILE, q.shape[0])), axis=1)


class Index:
    def __init__(self, docs):
        self.ids = np.array(sorted(docs))
        assert np.array_equal(self.ids, np.arange(len(docs)))
        self.real = [fixed(docs[i], 29) for i in self.ids]
        self.source = []
        self.page_start = [0]
        for d in self.real:
            assert norm_up(d).max() < 2**30
            zeros = ~d.any(axis=1)
            keep = ~zeros
            if zeros.any():
                keep[np.flatnonzero(zeros)[0]] = True
            reduced = d[keep]
            padding = (-len(reduced)) % TILE
            aligned = np.concatenate((reduced, np.repeat(reduced[-1:], padding, axis=0)))
            self.source.append(aligned)
            self.page_start.append(self.page_start[-1] + len(aligned) // TILE)
        self.offset = np.array(self.page_start[:-1])
        self.full = np.concatenate(self.source)
        self.codes, self.device, self.bounds = {}, {}, {}
        self.build = {}
        for bits in (7, 11):
            start = NOW()
            step = 1 << (29 - bits)
            dtype = "i1" if bits == 7 else "i2"
            parts, bounds = [], []
            for p in self.source:
                raw = np.rint(p / step)
                assert abs(raw).max() <= np.iinfo(dtype).max
                code = raw.astype(dtype)
                parts.append(code)
                residual = p - code.astype("i4") * step
                bounds.append((norm_up(residual).max(), norm_up(code).max()))
            compact = np.concatenate(parts)
            self.codes[bits] = compact
            self.bounds[bits] = np.array(bounds)
            self.device[bits] = mx.array(compact)
            mx.eval(self.device[bits])
            self.build[str(bits)] = (NOW() - start, compact.nbytes + self.bounds[bits].nbytes)
        self.cf = self.codes[11].astype("f4")
        self.original_f = self.full.astype("f4") * (2.0**-29)
        self.original_gpu = mx.array(self.original_f)
        mx.eval(self.original_gpu)
        # The source file contains BF16 values stored as doubles. Retain
        # their bits losslessly for the separate matched control.
        self.source_bf16 = mx.array((self.original_f.view("u4") >> 16).astype("u2")).view(
            mx.bfloat16
        )
        mx.eval(self.source_bf16)
        self.box = {}
        for tile in (False, True):
            start = NOW()
            group = self.full.reshape(-1, TILE, DIM)
            lo, hi = group.min(1), group.max(1)
            if not tile:
                lo, hi = np.minimum.reduceat(lo, self.offset), np.maximum.reduceat(hi, self.offset)
            unit = 1 << 22
            lo = np.floor_divide(lo, unit).astype("i1")
            hi = (-np.floor_divide(-hi, unit)).astype("i1")
            self.box[tile] = lo, hi
            self.build["tile-box" if tile else "page-box"] = (NOW() - start, lo.nbytes + hi.nbytes)

    def exact(self, q, ids, original=False):
        # Signed lattice numerator. The magnitude bound is checked per query.
        pages = self.real if original else self.source
        result = []
        for i in ids:
            dots = np.einsum("pd,qd->pq", pages[i], q, dtype="i8", optimize=False)
            result.append(dots.max(0).sum(dtype="i8"))
        return np.array(result, "i8")

    def box_ceiling(self, q, tiled):
        lo, hi = self.box[tiled]
        pos, neg = np.maximum(q, 0), np.minimum(q, 0)
        # The outward-rounded endpoints and query coordinates are signed.
        ceiling = (
            np.einsum("bd,qd->bq", hi, pos, dtype="i8")
            + np.einsum("bd,qd->bq", lo, neg, dtype="i8")
        ) * (1 << 22)
        if tiled:
            ceiling = np.maximum.reduceat(ceiling, self.offset)
        return ceiling.sum(1)

    def run(self, q, arm, oracle=None, fallback="metal11-patch", eligible=None, owner=None):
        ids = self.ids if eligible is None else eligible
        stats = dict(box_bytes=0, code_bytes=0, exact_cells=0, exact_rows=0, coarse_cells=0)
        box_arm = arm.endswith("box")
        if box_arm:
            tiled = arm == "tile-box"
            ceiling = self.box_ceiling(q, tiled)
            stats["box_bytes"] = sum(a.nbytes for a in self.box[tiled])
            seeds = top(ceiling, ids)
            scores = self.exact(q, seeds)
            stats["exact_cells"] += sum(len(self.source[i]) * len(q) for i in seeds)
            stats["exact_rows"] += sum(len(self.source[i]) for i in seeds)
            survivor = ceiling >= scores.min()
            stats["box_survivors"] = int(survivor.sum())
            if oracle is not None:
                assert np.all(ceiling >= oracle)
                stats["perfect_box_survivors"] = int((ceiling >= np.sort(oracle)[-K]).sum())
            # Feed seeds back with their exact scores and subset the tail.
            take = survivor.copy()
            take[seeds] = False
            ids = ids[take]
            if survivor.all():
                # Fall through to a contiguous full scan if the box excludes nothing.
                ids = self.ids
                seeds, scores = np.empty(0, "i8"), np.empty(0, "i8")
            arm = fallback
        else:
            seeds = np.empty(0, "i8")
            scores = np.empty(0, "i8")
        if not len(ids):
            order = np.lexsort((seeds, -scores))[:K]
            return seeds[order], scores[order], stats

        if "f32" in arm or "bf16" in arm:
            # Stock full-precision dot on exactly represented input coordinates.
            # An admitted binary32 accumulation has absolute error < 2^-13
            # for 128 terms and both operand norms below two.
            qf = q.astype("f4") * (2.0**-26)
            if len(ids) != len(self.ids):
                blocks = np.concatenate(
                    [np.arange(self.page_start[i], self.page_start[i + 1]) for i in ids]
                )
                offsets = np.cumsum(
                    [0] + [self.page_start[i + 1] - self.page_start[i] for i in ids[:-1]]
                )
            else:
                offsets = self.offset
            if arm.startswith("metal"):
                a = self.source_bf16 if "bf16" in arm else self.original_gpu
                if len(ids) != len(self.ids):
                    a = a.reshape(-1, TILE, DIM)[mx.array(blocks.astype("i4"))].reshape(-1, DIM)
                tile_scores = np.asarray(metal_tiles(a, mx.array(qf)))
            else:
                a = self.original_f
                if len(ids) != len(self.ids):
                    a = a.reshape(-1, TILE, DIM)[blocks].reshape(-1, DIM)
                tile_scores = (a @ qf.T).reshape(-1, TILE, len(q)).max(1)
            approx = np.maximum.reduceat(tile_scores, offsets)
            stats["coarse_cells"] = len(tile_scores) * TILE * len(q)
            stats["code_bytes"] = len(tile_scores) * TILE * DIM * (2 if "bf16" in arm else 4)
            return self.refine_float(q, qf, ids, approx, seeds, scores, stats,
                                     arm.endswith("patch"), oracle, owner)

        bits = 7 if "7" in arm else 11
        step = 1 << (29 - bits)
        qstep = 1 << (26 - 11)
        qc = np.rint(q / qstep).astype("i4")
        residual_q = q - qc * qstep
        qnorm, residual_norm = norm_up(q), norm_up(residual_q)
        err_d, norm_d = self.bounds[bits][ids].T
        error = err_d[:, None] * qnorm + (norm_d[:, None] * step) * residual_norm
        # Every signed integer product and every possible partial sum fits binary32.
        assert int(norm_up(qc).max()) * int(norm_d.max()) < 2**24
        full_set = len(ids) == len(self.ids)
        if full_set:
            offsets = self.offset
        else:
            spans = [np.arange(self.page_start[i], self.page_start[i + 1]) for i in ids]
            blocks = np.concatenate(spans)
            offsets = np.cumsum([0] + [len(s) for s in spans[:-1]])
        nr = self.full.shape[0] if full_set else len(blocks) * TILE
        stats["coarse_cells"] = nr * len(q)
        if arm.startswith("cpu"):
            a = self.cf if full_set else self.cf.reshape(-1, TILE, DIM)[blocks].reshape(-1, DIM)
            dots = a @ qc.T.astype("f4")
            tile_scores = dots.reshape(-1, TILE, len(q)).max(1)
            stats["code_bytes"] += a.nbytes
        else:
            a = self.device[bits]
            if not full_set:
                a = a.reshape(-1, TILE, DIM)[mx.array(blocks.astype("i4"))].reshape(-1, DIM)
            tile_scores = np.asarray(metal_tiles(a, mx.array(qc.astype("f4"))))
            stats["code_bytes"] += nr * DIM * self.codes[bits].itemsize
        best = np.maximum.reduceat(tile_scores, offsets).astype("i8")
        mid = best * (step * qstep)
        lower, upper = (mid - error).sum(1), (mid + error).sum(1)
        if oracle is not None:
            assert np.all(lower <= oracle[ids]) and np.all(oracle[ids] <= upper)
            if full_set:
                stats["uncertified_top5_differs"] = int(
                    not np.array_equal(top(mid.sum(1), ids), top(oracle, ids))
                )
        all_lower = np.concatenate((scores, lower))
        cutoff = np.partition(all_lower, -K)[-K]
        survivors = np.flatnonzero(upper >= cutoff)
        stats["page_candidates"] = len(survivors)
        results = list(scores)
        for loc in survivors:
            i = ids[loc]
            page = self.source[i]
            if arm.endswith("page"):
                results.append(self.exact(q, [i])[0])
                stats["exact_rows"] += len(page)
                stats["exact_cells"] += len(page) * len(q)
                continue
            # Only an approximate dot within two radii of the observed maximum
            # can be an exact maximizer. Re-scan compact codes on surviving pages.
            start = self.page_start[i] * TILE
            code = self.codes[bits][start : start + len(page)]
            dp = code.astype("f4") @ qc.T.astype("f4")
            stats["code_bytes"] += code.nbytes
            threshold = best[loc] - (2 * error[loc]) // (step * qstep)
            p, t = np.nonzero(dp >= threshold)
            actual = np.einsum("ij,ij->i", page[p], q[t], dtype="i8")
            maxima = np.full(len(q), np.iinfo("i8").min, "i8")
            np.maximum.at(maxima, t, actual)
            assert (maxima != np.iinfo("i8").min).all()
            results.append(maxima.sum())
            stats["exact_cells"] += len(p)
            stats["exact_rows"] += len(np.unique(p))
        ids = np.concatenate((seeds, ids[survivors]))
        results = np.array(results, "i8")
        order = np.lexsort((ids, -results))[:K]
        return ids[order], results[order], stats


    def refine_float(self, q, qf, ids, approx, seeds, scores, stats, patch, oracle=None, owner=None, k=K):
        # Work in exact numerator units, rounded to nearest with one
        # extra unit per token for the conversion.
        mid = np.rint(approx.astype("f8") * (2.0**55)).astype("i8").sum(1)
        radius = ((1 << 42) + 1) * len(q)
        lower, upper = mid - radius, mid + radius
        if oracle is not None:
            assert np.all(lower <= oracle[ids]) and np.all(oracle[ids] <= upper)
        cutoff = np.partition(np.concatenate((scores, lower)), -k)[-k]
        if owner is None:
            selected = ids[upper >= cutoff]
        else:
            assert not len(seeds) and len(ids) == len(self.ids)
            selected = owner.select(lower, upper)
        stats["page_candidates"] = len(selected)
        if patch:
            checked = []
            for loc in np.flatnonzero(upper >= cutoff):
                i = ids[loc]
                page = self.source[i]
                start = self.page_start[i] * TILE
                f = self.original_f[start : start + len(page)]
                dp = f @ qf.T
                # Independent native CPU and GPU coarse scores each have
                # radius eps from the same exact dot. Admit the closed band.
                p, t = np.nonzero(dp.astype("f8") >= approx[loc].astype("f8") - 2.0**-12)
                actual = np.einsum("ij,ij->i", page[p], q[t], dtype="i8")
                maxima = np.full(len(q), np.iinfo("i8").min, "i8")
                np.maximum.at(maxima, t, actual)
                assert (maxima != np.iinfo("i8").min).all()
                checked.append(maxima.sum())
                stats["code_bytes"] += f.nbytes
                stats["exact_rows"] += len(np.unique(p))
                stats["exact_cells"] += len(p)
            checked = np.array(checked, "i8")
        else:
            stats["exact_rows"] += sum(len(self.source[i]) for i in selected)
            stats["exact_cells"] += sum(len(q) * len(self.source[i]) for i in selected)
            checked = self.exact(q, selected)
        result = np.concatenate((scores, checked))
        merged = np.concatenate((seeds, selected))
        order = np.lexsort((merged, -result))[:k]
        return merged[order], result[order], stats


class WitnessIndex:
    """Exact best and runner-up patch for each development query direction."""

    def __init__(self, index, queries):
        anchor = np.concatenate([fixed(q, 26) for q in queries])
        self.anchor = np.unique(anchor[anchor.any(1)], axis=0)
        self.best, self.second, self.pos, self.radius = [], [], [], []
        for page in index.real:
            dots = np.einsum("pd,ad->pa", page, self.anchor, dtype="i8")
            pos = dots.argmax(0)
            self.pos.append(pos)
            self.best.append(dots[pos, np.arange(len(pos))])
            dots[pos, np.arange(len(pos))] = np.iinfo("i8").min
            self.second.append(dots.max(0))
            self.radius.append(norm_up(page).max())
        self.best, self.second, self.pos = map(np.array, (self.best, self.second, self.pos))
        self.radius = np.array(self.radius)
        self.nbytes = sum(
            x.nbytes for x in (self.best, self.second, self.pos, self.anchor, self.radius)
        )

    def run(self, index, q, oracle):
        nearest, dist = [], []
        for row in q:
            delta = self.anchor - row
            sq = np.einsum("ad,ad->a", delta, delta, dtype="i8")
            a = int(sq.argmin())
            nearest.append(a)
            dist.append(norm_up(delta[a : a + 1])[0])
        nearest, dist = np.array(nearest), np.array(dist)
        moved = dist != 0
        lower = self.best[:, nearest].copy()
        for i, page in enumerate(index.real):
            if moved.any():
                lower[i, moved] = np.einsum(
                    "qd,qd->q", page[self.pos[i, nearest[moved]]], q[moved], dtype="i8"
                )
        rival = self.second[:, nearest] + self.radius[:, None] * dist
        upper = np.maximum(lower, rival)
        assert int(np.abs(upper).max()) * len(q) < 2**63
        lo, hi = lower.sum(1), upper.sum(1)
        if oracle is not None:
            assert np.all(lo <= oracle) and np.all(oracle <= hi)
        selected = index.ids[hi >= np.partition(lo, -K)[-K]]
        answer, score, work = index.run(q, "metal-bf16-patch", oracle, eligible=selected)
        work.update(
            anchor_survivors=len(selected),
            anchor_exact_rows=int((lower == upper).sum()),
            anchor_rows=lower.size,
            exact_directions=int((~moved).sum()),
            anchor_witness_reads=int(moved.sum()) * len(index.ids),
        )
        return answer, score, work


class GerbilOwner:
    def __init__(self):
        path = Path(__file__).with_name("image-page-plan.ss")
        self.child = subprocess.Popen(
            ["gxi", str(path), "--worker"],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            text=True,
            bufsize=1,
        )
        self.child.stdin.write(f'"{REV}"\n')
        assert self.child.stdout.readline().strip() == "ready"
        self.seq = 0

    def select(self, lo, hi):
        self.seq += 1
        order = range(len(lo)) if self.seq % 2 == 0 else reversed(range(len(lo)))
        rows = " ".join(f"({i} {lo[i]} {hi[i]})" for i in order)
        self.child.stdin.write(f'({self.seq} "{REV}" {len(lo)} {K} ({rows}))\n')
        receipt = self.child.stdout.readline().split()
        assert receipt and int(receipt[0]) == self.seq
        return np.array([int(x) for x in receipt[1:]], dtype="i8")

    def close(self):
        self.child.stdin.write("stop\n")
        self.child.stdin.close()
        assert self.child.wait() == 0


def sorted_frontiers(docs, raw, gold_ids):
    """Counterfactual sorted-page access. Construction reads every patch."""
    q = fixed(raw, 26)
    q = q[q.any(1)]
    table = np.stack(
        [np.einsum("pd,qd->pq", fixed(docs[i], 29), q, dtype="i8").max(0) for i in range(len(docs))]
    )
    totals = table.sum(1)
    assert np.array_equal(top(totals, np.arange(len(docs))), gold_ids)
    order = np.argsort(-table, axis=0, kind="stable")
    grades = np.take_along_axis(table, order, axis=0)
    reports = {}
    for schedule in ("round-robin", "largest-next-drop"):
        cur = np.zeros(len(q), dtype="i4")
        seen = np.zeros(len(docs), dtype=bool)
        visits = 0
        while True:
            if schedule == "round-robin":
                t = visits % len(q)
            else:
                # Optimistic one-entry lookahead in every stream.
                drops = (
                    grades[cur, np.arange(len(q))]
                    - grades[np.minimum(cur + 1, len(docs) - 1), np.arange(len(q))]
                )
                t = int(drops.argmax())
            page = order[cur[t], t]
            seen[page] = True
            visits += 1
            cur[t] += 1
            if seen.all():
                break
            if seen.sum() < K:
                continue
            unseen_ceiling = grades[cur, np.arange(len(q))].sum()
            if np.partition(totals[seen], -K)[-K] > unseen_ceiling:
                break
        ids = np.flatnonzero(seen)
        assert np.array_equal(top(totals[ids], ids), gold_ids)
        reports[schedule] = {"sorted_entries": visits, "exact_pages": len(ids)}
    return reports


def controls():
    # Include the original page ID at an equal cutoff and retain signed maxima.
    assert top(np.array([5, 5, 5]), np.array([3, 2, 1]), 2).tolist() == [1, 2]
    assert 7 - 2 * 2 <= 4 < 7 - 2 and 4 + 2 > 7 - 2
    assert max([-4, -3]) == -3 and max([-4, -3, 0]) == 0
    assert np.array_equal(np.lexsort(([5, 4], [0, 0])), [1, 0])


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("directory", type=Path)
    ap.add_argument("--repeats", type=int, default=5)
    ap.add_argument("--smoke", action="store_true")
    ap.add_argument(
        "--control", action="store_true", help="separate 16-query storage and witness control"
    )
    ap.add_argument(
        "--owner", action="store_true", help="measure a live Scheme page-frontier decision"
    )
    ap.add_argument(
        "--streams",
        action="store_true",
        help="replay ideal sorted access using an earlier oracle receipt",
    )
    ap.add_argument(
        "--replacement",
        action="store_true",
        help="duplicate a real winning page at an earlier ID on a fresh snapshot",
    )
    args = ap.parse_args()
    assert not (args.owner and args.control)
    root = args.directory
    controls()
    for name, want in SHA.items():
        with (root / (name + ".parquet")).open("rb") as f:
            assert hashlib.file_digest(f, "sha256").hexdigest() == want
    docs, queries = read_vectors(root, "corpus", "corpus-id"), read_vectors(
        root, "queries", "query-id"
    )
    assert len(docs) == 500
    qrels = pq.read_table(root / "qrels.parquet").to_pydict()
    assert set(qrels["query-id"]) <= set(queries) and set(qrels["corpus-id"]) <= set(docs)
    chosen = sorted(
        queries, key=lambda i: hashlib.sha256(f"kontinuum-infovqa-v1/{i}".encode()).digest()
    )
    development = chosen[:8]
    chosen = chosen[32:40] if args.owner else chosen[32:48] if args.control else chosen[:32]
    device = mx.device_info()
    assert device["device_name"] == "Apple M2 Pro"
    if args.streams:
        assert args.control and not args.owner
        oracle = {
            r["qid"]: r
            for line in (root / "control.jsonl").read_text().splitlines()
            if (r := json.loads(line))["kind"] == "oracle"
        }
        for i in chosen:
            result = sorted_frontiers(docs, queries[i], oracle[i]["ids"])
            print(json.dumps({"kind": "streams", "qid": i, **result}), flush=True)
        return
    if args.replacement:
        assert not (args.control or args.owner or args.streams)
        old = next(
            r
            for line in (root / "full.jsonl").read_text().splitlines()
            if (r := json.loads(line))["kind"] == "oracle" and r["seq"] == 0
        )
        source = old["ids"][0]
        assert 0 < source and 0 not in old["ids"]
        docs[0] = docs[source]
        start = NOW()
        changed = Index(docs)
        rebuild = NOW() - start
        q = fixed(queries[old["qid"]], 26)
        scores = changed.exact(q, changed.ids, original=True)
        winners = top(scores, changed.ids)
        actual, values, _ = changed.run(q[q.any(1)], "metal-f32-patch", scores)
        assert np.array_equal(winners, actual) and np.array_equal(scores[actual], values)
        assert list(actual[:2]) == [0, source] and values[0] == values[1]
        print(
            json.dumps(
                dict(
                    kind="replacement",
                    qid=old["qid"],
                    target=0,
                    source=source,
                    old_ids=old["ids"],
                    new_ids=actual.tolist(),
                    scores=values.tolist(),
                    full_rebuild_s=rebuild,
                )
            ),
            flush=True,
        )
        return
    start = NOW()
    index = Index(docs)
    print(
        json.dumps(
            dict(
                kind="manifest",
                revision=REV,
                device=device["device_name"],
                queries=chosen,
                pages=len(docs),
                available_queries=len(queries),
                k=K,
                original_rows=sum(map(len, docs.values())),
                aligned_rows=len(index.full),
                build_s=NOW() - start,
                build=index.build,
            )
        ),
        flush=True,
    )
    del docs
    if args.control:
        start = NOW()
        witnesses = WitnessIndex(index, [queries[i] for i in development])
        print(
            json.dumps(
                dict(
                    kind="anchors",
                    dev=development,
                    distinct=len(witnesses.anchor),
                    bytes=witnesses.nbytes,
                    build_s=NOW() - start,
                )
            ),
            flush=True,
        )
    arms = (
        (
            "metal-f32",
            "metal11-patch",
            "metal-f32-patch",
            "metal-bf16-page",
            "metal-bf16-patch",
            "anchor-bf16",
        )
        if args.control
        else ARMS
    )
    owner = None
    if args.owner:
        owner = GerbilOwner()
        arms = ("direct", "gerbil")
    dev_cost = {a: [] for a in arms if not a.endswith("box")}
    fallback = "metal11-patch"
    for seq, i in enumerate(chosen[:1] if args.smoke else chosen):
        raw = fixed(queries[i], 26)
        assert len(raw) < 64 and int(norm_up(raw).max()) < 2**27
        q = raw[raw.any(axis=1)]
        assert len(q) > 0
        # Unfiltered original page and query rows, including padding; independent
        # of all intervals, native float matmuls, tiling and candidate selection.
        start = NOW()
        gold = index.exact(raw, index.ids, original=True)
        elapsed = NOW() - start
        expected = top(gold, index.ids)
        if seq == 8 and not args.control:
            fallback = min(dev_cost, key=lambda a: np.median(dev_cost[a]))
        print(
            json.dumps(
                dict(
                    kind="oracle",
                    qid=i,
                    seq=seq,
                    raw_q=len(raw),
                    active_q=len(q),
                    sec=elapsed,
                    ids=expected.tolist(),
                    scores=gold[expected].tolist(),
                    fallback=fallback,
                )
            ),
            flush=True,
        )
        for trial in range(-1, 1 if args.smoke else args.repeats):
            for slot in range(len(arms)):
                arm = arms[(slot + trial + seq) % len(arms)]
                start = NOW()
                if args.owner:
                    picked, scores, work = index.run(
                        q,
                        "metal-f32-patch",
                        gold if trial < 0 else None,
                        owner=owner if arm == "gerbil" else None,
                    )
                elif arm == "anchor-bf16":
                    picked, scores, work = witnesses.run(index, q, gold if trial < 0 else None)
                else:
                    picked, scores, work = index.run(q, arm, gold if trial < 0 else None, fallback)
                ms = (NOW() - start) * 1000
                assert np.array_equal(picked, expected) and np.array_equal(
                    scores, gold[expected]
                ), (i, arm, picked, scores, expected, gold[expected])
                if 0 <= trial and seq < 8 and arm in dev_cost:
                    dev_cost[arm].append(ms)
                print(
                    json.dumps(
                        dict(
                            kind="run",
                            qid=i,
                            seq=seq,
                            trial=trial,
                            arm=arm,
                            ms=ms,
                            **{k: int(v) for k, v in work.items()},
                        )
                    ),
                    flush=True,
                )

    if owner:
        owner.close()


if __name__ == "__main__":
    main()
