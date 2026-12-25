# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""Physical postings and shared scans over an immutable real MaxSim collection."""
import argparse
import hashlib
import importlib
import json
import time
from importlib.metadata import version
from pathlib import Path

import mlx.core as mx
import numpy as np

base = importlib.import_module("image-page-maxsim")
K, DIM, TILE = base.K, base.DIM, base.TILE
EMPTY = np.empty(0, "i8")
clock = time.perf_counter


def emit(kind, **kw):
    print(json.dumps(dict(kind=kind, **kw), default=lambda x: x.item()), flush=True)


def leaves(page, count):
    # Floating split choices affect shape only. Recompute every radius on
    # the original integer lattice. Every aligned row belongs to one leaf.
    todo = [np.arange(len(page), dtype="i4")]
    f = page.astype("f4") * 2.0**-29
    for _ in range(count.bit_length() - 1):
        children = []
        for ids in todo:
            rows = f[ids]
            axis = np.argmax(rows.var(0))
            order = np.argsort(rows[:, axis], kind="stable")
            mid = len(order) // 2
            children.extend((ids[order[:mid]], ids[order[mid:]]))
        todo = children
    return todo


class Postings:
    def __init__(self, index, count):
        self.count = count
        reps, radii, orders, sizes = [], [], [], []
        for page in index.source:
            groups = leaves(page, count)
            perm = np.concatenate(groups)
            assert np.array_equal(np.sort(perm), np.arange(len(page)))
            orders.append(perm)
            sizes.append([len(g) for g in groups])
            for ids in groups:
                rows = page[ids]
                dif = rows.astype("f8") - rows.mean(0)
                rep = rows[np.einsum("ij,ij->i", dif, dif).argmin()]
                reps.append(rep.copy())
                radii.append(base.norm_up(rows - rep).max())
        self.rep = np.array(reps).reshape(-1, count, DIM)
        self.radius = np.array(radii).reshape(-1, count)
        self.order = np.concatenate(orders)
        self.size = np.array(sizes, dtype="i4")
        self.offset = np.cumsum(np.r_[0, self.size.ravel()], dtype="i4")
        self.nbytes = sum(
            a.nbytes
            for a in (self.rep, self.radius, self.order, self.size, self.offset)
        )

    def bounds(self, q):
        qnorm = base.norm_up(q)
        # ||document|| < 2^30, ||q|| < 2^27; differences fit int32.
        dot = np.einsum("pld,td->plt", self.rep, q, dtype="i8")
        upper = dot + self.radius[:, :, None] * qnorm
        lo, hi = dot.max(1), upper.max(1)
        lim = int(np.abs(upper).max()) + int(np.abs(dot).max())
        assert lim * len(q) < 2**63
        return upper, lo, hi

    def mask(self, upper, lo, hi, cutoff):
        others = hi.sum(1)[:, None] - hi
        needed = np.maximum(lo, cutoff - others)
        live = upper >= needed[:, None, :]
        live &= live.any(1).all(1)[:, None, None]
        return live

    def describe(self, live):
        lists = live.any(2)
        return dict(
            pages=lists.any(1).sum(),
            lists=lists.sum(),
            pairs=live.sum(),
            rows=self.size[lists].sum(),
            cells=(self.size[:, :, None] * live).sum(),
        )

    def run(self, index, q):
        upper, lo, hi = self.bounds(q)
        cutoff = np.partition(lo.sum(1), -K)[-K]
        live = self.mask(upper, lo, hi, cutoff)
        stats = self.describe(live)
        stats["summary_bytes"] = self.rep.nbytes + self.radius.nbytes + self.size.nbytes
        if stats["rows"] * 10 >= len(index.full) * 9:
            ids, scores, work = index.run(q, "metal-f32-patch")
            return ids, scores, dict(stats, dense=1, **work)
        return self.sparse(index, q, live, stats)

    def sparse(self, index, q, live, stats):
        # Losing page scores may decrease; every winning page keeps all maxima.
        # Read the union of lists, score only the live token columns in each.
        values, pages = [], np.flatnonzero(live.any((1, 2)))
        for p in pages:
            maxima = np.full(len(q), np.iinfo("i8").min, "i8")
            for g in np.flatnonzero(live[p].any(1)):
                j = p * self.count + g
                ids = self.order[self.offset[j] : self.offset[j + 1]]
                rows = index.source[p][ids]
                ts = np.flatnonzero(live[p, g])
                dot = np.einsum("pd,td->pt", rows, q[ts], dtype="i8")
                maxima[ts] = np.maximum(maxima[ts], dot.max(0))
            assert (maxima != np.iinfo("i8").min).all()
            values.append(maxima.sum())
        values = np.array(values)
        order = np.lexsort((pages, -values))[:K]
        return (
            pages[order],
            values[order],
            dict(
                stats,
                dense=0,
                exact_rows=stats["rows"],
                exact_cells=stats["cells"],
                code_bytes=stats["rows"] * DIM * 4,
            ),
        )

    def diagnose(self, q, exact):
        upper, lo, hi = self.bounds(q)
        assert np.all(lo <= exact) and np.all(exact <= hi)
        kth = np.partition(exact.sum(1), -K)[-K]
        perfect = self.mask(upper, lo, hi, kth)
        # Third diagnostic additionally knows every exact token maximum but
        # still must use actual postings' upper bounds for list exclusion.
        witness = self.mask(upper, exact, exact, kth)
        return dict(incumbent=self.describe(perfect), witness=self.describe(witness))


def half_normal(f):
    # The snapshot is dyadic with <=8 significant bits. Scaling each operand
    # by 2^15 places every nonzero coordinate in the normal FP16 range.
    scaled = f * (2.0**15)
    half = scaled.astype("f2")
    assert np.array_equal(half, scaled)
    assert np.all((half == 0) | (np.abs(half) >= 2.0**-14))
    return half


@mx.compile
def page_reduce(tiles, gather):
    return mx.max(tiles[gather], axis=1)


class Scan:
    def __init__(self, index):
        lengths = np.diff(index.page_start)
        start = clock()
        tiles = index.offset[:, None] + np.minimum(
            np.arange(max(lengths)), lengths[:, None] - 1
        )
        self.gather = mx.array(tiles.astype("i4"))
        mx.eval(self.gather)
        self.map_seconds = clock() - start
        start = clock()
        self.half = mx.array(half_normal(index.original_f))
        mx.eval(self.half)
        self.half_seconds = clock() - start
        # One simdgroup per (patch, token) dot. Both input formats accumulate
        # the same four products per lane in float and use a float simd sum.
        self.dot = mx.fast.metal_kernel(
            name="frontier_dot",
            input_names=["docs", "query"],
            output_names=["dots"],
            source="""
            uint job = thread_position_in_grid.x / 32;
            uint lane = thread_position_in_grid.x % 32;
            uint row = job / NT;
            uint token = job % NT;
            uint x = row * 128 + 4 * lane;
            uint y = token * 128 + 4 * lane;
            float v = 0;
            for (uint j = 0; j < 4; ++j)
                v = fma(float(docs[x+j]), float(query[y+j]), v);
            float total = simd_sum(v);
            if (lane == 0) dots[job] = HALF_INPUT ? total * 0x1p-30f : total;
            """,
        )

    def run(self, index, lanes, mode, start, k=K):
        packed = np.concatenate(lanes).astype("f4") * 2.0**-26
        if mode.startswith("simd"):
            half = mode == "simd16"
            data = self.half if half else index.original_gpu
            query = mx.array(half_normal(packed) if half else packed)
            cells = len(index.full) * len(packed)
            (dots,) = self.dot(
                inputs=[data, query],
                template=[("NT", len(packed)), ("HALF_INPUT", half)],
                grid=(cells * 32, 1, 1),
                threadgroup=(128, 1, 1),
                output_shapes=[(len(index.full), len(packed))],
                output_dtypes=[mx.float32],
            )
            tiles = mx.max(dots.reshape(-1, TILE, len(packed)), axis=1)
        else:
            tiles = base.metal_tiles(index.original_gpu, mx.array(packed))
        if mode == "host":
            result = np.maximum.reduceat(np.asarray(tiles), index.offset)
            boundary = tiles.size * 4
        else:
            result = np.asarray(page_reduce(tiles, self.gather))
            boundary = result.nbytes
        answers, steps, offset = [], [], 0
        for q in lanes:
            end = offset + len(q)
            work = dict(code_bytes=0, exact_cells=0, exact_rows=0)
            answers.append(
                index.refine_float(
                    q,
                    packed[offset:end],
                    index.ids,
                    result[:, offset:end],
                    EMPTY,
                    EMPTY,
                    work,
                    True,
                    k=k,
                )
            )
            steps.append((clock() - start) * 1000)
            offset = end
        return (
            answers,
            steps,
            dict(
                operand_bytes=index.original_f.size * (2 if mode == "simd16" else 4),
                host_bytes=boundary,
            ),
        )


def controls():
    # Exercise actual sparse iteration, equality, original tie order and a
    # losing page with no token left. Do not rely on corpus selectivity.
    from types import SimpleNamespace

    pages = [
        np.array([[v, 0], [-v, 0], [0, v], [0, -v]], "i4")
        for v in [4, 3, 3, 3, 3, 3, 1]
    ]
    idx = SimpleNamespace(source=pages, full=np.concatenate(pages))
    bank = Postings.__new__(Postings)
    bank.count = 4
    bank.rep = np.stack(pages)
    bank.radius = np.zeros((7, 4), "i8")
    bank.size = np.ones((7, 4), "i4")
    bank.order = np.tile(np.arange(4), 7)
    bank.offset = np.arange(29)
    ids, values, work = bank.run(idx, np.eye(2, dtype="i4"))
    assert ids.tolist() == [0, 1, 2, 3, 4] and values.tolist() == [8, 6, 6, 6, 6]
    assert not work["dense"] and work["rows"] == 12


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("directory", type=Path)
    args = ap.parse_args()
    controls()
    for n, sha in base.SHA.items():
        with (args.directory / (n + ".parquet")).open("rb") as f:
            assert hashlib.file_digest(f, "sha256").hexdigest() == sha
    device = mx.device_info()["device_name"]
    assert device == "Apple M2 Pro"
    docs = base.read_vectors(args.directory, "corpus", "corpus-id")
    queries = base.read_vectors(args.directory, "queries", "query-id")
    chosen = sorted(
        queries,
        key=lambda i: hashlib.sha256(f"kontinuum-infovqa-v1/{i}".encode()).digest(),
    )[48:80]
    assert len(docs) == 500
    start = clock()
    idx = base.Index(docs)
    index_s = clock() - start
    del docs
    scan = Scan(idx)
    emit(
        "manifest",
        revision=base.REV,
        sha=base.SHA,
        device=device,
        mlx=version("mlx"),
        chosen=chosen,
        calibration=8,
        repeats=5,
        pages=len(idx.ids),
        rows=len(idx.full),
        index_s=index_s,
        map_s=scan.map_seconds,
        map_bytes=scan.gather.nbytes,
        half_s=scan.half_seconds,
        half_bytes=scan.half.nbytes,
    )
    banks = {}
    for count in (16, 64):
        start = clock()
        banks[count] = Postings(idx, count)
        emit("build", count=count, seconds=clock() - start, bytes=banks[count].nbytes)
    qs, gold = {}, {}
    for i in chosen:
        raw = base.fixed(queries[i], 26)
        assert 0 < len(raw) < 64 and base.norm_up(raw).max() < 2**27
        active = raw.any(1)
        q = qs[i] = raw[active]
        # Oracle uses the untouched stored document and query rows. It never
        # consults the postings, device output or aligned matrix.
        start = clock()
        table = np.stack(
            [np.einsum("pd,td->pt", page, raw, dtype="i8").max(0) for page in idx.real]
        )
        scores = table.sum(1)
        ids = base.top(scores, idx.ids)
        gold[i] = ids, scores[ids]
        emit(
            "oracle",
            qid=i,
            ids=ids.tolist(),
            scores=scores[ids].tolist(),
            ms=(clock() - start) * 1000,
            tokens=len(q),
            raw_tokens=len(raw),
        )
        for c, bank in banks.items():
            emit("diagnostic", qid=i, count=c, **bank.diagnose(q, table[:, active]))

    def check(i, answer):
        assert all(np.array_equal(x, y) for x, y in zip(gold[i], answer[:2]))
        return dict(ids=answer[0].tolist(), scores=answer[1].tolist())

    modes = ["baseline", "host", "device", "simd32", "simd16", "post16", "post64"]
    dev_times = {mode: [] for mode in modes}
    for seq, i in enumerate(chosen):
        for trial in range(-1, 5):
            for slot in range(len(modes)):
                mode = modes[(seq + trial + slot) % len(modes)]
                start = clock()
                if mode == "baseline":
                    ans = idx.run(qs[i], "metal-f32-patch")
                    stats = {}
                elif mode.startswith("post"):
                    ans = banks[int(mode[4:])].run(idx, qs[i])
                    stats = {}
                else:
                    answers, _, stats = scan.run(idx, [qs[i]], mode, start)
                    ans = answers[0]
                ms = (clock() - start) * 1000
                result = check(i, ans)
                if trial >= 0:
                    if seq < 8:
                        dev_times[mode].append(ms)
                    emit(
                        "single",
                        qid=i,
                        trial=trial,
                        mode=mode,
                        ms=ms,
                        **ans[2],
                        **stats,
                        **result,
                    )
    winner = min(dev_times, key=lambda mode: np.median(dev_times[mode]))
    emit(
        "calibration",
        winner=winner,
        median={m: np.median(ts) for m, ts in dev_times.items()},
    )
    # Run all policies on the same ready queue of eight; callbacks publish
    # after refinement, including for early lanes in a packed projection.
    for cohort in range(3):
        group = chosen[8 + 8 * cohort : 16 + 8 * cohort]
        policies = [(m, w) for w in (1, 2, 4, 8) for m in ("host", "device")] + [
            ("baseline", 1)
        ]
        if winner not in ("host", "device", "baseline"):
            policies.append((winner, 1))
        for trial in range(-1, 5):
            for slot in range(len(policies)):
                mode, width = policies[(slot + trial + cohort) % len(policies)]
                answers, steps, operand, boundary = [], [], 0, 0
                start = clock()
                for off in range(0, 8, width):
                    chunk = group[off : off + width]
                    if mode == "baseline" or mode.startswith("post"):
                        q = qs[chunk[0]]
                        ans = (
                            idx.run(q, "metal-f32-patch")
                            if mode == "baseline"
                            else banks[int(mode[4:])].run(idx, q)
                        )
                        answers.append(ans)
                        steps.append((clock() - start) * 1000)
                        if mode == "baseline" or ans[2]["dense"]:
                            operand += idx.original_f.nbytes
                            boundary += len(idx.full) // TILE * len(q) * 4
                    else:
                        a, t, s = scan.run(idx, [qs[i] for i in chunk], mode, start)
                        answers.extend(a)
                        steps.extend(t)
                        operand += s["operand_bytes"]
                        boundary += s["host_bytes"]
                ms = (clock() - start) * 1000
                results = [check(i, a) for i, a in zip(group, answers, strict=True)]
                if trial >= 0:
                    emit(
                        "cohort",
                        cohort=cohort,
                        trial=trial,
                        mode=mode,
                        width=width,
                        ms=ms,
                        steps=steps,
                        operand_bytes=operand,
                        host_bytes=boundary,
                        results=results,
                    )


if __name__ == "__main__":
    main()
