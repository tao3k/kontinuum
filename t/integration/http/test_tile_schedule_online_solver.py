#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""Live Metal Integration Suite for Foundation B (RFC 0002):
Online `kernel/tile-schedule` Composable Schedule Solver & Hardware-Agnostic
`online-exec-plan` Integration inside `kontinuum-serve` (ZERO new `/v1/*` routes).

Verifies on live Apple M2 Pro Metal (`Qwen2.5-3B-Instruct Q4_0`):
  1. `/health` advertises `tile_schedule_solver="kernel/tile-schedule"`,
     `exec_plan_backend="metal"`, `exec_plan_pack_width=8`, and budget-validated
     `exec_plan_prefill_chunk`.
  2. Ample Arena (`arena_blocks=512`): multi-clause contracted generation invokes
     the live `evaluate-layout-trace` solver (`solver_invocations >= 2`), retains
     COW cuts (`joint_cuts_kept >= 2`), accumulates positive solver-estimated
     latency savings (`solver_estimated_saved_us > 0`), calibrates live GPU
     prefill/decode telemetry (`live_prefill_us_per_tok > 0`,
     `live_decode_us_per_wave > 0`), and reclaims to `hbm=0 dram=0`.
  3. Tight Arena (`arena_blocks=44`, concurrent contracted branches): real H2
     tight-budget regime triggers automatic solver flip to `joint_cuts_replayed >= 1`
     so concurrent contracted branches complete cleanly with 0 OOMs and
     `live_cow_slabs=0`, `dram_live_slabs=0`.
"""

import concurrent.futures
import json
import os
import socket
import subprocess
import sys
import time
import urllib.request

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", ".."))
SERVE_BIN = (
    os.path.join(ROOT, ".gerbil", "service", "kontinuum-serve")
    if sys.platform == "darwin"
    else os.path.join(ROOT, ".gerbil", "bin", "kontinuum-serve")
)
MODEL_DIR = os.environ.get(
    "KONTINUUM_MODEL_DIR",
    os.path.join(ROOT, ".cache", "models", "Qwen2.5-3B-Instruct"),
)
QUANT = os.environ.get("KONTINUUM_QUANT", "q4")


def free_port() -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def http_json(port: int, path: str, payload=None, method=None, timeout=120):
    url = f"http://127.0.0.1:{port}{path}"
    data = json.dumps(payload).encode("utf-8") if payload is not None else None
    req = urllib.request.Request(
        url,
        data=data,
        method=method or ("POST" if data is not None else "GET"),
        headers={"Content-Type": "application/json"} if data is not None else {},
    )
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return resp.status, json.loads(resp.read().decode("utf-8"))


def start_server(port: int, arena_blocks: int, max_batch: int = 8):
    env = os.environ.copy()
    env.update(
        {
            "KONTINUUM_PORT": str(port),
            "KONTINUUM_MODEL_DIR": MODEL_DIR,
            "KONTINUUM_QUANT": QUANT,
            "KONTINUUM_MAX_BATCH": str(max_batch),
            "KONTINUUM_ARENA_BLOCKS": str(arena_blocks),
            "KONTINUUM_JOINT_POLICY": "auto",
            "KONTINUUM_PREFILL_CHUNK": "128",
            "KONTINUUM_RESULT_CACHE_TTL_MS": "0",
        }
    )
    log_f = open(f"/tmp/kont_tile_solver_{port}.log", "wb")
    proc = subprocess.Popen(
        [SERVE_BIN, "-:p8,max-heap=4G"],
        env=env,
        stdout=log_f,
        stderr=subprocess.STDOUT,
    )
    t0 = time.time()
    while time.time() - t0 < 90:
        if proc.poll() is not None:
            log_f.close()
            raise RuntimeError(f"Server exited early with rc={proc.returncode}")
        try:
            st, body = http_json(port, "/health", timeout=3)
            if st == 200 and body.get("status") == "ok":
                return proc, log_f, body
        except Exception:
            pass
        time.sleep(0.25)
    proc.kill()
    log_f.close()
    raise TimeoutError("Server did not become ready")


def stop_server(proc, log_f):
    proc.terminate()
    try:
        proc.wait(timeout=10)
    except Exception:
        proc.kill()
    log_f.close()


def main():
    # --- Sub-test 1 & 2: Ample arena (`arena_blocks=512`) -> solver keeps cuts & calibrates ---
    port1 = free_port()
    proc1, log1, health1 = start_server(port1, arena_blocks=512, max_batch=8)
    try:
        assert health1.get("tile_schedule_solver") == "kernel/tile-schedule", health1
        assert health1.get("exec_plan_backend") == "metal", health1
        assert health1.get("exec_plan_pack_width") == 8, health1
        assert health1.get("exec_plan_prefill_chunk") == 128, health1
        print(
            f"[sub-test 1] solver_health_ok | solver={health1['tile_schedule_solver']} "
            f"backend={health1['exec_plan_backend']} pack_w={health1['exec_plan_pack_width']} "
            f"pf_chunk={health1['exec_plan_prefill_chunk']}"
        )

        # Two concurrent multi-clause contracted requests trigger paired solver decisions!
        contract = {"forbidden_tokens": ["FORBIDDEN_XYZ"], "max_repairs": 2}

        def run_contracted(i: int):
            return http_json(
                port1,
                "/v1/completions",
                {
                    "prompt": f"Plan #{i}: list 4 numbered short action items, one per line:\n1.",
                    "max_tokens": 48,
                    "temperature": 0.0,
                    "plan_contract": contract,
                },
            )

        with concurrent.futures.ThreadPoolExecutor(max_workers=2) as ex:
            futs = [ex.submit(run_contracted, i) for i in range(2)]
            res = [f.result() for f in futs]
        for sc, bd in res:
            assert sc == 200, (sc, bd)

        _, m1 = http_json(port1, "/metrics")
        assert m1["solver_invocations"] >= 4, m1
        assert m1["joint_cuts_kept"] >= 4, m1
        assert m1["solver_paired_decisions"] >= 1, m1
        assert m1["solver_estimated_saved_us"] > 0, m1
        assert m1["live_prefill_us_per_tok"] > 0, m1
        assert m1["live_decode_us_per_wave"] > 0, m1
        assert m1["live_cow_slabs"] == 0 and m1["dram_live_slabs"] == 0, m1
        print(
            f"[sub-test 2] ample_arena_solver_ok | invocations={m1['solver_invocations']} "
            f"kept={m1['joint_cuts_kept']} paired={m1['solver_paired_decisions']} "
            f"saved_us={m1['solver_estimated_saved_us']} "
            f"pf_us_tok={m1['live_prefill_us_per_tok']} dec_us_wave={m1['live_decode_us_per_wave']} "
            f"hbm=0 dram=0"
        )
    finally:
        stop_server(proc1, log1)

    # --- Sub-test 3: Tight arena (`arena_blocks=72`) -> H2 automatic solver flip to `replay` ---
    port2 = free_port()
    proc2, log2, health2 = start_server(port2, arena_blocks=72, max_batch=6)
    try:
        assert health2.get("tile_schedule_solver") == "kernel/tile-schedule", health2
        # Build 4 distinct ~120-token prompts (~8 slabs each => ~32-36 live slabs > tight keep cap!)
        filler = " ".join(f"item{k}:ok" for k in range(32))
        contract = {"forbidden_tokens": ["NEVER_APPEAR_999"], "max_repairs": 1}

        def run_tight(i: int):
            return http_json(
                port2,
                "/v1/completions",
                {
                    "prompt": f"Batch-{i} context ({filler}). List 4 short steps, one per line:\n1.",
                    "max_tokens": 44,
                    "temperature": 0.0,
                    "plan_contract": contract,
                },
            )

        with concurrent.futures.ThreadPoolExecutor(max_workers=4) as ex:
            futs = [ex.submit(run_tight, i) for i in range(4)]
            res2 = [f.result() for f in futs]
        for sc, bd in res2:
            assert sc == 200, (sc, bd)

        _, m2 = http_json(port2, "/metrics")
        assert m2["oom_rejected_requests"] == 0, m2
        assert m2["solver_invocations"] >= 6, m2
        assert m2["joint_cuts_replayed"] >= 1, (
            f"Expected tight-arena H2 solver flip to replay, got {m2}"
        )
        assert m2["live_cow_slabs"] == 0 and m2["dram_live_slabs"] == 0, m2
        print(
            f"[sub-test 3] tight_arena_h2_flip_ok | arena=72 oom=0 "
            f"invocations={m2['solver_invocations']} kept={m2['joint_cuts_kept']} "
            f"replayed={m2['joint_cuts_replayed']} paired={m2['solver_paired_decisions']} "
            f"hbm=0 dram=0"
        )
        print("TILE_SCHEDULE_ONLINE_SOLVER_OK")
    finally:
        stop_server(proc2, log2)


if __name__ == "__main__":
    main()
