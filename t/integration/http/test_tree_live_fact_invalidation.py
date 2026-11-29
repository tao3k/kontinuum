#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""Live M2 Pro Metal test for mid-tree selective external fact invalidation.

Verifies on live Qwen2.5-3B-Instruct Q4_0 inside `POST /v1/tree/search`:
  1. Seed two live resident facts (`Q1` and `Q2`) via `POST /v1/facts/update`.
  2. Launch a Depth-2 tree search whose Round-0 branches split into two dependency
     cohorts: (`q1_a`, `q1_b`) watch `Q1` and (`q2_a`, `q2_b`) watch `Q2`.
  3. Mid-flight during Round-0 GPU decoding, mutate ONLY `Q1` (`valid=False`,
     `price=999`) via `POST /v1/facts/update`.
  4. Verify selective invalidation isolation:
     - `Q1`-dependent branches observe `fact_invalidations >= 1` and trigger
       selective mid-stream `:std/control` rollback / repair;
     - `Q2`-dependent sibling branches observe `fact_invalidations == 0` and
       `repairs == 0` (completely undisturbed inside the same Metal batch!);
     - Depth-1 expands with 100% hierarchical COW hits (`d1_pin_hits == 2/2`,
       `d1_hits == 8/8`) and zero slab leaks (`live_cow_slabs == 0`).
"""

import json
import os
import subprocess
import sys
import threading
import time
import urllib.request
from pathlib import Path


def http_json(url: str, method: str = "GET", payload=None, timeout: float = 180.0):
    data = None if payload is None else json.dumps(payload).encode("utf-8")
    headers = {"Content-Type": "application/json"} if data is not None else {}
    req = urllib.request.Request(url, data=data, headers=headers, method=method)
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return resp.status, json.loads(resp.read().decode("utf-8"))


def start_server(root: Path, port: int, model_dir: str):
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
            "KONTINUUM_MAX_BATCH": "16",
            "KONTINUUM_ARENA_BLOCKS": "2048",
            "KONTINUUM_PREFIX_PACK": "1",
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


def main():
    root = Path(__file__).resolve().parents[3]
    model_dir = os.environ.get("KONTINUUM_MODEL_DIR", ".cache/models/Qwen2.5-3B-Instruct")

    proc, base, _ = start_server(root, 18965, model_dir)
    try:
        # 1. Seed two independent live facts Q1 and Q2
        st1, _ = http_json(
            f"{base}/v1/facts/update",
            "POST",
            {"id": "Q1", "valid": True, "price": 100, "label": "vendor-alpha"},
        )
        st2, _ = http_json(
            f"{base}/v1/facts/update",
            "POST",
            {"id": "Q2", "valid": True, "price": 120, "label": "vendor-beta"},
        )
        assert st1 == 200 and st2 == 200

        # 2. Schedule mid-flight mutation of ONLY Q1 once Round-0 branches are active
        mut_result = {}

        def mutate_q1_midflight():
            # Wait until Round-0 branches enter active decoding (active_requests >= 2)
            t_wait = time.time() + 20.0
            while time.time() < t_wait:
                _, m = http_json(f"{base}/metrics", timeout=5.0)
                if m.get("active_requests", 0) >= 2:
                    time.sleep(0.35)
                    break
                time.sleep(0.05)
            st_u, body_u = http_json(
                f"{base}/v1/facts/update",
                "POST",
                {"id": "Q1", "valid": False, "price": 999, "label": "vendor-alpha-revoked"},
            )
            mut_result["status"] = st_u
            mut_result["body"] = body_u

        mut_thread = threading.Thread(target=mutate_q1_midflight, daemon=True)
        mut_thread.start()

        # 3. Execute Depth-2 tree search with split fact-dependency cohorts (Q1 vs Q2)
        payload = {
            "messages": [
                {
                    "role": "system",
                    "content": "You are a concise planning agent. Produce short structured lines.",
                },
                {
                    "role": "user",
                    "content": (
                        "Draft a concise two-line procurement recommendation explaining vendor choice "
                        "and fallback routing."
                    ),
                },
            ],
            "tool_ttl_ms": 30000,
            "rounds": [
                {
                    "beam_width": 2,
                    "max_tokens": 36,
                    "branches": [
                        {
                            "id": "q1_a",
                            "suffix": "Quote Q1 option A:\n",
                            "max_tokens": 36,
                            "plan_contract": {
                                "watch_facts": ["Q1"],
                                "use_live_facts": True,
                                "max_repairs": 2,
                            },
                        },
                        {
                            "id": "q1_b",
                            "suffix": "Quote Q1 option B:\n",
                            "max_tokens": 36,
                            "plan_contract": {
                                "watch_facts": ["Q1"],
                                "use_live_facts": True,
                                "max_repairs": 2,
                            },
                        },
                        {
                            "id": "q2_a",
                            "suffix": "Quote Q2 option A:\n",
                            "max_tokens": 36,
                            "plan_contract": {
                                "watch_facts": ["Q2"],
                                "use_live_facts": True,
                                "max_repairs": 2,
                            },
                        },
                        {
                            "id": "q2_b",
                            "suffix": "Quote Q2 option B:\n",
                            "max_tokens": 36,
                            "plan_contract": {
                                "watch_facts": ["Q2"],
                                "use_live_facts": True,
                                "max_repairs": 2,
                            },
                        },
                    ],
                },
                {
                    "beam_width": 1,
                    "max_tokens": 12,
                    "branches": [
                        {"id": "f0", "suffix": "\nFinalize 0: ", "max_tokens": 12},
                        {"id": "f1", "suffix": "\nFinalize 1: ", "max_tokens": 12},
                        {"id": "f2", "suffix": "\nFinalize 2: ", "max_tokens": 12},
                        {"id": "f3", "suffix": "\nFinalize 3: ", "max_tokens": 12},
                    ],
                },
            ],
        }
        st_s, res = http_json(f"{base}/v1/tree/search", "POST", payload)
        mut_thread.join(timeout=10.0)
        _, metrics = http_json(f"{base}/metrics")
    finally:
        stop_server(proc)

    assert st_s == 200, f"tree search failed: {st_s}"
    assert mut_result.get("status") == 200, mut_result

    r0 = res["rounds"][0]
    r1 = res["rounds"][1]
    sm = res["search_metrics"]
    bmap = {b["id"]: b for b in r0["branches"]}

    q1_invs = sum(bmap[k]["plan_verification"]["fact_invalidations"] for k in ("q1_a", "q1_b"))
    q2_invs = sum(bmap[k]["plan_verification"]["fact_invalidations"] for k in ("q2_a", "q2_b"))
    q2_reps = sum(bmap[k]["repairs"] for k in ("q2_a", "q2_b"))

    assert metrics["selective_fact_invalidations"] >= 2, metrics
    assert q1_invs >= 2, f"expected Q1 cohort invalidations >= 2, got {q1_invs}: {bmap}"
    assert q2_invs == 0, f"Q2 cohort should NOT be invalidated: {bmap}"
    assert q2_reps == 0, f"Q2 cohort should NOT be repaired: {bmap}"
    assert r1["pin_radix_hits"] == 2, r1
    assert r1["branch_radix_hits"] == 8, r1
    assert sm["live_cow_slabs"] == 0, sm
    assert metrics["live_cow_slabs"] == 0, metrics

    print(
        f"LIVE_TREE_FACT_INVALIDATION_OK | q1_invs={q1_invs} | q2_invs={q2_invs} "
        f"| q2_repairs={q2_reps} | total_repairs={sm['plan_repairs']} "
        f"| selective_invs={metrics['selective_fact_invalidations']} "
        f"| d1_pin_hits={r1['pin_radix_hits']}/2 | d1_hits={r1['branch_radix_hits']}/8 "
        f"| wall_ms={sm['wall_ms']:.2f} | winner={res['winner']['id']} "
        f"| live_cow_slabs={metrics['live_cow_slabs']}"
    )


if __name__ == "__main__":
    main()
