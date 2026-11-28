#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""Live Adversarial & Head-to-Head Acceptance Suite for ADR-0007 C4 Graph-Native KV Cache.

Runs against live `kontinuum-serve` on real `Qwen2.5-0.5B-Instruct` FP16 (and optional
`Qwen2.5-3B-Instruct` Q4_0) Metal GPU weights, verifying every ADR-0007 property end-to-end:

  1. Diamond Merge Prefix Stability + Key-Order Invariance (Lean Theorem 19):
     Two consecutive calls with REVERSED diamond parent lists and SHUFFLED JSON payload
     keys produce the exact same C4 emission order, 100% KV prefix cache hit
     (`radix_ttl_hit == True`, `prefill_tokens_saved > 0`), and bit-exact 0-ULP output!
  2. Monotonic `overrideBy` Tail Append -> Lossless Epoch Rebase (Lean Theorems 20-21):
     - Turn 2 appends an `overrideBy` delta -> `transition_action == "prefix-append"`,
       100% prior prefix KV hit (`prefill_tokens_saved >= turn1_tokens`).
     - Turn 3 exceeds `max_dead_ratio` -> triggers lossless `epoch-rebase`, keeping
       Stratum-0 Attention-Sink + Policy Spine KV slabs cached (`prefix_hit_tokens > 0`),
       shrinking active `prompt_tokens`, and reclaiming dead slabs (zero LLM compaction!).
  3. Mid-Graph Fact Mutation -> Tier-1 Selective Dependency Rollback (Lean Theorem 22):
     Mutating `fact-a` computes transitive `invalidated_nodes` (`fact-a`, `plan-b`, `turn`)
     while excluding independent leaf `indep-doc`, rewinds strictly before `fact-a`
     preserving Stratum-0 + Policy Spine KV (`prefix_hit_tokens > 0`, `stale_poison_free == True`),
     and verifies `indep-doc` is admitted to `pic_eligible_nodes` while coupled nodes are rejected.
  4. Head-to-Head 5-Turn Agent-Core Workflow Comparison (Live Qwen2.5):
     - Baseline A: Flat unordered JSON prompt recomposition (standard stateless Agent harness)
     - Kontinuum C4 Graph-KV (`POST /v1/graph/execute`, `compact-canonical` + COW partial-prefix)
     Measures total wire tokens, total prefill tokens computed, KV prefix hit ratio,
     and total 5-turn wall latency, then drains sessions and verifies `live_cow_slabs == 0`.
"""

import json
import os
import signal
import subprocess
import sys
import time
import urllib.error
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SERVE_BIN = os.environ.get("KONTINUUM_SERVE_BIN", os.path.join(ROOT, ".gerbil", "bin", "kontinuum-serve"))
MODEL_DIR = os.environ.get("KONTINUUM_MODEL_DIR", os.path.join(ROOT, ".cache", "models", "Qwen2.5-0.5B-Instruct"))
DTYPE = os.environ.get("KONTINUUM_DTYPE", "f16")
PORT = int(os.environ.get("KONTINUUM_GKV_PORT", "18897"))
BASE = f"http://127.0.0.1:{PORT}"


def http_json(method, path, payload=None, timeout=120):
    data = json.dumps(payload).encode("utf-8") if payload is not None else None
    headers = {"Content-Type": "application/json"} if data is not None else {}
    req = urllib.request.Request(BASE + path, data=data, headers=headers, method=method)
    t0 = time.perf_counter()
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        body = json.loads(resp.read().decode("utf-8"))
        return body, (time.perf_counter() - t0) * 1000.0


def wait_ready(proc, timeout_s=60):
    deadline = time.time() + timeout_s
    while time.time() < deadline:
        if proc.poll() is not None:
            out = proc.stdout.read() if proc.stdout else ""
            raise RuntimeError(f"kontinuum-serve exited early ({proc.returncode}): {out}")
        try:
            h, _ = http_json("GET", "/health", timeout=2)
            if h.get("status") == "ok":
                return h
        except Exception:
            time.sleep(0.2)
    raise RuntimeError("Timed out waiting for /health")


def make_spine_nodes():
    pad = (
        "Invariant rule: verify quotes against live policy, maintain exact tool provenance, "
        "avoid stale prices, and emit deterministic structured actions. "
    ) * 14
    return [
        {
            "id": "sink",
            "version": 1,
            "stratum": 0,
            "suffix": True,
            "parents": [],
            "deps": [],
            "payload": {"role": "system", "protocol": "agent-core-c4-v1", "rules": pad},
        },
        {
            "id": "policy",
            "version": 1,
            "stratum": 1,
            "suffix": True,
            "parents": ["sink"],
            "deps": ["sink"],
            "payload": {"max_budget": 250, "currency": "USD", "strict_0ulp": True, "audit": pad},
        },
    ]


def main():
    env = os.environ.copy()
    env.update(
        {
            "KONTINUUM_PORT": str(PORT),
            "KONTINUUM_MODEL_DIR": MODEL_DIR,
            "KONTINUUM_BACKEND": os.environ.get("KONTINUUM_BACKEND", "auto"),
            "KONTINUUM_FORMAT": "auto",
            "KONTINUUM_DTYPE": DTYPE,
            "KONTINUUM_MAX_BATCH": "8",
            "KONTINUUM_PREFILL_CHUNK": "256",
            "KONTINUUM_MAX_SEQ_LEN": "4096",
            "KONTINUUM_ARENA_BLOCKS": "512",
        }
    )
    print(f"[C4-GKV] Launching {SERVE_BIN} ({MODEL_DIR}, dtype={DTYPE}) on port {PORT}...")
    proc = subprocess.Popen(
        [SERVE_BIN, "-:p8,max-heap=2G,debug=q"],
        env=env,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
    )
    try:
        health = wait_ready(proc)
        assert health.get("c4_graph_kv") is True, f"Expected c4_graph_kv=True in {health}"
        print(f"[C4-GKV] Ready: backend={health['backend']} device={health['device']} dtype={health['dtype']}")

        # =====================================================================
        # TEST 1: Diamond Merge Prefix Stability + Key-Order Invariance
        # =====================================================================
        print("\n=== TEST 1: Diamond Merge Prefix Stability & Key-Order Invariance (Lean Thm 19) ===")
        spine = make_spine_nodes()
        nodes_t1 = spine + [
            {
                "id": "codebase",
                "version": 1,
                "stratum": 3,
                "suffix": False,
                "parents": ["policy"],
                "deps": [],
                "payload": {"repo": "kontinuum", "lang": "gerbil-scheme", "modules": 22},
            },
            {
                "id": "tools",
                "version": 1,
                "stratum": 3,
                "suffix": False,
                "parents": ["policy"],
                "deps": [],
                "payload": {"allowed": ["search", "reserve"], "mode": "transactional"},
            },
            {
                "id": "turn-view",
                "version": 1,
                "stratum": 4,
                "suffix": False,
                "parents": ["codebase", "tools"],
                "deps": [],
                "payload": {"goal": "Summarize next booking step"},
            },
        ]
        res1, ms1 = http_json(
            "POST",
            "/v1/graph/execute",
            {
                "session_id": "dag-test-1",
                "wire_format": "compact-canonical",
                "nodes": nodes_t1,
                "root_id": "turn-view",
                "task_suffix": "\nAnswer concisely:",
                "max_tokens": 12,
            },
        )
        g1 = res1["kontinuum"]["c4_graph_kv"]
        txt1 = res1["choices"][0]["text"]
        assert g1["c4_order"][:2] == ["sink", "policy"], f"Spine prefix broken: {g1}"
        assert g1["spine_len"] == 2

        # Send REVERSED diamond parents ["tools", "codebase"] and SHUFFLED payload keys!
        nodes_t1_perm = spine + [
            {
                "id": "tools",
                "version": 1,
                "stratum": 3,
                "suffix": False,
                "parents": ["policy"],
                "deps": [],
                "payload": {"mode": "transactional", "allowed": ["search", "reserve"]},
            },
            {
                "id": "codebase",
                "version": 1,
                "stratum": 3,
                "suffix": False,
                "parents": ["policy"],
                "deps": [],
                "payload": {"modules": 22, "lang": "gerbil-scheme", "repo": "kontinuum"},
            },
            {
                "id": "turn-view",
                "version": 1,
                "stratum": 4,
                "suffix": False,
                "parents": ["tools", "codebase"],
                "deps": [],
                "payload": {"goal": "Summarize next booking step"},
            },
        ]
        res1b, ms1b = http_json(
            "POST",
            "/v1/graph/execute",
            {
                "session_id": "dag-test-1",
                "wire_format": "compact-canonical",
                "nodes": nodes_t1_perm,
                "root_id": "turn-view",
                "task_suffix": "\nAnswer concisely:",
                "max_tokens": 12,
            },
        )
        g1b = res1b["kontinuum"]["c4_graph_kv"]
        txt1b = res1b["choices"][0]["text"]
        assert g1b["c4_order"] == g1["c4_order"], f"C4 order drifted: {g1b['c4_order']} vs {g1['c4_order']}"
        assert res1b["kontinuum"]["radix_ttl_hit"] is True
        assert g1b["prefill_tokens_saved"] >= g1["prompt_tokens"] - 1
        assert txt1b == txt1, f"0-ULP output drifted under permutation: {txt1b!r} vs {txt1!r}"
        print(
            f"  [PASS] Cold={ms1:.1f}ms ({g1['prompt_tokens']} tok) -> Permuted Diamond Hit={ms1b:.1f}ms "
            f"(saved={g1b['prefill_tokens_saved']}/{g1b['prompt_tokens']} tok, exact 0-ULP match=True)"
        )

        # =====================================================================
        # TEST 2: Monotonic overrideBy Append -> Lossless Epoch Rebase
        # =====================================================================
        print("\n=== TEST 2: Monotonic overrideBy Append -> Lossless Epoch Rebase (Lean Thms 20-21) ===")
        # Turn A: Seed spine + fact-q1 (with high max_dead_ratio=0.50 so Turn B appends without rebasing yet)
        r_a, ms_a = http_json(
            "POST",
            "/v1/graph/execute",
            {
                "session_id": "dag-rebase",
                "wire_format": "compact-canonical",
                "max_dead_ratio": 0.50,
                "nodes": spine
                + [
                    {
                        "id": "fact-q1",
                        "version": 1,
                        "stratum": 3,
                        "suffix": False,
                        "parents": ["policy"],
                        "deps": ["policy"],
                        "payload": {"quote_id": "Q-1001", "price": 180, "vendor": "SkyAir", "note": "initial draft " * 12},
                    }
                ],
                "root_id": "fact-q1",
                "max_tokens": 8,
            },
        )
        ga = r_a["kontinuum"]["c4_graph_kv"]

        # Turn B: Append tail overrideBy -> 100% prefix reuse!
        r_b, ms_b = http_json(
            "POST",
            "/v1/graph/execute",
            {
                "session_id": "dag-rebase",
                "wire_format": "compact-canonical",
                "max_dead_ratio": 0.50,
                "nodes": [
                    {
                        "id": "fact-q2",
                        "version": 2,
                        "stratum": 4,
                        "suffix": False,
                        "parents": ["fact-q1"],
                        "deps": ["fact-q1"],
                        "supersedes": "fact-q1",
                        "payload": {"quote_id": "Q-7842", "price": 195, "vendor": "SkyAir", "note": "verified backup"},
                    }
                ],
                "root_id": "fact-q2",
                "max_tokens": 8,
            },
        )
        gb = r_b["kontinuum"]["c4_graph_kv"]
        assert gb["transition_action"] == "prefix-append", f"Expected prefix-append, got {gb}"
        assert gb["prefill_tokens_saved"] >= ga["prompt_tokens"] - 1
        assert gb["epoch_rebased"] is False

        # Turn C: Tighten Context Rot threshold (max_dead_ratio=0.20) -> triggers lossless Epoch Rebase!
        r_c, ms_c = http_json(
            "POST",
            "/v1/graph/execute",
            {
                "session_id": "dag-rebase",
                "wire_format": "compact-canonical",
                "max_dead_ratio": 0.20,
                "nodes": [],
                "root_id": "fact-q2",
                "max_tokens": 8,
            },
        )
        gc = r_c["kontinuum"]["c4_graph_kv"]
        assert gc["transition_action"] == "epoch-rebase", f"Expected epoch-rebase, got {gc}"
        assert gc["epoch_rebased"] is True
        assert gc["c4_order"] == ["sink", "policy", "fact-q2"], f"Dead fact-q1 should be dropped: {gc['c4_order']}"
        assert gc["prompt_tokens"] < gb["prompt_tokens"], "Epoch Rebase must shrink active KV length!"
        assert gc["prefill_tokens_saved"] > 200, f"Spine KV must stay cached across Epoch Rebase: {gc}"
        print(
            f"  [PASS] Turn A cold={ga['prompt_tokens']} tok ({ms_a:.1f}ms) -> "
            f"Turn B prefix-append saved={gb['prefill_tokens_saved']}/{gb['prompt_tokens']} tok ({ms_b:.1f}ms) -> "
            f"Turn C epoch-rebase shrunk {gb['prompt_tokens']}->{gc['prompt_tokens']} tok "
            f"(spine cached={gc['prefill_tokens_saved']} tok, {ms_c:.1f}ms)"
        )

        # =====================================================================
        # TEST 3: Selective Dependency Rollback & Tier-2 PIC Gate (Lean Thm 22)
        # =====================================================================
        print("\n=== TEST 3: Tier-1 Selective Dependency Rollback & Tier-2 PIC Gate (Lean Thm 22) ===")
        r_d1, _ = http_json(
            "POST",
            "/v1/graph/execute",
            {
                "session_id": "dag-dep",
                "wire_format": "compact-canonical",
                "nodes": spine
                + [
                    {
                        "id": "fact-a",
                        "version": 1,
                        "stratum": 3,
                        "suffix": False,
                        "parents": ["policy"],
                        "deps": ["policy"],
                        "payload": {"quote": "Q-1001", "status": "valid"},
                    },
                    {
                        "id": "plan-b",
                        "version": 1,
                        "stratum": 3,
                        "suffix": False,
                        "parents": ["fact-a"],
                        "deps": ["fact-a"],
                        "payload": {"action": "reserve Q-1001"},
                    },
                    {
                        "id": "indep-doc",
                        "version": 1,
                        "stratum": 3,
                        "suffix": False,
                        "parents": ["policy"],
                        "deps": [],
                        "payload": {"guide": "Haneda terminal transit notes"},
                    },
                    {
                        "id": "turn-dep",
                        "version": 1,
                        "stratum": 4,
                        "suffix": False,
                        "parents": ["plan-b", "indep-doc"],
                        "deps": ["plan-b"],
                        "payload": {"step": "confirm"},
                    },
                ],
                "root_id": "turn-dep",
                "max_tokens": 8,
            },
        )
        gd1 = r_d1["kontinuum"]["c4_graph_kv"]
        assert "indep-doc" in gd1["pic_eligible_nodes"], f"Expected indep-doc PIC-eligible: {gd1}"
        assert "fact-a" not in gd1["pic_eligible_nodes"] and "plan-b" not in gd1["pic_eligible_nodes"]

        # Mutate `fact-a` -> selective rollback preserving Spine (`sink`, `policy`)!
        r_d2, ms_d2 = http_json(
            "POST",
            "/v1/graph/execute",
            {
                "session_id": "dag-dep",
                "wire_format": "compact-canonical",
                "mutated_ids": ["fact-a"],
                "nodes": [
                    {
                        "id": "fact-a",
                        "version": 2,
                        "stratum": 3,
                        "suffix": False,
                        "parents": ["policy"],
                        "deps": ["policy"],
                        "payload": {"quote": "Q-7842", "status": "rebound"},
                    },
                    {
                        "id": "plan-b",
                        "version": 2,
                        "stratum": 3,
                        "suffix": False,
                        "parents": ["fact-a"],
                        "deps": ["fact-a"],
                        "payload": {"action": "reserve Q-7842"},
                    },
                ],
                "root_id": "turn-dep",
                "max_tokens": 8,
            },
        )
        gd2 = r_d2["kontinuum"]["c4_graph_kv"]
        assert gd2["transition_action"] == "selective-rollback", f"Expected selective-rollback: {gd2}"
        assert gd2["stale_poison_free"] is True
        assert set(["fact-a", "plan-b", "turn-dep"]).issubset(set(gd2["invalidated_nodes"]))
        assert "indep-doc" not in gd2["invalidated_nodes"]
        assert gd2["prefill_tokens_saved"] > 200, f"Spine KV must survive selective rollback: {gd2}"
        print(
            f"  [PASS] Selective Rollback on mutated fact-a: invalidated={gd2['invalidated_nodes']}, "
            f"pic_eligible={gd2['pic_eligible_nodes']}, spine_cached={gd2['prefill_tokens_saved']} tok ({ms_d2:.1f}ms)"
        )

        # =====================================================================
        # TEST 4: 5-Turn Agent Workflow — Kontinuum C4 Graph-KV vs Flat JSON Baseline
        # =====================================================================
        print("\n=== TEST 4: 5-Turn Agent-Core Workflow — C4 Graph-KV vs. Flat Unordered JSON Baseline ===")
        http_json("DELETE", "/v1/sessions")
        time.sleep(0.1)

        # Baseline: 5 turns sending recomposed flat JSON prompt (key order varies across turns)
        base_prompt_toks, base_prefill_toks, base_ms = 0, 0, 0.0
        for turn in range(1, 6):
            flat_obj = {
                f"turn_meta_{turn}": {"step": turn, "ts": 1700000000 + turn},
                "system_rules": spine[0]["payload"],
                "policy": spine[1]["payload"],
                "facts": [{"quote": f"Q-{1000+turn}", "price": 180 + turn * 5}],
            }
            if turn % 2 == 0:
                flat_obj = dict(reversed(list(flat_obj.items())))
            prompt = json.dumps(flat_obj) + f"\nTurn {turn} action:"
            r_bl, dt = http_json(
                "POST",
                "/v1/completions",
                {
                    "model": health["model"],
                    "session_id": "baseline-flat-json",
                    "tool_ttl_ms": 600000,
                    "prompt": prompt,
                    "max_tokens": 8,
                },
            )
            pt = r_bl["usage"]["prompt_tokens"]
            cached = r_bl["kontinuum"]["radix_ttl_cached_tokens"]
            base_prompt_toks += pt
            base_prefill_toks += max(1, pt - cached)
            base_ms += dt

        # Kontinuum C4 Graph-KV: 5 turns over same Agent-Core DAG with compact-canonical + C4 Spine
        c4_prompt_toks, c4_prefill_toks, c4_ms = 0, 0, 0.0
        prev_fact = "policy"
        for turn in range(1, 6):
            nid = f"turn-fact-{turn}"
            turn_nodes = (spine if turn == 1 else []) + [
                {
                    "id": nid,
                    "version": turn,
                    "stratum": 3 if turn == 1 else 4,
                    "suffix": False,
                    "parents": [prev_fact],
                    "deps": [prev_fact],
                    "supersedes": prev_fact if turn >= 3 else "",
                    "payload": {"step": turn, "quote": f"Q-{1000+turn}", "price": 180 + turn * 5},
                }
            ]
            r_c4, dt = http_json(
                "POST",
                "/v1/graph/execute",
                {
                    "session_id": "c4-workflow",
                    "wire_format": "compact-canonical",
                    "max_dead_ratio": 0.40,
                    "nodes": turn_nodes,
                    "root_id": nid,
                    "task_suffix": f"\nTurn {turn} action:",
                    "max_tokens": 8,
                },
            )
            gc4 = r_c4["kontinuum"]["c4_graph_kv"]
            c4_prompt_toks += gc4["prompt_tokens"]
            c4_prefill_toks += gc4["prefill_tokens_computed"]
            c4_ms += dt
            prev_fact = nid

        tok_red_pct = (1.0 - c4_prompt_toks / max(1, base_prompt_toks)) * 100.0
        pf_red_pct = (1.0 - c4_prefill_toks / max(1, base_prefill_toks)) * 100.0
        speedup = base_ms / max(0.1, c4_ms)
        print(
            f"  Flat JSON Baseline (5 turns): prompt_toks={base_prompt_toks}, prefill_computed={base_prefill_toks}, wall={base_ms:.1f}ms\n"
            f"  C4 Graph-KV Engine (5 turns): prompt_toks={c4_prompt_toks} (-{tok_red_pct:.1f}%), "
            f"prefill_computed={c4_prefill_toks} (-{pf_red_pct:.1f}%), wall={c4_ms:.1f}ms ({speedup:.2f}x faster!)"
        )
        assert c4_prompt_toks < base_prompt_toks, "Expected compact-canonical C4 wire format to save prompt tokens!"
        assert c4_prefill_toks < base_prefill_toks * 0.5, "Expected >50% prefill compute reduction!"

        # Drain all sessions and assert ZERO COW slab leak!
        http_json("DELETE", "/v1/sessions")
        time.sleep(0.25)
        met, _ = http_json("GET", "/metrics")
        assert met["live_cow_slabs"] == 0, f"COW slab leak detected: {met}"
        assert met["inflight_engine_slots"] == 0, f"In-flight slot leak: {met}"
        print(f"  [PASS] Post-drain zero COW slab leak verified (`live_cow_slabs=0`, stats={met['c4_graph_kv']})")
        print("\n=== ALL ADR-0007 C4 GRAPH-NATIVE KV CACHE LIVE TESTS PASSED ===")
    finally:
        proc.send_signal(signal.SIGTERM)
        try:
            proc.wait(timeout=5)
        except Exception:
            proc.kill()


if __name__ == "__main__":
    main()
