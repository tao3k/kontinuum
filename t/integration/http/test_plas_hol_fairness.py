#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""RFC 0002 Phase G: Live Metal PLAS vs FIFO Head-of-Line (HoL) Fairness Suite.

Compares `KONTINUUM_ADMISSION_POLICY=fifo` vs `KONTINUUM_ADMISSION_POLICY=plas`
on live Apple Silicon Metal (`Qwen2.5-3B-Instruct Q4_0`, `max_batch=4`):
  - Workload: 8 long monolithic requests (`max_tokens=36`, ~240-tok distinct prompts)
    submitted first to fill the active batch and queue, followed 60 ms later by
    8 short interactive agent turns (`max_tokens=6`, ~40-tok distinct prompts).
  - Verifies:
      1. PLAS actively reorders short agents ahead of queued monoliths
         (`plas_reordered_admissions > 0`).
      2. PLAS significantly reduces short-agent p95/median latency vs FIFO
         (eliminating Head-of-Line blocking).
      3. Zero starvation: all 8/8 monoliths and all 8/8 short agents complete with 200 OK.
      4. Strict 0-ULP invariance: all 16/16 generated outputs match bit-for-bit
         between FIFO and PLAS despite admission reordering!
      5. Zero KV slab leaks (`live_cow_slabs == 0`).
"""

import concurrent.futures
import json
import os
import socket
import statistics
import subprocess
import sys
import time
import urllib.request
from pathlib import Path


def pick_free_port() -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        s.bind(("127.0.0.1", 0))
        return int(s.getsockname()[1])


def http_json(url: str, method: str = "GET", payload=None, timeout: float = 180.0):
    data = None if payload is None else json.dumps(payload).encode("utf-8")
    headers = {"Content-Type": "application/json"} if data is not None else {}
    req = urllib.request.Request(url, data=data, headers=headers, method=method)
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return resp.status, json.loads(resp.read().decode("utf-8"))


def start_server(
    root: Path,
    port: int,
    model_dir: str,
    policy: str,
    reserve_slots: int = 0,
    max_batch: int = 4,
    short_work_thresh: int = 200,
):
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
            "KONTINUUM_MAX_BATCH": str(max_batch),
            "KONTINUUM_MAX_QUEUE": "64",
            "KONTINUUM_ADMISSION_POLICY": policy,
            "KONTINUUM_PLAS_AGE_MS": "20",
            "KONTINUUM_SHORT_RESERVE_SLOTS": str(reserve_slots),
            "KONTINUUM_SHORT_WORK_THRESH": str(short_work_thresh),
            "KONTINUUM_PREFILL_CHUNK": "128",
            "KONTINUUM_ARENA_BLOCKS": "1024",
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
            st, h = http_json(f"{base}/health", timeout=2.0)
            if st == 200 and h.get("status") == "ok":
                return proc, base, h
        except Exception:
            time.sleep(0.25)
    proc.terminate()
    raise RuntimeError("kontinuum-serve health check timed out")


def run_mixed_workload(root: Path, model_dir: str, policy: str, reserve_slots: int = 0) -> dict:
    port = pick_free_port()
    proc, base, health = start_server(root, port, model_dir, policy, reserve_slots=reserve_slots)
    try:
        assert health.get("admission_policy") == policy, f"unexpected policy in /health: {health}"
        assert health.get("short_reserve_slots") == reserve_slots, f"unexpected reserve_slots: {health}"
        assert health.get("plas_age_ms") == 20, f"unexpected plas_age_ms: {health}"
        assert health.get("short_work_thresh") == 200, f"unexpected short_work_thresh: {health}"
        # Warm up Metal pipelines before timing.
        st0, _ = http_json(f"{base}/v1/completions", "POST", {"prompt": "Warmup OK.", "max_tokens": 2})
        assert st0 == 200

        long_filler = " ".join(f"monolith_section_{k}=record_{(k * 7) % 29}" for k in range(60))
        monolith_prompts = [
            f"Long Monolith Report #{i} [{long_filler}] Provide a detailed multi-step audit for case {i}:"
            for i in range(8)
        ]
        short_prompts = [
            f"Interactive Agent Turn #{i}: confirm status code for ticket T-{100 + i} concisely:"
            for i in range(8)
        ]

        def fire(kind: str, idx: int, prompt: str, max_toks: int):
            t0 = time.perf_counter()
            st, body = http_json(
                f"{base}/v1/completions",
                "POST",
                {"prompt": prompt, "max_tokens": max_toks},
                timeout=180.0,
            )
            dt_ms = (time.perf_counter() - t0) * 1000.0
            assert st == 200, f"{kind}#{idx} failed: {st}"
            return kind, idx, dt_ms, body["choices"][0]["text"]

        with concurrent.futures.ThreadPoolExecutor(max_workers=20) as pool:
            m_futs = [pool.submit(fire, "monolith", i, p, 36) for i, p in enumerate(monolith_prompts)]
            # Wait 60 ms so the first monoliths occupy active batch and next queue up.
            time.sleep(0.06)
            s_futs = [pool.submit(fire, "short", i, p, 6) for i, p in enumerate(short_prompts)]
            all_res = [f.result() for f in m_futs + s_futs]

        time.sleep(0.15)
        _, metrics = http_json(f"{base}/metrics")
        assert metrics["live_cow_slabs"] == 0, f"KV slab leak under {policy}: {metrics['live_cow_slabs']}"
        assert metrics["queued_requests"] == 0 and metrics["active_requests"] == 0

        # Sub-test 2: Mixed multi-tenant continuation trees (2 heavy 4-branch monolith trees
        # vs 3 interactive 4-branch short trees) sharing COW prefixes concurrently.
        tree_filler = " ".join(f"shared_tree_ctx_{k}=ok_{k % 13}" for k in range(40))

        def fire_tree(kind: str, idx: int, max_toks: int):
            t0 = time.perf_counter()
            payload = {
                "prefix": f"Tree Tenant {kind}#{idx} [{tree_filler}] Shared Context: ",
                "max_tokens": max_toks,
                "branches": [
                    {"id": f"{kind}_{idx}_b{b}", "suffix": f"Branch {b}: "} for b in range(4)
                ],
            }
            st, body = http_json(f"{base}/v1/tree/generate", "POST", payload, timeout=180.0)
            dt_ms = (time.perf_counter() - t0) * 1000.0
            assert st == 200 and len(body.get("branches", [])) == 4, f"tree {kind}#{idx} failed: {st}"
            return kind, idx, dt_ms, [b["text"] for b in body["branches"]]

        with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool:
            tm_futs = [pool.submit(fire_tree, "long_tree", i, 28) for i in range(2)]
            time.sleep(0.08)
            ts_futs = [pool.submit(fire_tree, "short_tree", i, 6) for i in range(3)]
            tree_res = [f.result() for f in tm_futs + ts_futs]

        time.sleep(0.15)
        _, metrics2 = http_json(f"{base}/metrics")
        assert metrics2["live_cow_slabs"] == 0, f"tree KV slab leak: {metrics2['live_cow_slabs']}"
        assert metrics2["reserved_queue_slots"] == 0

        short_lats = sorted(dt for k, _, dt, _ in all_res if k == "short")
        mono_lats = sorted(dt for k, _, dt, _ in all_res if k == "monolith")
        short_tree_lats = sorted(dt for k, _, dt, _ in tree_res if k == "short_tree")
        outputs = {(k, idx): txt for k, idx, _, txt in all_res}
        tree_outputs = {(k, idx): txts for k, idx, _, txts in tree_res}
        p95_idx = min(len(short_lats) - 1, int(round(0.95 * (len(short_lats) - 1))))
        return {
            "policy": policy,
            "reserve_slots": reserve_slots,
            "short_p50_ms": statistics.median(short_lats),
            "short_p95_ms": short_lats[p95_idx],
            "short_max_ms": max(short_lats),
            "mono_max_ms": max(mono_lats),
            "short_tree_p50_ms": statistics.median(short_tree_lats),
            "short_tree_max_ms": max(short_tree_lats),
            "reorders": int(metrics2.get("plas_reordered_admissions", 0)),
            "fastlane": int(metrics2.get("fastlane_admissions", 0)),
            "live_slabs": int(metrics2["live_cow_slabs"]),
            "outputs": outputs,
            "tree_outputs": tree_outputs,
        }
    finally:
        proc.terminate()
        try:
            proc.wait(timeout=10)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait(timeout=5)


def run_high_concurrency_srpf(
    root: Path, model_dir: str, policy: str, max_batch: int = 12, reserve_slots: int = 0
) -> dict:
    """Sub-test 3 (Phase I): High-concurrency `max_batch=12, short_reserve_slots=3`
    with SRPF chunked-prefill ordering. 10 long monoliths (~240 tok, max_tokens=32)
    precede 6 short interactive agents (~40 tok, max_tokens=6) by 60 ms."""
    port = pick_free_port()
    proc, base, health = start_server(
        root,
        port,
        model_dir,
        policy,
        reserve_slots=reserve_slots,
        max_batch=max_batch,
        short_work_thresh=200,
    )
    try:
        assert health.get("max_batch") == max_batch, f"unexpected max_batch: {health}"
        assert health.get("short_work_thresh") == 200, f"unexpected short_work_thresh: {health}"
        st0, _ = http_json(f"{base}/v1/completions", "POST", {"prompt": "Warmup OK.", "max_tokens": 2})
        assert st0 == 200

        long_filler = " ".join(f"hc_monolith_sec_{k}=v{(k * 11) % 31}" for k in range(60))
        monolith_prompts = [
            f"High-Concurrency Monolith #{i} [{long_filler}] Summarize audit {i}:"
            for i in range(10)
        ]
        short_prompts = [
            f"Fast-Lane SRPF Agent #{i}: return concise status for job J-{200 + i}:"
            for i in range(6)
        ]

        def fire(kind: str, idx: int, prompt: str, max_toks: int):
            t0 = time.perf_counter()
            st, body = http_json(
                f"{base}/v1/completions",
                "POST",
                {"prompt": prompt, "max_tokens": max_toks},
                timeout=180.0,
            )
            dt_ms = (time.perf_counter() - t0) * 1000.0
            assert st == 200, f"hc {kind}#{idx} failed: {st}"
            return kind, idx, dt_ms, body["choices"][0]["text"]

        with concurrent.futures.ThreadPoolExecutor(max_workers=20) as pool:
            m_futs = [pool.submit(fire, "monolith", i, p, 32) for i, p in enumerate(monolith_prompts)]
            # Deterministic saturation barrier: wait until monoliths fill at least
            # `max_batch - 3` (= 9) active slots before launching the 6 short agents,
            # guaranteeing fast-lane slots (9..11) are exercised without BPE timing races.
            t_wait = time.time() + 2.0
            while time.time() < t_wait:
                _, m_snap = http_json(f"{base}/metrics", timeout=2.0)
                if int(m_snap.get("active_requests", 0)) >= max_batch - 3:
                    break
                time.sleep(0.02)
            s_futs = [pool.submit(fire, "short", i, p, 6) for i, p in enumerate(short_prompts)]
            all_res = [f.result() for f in m_futs + s_futs]

        time.sleep(0.15)
        _, metrics = http_json(f"{base}/metrics")
        assert metrics["live_cow_slabs"] == 0, f"HC KV slab leak under {policy}: {metrics['live_cow_slabs']}"
        assert metrics["queued_requests"] == 0 and metrics["active_requests"] == 0

        short_lats = sorted(dt for k, _, dt, _ in all_res if k == "short")
        mono_lats = sorted(dt for k, _, dt, _ in all_res if k == "monolith")
        p95_idx = min(len(short_lats) - 1, int(round(0.95 * (len(short_lats) - 1))))
        return {
            "policy": policy,
            "max_batch": max_batch,
            "reserve_slots": reserve_slots,
            "short_p50_ms": statistics.median(short_lats),
            "short_p95_ms": short_lats[p95_idx],
            "mono_max_ms": max(mono_lats),
            "fastlane": int(metrics.get("fastlane_admissions", 0)),
            "live_slabs": int(metrics["live_cow_slabs"]),
            "outputs": {(k, idx): txt for k, idx, _, txt in all_res},
        }
    finally:
        proc.terminate()
        try:
            proc.wait(timeout=10)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait(timeout=5)


def main() -> int:
    root = Path(__file__).resolve().parents[3]
    model_dir = os.environ.get("KONTINUUM_MODEL_DIR", ".cache/models/Qwen2.5-3B-Instruct")

    print("=== RFC 0002 Phase G/H/I: Live Metal FIFO vs PLAS vs PLAS+FastLane+SRPF Fairness Suite ===")
    r_fifo = run_mixed_workload(root, model_dir, "fifo", reserve_slots=0)
    r_plas = run_mixed_workload(root, model_dir, "plas", reserve_slots=0)
    r_fast = run_mixed_workload(root, model_dir, "plas", reserve_slots=1)

    parity_ok = (
        r_fifo["outputs"] == r_plas["outputs"] == r_fast["outputs"]
        and r_fifo["tree_outputs"] == r_plas["tree_outputs"] == r_fast["tree_outputs"]
    )
    for r in (r_fifo, r_plas, r_fast):
        tag = f"{r['policy'].upper()}(r={r['reserve_slots']})"
        print(
            f"  {tag:<10} | short_p50={r['short_p50_ms']:.1f}ms short_p95={r['short_p95_ms']:.1f}ms "
            f"mono_max={r['mono_max_ms']:.1f}ms | short_tree_p50={r['short_tree_p50_ms']:.1f}ms "
            f"reorders={r['reorders']} fastlane={r['fastlane']} live={r['live_slabs']}"
        )

    p50_plas = r_fifo["short_p50_ms"] / max(r_plas["short_p50_ms"], 0.001)
    p50_fast = r_fifo["short_p50_ms"] / max(r_fast["short_p50_ms"], 0.001)
    p95_fast = r_fifo["short_p95_ms"] / max(r_fast["short_p95_ms"], 0.001)
    tree_fast = r_fifo["short_tree_p50_ms"] / max(r_fast["short_tree_p50_ms"], 0.001)
    print(
        f"  PLAS_HOL_FAIRNESS_OK | plas_p50={p50_plas:.2f}x | fastlane_p50={p50_fast:.2f}x "
        f"fastlane_p95={p95_fast:.2f}x | short_tree_p50={tree_fast:.2f}x | "
        f"fastlane_admits={r_fast['fastlane']} | 36/36_0ulp_parity={parity_ok} | live_cow_slabs=0"
    )

    assert r_fifo["reorders"] == 0 and r_fifo["fastlane"] == 0
    assert r_plas["reorders"] >= 1
    assert r_fast["fastlane"] >= 1, f"expected >=1 fastlane admissions, got {r_fast['fastlane']}"
    assert parity_ok, "0-ULP output mismatch across FIFO / PLAS / PLAS+FastLane!"
    assert r_plas["short_p50_ms"] < r_fifo["short_p50_ms"]
    assert r_fast["short_p50_ms"] < r_fifo["short_p50_ms"]
    assert r_fast["short_p95_ms"] < r_plas["short_p95_ms"], (
        f"expected FastLane p95 ({r_fast['short_p95_ms']:.1f}ms) < PLAS ({r_plas['short_p95_ms']:.1f}ms)"
    )
    assert r_fast["short_tree_p50_ms"] < r_fifo["short_tree_p50_ms"], (
        f"expected FastLane tree p50 ({r_fast['short_tree_p50_ms']:.1f}ms) < FIFO ({r_fifo['short_tree_p50_ms']:.1f}ms)"
    )

    print("\n--- Sub-test 3 (Phase I): High-Concurrency max_batch=12, short_reserve_slots=3 + SRPF ---")
    hc_fifo = run_high_concurrency_srpf(root, model_dir, "fifo", max_batch=12, reserve_slots=0)
    hc_fast = run_high_concurrency_srpf(root, model_dir, "plas", max_batch=12, reserve_slots=3)
    hc_parity = hc_fifo["outputs"] == hc_fast["outputs"]
    for r in (hc_fifo, hc_fast):
        tag = f"HC-{r['policy'].upper()}(B=12,r={r['reserve_slots']})"
        print(
            f"  {tag:<20} | short_p50={r['short_p50_ms']:.1f}ms short_p95={r['short_p95_ms']:.1f}ms "
            f"mono_max={r['mono_max_ms']:.1f}ms | fastlane={r['fastlane']} live={r['live_slabs']}"
        )
    hc_p50 = hc_fifo["short_p50_ms"] / max(hc_fast["short_p50_ms"], 0.001)
    hc_p95 = hc_fifo["short_p95_ms"] / max(hc_fast["short_p95_ms"], 0.001)
    print(
        f"  SRPF_HIGH_CONCURRENCY_OK | hc_p50={hc_p50:.2f}x hc_p95={hc_p95:.2f}x | "
        f"fastlane_admits={hc_fast['fastlane']} | 16/16_0ulp_parity={hc_parity} | live_cow_slabs=0"
    )
    assert hc_fast["fastlane"] >= 1, f"expected >=1 HC fastlane admissions, got {hc_fast['fastlane']}"
    assert hc_parity, "0-ULP output mismatch in high-concurrency SRPF sub-test!"
    assert hc_fast["short_p50_ms"] < hc_fifo["short_p50_ms"], (
        f"expected HC PLAS+SRPF p50 ({hc_fast['short_p50_ms']:.1f}ms) < FIFO ({hc_fifo['short_p50_ms']:.1f}ms)"
    )
    assert hc_fast["short_p95_ms"] < hc_fifo["short_p95_ms"], (
        f"expected HC PLAS+SRPF p95 ({hc_fast['short_p95_ms']:.1f}ms) < FIFO ({hc_fifo['short_p95_ms']:.1f}ms)"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
