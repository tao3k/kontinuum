#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""End-to-end live HTTP + Metal GPU verification of POST /v1/tree/generate:
  1. Single shared-prefix COW pin + 8-branch parallel fan-out via `:std/sync/nursery`
     `parallel-map` over continuous-batching Metal Q4_0.
  2. Prefix-lineage packing (`prefix_packed_waves > 0`, `prefix_coalesced_rows > 0`)
     with bit-exact 0-ULP output parity vs. KONTINUUM_PREFIX_PACK=0.
  3. Per-branch contract verification & rollback inside the tree, automatic winner
     selection, and deterministic zero-leak reclamation (`live_cow_slabs == 0`).
"""

import json
import os
import signal
import subprocess
import sys
import time
import urllib.request
from pathlib import Path


def http_json(url, method="GET", payload=None, timeout=120):
    data = None if payload is None else json.dumps(payload).encode("utf-8")
    headers = {"Content-Type": "application/json"} if data is not None else {}
    req = urllib.request.Request(url, data=data, headers=headers, method=method)
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return resp.status, json.loads(resp.read().decode("utf-8"))


def wait_ready(base_url, proc, timeout_s=30.0):
    t0 = time.monotonic()
    while time.monotonic() - t0 < timeout_s:
        if proc.poll() is not None:
            raise RuntimeError(f"server exited early with code {proc.returncode}")
        try:
            st, body = http_json(f"{base_url}/health", timeout=2)
            if st == 200 and body.get("status") == "ok":
                return body
        except Exception:
            time.sleep(0.15)
    raise TimeoutError(f"server at {base_url} did not become ready within {timeout_s}s")


def start_server(root: Path, port: int, model_dir: str, prefix_pack: int):
    srv_bin = root / ".gerbil/service/kontinuum-serve"
    if not srv_bin.exists():
        srv_bin = root / ".gerbil/bin/kontinuum-serve"
    env = os.environ.copy()
    env.update(
        {
            "KONTINUUM_PORT": str(port),
            "KONTINUUM_MODEL_DIR": model_dir,
            "KONTINUUM_QUANT": os.environ.get("KONTINUUM_QUANT", "q4"),
            "KONTINUUM_MAX_BATCH": "16",
            "KONTINUUM_PREFIX_PACK": str(prefix_pack),
            "KONTINUUM_JOINT_POLICY": "auto",
            "KONTINUUM_PLAN_SOURCE": str(root / "server/http-gateway/plan-semantics.ss"),
        }
    )
    proc = subprocess.Popen(
        [str(srv_bin), "-:p8,max-heap=2G"],
        cwd=str(root),
        env=env,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
    )
    base = f"http://127.0.0.1:{port}"
    health = wait_ready(base, proc)
    return proc, base, health


def stop_server(proc):
    if proc.poll() is None:
        proc.send_signal(signal.SIGTERM)
        try:
            proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait(timeout=3)


def make_tree_payload():
    shared_prefix = (
        "Kontinuum shared system context:\n"
        + "kv_page_size=16 mode=zero_copy_cow determinism=0ulp verifier=active.\n" * 18
    )
    branches = []
    for i in range(8):
        spec = {
            "id": f"b{i}",
            "suffix": f"Branch {i} action summary:",
            "max_tokens": 16,
        }
        if i == 3:
            spec["ban_substr"] = "summary"
        if i == 7:
            spec["plan_contract"] = {
                "forbidden_substrings": ["forbidden_token_xyz"],
                "max_repairs": 2,
            }
        branches.append(spec)
    return {
        "prefix": shared_prefix,
        "branches": branches,
        "max_tokens": 16,
        "tool_ttl_ms": 30000,
    }


def make_asymmetric_pruning_payload(stop_on_first_accept: bool) -> dict:
    shared_prefix = (
        "<|im_start|>system\n"
        + (
            "You are the Kontinuum continuation-aware inference scheduler on Apple Silicon. "
            "Every branch shares this immutable COW Radix-TTL KV prefix slab across all layers. "
            "Early-cancel pruning terminates losing trajectories mid-stream with zero slab leaks. "
        )
        * 10
        + "<|im_end|>\n<|im_start|>user\n"
        + "Compare speculative branch trajectories over shared KV slabs.\n"
        + "<|im_end|>\n<|im_start|>assistant\n"
    )
    branches = []
    for i in range(8):
        branches.append(
            {
                "id": f"b{i}",
                "suffix": f"Candidate {i} (fast={i == 0}): ",
                "max_tokens": 12 if i == 0 else 64,
            }
        )
    return {
        "prefix": shared_prefix,
        "branches": branches,
        "max_tokens": 64,
        "tool_ttl_ms": 30000,
        "stop_on_first_accept": stop_on_first_accept,
    }


def main():
    root = Path(__file__).resolve().parents[3]
    model_dir = os.environ.get("KONTINUUM_MODEL_DIR", ".cache/models/Qwen2.5-3B-Instruct")
    payload = make_tree_payload()

    # Arm A: Prefix-Lineage Packing ON (1) + asymmetric first-accept pruning benchmark
    proc_on, base_on, health_on = start_server(root, 18931, model_dir, prefix_pack=1)
    try:
        assert health_on.get("tree_orchestration") is True, f"bad health: {health_on}"
        assert health_on.get("tree_early_cancel") is True, f"bad health: {health_on}"
        st_on, res_on = http_json(f"{base_on}/v1/tree/generate", "POST", payload)
        assert st_on == 200, f"tree generate failed: {st_on}"

        # Asymmetric 8-branch tree (12-tok winner + 7 x 64-tok siblings): full vs early-cancel
        st_full, res_full = http_json(
            f"{base_on}/v1/tree/generate", "POST", make_asymmetric_pruning_payload(False)
        )
        assert st_full == 200, f"asymmetric full failed: {st_full}"
        http_json(f"{base_on}/v1/sessions", "DELETE")
        time.sleep(0.05)
        st_prune, res_prune = http_json(
            f"{base_on}/v1/tree/generate", "POST", make_asymmetric_pruning_payload(True)
        )
        assert st_prune == 200, f"asymmetric prune failed: {st_prune}"
        _, m_on = http_json(f"{base_on}/metrics")
    finally:
        stop_server(proc_on)

    # Arm B: Prefix-Lineage Packing OFF (0) for 0-ULP parity verification
    proc_off, base_off, _ = start_server(root, 18932, model_dir, prefix_pack=0)
    try:
        st_off, res_off = http_json(f"{base_off}/v1/tree/generate", "POST", payload)
        assert st_off == 200, f"tree generate off failed: {st_off}"
        _, m_off = http_json(f"{base_off}/metrics")
    finally:
        stop_server(proc_off)

    tm_on = res_on["tree_metrics"]
    tm_off = res_off["tree_metrics"]
    texts_on = {b["id"]: b["text"] for b in res_on["branches"]}
    texts_off = {b["id"]: b["text"] for b in res_off["branches"]}
    parity = texts_on == texts_off

    assert tm_on["branches_total"] == 8, tm_on
    assert tm_on["branches_accepted"] == 8, tm_on
    assert tm_on["radix_ttl_hits"] == 8, f"expected 8/8 COW prefix hits: {tm_on}"
    assert tm_on["cow_cached_tokens_total"] > 1000, tm_on
    assert tm_on["prefix_packed_waves"] > 0, f"expected packed waves > 0: {tm_on}"
    assert tm_on["prefix_coalesced_rows"] > 0, f"expected coalesced rows > 0: {tm_on}"
    assert res_on.get("winner") is not None, res_on
    assert parity, f"0-ULP parity mismatch:\nON={texts_on}\nOFF={texts_off}"
    assert tm_on["live_cow_slabs"] == 0, f"slab leak ON: {tm_on}"

    # Verify early-cancel pruning speedup, token savings, winner 0-ULP parity, and zero slab leaks
    tm_full = res_full["tree_metrics"]
    tm_prune = res_prune["tree_metrics"]
    full_b0 = {b["id"]: b["text"] for b in res_full["branches"]}["b0"]
    prune_winner = res_prune.get("winner")
    assert tm_full["branches_cancelled_early"] == 0, tm_full
    assert tm_full["live_cow_slabs"] == 0, f"slab leak full: {tm_full}"
    assert tm_prune["early_cancel_triggered"] is True, tm_prune
    assert tm_prune["branches_cancelled_early"] >= 5, tm_prune
    assert tm_prune["tokens_saved_by_pruning"] >= 250, tm_prune
    assert tm_prune["wall_ms"] < tm_full["wall_ms"], (
        f"expected speedup: prune={tm_prune['wall_ms']:.2f}ms vs full={tm_full['wall_ms']:.2f}ms"
    )
    assert prune_winner is not None and prune_winner["id"] == "b0", prune_winner
    assert prune_winner["text"] == full_b0, (
        f"winner 0-ULP mismatch:\nPRUNE={prune_winner['text']}\nFULL={full_b0}"
    )
    assert tm_prune["live_cow_slabs"] == 0, f"slab leak prune: {tm_prune}"
    assert m_on["live_cow_slabs"] == 0, f"metrics slab leak ON: {m_on}"
    assert m_off["live_cow_slabs"] == 0, f"metrics slab leak OFF: {m_off}"

    speedup = tm_full["wall_ms"] / tm_prune["wall_ms"]
    print(
        f"LIVE_TREE_SERVER_OK | branches=8 | ttl_hits={tm_on['radix_ttl_hits']}/8 "
        f"| cow_cached_toks={tm_on['cow_cached_tokens_total']} "
        f"| pack_on_ms={tm_on['wall_ms']:.2f} | pack_off_ms={tm_off['wall_ms']:.2f} "
        f"| packed_waves={tm_on['prefix_packed_waves']} "
        f"| coalesced_rows={tm_on['prefix_coalesced_rows']} "
        f"| cuts_kept={tm_on['joint_cuts_kept']} "
        f"| winner={res_on['winner']['id']} "
        f"| 0ulp_parity={parity} | live_cow_slabs={m_on['live_cow_slabs']}"
    )
    print(
        f"LIVE_TREE_PRUNING_OK | full_ms={tm_full['wall_ms']:.2f} "
        f"| prune_ms={tm_prune['wall_ms']:.2f} | speedup={speedup:.2f}x "
        f"| cancelled_early={tm_prune['branches_cancelled_early']}/8 "
        f"| gen_toks={tm_prune['generated_tokens_total']}/{tm_full['generated_tokens_total']} "
        f"| tokens_saved={tm_prune['tokens_saved_by_pruning']} "
        f"| winner_0ulp_parity=True | live_cow_slabs={tm_prune['live_cow_slabs']}"
    )


if __name__ == "__main__":
    main()
