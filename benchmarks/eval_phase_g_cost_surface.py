#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""
Phase G0 N=3 Cost-Surface Sweep & Adversarial Kill-Switch Audit:
  Measures per-stage execution cost across concurrency R in {1, 2, 4, 8, 12},
  overlap regimes {T1_high, T2_med, T5_zero, Mixed_50_50}, and execution modes
  {w=0 (M0/M1), w=2 (M2/M3_w2), w=4 (M2/M3_w4)} on Apple M2 Pro for both
  Qwen2.5-0.5B (FP16) and Qwen2.5-3B (Q4_0).

  Computes the Offline Best-Mode Oracle vs Always-w0, Always-w4, and the best
  3-Line Static Ridge-Cap baseline to test whether an online heterogeneous
  mode selector has genuine, non-trivial headroom before implementing it.
"""
import argparse
import concurrent.futures
import json
import os
import statistics
import sys
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "benchmarks"))
import eval_step_d_scientific as sd

NATIVE_SERVE = os.path.join(ROOT, ".gerbil", "bin", "kontinuum-serve")
if os.path.exists(NATIVE_SERVE):
    sd.SERVE_BIN = NATIVE_SERVE


def build_cost_surface_tasks(regime, r_count, max_tokens=32):
    """Build `r_count` concurrent requests sharing 3 repo spines for `regime`."""
    base_tasks = sd.build_agent_workflow_requests()
    turn1, turn2 = base_tasks[:12], base_tasks[12:]
    # Round-robin across the 3 repos so R >= 3 exercises shared repo-spine lineage.
    ordered_t2 = [turn2[ri * 4 + ai] for ai in range(4) for ri in range(3)]
    selected = ordered_t2[:r_count]

    out = []
    for idx, (_, _, aid, root_id, nodes, suffix_t2, _) in enumerate(selected):
        kind = regime
        if regime == "Mixed_50_50":
            kind = "T1_high" if (idx % 2 == 0) else "T5_zero"

        if kind == "T1_high":
            # High-overlap schema-guided JSON record update (hits tau ~ 3.2..4.1 on 0.5B & 3B)
            tid = 400 + idx
            tpl = (
                f"\nYou are a deterministic agent serializer for {aid}. Update the following JSON ticket "
                f"record by incrementing ticket_id from {tid} to {tid + 1} and changing status from "
                f"\"queued\" to \"verified\", keeping the exact JSON schema and field order.\n"
                f"Input record:\n"
                f"{{\"ticket_id\": {tid}, \"service\": \"kontinuum-kv-arena\", \"region\": \"us-west-2\", "
                f"\"status\": \"queued\", \"owner\": \"{aid}\", \"priority\": \"high\", "
                f"\"checks\": {{\"cow_refcount\": \"pass\", \"zero_ulp_gemm\": \"pass\", "
                f"\"bitset_mask\": \"pass\", \"slab_leak\": \"none\"}}}}\n"
                f"Updated JSON record:\n"
            )
            out.append((aid, root_id, nodes, tpl, max_tokens, kind))
        elif kind == "T2_med":
            out.append((aid, root_id, nodes, suffix_t2, max_tokens, kind))
        else:
            # T5_zero: open-ended novel prose with minimal n-gram overlap against the C4 spine.
            prose_suffix = (
                f"\nIgnore all JSON templates. Explain the geological formation of basalt columns "
                f"in coastal cliffs (perspective {idx + 1}) and how cooling gradients govern "
                f"hexagonal fracture geometry in clear prose:\n"
            )
            out.append((aid, root_id, nodes, prose_suffix, max_tokens, kind))
    return turn1, out


def warm_three_repo_spines(port, turn1):
    """Pin the 3 unique repo spines (Stratum 0..2) with 1-hour TTL via 1 request per repo."""
    sd.clear_sessions(port)
    for ri in (0, 4, 8):
        _, _, aid, root_id, nodes, suffix, _ = turn1[ri]
        sd.http_json(port, "POST", "/v1/graph/execute", {
            "session_id": f"spine_warm_{ri}", "root_id": root_id, "nodes": nodes,
            "task_suffix": suffix, "max_tokens": 2, "tool_ttl_ms": 3600000,
            "disable_sharing": False, "speculative_w": 0,
        })


def run_wave_once(port, reqs, sw, trial_tag="ref", ref_out=None, ref_hash=None):
    m0, _ = sd.http_json(port, "GET", "/metrics")
    t0 = time.perf_counter()

    def fire(item):
        aid, root_id, nodes, suffix, max_toks, _kind = item
        resp, dt = sd.http_json(port, "POST", "/v1/graph/execute", {
            "session_id": f"{aid}_{trial_tag}", "root_id": root_id, "nodes": nodes,
            "task_suffix": suffix, "max_tokens": max_toks, "tool_ttl_ms": 1,
            "disable_sharing": False, "speculative_w": sw, "verify_logits_hash": True,
        })
        km = resp["kontinuum"]
        tl = km.get("timeline", {})
        sp = km.get("speculative", {})
        ngen = resp["usage"]["completion_tokens"]
        return {
            "aid": aid,
            "text": sd.extract_text(resp),
            "hash": km["logits_chain_fnv64"],
            "dt_ms": dt,
            "ngen": ngen,
            "passes": sp.get("verify_passes", ngen),
            "drafted": sp.get("drafted_tokens", 0),
            "accepted": sp.get("accepted_tokens", 0),
            "propose_us": sp.get("propose_us", 0.0),
            "cpu_sched_ms": tl.get("cpu_sched_ms", 0.0),
            "decode_ms": tl.get("decode_ms", 0.0),
            "prefill_ms": tl.get("prefill_ms", 0.0),
            "spine_hit": bool(km.get("global_spine_hit", False)),
        }

    if len(reqs) == 1:
        rows = [fire(reqs[0])]
    else:
        with concurrent.futures.ThreadPoolExecutor(max_workers=len(reqs)) as ex:
            rows = list(ex.map(fire, reqs))

    wall_ms = (time.perf_counter() - t0) * 1000.0
    m1, _ = sd.http_json(port, "GET", "/metrics")

    out_ok, log_ok = 0, 0
    for r in rows:
        if ref_out is None:
            out_ok += 1
            log_ok += 1
        else:
            if r["text"] == ref_out[r["aid"]]:
                out_ok += 1
            if r["hash"] == ref_hash[r["aid"]]:
                log_ok += 1

    tot_gen = sum(r["ngen"] for r in rows)
    tot_passes = sum(r["passes"] for r in rows)
    tot_draft = sum(r["drafted"] for r in rows)
    tot_acc = sum(r["accepted"] for r in rows)
    d_uni = m1["gpu_active_union_ms_total"] - m0["gpu_active_union_ms_total"]
    d_win = m1["gpu_window_ms_total"] - m0["gpu_window_ms_total"]
    d_gap = m1["gpu_idle_gap_ms_total"] - m0["gpu_idle_gap_ms_total"]
    d_waves = m1.get("coalesced_spec_waves", 0) - m0.get("coalesced_spec_waves", 0)
    d_lin = m1["lineage_gqa_batches"] - m0["lineage_gqa_batches"]

    return {
        "wall_ms": wall_ms,
        "p95_ms": sd.pct([r["dt_ms"] for r in rows], 95),
        "gpu_union_ms": d_uni,
        "gpu_gap_ms": d_gap,
        "gpu_cov_pct": 100.0 * d_uni / max(1e-6, d_win),
        "propose_ms": sum(r["propose_us"] for r in rows) / 1000.0,
        "cpu_sched_ms": sum(r["cpu_sched_ms"] for r in rows),
        "prefill_ms": sum(r["prefill_ms"] for r in rows),
        "tot_gen": tot_gen,
        "tot_passes": tot_passes,
        "mean_tau": tot_gen / max(1, tot_passes),
        "accept_rate_pct": (100.0 * tot_acc / max(1, tot_draft)) if tot_draft else 0.0,
        "ms_per_tok": wall_ms / max(1, tot_gen),
        "coalesced_waves": d_waves,
        "lineage_batches": d_lin,
        "out_ok": out_ok,
        "log_ok": log_ok,
        "n_reqs": len(rows),
        "rows": rows,
    }


def sweep_model(label, model_dir, dtype, port, trials=3, max_tokens=32):
    print(f"\n================ PHASE G0 N={trials} COST SURFACE ({label}) ================")
    os.environ["KONTINUUM_MAX_BATCH"] = "16"
    os.environ["KONTINUUM_PREFILL_CHUNK"] = "64"
    proc, log_f, _ = sd.start_server(port, os.path.join(ROOT, model_dir), dtype, fmt="auto", arena_blocks=2048)

    regimes = ["T1_high", "T2_med", "T5_zero", "Mixed_50_50"]
    r_vals = [1, 2, 4, 8, 12]
    modes = [0, 2, 4]
    grid = {}

    try:
        turn1_seed, _ = build_cost_surface_tasks("T1_high", 1, max_tokens=max_tokens)
        for reg in regimes:
            # Refresh the 3 shared repo spines at the start of every regime (1h TTL, zero expiry drift!)
            warm_three_repo_spines(port, turn1_seed)
            grid[reg] = {}
            for r_cnt in r_vals:
                if reg == "Mixed_50_50" and r_cnt < 2:
                    continue
                _, reqs = build_cost_surface_tasks(reg, r_cnt, max_tokens=max_tokens)
                # Serial w=0 ground truth for exact 0-ULP reference
                ref_out, ref_hash = {}, {}
                for item in reqs:
                    r0 = run_wave_once(port, [item], 0, trial_tag=f"ref_{reg}_{r_cnt}")
                    row0 = r0["rows"][0]
                    ref_out[row0["aid"]] = row0["text"]
                    ref_hash[row0["aid"]] = row0["hash"]

                cell = {}
                for sw in modes:
                    trial_res = []
                    for ti in range(trials):
                        tr = run_wave_once(
                            port, reqs, sw,
                            trial_tag=f"{reg}_{r_cnt}_w{sw}_t{ti}",
                            ref_out=ref_out, ref_hash=ref_hash,
                        )
                        del tr["rows"]
                        trial_res.append(tr)
                    mp, _ = sd.http_json(port, "GET", "/metrics")

                    walls = [t["wall_ms"] for t in trial_res]
                    med_wall = statistics.median(walls)
                    std_wall = statistics.stdev(walls) if len(walls) > 1 else 0.0
                    cv_pct = 100.0 * std_wall / max(1e-6, statistics.mean(walls))
                    out_all = sum(t["out_ok"] for t in trial_res)
                    log_all = sum(t["log_ok"] for t in trial_res)
                    tot_chk = sum(t["n_reqs"] for t in trial_res)
                    agg = {
                        "wall_ms_median": round(med_wall, 1),
                        "wall_ms_mean": round(statistics.mean(walls), 1),
                        "wall_ms_std": round(std_wall, 1),
                        "wall_cv_pct": round(cv_pct, 1),
                        "p95_ms_median": round(statistics.median([t["p95_ms"] for t in trial_res]), 1),
                        "gpu_union_ms": round(statistics.median([t["gpu_union_ms"] for t in trial_res]), 1),
                        "gpu_gap_ms": round(statistics.median([t["gpu_gap_ms"] for t in trial_res]), 1),
                        "gpu_cov_pct": round(statistics.median([t["gpu_cov_pct"] for t in trial_res]), 1),
                        "propose_ms": round(statistics.median([t["propose_ms"] for t in trial_res]), 2),
                        "cpu_sched_ms": round(statistics.median([t["cpu_sched_ms"] for t in trial_res]), 1),
                        "mean_tau": round(statistics.median([t["mean_tau"] for t in trial_res]), 3),
                        "accept_rate_pct": round(statistics.median([t["accept_rate_pct"] for t in trial_res]), 1),
                        "ms_per_tok": round(statistics.median([t["ms_per_tok"] for t in trial_res]), 3),
                        "output_exact": f"{out_all}/{tot_chk}",
                        "logits_bitwise_exact": f"{log_all}/{tot_chk}",
                        "peak_cow_slabs": mp["peak_cow_slabs"],
                    }
                    cell[f"w{sw}"] = agg

                best_w = min(modes, key=lambda w: cell[f"w{w}"]["wall_ms_median"])
                cell["oracle_best_w"] = best_w
                cell["oracle_vs_w0"] = round(cell["w0"]["wall_ms_median"] / max(1e-6, cell[f"w{best_w}"]["wall_ms_median"]), 3)
                cell["oracle_vs_w4"] = round(cell["w4"]["wall_ms_median"] / max(1e-6, cell[f"w{best_w}"]["wall_ms_median"]), 3)
                grid[reg][f"R{r_cnt}"] = cell
                print(
                    f"  {reg:11s} R={r_cnt:2d} | "
                    f"w0={cell['w0']['wall_ms_median']:6.1f}ms(gpu={cell['w0']['gpu_union_ms']:5.0f}) | "
                    f"w2={cell['w2']['wall_ms_median']:6.1f}ms(tau={cell['w2']['mean_tau']:.2f}) | "
                    f"w4={cell['w4']['wall_ms_median']:6.1f}ms(tau={cell['w4']['mean_tau']:.2f}) | "
                    f"BEST=w{best_w} (vs_w0={cell['oracle_vs_w0']:.2f}x vs_w4={cell['oracle_vs_w4']:.2f}x) "
                    f"exact={cell['w4']['logits_bitwise_exact']}"
                )
        sd.clear_sessions(port)
        mp_end, _ = sd.http_json(port, "GET", "/metrics")
        live_after = mp_end["live_cow_slabs"]
        print(f"  >> Post-sweep cleanup: live_cow_slabs={live_after}")
    finally:
        sd.stop_server(proc, log_f)

    # Adversarial Kill-Switch Audit: Offline Oracle vs Always-w0, Always-w4, Best 3-Line Ridge Cap!
    sum_w0, sum_w2, sum_w4, sum_oracle = 0.0, 0.0, 0.0, 0.0
    ridge_totals = {br: 0.0 for br in (8, 12, 16, 24, 32, 48, 64)}
    for reg, rmap in grid.items():
        for rkey, cell in rmap.items():
            r_cnt = int(rkey[1:])
            sum_w0 += cell["w0"]["wall_ms_median"]
            sum_w2 += cell["w2"]["wall_ms_median"]
            sum_w4 += cell["w4"]["wall_ms_median"]
            sum_oracle += cell[f"w{cell['oracle_best_w']}"]["wall_ms_median"]
            for br in ridge_totals:
                if r_cnt * 5 <= br:
                    rw = 4
                elif r_cnt * 3 <= br:
                    rw = 2
                else:
                    rw = 0
                ridge_totals[br] += cell[f"w{rw}"]["wall_ms_median"]

    best_ridge_b = min(ridge_totals, key=lambda b: ridge_totals[b])
    best_ridge_ms = ridge_totals[best_ridge_b]
    summary = {
        "total_always_w0_ms": round(sum_w0, 1),
        "total_always_w2_ms": round(sum_w2, 1),
        "total_always_w4_ms": round(sum_w4, 1),
        "best_3line_ridge_B": best_ridge_b,
        "total_best_3line_ridge_ms": round(best_ridge_ms, 1),
        "total_offline_oracle_ms": round(sum_oracle, 1),
        "oracle_gain_vs_w0_pct": round(100.0 * (sum_w0 - sum_oracle) / max(1e-6, sum_w0), 2),
        "oracle_gain_vs_w4_pct": round(100.0 * (sum_w4 - sum_oracle) / max(1e-6, sum_w4), 2),
        "oracle_gain_vs_3line_ridge_pct": round(100.0 * (best_ridge_ms - sum_oracle) / max(1e-6, best_ridge_ms), 2),
    }
    print(f"\n  >>> {label} KILL-SWITCH AUDIT (across all {sum(len(v) for v in grid.values())} cells, N={trials} median):")
    print(f"      Always w=0          : {summary['total_always_w0_ms']:8.1f} ms")
    print(f"      Always w=2          : {summary['total_always_w2_ms']:8.1f} ms")
    print(f"      Always w=4          : {summary['total_always_w4_ms']:8.1f} ms")
    print(f"      Best 3-Line Ridge   : {summary['total_best_3line_ridge_ms']:8.1f} ms (B_ridge={best_ridge_b})")
    print(f"      Offline Best Oracle : {summary['total_offline_oracle_ms']:8.1f} ms "
          f"(vs w0: -{summary['oracle_gain_vs_w0_pct']}%, vs w4: -{summary['oracle_gain_vs_w4_pct']}%, "
          f"vs 3-line ridge: -{summary['oracle_gain_vs_3line_ridge_pct']}%)")
    return {"grid": grid, "summary": summary}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--trials", type=int, default=3)
    ap.add_argument("--max-tokens", type=int, default=32)
    ap.add_argument("--out", default=".cache/phase-g0-cost-surface.json")
    args = ap.parse_args()

    report = {
        "hardware": "Apple M2 Pro (Metal 0-ULP)",
        "phase": "G0",
        "trials": args.trials,
        "max_tokens": args.max_tokens,
        "Qwen2.5-0.5B-F16": sweep_model(
            "Qwen2.5-0.5B-F16", ".cache/models/Qwen2.5-0.5B-Instruct", "f16", 18390,
            trials=args.trials, max_tokens=args.max_tokens,
        ),
        "Qwen2.5-3B-Q4_0": sweep_model(
            "Qwen2.5-3B-Q4_0", ".cache/models/Qwen2.5-3B-Instruct", "q4_0", 18391,
            trials=args.trials, max_tokens=args.max_tokens,
        ),
    }
    out_path = os.path.join(ROOT, args.out)
    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    with open(out_path, "w") as f:
        json.dump(report, f, indent=2)
    print(f"\nSaved Phase G0 Cost Surface Report to {out_path}")


if __name__ == "__main__":
    main()
