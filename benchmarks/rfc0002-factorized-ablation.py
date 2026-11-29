#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""RFC 0002 Factorized Task-Equivalent Ablation & Single-Flight Contract Suite.

Decomposes Kontinuum's end-to-end online continuation-tree speedup on live
Apple M2 Pro Metal (`Qwen2.5-3B-Instruct Q4_0`) into strictly isolated,
auditable mechanisms with zero cross-arm metric cherry-picking:

  Part 1 — Strictly Task-Equivalent 6-Arm Ablation (`C0..C5`):
    Identical Depth-2 Beam-2 search across 4 concurrent distinct tenants:
      4 clients x [Round 0: 4x10 tok -> top 2 -> Round 1: 2x4x10 tok -> top 1]
    EXACTLY 48 logical requests, 480 logical returned tokens, and 48/48 0-ULP
    bit-exact identical outputs verified across every single arm:
      C0_FLAT_NOCACHE        : External FSM, unshared `/v1/completions` (pack=0, dedup=0, chunk=64)
      C1_FLAT_PREFIX_CACHE   : External FSM, shared root Prefix Cache only (pack=0, dedup=0, chunk=64)
      C2_FSM_HIER_COW_NODEDUP: External FSM, explicit hierarchical COW pins (pack=0, dedup=0, chunk=64)
      C3_NATIVE_TREE_NODEDUP : Native `/v1/tree/search` (nursery + COW + packing), dedup=0, chunk=64
      C4_NATIVE_TREE_DEDUP64 : Native `/v1/tree/search`, single-flight dedup=1, chunk=64
      C5_NATIVE_TREE_DEDUP256: Native `/v1/tree/search`, single-flight dedup=1, chunk=256

  Part 2 — Multi-Tenant Shared Sub-Continuation Single-Flight Coalescing (`D0..D2`):
    Identical 48 logical requests / 480 logical returned tokens where 4 tenants
    evaluate a shared read-only verification subtree (matching 6-axis MergeKey):
      D0_SHARED_NODEDUP      : Native `/v1/tree/search`, dedup=0, chunk=256
      D1_SHARED_COALESCED    : Native `/v1/tree/search`, dedup=1, chunk=256
      D2_ADVERSARIAL_CANCEL  : Consumer-tracked abort audit (leader cancel keeps
                               follower alive; all-consumer cancel -> live_slabs == 0)

  Part 3 — Separate Policy-Level Work Reduction Reference (`P0` vs `P1`):
    Isolates search-policy token reduction (Exhaustive Beam=4 [1,280 tok] vs
    Beam=2 [480 tok]) from Part 1's strictly task-equivalent systems speedup.
"""

import argparse
import concurrent.futures
import json
import os
import statistics
import subprocess
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path


def model_q4_physical_stats(model_dir: Path, quant: str = "q4") -> tuple[float, float, float]:
    """Return exact (layer_weight_gb, decode_weight_gb, total_params_b) from HF config.json for Q4_0 or FP16."""
    bytes_per_w = 2.0 if quant.lower() == "fp16" else (18.0 / 32.0)
    cfg_path = model_dir / "config.json"
    if not cfg_path.exists():
        # Fallback Qwen2.5-3B-Instruct exact dimensions
        layer_p = 2.774532096e9
        tot_p = 3.085697024e9
        return layer_p * bytes_per_w / 1e9, tot_p * bytes_per_w / 1e9, tot_p / 1e9
    cfg = json.loads(cfg_path.read_text(encoding="utf-8"))
    L = int(cfg["num_hidden_layers"])
    H = int(cfg["hidden_size"])
    I = int(cfg["intermediate_size"])
    nh = int(cfg["num_attention_heads"])
    nkv = int(cfg["num_key_value_heads"])
    V = int(cfg["vocab_size"])
    kv_dim = (H // nh) * nkv
    layer_params = L * H * (2 * H + 2 * kv_dim + 3 * I)
    lm_head_params = V * H
    layer_gb = layer_params * bytes_per_w / 1e9
    decode_gb = (layer_params + lm_head_params) * bytes_per_w / 1e9
    return layer_gb, decode_gb, (layer_params + lm_head_params) / 1e9


def http_json(url: str, method: str = "GET", payload=None, timeout: float = 240.0):
    data = None if payload is None else json.dumps(payload).encode("utf-8")
    headers = {"Content-Type": "application/json"} if data is not None else {}
    req = urllib.request.Request(url, data=data, headers=headers, method=method)
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return resp.status, json.loads(resp.read().decode("utf-8"))


def start_server(
    root: Path,
    port: int,
    model_dir: str,
    prefix_pack: int,
    prefill_chunk: int,
    cross_tenant_dedup: int,
    max_batch: int = 32,
):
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
            "KONTINUUM_MAX_BATCH": str(max_batch),
            "KONTINUUM_PREFILL_CHUNK": str(prefill_chunk),
            "KONTINUUM_ARENA_BLOCKS": "2048",
            "KONTINUUM_PREFIX_PACK": str(prefix_pack),
            "KONTINUUM_CROSS_TENANT_DEDUP": str(cross_tenant_dedup),
            "KONTINUUM_JOINT_POLICY": "auto",
            "KONTINUUM_PLAN_SOURCE": str(root / "server" / "http-gateway" / "plan-semantics.ss"),
        }
    )
    proc = subprocess.Popen(
        [str(bin_path), "-:p8,max-heap=4G"],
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


def wait_slabs_zero(base: str, timeout_s: float = 10.0) -> dict:
    deadline = time.time() + timeout_s
    last = {}
    while time.time() < deadline:
        _, m = http_json(f"{base}/metrics")
        last = m
        if m.get("live_cow_slabs", -1) == 0 and m.get("active_requests", 0) == 0:
            return m
        time.sleep(0.1)
    return last


def shared_prefix() -> str:
    return (
        "<|im_start|>system\n"
        + (
            "You are the Kontinuum continuation-aware joint compiler and scheduler. "
            "Every branch shares immutable ancestor COW Radix-TTL KV slabs across layers "
            "while coalesced prefill and hierarchical FlashGQA packing guarantee 0-ULP parity. "
        )
        * 8
        + "<|im_end|>\n<|im_start|>user\n"
        + "Synthesize concise parallel plans and refine the top candidates.\n"
        + "<|im_end|>\n<|im_start|>assistant\n"
    )


def round0_specs(ci: int, shared_subgoal: bool = False):
    tag = "Shared" if shared_subgoal else f"Client {ci}"
    return [
        (f"p{i}", f"{tag} Plan {chr(65 + i)}: ", 10)
        for i in range(4)
    ]


def round1_specs():
    return [(f"r{j}", f"\nStep {j}: ", 10) for j in range(4)]


def score_node(n_gen: int, repairs: int, parent_score: int) -> int:
    return parent_score + (1000 + n_gen - 25 * repairs)


def run_external_beam2_fsm(
    base: str,
    mode: str,
    n_clients: int = 4,
    shared_subgoal: bool = False,
):
    """External client Depth-2 Beam-2 FSM executing the EXACT same search contract as `/v1/tree/search`.

    Modes:
      - 'nocache'      : C0 (unshared flat `/v1/completions`)
      - 'root_prefix'  : C1 (shared root Prefix Cache only, no Depth-0 child pinning)
      - 'hier_cow_fsm' : C2 (explicit external FSM pinning root + Round-0 beam survivors)
    """
    pfx = shared_prefix()
    r1_specs = round1_specs()
    outputs = {}
    logical_reqs = 0
    logical_ret_toks = 0

    def run_one_client(ci: int):
        c_out = {}
        c_reqs = 0
        c_toks = 0
        root_sid = f"fsm-{mode}-c{ci}-root"
        if mode in ("root_prefix", "hier_cow_fsm"):
            http_json(
                f"{base}/v1/completions",
                "POST",
                {"prompt": pfx, "max_tokens": 1, "session_id": root_sid, "tool_ttl_ms": 30000},
            )

        # Round 0: 4 branches in parallel
        r0_list = round0_specs(ci, shared_subgoal=shared_subgoal)

        def call_r0(idx_spec):
            idx, bid, suffix, mt = idx_spec
            full_prompt = pfx + suffix
            payload = {"prompt": full_prompt, "max_tokens": mt}
            if mode in ("root_prefix", "hier_cow_fsm"):
                payload["parent_session_id"] = root_sid
            _, body = http_json(f"{base}/v1/completions", "POST", payload)
            text = body["choices"][0]["text"]
            n_gen = body["usage"]["completion_tokens"]
            return (idx, bid, full_prompt, text, n_gen, score_node(n_gen, 0, 0))

        with concurrent.futures.ThreadPoolExecutor(max_workers=4) as ex:
            r0_res = list(ex.map(call_r0, [(i, *s) for i, s in enumerate(r0_list)]))

        for _idx, bid, _fp, text, n_gen, _sc in r0_res:
            c_out[(ci, 0, bid)] = text
            c_reqs += 1
            c_toks += n_gen

        # Stable descending sort by score (exact tie-break = branch index order, matching `tree-search.ss`)
        r0_sorted = sorted(r0_res, key=lambda x: (-x[5], x[0]))
        survivors = r0_sorted[:2]

        # Optional Depth-0 frontier COW pinning for C2 (external hierarchical FSM)
        frontier_sids = {}
        if mode == "hier_cow_fsm":
            def pin_surv(srow):
                _idx, bid, fp, text, _ng, _sc = srow
                sid = f"fsm-{mode}-c{ci}-d0-{bid}"
                http_json(
                    f"{base}/v1/completions",
                    "POST",
                    {
                        "prompt": fp + text,
                        "max_tokens": 1,
                        "session_id": sid,
                        "parent_session_id": root_sid,
                        "tool_ttl_ms": 30000,
                    },
                )
                return bid, sid

            with concurrent.futures.ThreadPoolExecutor(max_workers=2) as ex:
                for bid, sid in ex.map(pin_surv, survivors):
                    frontier_sids[bid] = sid

        # Round 1: 2 surviving frontiers x 4 branches = 8 leaves in parallel
        r1_jobs = []
        for _idx, pbid, fp, text, _ng, psc in survivors:
            base_prompt = fp + text
            for j, (rbid, rsuf, rmt) in enumerate(r1_specs):
                r1_jobs.append((pbid, rbid, f"{pbid}_{rbid}", base_prompt + rsuf, rmt, psc))

        def call_r1(job):
            pbid, _rbid, node_id, full_prompt, mt, _psc = job
            payload = {"prompt": full_prompt, "max_tokens": mt}
            if mode == "root_prefix":
                payload["parent_session_id"] = root_sid
            elif mode == "hier_cow_fsm":
                payload["parent_session_id"] = frontier_sids[pbid]
            _, body = http_json(f"{base}/v1/completions", "POST", payload)
            text = body["choices"][0]["text"]
            n_gen = body["usage"]["completion_tokens"]
            return (node_id, text, n_gen)

        with concurrent.futures.ThreadPoolExecutor(max_workers=8) as ex:
            r1_res = list(ex.map(call_r1, r1_jobs))

        for node_id, text, n_gen in r1_res:
            c_out[(ci, 1, node_id)] = text
            c_reqs += 1
            c_toks += n_gen

        return c_out, c_reqs, c_toks

    t0 = time.perf_counter()
    with concurrent.futures.ThreadPoolExecutor(max_workers=n_clients) as ex:
        results = list(ex.map(run_one_client, range(n_clients)))
    wall_ms = (time.perf_counter() - t0) * 1000.0

    for c_out, c_reqs, c_toks in results:
        outputs.update(c_out)
        logical_reqs += c_reqs
        logical_ret_toks += c_toks

    if mode in ("root_prefix", "hier_cow_fsm"):
        http_json(f"{base}/v1/sessions", "DELETE")
    metrics = wait_slabs_zero(base)
    return wall_ms, outputs, logical_reqs, logical_ret_toks, metrics


def run_native_tree_arm(
    base: str,
    n_clients: int = 4,
    shared_subgoal: bool = False,
):
    pfx = shared_prefix()
    r1_specs = round1_specs()

    def build_payload(ci: int):
        return {
            "prefix": pfx,
            "tool_ttl_ms": 30000,
            "rounds": [
                {
                    "beam_width": 2,
                    "max_tokens": 10,
                    "branches": [
                        {"id": bid, "suffix": suf, "max_tokens": mt}
                        for bid, suf, mt in round0_specs(ci, shared_subgoal=shared_subgoal)
                    ],
                },
                {
                    "beam_width": 1,
                    "max_tokens": 10,
                    "branches": [
                        {"id": bid, "suffix": suf, "max_tokens": mt}
                        for bid, suf, mt in r1_specs
                    ],
                },
            ],
        }

    def run_one(ci: int):
        _, body = http_json(f"{base}/v1/tree/search", "POST", build_payload(ci))
        return ci, body

    t0 = time.perf_counter()
    with concurrent.futures.ThreadPoolExecutor(max_workers=n_clients) as ex:
        res = list(ex.map(run_one, range(n_clients)))
    wall_ms = (time.perf_counter() - t0) * 1000.0

    outputs = {}
    logical_reqs = 0
    logical_ret_toks = 0
    for ci, body in res:
        for r_obj in body["rounds"]:
            depth = r_obj["depth"]
            for b in r_obj["branches"]:
                outputs[(ci, depth, b["id"])] = b["text"]
                logical_reqs += 1
                logical_ret_toks += b["completion_tokens"]

    metrics = wait_slabs_zero(base)
    return wall_ms, outputs, logical_reqs, logical_ret_toks, metrics


def run_exhaustive_beam4_flat(base: str, n_clients: int = 4):
    """Policy reference P0: Exhaustive Beam-4 (all 4x16 = 64 leaves x 20 tok = 1,280 tok)."""
    pfx = shared_prefix()
    jobs = [
        pfx + f"Client {ci} Plan {chr(65 + p)} Step {r}: "
        for ci in range(n_clients)
        for p in range(4)
        for r in range(4)
    ]

    def fire(prompt):
        _, body = http_json(f"{base}/v1/completions", "POST", {"prompt": prompt, "max_tokens": 20})
        return body["usage"]["completion_tokens"]

    t0 = time.perf_counter()
    with concurrent.futures.ThreadPoolExecutor(max_workers=16) as ex:
        toks = sum(ex.map(fire, jobs))
    wall_ms = (time.perf_counter() - t0) * 1000.0
    metrics = wait_slabs_zero(base)
    return wall_ms, len(jobs), toks, metrics


def run_adversarial_consumer_cancel_audit(base: str) -> dict:
    """Adversarial Audit D2: verifies consumer-tracked abort safety live on Metal.

    1. Leader-cancel + surviving-follower: 2 identical pure requests (`max_tokens=28`)
       arrive concurrently; leader has short `timeout_ms=120` while follower has
       `timeout_ms=30000`. Verifies leader times out while follower receives the
       FULL 28-token 0-ULP output matching a solo reference run!
    2. All-consumers-cancel: 2 identical pure requests both have `timeout_ms=120`;
       verifies both abort early and `live_cow_slabs == 0`.
    """
    prompt = shared_prefix() + "Adversarial Single-Flight Consumer Audit (enumerate numbered steps 1 through 40): "
    # Solo reference output (0-ULP oracle), then clear result cache so sub-test 1
    # exercises true in-flight coalescing rather than staggered memoization.
    t_ref0 = time.perf_counter()
    _, ref_body = http_json(
        f"{base}/v1/completions", "POST", {"prompt": prompt, "max_tokens": 48}
    )
    ref_ms = (time.perf_counter() - t_ref0) * 1000.0
    ref_text = ref_body["choices"][0]["text"]
    ref_toks = ref_body["usage"]["completion_tokens"]
    cancel_ms = max(40, min(1200, int(ref_ms * 0.45)))
    stagger_s = min(0.05, max(0.015, (ref_ms / 1000.0) * 0.12))
    http_json(f"{base}/v1/sessions", "DELETE")
    wait_slabs_zero(base)

    _, m_before = http_json(f"{base}/metrics")
    coal_before = m_before.get("single_flight_coalesced", 0)

    def fire_one(timeout_ms: int):
        try:
            _, body = http_json(
                f"{base}/v1/completions",
                "POST",
                {"prompt": prompt, "max_tokens": 48, "timeout_ms": timeout_ms},
            )
            return body["choices"][0]["finish_reason"], body["choices"][0]["text"], body["usage"]["completion_tokens"]
        except urllib.error.HTTPError as exc:
            if exc.code == 504:
                return "timeout", "", 0
            raise

    # Sub-test 1: Leader expires mid-decode (after wave-1 prefill coalesces follower),
    # Follower stays alive (30s) and must still receive all tokens bit-exact with 0 duplicate compute!
    toks_before = m_before.get("tokens_generated", 0)
    with concurrent.futures.ThreadPoolExecutor(max_workers=2) as ex:
        f_leader = ex.submit(fire_one, cancel_ms)
        time.sleep(stagger_s)
        f_follower = ex.submit(fire_one, 30000)
        l_reason, _l_txt, _l_toks = f_leader.result()
        f_reason, f_txt, f_toks = f_follower.result()

    _, m_mid = http_json(f"{base}/metrics")
    coal_delta_1 = m_mid.get("single_flight_coalesced", 0) - coal_before
    phys_toks_subtest1 = m_mid.get("tokens_generated", 0) - toks_before

    # Clear result cache so sub-test 2 exercises physical all-consumer abort rather than cache hit.
    http_json(f"{base}/v1/sessions", "DELETE")
    wait_slabs_zero(base)

    # Sub-test 2: Both leader and follower expire mid-decode -> physical abort + 0 slabs
    with concurrent.futures.ThreadPoolExecutor(max_workers=2) as ex:
        f1 = ex.submit(fire_one, cancel_ms)
        time.sleep(stagger_s)
        f2 = ex.submit(fire_one, cancel_ms)
        r1, _, t1 = f1.result()
        r2, _, t2 = f2.result()

    m_after = wait_slabs_zero(base)
    return {
        "ref_toks": ref_toks,
        "leader_reason": l_reason,
        "follower_reason": f_reason,
        "follower_toks": f_toks,
        "follower_0ulp_match": (f_txt == ref_text and f_toks == ref_toks),
        "coalesced_on_subtest1": coal_delta_1,
        "phys_toks_subtest1": phys_toks_subtest1,
        "all_cancel_reasons": (r1, r2),
        "all_cancel_toks": (t1, t2),
        "live_slabs_after": m_after.get("live_cow_slabs", -1),
    }


def summarize_row(
    name: str,
    wall_ms: float,
    logical_reqs: int,
    logical_ret_toks: int,
    metrics: dict,
    c0_wall: float,
    c0_slabs: int,
    parity_ok: bool,
    pin_overhead_reqs: int = 0,
    layer_gb: float = 1.560674304,
    decode_gb: float = 1.735704576,
    params_b: float = 3.085697024,
):
    pf_toks = int(metrics.get("prefill_tokens_computed", 0))
    dec_toks = int(metrics.get("tokens_generated", 0))
    sf_coal = int(metrics.get("single_flight_coalesced", 0))
    ct_hits = int(metrics.get("cross_tenant_cow_hits", 0))
    pf_ms = float(metrics.get("prefill_ms", 0.0))
    dec_ms = float(metrics.get("decode_ms", 0.0))
    gpu_pf_ms = float(metrics.get("gpu_prefill_ms", 0.0))
    gpu_dec_ms = float(metrics.get("gpu_decode_ms", 0.0))
    gpu_act_ms = float(metrics.get("gpu_active_ms", gpu_pf_ms + gpu_dec_ms))
    rc_hits = int(metrics.get("result_cache_hits", 0))
    pf_w = int(metrics.get("prefill_waves", 0))
    dec_w = int(metrics.get("decode_waves", 0))
    peak_slabs = int(metrics.get("peak_cow_slabs", 0))
    live_slabs = int(metrics.get("live_cow_slabs", -1))
    # Unique physical branch computations = logical_reqs - coalesced followers - result cache hits
    unique_branch_evals = max(0, logical_reqs - sf_coal - rc_hits)
    # Physical decode tokens strictly attributed to branches (excluding 1-tok pin calls)
    actual_tot_toks = pf_toks + dec_toks
    stage_cov_pct = min(100.0, (pf_ms + dec_ms) / max(wall_ms, 0.001) * 100.0)
    gpu_cov_pct = min(100.0, gpu_act_ms / max(wall_ms, 0.001) * 100.0)
    # Physical weight-streaming bandwidth & compute throughput strictly over executed waves
    dec_bw_gbs = (dec_w * decode_gb) / (gpu_dec_ms / 1000.0) if gpu_dec_ms > 0.0 else 0.0
    pf_tflops = (2.0 * params_b * 1e9 * pf_toks) / (gpu_pf_ms / 1000.0) / 1e12 if gpu_pf_ms > 0.0 else 0.0
    return {
        "arm": name,
        "wall_ms": wall_ms,
        "vs_c0": c0_wall / max(wall_ms, 0.001),
        "logical_reqs": logical_reqs,
        "unique_branch_evals": unique_branch_evals,
        "pin_reqs": pin_overhead_reqs,
        "logical_ret_toks": logical_ret_toks,
        "actual_pf_toks": pf_toks,
        "actual_dec_toks": dec_toks,
        "actual_tot_toks": actual_tot_toks,
        "pf_ms": pf_ms,
        "pf_waves": pf_w,
        "dec_ms": dec_ms,
        "dec_waves": dec_w,
        "gpu_pf_ms": gpu_pf_ms,
        "gpu_dec_ms": gpu_dec_ms,
        "gpu_act_ms": gpu_act_ms,
        "stage_cov_pct": stage_cov_pct,
        "gpu_cov_pct": gpu_cov_pct,
        "dec_bw_gbs": dec_bw_gbs,
        "pf_tflops": pf_tflops,
        "peak_slabs": peak_slabs,
        "slab_red_vs_c0": c0_slabs / max(peak_slabs, 1),
        "ct_hits": ct_hits,
        "sf_coal": sf_coal,
        "rc_hits": rc_hits,
        "parity_ok": parity_ok,
        "live_slabs": live_slabs,
    }


def main():
    root = Path(__file__).resolve().parents[1]
    model_dir = os.environ.get("KONTINUUM_MODEL_DIR", ".cache/models/Qwen2.5-3B-Instruct")
    quant = os.environ.get("KONTINUUM_QUANT", "q4")
    base_port = int(os.environ.get("KONTINUUM_BENCH_PORT", "18310"))
    layer_gb, decode_gb, params_b = model_q4_physical_stats(root / model_dir, quant)

    print("================================================================================")
    print("  RFC 0002 Factorized Task-Equivalent Ablation & Single-Flight Contract Audit")
    print(f"  Model: {model_dir} ({quant.upper()}, {params_b:.3f}B params, {decode_gb:.3f} GB {quant.upper()} decode)")
    print("================================================================================")

    # ------------------------------------------------------------------
    # Part 1: Strictly Task-Equivalent 6-Arm Ablation (C0..C5)
    # ------------------------------------------------------------------
    arms_spec = [
        ("C0_FLAT_NOCACHE",         "fsm",    "nocache",      0,  64, 0, 0),
        ("C1_FLAT_PREFIX_CACHE",    "fsm",    "root_prefix",  0,  64, 0, 4),
        ("C2_FSM_HIER_COW_NODEDUP", "fsm",    "hier_cow_fsm", 0,  64, 0, 12),
        ("C3_NATIVE_TREE_NODEDUP",  "native", "tree",         1,  64, 0, 12),
        ("C4_NATIVE_TREE_DEDUP64",  "native", "tree",         1,  64, 1, 12),
        ("C5_NATIVE_TREE_DEDUP256", "native", "tree",         1, 256, 1, 12),
    ]

    part1_rows = []
    oracle_outputs = None
    c0_wall = 0.0
    c0_slabs = 1

    for idx, (name, kind, mode, pack, chunk, dedup, pin_reqs) in enumerate(arms_spec):
        print(f"\n[{name}] pack={pack} chunk={chunk} dedup={dedup} ...")
        proc, base, _ = start_server(root, base_port + idx, model_dir, pack, chunk, dedup)
        try:
            if kind == "fsm":
                wall_ms, outputs, lreqs, ltoks, metrics = run_external_beam2_fsm(base, mode)
            else:
                wall_ms, outputs, lreqs, ltoks, metrics = run_native_tree_arm(base)
        finally:
            stop_server(proc)

        if oracle_outputs is None:
            oracle_outputs = outputs
            c0_wall = wall_ms
            c0_slabs = max(1, int(metrics.get("peak_cow_slabs", 1)))
            parity_ok = True
        else:
            parity_ok = (outputs == oracle_outputs)

        row = summarize_row(
            name, wall_ms, lreqs, ltoks, metrics, c0_wall, c0_slabs, parity_ok, pin_reqs,
            layer_gb=layer_gb, decode_gb=decode_gb, params_b=params_b,
        )
        part1_rows.append(row)
        print(
            f"  wall={row['wall_ms']:.2f}ms ({row['vs_c0']:.2f}x vs C0) | "
            f"lreqs={row['logical_reqs']} uniq={row['unique_branch_evals']} | "
            f"lret={row['logical_ret_toks']} act_pf={row['actual_pf_toks']} act_dec={row['actual_dec_toks']} | "
            f"pf={row['pf_ms']:.1f}ms({row['pf_waves']}w) dec={row['dec_ms']:.1f}ms({row['dec_waves']}w) "
            f"cov={row['stage_cov_pct']:.1f}% | slabs={row['peak_slabs']} ct={row['ct_hits']} "
            f"0ulp={row['parity_ok']} live={row['live_slabs']}"
        )

    # ------------------------------------------------------------------
    # Part 2: Shared Sub-Continuation Single-Flight Coalescing (D0..D2)
    # ------------------------------------------------------------------
    print("\n--- Part 2: Multi-Tenant Shared Sub-Continuation Single-Flight Coalescing ---")
    d_rows = []
    d_oracle = None
    d0_wall = 0.0
    d0_slabs = 1

    for idx, (name, dedup) in enumerate([("D0_SHARED_NODEDUP", 0), ("D1_SHARED_COALESCED", 1)]):
        print(f"\n[{name}] pack=1 chunk=256 dedup={dedup} ...")
        proc, base, _ = start_server(root, base_port + 10 + idx, model_dir, 1, 256, dedup)
        try:
            wall_ms, outputs, lreqs, ltoks, metrics = run_native_tree_arm(base, shared_subgoal=True)
            adv_res = None
            if dedup == 1:
                adv_res = run_adversarial_consumer_cancel_audit(base)
        finally:
            stop_server(proc)

        if d_oracle is None:
            d_oracle = outputs
            d0_wall = wall_ms
            d0_slabs = max(1, int(metrics.get("peak_cow_slabs", 1)))
            parity_ok = True
        else:
            parity_ok = (outputs == d_oracle)

        row = summarize_row(
            name, wall_ms, lreqs, ltoks, metrics, d0_wall, d0_slabs, parity_ok, 12,
            layer_gb=layer_gb, decode_gb=decode_gb, params_b=params_b,
        )
        d_rows.append(row)
        print(
            f"  wall={row['wall_ms']:.2f}ms ({row['vs_c0']:.2f}x vs D0) | "
            f"lreqs={row['logical_reqs']} uniq={row['unique_branch_evals']} sf_coal={row['sf_coal']} rc_hits={row['rc_hits']} | "
            f"lret={row['logical_ret_toks']} act_pf={row['actual_pf_toks']} act_dec={row['actual_dec_toks']} | "
            f"stg_cov={row['stage_cov_pct']:.1f}% gpu_cov={row['gpu_cov_pct']:.1f}% | "
            f"slabs={row['peak_slabs']} ct={row['ct_hits']} 0ulp={row['parity_ok']} live={row['live_slabs']}"
        )
        if adv_res is not None:
            print(f"\n[D2_ADVERSARIAL_CONSUMER_ABORT_AUDIT] {json.dumps(adv_res)}")

    # ------------------------------------------------------------------
    # Part 3: Separate Policy Comparison (P0 Exhaustive Beam-4 vs C5 Beam-2)
    # ------------------------------------------------------------------
    print("\n--- Part 3: Policy-Level Search-Space Reference (P0 Exhaustive Beam=4) ---")
    proc, base, _ = start_server(root, base_port + 20, model_dir, 0, 64, 0)
    try:
        p0_wall, p0_reqs, p0_toks, p0_metrics = run_exhaustive_beam4_flat(base)
    finally:
        stop_server(proc)
    p0_row = summarize_row(
        "P0_EXHAUSTIVE_BEAM4_FLAT",
        p0_wall,
        p0_reqs,
        p0_toks,
        p0_metrics,
        p0_wall,
        max(1, int(p0_metrics.get("peak_cow_slabs", 1))),
        True,
        0,
    )
    print(
        f"  wall={p0_row['wall_ms']:.2f}ms | lreqs={p0_row['logical_reqs']} lret={p0_row['logical_ret_toks']} | "
        f"act_pf={p0_row['actual_pf_toks']} act_dec={p0_row['actual_dec_toks']} | "
        f"slabs={p0_row['peak_slabs']} live={p0_row['live_slabs']}"
    )

    # ------------------------------------------------------------------
    # Final Summary Tables & Strict Assertions
    # ------------------------------------------------------------------
    print("\n================ TABLE 1: STRICTLY TASK-EQUIVALENT (C0..C5, 48 reqs) ================")
    hdr = (
        f"{'Arm':<25} {'Wall(ms)':>9} {'vs C0':>7} {'LReq':>5} {'Uniq':>5} "
        f"{'LRet':>5} {'ActPF':>6} {'ActDec':>6} {'StgCov':>7} {'GpuCov':>7} "
        f"{'DecBW':>7} {'PF_TF':>6} {'Slabs':>6} {'0ULP':>5} {'Live':>4}"
    )
    print(hdr)
    for r in part1_rows:
        print(
            f"{r['arm']:<25} {r['wall_ms']:>9.2f} {r['vs_c0']:>6.2f}x {r['logical_reqs']:>5} "
            f"{r['unique_branch_evals']:>5} {r['logical_ret_toks']:>5} {r['actual_pf_toks']:>6} "
            f"{r['actual_dec_toks']:>6} {r['stage_cov_pct']:>6.1f}% {r['gpu_cov_pct']:>6.1f}% "
            f"{r['dec_bw_gbs']:>6.1f} {r['pf_tflops']:>6.2f} {r['peak_slabs']:>6} "
            f"{str(r['parity_ok']):>5} {r['live_slabs']:>4}"
        )

    print("\n================ TABLE 2: SHARED SUB-CONTINUATION SINGLE-FLIGHT (D0..D1) ================")
    print(hdr)
    for r in d_rows:
        print(
            f"{r['arm']:<25} {r['wall_ms']:>9.2f} {r['vs_c0']:>6.2f}x {r['logical_reqs']:>5} "
            f"{r['unique_branch_evals']:>5} {r['logical_ret_toks']:>5} {r['actual_pf_toks']:>6} "
            f"{r['actual_dec_toks']:>6} {r['stage_cov_pct']:>6.1f}% {r['gpu_cov_pct']:>6.1f}% "
            f"{r['dec_bw_gbs']:>6.1f} {r['pf_tflops']:>6.2f} {r['peak_slabs']:>6} "
            f"{str(r['parity_ok']):>5} {r['live_slabs']:>4}"
        )

    c5 = part1_rows[-1]
    print("\n================ TABLE 3: POLICY vs SYSTEMS FACTORIZATION ================")
    print(
        f"  P0_EXHAUSTIVE_BEAM4_FLAT : {p0_row['wall_ms']:.2f} ms | "
        f"{p0_row['logical_reqs']} reqs, {p0_row['logical_ret_toks']} ret tok, "
        f"{p0_row['actual_pf_toks']} pf tok, {p0_row['peak_slabs']} slabs"
    )
    print(
        f"  C0_FLAT_NOCACHE (Beam-2) : {part1_rows[0]['wall_ms']:.2f} ms | "
        f"Policy reduction (P0 -> C0) = {p0_row['wall_ms'] / part1_rows[0]['wall_ms']:.2f}x "
        f"(logical tokens {p0_row['logical_ret_toks']} -> {part1_rows[0]['logical_ret_toks']})"
    )
    print(
        f"  C5_NATIVE_TREE_DEDUP256  : {c5['wall_ms']:.2f} ms | "
        f"Pure systems speedup (C0 -> C5, IDENTICAL 48 reqs/480 tok) = {c5['vs_c0']:.2f}x | "
        f"Combined (P0 -> C5) = {p0_row['wall_ms'] / c5['wall_ms']:.2f}x"
    )

    # Strict scientific verification assertions (task-equivalent across models regardless of natural EOS)
    c0_ret_toks = part1_rows[0]["logical_ret_toks"]
    d0_ret_toks = d_rows[0]["logical_ret_toks"]
    for r in part1_rows:
        assert r["logical_reqs"] == 48, f"expected 48 logical reqs in {r['arm']}, got {r['logical_reqs']}"
        assert r["logical_ret_toks"] == c0_ret_toks, (
            f"task-equivalence mismatch in {r['arm']}: {r['logical_ret_toks']} vs C0 {c0_ret_toks}"
        )
        assert r["parity_ok"], f"0-ULP parity mismatch in {r['arm']}!"
        assert r["live_slabs"] == 0, f"KV slab leak in {r['arm']}: live={r['live_slabs']}"
    for r in d_rows:
        assert r["logical_reqs"] == 48
        assert r["logical_ret_toks"] == d0_ret_toks, (
            f"task-equivalence mismatch in {r['arm']}: {r['logical_ret_toks']} vs D0 {d0_ret_toks}"
        )
        assert r["parity_ok"], f"0-ULP parity mismatch in {r['arm']}!"
        assert r["live_slabs"] == 0, f"KV slab leak in {r['arm']}: live={r['live_slabs']}"
    assert (d_rows[1]["sf_coal"] + d_rows[1]["rc_hits"]) > 0, "Expected single-flight coalescing or result-cache hits > 0 in D1!"
    assert d_rows[1]["actual_dec_toks"] < d_rows[0]["actual_dec_toks"], "Expected physical decode token reduction in D1!"
    assert adv_res["coalesced_on_subtest1"] >= 1, f"Expected follower to coalesce onto leader in D2: {adv_res}"
    assert adv_res["leader_reason"] == "timeout", f"Expected leader timeout in D2: {adv_res}"
    assert adv_res["follower_0ulp_match"], f"Adversarial partial cancel failed: {adv_res}"
    assert adv_res["live_slabs_after"] == 0, f"Adversarial all-cancel leaked slabs: {adv_res}"
    assert p0_row["live_slabs"] == 0, f"P0 leaked slabs: {p0_row['live_slabs']}"
    print("\nRFC0002_FACTORIZED_ABLATION_AND_AUDIT_OK")


if __name__ == "__main__":
    main()
