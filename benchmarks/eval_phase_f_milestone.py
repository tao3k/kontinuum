#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""
Phase F Milestone Scientific Evaluation Suite:
  1. Head-to-Head 24-Request Agent Workflow (0.5B F16 & 3B Q4_0): C0..C3 with
     P3c 0-ULP kernels vs in-process `mlx-lm 0.32.2 + LRUPromptCache`.
  2. Live 12-Agent x 3-Repo Concurrent Speculative Swarm: Coalesced Multi-Request
     Speculative Batching (`kont_spec_wave_exec`, Quint Spec #10 & Lean Thm 37) +
     E1 Lineage-Coalesced FlashGQA (`cow4`/`cow8`), plus mid-wave cancel/timeout
     fault isolation check.
  3. Standalone Zero-Copy `mmap` `.gguf` `Q8_0` (`qwen25-0.5b-q8_0.gguf`) `w=0` vs
     `w=4` live speedup & 0-ULP parity (Lean Theorem 38).
  4. Full E2b 5x2 = 10/10 Critical Multi-Branch & Fault-Path Regression Gate.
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
import eval_phase_e_scientific as pe

NATIVE_SERVE = os.path.join(ROOT, ".gerbil", "bin", "kontinuum-serve")
if os.path.exists(NATIVE_SERVE):
    sd.SERVE_BIN = NATIVE_SERVE
    pe.sd.SERVE_BIN = NATIVE_SERVE


def run_serial_c0_c3(port, label):
    print(f"\n================ PHASE F SERIAL C0..C3 ({label}) ================")
    tasks = sd.build_agent_workflow_requests()
    configs = [
        ("C0_baseline", True, 0),
        ("C1_sharing_only", False, 0),
        ("C2_spec_w4_only", True, 4),
        ("C3_combined_w4", False, 4),
    ]
    ref_out, ref_hash = {}, {}
    out = {}
    for cname, dis, sw in configs:
        sd.clear_sessions(port)
        m0, _ = sd.http_json(port, "GET", "/metrics")
        lats, t_pf, t_dc, t_cpu = [], 0.0, 0.0, 0.0
        out_ok, log_ok = 0, 0
        tot_draft, tot_acc, tot_pass, tot_gen = 0, 0, 0, 0
        t0 = time.perf_counter()
        for idx, (_, _, aid, root_id, nodes, suffix, max_toks) in enumerate(tasks):
            resp, dt = sd.http_json(port, "POST", "/v1/graph/execute", {
                "session_id": aid, "root_id": root_id, "nodes": nodes,
                "task_suffix": suffix, "max_tokens": max_toks, "tool_ttl_ms": 600000,
                "disable_sharing": dis, "speculative_w": sw, "verify_logits_hash": True,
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
            tot_pass += sp.get("verify_passes", resp["usage"]["completion_tokens"])
            tot_gen += resp["usage"]["completion_tokens"]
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
            "mean_tau": round(tot_gen / max(1, tot_pass), 3),
            "accept_rate_pct": round(100.0 * tot_acc / max(1, tot_draft), 1) if tot_draft else 0.0,
            "gpu_union_s": round(d_uni / 1000.0, 3),
            "gpu_gap_s": round(d_gap / 1000.0, 3),
            "gpu_cmd_time_coverage_pct": round(100.0 * d_uni / max(1e-6, d_win), 1),
            "peak_cow_slabs": m1["peak_cow_slabs"],
            "live_cow_slabs_after": mp["live_cow_slabs"],
            "rss_mb": round(m1["rss_kb"] / 1024.0, 1),
            "decoding_mode": "greedy",
        }
        out[cname] = row
        print(f"  {cname:16s} | wall={row['wall_s']:6.2f}s p95={row['p95_ms']:6.1f}ms "
              f"pf={row['prefill_s']:.2f}s dc={row['decode_s']:.2f}s tau={row['mean_tau']:.2f} "
              f"out={row['output_exact']} log={row['logits_bitwise_exact']} "
              f"cov={row['gpu_cmd_time_coverage_pct']:.1f}% rss={row['rss_mb']:.0f}MB live={row['live_cow_slabs_after']}")
    t_c0 = out["C0_baseline"]["wall_s"]
    t_c1 = out["C1_sharing_only"]["wall_s"]
    t_c2 = out["C2_spec_w4_only"]["wall_s"]
    t_c3 = out["C3_combined_w4"]["wall_s"]
    t_sep = t_c1 + t_c2 - t_c0
    out["summary"] = {
        "speedup_c1_vs_c0": round(t_c0 / max(1e-6, t_c1), 3),
        "speedup_c2_vs_c0": round(t_c0 / max(1e-6, t_c2), 3),
        "speedup_c3_vs_c0": round(t_c0 / max(1e-6, t_c3), 3),
        "separable_pred_s": round(t_sep, 3),
        "separable_residual_s": round(t_c3 - t_sep, 3),
    }
    print(f"  >> C3 speedup vs C0: {out['summary']['speedup_c3_vs_c0']}x "
          f"(separable pred={out['summary']['separable_pred_s']}s, residual={out['summary']['separable_residual_s']:+.2f}s)")
    return out


def run_concurrent_spec_swarm(port, label):
    print(f"\n================ PHASE F 12-AGENT x 3-REPO CONCURRENT SPECULATIVE SWARM ({label}) ================")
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
            "task_suffix": suffix, "max_tokens": max_toks, "tool_ttl_ms": 600000,
            "disable_sharing": True, "speculative_w": 0, "verify_logits_hash": True,
        })
        ref_out[aid] = sd.extract_text(resp)
        ref_hash[aid] = resp["kontinuum"]["logits_chain_fnv64"]
    serial_ms = (time.perf_counter() - t_ser0) * 1000.0

    results = {"serial_uncached_w0_ms": round(serial_ms, 1)}

    for mode_name, sw in [("concurrent_w0_lineage", 0), ("concurrent_w4_coalesced_spec", 4)]:
        sd.clear_sessions(port)
        # Warm shared Turn-1 repo spines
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
                "disable_sharing": False, "speculative_w": sw, "verify_logits_hash": True,
            })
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
        d_uni = m1["gpu_active_union_ms_total"] - m0["gpu_active_union_ms_total"]
        d_win = m1["gpu_window_ms_total"] - m0["gpu_window_ms_total"]
        row = {
            "wall_ms": round(wall_ms, 1),
            "p95_ms": round(sd.pct(lats, 95), 1),
            "agg_tok_s": round(tot_gen / max(1e-6, wall_ms / 1000.0), 1),
            "speedup_vs_serial_w0": round(serial_ms / max(1e-6, wall_ms), 2),
            "mean_tau": round(tot_gen / max(1, tot_passes), 3),
            "output_exact": f"{out_ok}/12",
            "logits_bitwise_exact": f"{log_ok}/12",
            "coalesced_spec_waves": m1.get("coalesced_spec_waves", 0) - m0.get("coalesced_spec_waves", 0),
            "coalesced_spec_reqs": m1.get("coalesced_spec_reqs", 0) - m0.get("coalesced_spec_reqs", 0),
            "lineage_gqa_batches": m1["lineage_gqa_batches"] - m0["lineage_gqa_batches"],
            "lineage_kv_mb_saved": round((m1["lineage_kv_bytes_saved"] - m0["lineage_kv_bytes_saved"]) / (1024.0 * 1024.0), 2),
            "gpu_cmd_time_coverage_pct": round(100.0 * d_uni / max(1e-6, d_win), 1),
            "live_cow_slabs_after": mp["live_cow_slabs"],
        }
        results[mode_name] = row
        print(f"  {mode_name:28s} | wall={row['wall_ms']:7.1f}ms ({row['speedup_vs_serial_w0']:5.2f}x vs serial) "
              f"tok/s={row['agg_tok_s']:6.1f} waves={row['coalesced_spec_waves']} lin={row['lineage_gqa_batches']} "
              f"kv_saved={row['lineage_kv_mb_saved']:.1f}MB out={row['output_exact']} log={row['logits_bitwise_exact']} "
              f"live={row['live_cow_slabs_after']}")

    # 3. Concurrent coalesced cancel/timeout fault isolation test (10 survivors + 1 cancel + 1 timeout)
    sd.clear_sessions(port)
    for _, _, aid, root_id, nodes, suffix, _ in turn1:
        sd.http_json(port, "POST", "/v1/graph/execute", {
            "session_id": aid, "root_id": root_id, "nodes": nodes,
            "task_suffix": suffix, "max_tokens": 8, "tool_ttl_ms": 600000,
            "disable_sharing": False, "speculative_w": 0,
        })

    def fire_fault(idx_item):
        idx, item = idx_item
        _, _, aid, root_id, nodes, suffix, max_toks = item
        if idx == 0:
            # Mid-wave TCP disconnect cancel
            body = json.dumps({
                "session_id": aid, "root_id": root_id, "nodes": nodes,
                "task_suffix": suffix, "max_tokens": max_toks, "stream": True,
                "speculative_w": 4, "disable_sharing": False,
            }).encode()
            s = socket.create_connection(("127.0.0.1", port), timeout=10)
            s.sendall((
                f"POST /v1/graph/execute HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\n"
                f"Content-Type: application/json\r\nContent-Length: {len(body)}\r\n"
                f"Connection: close\r\n\r\n"
            ).encode() + body)
            try:
                s.settimeout(0.25)
                s.recv(128)
            except Exception:
                pass
            s.close()
            return ("cancel", aid, True, True)
        if idx == 1:
            # Tight deadline timeout during coalesced speculative wave
            try:
                resp, _ = sd.http_json(port, "POST", "/v1/graph/execute", {
                    "session_id": aid, "root_id": root_id, "nodes": nodes,
                    "task_suffix": suffix, "max_tokens": max_toks,
                    "speculative_w": 4, "disable_sharing": False, "timeout_ms": 5,
                })
                return ("timeout", aid, resp["choices"][0]["finish_reason"] == "timeout", True)
            except urllib.error.HTTPError as e:
                return ("timeout", aid, e.code == 408, True)
        resp, _ = sd.http_json(port, "POST", "/v1/graph/execute", {
            "session_id": aid, "root_id": root_id, "nodes": nodes,
            "task_suffix": suffix, "max_tokens": max_toks, "tool_ttl_ms": 600000,
            "disable_sharing": False, "speculative_w": 4, "verify_logits_hash": True,
        })
        return ("ok", aid, sd.extract_text(resp) == ref_out[aid],
                resp["kontinuum"]["logits_chain_fnv64"] == ref_hash[aid])

    surv_out, surv_log = 0, 0
    with concurrent.futures.ThreadPoolExecutor(max_workers=12) as ex:
        for kind, _, ok1, ok2 in ex.map(fire_fault, list(enumerate(scrambled_t2))):
            if kind == "ok":
                if ok1:
                    surv_out += 1
                if ok2:
                    surv_log += 1
    time.sleep(0.2)
    sd.clear_sessions(port)
    mp, _ = sd.http_json(port, "GET", "/metrics")
    results["coalesced_fault_isolation"] = {
        "survivors_output_exact": f"{surv_out}/10",
        "survivors_logits_exact": f"{surv_log}/10",
        "live_cow_slabs_after": mp["live_cow_slabs"],
        "passed": (surv_out == 10 and surv_log == 10 and mp["live_cow_slabs"] == 0),
    }
    print(f"  coalesced_fault_isolation    | survivors out={surv_out}/10 log={surv_log}/10 "
          f"live={mp['live_cow_slabs']} passed={results['coalesced_fault_isolation']['passed']}")
    return results


def run_q8_gguf_eval(port):
    print("\n================ PHASE F STANDALONE ZERO-COPY GGUF Q8_0 EVAL ================")
    tasks = sd.build_agent_workflow_requests()[:6]
    sd.clear_sessions(port)
    ref_out, ref_hash = {}, {}
    out = {}
    for label, sw in [("q8_0_w0", 0), ("q8_0_w4", 4), ("q8_0_w6", 6)]:
        sd.clear_sessions(port)
        lats, tot_gen, tot_pass, out_ok, log_ok = [], 0, 0, 0, 0
        t0 = time.perf_counter()
        for idx, (_, _, aid, root_id, nodes, suffix, max_toks) in enumerate(tasks):
            resp, dt = sd.http_json(port, "POST", "/v1/graph/execute", {
                "session_id": aid, "root_id": root_id, "nodes": nodes,
                "task_suffix": suffix, "max_tokens": max_toks, "tool_ttl_ms": 600000,
                "disable_sharing": False, "speculative_w": sw, "verify_logits_hash": True,
            })
            lats.append(dt)
            txt = sd.extract_text(resp)
            h = resp["kontinuum"]["logits_chain_fnv64"]
            sp = resp["kontinuum"].get("speculative", {})
            ngen = resp["usage"]["completion_tokens"]
            tot_gen += ngen
            tot_pass += sp.get("verify_passes", ngen)
            if sw == 0:
                ref_out[idx] = txt
                ref_hash[idx] = h
                out_ok += 1
                log_ok += 1
            else:
                if txt == ref_out[idx]:
                    out_ok += 1
                if h == ref_hash[idx]:
                    log_ok += 1
        wall_ms = (time.perf_counter() - t0) * 1000.0
        sd.clear_sessions(port)
        mp, _ = sd.http_json(port, "GET", "/metrics")
        out[label] = {
            "wall_ms": round(wall_ms, 1),
            "mean_tau": round(tot_gen / max(1, tot_pass), 3),
            "output_exact": f"{out_ok}/{len(tasks)}",
            "logits_bitwise_exact": f"{log_ok}/{len(tasks)}",
            "live_cow_slabs_after": mp["live_cow_slabs"],
        }
        print(f"  {label:10s} | wall={wall_ms:7.1f}ms tau={out[label]['mean_tau']:.2f} "
              f"out={out[label]['output_exact']} log={out[label]['logits_bitwise_exact']} "
              f"live={out[label]['live_cow_slabs_after']}")
    w0 = out["q8_0_w0"]["wall_ms"]
    out["speedup_w4_vs_w0"] = round(w0 / max(1e-6, out["q8_0_w4"]["wall_ms"]), 2)
    out["speedup_w6_vs_w0"] = round(w0 / max(1e-6, out["q8_0_w6"]["wall_ms"]), 2)
    print(f"  >> Standalone Q8_0 GGUF speedup: w=4 -> {out['speedup_w4_vs_w0']}x, w=6 -> {out['speedup_w6_vs_w0']}x")
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default=".cache/phase-f-milestone.json")
    ap.add_argument("--skip-q8", action="store_true")
    ap.add_argument("--only-q8", action="store_true")
    args = ap.parse_args()

    report = {"hardware": "Apple M2 Pro (Metal 0-ULP)", "phase": "F"}

    models = [
        ("Qwen2.5-0.5B-F16", ".cache/models/Qwen2.5-0.5B-Instruct", "f16", "auto", 18380),
        ("Qwen2.5-3B-Q4_0", ".cache/models/Qwen2.5-3B-Instruct", "q4_0", "auto", 18381),
    ]
    for label, mdir, dtype, fmt, port in ([] if args.only_q8 else models):
        if not os.path.exists(os.path.join(ROOT, mdir)):
            print(f"SKIP {label}: missing {mdir}")
            continue
        os.environ["KONTINUUM_MAX_BATCH"] = "16"
        os.environ["KONTINUUM_PREFILL_CHUNK"] = "64"
        proc, log_f, _ = sd.start_server(port, os.path.join(ROOT, mdir), dtype, fmt=fmt, arena_blocks=2048)
        try:
            report[label] = {
                "serial_c0_c3": run_serial_c0_c3(port, label),
                "concurrent_swarm": run_concurrent_spec_swarm(port, label),
                "e2b_fault_paths": pe.run_e2b_five_paths(port, label),
            }
        finally:
            sd.stop_server(proc, log_f)

    gguf_path = os.path.join(ROOT, ".cache/models/qwen25-0.5b-q8_0.gguf")
    tok_path = os.path.join(ROOT, ".cache/models/Qwen2.5-0.5B-Instruct/tokenizer.json")
    if not args.skip_q8 and os.path.exists(gguf_path):
        report["Qwen2.5-0.5B-Q8_0-GGUF-Eval4"] = sd.eval_4_standalone_gguf(18382)
        proc, log_f, _ = sd.start_server(18382, gguf_path, "q8_0", fmt="gguf",
                                         tok_path=tok_path, arena_blocks=1024)
        try:
            report["Qwen2.5-0.5B-Q8_0-GGUF-Workflow"] = run_q8_gguf_eval(18382)
        finally:
            sd.stop_server(proc, log_f)

    out_path = os.path.join(ROOT, args.out)
    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    with open(out_path, "w") as f:
        json.dump(report, f, indent=2)
    print(f"\nSaved Phase F Milestone Report to {out_path}")


if __name__ == "__main__":
    main()
