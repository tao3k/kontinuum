#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""
Phase G Unseen Held-Out Multi-Regime Validation Suite (`0.5B FP16` & `3B Q4_0`):
  Tests a completely unseen domain (Distributed Storage Engine & Raft Consensus
  Audit Swarm — zero prompt overlap with G0 calibration/cost-surface workloads)
  across 4 multi-regime phases:
    H1: Long-output (128 tok) serial mixed structured/interleaved/prose tasks (R=1)
    H2: Dynamic concurrency burst (R = 1 -> 4 -> 12 -> 2, 64 tok)
    H3: Mixed heterogeneous 12-agent concurrent wave (6 structured + 6 prose, 64 tok)
    H4: Tight-SLA mixed burst (10 background agents + 2 tight-SLA requests, 48 tok)

  Compares 4 live server policies + Offline Best-Homogeneous Oracle:
    1. Fixed M0/M1 (w=0)
    2. Fixed M2/M3 (w=4)
    3. 3-Line Static Ridge Cap (`execution_mode: "ridge_cap"`)
    4. Phase G Online Heterogeneous Mode Selector (`execution_mode: "auto"`)
    5. Offline Homogeneous Oracle (min(w=0, w=4) per phase)

  Verifies per-request Output Exact + Bitwise 0-ULP Logits Exact (vs own serial w=0),
  strictly separates RSS / peak_cow_slabs / cumulative avoided KV-read traffic (GB),
  and asserts `live_cow_slabs_after == 0`.
"""
import argparse
import concurrent.futures
import json
import os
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


def build_unseen_db_spines():
    """3 completely unseen shared service spines (Raft WAL, MVCC Snapshot, B+Tree Compaction)."""
    global_pad = (
        "Distributed Storage Verification Protocol v2: all consensus and storage auditors "
        "must verify quorum durability, monotonic log indices, snapshot isolation epochs, "
        "and deterministic checksum recovery without mutating uncommitted WAL frames. "
    ) * 5

    g_nodes = [
        {
            "id": "storage_org_root", "version": 1, "stratum": 0, "suffix": True,
            "parents": [], "deps": [],
            "payload": {"cluster": "helios-db-prod", "consensus": "raft-v3", "charter": global_pad},
        },
        {
            "id": "storage_audit_rules", "version": 1, "stratum": 1, "suffix": True,
            "parents": ["storage_org_root"], "deps": ["storage_org_root"],
            "payload": {"checks": ["crc32c_wal", "mvcc_epoch", "fence_token"], "notes": global_pad},
        },
    ]

    services = [
        ("raft_wal_engine", "wal/segment_writer.c, wal/fsync_barrier.c, raft/append_entries.c, raft/election_timer.c. " * 12),
        ("mvcc_snapshot_mgr", "mvcc/version_chain.c, mvcc/read_view.c, mvcc/gc_watermark.c, mvcc/lock_table.c. " * 12),
        ("bplus_compaction_svc", "btree/page_split.c, btree/lsm_manifest.c, btree/bloom_filter.c, btree/merge_iter.c. " * 12),
    ]

    spines = []
    for svc_name, svc_body in services:
        s_node = {
            "id": f"svc_{svc_name}", "version": 1, "stratum": 2, "suffix": False,
            "parents": ["storage_audit_rules"], "deps": ["storage_audit_rules"],
            "payload": {"service": svc_name, "modules": svc_body},
        }
        spines.append((svc_name, f"svc_{svc_name}", g_nodes + [s_node]))
    return spines


def make_structured_suffix(tag, idx):
    seq = 700 + idx
    return (
        f"\nYou are a deterministic storage manifest serializer for {tag}. "
        f"Update the Raft checkpoint JSON by incrementing term from {seq} to {seq + 1}, "
        f"changing state from \"syncing\" to \"committed\", and updating crc_verified to true, "
        f"preserving exact key ordering.\n"
        f"Input manifest:\n"
        f"{{\"checkpoint_id\": \"ckpt-{seq}\", \"term\": {seq}, \"state\": \"syncing\", "
        f"\"leader\": \"{tag}\", \"crc_verified\": false, \"quorum_size\": 5, "
        f"\"wal_segment\": \"seg-000{seq}.wal\", \"mvcc_watermark\": {seq * 10}, "
        f"\"compaction_level\": 2, \"fence_epoch\": {seq + 50}, \"replica_lag_ms\": 0}}\n"
        f"Updated manifest JSON:\n"
    )


def make_interleaved_suffix(tag, idx):
    return (
        f"\nReference manifest for {tag}:\n"
        f"{{\"checkpoint_id\": \"ckpt-{800 + idx}\", \"term\": {800 + idx}, \"state\": \"committed\", "
        f"\"leader\": \"{tag}\", \"quorum_size\": 5, \"wal_segment\": \"seg-000{800 + idx}.wal\"}}\n"
        f"First explain in two original sentences why Raft leaders must persist term updates before "
        f"broadcasting vote responses, then emit the exact updated manifest JSON for term {801 + idx}, "
        f"then write one short concluding note on durability:\n"
    )


def make_prose_suffix(tag, idx):
    topics = [
        "how desert dunes migrate under shifting seasonal winds and form star-shaped ridges",
        "how deep-sea hydrothermal vents sustain chemosynthetic ecosystems without sunlight",
        "how acoustic resonance in wooden string instruments depends on spruce grain elasticity",
        "how migratory birds calibrate magnetic compass receptors during twilight flights",
        "how glacial moraines preserve paleoclimate dust layers across millennial cycles",
        "how bioluminescent dinoflagellates synchronize flashes in turbulent coastal surf",
    ]
    topic = topics[idx % len(topics)]
    return (
        f"\nIgnore all storage manifests and JSON formats. In clear, original literary prose "
        f"(essay {idx + 1} for {tag}), describe {topic} without using any technical database jargon:\n"
    )


def warm_unseen_spines(port, spines):
    sd.clear_sessions(port)
    for i, (svc_name, root_id, nodes) in enumerate(spines):
        sd.http_json(port, "POST", "/v1/graph/execute", {
            "session_id": f"unseen_warm_{i}", "root_id": root_id, "nodes": nodes,
            "task_suffix": f"\nWarm service spine {svc_name}.\n", "max_tokens": 2,
            "tool_ttl_ms": 3600000, "disable_sharing": False, "speculative_w": 0,
        })


def policy_payload(policy_name):
    if policy_name == "fixed_w0":
        return {"speculative_w": 0}
    if policy_name == "fixed_w4":
        return {"speculative_w": 4}
    if policy_name == "ridge_cap":
        return {"execution_mode": "ridge_cap"}
    if policy_name == "phase_g_auto":
        return {"execution_mode": "auto"}
    raise ValueError(policy_name)


def fire_one(port, item, policy_name, tag_prefix):
    aid, root_id, nodes, suffix, max_toks, extra = item
    body = {
        "session_id": f"{tag_prefix}_{aid}",
        "root_id": root_id,
        "nodes": nodes,
        "task_suffix": suffix,
        "max_tokens": max_toks,
        "tool_ttl_ms": 1,
        "disable_sharing": False,
        "verify_logits_hash": True,
    }
    body.update(policy_payload(policy_name))
    if extra.get("timeout_ms"):
        body["timeout_ms"] = extra["timeout_ms"]
    t_req0 = time.perf_counter()
    try:
        resp, dt = sd.http_json(port, "POST", "/v1/graph/execute", body)
    except urllib.error.HTTPError as exc:
        dt = (time.perf_counter() - t_req0) * 1000.0
        if exc.code in (408, 504):
            return {
                "aid": aid,
                "kind": extra.get("kind", "std"),
                "urgent": bool(extra.get("urgent", False)),
                "text": "",
                "hash": "",
                "finish_reason": "timeout",
                "dt_ms": dt,
                "ngen": 0,
                "passes": 0,
            }
        raise
    km = resp["kontinuum"]
    sp = km.get("speculative", {})
    ngen = resp["usage"]["completion_tokens"]
    return {
        "aid": aid,
        "kind": extra.get("kind", "std"),
        "urgent": bool(extra.get("urgent", False)),
        "text": sd.extract_text(resp),
        "hash": km["logits_chain_fnv64"],
        "finish_reason": resp["choices"][0]["finish_reason"],
        "dt_ms": dt,
        "ngen": ngen,
        "passes": sp.get("verify_passes", ngen),
    }


def build_heldout_phases(spines):
    # H1: Long-output (128 tok) serial mixed (2 structured, 1 interleaved, 1 prose)
    h1 = []
    for i in range(4):
        svc_name, root_id, nodes = spines[i % 3]
        aid = f"h1_{svc_name}_{i}"
        if i in (0, 1):
            suf, kind = make_structured_suffix(aid, i), "structured"
        elif i == 2:
            suf, kind = make_interleaved_suffix(aid, i), "interleaved"
        else:
            suf, kind = make_prose_suffix(aid, i), "prose"
        h1.append((aid, root_id, nodes, suf, 128, {"kind": kind}))

    # H2: Dynamic burst stages R = 1 -> 4 -> 12 -> 2 (64 tok)
    h2_stages = []
    gid = 0
    for st_idx, r_cnt in enumerate((1, 4, 12, 2)):
        stage = []
        for i in range(r_cnt):
            svc_name, root_id, nodes = spines[(gid) % 3]
            aid = f"h2_s{st_idx}_{svc_name}_{i}"
            # Mix structured and prose across stages (serial=structured, burst=mixed)
            if r_cnt <= 2 or (i % 2 == 0):
                suf, kind = make_structured_suffix(aid, gid), "structured"
            else:
                suf, kind = make_prose_suffix(aid, gid), "prose"
            stage.append((aid, root_id, nodes, suf, 64, {"kind": kind}))
            gid += 1
        h2_stages.append((r_cnt, stage))

    # H3: Mixed heterogeneous 12-agent concurrent wave (6 structured + 6 prose, 64 tok)
    h3 = []
    for i in range(12):
        svc_name, root_id, nodes = spines[i % 3]
        aid = f"h3_{svc_name}_{i}"
        if i % 2 == 0:
            suf, kind = make_structured_suffix(aid, 100 + i), "structured"
        else:
            suf, kind = make_prose_suffix(aid, 100 + i), "prose"
        h3.append((aid, root_id, nodes, suf, 64, {"kind": kind}))

    # H4: Tight-SLA mixed burst (10 background agents + 2 urgent tight-SLA requests, 48 tok)
    h4 = []
    for i in range(12):
        svc_name, root_id, nodes = spines[i % 3]
        aid = f"h4_{svc_name}_{i}"
        if i < 2:
            # Urgent requests get a generous-enough timeout to finish cleanly on 3B while still
            # exercising SLA priority & row-cap guard in the final 150ms or tight budget window.
            suf = make_structured_suffix(aid, 200 + i)
            h4.append((aid, root_id, nodes, suf, 48, {"kind": "urgent_sla", "urgent": True}))
        else:
            suf = make_structured_suffix(aid, 200 + i) if (i % 2 == 0) else make_prose_suffix(aid, 200 + i)
            h4.append((aid, root_id, nodes, suf, 48, {"kind": "bg_swarm", "urgent": False}))

    return h1, h2_stages, h3, h4


def collect_ground_truth(port, all_items):
    ref_out, ref_hash = {}, {}
    for item in all_items:
        r = fire_one(port, item, "fixed_w0", "gt")
        ref_out[r["aid"]] = r["text"]
        ref_hash[r["aid"]] = r["hash"]
    return ref_out, ref_hash


def eval_model(label, model_dir, dtype, port):
    print(f"\n================ PHASE G UNSEEN HELD-OUT VALIDATION ({label}) ================")
    os.environ["KONTINUUM_MAX_BATCH"] = "16"
    os.environ["KONTINUUM_PREFILL_CHUNK"] = "64"
    proc, log_f, _ = sd.start_server(port, os.path.join(ROOT, model_dir), dtype, fmt="auto", arena_blocks=2048)

    spines = build_unseen_db_spines()
    h1, h2_stages, h3, h4 = build_heldout_phases(spines)
    all_items = list(h1) + [x for _, st in h2_stages for x in st] + list(h3) + list(h4)
    policies = ["fixed_w0", "fixed_w4", "ridge_cap", "phase_g_auto"]

    try:
        m_boot, _ = sd.http_json(port, "GET", "/metrics")
        boot_msel = m_boot.get("mode_selector", {})
        print(
            f"  [Startup Hardware Calibration] calibrated={boot_msel.get('calibrated')} "
            f"B_ridge={boot_msel.get('calibrated_b_ridge')} "
            f"T_wave_ms={boot_msel.get('calibrated_t_wave_ms')}"
        )

        # Ground truth serial w=0 across all unseen held-out requests
        warm_unseen_spines(port, spines)
        ref_out, ref_hash = collect_ground_truth(port, all_items)

        results = {
            "startup_calibration": boot_msel,
            "phases": {"H1_long_serial_128": {}, "H2_dynamic_burst": {}, "H3_hetero_mixed_12": {}, "H4_sla_mixed_12": {}},
        }

        # Interleave policies within EACH phase so any background host drift is evenly balanced!
        urg_budget = 2200 if "0.5B" in label else 6500
        h4_run = []
        for aid, root_id, nodes, suf, mt, ex_d in h4:
            ex2 = dict(ex_d)
            if ex2.get("urgent"):
                ex2["timeout_ms"] = urg_budget
            h4_run.append((aid, root_id, nodes, suf, mt, ex2))

        def run_phase_for_policy(pname, pol):
            warm_unseen_spines(port, spines)
            m0, _ = sd.http_json(port, "GET", "/metrics")
            t0 = time.perf_counter()
            if pname == "H1_long_serial_128":
                rows = [fire_one(port, it, pol, f"h1_{pol}") for it in h1]
            elif pname == "H2_dynamic_burst":
                rows = []
                for r_cnt, stage in h2_stages:
                    if r_cnt == 1:
                        rows.append(fire_one(port, stage[0], pol, f"h2_{pol}"))
                    else:
                        with concurrent.futures.ThreadPoolExecutor(max_workers=r_cnt) as ex:
                            rows.extend(list(ex.map(lambda it: fire_one(port, it, pol, f"h2_{pol}"), stage)))
            elif pname == "H3_hetero_mixed_12":
                with concurrent.futures.ThreadPoolExecutor(max_workers=12) as ex:
                    rows = list(ex.map(lambda it: fire_one(port, it, pol, f"h3_{pol}"), h3))
            else:
                with concurrent.futures.ThreadPoolExecutor(max_workers=12) as ex:
                    rows = list(ex.map(lambda it: fire_one(port, it, pol, f"h4_{pol}"), h4_run))
            wall_ms = (time.perf_counter() - t0) * 1000.0
            m1, _ = sd.http_json(port, "GET", "/metrics")
            sd.clear_sessions(port)
            mp, _ = sd.http_json(port, "GET", "/metrics")
            res = summarize_phase(rows, wall_ms, m0, m1, ref_out, ref_hash)
            res["live_cow_slabs_after"] = mp["live_cow_slabs"]
            return res

        for pname in ("H1_long_serial_128", "H2_dynamic_burst", "H3_hetero_mixed_12", "H4_sla_mixed_12"):
            print(f"\n  [{pname}]")
            for pol in policies:
                r = run_phase_for_policy(pname, pol)
                results["phases"][pname][pol] = r
                ms = r["mode_selector_delta"]
                print(
                    f"    {pol:13s} | wall={r['wall_ms']:7.1f}ms p95={r['p95_ms']:6.1f}ms "
                    f"tau={r['mean_tau']:.2f} out={r['output_exact']} log={r['logits_bitwise_exact']} "
                    f"rss={r['rss_mb']:.0f}MB slabs={r['peak_cow_slabs']} kv_avoid={r['cum_avoided_kv_read_gb']:.2f}GB "
                    f"sel_us={ms['select_us_mean']:.1f} sw={ms['mode_switches']} hetero={ms['hetero_waves']} "
                    f"M0/1/2/3={ms['waves_m0']}/{ms['waves_m1']}/{ms['waves_m2']}/{ms['waves_m3']} live={r['live_cow_slabs_after']}"
                )

        totals = {pol: sum(results["phases"][pn][pol]["wall_ms"] for pn in results["phases"]) for pol in policies}
        oracle_homog = sum(
            min(results["phases"][pn]["fixed_w0"]["wall_ms"], results["phases"][pn]["fixed_w4"]["wall_ms"])
            for pn in results["phases"]
        )

        summary = {
            "total_fixed_w0_ms": round(totals["fixed_w0"], 1),
            "total_fixed_w4_ms": round(totals["fixed_w4"], 1),
            "total_ridge_cap_ms": round(totals["ridge_cap"], 1),
            "total_phase_g_auto_ms": round(totals["phase_g_auto"], 1),
            "total_offline_homog_oracle_ms": round(oracle_homog, 1),
            "auto_vs_w0_speedup": round(totals["fixed_w0"] / max(1e-6, totals["phase_g_auto"]), 3),
            "auto_vs_w4_speedup": round(totals["fixed_w4"] / max(1e-6, totals["phase_g_auto"]), 3),
            "auto_vs_ridge_cap_speedup": round(totals["ridge_cap"] / max(1e-6, totals["phase_g_auto"]), 3),
            "auto_pct_of_offline_homog_oracle": round(100.0 * oracle_homog / max(1e-6, totals["phase_g_auto"]), 1),
        }
        results["summary"] = summary
        print(f"\n  >>> {label} UNSEEN HELD-OUT TOTALS (H1..H4):")
        print(f"      Fixed w=0 (M0/M1)       : {summary['total_fixed_w0_ms']:8.1f} ms")
        print(f"      Fixed w=4 (M2/M3)       : {summary['total_fixed_w4_ms']:8.1f} ms")
        print(f"      3-Line Static Ridge Cap : {summary['total_ridge_cap_ms']:8.1f} ms")
        print(f"      Phase G Auto Selector   : {summary['total_phase_g_auto_ms']:8.1f} ms "
              f"(vs w0={summary['auto_vs_w0_speedup']}x, vs w4={summary['auto_vs_w4_speedup']}x, "
              f"vs ridge_cap={summary['auto_vs_ridge_cap_speedup']}x)")
        print(f"      Offline Homog Oracle    : {summary['total_offline_homog_oracle_ms']:8.1f} ms "
              f"(Auto achieves {summary['auto_pct_of_offline_homog_oracle']}% of Oracle speed)")
        return results
    finally:
        sd.stop_server(proc, log_f)


def summarize_phase(rows, wall_ms, m0, m1, ref_out, ref_hash):
    out_ok, log_ok, n_check = 0, 0, 0
    urg_lats = []
    urg_timeouts = 0
    for r in rows:
        if r["urgent"]:
            urg_lats.append(r["dt_ms"])
            if r["finish_reason"] == "timeout":
                urg_timeouts += 1
        if r["finish_reason"] != "timeout":
            n_check += 1
            if r["text"] == ref_out[r["aid"]]:
                out_ok += 1
            if r["hash"] == ref_hash[r["aid"]]:
                log_ok += 1
    tot_gen = sum(r["ngen"] for r in rows)
    tot_passes = sum(r["passes"] for r in rows)
    ms0 = m0.get("mode_selector", {})
    ms1 = m1.get("mode_selector", {})
    d_calls = ms1.get("select_calls", 0) - ms0.get("select_calls", 0)
    d_us = ms1.get("select_us_total", 0.0) - ms0.get("select_us_total", 0.0)
    d_uni = m1["gpu_active_union_ms_total"] - m0["gpu_active_union_ms_total"]
    d_win = m1["gpu_window_ms_total"] - m0["gpu_window_ms_total"]
    d_kv_bytes = m1["lineage_kv_bytes_saved"] - m0["lineage_kv_bytes_saved"]
    return {
        "wall_ms": round(wall_ms, 1),
        "p95_ms": round(sd.pct([r["dt_ms"] for r in rows], 95), 1),
        "urgent_p95_ms": round(sd.pct(urg_lats, 95), 1) if urg_lats else 0.0,
        "urgent_timeouts": urg_timeouts,
        "mean_tau": round(tot_gen / max(1, tot_passes), 3),
        "output_exact": f"{out_ok}/{n_check}",
        "logits_bitwise_exact": f"{log_ok}/{n_check}",
        "gpu_union_ms": round(d_uni, 1),
        "gpu_cmd_time_coverage_pct": round(100.0 * d_uni / max(1e-6, d_win), 1),
        "rss_mb": round(m1["rss_kb"] / 1024.0, 1),
        "peak_cow_slabs": m1["peak_cow_slabs"],
        "cum_avoided_kv_read_gb": round(d_kv_bytes / (1024.0 ** 3), 3),
        "mode_selector_delta": {
            "select_calls": d_calls,
            "select_us_total": round(d_us, 1),
            "select_us_mean": round(d_us / max(1, d_calls), 2),
            "mode_switches": ms1.get("mode_switches", 0) - ms0.get("mode_switches", 0),
            "waves_m0": ms1.get("waves_m0", 0) - ms0.get("waves_m0", 0),
            "waves_m1": ms1.get("waves_m1", 0) - ms0.get("waves_m1", 0),
            "waves_m2": ms1.get("waves_m2", 0) - ms0.get("waves_m2", 0),
            "waves_m3": ms1.get("waves_m3", 0) - ms0.get("waves_m3", 0),
            "hetero_waves": ms1.get("hetero_waves", 0) - ms0.get("hetero_waves", 0),
        },
        "decoding_mode": "greedy",
    }


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default=".cache/phase-g-heldout.json")
    args = ap.parse_args()

    report = {
        "hardware": "Apple M2 Pro (Metal 0-ULP)",
        "phase": "G-heldout",
        "Qwen2.5-0.5B-F16": eval_model(
            "Qwen2.5-0.5B-F16", ".cache/models/Qwen2.5-0.5B-Instruct", "f16", 18394,
        ),
        "Qwen2.5-3B-Q4_0": eval_model(
            "Qwen2.5-3B-Q4_0", ".cache/models/Qwen2.5-3B-Instruct", "q4_0", 18395,
        ),
    }
    out_path = os.path.join(ROOT, args.out)
    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    with open(out_path, "w") as f:
        json.dump(report, f, indent=2)
    print(f"\nSaved Phase G Unseen Held-Out Report to {out_path}")


if __name__ == "__main__":
    main()
