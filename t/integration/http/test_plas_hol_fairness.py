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


def start_server(root: Path, port: int, model_dir: str, policy: str):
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
            "KONTINUUM_MAX_BATCH": "4",
            "KONTINUUM_MAX_QUEUE": "64",
            "KONTINUUM_ADMISSION_POLICY": policy,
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


def run_mixed_workload(root: Path, model_dir: str, policy: str) -> dict:
    port = pick_free_port()
    proc, base, health = start_server(root, port, model_dir, policy)
    try:
        assert health.get("admission_policy") == policy, f"unexpected policy in /health: {health}"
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
            # Wait 60 ms so the first 4 monoliths occupy active batch and next 4 queue up.
            time.sleep(0.06)
            s_futs = [pool.submit(fire, "short", i, p, 6) for i, p in enumerate(short_prompts)]
            all_res = [f.result() for f in m_futs + s_futs]

        time.sleep(0.15)
        _, metrics = http_json(f"{base}/metrics")
        assert metrics["live_cow_slabs"] == 0, f"KV slab leak under {policy}: {metrics['live_cow_slabs']}"
        assert metrics["queued_requests"] == 0 and metrics["active_requests"] == 0

        short_lats = sorted(dt for k, _, dt, _ in all_res if k == "short")
        mono_lats = sorted(dt for k, _, dt, _ in all_res if k == "monolith")
        outputs = {(k, idx): txt for k, idx, _, txt in all_res}
        p95_idx = min(len(short_lats) - 1, int(round(0.95 * (len(short_lats) - 1))))
        return {
            "policy": policy,
            "short_p50_ms": statistics.median(short_lats),
            "short_p95_ms": short_lats[p95_idx],
            "short_max_ms": max(short_lats),
            "mono_max_ms": max(mono_lats),
            "reorders": int(metrics.get("plas_reordered_admissions", 0)),
            "qwait_p50_ms": float(metrics.get("queue_wait_p50_ms", 0.0)),
            "qwait_p95_ms": float(metrics.get("queue_wait_p95_ms", 0.0)),
            "live_slabs": int(metrics["live_cow_slabs"]),
            "outputs": outputs,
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

    print("=== RFC 0002 Phase G: Live Metal PLAS vs FIFO Head-of-Line Fairness Suite ===")
    r_fifo = run_mixed_workload(root, model_dir, "fifo")
    r_plas = run_mixed_workload(root, model_dir, "plas")

    parity_ok = (r_fifo["outputs"] == r_plas["outputs"])
    p50_speedup = r_fifo["short_p50_ms"] / max(r_plas["short_p50_ms"], 0.001)
    p95_speedup = r_fifo["short_p95_ms"] / max(r_plas["short_p95_ms"], 0.001)

    print(
        f"  FIFO | short_p50={r_fifo['short_p50_ms']:.1f}ms short_p95={r_fifo['short_p95_ms']:.1f}ms "
        f"mono_max={r_fifo['mono_max_ms']:.1f}ms reorders={r_fifo['reorders']} live={r_fifo['live_slabs']}"
    )
    print(
        f"  PLAS | short_p50={r_plas['short_p50_ms']:.1f}ms short_p95={r_plas['short_p95_ms']:.1f}ms "
        f"mono_max={r_plas['mono_max_ms']:.1f}ms reorders={r_plas['reorders']} live={r_plas['live_slabs']}"
    )
    print(
        f"  PLAS_HOL_FAIRNESS_OK | short_p50_speedup={p50_speedup:.2f}x short_p95_speedup={p95_speedup:.2f}x "
        f"| reorders={r_plas['reorders']} | 16/16_0ulp_parity={parity_ok} | live_cow_slabs=0"
    )

    assert r_fifo["reorders"] == 0, f"expected 0 reorders under FIFO, got {r_fifo['reorders']}"
    assert r_plas["reorders"] >= 1, f"expected >=1 PLAS reorders, got {r_plas['reorders']}"
    assert parity_ok, "0-ULP output mismatch between FIFO and PLAS!"
    assert r_plas["short_p50_ms"] < r_fifo["short_p50_ms"], (
        f"expected PLAS short p50 ({r_plas['short_p50_ms']:.1f}ms) < FIFO ({r_fifo['short_p50_ms']:.1f}ms)"
    )
    assert r_plas["short_p95_ms"] < r_fifo["short_p95_ms"], (
        f"expected PLAS short p95 ({r_plas['short_p95_ms']:.1f}ms) < FIFO ({r_fifo['short_p95_ms']:.1f}ms)"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
