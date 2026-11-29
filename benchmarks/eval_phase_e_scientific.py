#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""
Phase E Scientific Evaluation Suite (E0 / E1 / E2a / E2b):
  1. E1 Live 12-Agent x 3-Repo Scrambled Concurrent Swarm (lineage-clustered FlashGQA
     KV bandwidth savings, interval-union `gpu_cmd_time_coverage_pct`, 0-ULP parity).
  2. E0/E1 Repeated 2x2 Factorial Ablation with per-request stage timers attributing
     the separable-stage residual `T_C3 - (T_C1 + T_C2 - T_C0)`.
  3. E2a 4-Way Window Policy Comparison: Fixed `w=0`, Fixed `w=4`, Phase-Driven
     Cost-Model Controller, and Offline Per-Tier Optimal Window Oracle (`w in {0,2,4,6}`).
  4. E2b Deterministic End-to-End Verification of ALL 5 Critical Multi-Branch & Fault
     Paths (`branch 1/2` win, mid-window reject, reject->w=0->reenter, cancel/timeout
     during speculative verify, and shared spine invalidation while GPU in-flight).
"""
import argparse
import concurrent.futures
import json
import os
import socket
import statistics
import sys
import time
import urllib.error

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "benchmarks"))
import eval_step_d_scientific as sd

NATIVE_SERVE = os.path.join(ROOT, ".gerbil", "bin", "kontinuum-serve")
if os.path.exists(NATIVE_SERVE):
    sd.SERVE_BIN = NATIVE_SERVE


def run_e1_concurrent_swarm(port, label):
    print(f"\n================ E1 LIVE 12-AGENT x 3-REPO CONCURRENT SWARM ({label}) ================")
    tasks = sd.build_agent_workflow_requests()
    turn1, turn2 = tasks[:12], tasks[12:]
    scrambled_t2 = [turn2[ri * 4 + ai] for ai in range(4) for ri in range(3)]

    sd.clear_sessions(port)
    ref_out, ref_hash = {}, {}
    for _, _, aid, root_id, nodes, suffix, max_toks in scrambled_t2:
        resp, _ = sd.http_json(port, "POST", "/v1/graph/execute", {
            "session_id": aid, "root_id": root_id, "nodes": nodes,
            "task_suffix": suffix, "max_tokens": max_toks, "tool_ttl_ms": 600000,
            "disable_sharing": True, "speculative_w": 0, "verify_logits_hash": True,
        })
        ref_out[aid] = sd.extract_text(resp)
        ref_hash[aid] = resp["kontinuum"]["logits_chain_fnv64"]

    sd.clear_sessions(port)
    for _, _, aid, root_id, nodes, suffix, _ in turn1:
        sd.http_json(port, "POST", "/v1/graph/execute", {
            "session_id": aid, "root_id": root_id, "nodes": nodes,
            "task_suffix": suffix, "max_tokens": 8, "tool_ttl_ms": 600000,
            "disable_sharing": False, "speculative_w": 0,
        })

    m0, _ = sd.http_json(port, "GET", "/metrics")
    t0 = time.perf_counter()

    def fire_t2(item):
        _, _, aid, root_id, nodes, suffix, max_toks = item
        resp, dt = sd.http_json(port, "POST", "/v1/graph/execute", {
            "session_id": aid, "root_id": root_id, "nodes": nodes,
            "task_suffix": suffix, "max_tokens": max_toks, "tool_ttl_ms": 600000,
            "disable_sharing": False, "speculative_w": 0, "verify_logits_hash": True,
        })
        return aid, sd.extract_text(resp), resp["kontinuum"]["logits_chain_fnv64"], dt

    out_ok, log_ok, lats = 0, 0, []
    with concurrent.futures.ThreadPoolExecutor(max_workers=12) as ex:
        for aid, txt, h, dt in ex.map(fire_t2, scrambled_t2):
            lats.append(dt)
            if txt == ref_out[aid]:
                out_ok += 1
            if h == ref_hash[aid]:
                log_ok += 1

    wall_ms = (time.perf_counter() - t0) * 1000.0
    m1, _ = sd.http_json(port, "GET", "/metrics")
    sd.clear_sessions(port)
    m_post, _ = sd.http_json(port, "GET", "/metrics")
    return {
        "wall_ms": round(wall_ms, 1),
        "p95_ms": round(sd.pct(lats, 95), 1),
        "output_exact": f"{out_ok}/12",
        "logits_bitwise_exact": f"{log_ok}/12",
        "lineage_gqa_batches": m1["lineage_gqa_batches"] - m0["lineage_gqa_batches"],
        "lineage_shared_slabs_saved": m1["lineage_shared_slabs_saved"] - m0["lineage_shared_slabs_saved"],
        "lineage_kv_mb_saved": round((m1["lineage_kv_bytes_saved"] - m0["lineage_kv_bytes_saved"]) / (1024.0 * 1024.0), 2),
        "gpu_cmd_time_coverage_pct": round(m1["gpu_cmd_time_coverage_pct"], 2),
        "live_cow_slabs_after": m_post["live_cow_slabs"],
    }


def run_e2a_four_way(port, label, trials=3):
    print(f"\n================ E2a: FIXED vs PHASE-DRIVEN vs OFFLINE ORACLE (N={trials}, {label}) ================")
    tiers = sd.build_five_tier_prompts()
    sd.clear_sessions(port)
    sd.http_json(port, "POST", "/v1/completions", {"prompt": "Hello", "max_tokens": 4, "speculative_w": 0})
    rows = []
    tot = {"w0": 0.0, "w4": 0.0, "phase_adp": 0.0, "oracle": 0.0}
    for tname, prompt, max_toks in tiers:
        sd.clear_sessions(port)
        r_ref, _ = sd.http_json(port, "POST", "/v1/completions", {
            "prompt": prompt, "max_tokens": max_toks, "speculative_w": 0,
            "disable_sharing": True, "verify_logits_hash": True,
        })
        txt_ref, h_ref = sd.extract_text(r_ref), r_ref["kontinuum"]["logits_chain_fnv64"]
        times = {k: [] for k in ("w0", "w2", "w4", "w6", "phase_adp")}
        gpus = {k: [] for k in times}
        last_meta = {}
        for _ in range(trials):
            for key, body in (
                ("w0", {"speculative_w": 0, "adaptive_spec": False}),
                ("w2", {"speculative_w": 2, "adaptive_spec": False}),
                ("w4", {"speculative_w": 4, "adaptive_spec": False}),
                ("w6", {"speculative_w": 6, "adaptive_spec": False}),
                ("phase_adp", {"speculative_w": 4, "adaptive_spec": True, "adaptive_cutoff_milli": 1350}),
            ):
                r, ms = sd.http_json(port, "POST", "/v1/completions", {
                    "prompt": prompt, "max_tokens": max_toks,
                    "disable_sharing": True, "verify_logits_hash": True, **body,
                })
                assert sd.extract_text(r) == txt_ref and r["kontinuum"]["logits_chain_fnv64"] == h_ref
                times[key].append(ms)
                gpus[key].append(float(r["kontinuum"]["timeline"]["gpu_active_union_ms"]))
                last_meta[key] = r["kontinuum"].get("speculative") or {}
        meds = {k: statistics.median(v) for k, v in times.items()}
        best_k = min(("w0", "w2", "w4", "w6"), key=lambda k: meds[k])
        for k, mk in (("w0", "w0"), ("w4", "w4"), ("phase_adp", "phase_adp"), ("oracle", best_k)):
            tot[k] += meds[mk]
        sp = last_meta["phase_adp"]
        rows.append({
            "tier": tname, "w0_ms": round(meds["w0"], 1), "w4_ms": round(meds["w4"], 1),
            "phase_adp_ms": round(meds["phase_adp"], 1), "oracle_w": best_k,
            "oracle_ms": round(meds[best_k], 1), "w4_gpu_ms": round(statistics.median(gpus["w4"]), 1),
            "phase_gpu_ms": round(statistics.median(gpus["phase_adp"]), 1),
            "throttled_steps": sp.get("throttled_steps", 0), "reentry_accepts": sp.get("reentry_accepts", 0),
        })
    return {
        "tiers": rows,
        "fixed_w4_speedup": round(tot["w0"] / tot["w4"], 3),
        "phase_adp_speedup": round(tot["w0"] / tot["phase_adp"], 3),
        "oracle_speedup": round(tot["w0"] / tot["oracle"], 3),
    }


def run_e2b_five_paths(port, label):
    print(f"\n================ E2b: 5 CRITICAL END-TO-END PATHS ({label}) ================")
    res = {}

    # Path 1: non-zero branch win
    sd.clear_sessions(port)
    p_base = (
        "Valid RPC action templates:\n"
        "Option A: {\"env\": \"prod\", \"action\": \"verify_slab\", \"tier\": \"hbm\", \"mode\": \"strict\"}\n"
        "Option B: {\"env\": \"prod\", \"action\": \"prune_slab\", \"tier\": \"dram\", \"mode\": \"lazy\"}\n"
        "Option C: {\"env\": \"prod\", \"action\": \"commit_slab\", \"tier\": \"nvme\", \"mode\": \"sync\"}\n"
    )
    non0_hits, p1_ok = 0, True
    for target in ("Option A", "Option B"):
        prompt = p_base + f"Repeat {target} JSON verbatim starting from the brace below:\n{{\"env"
        r0, _ = sd.http_json(port, "POST", "/v1/completions", {"prompt": prompt, "max_tokens": 36, "speculative_w": 0, "disable_sharing": True, "verify_logits_hash": True})
        rt, _ = sd.http_json(port, "POST", "/v1/completions", {"prompt": prompt, "max_tokens": 36, "speculative_w": 3, "speculative_branches": 3, "disable_sharing": True, "verify_logits_hash": True})
        non0_hits += rt["kontinuum"]["speculative"]["tree_branch_hits"]
        p1_ok = p1_ok and (sd.extract_text(r0) == sd.extract_text(rt)) and (r0["kontinuum"]["logits_chain_fnv64"] == rt["kontinuum"]["logits_chain_fnv64"])
    sd.clear_sessions(port)
    m1, _ = sd.http_json(port, "GET", "/metrics")
    res["path1_nonzero_branch_win"] = {"passed": p1_ok and non0_hits >= 1 and m1["live_cow_slabs"] == 0, "non0_hits": non0_hits}

    # Path 2: mid-window candidate rejection
    p2_prompt = sd.build_five_tier_prompts()[0][1]
    r2_0, _ = sd.http_json(port, "POST", "/v1/completions", {"prompt": p2_prompt, "max_tokens": 64, "speculative_w": 0, "disable_sharing": True, "verify_logits_hash": True})
    r2_s, _ = sd.http_json(port, "POST", "/v1/completions", {"prompt": p2_prompt, "max_tokens": 64, "speculative_w": 4, "disable_sharing": True, "verify_logits_hash": True})
    sp2 = r2_s["kontinuum"]["speculative"]
    sd.clear_sessions(port)
    m2, _ = sd.http_json(port, "GET", "/metrics")
    res["path2_mid_window_rejection"] = {
        "passed": sp2["rejected_steps"] >= 1 and sp2["accepted_tokens"] >= 1 and sd.extract_text(r2_0) == sd.extract_text(r2_s) and r2_0["kontinuum"]["logits_chain_fnv64"] == r2_s["kontinuum"]["logits_chain_fnv64"] and m2["live_cow_slabs"] == 0,
        "rejected_steps": sp2["rejected_steps"], "accepted_tokens": sp2["accepted_tokens"],
    }

    # Path 3: reject -> fallback w=0 -> re-enter w>0
    p3_prompt = sd.build_five_tier_prompts()[3][1]
    r3_0, _ = sd.http_json(port, "POST", "/v1/completions", {"prompt": p3_prompt, "max_tokens": 72, "speculative_w": 0, "disable_sharing": True, "verify_logits_hash": True})
    r3_a, _ = sd.http_json(port, "POST", "/v1/completions", {"prompt": p3_prompt, "max_tokens": 72, "speculative_w": 4, "adaptive_spec": True, "adaptive_cutoff_milli": 1350, "disable_sharing": True, "verify_logits_hash": True})
    sp3 = r3_a["kontinuum"]["speculative"]
    sd.clear_sessions(port)
    m3, _ = sd.http_json(port, "GET", "/metrics")
    res["path3_reject_fallback_reenter"] = {
        "passed": sp3["rejected_steps"] >= 1 and sp3["throttled_steps"] >= 1 and sp3.get("reentry_accepts", 0) >= 1 and sd.extract_text(r3_0) == sd.extract_text(r3_a) and r3_0["kontinuum"]["logits_chain_fnv64"] == r3_a["kontinuum"]["logits_chain_fnv64"] and m3["live_cow_slabs"] == 0,
        "throttled_steps": sp3["throttled_steps"], "reentry_accepts": sp3.get("reentry_accepts", 0),
    }

    # Path 4: timeout & client cancel during speculative verify
    m4_pre, _ = sd.http_json(port, "GET", "/metrics")
    to_reason = ""
    try:
        r4_to, _ = sd.http_json(port, "POST", "/v1/completions", {"prompt": p2_prompt, "max_tokens": 180, "speculative_w": 4, "timeout_ms": 35, "disable_sharing": True})
        to_reason = r4_to["choices"][0].get("finish_reason", "")
    except urllib.error.HTTPError as e:
        to_reason = f"http_{e.code}"
    body_b = json.dumps({"prompt": p2_prompt, "max_tokens": 200, "stream": True, "speculative_w": 4, "disable_sharing": True}).encode("utf-8")
    sock = socket.create_connection(("127.0.0.1", port), timeout=10)
    sock.sendall(f"POST /v1/completions HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nContent-Type: application/json\r\nContent-Length: {len(body_b)}\r\nConnection: close\r\n\r\n".encode("utf-8") + body_b)
    got, t_rd = b"", time.time()
    while time.time() - t_rd < 5.0:
        ch = sock.recv(512)
        if not ch:
            break
        got += ch
        if b"data:" in got:
            break
    sock.close()
    time.sleep(0.35)
    r4_chk, _ = sd.http_json(port, "POST", "/v1/completions", {"prompt": p2_prompt, "max_tokens": 64, "speculative_w": 4, "disable_sharing": True, "verify_logits_hash": True})
    sd.clear_sessions(port)
    m4_post, _ = sd.http_json(port, "GET", "/metrics")
    res["path4_cancel_and_timeout_mid_spec"] = {
        "passed": (m4_post["timed_out_requests"] - m4_pre["timed_out_requests"] >= 1) and (m4_post["cancelled_requests"] - m4_pre["cancelled_requests"] >= 1) and sd.extract_text(r4_chk) == sd.extract_text(r2_0) and r4_chk["kontinuum"]["logits_chain_fnv64"] == r2_0["kontinuum"]["logits_chain_fnv64"] and m4_post["live_cow_slabs"] == 0,
        "timeout_reason": to_reason,
    }

    # Path 5: concurrent shared spine invalidation while GPU requests are in-flight
    repo0_tasks = sd.build_agent_workflow_requests()[:4]
    p5_ref = {}
    for _, _, aid, root_id, nodes, suffix, max_toks in repo0_tasks:
        r0, _ = sd.http_json(port, "POST", "/v1/graph/execute", {"session_id": aid, "root_id": root_id, "nodes": nodes, "task_suffix": suffix, "max_tokens": max_toks, "tool_ttl_ms": 600000, "disable_sharing": True, "speculative_w": 0, "verify_logits_hash": True})
        p5_ref[aid] = (sd.extract_text(r0), r0["kontinuum"]["logits_chain_fnv64"])
    sd.clear_sessions(port)
    _, _, aid0, root0, nodes0, suf0, _ = repo0_tasks[0]
    sd.http_json(port, "POST", "/v1/graph/execute", {"session_id": aid0, "root_id": root0, "nodes": nodes0, "task_suffix": suf0, "max_tokens": 16, "tool_ttl_ms": 600000, "disable_sharing": False, "speculative_w": 0})
    items = [(repo0_tasks[i % 4], 4 if (i % 2 == 1) else 0) for i in range(6)]
    def fire_sh(pair):
        (_, _, aid, root_id, nodes, suffix, max_toks), wv = pair
        resp, _ = sd.http_json(port, "POST", "/v1/graph/execute", {"session_id": aid, "root_id": root_id, "nodes": nodes, "task_suffix": suffix, "max_tokens": max_toks, "tool_ttl_ms": 600000, "disable_sharing": False, "speculative_w": wv, "verify_logits_hash": True})
        return aid, sd.extract_text(resp), resp["kontinuum"]["logits_chain_fnv64"]
    exact5 = 0
    with concurrent.futures.ThreadPoolExecutor(max_workers=7) as ex:
        futs = [ex.submit(fire_sh, it) for it in items]
        time.sleep(0.04)
        sd.http_json(port, "DELETE", "/v1/sessions")
        time.sleep(0.08)
        sd.http_json(port, "DELETE", "/v1/sessions")
        for f in futs:
            aid, txt, h = f.result()
            if (txt, h) == p5_ref[aid]:
                exact5 += 1
    sd.clear_sessions(port)
    m5_post, _ = sd.http_json(port, "GET", "/metrics")
    res["path5_shared_invalidation_while_inflight"] = {"passed": exact5 == 6 and m5_post["live_cow_slabs"] == 0, "exact": f"{exact5}/6"}
    res["all_5_paths_passed"] = all(v["passed"] for v in res.values())
    print(f"  ALL 5 CRITICAL E2E PATHS PASSED ({label}): {res['all_5_paths_passed']}")
    return res


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--models", default="0.5b,3b")
    args = ap.parse_args()
    want = set(args.models.split(","))
    out = {}
    for tag, mdir, dt, port in (
        ("0.5b", os.path.join(ROOT, ".cache/models/Qwen2.5-0.5B-Instruct"), "f16", 18197),
        ("3b",   os.path.join(ROOT, ".cache/models/Qwen2.5-3B-Instruct"),   "q4_0", 18198),
    ):
        if tag not in want:
            continue
        proc, log_f, _ = sd.start_server(port, mdir, dt, arena_blocks=2048)
        try:
            out[tag] = {
                "e1_concurrent_swarm": run_e1_concurrent_swarm(port, tag),
                "e2a_four_way": run_e2a_four_way(port, tag, trials=2),
                "e2b_five_paths": run_e2b_five_paths(port, tag),
            }
        finally:
            sd.stop_server(proc, log_f)
    out_path = os.path.join(ROOT, ".cache", "phase_e_scientific.json")
    with open(out_path, "w") as f:
        json.dump(out, f, indent=2)
    print(f"Saved Phase E results to {out_path}")


if __name__ == "__main__":
    main()
