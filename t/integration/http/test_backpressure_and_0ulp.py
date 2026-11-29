#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""RFC 0002 Phase D2: HTTP 503 Queue Backpressure & Cross-Kernel Q4_0 0-ULP Suite.

Verifies two production invariants on live Apple Silicon Metal:
  1. Cross-kernel 0-ULP Q4_0 parity (`kont_metal_verify_0ulp_gemm_q4`) across
     all 5 hardware MMA tile families and unaligned tail batch sizes
     `B in (1, 7, 8, 16, 31, 32, 64)`.
  2. Explicit linearizable HTTP 503 queue backpressure (`KONTINUUM_MAX_QUEUE=4`,
     `KONTINUUM_MAX_BATCH=2`, `KONTINUUM_HTTP_TIMEOUT_S=60`):
       - `/health` advertises `max_queue == 4`.
       - A burst of 24 distinct concurrent requests triggers fast HTTP `503`
         rejections (`Retry-After: 1`, `error == "queue_full"`, median < 50 ms)
         with zero TCP hangs or 500s.
       - Admitted requests finish cleanly with HTTP `200`, `/metrics` matches
         exact `queue_rejected_requests`, and `live_cow_slabs == 0`.
       - A post-burst probe recovers immediately with HTTP `200` and
         `live_cow_slabs == 0`.
"""

import concurrent.futures
import ctypes
import json
import os
import socket
import statistics
import subprocess
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path


def pick_free_port() -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        s.bind(("127.0.0.1", 0))
        return int(s.getsockname()[1])


def verify_q4_0ulp_cross_kernel(root: Path) -> None:
    ext = "dylib" if sys.platform == "darwin" else "so"
    lib_path = root / ".gerbil" / "runtime" / f"libkontinuum_substrate.{ext}"
    assert lib_path.exists(), f"missing substrate library: {lib_path}"
    lib = ctypes.CDLL(str(lib_path))
    lib.kont_metal_available.restype = ctypes.c_int32
    lib.kont_metal_verify_0ulp_gemm_q4.argtypes = [ctypes.c_uint32, ctypes.c_uint32]
    lib.kont_metal_verify_0ulp_gemm_q4.restype = ctypes.c_int32
    assert lib.kont_metal_available() == 1, "Metal backend unavailable"

    batches = (1, 7, 8, 16, 31, 32, 64)
    for b in batches:
        ok = lib.kont_metal_verify_0ulp_gemm_q4(256, b)
        assert ok == 1, f"Q4_0 cross-kernel 0-ULP check failed at B={b}"
    print(f"  [sub-test A] Q4_0 cross-kernel 0-ULP verified across B={list(batches)}")


def http_post_raw(url: str, payload: dict, timeout: float = 90.0):
    t0 = time.perf_counter()
    data = json.dumps(payload).encode("utf-8")
    req = urllib.request.Request(
        url,
        data=data,
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            body = json.loads(resp.read().decode("utf-8"))
            hdrs = dict(resp.headers.items())
            return resp.status, (time.perf_counter() - t0) * 1000.0, hdrs, body
    except urllib.error.HTTPError as e:
        raw = e.read().decode("utf-8", errors="replace")
        try:
            body = json.loads(raw)
        except Exception:
            body = {"raw": raw}
        hdrs = dict(e.headers.items()) if e.headers else {}
        return e.code, (time.perf_counter() - t0) * 1000.0, hdrs, body


def http_get_json(url: str, timeout: float = 30.0):
    with urllib.request.urlopen(url, timeout=timeout) as resp:
        return resp.status, json.loads(resp.read().decode("utf-8"))


def start_server(root: Path, port: int, model_dir: str):
    bin_path = (
        root / ".gerbil" / "service" / "kontinuum-serve"
        if sys.platform == "darwin"
        else root / ".gerbil" / "bin" / "kontinuum-serve"
    )
    env = os.environ.copy()
    env.update(
        {
            "KONTINUUM_PORT": str(port),
            "KONTINUUM_MODEL_DIR": model_dir,
            "KONTINUUM_QUANT": os.environ.get("KONTINUUM_QUANT", "q4"),
            "KONTINUUM_MAX_BATCH": "2",
            "KONTINUUM_MAX_QUEUE": "4",
            "KONTINUUM_HTTP_TIMEOUT_S": "60",
            "KONTINUUM_PREFILL_CHUNK": "128",
            "KONTINUUM_ARENA_BLOCKS": "512",
            "KONTINUUM_PREFIX_PACK": "1",
            "KONTINUUM_CROSS_TENANT_DEDUP": "0",
            "KONTINUUM_RESULT_CACHE_TTL_MS": "0",
            "KONTINUUM_PLAN_SOURCE": str(root / "server" / "http-gateway" / "plan-semantics.ss"),
        }
    )
    proc = subprocess.Popen(
        [str(bin_path), "-:p4"],
        cwd=str(root),
        env=env,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
    )
    base = f"http://127.0.0.1:{port}"
    deadline = time.time() + 90.0
    while time.time() < deadline:
        if proc.poll() is not None:
            out = proc.stdout.read() if proc.stdout else ""
            raise RuntimeError(f"kontinuum-serve exited early ({proc.returncode}):\n{out}")
        try:
            st, h = http_get_json(f"{base}/health", timeout=2.0)
            if st == 200 and h.get("status") == "ok":
                return proc, base, h
        except Exception:
            time.sleep(0.25)
    proc.terminate()
    raise RuntimeError("kontinuum-serve health check timed out")


def main() -> int:
    root = Path(__file__).resolve().parents[3]
    model_dir = os.environ.get("KONTINUUM_MODEL_DIR", ".cache/models/Qwen2.5-3B-Instruct")

    print("=== RFC 0002 Phase D2: Backpressure & Q4_0 0-ULP Integration Suite ===")
    verify_q4_0ulp_cross_kernel(root)

    port = pick_free_port()
    proc, base, health = start_server(root, port, model_dir)
    try:
        assert health.get("max_queue") == 4, f"expected max_queue=4 in /health, got {health}"
        assert health.get("max_batch") == 2, f"expected max_batch=2 in /health, got {health}"

        # Warm up 1 tiny request so Metal pipelines are hot before burst timing.
        st0, _, _, _ = http_post_raw(
            f"{base}/v1/completions",
            {"prompt": "Warmup request: reply OK.", "max_tokens": 2},
        )
        assert st0 == 200, f"warmup failed: {st0}"

        # Sub-test B: 24 distinct concurrent requests against max_batch=2, max_queue=4.
        # Distinct ~160-token prompts keep GPU prefill + 20-token decode busy long enough
        # for queue saturation to trigger deterministic linearizable 503 rejections.
        filler = " ".join(f"clause_{k}=verified_token_{k % 17}" for k in range(48))

        def fire_one(idx: int):
            prompt = (
                f"Request #{idx} audit log [{filler}]. "
                f"Summarize distinct item {idx} concisely:"
            )
            return idx, http_post_raw(
                f"{base}/v1/completions",
                {"prompt": prompt, "max_tokens": 20},
                timeout=90.0,
            )

        with concurrent.futures.ThreadPoolExecutor(max_workers=24) as pool:
            futs = [pool.submit(fire_one, i) for i in range(24)]
            results = [f.result() for f in futs]

        ok_200 = []
        rej_503 = []
        other = []
        for idx, (status, lat_ms, hdrs, body) in results:
            if status == 200:
                ok_200.append((idx, lat_ms, body))
            elif status == 503:
                rej_503.append((idx, lat_ms, hdrs, body))
            else:
                other.append((idx, status, lat_ms, body))

        assert not other, f"unexpected HTTP statuses during burst: {other}"
        assert len(ok_200) >= 2, f"expected >=2 admitted 200 responses, got {len(ok_200)}"
        assert len(rej_503) >= 10, (
            f"expected >=10 explicit 503 rejections under 24-way burst with max_queue=4, "
            f"got {len(rej_503)} (ok_200={len(ok_200)})"
        )

        rej_lats = [lat for _, lat, _, _ in rej_503]
        med_503_ms = statistics.median(rej_lats)
        max_503_ms = max(rej_lats)
        for idx, lat_ms, hdrs, body in rej_503:
            assert body.get("error") == "queue_full", f"req {idx} bad 503 body: {body}"
            assert body.get("max_queue") == 4, f"req {idx} missing max_queue: {body}"
            retry_after = hdrs.get("Retry-After") or hdrs.get("retry-after")
            assert retry_after == "1", f"req {idx} missing Retry-After: 1 header: {hdrs}"

        assert med_503_ms < 50.0, f"median 503 latency too slow: {med_503_ms:.2f} ms"
        assert max_503_ms < 250.0, f"max 503 latency too slow: {max_503_ms:.2f} ms"

        # Wait briefly for any final slab release and verify metrics & zero leak.
        time.sleep(0.15)
        st_m, metrics = http_get_json(f"{base}/metrics")
        assert st_m == 200
        assert metrics["queue_rejected_requests"] == len(rej_503), (
            f"metrics mismatch: {metrics['queue_rejected_requests']} vs {len(rej_503)}"
        )
        assert metrics["queued_requests"] == 0, f"stuck queued_requests: {metrics['queued_requests']}"
        assert metrics["active_requests"] == 0, f"stuck active_requests: {metrics['active_requests']}"
        assert metrics["live_cow_slabs"] == 0, f"KV slab leak after burst: {metrics['live_cow_slabs']}"

        # Post-burst recovery probe.
        st_rec, rec_ms, _, rec_body = http_post_raw(
            f"{base}/v1/completions",
            {"prompt": "Recovery probe: state ready.", "max_tokens": 6},
        )
        assert st_rec == 200 and rec_body.get("choices"), f"recovery probe failed: {st_rec} {rec_body}"
        time.sleep(0.1)
        _, metrics2 = http_get_json(f"{base}/metrics")
        assert metrics2["live_cow_slabs"] == 0, f"KV slab leak after recovery: {metrics2['live_cow_slabs']}"

        print(
            f"  [sub-test B] burst=24 max_queue=4 -> ok_200={len(ok_200)} rej_503={len(rej_503)} "
            f"med_503_ms={med_503_ms:.2f} max_503_ms={max_503_ms:.2f} recovery_ms={rec_ms:.1f} "
            f"live_cow_slabs={metrics2['live_cow_slabs']}"
        )

        # Sub-test C (Phase E2): Linearizable tree-level admission budget reservation.
        # Fire 8 concurrent 4-branch `/v1/tree/generate` requests against max_queue=4:
        # each tree reserves cost=min(4,4)=4 slots atomically, so colliding trees must
        # fail fast with HTTP 503 (zero half-admitted trees) and drain reserved_queue_slots -> 0.
        rej_before_c = metrics2["queue_rejected_requests"]

        def fire_tree(idx: int):
            payload = {
                "prefix": f"Tree admission audit #{idx} [{filler}] Root: ",
                "max_tokens": 12,
                "branches": [
                    {"id": f"t{idx}_b{b}", "suffix": f"Option {b}: "} for b in range(4)
                ],
            }
            return idx, http_post_raw(f"{base}/v1/tree/generate", payload, timeout=120.0)

        with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool:
            tfuts = [pool.submit(fire_tree, i) for i in range(8)]
            tresults = [f.result() for f in tfuts]

        t_ok = []
        t_503 = []
        t_other = []
        for idx, (status, lat_ms, hdrs, body) in tresults:
            if status == 200:
                t_ok.append((idx, lat_ms, body))
            elif status == 503:
                t_503.append((idx, lat_ms, hdrs, body))
            else:
                t_other.append((idx, status, lat_ms, body))

        assert not t_other, f"unexpected tree HTTP statuses: {t_other}"
        assert len(t_ok) >= 1, f"expected >=1 admitted tree, got {len(t_ok)}"
        assert len(t_503) >= 4, (
            f"expected >=4 explicit 503 rejections under 8-way tree burst with max_queue=4, "
            f"got {len(t_503)} (t_ok={len(t_ok)})"
        )
        for idx, _, body in t_ok:
            assert len(body.get("branches", [])) == 4, f"tree {idx} half-admitted: {body}"
        for idx, _, hdrs, body in t_503:
            assert body.get("error") == "queue_full", f"tree {idx} bad 503 body: {body}"
            retry_after = hdrs.get("Retry-After") or hdrs.get("retry-after")
            assert retry_after == "1", f"tree {idx} missing Retry-After: 1: {hdrs}"

        t_med_503 = statistics.median(lat for _, lat, _, _ in t_503)
        t_max_503 = max(lat for _, lat, _, _ in t_503)
        assert t_med_503 < 50.0, f"median tree 503 latency too slow: {t_med_503:.2f} ms"
        assert t_max_503 < 250.0, f"max tree 503 latency too slow: {t_max_503:.2f} ms"

        time.sleep(0.15)
        _, metrics3 = http_get_json(f"{base}/metrics")
        assert metrics3["queue_rejected_requests"] == rej_before_c + len(t_503), (
            f"tree reject counter mismatch: {metrics3['queue_rejected_requests']} vs {rej_before_c + len(t_503)}"
        )
        assert metrics3["reserved_queue_slots"] == 0, (
            f"leaked reserved_queue_slots: {metrics3['reserved_queue_slots']}"
        )
        assert metrics3["queued_requests"] == 0, f"stuck queued_requests: {metrics3['queued_requests']}"
        assert metrics3["active_requests"] == 0, f"stuck active_requests: {metrics3['active_requests']}"
        assert metrics3["live_cow_slabs"] == 0, f"KV slab leak after tree burst: {metrics3['live_cow_slabs']}"
        qw_n = int(metrics3.get("queue_wait_samples", 0))
        qw_p50 = float(metrics3.get("queue_wait_p50_ms", -1.0))
        qw_p95 = float(metrics3.get("queue_wait_p95_ms", -1.0))
        qw_p99 = float(metrics3.get("queue_wait_p99_ms", -1.0))
        assert qw_n >= 6, f"expected >=6 queue-wait latency samples, got {qw_n}"
        assert 0.0 <= qw_p50 <= qw_p95 <= qw_p99, (
            f"non-monotonic queue-wait percentiles: p50={qw_p50}, p95={qw_p95}, p99={qw_p99}"
        )

        print(
            f"  [sub-test C] tree_burst=8 (4 branches/tree) max_queue=4 -> ok_200={len(t_ok)} "
            f"rej_503={len(t_503)} med_503_ms={t_med_503:.2f} max_503_ms={t_max_503:.2f} "
            f"reserved_after={metrics3['reserved_queue_slots']} "
            f"qwait_ms(n={qw_n},p50={qw_p50:.2f},p95={qw_p95:.2f},p99={qw_p99:.2f}) "
            f"live_cow_slabs={metrics3['live_cow_slabs']}"
        )
        print("BACKPRESSURE_AND_0ULP_OK")
        return 0
    finally:
        proc.terminate()
        try:
            proc.wait(timeout=10)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait(timeout=5)


if __name__ == "__main__":
    raise SystemExit(main())
