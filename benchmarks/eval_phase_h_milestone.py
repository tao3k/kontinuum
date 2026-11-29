#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""
Phase H Milestone Scientific Evaluation Suite:
  Exp H-A: H1 Occupancy-Optimal 0-ULP Metal Roofline (`T_wave(B)`, `B_ridge`, B16/B8 cliff check).
  Exp H-B: 24-Req Agent Workflow 4-Way Honest Ablation (`C0_baseline`, `C3_prompt_only_w4`,
           `C4_lineage_w4`, `C4_lineage_w6`) vs quiet-host `mlx-lm 0.32.2` cached & spec baselines.
  Exp H-C: 12-Agent x 3-Repo Concurrent Swarm (`w0_lineage`, `w4_prompt_only`, `w4_lineage_pool`,
           `ridge_cap`) + Mid-Wave Cancel/Timeout Fault Isolation Gate.
  Exp H-D: Live HTTP Cross-Tenant Isolation Gate + `DELETE /v1/sessions` Pool Zeroing +
           Zero-Overlap Prose Non-Regression Gate.
"""
import argparse
import concurrent.futures
import json
import os
import subprocess
import sys
import time
import urllib.error

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "benchmarks"))
import eval_step_d_scientific as sd

NATIVE_SERVE = os.path.join(ROOT, ".gerbil", "bin", "kontinuum-serve")
if os.path.exists(NATIVE_SERVE):
    sd.SERVE_BIN = NATIVE_SERVE

MLX_REF = {
    "Qwen2.5-0.5B-F16": {"cached_s": 33.35, "cache_spec_w4_s": 19.91, "exact": "24/24"},
    "Qwen2.5-3B-Q4_0": {"cached_s": 48.81, "cache_spec_w4_s": 38.09, "exact": "21/24"},
}

PHASE_G_CURVE_REF = {
    "Qwen2.5-0.5B-F16": {"B1": 7.53, "B4": 8.44, "B8": 9.01, "B16": 24.00, "B32": 27.90, "B60": 48.88},
    "Qwen2.5-3B-Q4_0": {"B1": 28.52, "B4": 29.93, "B8": 31.93, "B16": 71.33, "B32": 86.26, "B60": 139.04},
}


def host_uptime():
    try:
        return subprocess.check_output(["uptime"], text=True).strip()
    except Exception:
        return "unknown"


def run_exp_ha_roofline(port, label):
    print(f"\n================ EXP H-A: H1 OCCUPANCY-OPTIMAL METAL ROOFLINE ({label}) ================")
    m, _ = sd.http_json(port, "GET", "/metrics")
    ms = m.get("mode_selector", {})
    curve = ms.get("calibrated_t_wave_ms", {})
    b_ridge = ms.get("calibrated_b_ridge")
    b8 = float(curve.get("B8", 0.0))
    b16 = float(curve.get("B16", 0.0))
    b32 = float(curve.get("B32", 0.0))
    b60 = float(curve.get("B60", 0.0))
    cliff = round(b16 / max(1e-6, b8), 3) if b8 > 0 else 0.0
    ref = PHASE_G_CURVE_REF.get(label, {})
    b16_speedup = round(ref["B16"] / max(1e-6, b16), 3) if (ref.get("B16") and b16 > 0) else 0.0
    b32_speedup = round(ref["B32"] / max(1e-6, b32), 3) if (ref.get("B32") and b32 > 0) else 0.0
    b60_speedup = round(ref["B60"] / max(1e-6, b60), 3) if (ref.get("B60") and b60 > 0) else 0.0
    print(f"  Phase H T_wave(B): B1={curve.get('B1', 0):.2f} B4={curve.get('B4', 0):.2f} "
          f"B8={b8:.2f} B16={b16:.2f} B32={b32:.2f} B60={b60:.2f} ms | B_ridge={b_ridge}")
    print(f"  B16/B8 cliff ratio: {cliff:.2f}x (Phase G ref: {ref.get('B16', 0) / max(1e-6, ref.get('B8', 1)):.2f}x) | "
          f"H1 gain vs Phase G: B16={b16_speedup:.2f}x, B32={b32_speedup:.2f}x, B60={b60_speedup:.2f}x")
    return {
        "hw_curve_ms": curve,
        "hw_b_ridge": b_ridge,
        "b16_over_b8_ratio": cliff,
        "b16_speedup_vs_phase_g": b16_speedup,
        "b32_speedup_vs_phase_g": b32_speedup,
        "b60_speedup_vs_phase_g": b60_speedup,
        "live_cow_slabs": m.get("live_cow_slabs"),
    }


def run_exp_hb_agent_ablation(port, label):
    print(f"\n================ EXP H-B: 24-REQ AGENT WORKFLOW 4-WAY ABLATION ({label}) ================")
    tasks = sd.build_agent_workflow_requests()
    configs = [
        ("C0_baseline", True, 0, True),
        ("C3_prompt_only_w4", False, 4, True),
        ("C4_lineage_w4", False, 4, False),
        ("C4_lineage_w6", False, 6, False),
    ]
    ref_out, ref_hash = {}, {}
    out = {}
    for cname, dis_sh, sw, dis_lp in configs:
        sd.clear_sessions(port)
        m0, _ = sd.http_json(port, "GET", "/metrics")
        lats, t_pf, t_dc, t_cpu = [], 0.0, 0.0, 0.0
        out_ok, log_ok = 0, 0
        tot_draft, tot_acc, tot_pass, tot_gen = 0, 0, 0, 0
        prop_us_sum, prop_cnt = 0.0, 0
        t0 = time.perf_counter()
        for idx, (_, _, aid, root_id, nodes, suffix, max_toks) in enumerate(tasks):
            resp, dt = sd.http_json(port, "POST", "/v1/graph/execute", {
                "session_id": aid, "root_id": root_id, "nodes": nodes,
                "task_suffix": suffix, "max_tokens": max_toks, "tool_ttl_ms": 3600000,
                "disable_sharing": dis_sh, "speculative_w": sw,
                "disable_lineage_draft": dis_lp, "verify_logits_hash": True,
            })
            lats.append(dt)
            txt = sd.extract_text(resp)
            h = resp["kontinuum"]["logits_chain_fnv64"]
            km = resp["kontinuum"]
            tl = km.get("timeline", {})
            sp = km.get("speculative", {})
            t_pf += tl.get("prefill_ms", 0.0)
            t_dc += tl.get("decode_ms", 0.0)
            t_cpu += tl.get("cpu_sched_ms", 0.0)
            tot_draft += sp.get("drafted_tokens", 0)
            tot_acc += sp.get("accepted_tokens", 0)
            ngen = resp["usage"]["completion_tokens"]
            tot_pass += sp.get("verify_passes", ngen)
            tot_gen += ngen
            if sp.get("propose_avg_us", 0.0) > 0:
                prop_us_sum += sp["propose_avg_us"]
                prop_cnt += 1
            if cname == "C0_baseline":
                ref_out[idx] = txt
                ref_hash[idx] = h
                out_ok += 1
                log_ok += 1
            else:
                if txt == ref_out[idx]:
                    out_ok += 1
                if h == ref_hash[idx]:
                    log_ok += 1
        wall_s = time.perf_counter() - t0
        m1, _ = sd.http_json(port, "GET", "/metrics")
        lp1 = m1.get("lineage_draft_pool", {})
        sd.clear_sessions(port)
        mp, _ = sd.http_json(port, "GET", "/metrics")
        d_uni = m1["gpu_active_union_ms_total"] - m0["gpu_active_union_ms_total"]
        d_win = m1["gpu_window_ms_total"] - m0["gpu_window_ms_total"]
        d_gap = m1["gpu_idle_gap_ms_total"] - m0["gpu_idle_gap_ms_total"]
        row = {
            "wall_s": round(wall_s, 3),
            "p95_ms": round(sd.pct(lats, 95), 1),
            "prefill_s": round(t_pf / 1000.0, 3),
            "decode_s": round(t_dc / 1000.0, 3),
            "cpu_sched_s": round(t_cpu / 1000.0, 3),
            "output_exact": f"{out_ok}/24",
            "logits_bitwise_exact": f"{log_ok}/24",
            "tokens_generated": tot_gen,
            "verify_passes": tot_pass,
            "mean_tau": round(tot_gen / max(1, tot_pass), 3),
            "accept_rate_pct": round(100.0 * tot_acc / max(1, tot_draft), 1) if tot_draft else 0.0,
            "propose_avg_us": round(prop_us_sum / max(1, prop_cnt), 2) if prop_cnt else 0.0,
            "lineage_pool_hits": lp1.get("hits", 0),
            "lineage_pool_appends": lp1.get("appends", 0),
            "lineage_pool_active": lp1.get("active_lineages", 0),
            "gpu_union_s": round(d_uni / 1000.0, 3),
            "gpu_gap_s": round(d_gap / 1000.0, 3),
            "gpu_cmd_time_coverage_pct": round(100.0 * d_uni / max(1e-6, d_win), 1),
            "peak_cow_slabs": m1["peak_cow_slabs"],
            "live_cow_slabs_after": mp["live_cow_slabs"],
            "rss_mb": round(m1["rss_kb"] / 1024.0, 1),
            "decoding_mode": "greedy",
        }
        out[cname] = row
        print(f"  {cname:18s} | wall={row['wall_s']:6.2f}s p95={row['p95_ms']:6.1f}ms "
              f"dc={row['decode_s']:5.2f}s pass={row['verify_passes']:4d} tau={row['mean_tau']:.2f} "
              f"lp_hits={row['lineage_pool_hits']:3d} out={row['output_exact']} log={row['logits_bitwise_exact']} "
              f"rss={row['rss_mb']:.0f}MB live={row['live_cow_slabs_after']}")
    t_c0 = out["C0_baseline"]["wall_s"]
    t_c3 = out["C3_prompt_only_w4"]["wall_s"]
    t_c4_4 = out["C4_lineage_w4"]["wall_s"]
    t_c4_6 = out["C4_lineage_w6"]["wall_s"]
    mlx = MLX_REF.get(label, {})
    out["summary"] = {
        "speedup_c3_vs_c0": round(t_c0 / max(1e-6, t_c3), 3),
        "speedup_c4_w4_vs_c0": round(t_c0 / max(1e-6, t_c4_4), 3),
        "speedup_c4_w6_vs_c0": round(t_c0 / max(1e-6, t_c4_6), 3),
        "speedup_c4_w4_vs_c3": round(t_c3 / max(1e-6, t_c4_4), 3),
        "speedup_c4_w6_vs_c3": round(t_c3 / max(1e-6, t_c4_6), 3),
        "speedup_c4_w4_vs_mlx_cached": round(mlx["cached_s"] / max(1e-6, t_c4_4), 3) if mlx else None,
        "speedup_c4_w6_vs_mlx_cached": round(mlx["cached_s"] / max(1e-6, t_c4_6), 3) if mlx else None,
        "speedup_c4_w4_vs_mlx_spec_w4": round(mlx["cache_spec_w4_s"] / max(1e-6, t_c4_4), 3) if mlx else None,
        "speedup_c4_w6_vs_mlx_spec_w4": round(mlx["cache_spec_w4_s"] / max(1e-6, t_c4_6), 3) if mlx else None,
        "mlx_ref": mlx,
    }
    print(f"  >> vs C0: C3={out['summary']['speedup_c3_vs_c0']}x | "
          f"C4(w4)={out['summary']['speedup_c4_w4_vs_c0']}x | C4(w6)={out['summary']['speedup_c4_w6_vs_c0']}x")
    if mlx:
        print(f"  >> vs mlx_cache_spec_w4 ({mlx['cache_spec_w4_s']}s, {mlx['exact']}): "
              f"C3={round(mlx['cache_spec_w4_s']/t_c3, 3)}x | "
              f"C4(w4)={out['summary']['speedup_c4_w4_vs_mlx_spec_w4']}x | "
              f"C4(w6)={out['summary']['speedup_c4_w6_vs_mlx_spec_w4']}x")
    return out


def run_exp_hc_concurrent_swarm(port, label):
    print(f"\n================ EXP H-C: 12-AGENT x 3-REPO CONCURRENT SWARM ({label}) ================")
    tasks = sd.build_agent_workflow_requests()
    turn1, turn2 = tasks[:12], tasks[12:]
    scrambled_t2 = [turn2[ri * 4 + ai] for ai in range(4) for ri in range(3)]

    # 1. Serial uncached w=0 ground truth
    sd.clear_sessions(port)
    ref_out, ref_hash = {}, {}
    t_ser0 = time.perf_counter()
    for _, _, aid, root_id, nodes, suffix, max_toks in scrambled_t2:
        resp, _ = sd.http_json(port, "POST", "/v1/graph/execute", {
            "session_id": aid, "root_id": root_id, "nodes": nodes,
            "task_suffix": suffix, "max_tokens": max_toks, "tool_ttl_ms": 3600000,
            "disable_sharing": True, "speculative_w": 0, "verify_logits_hash": True,
        })
        ref_out[aid] = sd.extract_text(resp)
        ref_hash[aid] = resp["kontinuum"]["logits_chain_fnv64"]
    serial_ms = (time.perf_counter() - t_ser0) * 1000.0

    results = {"serial_uncached_w0_ms": round(serial_ms, 1)}
    modes = [
        ("concurrent_w0_lineage", {"speculative_w": 0, "disable_lineage_draft": True}),
        ("concurrent_w4_prompt_only", {"speculative_w": 4, "disable_lineage_draft": True}),
        ("concurrent_w2_lineage_pool", {"speculative_w": 2, "disable_lineage_draft": False}),
        ("concurrent_w4_lineage_pool", {"speculative_w": 4, "disable_lineage_draft": False}),
        ("concurrent_ridge_cap", {"execution_mode": "ridge_cap", "disable_lineage_draft": False}),
    ]
    # ABBA interleaved schedule eliminates any monotonic host-load drift across modes!
    order = modes + list(reversed(modes))
    samples = {m[0]: [] for m in modes}
    last_meta = {}
    for run_idx, (mode_name, extra_opts) in enumerate(order):
        sd.clear_sessions(port)
        # Warm shared Turn-1 repo spines (realistic Turn-1 -> Turn-2 agent workflow)
        for _, _, aid, root_id, nodes, suffix, max_toks in turn1:
            sd.http_json(port, "POST", "/v1/graph/execute", {
                "session_id": aid, "root_id": root_id, "nodes": nodes,
                "task_suffix": suffix, "max_tokens": max_toks, "tool_ttl_ms": 3600000,
                "disable_sharing": False, "speculative_w": 0,
                "disable_lineage_draft": extra_opts["disable_lineage_draft"],
            })

        m0, _ = sd.http_json(port, "GET", "/metrics")
        t0 = time.perf_counter()

        def fire_t2(item):
            _, _, aid, root_id, nodes, suffix, max_toks = item
            payload = {
                "session_id": aid, "root_id": root_id, "nodes": nodes,
                "task_suffix": suffix, "max_tokens": max_toks, "tool_ttl_ms": 3600000,
                "disable_sharing": False, "verify_logits_hash": True,
            }
            payload.update(extra_opts)
            resp, dt = sd.http_json(port, "POST", "/v1/graph/execute", payload)
            km = resp["kontinuum"]
            sp = km.get("speculative", {})
            ngen = resp["usage"]["completion_tokens"]
            return (aid, sd.extract_text(resp), km["logits_chain_fnv64"], dt,
                    ngen, sp.get("verify_passes", ngen))

        out_ok, log_ok, lats, tot_gen, tot_passes = 0, 0, [], 0, 0
        with concurrent.futures.ThreadPoolExecutor(max_workers=12) as ex:
            for aid, txt, h, dt, ngen, npass in ex.map(fire_t2, scrambled_t2):
                lats.append(dt)
                tot_gen += ngen
                tot_passes += npass
                if txt == ref_out[aid]:
                    out_ok += 1
                if h == ref_hash[aid]:
                    log_ok += 1
        wall_ms = (time.perf_counter() - t0) * 1000.0
        m1, _ = sd.http_json(port, "GET", "/metrics")
        lp1 = m1.get("lineage_draft_pool", {})
        sd.clear_sessions(port)
        mp, _ = sd.http_json(port, "GET", "/metrics")
        samples[mode_name].append((wall_ms, sd.pct(lats, 95)))
        last_meta[mode_name] = {
            "mean_tau": round(tot_gen / max(1, tot_passes), 3),
            "verify_passes": tot_passes,
            "output_exact": f"{out_ok}/12",
            "logits_bitwise_exact": f"{log_ok}/12",
            "coalesced_spec_waves": m1["coalesced_spec_waves"] - m0["coalesced_spec_waves"],
            "lineage_pool_hits": lp1.get("hits", 0) - m0.get("lineage_draft_pool", {}).get("hits", 0),
            "lineage_kv_bytes_saved": m1["lineage_kv_bytes_saved"] - m0["lineage_kv_bytes_saved"],
            "peak_cow_slabs": m1["peak_cow_slabs"],
            "live_cow_slabs_after": mp["live_cow_slabs"],
            "rss_mb": round(m1["rss_kb"] / 1024.0, 1),
        }

    for mode_name, _ in modes:
        ws = [s[0] for s in samples[mode_name]]
        ps = [s[1] for s in samples[mode_name]]
        wall_ms = sum(ws) / len(ws)
        row = {
            "wall_ms": round(wall_ms, 1),
            "wall_trials_ms": [round(x, 1) for x in ws],
            "p95_ms": round(sum(ps) / len(ps), 1),
            "speedup_vs_serial_uncached": round(serial_ms / max(1e-6, wall_ms), 3),
        }
        row.update(last_meta[mode_name])
        results[mode_name] = row
        print(f"  {mode_name:28s} | wall={row['wall_ms']:7.1f}ms {row['wall_trials_ms']} ({row['speedup_vs_serial_uncached']:4.2f}x) "
              f"tau={row['mean_tau']:.2f} pass={row['verify_passes']:3d} lp_hits={row['lineage_pool_hits']:3d} "
              f"out={row['output_exact']} log={row['logits_bitwise_exact']} live={row['live_cow_slabs_after']}")

    w0_ms = results["concurrent_w0_lineage"]["wall_ms"]
    results["w4_prompt_only_vs_w0"] = round(w0_ms / max(1e-6, results["concurrent_w4_prompt_only"]["wall_ms"]), 3)
    results["w2_lineage_pool_vs_w0"] = round(w0_ms / max(1e-6, results["concurrent_w2_lineage_pool"]["wall_ms"]), 3)
    results["w4_lineage_pool_vs_w0"] = round(w0_ms / max(1e-6, results["concurrent_w4_lineage_pool"]["wall_ms"]), 3)
    results["ridge_cap_vs_w0"] = round(w0_ms / max(1e-6, results["concurrent_ridge_cap"]["wall_ms"]), 3)
    print(f"  >> ABBA Concurrent speedup vs w=0 Lineage: prompt-only w=4={results['w4_prompt_only_vs_w0']}x | "
          f"H1+H2 w=2={results['w2_lineage_pool_vs_w0']}x | H1+H2 w=4={results['w4_lineage_pool_vs_w0']}x | "
          f"ridge_cap={results['ridge_cap_vs_w0']}x")

    # 2. Mid-wave timeout/cancel fault isolation check under H1+H2
    sd.clear_sessions(port)
    for _, _, aid, root_id, nodes, suffix, _ in turn1:
        sd.http_json(port, "POST", "/v1/graph/execute", {
            "session_id": aid, "root_id": root_id, "nodes": nodes,
            "task_suffix": suffix, "max_tokens": 16, "tool_ttl_ms": 3600000,
            "disable_sharing": False, "speculative_w": 0,
        })
    to_ms = 60 if "0.5B" in label else 150

    def fire_fault(pair):
        idx, item = pair
        _, _, aid, root_id, nodes, suffix, max_toks = item
        body = {
            "session_id": aid, "root_id": root_id, "nodes": nodes,
            "task_suffix": suffix, "max_tokens": max_toks, "tool_ttl_ms": 3600000,
            "disable_sharing": False, "speculative_w": 4, "verify_logits_hash": True,
        }
        if idx in (2, 7):
            body["timeout_ms"] = to_ms
        try:
            resp, _ = sd.http_json(port, "POST", "/v1/graph/execute", body)
            return (idx, aid, "ok", sd.extract_text(resp), resp["kontinuum"]["logits_chain_fnv64"],
                    resp["choices"][0]["finish_reason"])
        except urllib.error.HTTPError as e:
            return (idx, aid, f"http_{e.code}", "", "", "timeout")

    surv_ok, surv_log, timed_out = 0, 0, 0
    with concurrent.futures.ThreadPoolExecutor(max_workers=12) as ex:
        for idx, aid, st, txt, h, reason in ex.map(fire_fault, list(enumerate(scrambled_t2))):
            if idx in (2, 7):
                if reason == "timeout" or st != "ok":
                    timed_out += 1
            else:
                if st == "ok" and txt == ref_out[aid]:
                    surv_ok += 1
                if st == "ok" and h == ref_hash[aid]:
                    surv_log += 1
    sd.clear_sessions(port)
    mp_f, _ = sd.http_json(port, "GET", "/metrics")
    results["mid_wave_fault_isolation"] = {
        "victims_timed_out": timed_out,
        "survivors_output_exact": f"{surv_ok}/10",
        "survivors_logits_exact": f"{surv_log}/10",
        "live_cow_slabs_after": mp_f["live_cow_slabs"],
        "pool_active_after_clear": mp_f["lineage_draft_pool"]["active_lineages"],
    }
    print(f"  >> Mid-wave fault isolation: victims_timed_out={timed_out}/2 | "
          f"survivors out={surv_ok}/10 log={surv_log}/10 | live={mp_f['live_cow_slabs']}")
    return results


def run_exp_hd_security_and_nonregression(port, label):
    print(f"\n================ EXP H-D: TENANT ISOLATION & PROSE NON-REGRESSION ({label}) ================")
    sd.clear_sessions(port)
    tasks = sd.build_agent_workflow_requests()
    sample_t = tasks[:4]

    # 1. Warm Tenant A (4 structured tasks under original org root)
    for _, _, aid, root_id, nodes, suffix, max_toks in sample_t:
        sd.http_json(port, "POST", "/v1/graph/execute", {
            "session_id": f"ta_{aid}", "root_id": root_id, "nodes": nodes,
            "task_suffix": suffix, "max_tokens": max_toks, "tool_ttl_ms": 3600000,
            "disable_sharing": False, "speculative_w": 4, "verify_logits_hash": True,
        })
    m_after_a, _ = sd.http_json(port, "GET", "/metrics")
    lp_a = m_after_a["lineage_draft_pool"]

    # 2. Tenant B with distinct Stratum-0 root node -> MUST get 0 pool hits on first request!
    _, _, aid0, root_id0, nodes0, suffix0, max_toks0 = sample_t[0]
    tenant_b_nodes = json.loads(json.dumps(nodes0))
    tenant_b_nodes[0]["payload"]["tenant"] = "tenant_beta_strictly_isolated_9999"

    # Reference C0 for Tenant B
    rb_ref, _ = sd.http_json(port, "POST", "/v1/graph/execute", {
        "session_id": "tb_ref", "root_id": root_id0, "nodes": tenant_b_nodes,
        "task_suffix": suffix0, "max_tokens": max_toks0, "tool_ttl_ms": 1,
        "disable_sharing": True, "speculative_w": 0, "verify_logits_hash": True,
    })
    m_pre_b, _ = sd.http_json(port, "GET", "/metrics")
    rb_spec, _ = sd.http_json(port, "POST", "/v1/graph/execute", {
        "session_id": "tb_live", "root_id": root_id0, "nodes": tenant_b_nodes,
        "task_suffix": suffix0, "max_tokens": max_toks0, "tool_ttl_ms": 3600000,
        "disable_sharing": False, "speculative_w": 4, "verify_logits_hash": True,
    })
    m_post_b, _ = sd.http_json(port, "GET", "/metrics")
    b_hits_delta = m_post_b["lineage_draft_pool"]["hits"] - m_pre_b["lineage_draft_pool"]["hits"]
    b_exact = (sd.extract_text(rb_spec) == sd.extract_text(rb_ref) and
               rb_spec["kontinuum"]["logits_chain_fnv64"] == rb_ref["kontinuum"]["logits_chain_fnv64"])

    # 3. `disable_sharing=True` on Tenant A -> MUST get 0 pool hits AND 0 pool appends!
    m_pre_ds, _ = sd.http_json(port, "GET", "/metrics")
    sd.http_json(port, "POST", "/v1/graph/execute", {
        "session_id": "ta_dis", "root_id": root_id0, "nodes": nodes0,
        "task_suffix": suffix0, "max_tokens": 32, "tool_ttl_ms": 1,
        "disable_sharing": True, "speculative_w": 4, "verify_logits_hash": True,
    })
    m_post_ds, _ = sd.http_json(port, "GET", "/metrics")
    ds_hits_delta = m_post_ds["lineage_draft_pool"]["hits"] - m_pre_ds["lineage_draft_pool"]["hits"]
    ds_appends_delta = m_post_ds["lineage_draft_pool"]["appends"] - m_pre_ds["lineage_draft_pool"]["appends"]

    # 4. `DELETE /v1/sessions` MUST zero lineage pool & slabs!
    sd.clear_sessions(port)
    m_clr, _ = sd.http_json(port, "GET", "/metrics")
    lp_clr = m_clr["lineage_draft_pool"]

    # 5. Zero-overlap prose non-regression gate (w=0 vs w=4 with LineagePool enabled)
    prose_prompts = [
        "Explain in clear original prose how alpine glaciers carve U-shaped valleys over millennia:",
        "Describe in vivid natural language how bioluminescent deep-sea squid communicate in darkness:",
        "Write an original short paragraph on how medieval luthiers seasoned spruce soundboards:",
        "Describe how seasonal monsoon winds reverse ocean currents across the Arabian Sea:",
    ]
    prose_ref, prose_h = {}, {}
    t_pw0 = time.perf_counter()
    for i, pr in enumerate(prose_prompts):
        r0, _ = sd.http_json(port, "POST", "/v1/graph/execute", {
            "session_id": f"prose0_{i}", "root_id": root_id0, "nodes": nodes0,
            "task_suffix": "\n" + pr + "\n", "max_tokens": 48, "tool_ttl_ms": 3600000,
            "disable_sharing": False, "speculative_w": 0, "verify_logits_hash": True,
        })
        prose_ref[i] = sd.extract_text(r0)
        prose_h[i] = r0["kontinuum"]["logits_chain_fnv64"]
    prose_w0_ms = (time.perf_counter() - t_pw0) * 1000.0

    sd.clear_sessions(port)
    # Warm spines once for prose w=0 vs w=4 apples-to-apples
    prose_out_ok, prose_log_ok, prop_us = 0, 0, []
    t_pw4 = time.perf_counter()
    for i, pr in enumerate(prose_prompts):
        r4, _ = sd.http_json(port, "POST", "/v1/graph/execute", {
            "session_id": f"prose4_{i}", "root_id": root_id0, "nodes": nodes0,
            "task_suffix": "\n" + pr + "\n", "max_tokens": 48, "tool_ttl_ms": 3600000,
            "disable_sharing": False, "speculative_w": 4, "verify_logits_hash": True,
        })
        if sd.extract_text(r4) == prose_ref[i]:
            prose_out_ok += 1
        if r4["kontinuum"]["logits_chain_fnv64"] == prose_h[i]:
            prose_log_ok += 1
        sp = r4["kontinuum"].get("speculative", {})
        if sp.get("propose_avg_us", 0.0) > 0:
            prop_us.append(sp["propose_avg_us"])
    prose_w4_ms = (time.perf_counter() - t_pw4) * 1000.0
    sd.clear_sessions(port)
    m_end, _ = sd.http_json(port, "GET", "/metrics")

    res = {
        "tenant_a_pool_hits": lp_a["hits"],
        "tenant_a_pool_appends": lp_a["appends"],
        "tenant_b_cross_tenant_hits": b_hits_delta,
        "tenant_b_0ulp_exact": b_exact,
        "disable_sharing_pool_hits": ds_hits_delta,
        "disable_sharing_pool_appends": ds_appends_delta,
        "clear_sessions_pool_zeroed": (lp_clr["hits"] == 0 and lp_clr["appends"] == 0 and
                                       lp_clr["active_lineages"] == 0 and m_clr["live_cow_slabs"] == 0),
        "prose_w0_ms": round(prose_w0_ms, 1),
        "prose_w4_ms": round(prose_w4_ms, 1),
        "prose_w4_over_w0_ratio": round(prose_w4_ms / max(1e-6, prose_w0_ms), 3),
        "prose_output_exact": f"{prose_out_ok}/4",
        "prose_logits_exact": f"{prose_log_ok}/4",
        "prose_propose_avg_us": round(sum(prop_us) / max(1, len(prop_us)), 2) if prop_us else 0.0,
        "live_cow_slabs_after": m_end["live_cow_slabs"],
    }
    print(f"  Tenant A pool hits={res['tenant_a_pool_hits']} | Tenant B cross-tenant hits={b_hits_delta} (exact={b_exact}) | "
          f"disable_sharing hits/appends={ds_hits_delta}/{ds_appends_delta} | clear_zeroed={res['clear_sessions_pool_zeroed']}")
    print(f"  Zero-overlap prose: w0={res['prose_w0_ms']}ms w4={res['prose_w4_ms']}ms "
          f"(ratio={res['prose_w4_over_w0_ratio']}x, propose={res['prose_propose_avg_us']}us, "
          f"exact={res['prose_output_exact']}/{res['prose_logits_exact']}, live={res['live_cow_slabs_after']})")
    assert b_hits_delta == 0, f"Cross-tenant draft leak detected: {b_hits_delta}"
    assert b_exact, "Tenant B 0-ULP mismatch"
    assert ds_hits_delta == 0 and ds_appends_delta == 0, "disable_sharing bypassed lineage pool!"
    assert res["clear_sessions_pool_zeroed"], "DELETE /v1/sessions did not zero lineage pool!"
    assert prose_out_ok == 4 and prose_log_ok == 4, "Zero-overlap prose 0-ULP mismatch"
    return res


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--model", choices=["0.5b", "3b", "both"], default="both")
    ap.add_argument("--only-roofline-swarm", action="store_true")
    ap.add_argument("--out", default=".cache/phase-h-milestone.json")
    args = ap.parse_args()

    models = []
    if args.model in ("0.5b", "both"):
        models.append(("Qwen2.5-0.5B-F16", ".cache/models/Qwen2.5-0.5B-Instruct", "f16", "auto", 18480))
    if args.model in ("3b", "both"):
        models.append(("Qwen2.5-3B-Q4_0", ".cache/models/Qwen2.5-3B-Instruct", "q4_0", "auto", 18481))

    report = {
        "hardware": "Apple M2 Pro (Metal 0-ULP)",
        "phase": "H",
        "uptime_start": host_uptime(),
    }
    print(f"Host load before Phase H: {report['uptime_start']}")

    for label, mdir, dtype, fmt, port in models:
        if not os.path.exists(os.path.join(ROOT, mdir)):
            print(f"SKIP {label}: missing {mdir}")
            continue
        os.environ["KONTINUUM_MAX_BATCH"] = "16"
        os.environ["KONTINUUM_PREFILL_CHUNK"] = "64"
        proc, log_f, _ = sd.start_server(port, os.path.join(ROOT, mdir), dtype, fmt=fmt, arena_blocks=2048)
        try:
            if args.only_roofline_swarm:
                report[label] = {
                    "exp_ha_roofline": run_exp_ha_roofline(port, label),
                    "exp_hc_concurrent_swarm": run_exp_hc_concurrent_swarm(port, label),
                }
            else:
                report[label] = {
                    "exp_ha_roofline": run_exp_ha_roofline(port, label),
                    "exp_hb_agent_ablation": run_exp_hb_agent_ablation(port, label),
                    "exp_hc_concurrent_swarm": run_exp_hc_concurrent_swarm(port, label),
                    "exp_hd_security_nonregression": run_exp_hd_security_and_nonregression(port, label),
                }
        finally:
            sd.stop_server(proc, log_f)

    report["uptime_end"] = host_uptime()
    out_path = os.path.join(ROOT, args.out)
    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    with open(out_path, "w") as f:
        json.dump(report, f, indent=2)
    print(f"\nHost load after Phase H: {report['uptime_end']}")
    print(f"Saved Phase H Milestone Report to {out_path}")


if __name__ == "__main__":
    main()
