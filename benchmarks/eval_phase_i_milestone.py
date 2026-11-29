#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""
Phase I Milestone Scientific Evaluation Suite:
  Exp I-A: I1 Prefill 0-ULP Occupancy Dispatch & Startup Hardware Roofline (`T_wave(B)`, `B_ridge`).
  Exp I-B: 24-Req Multi-Agent Workflow 6-Way Honest Ablation (`C0`, `C3_prompt_only_w4`,
           `C4_lineage_w6`, `C4_lineage_w10`, `C4_lineage_w15`, `Phase_I_Auto`) + O(1)
           cached history `propose_avg_us` check vs quiet-host `mlx-lm 0.32.2`.
  Exp I-C: ABBA-Interleaved 12-Agent x 3-Repo Concurrent Swarm (`w0`, `w2_lineage`,
           `w4_lineage`, `Phase_I_Auto`) verifying automatic per-model optimality.
  Exp I-D: Adversarial Zero-Overlap Prose + Warm-Pool Shallow-Bigram Overdraft Gate
           comparing `w=0` vs naive `w=15` vs confidence-gated `Phase_I_Auto`.
"""
import argparse
import concurrent.futures
import json
import os
import subprocess
import sys
import time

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


def host_uptime():
    try:
        return subprocess.check_output(["uptime"], text=True).strip()
    except Exception:
        return "unknown"


def run_exp_ia_roofline(port, label):
    print(f"\n================ EXP I-A: STARTUP HARDWARE ROOFLINE ({label}) ================")
    m, _ = sd.http_json(port, "GET", "/metrics")
    ms = m.get("mode_selector", {})
    curve = ms.get("calibrated_t_wave_ms", {})
    b_ridge = ms.get("calibrated_b_ridge")
    kv_slope = ms.get("calibrated_kv_ms_per_k", 0.0)
    print(f"  T_wave(B): B1={curve.get('B1',0):.2f} B4={curve.get('B4',0):.2f} "
          f"B8={curve.get('B8',0):.2f} B16={curve.get('B16',0):.2f} "
          f"B32={curve.get('B32',0):.2f} B60={curve.get('B60',0):.2f} ms | "
          f"B_ridge={b_ridge} | kv_ms/1K={kv_slope:.2f} | live={m.get('live_cow_slabs')}")
    return {
        "calibrated_t_wave_ms": curve,
        "calibrated_b_ridge": b_ridge,
        "calibrated_kv_ms_per_k": round(kv_slope, 3),
        "live_cow_slabs": m.get("live_cow_slabs"),
    }


def run_exp_ib_workflow(port, label):
    print(f"\n================ EXP I-B: 24-REQ AGENT WORKFLOW 6-WAY ABLATION ({label}) ================")
    tasks = sd.build_agent_workflow_requests()
    configs = [
        ("C0_baseline", {"disable_sharing": True, "speculative_w": 0, "disable_lineage_draft": True}),
        ("C3_prompt_only_w4", {"disable_sharing": False, "speculative_w": 4, "disable_lineage_draft": True}),
        ("C4_lineage_w6", {"disable_sharing": False, "speculative_w": 6, "disable_lineage_draft": False}),
        ("C4_lineage_w10", {"disable_sharing": False, "speculative_w": 10, "disable_lineage_draft": False}),
        ("C4_lineage_w15", {"disable_sharing": False, "speculative_w": 15, "disable_lineage_draft": False}),
        ("Phase_I_Auto", {"disable_sharing": False, "execution_mode": "auto", "disable_lineage_draft": False}),
    ]
    ref_out, ref_hash = {}, {}
    out = {}
    for cname, opts in configs:
        sd.clear_sessions(port)
        m0, _ = sd.http_json(port, "GET", "/metrics")
        lats, t_pf, t_dc, t_cpu = [], 0.0, 0.0, 0.0
        out_ok, log_ok = 0, 0
        tot_draft, tot_acc, tot_pass, tot_gen = 0, 0, 0, 0
        prop_us_sum, prop_cnt = 0.0, 0
        t0 = time.perf_counter()
        for idx, (_, _, aid, root_id, nodes, suffix, max_toks) in enumerate(tasks):
            body = {
                "session_id": aid, "root_id": root_id, "nodes": nodes,
                "task_suffix": suffix, "max_tokens": max_toks, "tool_ttl_ms": 3600000,
                "verify_logits_hash": True,
            }
            body.update(opts)
            resp, dt = sd.http_json(port, "POST", "/v1/graph/execute", body)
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
            "gpu_union_s": round(d_uni / 1000.0, 3),
            "gpu_cmd_time_coverage_pct": round(100.0 * d_uni / max(1e-6, d_win), 1),
            "peak_cow_slabs": m1["peak_cow_slabs"],
            "live_cow_slabs_after": mp["live_cow_slabs"],
            "rss_mb": round(m1["rss_kb"] / 1024.0, 1),
            "decoding_mode": "greedy",
        }
        out[cname] = row
        print(f"  {cname:18s} | wall={row['wall_s']:6.2f}s pf={row['prefill_s']:5.2f}s dc={row['decode_s']:5.2f}s "
              f"p95={row['p95_ms']:6.1f}ms pass={row['verify_passes']:4d} tau={row['mean_tau']:.2f} "
              f"prop={row['propose_avg_us']:4.1f}us out={row['output_exact']} log={row['logits_bitwise_exact']} live={row['live_cow_slabs_after']}")
        assert out_ok == 24 and log_ok == 24, f"{cname} failed 0-ULP parity!"
        assert mp["live_cow_slabs"] == 0, f"{cname} leaked slabs!"
    t_c0 = out["C0_baseline"]["wall_s"]
    t_auto = out["Phase_I_Auto"]["wall_s"]
    mlx = MLX_REF.get(label, {})
    out["summary"] = {
        "speedup_auto_vs_c0": round(t_c0 / max(1e-6, t_auto), 3),
        "speedup_auto_vs_w6": round(out["C4_lineage_w6"]["wall_s"] / max(1e-6, t_auto), 3),
        "speedup_auto_vs_mlx_cached": round(mlx["cached_s"] / max(1e-6, t_auto), 3) if mlx else None,
        "speedup_auto_vs_mlx_spec_w4": round(mlx["cache_spec_w4_s"] / max(1e-6, t_auto), 3) if mlx else None,
    }
    print(f"  >> Phase_I_Auto vs C0={out['summary']['speedup_auto_vs_c0']}x | vs w6={out['summary']['speedup_auto_vs_w6']}x | "
          f"vs mlx_spec_w4={out['summary']['speedup_auto_vs_mlx_spec_w4']}x | vs mlx_cached={out['summary']['speedup_auto_vs_mlx_cached']}x")
    return out


def run_exp_ic_abba_swarm(port, label):
    print(f"\n================ EXP I-C: ABBA 12-AGENT x 3-REPO CONCURRENT SWARM ({label}) ================")
    tasks = sd.build_agent_workflow_requests()
    turn1, turn2 = tasks[:12], tasks[12:]
    scrambled_t2 = [turn2[ri * 4 + ai] for ai in range(4) for ri in range(3)]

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

    modes = [
        ("concurrent_w0_lineage", {"speculative_w": 0, "disable_lineage_draft": True}),
        ("concurrent_w2_lineage", {"speculative_w": 2, "disable_lineage_draft": False}),
        ("concurrent_w4_lineage", {"speculative_w": 4, "disable_lineage_draft": False}),
        ("concurrent_phase_i_auto", {"execution_mode": "auto", "disable_lineage_draft": False}),
    ]
    order = modes + list(reversed(modes))
    samples = {m[0]: [] for m in modes}
    last_meta = {}
    for mode_name, extra_opts in order:
        sd.clear_sessions(port)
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
        sd.clear_sessions(port)
        mp, _ = sd.http_json(port, "GET", "/metrics")
        assert out_ok == 12 and log_ok == 12, f"{mode_name} failed 0-ULP!"
        assert mp["live_cow_slabs"] == 0, f"{mode_name} leaked slabs!"
        samples[mode_name].append((wall_ms, sd.pct(lats, 95)))
        last_meta[mode_name] = {
            "mean_tau": round(tot_gen / max(1, tot_passes), 3),
            "verify_passes": tot_passes,
            "output_exact": f"{out_ok}/12",
            "logits_bitwise_exact": f"{log_ok}/12",
            "gpu_union_ms": round(m1["gpu_active_union_ms_total"] - m0["gpu_active_union_ms_total"], 1),
            "hetero_waves": m1["mode_selector"]["hetero_waves"] - m0["mode_selector"]["hetero_waves"],
            "live_cow_slabs_after": mp["live_cow_slabs"],
        }

    results = {"serial_uncached_w0_ms": round(serial_ms, 1)}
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
        print(f"  {mode_name:24s} | wall={row['wall_ms']:7.1f}ms {row['wall_trials_ms']} ({row['speedup_vs_serial_uncached']:4.2f}x) "
              f"tau={row['mean_tau']:.2f} pass={row['verify_passes']:3d} hetero={row['hetero_waves']:2d} "
              f"out={row['output_exact']} log={row['logits_bitwise_exact']} live={row['live_cow_slabs_after']}")
    w0 = results["concurrent_w0_lineage"]["wall_ms"]
    results["auto_vs_w0"] = round(w0 / max(1e-6, results["concurrent_phase_i_auto"]["wall_ms"]), 3)
    results["w2_vs_w0"] = round(w0 / max(1e-6, results["concurrent_w2_lineage"]["wall_ms"]), 3)
    results["w4_vs_w0"] = round(w0 / max(1e-6, results["concurrent_w4_lineage"]["wall_ms"]), 3)
    print(f"  >> ABBA Concurrent vs w0: w2={results['w2_vs_w0']}x | w4={results['w4_vs_w0']}x | Phase_I_Auto={results['auto_vs_w0']}x")
    return results


def run_exp_id_adversarial_prose(port, label):
    print(f"\n================ EXP I-D: ADVERSARIAL PROSE & SHALLOW-BIGRAM OVERDRAFT GATE ({label}) ================")
    tasks = sd.build_agent_workflow_requests()
    _, _, _, root_id0, nodes0, _, _ = tasks[0]
    prose_prompts = [
        "Explain in vivid original literary prose how alpine glaciers carve U-shaped valleys over millennia:",
        "Describe in natural non-technical prose how bioluminescent deep-sea squid communicate in darkness:",
        "Write an original paragraph on how medieval luthiers seasoned spruce violin soundboards:",
        "Describe how seasonal monsoon winds reverse ocean currents across the Arabian Sea:",
    ]
    def warm_structured_pool_only():
        # Fresh clean pool warmed ONLY by structured code-review tasks (never prose outputs!).
        sd.clear_sessions(port)
        for _, _, aid, root_id, nodes, suffix, max_toks in tasks[:4]:
            sd.http_json(port, "POST", "/v1/graph/execute", {
                "session_id": f"warm_{aid}", "root_id": root_id, "nodes": nodes,
                "task_suffix": suffix, "max_tokens": max_toks, "tool_ttl_ms": 3600000,
                "disable_sharing": False, "speculative_w": 0,
            })

    ref_out, ref_h = {}, {}
    out = {}
    for pname, opts in [
        ("prose_w0", {"speculative_w": 0}),
        ("prose_naive_w15", {"speculative_w": 15}),
        ("prose_phase_i_auto", {"execution_mode": "auto"}),
    ]:
        warm_structured_pool_only()
        t0 = time.perf_counter()
        ok_o, ok_l, tot_draft, tot_acc, tot_pass = 0, 0, 0, 0, 0
        for i, pr in enumerate(prose_prompts):
            body = {
                "session_id": f"{pname}_{i}", "root_id": root_id0, "nodes": nodes0,
                "task_suffix": "\n" + pr + "\n", "max_tokens": 48, "tool_ttl_ms": 3600000,
                "disable_sharing": False, "verify_logits_hash": True,
            }
            body.update(opts)
            resp, _ = sd.http_json(port, "POST", "/v1/graph/execute", body)
            txt = sd.extract_text(resp)
            h = resp["kontinuum"]["logits_chain_fnv64"]
            sp = resp["kontinuum"].get("speculative", {})
            tot_draft += sp.get("drafted_tokens", 0)
            tot_acc += sp.get("accepted_tokens", 0)
            tot_pass += sp.get("verify_passes", resp["usage"]["completion_tokens"])
            if pname == "prose_w0":
                ref_out[i] = txt
                ref_h[i] = h
                ok_o += 1
                ok_l += 1
            else:
                if txt == ref_out[i]:
                    ok_o += 1
                if h == ref_h[i]:
                    ok_l += 1
        ms = (time.perf_counter() - t0) * 1000.0
        assert ok_o == 4 and ok_l == 4, f"{pname} failed 0-ULP!"
        out[pname] = {
            "wall_ms": round(ms, 1),
            "drafted_tokens": tot_draft,
            "accepted_tokens": tot_acc,
            "verify_passes": tot_pass,
            "output_exact": f"{ok_o}/4",
            "logits_exact": f"{ok_l}/4",
        }
        print(f"  {pname:20s} | wall={ms:7.1f}ms drafted={tot_draft:4d} accepted={tot_acc:3d} passes={tot_pass:3d} exact={ok_o}/4")
    sd.clear_sessions(port)
    mp, _ = sd.http_json(port, "GET", "/metrics")
    assert mp["live_cow_slabs"] == 0, "prose gate leaked slabs!"
    out["live_cow_slabs_after"] = mp["live_cow_slabs"]
    out["auto_over_w0_ratio"] = round(out["prose_phase_i_auto"]["wall_ms"] / max(1e-6, out["prose_w0"]["wall_ms"]), 3)
    out["naive_w15_over_w0_ratio"] = round(out["prose_naive_w15"]["wall_ms"] / max(1e-6, out["prose_w0"]["wall_ms"]), 3)
    print(f"  >> Zero-overlap prose ratios vs w0: naive_w15={out['naive_w15_over_w0_ratio']}x | Phase_I_Auto={out['auto_over_w0_ratio']}x (live=0)")
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--model", choices=["0.5b", "3b", "both"], default="both")
    ap.add_argument("--out", default=".cache/phase-i-milestone.json")
    args = ap.parse_args()

    models = []
    if args.model in ("0.5b", "both"):
        models.append(("Qwen2.5-0.5B-F16", ".cache/models/Qwen2.5-0.5B-Instruct", "f16", "auto", 18580))
    if args.model in ("3b", "both"):
        models.append(("Qwen2.5-3B-Q4_0", ".cache/models/Qwen2.5-3B-Instruct", "q4_0", "auto", 18581))

    report = {
        "hardware": "Apple M2 Pro (Metal 0-ULP)",
        "phase": "I",
        "uptime_start": host_uptime(),
    }
    print(f"Host load before Phase I: {report['uptime_start']}")
    for label, mdir, dtype, fmt, port in models:
        if not os.path.exists(os.path.join(ROOT, mdir)):
            continue
        os.environ["KONTINUUM_MAX_BATCH"] = "16"
        os.environ["KONTINUUM_PREFILL_CHUNK"] = "64"
        proc, logf, _ = sd.start_server(port, os.path.join(ROOT, mdir), dtype, fmt=fmt, arena_blocks=2048)
        try:
            report[label] = {
                "exp_ia_roofline": run_exp_ia_roofline(port, label),
                "exp_ib_workflow": run_exp_ib_workflow(port, label),
                "exp_ic_abba_swarm": run_exp_ic_abba_swarm(port, label),
                "exp_id_adversarial_prose": run_exp_id_adversarial_prose(port, label),
            }
        finally:
            sd.stop_server(proc, logf)
    report["uptime_end"] = host_uptime()
    out_path = os.path.join(ROOT, args.out)
    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    with open(out_path, "w") as f:
        json.dump(report, f, indent=2)
    print(f"\nHost load after Phase I: {report['uptime_end']}")
    print(f"Saved Phase I Milestone Report to {out_path}")


if __name__ == "__main__":
    main()
