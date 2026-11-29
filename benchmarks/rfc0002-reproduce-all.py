#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""RFC 0002 One-Command Reproducible Verification & Artifact Summary Runner.

Executes the full Kontinuum RFC 0002 verification matrix sequentially with zero
GPU contention and emits a machine-readable JSON + Markdown summary receipt:

  1. Formal Proofs: Lean 4 (`ContinuationKV`, `TreeCancelRadixRefinement`,
     `MultiLevelTreeRefinement`, `ContinuationTreeContract` [18 theorems]) +
     Quint (`tree_cancel_radix_release.qnt`).
  2. Live Multi-Backend Integration Matrix (13 suites): tree serving, Depth-2
     search, 32-branch cross-tenant dedup, selective live fact invalidation,
     merge-key adversarial negative controls, mixed R/W linear tool DAG,
     linearizable HTTP 503 backpressure + tree admission reservation + Q4_0
     0-ULP parity, PLAS + Fast-Lane + SRPF HoL fairness, batch-invariant GPU
     sampling + exact masked logprobs + stop sequences + logprob-guided tree
     search, two-tier HBM<->Host DRAM KV offload/restore + post-decode pin +
     SSE stop, Byte-Level DFA `response_format` structured outputs, online
     `kernel/tile-schedule` solver, and portable C11 CPU Q4_0 + CPU vs Metal
     cross-backend parity.
  3. Optional Full Ablation Matrix (`--full`): factorized `C0..C5` + `D0..D2`
     + `P0` across Q4_0 / FP16 and long-context scaling (`512..3,072` tok).
"""

import argparse
import json
import os
import subprocess
import sys
import time
from pathlib import Path

try:
    os.set_blocking(sys.stdout.fileno(), True)
except Exception:
    pass


def run_step(name: str, cmd: list[str], cwd: Path, env: dict) -> dict:
    print(f"\n>>> [{name}] {' '.join(cmd)}")
    t0 = time.perf_counter()
    res = subprocess.run(cmd, cwd=str(cwd), env=env, capture_output=True, text=True)
    dt = time.perf_counter() - t0
    tail = "\n".join((res.stdout + "\n" + res.stderr).strip().splitlines()[-12:])
    status = "PASS" if res.returncode == 0 else f"FAIL({res.returncode})"
    print(f"    -> {status} ({dt:.2f}s)")
    if res.returncode != 0:
        print(tail)
    return {"name": name, "status": status, "rc": res.returncode, "elapsed_s": round(dt, 2), "tail": tail}


def main() -> int:
    ap = argparse.ArgumentParser(description="RFC 0002 reproducible verification matrix runner")
    ap.add_argument("--model-dir", default=os.environ.get("KONTINUUM_MODEL_DIR", ".cache/models/Qwen2.5-3B-Instruct"))
    ap.add_argument("--quant", default=os.environ.get("KONTINUUM_QUANT", "q4"))
    ap.add_argument("--full", action="store_true", help="Also run factorized ablation & scaling benchmarks")
    ap.add_argument("--out-json", default="", help="Optional path to write JSON receipt")
    args = ap.parse_args()

    root = Path(__file__).resolve().parents[1]
    env = os.environ.copy()
    env["KONTINUUM_MODEL_DIR"] = args.model_dir
    env["KONTINUUM_QUANT"] = args.quant

    steps: list[tuple[str, list[str]]] = [
        ("lean-continuation-kv", ["lean", "dev/proofs/lean/ContinuationKV.lean"]),
        ("lean-tree-cancel", ["lean", "dev/proofs/lean/TreeCancelRadixRefinement.lean"]),
        ("lean-multilevel", ["lean", "dev/proofs/lean/MultiLevelTreeRefinement.lean"]),
        ("lean-tree-contract-19", ["lean", "dev/proofs/lean/ContinuationTreeContract.lean"]),
        (
            "quint-tree-cancel",
            [
                "quint",
                "test",
                "--backend=typescript",
                "dev/proofs/quint/continuation-kv-lifecycle/tree_cancel_radix_release.qnt",
            ],
        ),
        ("metal-backpressure-0ulp", [sys.executable, "t/integration/http/test_backpressure_and_0ulp.py"]),
        ("metal-sampling-logprobs", [sys.executable, "t/integration/http/test_sampling_logprobs_and_stop.py"]),
        ("metal-kv-offload-sse", [sys.executable, "t/integration/http/test_kv_offload_and_multiturn_sse.py"]),
        ("metal-dfa-structured", [sys.executable, "t/integration/http/test_dfa_structured_outputs.py"]),
        ("metal-openai-tools-dfa", [sys.executable, "t/integration/http/test_openai_tool_calling_dfa.py"]),
        ("metal-tile-solver", [sys.executable, "t/integration/http/test_tile_schedule_online_solver.py"]),
        ("cpu-q4-cross-backend", [sys.executable, "t/integration/http/test_cpu_backend_q4_and_parity.py"]),
        ("metal-plas-hol-fairness", [sys.executable, "t/integration/http/test_plas_hol_fairness.py"]),
        ("metal-tree-serve", [sys.executable, "t/integration/http/test_tree_serve.py"]),
        ("metal-tree-search", [sys.executable, "t/integration/http/test_tree_search.py"]),
        ("metal-tree-scale-contract", [sys.executable, "t/integration/http/test_tree_scale_and_contract.py"]),
        ("metal-live-fact-inv", [sys.executable, "t/integration/http/test_tree_live_fact_invalidation.py"]),
        ("metal-merge-adversarial", [sys.executable, "t/integration/http/test_merge_contract_adversarial.py"]),
        ("metal-mixed-rw-dag", [sys.executable, "t/integration/http/test_mixed_rw_dag.py"]),
    ]
    if args.full:
        steps.append(("bench-factorized", [sys.executable, "benchmarks/rfc0002-factorized-ablation.py"]))
        steps.append(
            ("bench-long-context", [sys.executable, "benchmarks/rfc0002-long-context-scaling.py", "--trials", "3"])
        )

    receipts = []
    t_all0 = time.perf_counter()
    for name, cmd in steps:
        r = run_step(name, cmd, root, env)
        receipts.append(r)
        if r["rc"] != 0:
            break

    total_s = round(time.perf_counter() - t_all0, 2)
    passed = sum(1 for r in receipts if r["rc"] == 0)
    ok = (passed == len(steps))

    print("\n================ RFC 0002 REPRODUCIBILITY SUMMARY ================")
    print(f"Model: {args.model_dir} ({args.quant.upper()}) | Mode: {'FULL' if args.full else 'GATE'}")
    print(f"| {'Step':<28} | {'Status':<8} | {'Elapsed(s)':>10} |")
    print(f"|{'-' * 30}|{'-' * 10}|{'-' * 12}|")
    for r in receipts:
        print(f"| {r['name']:<28} | {r['status']:<8} | {r['elapsed_s']:>10.2f} |")
    print(f"Total: {passed}/{len(steps)} passed in {total_s:.2f}s")

    if args.out_json:
        Path(args.out_json).write_text(
            json.dumps(
                {
                    "model_dir": args.model_dir,
                    "quant": args.quant,
                    "full": args.full,
                    "passed": passed,
                    "total": len(steps),
                    "total_s": total_s,
                    "steps": receipts,
                },
                indent=2,
            ),
            encoding="utf-8",
        )

    if not ok:
        return 1
    print("RFC0002_REPRODUCE_ALL_OK")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
