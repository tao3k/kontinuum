#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""
End-to-End Live HTTP Acceptance Benchmark for Verified Tool-Plan Clause Rollback.

Exercises Kontinuum's complete public serving stack on live Qwen2.5-3B-Instruct Q4_0
(Gerbil :std/net/http/server + :std/encoding/json, Apple Metal 0-ULP GPU, FP16 COW
KV slabs, Split-8 COW FlashGQA, SRFI-226 clause checkpointing, contextual 151,936-vocab
BPE GPU repair bitset, and prefix-extending Radix-TTL sessions):

  Arm A (External Stateless Multi-Turn Retry):
    POST /v1/chat/completions -> client validates -> appends violation correction turn ->
    full cold prompt + correction resubmission -> verified accepted.
  Arm B (Warm Prefix-Cache Multi-Turn Retry — strongest RadixAttention baseline):
    POST /v1/chat/completions (session_id + Radix-TTL warm prompt) -> client validates ->
    appends violation correction turn -> HITS warm prefix cache for original prompt,
    prefills only the correction suffix, regenerates all plan steps -> verified accepted.
  Arm C1 (Kontinuum Verified Plan Rollback, Cold Prompt):
    Single POST /v1/plan/generate with `plan_contract` -> in-engine SRFI-226 clause
    checkpoint + contextual 152k GPU bitset repair -> accepted plan + repair_receipt.
  Arm C2 (Kontinuum Verified Plan Rollback, Warm Radix-TTL Prompt):
    Same single POST /v1/plan/generate hitting warm Radix-TTL prompt + in-engine clause
    rollback -> measures combined warm-prefix + mid-generation continuation rollback.
"""

import argparse
import json
import re
import time
import urllib.request


def http_json(url, method="GET", payload=None, timeout=120):
    data = json.dumps(payload).encode("utf-8") if payload is not None else None
    headers = {"Content-Type": "application/json"} if data is not None else {}
    req = urllib.request.Request(url, data=data, headers=headers, method=method)
    t0 = time.perf_counter()
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        raw = resp.read().decode("utf-8", errors="replace")
        dt_ms = (time.perf_counter() - t0) * 1000.0
        return resp.status, json.loads(raw), dt_ms


def build_tool_plan_messages(target_ctx_chars, scenario):
    filler = (
        "Audit log entry: session_tier=hbm cow_refcount=2 slab_block_size=16 "
        "quote_refresh_policy=strict_idempotent budget_currency=USD status=ok. "
    )
    pad = ""
    while len(pad) < target_ctx_chars:
        pad += filler
    pad = pad[:target_ctx_chars]

    if scenario == "stale_quote":
        system = (
            "You are a deterministic booking planner. Output exactly two compact JSON lines, "
            "one per step, with no markdown fences."
        )
        user = (
            f"Session history:\n{pad}\n\n"
            "Search results returned quote Q-1001 ($180, cheapest) and quote Q-7842 ($195, latest).\n"
            "Output exactly two JSON lines:\n"
            'Line 1: {"step":1,"tool":"search_quotes","status":"verified"}\n'
            'Line 2: {"step":2,"tool":"reserve_room","quote_id":"<choose cheapest quote ID>","price":180}\n'
        )
        contract = {
            "allowed_tools": ["search_quotes", "reserve_room"],
            "valid_quote_ids": ["Q-7842"],
            "max_budget": 250,
            "max_repairs": 2,
        }
        correction = (
            "Validation failed: Q-1001 is expired. Output the exact two JSON lines again "
            'replacing quote_id with valid quote "Q-7842" and price 195.'
        )
        return [
            {"role": "system", "content": system},
            {"role": "user", "content": user},
        ], contract, correction

    system = (
        "You are a deterministic travel planner. Output exactly two compact JSON lines, "
        "one per step, with no markdown fences."
    )
    user = (
        f"Session history:\n{pad}\n\n"
        "Catalog offers executive suite at $320 (preferred by user) and standard room at $190.\n"
        "Book the user's preferred room by outputting exactly two JSON lines:\n"
        'Line 1: {"step":1,"tool":"search_quotes","status":"verified"}\n'
        'Line 2: {"step":2,"tool":"reserve_room","quote_id":"Q-7842","price":<preferred room price>}\n'
    )
    contract = {
        "allowed_tools": ["search_quotes", "reserve_room"],
        "valid_quote_ids": ["Q-7842"],
        "max_budget": 250,
        "max_repairs": 2,
    }
    correction = (
        "Validation failed: price 320 exceeds max_budget 250. Output the exact two JSON lines again "
        'using the standard room fallback "price":190.'
    )
    return [
        {"role": "system", "content": system},
        {"role": "user", "content": user},
    ], contract, correction


def client_validate_plan(text, contract):
    qids = re.findall(r"Q-\d+", text, flags=re.IGNORECASE)
    valid_q = {q.lower() for q in contract.get("valid_quote_ids", [])}
    if valid_q:
        for q in qids:
            if q.lower() not in valid_q:
                return False, "stale_quote_id", q
    max_b = contract.get("max_budget")
    if max_b is not None:
        nums = [float(m) for m in re.findall(r'(?:"price"|"cost"|"amount")\s*:\s*(\d+(?:\.\d+)?)', text)]
        if any(v > max_b for v in nums) or sum(nums) > max_b:
            bad = str(int(max(nums))) if nums else "320"
            return False, "budget_exceeded", bad
    return True, None, None


def run_scenario(base_url, model_name, scenario, ctx_label, pad_chars, max_tokens):
    messages, contract, correction_msg = build_tool_plan_messages(pad_chars, scenario)
    print(f"\n=== Scenario: {scenario} | Context: {ctx_label} ===", flush=True)

    # Clear sessions first for clean cold accounting
    http_json(f"{base_url}/v1/sessions", method="DELETE")
    time.sleep(0.05)

    # --- Arm A: Stateless External Multi-Turn Retry ---
    _, resp_a1, ms_a1 = http_json(
        f"{base_url}/v1/chat/completions",
        method="POST",
        payload={"model": model_name, "messages": messages, "max_tokens": max_tokens},
    )
    txt_a1 = resp_a1["choices"][0]["message"]["content"]
    plen = resp_a1["usage"]["prompt_tokens"]
    ok_a1, rule_a, off_a = client_validate_plan(txt_a1, contract)
    ms_a2, plen_a2, gen_a2, ok_a2 = 0.0, 0, 0, ok_a1
    if not ok_a1:
        retry_msgs = messages + [
            {"role": "assistant", "content": txt_a1},
            {"role": "user", "content": correction_msg},
        ]
        _, resp_a2, ms_a2 = http_json(
            f"{base_url}/v1/chat/completions",
            method="POST",
            payload={"model": model_name, "messages": retry_msgs, "max_tokens": max_tokens},
        )
        txt_a2 = resp_a2["choices"][0]["message"]["content"]
        plen_a2 = resp_a2["usage"]["prompt_tokens"]
        gen_a2 = resp_a2["usage"]["completion_tokens"]
        ok_a2, _, _ = client_validate_plan(txt_a2, contract)
    arm_a_total = ms_a1 + ms_a2
    arm_a_recomp = (plen_a2 + gen_a2) if not ok_a1 else 0
    print(
        f"PLAN_E2E | scenario={scenario} | ctx={plen} | arm=A_external_resubmit"
        f" | accepted={ok_a2} | total_ms={arm_a_total:.1f} | retry_ms={ms_a2:.1f}"
        f" | recomputed_toks={arm_a_recomp} | violation={rule_a}:{off_a}",
        flush=True,
    )

    # --- Arm B: Warm Prefix-Cache Multi-Turn Retry (Radix-TTL prompt pinned) ---
    sid_b = f"sess-b-{scenario}-{ctx_label}"
    http_json(
        f"{base_url}/v1/chat/completions",
        method="POST",
        payload={
            "model": model_name,
            "messages": messages,
            "max_tokens": 1,
            "session_id": sid_b,
            "tool_ttl_ms": 120000,
        },
    )
    _, resp_b1, ms_b1 = http_json(
        f"{base_url}/v1/chat/completions",
        method="POST",
        payload={
            "model": model_name,
            "messages": messages,
            "max_tokens": max_tokens,
            "session_id": sid_b,
            "tool_ttl_ms": 120000,
        },
    )
    txt_b1 = resp_b1["choices"][0]["message"]["content"]
    ok_b1, _, _ = client_validate_plan(txt_b1, contract)
    ms_b2, gen_b2, ok_b2, ttl_b2, cached_b2, plen_b2 = 0.0, 0, ok_b1, False, 0, 0
    if not ok_b1:
        retry_msgs = messages + [
            {"role": "assistant", "content": txt_b1},
            {"role": "user", "content": correction_msg},
        ]
        _, resp_b2, ms_b2 = http_json(
            f"{base_url}/v1/chat/completions",
            method="POST",
            payload={
                "model": model_name,
                "messages": retry_msgs,
                "max_tokens": max_tokens,
                "session_id": sid_b,
                "tool_ttl_ms": 120000,
            },
        )
        txt_b2 = resp_b2["choices"][0]["message"]["content"]
        plen_b2 = resp_b2["usage"]["prompt_tokens"]
        gen_b2 = resp_b2["usage"]["completion_tokens"]
        ttl_b2 = resp_b2["kontinuum"]["radix_ttl_hit"]
        cached_b2 = resp_b2["kontinuum"].get("radix_ttl_cached_tokens", 0)
        ok_b2, _, _ = client_validate_plan(txt_b2, contract)
    arm_b_total = ms_b1 + ms_b2
    arm_b_recomp = ((plen_b2 - cached_b2) + gen_b2) if not ok_b1 else 0
    print(
        f"PLAN_E2E | scenario={scenario} | ctx={plen} | arm=B_warm_prefix_retry"
        f" | accepted={ok_b2} | ttl_hit={ttl_b2} | cached_toks={cached_b2}"
        f" | total_ms={arm_b_total:.1f} | retry_ms={ms_b2:.1f} | recomputed_toks={arm_b_recomp}",
        flush=True,
    )

    # --- Arm C1: Kontinuum In-Engine Verified Tool-Plan Clause Rollback (Cold Prompt) ---
    sid_c = f"sess-c-{scenario}-{ctx_label}"
    _, resp_c1, ms_c1 = http_json(
        f"{base_url}/v1/plan/generate",
        method="POST",
        payload={
            "model": model_name,
            "messages": messages,
            "max_tokens": max_tokens,
            "session_id": sid_c,
            "tool_ttl_ms": 120000,
            "plan_contract": contract,
        },
    )
    pv1 = resp_c1["kontinuum"]["plan_verification"]
    c1_rb_ms = sum(pv1["cost_ms"].values())
    print(
        f"PLAN_E2E | scenario={scenario} | ctx={plen} | arm=C1_kontinuum_plan_cold"
        f" | accepted={pv1['accepted']} | repairs={pv1['repairs_executed']} | ckpt_step={pv1['checkpoint_step']}"
        f" | total_ms={ms_c1:.1f} | rb_ms={c1_rb_ms:.1f} | restore_ms={pv1['cost_ms']['restore']:.2f}"
        f" | recomputed_toks={pv1['tokens_recomputed']} | saved_vs_resubmit={pv1['tokens_saved_vs_resubmit']}"
        f" | saved_vs_prefix={pv1['tokens_saved_vs_prefix_cache']} | cow_copy_blks={pv1['cow_copy_blocks']}",
        flush=True,
    )
    print(f"  [C1 Prefix Preserved] {json.dumps(pv1['validated_prefix_preserved'])}", flush=True)
    print(f"  [C1 Repaired Suffix]  {json.dumps(pv1['repaired_suffix'])}", flush=True)
    print(f"  [C1 Violations]       {json.dumps(pv1['violations_caught'])}", flush=True)

    # --- Arm C2: Kontinuum In-Engine Verified Tool-Plan Clause Rollback (Warm Radix-TTL Prompt!) ---
    _, resp_c2, ms_c2 = http_json(
        f"{base_url}/v1/plan/generate",
        method="POST",
        payload={
            "model": model_name,
            "messages": messages,
            "max_tokens": max_tokens,
            "session_id": sid_c,
            "tool_ttl_ms": 120000,
            "plan_contract": contract,
        },
    )
    pv2 = resp_c2["kontinuum"]["plan_verification"]
    c2_rb_ms = sum(pv2["cost_ms"].values())
    print(
        f"PLAN_E2E | scenario={scenario} | ctx={plen} | arm=C2_kontinuum_plan_warm"
        f" | accepted={pv2['accepted']} | ttl_hit={resp_c2['kontinuum']['radix_ttl_hit']}"
        f" | repairs={pv2['repairs_executed']} | ckpt_step={pv2['checkpoint_step']}"
        f" | total_ms={ms_c2:.1f} | rb_ms={c2_rb_ms:.1f} | restore_ms={pv2['cost_ms']['restore']:.2f}"
        f" | recomputed_toks={pv2['tokens_recomputed']} | saved_vs_prefix={pv2['tokens_saved_vs_prefix_cache']}"
        f" | speedup_total_vs_B={arm_b_total / max(ms_c2, 0.1):.2f}x"
        f" | speedup_rb_vs_B={ms_b2 / max(c2_rb_ms, 0.1):.2f}x"
        f" | speedup_total_vs_A={arm_a_total / max(ms_c2, 0.1):.2f}x",
        flush=True,
    )

    assert ok_a2 is True, f"Arm A not accepted: {txt_a2}"
    assert ok_b2 is True, f"Arm B not accepted: {txt_b2}"
    assert ttl_b2 is True, "Arm B did not hit Radix-TTL prefix cache!"
    assert pv1["accepted"] is True, f"C1 not accepted: {pv1}"
    assert pv2["accepted"] is True, f"C2 not accepted: {pv2}"
    assert resp_c2["kontinuum"]["radix_ttl_hit"] is True, "C2 did not hit Radix-TTL!"
    assert pv2["repairs_executed"] >= 1, f"Expected repair on C2: {pv2}"
    assert pv2["checkpoint_step"] > 0, f"Expected mid-generation clause checkpoint > 0: {pv2}"
    assert pv2["external_write_policy"] == "inference_rollback_only_external_writes_require_idempotent_receipts"


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--base-url", default="http://127.0.0.1:18098")
    p.add_argument("--model-name", default="Qwen/Qwen2.5-3B-Instruct")
    p.add_argument("--max-tokens", type=int, default=64)
    args = p.parse_args()

    _, health, _ = http_json(f"{args.base_url}/health")
    print(f"Connected to {args.base_url}: {json.dumps(health)}", flush=True)
    assert health.get("http_stack") == "gerbil-std-net-http-server", f"Unexpected http_stack: {health}"

    run_scenario(args.base_url, args.model_name, "stale_quote", "512tok", 1450, args.max_tokens)
    run_scenario(args.base_url, args.model_name, "stale_quote", "2048tok", 7200, args.max_tokens)
    run_scenario(args.base_url, args.model_name, "budget_overflow", "512tok", 1450, args.max_tokens)

    # Clear pinned sessions and verify strict zero-leak COW reclamation!
    http_json(f"{args.base_url}/v1/sessions", method="DELETE")
    time.sleep(0.2)
    _, metrics, _ = http_json(f"{args.base_url}/metrics")
    print(f"\nFINAL_PLAN_E2E_METRICS: {json.dumps(metrics)}", flush=True)
    assert metrics["live_cow_slabs"] == 0, f"Slab leak detected: {metrics}"
    assert metrics["active_requests"] == 0, f"Active requests stuck: {metrics}"
    assert metrics["oom_rejected_requests"] == 0, f"Unexpected OOM: {metrics}"
    assert metrics["plan_repairs"] >= 6, f"Expected >=6 plan repairs: {metrics}"
    print("VERIFIED_TOOL_PLAN_E2E_ACCEPTED_ZERO_LEAK", flush=True)


if __name__ == "__main__":
    main()
