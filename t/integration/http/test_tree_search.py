#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""Live M2 Pro Metal test for multi-level recursive COW tree search (`POST /v1/tree/search`).

Verifies on real Qwen2.5-3B-Instruct Q4_0 weights:
  1. Depth-2 beam search (4 -> beam 2 -> 2x4 = 8 concurrent multi-family leaves)
     with hierarchical parent-child COW inheritance (`pin_radix_hits == 2/2` at depth 1,
     `branch_radix_hits == 4/4` at depth 0 and `8/8` at depth 1).
  2. Mid-tree beam pruning (`subtrees_pruned_before_expansion == 8`, 50% subtrees avoided).
  3. 0-ULP bit-exact parity across ALL depth-0 & depth-1 trajectories between
     `KONTINUUM_PREFIX_PACK=1` and `KONTINUUM_PREFIX_PACK=0`.
  4. Combined Depth-2 Beam Pruning + Level-2 lock-free First-Accept Early-Cancel
     (`stop_on_first_accept=True` vs `False`) speedup and token savings.
  5. Bottom-up nested COW Radix-TTL session reclamation (`live_cow_slabs == 0`).
"""

import json
import os
import subprocess
import sys
import time
import urllib.request
from pathlib import Path


def http_json(url: str, method: str = "GET", payload=None, timeout: float = 180.0):
    data = None if payload is None else json.dumps(payload).encode("utf-8")
    headers = {"Content-Type": "application/json"} if data is not None else {}
    req = urllib.request.Request(url, data=data, headers=headers, method=method)
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return resp.status, json.loads(resp.read().decode("utf-8"))


def start_server(root: Path, port: int, model_dir: str, prefix_pack: int):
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
            "KONTINUUM_PREFIX_PACK": str(prefix_pack),
            "KONTINUUM_JOINT_CUT": "budget",
            "KONTINUUM_PLAN_SOURCE": str(root / "server" / "http-gateway" / "plan-semantics.ss"),
        }
    )
    proc = subprocess.Popen(
        [str(bin_path), "-:p8,max-heap=2G"],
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


def make_shared_prefix() -> str:
    return (
        "<|im_start|>system\n"
        + (
            "You are the Kontinuum multi-level continuation-tree inference engine. "
            "Every depth level shares immutable ancestor COW Radix-TTL KV slabs across layers "
            "while packing heterogeneous sibling lineages into 0-ULP FlashGQA tiles. "
        )
        * 10
        + "<|im_end|>\n<|im_start|>user\n"
        + "Explore two-stage reasoning plans and refine the top candidates concisely.\n"
        + "<|im_end|>\n<|im_start|>assistant\n"
    )


def make_depth2_payload() -> dict:
    return {
        "prefix": make_shared_prefix(),
        "tool_ttl_ms": 30000,
        "rounds": [
            {
                "beam_width": 2,
                "max_tokens": 12,
                "branches": [
                    {"id": "p0", "suffix": "Plan A: ", "max_tokens": 12},
                    {"id": "p1", "suffix": "Plan B: ", "max_tokens": 12},
                    {"id": "p2", "suffix": "Plan C: ", "max_tokens": 12},
                    {"id": "p3", "suffix": "Plan D: ", "max_tokens": 12},
                ],
            },
            {
                "beam_width": 1,
                "max_tokens": 12,
                "branches": [
                    {"id": "r0", "suffix": "\nRefinement 0: ", "max_tokens": 12},
                    {"id": "r1", "suffix": "\nRefinement 1: ", "max_tokens": 12},
                    {"id": "r2", "suffix": "\nRefinement 2: ", "max_tokens": 12},
                    {"id": "r3", "suffix": "\nRefinement 3: ", "max_tokens": 12},
                ],
            },
        ],
    }


def make_depth2_early_cancel_payload(stop_on_first_accept: bool) -> dict:
    return {
        "prefix": make_shared_prefix(),
        "tool_ttl_ms": 30000,
        "rounds": [
            {
                "beam_width": 2,
                "max_tokens": 10,
                "branches": [
                    {"id": "p0", "suffix": "Stage1 A: ", "max_tokens": 10},
                    {"id": "p1", "suffix": "Stage1 B: ", "max_tokens": 10},
                    {"id": "p2", "suffix": "Stage1 C: ", "max_tokens": 10},
                    {"id": "p3", "suffix": "Stage1 D: ", "max_tokens": 10},
                ],
            },
            {
                "beam_width": 1,
                "max_tokens": 48,
                "stop_on_first_accept": stop_on_first_accept,
                "branches": [
                    {"id": "r0", "suffix": "\nFast verify: ", "max_tokens": 10},
                    {"id": "r1", "suffix": "\nDeep proof 1: ", "max_tokens": 48},
                    {"id": "r2", "suffix": "\nDeep proof 2: ", "max_tokens": 48},
                    {"id": "r3", "suffix": "\nDeep proof 3: ", "max_tokens": 48},
                ],
            },
        ],
    }


def main():
    root = Path(__file__).resolve().parents[3]
    model_dir = os.environ.get("KONTINUUM_MODEL_DIR", ".cache/models/Qwen2.5-3B-Instruct")
    payload = make_depth2_payload()

    # Arm A: Prefix-Lineage Packing ON (1) + Depth-2 early-cancel ablation
    proc_on, base_on, health_on = start_server(root, 18941, model_dir, prefix_pack=1)
    try:
        assert health_on.get("tree_multi_level_search") is True, f"bad health: {health_on}"
        st_on, res_on = http_json(f"{base_on}/v1/tree/search", "POST", payload)
        assert st_on == 200, f"tree search ON failed: {st_on}"

        st_full, res_full = http_json(
            f"{base_on}/v1/tree/search", "POST", make_depth2_early_cancel_payload(False)
        )
        assert st_full == 200, f"depth2 full failed: {st_full}"
        http_json(f"{base_on}/v1/sessions", "DELETE")
        time.sleep(0.05)
        st_prune, res_prune = http_json(
            f"{base_on}/v1/tree/search", "POST", make_depth2_early_cancel_payload(True)
        )
        assert st_prune == 200, f"depth2 prune failed: {st_prune}"
        _, m_on = http_json(f"{base_on}/metrics")
    finally:
        stop_server(proc_on)

    # Arm B: Prefix-Lineage Packing OFF (0) for 0-ULP multi-level parity verification
    proc_off, base_off, _ = start_server(root, 18942, model_dir, prefix_pack=0)
    try:
        st_off, res_off = http_json(f"{base_off}/v1/tree/search", "POST", payload)
        assert st_off == 200, f"tree search OFF failed: {st_off}"
        _, m_off = http_json(f"{base_off}/metrics")
    finally:
        stop_server(proc_off)

    sm_on = res_on["search_metrics"]
    sm_off = res_off["search_metrics"]
    r0_on, r1_on = res_on["rounds"][0], res_on["rounds"][1]

    # Verify hierarchical COW inheritance & beam pruning
    assert sm_on["depth"] == 2, sm_on
    assert r0_on["candidates_expanded"] == 4 and r0_on["beam_kept"] == 2, r0_on
    assert r0_on["branch_radix_hits"] == 4, f"expected 4/4 depth-0 COW hits: {r0_on}"
    assert r1_on["frontier_in"] == 2 and r1_on["candidates_expanded"] == 8, r1_on
    assert r1_on["pin_radix_hits"] == 2, f"expected 2/2 depth-1 parent-COW pin hits: {r1_on}"
    assert r1_on["branch_radix_hits"] == 8, f"expected 8/8 depth-1 COW hits: {r1_on}"
    assert sm_on["subtrees_pruned_before_expansion"] == 8, sm_on
    assert sm_on["prefix_packed_waves"] > 0 and sm_on["prefix_coalesced_rows"] > 0, sm_on
    assert res_on.get("winner") is not None and len(res_on["winner"]["lineage"]) == 2, res_on

    # Verify 0-ULP bit-exact parity across ALL 12 branches (4 depth-0 + 8 depth-1)
    all_on = {
        (d, b["id"]): b["text"]
        for d, rd in enumerate(res_on["rounds"])
        for b in rd["branches"]
    }
    all_off = {
        (d, b["id"]): b["text"]
        for d, rd in enumerate(res_off["rounds"])
        for b in rd["branches"]
    }
    parity = all_on == all_off
    assert parity, f"0-ULP multi-level parity mismatch:\nON={all_on}\nOFF={all_off}"

    # Verify combined Depth-2 Beam + Level-2 Early-Cancel
    sm_full = res_full["search_metrics"]
    sm_prune = res_prune["search_metrics"]
    assert sm_full["live_cow_slabs"] == 0, sm_full
    assert sm_prune["total_branches_cancelled_early"] >= 5, sm_prune
    assert sm_prune["tokens_saved_by_pruning"] >= 150, sm_prune
    assert sm_prune["wall_ms"] < sm_full["wall_ms"], (
        f"expected speedup: prune={sm_prune['wall_ms']:.2f}ms vs full={sm_full['wall_ms']:.2f}ms"
    )
    assert res_prune["winner"] is not None, res_prune
    prune_win_id = res_prune["winner"]["id"]
    full_leaf_map = {b["id"]: b["text"] for b in res_full["rounds"][1]["branches"]}
    assert res_prune["winner"]["text"] == full_leaf_map[prune_win_id], (
        f"depth-2 winner 0-ULP mismatch for {prune_win_id}"
    )

    # Zero COW slab leak across all nested multi-level sessions
    assert sm_on["live_cow_slabs"] == 0, f"slab leak ON: {sm_on}"
    assert sm_prune["live_cow_slabs"] == 0, f"slab leak prune: {sm_prune}"
    assert m_on["live_cow_slabs"] == 0, f"metrics slab leak ON: {m_on}"
    assert m_off["live_cow_slabs"] == 0, f"metrics slab leak OFF: {m_off}"

    speedup = sm_full["wall_ms"] / sm_prune["wall_ms"]
    print(
        f"LIVE_DEPTH2_SEARCH_OK | depth=2 | d0_hits={r0_on['branch_radix_hits']}/4 "
        f"| d1_pin_hits={r1_on['pin_radix_hits']}/2 | d1_hits={r1_on['branch_radix_hits']}/8 "
        f"| cow_cached_toks={sm_on['total_cow_cached_tokens']} "
        f"| subtrees_avoided={sm_on['subtrees_pruned_before_expansion']} "
        f"| pack_on_ms={sm_on['wall_ms']:.2f} | pack_off_ms={sm_off['wall_ms']:.2f} "
        f"| packed_waves={sm_on['prefix_packed_waves']} "
        f"| coalesced_rows={sm_on['prefix_coalesced_rows']} "
        f"| winner={res_on['winner']['id']} "
        f"| 0ulp_parity={parity} | live_cow_slabs={m_on['live_cow_slabs']}"
    )
    print(
        f"LIVE_DEPTH2_PRUNE_OK | full_ms={sm_full['wall_ms']:.2f} "
        f"| prune_ms={sm_prune['wall_ms']:.2f} | speedup={speedup:.2f}x "
        f"| subtrees_avoided={sm_prune['subtrees_pruned_before_expansion']} "
        f"| cancelled_early={sm_prune['total_branches_cancelled_early']}/8 "
        f"| tokens_saved={sm_prune['tokens_saved_by_pruning']} "
        f"| winner={prune_win_id} | winner_0ulp_parity=True "
        f"| live_cow_slabs={sm_prune['live_cow_slabs']}"
    )


if __name__ == "__main__":
    main()
