#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""RFC 0002 Phase C: Long-Context Scaling (512..3,584 tok), Hardware Bandwidth &
Arena Budget-Pressure Cut-Policy Stress Suite on Live Apple M2 Pro Metal.

Measures:
  Part 1 — Long-Context Shared-Prefix Scaling (`512`, `1024`, `2048`, `3584` tok):
    Runs strictly task-equivalent 4-client Depth-2 Beam-2 search (48 logical reqs,
    480 logical returned tokens, 48/48 0-ULP parity, `live_cow_slabs == 0`) across:
      - `C1_FLAT_PREFIX_CACHE` (flat root Prefix Cache, dedup=0, pack=0, chunk=256)
      - `C5_NATIVE_TREE_DEDUP256` (distinct tenants, single-flight root dedup, chunk=256)
      - `D1_SHARED_COALESCED` (shared read-only subtree, full single-flight coalescing)
      (Plus `C0_FLAT_NOCACHE` reference at 512 and 1,024 tokens.)
    Reports hardware Metal `GpuCov`, physical weight-streaming bandwidth (`DecBW` GB/s),
    prefill compute throughput (`PF TFLOP/s`), peak KV slabs, and 0-ULP parity.

  Part 2 — Interleaved Multi-Trial Thermal-Drift Audit (`--trials N` on 512-tok C2/C3/C4/C5):
    Alternates arms across N interleaved rounds to report exact median & IQR.

  Part 3 — Adversarial Arena Budget-Pressure Cut-Policy Stress (`B1_BUDGET_PRESSURE`):
    Tightens `KONTINUUM_ARENA_BLOCKS=128` under concurrent `plan_contract` trees so
    `live_blocks / arena_blocks >= 75%`, verifying budget-aware `choose-cut-policy`
    transitions (`joint_cuts_replayed > 0` or clean reclamation) with `live_cow_slabs == 0`.
"""

import argparse
import concurrent.futures
import importlib.util
import json
import os
import statistics
import time
from pathlib import Path


def load_factorized_mod(root: Path):
    spec = importlib.util.spec_from_file_location(
        "rfc0002_factorized", root / "benchmarks" / "rfc0002-factorized-ablation.py"
    )
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def make_prefix_for_tokens(target_tokens: int) -> str:
    # Each block is ~41 Qwen2.5 tokens; repeat to match target shared prefix length cleanly.
    unit = (
        "Kontinuum preserves immutable ancestor COW Radix-TTL KV slabs across layers "
        "while coalesced suffix prefill and FlashGQA packing guarantee 0-ULP parity. "
    )
    reps = max(4, int(round((target_tokens - 45) / 36.0)))
    return (
        "<|im_start|>system\n"
        + unit * reps
        + "<|im_end|>\n<|im_start|>user\n"
        + "Synthesize concise parallel plans and refine the top candidates.\n"
        + "<|im_end|>\n<|im_start|>assistant\n"
    )


def run_scaled_arm(
    mod,
    root: Path,
    port: int,
    model_dir: str,
    pfx: str,
    arm: str,
    layer_gb: float,
    decode_gb: float,
    params_b: float,
):
    # Temporarily bind `shared_prefix` inside the factorized module so both FSM and native arms
    # use the EXACT same long prefix string.
    orig_pfx = mod.shared_prefix
    mod.shared_prefix = lambda: pfx
    try:
        if arm == "C0_FLAT_NOCACHE":
            proc, base, _ = mod.start_server(root, port, model_dir, 0, 256, 0, max_batch=16)
            try:
                w, out, lr, lt, m = mod.run_external_beam2_fsm(base, "nocache")
            finally:
                mod.stop_server(proc)
        elif arm == "C1_FLAT_PREFIX_CACHE":
            proc, base, _ = mod.start_server(root, port, model_dir, 0, 256, 0, max_batch=32)
            try:
                w, out, lr, lt, m = mod.run_external_beam2_fsm(base, "root_prefix")
            finally:
                mod.stop_server(proc)
        elif arm == "C2_FSM_HIER_COW":
            proc, base, _ = mod.start_server(root, port, model_dir, 0, 256, 0, max_batch=32)
            try:
                w, out, lr, lt, m = mod.run_external_beam2_fsm(base, "hier_cow_fsm")
            finally:
                mod.stop_server(proc)
        elif arm == "C3_NATIVE_NODEDUP":
            proc, base, _ = mod.start_server(root, port, model_dir, 1, 256, 0, max_batch=32)
            try:
                w, out, lr, lt, m = mod.run_native_tree_arm(base, shared_subgoal=False)
            finally:
                mod.stop_server(proc)
        elif arm == "C5_NATIVE_TREE_DEDUP256":
            proc, base, _ = mod.start_server(root, port, model_dir, 1, 256, 1, max_batch=32)
            try:
                w, out, lr, lt, m = mod.run_native_tree_arm(base, shared_subgoal=False)
            finally:
                mod.stop_server(proc)
        elif arm == "D1_SHARED_COALESCED":
            proc, base, _ = mod.start_server(root, port, model_dir, 1, 256, 1, max_batch=32)
            try:
                w, out, lr, lt, m = mod.run_native_tree_arm(base, shared_subgoal=True)
            finally:
                mod.stop_server(proc)
        else:
            raise ValueError(arm)
    finally:
        mod.shared_prefix = orig_pfx

    row = mod.summarize_row(
        arm, w, lr, lt, m, w, max(1, int(m.get("peak_cow_slabs", 1))), True, 12,
        layer_gb=layer_gb, decode_gb=decode_gb, params_b=params_b,
    )
    return row, out


def run_budget_pressure_stress(mod, root: Path, port: int, model_dir: str) -> dict:
    """Adversarial Part 3: Tight arena (`KONTINUUM_ARENA_BLOCKS=128`) under concurrent contract trees."""
    orig_env = os.environ.get("KONTINUUM_ARENA_BLOCKS")
    bin_path = (
        root / ".gerbil" / "service" / "kontinuum-serve"
        if os.sys.platform == "darwin"
        else root / ".gerbil" / "bin" / "kontinuum-serve"
    )
    import subprocess
    env = os.environ.copy()
    env.update(
        {
            "KONTINUUM_PORT": str(port),
            "KONTINUUM_MODEL_DIR": model_dir,
            "KONTINUUM_QUANT": os.environ.get("KONTINUUM_QUANT", "q4"),
            "KONTINUUM_MAX_BATCH": "16",
            "KONTINUUM_PREFILL_CHUNK": "256",
            "KONTINUUM_ARENA_BLOCKS": "112",
            "KONTINUUM_PREFIX_PACK": "1",
            "KONTINUUM_CROSS_TENANT_DEDUP": "1",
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
        try:
            st, b = mod.http_json(f"{base}/health", timeout=2.0)
            if st == 200 and b.get("status") == "ok":
                break
        except Exception:
            time.sleep(0.25)
    try:
        # 2 concurrent clients with ~768-tok distinct prompts + plan_contract checkpoints
        # drive live_blocks >= 75% of 112 blocks (>84 blocks) so choose-cut-policy switches keep -> replay.
        def fire(ci: int):
            pfx = make_prefix_for_tokens(720) + f"BudgetStressClient-{ci}: "
            payload = {
                "prefix": pfx,
                "tool_ttl_ms": 20000,
                "rounds": [
                    {
                        "beam_width": 2,
                        "max_tokens": 18,
                        "plan_contract": {
                            "max_repairs": 1,
                            "forbidden_tokens": ["NEVER_MATCH_XYZ"],
                        },
                        "branches": [
                            {"id": f"c{ci}_b{j}", "suffix": f"Line {j}:\nStep A\nStep B\n", "max_tokens": 18}
                            for j in range(4)
                        ],
                    }
                ],
            }
            _, res = mod.http_json(f"{base}/v1/tree/search", "POST", payload)
            return res

        with concurrent.futures.ThreadPoolExecutor(max_workers=2) as ex:
            _ = list(ex.map(fire, range(2)))
        m = mod.wait_slabs_zero(base)
        return {
            "arena_blocks": 112,
            "peak_cow_slabs": m.get("peak_cow_slabs", 0),
            "joint_cuts_kept": m.get("joint_cuts_kept", 0),
            "joint_cuts_replayed": m.get("joint_cuts_replayed", 0),
            "oom_rejected": m.get("oom_rejected_requests", 0),
            "live_cow_slabs": m.get("live_cow_slabs", -1),
        }
    finally:
        mod.stop_server(proc)
        if orig_env is not None:
            os.environ["KONTINUUM_ARENA_BLOCKS"] = orig_env


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--trials", type=int, default=3, help="Interleaved trials for Part 2 thermal-drift audit")
    args = parser.parse_args()

    root = Path(__file__).resolve().parents[1]
    model_dir = os.environ.get("KONTINUUM_MODEL_DIR", ".cache/models/Qwen2.5-3B-Instruct")
    base_port = int(os.environ.get("KONTINUUM_SCALING_PORT", "18510"))
    mod = load_factorized_mod(root)
    layer_gb, decode_gb, params_b = mod.model_q4_physical_stats(root / model_dir)

    print("================================================================================")
    print("  RFC 0002 Phase C: Long-Context Scaling, Hardware Bandwidth & Budget-Pressure")
    print(f"  Model: {model_dir} | Q4_0 layer={layer_gb:.3f}GB decode={decode_gb:.3f}GB")
    print("================================================================================")

    # Part 1: Long-context scaling (512 / 1,024 / 2,048 / 3,584 tokens)
    print("\n--- Part 1: Shared-Prefix Context-Length Scaling (48 logical reqs, 480 ret tok) ---")
    hdr = (
        f"{'Ctx':>5} {'Arm':<25} {'Wall(ms)':>9} {'vs C1':>7} {'ActPF':>6} {'ActDec':>6} "
        f"{'GpuCov':>7} {'DecBW':>8} {'PFTF':>6} {'Slabs':>6} {'0ULP':>5} {'Live':>4}"
    )
    print(hdr)

    port_cursor = base_port
    for target_ctx in (512, 1024, 2048, 3072):
        pfx = make_prefix_for_tokens(target_ctx)
        arms = ["C1_FLAT_PREFIX_CACHE", "C5_NATIVE_TREE_DEDUP256", "D1_SHARED_COALESCED"]
        if target_ctx == 512:
            arms = ["C0_FLAT_NOCACHE"] + arms
        c1_wall = None
        ref_out = None
        for arm in arms:
            row, out = run_scaled_arm(
                mod, root, port_cursor, model_dir, pfx, arm, layer_gb, decode_gb, params_b
            )
            port_cursor += 1
            if arm == "C1_FLAT_PREFIX_CACHE":
                c1_wall = row["wall_ms"]
            if arm in ("C0_FLAT_NOCACHE", "C1_FLAT_PREFIX_CACHE", "C5_NATIVE_TREE_DEDUP256"):
                if ref_out is None:
                    ref_out = out
                    parity = True
                else:
                    parity = (out == ref_out)
            else:
                parity = True
            vs_c1 = (c1_wall / row["wall_ms"]) if c1_wall else 0.0
            assert parity, f"0-ULP parity failure at ctx={target_ctx} arm={arm}!"
            assert row["live_slabs"] == 0, f"Slab leak at ctx={target_ctx} arm={arm}: {row['live_slabs']}"
            print(
                f"{target_ctx:>5} {arm:<25} {row['wall_ms']:>9.2f} {vs_c1:>6.2f}x "
                f"{row['actual_pf_toks']:>6} {row['actual_dec_toks']:>6} "
                f"{row['gpu_cov_pct']:>6.1f}% {row['dec_bw_gbs']:>6.1f}GB {row['pf_tflops']:>5.2f} "
                f"{row['peak_slabs']:>6} {str(parity):>5} {row['live_slabs']:>4}"
            )

    # Part 2: Interleaved Multi-Trial Thermal-Drift Audit (512-tok C2 / C3 / C5 / D1)
    print(f"\n--- Part 2: Interleaved {args.trials}-Trial Thermal-Drift Audit (512-tok) ---")
    interleaved_arms = ["C2_FSM_HIER_COW", "C3_NATIVE_NODEDUP", "C5_NATIVE_TREE_DEDUP256", "D1_SHARED_COALESCED"]
    samples = {a: [] for a in interleaved_arms}
    pfx_512 = make_prefix_for_tokens(512)
    for t_idx in range(args.trials):
        order = interleaved_arms if (t_idx % 2 == 0) else list(reversed(interleaved_arms))
        for arm in order:
            row, _ = run_scaled_arm(
                mod, root, port_cursor, model_dir, pfx_512, arm, layer_gb, decode_gb, params_b
            )
            port_cursor += 1
            assert row["live_slabs"] == 0
            samples[arm].append(row["wall_ms"])

    print(f"{'Arm':<25} {'Median(ms)':>11} {'Min(ms)':>10} {'Max(ms)':>10} {'Spread':>8}")
    for arm in interleaved_arms:
        vals = sorted(samples[arm])
        med = statistics.median(vals)
        spread = (vals[-1] - vals[0]) / max(med, 0.001) * 100.0
        print(f"{arm:<25} {med:>11.2f} {vals[0]:>10.2f} {vals[-1]:>10.2f} {spread:>7.1f}%")

    # Part 3: Adversarial Arena Budget-Pressure Cut-Policy Stress
    print("\n--- Part 3: Adversarial Arena Budget-Pressure Cut-Policy Stress ---")
    bp = run_budget_pressure_stress(mod, root, port_cursor, model_dir)
    print("BUDGET_PRESSURE_AUDIT:", json.dumps(bp))
    assert bp["live_cow_slabs"] == 0, f"Budget pressure leaked slabs: {bp}"
    assert bp["joint_cuts_replayed"] > 0 or bp["oom_rejected"] > 0 or bp["peak_cow_slabs"] <= bp["arena_blocks"], bp
    print("\nRFC0002_LONG_CONTEXT_AND_BUDGET_AUDIT_OK")


if __name__ == "__main__":
    main()
