#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""
Kontinuum Step D / ADR-0008 Scientific Evaluation Suite:
  Eval 1 — 5-Tier Structural Similarity Stratification + Adaptive Speculation
           Cutoff (Lean Theorem 33) + Multi-Branch COW Tree (M=3, w=3) with
           Active 152k GPU Bitset Co-Verification (`output_exact` &
           `logits_bitwise_exact`, `decoding_mode=greedy`, N=5 repeated Tier 5).
  Eval 2 — 2x2 Factorial Combined Ablation (C0 Baseline, C1 Lineage Sharing,
           C2 Structure Speculation, C3 Combined) on Complete 12-Sub-Agent x
           3-Repo x 2-Turn Workflows (Cold / Partial Cross-Repo / High Same-Repo
           regimes, cumulative time, tail p50/p95/p99, peak slabs, Lean Thm 34).
  Eval 3 — Hardware Metal Execution Timeline Breakdown under 4-Stream Concurrent
           Mixed-Window SSE Load (`gpu_active_ms`, `gpu_idle_gap_ms`,
           `gpu_utilization_pct`, `queue_wait_ms`, `cpu_sched_ms`, `sse_flush_ms`).
  Eval 4 — Live Standalone Zero-Copy `mmap` `.gguf` Serving (`Q8_0` exported
           from Qwen2.5-0.5B-Instruct, `w=0` vs `w=4`, `output_exact` +
           `logits_bitwise_exact` + `live_cow_slabs == 0`).

Notation: `w` = speculative window size, `k` = delimited continuation.
"""

import argparse
import concurrent.futures
import ctypes
import json
import math
import os
import statistics
import subprocess
import sys
import time
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SERVE_BIN = os.path.join(ROOT, ".gerbil", "bin", "kontinuum-serve-aot")


def http_json(port, method, path, body=None, timeout=180):
    url = f"http://127.0.0.1:{port}{path}"
    data = json.dumps(body).encode("utf-8") if body is not None else None
    headers = {"Content-Type": "application/json"} if data is not None else {}
    req = urllib.request.Request(url, data=data, headers=headers, method=method)
    t0 = time.perf_counter()
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        raw = resp.read().decode("utf-8")
    dt_ms = (time.perf_counter() - t0) * 1000.0
    return json.loads(raw), dt_ms


def http_sse(port, path, body, timeout=180):
    url = f"http://127.0.0.1:{port}{path}"
    data = json.dumps(body).encode("utf-8")
    req = urllib.request.Request(
        url, data=data, headers={"Content-Type": "application/json"}, method="POST"
    )
    pieces = []
    meta = {}
    t0 = time.perf_counter()
    ttft_ms = None
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        for raw_line in resp:
            line = raw_line.decode("utf-8", errors="replace").strip()
            if not line.startswith("data:"):
                continue
            payload = line[5:].strip()
            if payload == "[DONE]":
                break
            obj = json.loads(payload)
            if "kontinuum" in obj:
                meta = obj["kontinuum"]
            choices = obj.get("choices") or []
            if choices:
                delta = choices[0].get("delta") or {}
                txt = delta.get("content")
                if txt:
                    if ttft_ms is None:
                        ttft_ms = (time.perf_counter() - t0) * 1000.0
                    pieces.append(txt)
    total_ms = (time.perf_counter() - t0) * 1000.0
    return "".join(pieces), meta, ttft_ms or total_ms, total_ms


def pct(vals, p):
    if not vals:
        return 0.0
    s = sorted(vals)
    idx = min(len(s) - 1, max(0, int(math.ceil(p / 100.0 * len(s))) - 1))
    return s[idx]


def start_server(port, model_dir, dtype, fmt="auto", tok_path=None, arena_blocks=2048):
    env = os.environ.copy()
    env["KONTINUUM_PORT"] = str(port)
    env["KONTINUUM_MODEL_DIR"] = model_dir
    env["KONTINUUM_DTYPE"] = dtype
    env["KONTINUUM_FORMAT"] = fmt
    env["KONTINUUM_BACKEND"] = "metal"
    env["KONTINUUM_ARENA_BLOCKS"] = str(arena_blocks)
    env["KONTINUUM_MAX_SEQ_LEN"] = "4096"
    env["KONTINUUM_MAX_BATCH"] = "16"
    if tok_path:
        env["KONTINUUM_TOKENIZER_PATH"] = tok_path
    log_path = f"/tmp/kont-stepd-serve-{port}.log"
    log_f = open(log_path, "w")
    proc = subprocess.Popen(
        [SERVE_BIN, "-:p8,max-heap=2G"],
        cwd=ROOT,
        env=env,
        stdout=log_f,
        stderr=subprocess.STDOUT,
    )
    deadline = time.time() + 90.0
    while time.time() < deadline:
        if proc.poll() is not None:
            log_f.close()
            raise RuntimeError(f"Server exited early ({proc.returncode}); see {log_path}")
        try:
            h, _ = http_json(port, "GET", "/health", timeout=2)
            if h.get("status") == "ok":
                return proc, log_f, h
        except Exception:
            time.sleep(0.25)
    proc.terminate()
    log_f.close()
    raise RuntimeError(f"Server on port {port} timed out; see {log_path}")


def stop_server(proc, log_f):
    if proc and proc.poll() is None:
        proc.terminate()
        try:
            proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            proc.kill()
    if log_f:
        log_f.close()


def clear_sessions(port):
    http_json(port, "DELETE", "/v1/sessions")
    time.sleep(0.1)


def extract_text(resp):
    choices = resp.get("choices") or []
    if not choices:
        return ""
    c0 = choices[0]
    if "message" in c0:
        return c0["message"].get("content", "")
    return c0.get("text", "")


def build_five_tier_prompts():
    return [
        (
            "T1_same_schema_diff_values",
            (
                "You are a deterministic agent serializer. Update the following JSON ticket "
                "record by incrementing ticket_id from 401 to 402 and changing status from "
                "\"queued\" to \"verified\", keeping the exact JSON schema and field order.\n"
                "Input record:\n"
                "{\"ticket_id\": 401, \"service\": \"kontinuum-kv-arena\", \"region\": \"us-west-2\", "
                "\"status\": \"queued\", \"owner\": \"scheduler-worker\", \"priority\": \"high\", "
                "\"checks\": {\"cow_refcount\": \"pass\", \"zero_ulp_gemm\": \"pass\", "
                "\"bitset_mask\": \"pass\", \"slab_leak\": \"none\"}}\n"
                "Updated JSON record:\n"
            ),
            72,
        ),
        (
            "T2_field_add_del_reorder",
            (
                "Transform this JSON record: move \"checks\" first, rename \"owner\" to \"assignee\", "
                "delete \"region\", and add \"epoch\": 9 at the end. Output ONLY valid JSON.\n"
                "Input:\n"
                "{\"ticket_id\": 401, \"service\": \"kontinuum-kv-arena\", \"region\": \"us-west-2\", "
                "\"status\": \"queued\", \"owner\": \"scheduler-worker\", \"priority\": \"high\", "
                "\"checks\": {\"cow_refcount\": \"pass\", \"zero_ulp_gemm\": \"pass\"}}\n"
                "Transformed JSON:\n"
            ),
            72,
        ),
        (
            "T3_same_task_novel_content",
            (
                "Example incident report format:\n"
                "## Summary\nA memory leak occurred in the socket worker pool.\n"
                "## Root Cause\nIdle connections were not deregistered on timeout.\n"
                "## Mitigation\nAdded a periodic sweep timer every 30 seconds.\n\n"
                "Now write a completely NEW incident report using the exact same three headings "
                "about a DNS cache poisoning alert on an edge load balancer:\n"
            ),
            72,
        ),
        (
            "T4_interleaved_json_freetext",
            (
                "Context tool call:\n"
                "{\"tool\": \"inspect_slab\", \"args\": {\"arena\": \"kv-main\", \"slab_id\": 17, \"tier\": \"hbm\"}}\n"
                "Explain in two concise sentences why slab 17 needs COW isolation before writing, "
                "then emit the follow-up JSON tool call for slab_id 18 with the same schema, "
                "then write one concluding sentence.\n"
            ),
            72,
        ),
        (
            "T5_zero_overlap_novel",
            (
                "Explain the geological formation of basalt columns in coastal cliffs and how "
                "cooling gradients govern hexagonal fracture geometry in clear prose:"
            ),
            72,
        ),
    ]


def eval_1_five_tiers(port, label):
    print(f"\n================ EVAL 1: 5-TIER STRUCTURAL SIMILARITY & ADAPTIVE CUTOFF ({label}) ================")
    tiers = build_five_tier_prompts()
    results = []
    # Warmup once
    http_json(port, "POST", "/v1/completions", {"prompt": "Hello", "max_tokens": 4, "speculative_w": 0})
    clear_sessions(port)

    for tier_name, prompt, max_toks in tiers:
        # Reference greedy w=0 with exact raw FP32 logits chain hash!
        r0, ms0 = http_json(
            port, "POST", "/v1/completions",
            {"prompt": prompt, "max_tokens": max_toks, "speculative_w": 0, "verify_logits_hash": True},
        )
        t0 = extract_text(r0)
        h0 = r0["kontinuum"]["logits_chain_fnv64"]
        n0 = r0["usage"]["completion_tokens"]

        # Fixed w=4 (M=1)
        rf, msf = http_json(
            port, "POST", "/v1/completions",
            {"prompt": prompt, "max_tokens": max_toks, "speculative_w": 4,
             "speculative_branches": 1, "adaptive_spec": False, "verify_logits_hash": True},
        )
        tf = extract_text(rf)
        hf = rf["kontinuum"]["logits_chain_fnv64"]
        sf = rf["kontinuum"]["speculative"]

        # Adaptive w=4 (Lean Thm 33 cutoff=1350 millitokens)
        ra, msa = http_json(
            port, "POST", "/v1/completions",
            {"prompt": prompt, "max_tokens": max_toks, "speculative_w": 4,
             "speculative_branches": 1, "adaptive_spec": True, "adaptive_cutoff_milli": 1350,
             "verify_logits_hash": True},
        )
        ta = extract_text(ra)
        ha = ra["kontinuum"]["logits_chain_fnv64"]
        sa = ra["kontinuum"]["speculative"]

        out_ok = (tf == t0) and (ta == t0)
        log_ok = (hf == h0) and (ha == h0)
        sp_f = ms0 / msf if msf > 0 else 0.0
        sp_a = ms0 / msa if msa > 0 else 0.0
        acc_rate_f = (sf["accepted_tokens"] / sf["drafted_tokens"]) if sf["drafted_tokens"] > 0 else 0.0
        acc_rate_a = (sa["accepted_tokens"] / sa["drafted_tokens"]) if sa["drafted_tokens"] > 0 else 0.0

        row = {
            "tier": tier_name,
            "decoding_mode": r0["kontinuum"]["decoding_mode"],
            "tokens": n0,
            "w0_ms": round(ms0, 2),
            "fixed_w4_ms": round(msf, 2),
            "fixed_speedup": round(sp_f, 3),
            "fixed_tok_per_pass": round(sf["mean_tokens_per_pass"], 3),
            "fixed_accept_rate": round(acc_rate_f, 3),
            "adapt_w4_ms": round(msa, 2),
            "adapt_speedup": round(sp_a, 3),
            "adapt_tok_per_pass": round(sa["mean_tokens_per_pass"], 3),
            "adapt_accept_rate": round(acc_rate_a, 3),
            "adapt_throttled": sa["throttled_steps"],
            "propose_avg_us": round(sa["propose_avg_us"], 2),
            "output_exact": out_ok,
            "logits_bitwise_exact": log_ok,
        }
        results.append(row)
        print(
            f"  {tier_name:28s} | tok={n0:2d} | w0={ms0:6.1f}ms | "
            f"fix(w=4)={msf:6.1f}ms ({sp_f:.2f}x, tau={sf['mean_tokens_per_pass']:.2f}, acc={acc_rate_f:.2f}) | "
            f"adp(w=4)={msa:6.1f}ms ({sp_a:.2f}x, tau={sa['mean_tokens_per_pass']:.2f}, thr={sa['throttled_steps']}, prop={sa['propose_avg_us']:.1f}us) | "
            f"out_exact={out_ok} logits_exact={log_ok}"
        )

    # Repeated N=5 A/B comparison on Tier 5 (honest overhead measurement!)
    t5_prompt = tiers[-1][1]
    t5_w0, t5_fix, t5_adp, prop_us_list = [], [], [], []
    for _ in range(5):
        _, m0 = http_json(port, "POST", "/v1/completions", {"prompt": t5_prompt, "max_tokens": 48, "speculative_w": 0})
        _, mf = http_json(port, "POST", "/v1/completions", {"prompt": t5_prompt, "max_tokens": 48, "speculative_w": 4, "adaptive_spec": False})
        ra, ma = http_json(port, "POST", "/v1/completions", {"prompt": t5_prompt, "max_tokens": 48, "speculative_w": 4, "adaptive_spec": True})
        t5_w0.append(m0)
        t5_fix.append(mf)
        t5_adp.append(ma)
        prop_us_list.append(ra["kontinuum"]["speculative"]["propose_avg_us"])
    t5_ab = {
        "n_trials": 5,
        "w0_mean_ms": round(statistics.mean(t5_w0), 2),
        "w0_std_ms": round(statistics.stdev(t5_w0), 2),
        "fixed_w4_mean_ms": round(statistics.mean(t5_fix), 2),
        "fixed_w4_std_ms": round(statistics.stdev(t5_fix), 2),
        "adapt_w4_mean_ms": round(statistics.mean(t5_adp), 2),
        "adapt_w4_std_ms": round(statistics.stdev(t5_adp), 2),
        "adapt_overhead_pct": round((statistics.mean(t5_adp) - statistics.mean(t5_w0)) / statistics.mean(t5_w0) * 100.0, 2),
        "propose_avg_us_mean": round(statistics.mean(prop_us_list), 2),
    }
    print(
        f"  [Tier 5 N=5 A/B] w=0: {t5_ab['w0_mean_ms']}±{t5_ab['w0_std_ms']}ms | "
        f"fixed w=4: {t5_ab['fixed_w4_mean_ms']}±{t5_ab['fixed_w4_std_ms']}ms | "
        f"adaptive w=4: {t5_ab['adapt_w4_mean_ms']}±{t5_ab['adapt_w4_std_ms']}ms "
        f"(delta={t5_ab['adapt_overhead_pct']:+.2f}%, propose_check={t5_ab['propose_avg_us_mean']:.2f}us)"
    )

    # Multi-Branch COW Tree (M=3, w=3) + Active 152k GPU Bitset (`ban_substr`) Co-Verification!
    tree_prompt = (
        "Tool schema choices:\n"
        "Option A: {\"action\": \"verify_quote\", \"quote_id\": \"Q-101\", \"status\": \"approved\"}\n"
        "Option B: {\"action\": \"cancel_quote\", \"quote_id\": \"Q-102\", \"status\": \"rejected\"}\n"
        "Option C: {\"action\": \"book_quote\", \"quote_id\": \"Q-103\", \"status\": \"confirmed\"}\n"
        "Emit Option B verbatim without any markdown:\n"
    )
    rb0, mb0 = http_json(
        port, "POST", "/v1/completions",
        {"prompt": tree_prompt, "max_tokens": 48, "ban_substr": "```",
         "speculative_w": 0, "verify_logits_hash": True},
    )
    rbt, mbt = http_json(
        port, "POST", "/v1/completions",
        {"prompt": tree_prompt, "max_tokens": 48, "ban_substr": "```",
         "speculative_w": 3, "speculative_branches": 3, "verify_logits_hash": True},
    )
    tb0, tbt = extract_text(rb0), extract_text(rbt)
    hb0, hbt = rb0["kontinuum"]["logits_chain_fnv64"], rbt["kontinuum"]["logits_chain_fnv64"]
    sbt = rbt["kontinuum"]["speculative"]
    clear_sessions(port)
    m_after, _ = http_json(port, "GET", "/metrics")
    tree_res = {
        "w0_masked_ms": round(mb0, 2),
        "tree_m3_w3_masked_ms": round(mbt, 2),
        "speedup": round(mb0 / mbt, 3),
        "mean_tokens_per_pass": round(sbt["mean_tokens_per_pass"], 3),
        "tree_branch_hits": sbt["tree_branch_hits"],
        "output_exact": (tb0 == tbt),
        "logits_bitwise_exact": (hb0 == hbt),
        "ban_enforced": ("```" not in tbt),
        "live_cow_slabs_after": m_after["live_cow_slabs"],
    }
    print(
        f"  [Tree M=3 w=3 + 152k Bitset] w0={mb0:.1f}ms -> tree={mbt:.1f}ms ({tree_res['speedup']:.2f}x, "
        f"tau={tree_res['mean_tokens_per_pass']:.2f}, non0_branch_hits={tree_res['tree_branch_hits']}) | "
        f"out_exact={tree_res['output_exact']} logits_exact={tree_res['logits_bitwise_exact']} "
        f"slabs_after={tree_res['live_cow_slabs_after']}"
    )
    return {"tiers": results, "tier5_ab_5trials": t5_ab, "tree_bitset": tree_res}


def build_agent_workflow_requests():
    """12 Sub-Agents across 3 Repos x 2 Turns = 24 complete agent tasks sharing
    Stratum-0/1 Global Org Spine + Stratum-2 Per-Repo Index + Stratum-3 Agent Delta."""
    org_pad = (
        "Deterministic Agent-Core operating protocol: every sub-agent MUST emit strict JSON "
        "action receipts containing repo, agent_id, turn, status, checks, and next_action. "
        "Never leak unverified tool mutations; enforce COW continuation rollback on invariant drift. "
        "Standard check suite keys: cow_refcount, zero_ulp_gemm, bitset_guard, epoch_pin. "
    ) * 5

    global_nodes = [
        {
            "id": "org_sink",
            "version": 1,
            "stratum": 0,
            "suffix": True,
            "parents": [],
            "deps": [],
            "payload": {"role": "agent-core-org-sink", "protocol": "kontinuum-c4-v4", "policy": org_pad},
        },
        {
            "id": "org_policy",
            "version": 1,
            "stratum": 1,
            "suffix": True,
            "parents": ["org_sink"],
            "deps": ["org_sink"],
            "payload": {"assurance": "0ulp", "rollback": "cow-srfi226", "rules": org_pad},
        },
    ]

    repos = [
        ("repo_alpha", "kernel/arena.c, kernel/speculative.c, metal/shaders_p3b_decode.h, metal/shaders_f16_gemm.h. " * 14),
        ("repo_beta",  "compiler/c4_linearize.ss, compiler/ascent_relations.ss, runtime/fiber_scheduler.ss, runtime/batch_coalescer.ss. " * 14),
        ("repo_gamma", "proofs/quint/cow_speculative_tree_verifier.qnt, proofs/lean/ContinuationKV.lean, adr/adr-0008.org. " * 14),
    ]

    # Schedule Turn-1 (12 requests) then Turn-2 (12 requests) so every regime is cleanly isolated:
    #   - cold_start (1 req): Repo 0 Agent 0 Turn 1 (0 cached)
    #   - partial_cross_repo (2 reqs): Repo 1/2 Agent 0 Turn 1 (Stratum 0..1 hit)
    #   - high_same_repo (9 reqs): Agents 1..3 of all 3 Repos Turn 1 (Stratum 0..2 hit)
    #   - turn2_session_hit (12 reqs): All 12 Agents Turn 2 (Stratum 0..3 session hit)
    turn1_tasks = []
    turn2_tasks = []
    for ri, (rname, rbody) in enumerate(repos):
        repo_node = {
            "id": f"idx_{rname}",
            "version": 1,
            "stratum": 2,
            "suffix": False,
            "parents": ["org_policy"],
            "deps": ["org_policy"],
            "payload": {"repository": rname, "index_summary": rbody},
        }
        for ai in range(4):
            aid = f"{rname}_agent_{ai}"
            if ri == 0 and ai == 0:
                regime_t1 = "cold_start"
            elif ai == 0:
                regime_t1 = "partial_cross_repo"
            else:
                regime_t1 = "high_same_repo"
            template = (
                f"{{\"repo\": \"{rname}\", \"agent_id\": \"{aid}\", "
                f"\"turn\": 1, \"status\": \"pending\", \"checks\": {{\"cow_refcount\": \"pass\", "
                f"\"zero_ulp_gemm\": \"pass\", \"bitset_guard\": \"pass\", \"epoch_pin\": \"pass\"}}, "
                f"\"next_action\": \"verify_patch\"}}"
            )
            task_id = f"task_{aid}"
            task_node = {
                "id": task_id,
                "version": 1,
                "stratum": 3,
                "suffix": False,
                "parents": [f"idx_{rname}"],
                "deps": [f"idx_{rname}"],
                "payload": {"agent": aid, "repo": rname, "template_receipt": template},
            }
            nodes_t1 = global_nodes + [repo_node, task_node]
            suffix_t1 = (
                f"\nEmit the Turn 1 JSON receipt for {aid} matching template_receipt with "
                f"\"status\": \"verified\" (JSON only):\n"
            )
            turn1_tasks.append(("turn1", regime_t1, aid, task_id, nodes_t1, suffix_t1, 56))

            obs_id = f"obs_{aid}"
            obs_node = {
                "id": obs_id,
                "version": 1,
                "stratum": 4,
                "suffix": False,
                "parents": [task_id],
                "deps": [task_id],
                "payload": {"observation": "patch_verified_clean", "agent": aid, "next_turn": 2},
            }
            nodes_t2 = nodes_t1 + [obs_node]
            suffix_t2 = (
                f"\nEmit the Turn 2 JSON receipt for {aid} matching template_receipt with "
                f"\"turn\": 2, \"status\": \"committed\", and \"next_action\": \"close_session\" (JSON only):\n"
            )
            turn2_tasks.append(("turn2", "turn2_session_hit", aid, obs_id, nodes_t2, suffix_t2, 56))
    return turn1_tasks + turn2_tasks


def eval_2_factorial_2x2(port, label):
    print(f"\n================ EVAL 2: 2x2 FACTORIAL COMBINED ABLATION ({label}) ================")
    tasks = build_agent_workflow_requests()
    configs = [
        ("C0_baseline",        True,  0, False),
        ("C1_sharing_only",    False, 0, False),
        ("C2_spec_only",       True,  4, True),
        ("C3_combined",        False, 4, True),
    ]
    ref_outputs = {}
    ref_hashes = {}
    summary = {}

    for cname, disable_sharing, spec_w, adaptive in configs:
        clear_sessions(port)
        lat_all = []
        by_regime = {"cold_start": [], "partial_cross_repo": [], "high_same_repo": [], "turn2_session_hit": []}
        total_prompt = 0
        total_cached = 0
        total_gen = 0
        total_passes = 0
        out_matches = 0
        logit_matches = 0
        t_start = time.perf_counter()

        for idx, (turn, regime, aid, root_id, nodes, task_suffix, max_toks) in enumerate(tasks):
            body = {
                "session_id": aid,
                "root_id": root_id,
                "nodes": nodes,
                "task_suffix": task_suffix,
                "max_tokens": max_toks,
                "tool_ttl_ms": 600000,
                "disable_sharing": disable_sharing,
                "speculative_w": spec_w,
                "speculative_branches": 1,
                "adaptive_spec": adaptive,
                "adaptive_cutoff_milli": 1350 if adaptive else 0,
                "verify_logits_hash": True,
            }
            resp, dt_ms = http_json(port, "POST", "/v1/graph/execute", body)
            txt = extract_text(resp)
            km = resp["kontinuum"]
            h = km["logits_chain_fnv64"]
            gkv = km.get("c4_graph_kv") or {}
            n_gen = resp["usage"]["completion_tokens"]
            n_prompt = gkv.get("prompt_tokens", resp["usage"]["prompt_tokens"])
            n_cached = gkv.get("prefix_hit_tokens", km.get("radix_ttl_cached_tokens", 0))
            passes = km["speculative"]["verify_passes"] if "speculative" in km else n_gen

            lat_all.append(dt_ms)
            by_regime[regime].append(dt_ms)
            total_prompt += n_prompt
            total_cached += n_cached
            total_gen += n_gen
            total_passes += max(1, passes)

            if cname == "C0_baseline":
                ref_outputs[idx] = txt
                ref_hashes[idx] = h
                out_matches += 1
                logit_matches += 1
            else:
                if txt == ref_outputs[idx]:
                    out_matches += 1
                if h == ref_hashes[idx]:
                    logit_matches += 1

        wall_s = time.perf_counter() - t_start
        m_peak, _ = http_json(port, "GET", "/metrics")
        peak_slabs = m_peak["peak_cow_slabs"]
        peak_rss_mb = round(m_peak["peak_rss_kb"] / 1024.0, 1)
        gpu_act_ms = m_peak["gpu_active_ms_total"]
        gpu_gap_ms = m_peak["gpu_idle_gap_ms_total"]
        clear_sessions(port)
        m_post, _ = http_json(port, "GET", "/metrics")

        rec = {
            "total_requests": len(tasks),
            "wall_s": round(wall_s, 3),
            "decoding_mode": "greedy",
            "output_exact": f"{out_matches}/{len(tasks)}",
            "logits_bitwise_exact": f"{logit_matches}/{len(tasks)}",
            "prefill_tokens_total": total_prompt,
            "prefill_tokens_reused": total_cached,
            "prefill_saved_pct": round(100.0 * total_cached / max(1, total_prompt), 1),
            "decode_tokens_total": total_gen,
            "decode_forward_passes": total_passes,
            "mean_tokens_per_pass": round(total_gen / max(1, total_passes), 3),
            "p50_ms": round(pct(lat_all, 50), 1),
            "p95_ms": round(pct(lat_all, 95), 1),
            "p99_ms": round(pct(lat_all, 99), 1),
            "cold_start_ms": round(statistics.mean(by_regime["cold_start"]), 1),
            "partial_cross_repo_ms": round(statistics.mean(by_regime["partial_cross_repo"]), 1),
            "high_same_repo_ms": round(statistics.mean(by_regime["high_same_repo"]), 1),
            "turn2_hit_ms": round(statistics.mean(by_regime["turn2_session_hit"]), 1),
            "peak_cow_slabs": peak_slabs,
            "live_cow_slabs_after": m_post["live_cow_slabs"],
            "peak_rss_mb": peak_rss_mb,
            "gpu_active_ms": round(gpu_act_ms, 1),
            "gpu_idle_gap_ms": round(gpu_gap_ms, 1),
        }
        summary[cname] = rec

    base_s = summary["C0_baseline"]["wall_s"]
    for cname, rec in summary.items():
        rec["speedup_vs_C0"] = round(base_s / max(1e-6, rec["wall_s"]), 3)
        print(
            f"  {cname:16s} | wall={rec['wall_s']:6.2f}s ({rec['speedup_vs_C0']:.2f}x) | "
            f"prefill_saved={rec['prefill_saved_pct']:4.1f}% | tau={rec['mean_tokens_per_pass']:.2f} tok/pass | "
            f"cold={rec['cold_start_ms']:5.0f}ms partial={rec['partial_cross_repo_ms']:5.0f}ms "
            f"high={rec['high_same_repo_ms']:5.0f}ms t2={rec['turn2_hit_ms']:5.0f}ms | "
            f"p95={rec['p95_ms']:5.0f}ms | peak_slabs={rec['peak_cow_slabs']:3d} post={rec['live_cow_slabs_after']} | "
            f"out={rec['output_exact']} logits={rec['logits_bitwise_exact']}"
        )
    return summary


def eval_3_sse_timeline(port, label):
    print(f"\n================ EVAL 3: CONCURRENT MIXED-WINDOW SSE EXECUTION TIMELINE ({label}) ================")
    prompt = build_five_tier_prompts()[0][1]
    clear_sessions(port)
    # Reference serial w=0
    r0, _ = http_json(port, "POST", "/v1/completions", {"prompt": prompt, "max_tokens": 56, "speculative_w": 0, "verify_logits_hash": True})
    ref_txt = extract_text(r0)
    ref_hash = r0["kontinuum"]["logits_chain_fnv64"]

    clear_sessions(port)
    windows = [0, 2, 4, 6]
    t_wall0 = time.perf_counter()

    def run_stream(w):
        txt, meta, ttft, tot = http_sse(
            port, "/v1/completions",
            {"prompt": prompt, "max_tokens": 56, "stream": True,
             "speculative_w": w, "verify_logits_hash": True},
        )
        return w, txt, meta, ttft, tot

    stream_rows = []
    with concurrent.futures.ThreadPoolExecutor(max_workers=4) as ex:
        futs = [ex.submit(run_stream, w) for w in windows]
        for f in futs:
            w, txt, meta, ttft, tot = f.result()
            tl = meta.get("timeline") or {}
            stream_rows.append({
                "w": w,
                "ttft_ms": round(ttft, 2),
                "total_ms": round(tot, 2),
                "queue_wait_ms": round(tl.get("queue_wait_ms", 0.0), 3),
                "gpu_active_ms": round(tl.get("gpu_active_ms", 0.0), 2),
                "gpu_idle_gap_ms": round(tl.get("gpu_idle_gap_ms", 0.0), 2),
                "cpu_sched_ms": round(tl.get("cpu_sched_ms", 0.0), 3),
                "sse_flush_ms": round(tl.get("sse_flush_ms", 0.0), 3),
                "output_exact": (txt == ref_txt),
                "logits_bitwise_exact": (meta.get("logits_chain_fnv64") == ref_hash),
            })
    wall_ms = (time.perf_counter() - t_wall0) * 1000.0
    m_snap, _ = http_json(port, "GET", "/metrics")
    clear_sessions(port)
    m_post, _ = http_json(port, "GET", "/metrics")

    out = {
        "concurrent_wall_ms": round(wall_ms, 2),
        "server_gpu_cmds": m_snap["gpu_cmd_count"],
        "server_gpu_active_ms": round(m_snap["gpu_active_ms_total"], 2),
        "server_gpu_idle_gap_ms": round(m_snap["gpu_idle_gap_ms_total"], 2),
        "server_gpu_utilization_pct": round(m_snap["gpu_utilization_pct"], 2),
        "server_host_wait_ms": round(m_snap["gpu_host_wait_ms_total"], 2),
        "live_cow_slabs_after": m_post["live_cow_slabs"],
        "streams": stream_rows,
    }
    print(
        f"  Concurrent 4-stream wall={out['concurrent_wall_ms']:.1f}ms | "
        f"HW GPU active={out['server_gpu_active_ms']:.1f}ms, idle_gap={out['server_gpu_idle_gap_ms']:.1f}ms "
        f"(GPU util={out['server_gpu_utilization_pct']:.1f}%, cmds={out['server_gpu_cmds']}) | "
        f"post_slabs={out['live_cow_slabs_after']}"
    )
    for sr in stream_rows:
        print(
            f"    w={sr['w']} | total={sr['total_ms']:6.1f}ms ttft={sr['ttft_ms']:5.1f}ms | "
            f"queue={sr['queue_wait_ms']:5.2f}ms cpu_sched={sr['cpu_sched_ms']:5.2f}ms sse_flush={sr['sse_flush_ms']:5.2f}ms | "
            f"out_exact={sr['output_exact']} logits_exact={sr['logits_bitwise_exact']}"
        )
    return out


def eval_4_standalone_gguf(port):
    print("\n================ EVAL 4: LIVE STANDALONE ZERO-COPY MMAP .GGUF SERVING ================")
    gguf_path = os.path.join(ROOT, ".cache", "models", "qwen25-0.5b-q8_0.gguf")
    hf_dir = os.path.join(ROOT, ".cache", "models", "Qwen2.5-0.5B-Instruct")
    tok_path = os.path.join(hf_dir, "tokenizer.json")
    if not os.path.exists(gguf_path):
        lib = ctypes.CDLL(os.path.join(ROOT, ".gerbil", "runtime", "libkontinuum_substrate.dylib"))
        lib.kont_model_load.argtypes = [ctypes.c_char_p, ctypes.c_char_p, ctypes.c_char_p, ctypes.c_uint32]
        lib.kont_model_load.restype = ctypes.c_void_p
        lib.kont_model_save_gguf.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_int32]
        lib.kont_model_save_gguf.restype = ctypes.c_int32
        lib.kont_model_destroy.argtypes = [ctypes.c_void_p]
        print(f"  Exporting {gguf_path} (Q8_0)...")
        m = lib.kont_model_load(hf_dir.encode(), b"safetensors", b"q8_0", 16)
        assert m, "Failed to load HF Q8_0 model for GGUF export"
        ok = lib.kont_model_save_gguf(m, gguf_path.encode(), 6)  # KONT_DTYPE_Q8_0 = 6
        lib.kont_model_destroy(m)
        assert ok == 1, "kont_model_save_gguf failed"
    size_mb = os.path.getsize(gguf_path) / (1024.0 * 1024.0)
    proc, log_f, health = start_server(port, gguf_path, "q8_0", fmt="gguf", tok_path=tok_path)
    try:
        r_qa, ms_qa = http_json(
            port, "POST", "/v1/chat/completions",
            {"messages": [{"role": "user", "content": "What is the capital of France? Answer in one word."}],
             "max_tokens": 8, "speculative_w": 0, "verify_logits_hash": True},
        )
        qa_txt = extract_text(r_qa).strip()
        t1_prompt = build_five_tier_prompts()[0][1]
        r0, ms0 = http_json(port, "POST", "/v1/completions", {"prompt": t1_prompt, "max_tokens": 48, "speculative_w": 0, "verify_logits_hash": True})
        r4, ms4 = http_json(port, "POST", "/v1/completions", {"prompt": t1_prompt, "max_tokens": 48, "speculative_w": 4, "verify_logits_hash": True})
        clear_sessions(port)
        m_post, _ = http_json(port, "GET", "/metrics")
        res = {
            "gguf_file": os.path.basename(gguf_path),
            "gguf_size_mb": round(size_mb, 1),
            "health_dtype": health["dtype"],
            "zero_copy_cow": health["zero_copy_cow"],
            "qa_answer": qa_txt,
            "qa_paris_ok": ("Paris" in qa_txt),
            "w0_ms": round(ms0, 2),
            "w4_ms": round(ms4, 2),
            "speedup": round(ms0 / ms4, 3),
            "tau": round(r4["kontinuum"]["speculative"]["mean_tokens_per_pass"], 3),
            "output_exact": (extract_text(r0) == extract_text(r4)),
            "logits_bitwise_exact": (r0["kontinuum"]["logits_chain_fnv64"] == r4["kontinuum"]["logits_chain_fnv64"]),
            "live_cow_slabs_after": m_post["live_cow_slabs"],
        }
        print(
            f"  GGUF {res['gguf_file']} ({res['gguf_size_mb']} MB, dtype={res['health_dtype']}) | "
            f"QA='{res['qa_answer']}' (Paris={res['qa_paris_ok']}) | "
            f"w0={res['w0_ms']:.1f}ms -> w4={res['w4_ms']:.1f}ms ({res['speedup']:.2f}x, tau={res['tau']:.2f}) | "
            f"out_exact={res['output_exact']} logits_exact={res['logits_bitwise_exact']} slabs={res['live_cow_slabs_after']}"
        )
        return res
    finally:
        stop_server(proc, log_f)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, default=8192)
    ap.add_argument("--out", default=os.path.join(ROOT, ".cache", "step_d_scientific_eval.json"))
    args = ap.parse_args()

    report = {"timestamp": time.strftime("%Y-%m-%dT%H:%M:%S%z"), "models": {}}

    for label, mdir, dtype in [
        ("Qwen2.5-0.5B-FP16", os.path.join(ROOT, ".cache/models/Qwen2.5-0.5B-Instruct"), "f16"),
        ("Qwen2.5-3B-Q4_0",   os.path.join(ROOT, ".cache/models/Qwen2.5-3B-Instruct"),   "q4_0"),
    ]:
        proc, log_f, health = start_server(args.port, mdir, dtype)
        try:
            print(f"\n>>> LIVE SERVER READY: {label} ({health['device']}, dtype={health['dtype']})")
            e1 = eval_1_five_tiers(args.port, label)
            e2 = eval_2_factorial_2x2(args.port, label)
            e3 = eval_3_sse_timeline(args.port, label)
            report["models"][label] = {"health": health, "eval1_five_tiers": e1, "eval2_2x2_ablation": e2, "eval3_sse_timeline": e3}
        finally:
            stop_server(proc, log_f)

    report["eval4_standalone_gguf"] = eval_4_standalone_gguf(args.port + 1)

    with open(args.out, "w") as f:
        json.dump(report, f, indent=2)
    print(f"\nSAVED FULL SCIENTIFIC REPORT -> {args.out}")


if __name__ == "__main__":
    main()
