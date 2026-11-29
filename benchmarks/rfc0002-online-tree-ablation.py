#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""RFC 0002 End-to-End Live Apple M2 Pro Metal Co-Design Ablation Benchmark.

Compares progressive layers of Kontinuum's Continuation-Aware Joint Compilation
and Scheduling stack on live Qwen2.5-3B-Instruct Q4_0 over HTTP/Metal:

  Arm A0 (Flat Unshared Baseline):
    4 concurrent clients x 16 independent flat `/v1/completions` (no COW tree,
    no mid-tree beam pruning, no cross-tenant dedup, `prefill_chunk=64`, `pack=0`).
  Arm A1 (+ Hierarchical COW + Cross-Tenant Dedup + Beam Pruning, `chunk=64`, `pack=1`):
    4 concurrent clients x `POST /v1/tree/search` (4 -> beam 2 -> 8 leaves, 32 active leaves).
  Arm A2 (+ Adaptive Coalesced Prefill `chunk=256`, `pack=1`):
    Same 4-client 32-active-leaf workload with `KONTINUUM_PREFILL_CHUNK=256`.
  Arm A3 (+ Adaptive Coalesced Prefill `chunk=512`, `pack=1`):
    Same 4-client 32-active-leaf workload with `KONTINUUM_PREFILL_CHUNK=512`.
  Arm A4 (+ Full Stack: Beam + Cross-Tenant Dedup + `chunk=256` + Level-2 First-Accept Cancel):
    Asymmetric leaf budgets (1 fast 10-tok + 3 deep 40-tok leaves per frontier).

Verifies 0-ULP bit-exact output parity across A1 (`chunk=64`), A2 (`chunk=256`),
and A3 (`chunk=512`) and `live_cow_slabs == 0` across every arm.
"""

import concurrent.futures
import json
import os
import subprocess
import sys
import time
import urllib.request
from pathlib import Path


def http_json(url: str, method: str = "GET", payload=None, timeout: float = 240.0):
    data = None if payload is None else json.dumps(payload).encode("utf-8")
    headers = {"Content-Type": "application/json"} if data is not None else {}
    req = urllib.request.Request(url, data=data, headers=headers, method=method)
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return resp.status, json.loads(resp.read().decode("utf-8"))


def start_server(
    root: Path,
    port: int,
    model_dir: str,
    prefix_pack: int,
    prefill_chunk: int,
    max_batch: int = 32,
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
            "KONTINUUM_PREFILL_CHUNK": str(prefill_chunk),
            "KONTINUUM_ARENA_BLOCKS": "2048",
            "KONTINUUM_PREFIX_PACK": str(prefix_pack),
            "KONTINUUM_JOINT_POLICY": "auto",
            "KONTINUUM_PLAN_SOURCE": str(root / "server" / "http-gateway" / "plan-semantics.ss"),
        }
    )
    proc = subprocess.Popen(
        [str(bin_path), "-:p8,max-heap=4G"],
        cwd=str(root),
        env=env,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
    )
    base = f"http://127.0.0.1:{port}"
    deadline = time.time() + 120.0
    while time.time() < deadline:
        if proc.poll() is not None:
            out = proc.stdout.read() if proc.stdout else ""
            raise RuntimeError(f"server exited early ({proc.returncode}):\n{out}")
        try:
            st, body = http_json(f"{base}/health", timeout=2.0)
            if st == 200 and body.get("status") == "ok":
                return proc, base, body
        except Exception:
            time.sleep(0.25)
    proc.terminate()
    raise TimeoutError("kontinuum-serve failed to become healthy")


def stop_server(proc: subprocess.Popen):
    if proc.poll() is None:
        proc.terminate()
        try:
            proc.wait(timeout=10)
        except subprocess.TimeoutExpired:
            proc.kill()


def shared_prefix() -> str:
    return (
        "<|im_start|>system\n"
        + (
            "You are the Kontinuum continuation-aware joint compiler and scheduler. "
            "Every branch shares immutable ancestor COW Radix-TTL KV slabs across layers "
            "while coalesced prefill and hierarchical FlashGQA packing guarantee 0-ULP parity. "
        )
        * 8
        + "<|im_end|>\n<|im_start|>user\n"
        + "Synthesize concise parallel plans and refine the top candidates.\n"
        + "<|im_end|>\n<|im_start|>assistant\n"
    )


def tree_payload(ci: int, stop_first: bool = False, leaf_max_deep: int = 10) -> dict:
    return {
        "prefix": shared_prefix(),
        "tool_ttl_ms": 30000,
        "rounds": [
            {
                "beam_width": 2,
                "max_tokens": 10,
                "branches": [
                    {"id": f"c{ci}_p0", "suffix": f"Client {ci} Plan A: ", "max_tokens": 10},
                    {"id": f"c{ci}_p1", "suffix": f"Client {ci} Plan B: ", "max_tokens": 10},
                    {"id": f"c{ci}_p2", "suffix": f"Client {ci} Plan C: ", "max_tokens": 10},
                    {"id": f"c{ci}_p3", "suffix": f"Client {ci} Plan D: ", "max_tokens": 10},
                ],
            },
            {
                "beam_width": 1,
                "max_tokens": leaf_max_deep,
                "stop_on_first_accept": stop_first,
                "branches": [
                    {"id": "r0", "suffix": "\nStep 0: ", "max_tokens": 10},
                    {"id": "r1", "suffix": "\nStep 1: ", "max_tokens": leaf_max_deep},
                    {"id": "r2", "suffix": "\nStep 2: ", "max_tokens": leaf_max_deep},
                    {"id": "r3", "suffix": "\nStep 3: ", "max_tokens": leaf_max_deep},
                ],
            },
        ],
    }


def run_flat_baseline(base_url: str, n_clients: int = 4):
    """Arm A0: Unshared flat evaluation of all 4 clients x 16 full depth-2 leaves (20 tok each)."""
    pfx = shared_prefix()
    jobs = []
    for ci in range(n_clients):
        for p in range(4):
            for r in range(4):
                jobs.append((ci, p, r, pfx + f"Client {ci} Plan {p} Step {r}: "))

    def fire(job):
        _ci, _p, _r, prompt = job
        st, body = http_json(
            f"{base_url}/v1/completions",
            "POST",
            {"prompt": prompt, "max_tokens": 20},
            timeout=240.0,
        )
        assert st == 200
        return body["usage"]["completion_tokens"]

    t0 = time.monotonic()
    with concurrent.futures.ThreadPoolExecutor(max_workers=32) as pool:
        gen_toks = sum(pool.map(fire, jobs))
    wall_ms = (time.monotonic() - t0) * 1000.0
    _, m = http_json(f"{base_url}/metrics")
    return wall_ms, gen_toks, m


def run_tree_arm(base_url: str, stop_first: bool = False, leaf_max_deep: int = 10):
    def fire(ci: int):
        st, body = http_json(
            f"{base_url}/v1/tree/search",
            "POST",
            tree_payload(ci, stop_first=stop_first, leaf_max_deep=leaf_max_deep),
            timeout=240.0,
        )
        assert st == 200, f"client {ci} failed: {st}"
        return ci, body

    t0 = time.monotonic()
    results = {}
    with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
        for ci, body in pool.map(fire, range(4)):
            results[ci] = body
    wall_ms = (time.monotonic() - t0) * 1000.0
    _, m = http_json(f"{base_url}/metrics")
    gen_toks = sum(
        b["completion_tokens"]
        for res in results.values()
        for rd in res["rounds"]
        for b in rd["branches"]
    )
    cow_toks = sum(res["search_metrics"]["total_cow_cached_tokens"] for res in results.values())
    saved_toks = sum(res["search_metrics"]["tokens_saved_by_pruning"] for res in results.values())
    return results, wall_ms, gen_toks, cow_toks, saved_toks, m


def collect_outputs(results: dict) -> dict:
    return {
        (ci, d, b["id"]): b["text"]
        for ci, res in results.items()
        for d, rd in enumerate(res["rounds"])
        for b in rd["branches"]
    }


def main():
    root = Path(__file__).resolve().parents[1]
    model_dir = os.environ.get("KONTINUUM_MODEL_DIR", ".cache/models/Qwen2.5-3B-Instruct")

    # Arm A0: Flat unshared baseline (4 clients x 16 leaves = 64 independent completions)
    proc, base, _ = start_server(root, 18970, model_dir, prefix_pack=0, prefill_chunk=64)
    try:
        a0_ms, a0_toks, a0_m = run_flat_baseline(base, n_clients=4)
    finally:
        stop_server(proc)
    assert a0_m["live_cow_slabs"] == 0, a0_m

    # Arm A1..A3: Prefill chunk sweep (64 -> 256 -> 512) with full COW + Dedup + Beam + Pack
    arms = {}
    for idx, chunk in enumerate((64, 256, 512), start=1):
        proc, base, _ = start_server(root, 18970 + idx, model_dir, prefix_pack=1, prefill_chunk=chunk)
        try:
            res, ms, gtoks, ctoks, _saved, m = run_tree_arm(base, stop_first=False, leaf_max_deep=10)
        finally:
            stop_server(proc)
        assert m["live_cow_slabs"] == 0, (chunk, m)
        arms[chunk] = (res, ms, gtoks, ctoks, m)

    # Verify 0-ULP bit-exact output parity across chunk=64, chunk=256, chunk=512
    out64 = collect_outputs(arms[64][0])
    out256 = collect_outputs(arms[256][0])
    out512 = collect_outputs(arms[512][0])
    assert out64 == out256, "0-ULP mismatch between prefill_chunk=64 and 256"
    assert out64 == out512, "0-ULP mismatch between prefill_chunk=64 and 512"

    # Arm A4: Asymmetric deep leaves (1x10 + 3x40 per frontier) Full vs Early-Cancel at chunk=512
    proc, base, _ = start_server(root, 18974, model_dir, prefix_pack=1, prefill_chunk=512)
    try:
        _, a4_full_ms, a4_full_toks, _, _, _ = run_tree_arm(base, stop_first=False, leaf_max_deep=40)
        http_json(f"{base}/v1/sessions", "DELETE")
        time.sleep(0.05)
        _, a4_prune_ms, a4_prune_toks, _, a4_saved, a4_m = run_tree_arm(
            base, stop_first=True, leaf_max_deep=40
        )
    finally:
        stop_server(proc)
    assert a4_m["live_cow_slabs"] == 0, a4_m

    print("=== RFC 0002 Live Apple M2 Pro Metal Co-Design Ablation (Qwen2.5-3B-Instruct Q4_0) ===")
    print(
        f"A0_FLAT_BASELINE      | wall_ms={a0_ms:.2f} | pf_ms={a0_m['prefill_ms']:.1f}({a0_m['prefill_waves']}w) "
        f"| dec_ms={a0_m['decode_ms']:.1f}({a0_m['decode_waves']}w) | gen_toks={a0_toks} "
        f"| peak_slabs={a0_m['peak_cow_slabs']} | live_slabs={a0_m['live_cow_slabs']}"
    )
    for tag, chunk in (("A1_TREE_DEDUP_C64 ", 64), ("A2_TREE_DEDUP_C256", 256), ("A3_TREE_DEDUP_C512", 512)):
        _res, ms, gtoks, ctoks, m = arms[chunk]
        spd_vs_a0 = a0_ms / ms
        tok_s = gtoks / (ms / 1000.0)
        print(
            f"{tag}    | wall_ms={ms:.2f} ({spd_vs_a0:.2f}x vs A0) "
            f"| pf_ms={m['prefill_ms']:.1f}({m['prefill_waves']}w) "
            f"| dec_ms={m['decode_ms']:.1f}({m['decode_waves']}w) "
            f"| cow_toks={ctoks} | ct_hits={m['cross_tenant_cow_hits']} "
            f"| agg_tok_s={tok_s:.1f} | peak_slabs={m['peak_cow_slabs']} "
            f"| 0ulp=True | live_slabs={m['live_cow_slabs']}"
        )
    print(
        f"A4_DEEP_EARLY_CANCEL  | full_ms={a4_full_ms:.2f} | prune_ms={a4_prune_ms:.2f} "
        f"| speedup={a4_full_ms / a4_prune_ms:.2f}x | gen_toks={a4_prune_toks}/{a4_full_toks} "
        f"| tokens_saved={a4_saved} | live_slabs={a4_m['live_cow_slabs']}"
    )
    print("RFC0002_ABLATION_0ULP_OK")


if __name__ == "__main__":
    main()
