#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""RFC 0002 Phase C3: Mixed Read/Write Tool DAG Adversarial Integration Suite.

Verifies end-to-end on live Apple M2 Pro Metal (`Qwen2.5-3B-Instruct Q4_0`) that
Kontinuum's Continuation Execution Tree Optimization Contract simultaneously:
  1. Coalesces shared pure read-only verification branches (`single_flight_coalesced +
     result_cache_hits > 0`, 0 duplicate GPU tokens, 0-ULP parity).
  2. Isolates linear external tool writes (`POST /v1/writes/commit`): duplicate
     `write_id` commits are strictly idempotent (`external_writes_committed == 1`),
     and committed write receipts survive subsequent plan rollbacks monotonically
     (`external_writes_preserved >= 1`).
  3. Isolates branch-private `plan_contract` rollbacks and selective mid-flight
     fact invalidation (`POST /v1/facts/update` on `Q-1001` only): invalidates
     ONLY dependent branches, leaves unrelated branches at 0 invalidations / 0
     repairs, never serves stale cache entries to stateful contract branches,
     and reclaims every KV slab (`live_cow_slabs == 0`).
"""

import concurrent.futures
import json
import os
import subprocess
import sys
import threading
import time
import urllib.request
from pathlib import Path


def http_json(url: str, method: str = "GET", payload=None, timeout: float = 120.0):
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
            "KONTINUUM_PREFILL_CHUNK": "256",
            "KONTINUUM_ARENA_BLOCKS": "1024",
            "KONTINUUM_PREFIX_PACK": "1",
            "KONTINUUM_CROSS_TENANT_DEDUP": "1",
            "KONTINUUM_RESULT_CACHE_TTL_MS": "30000",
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


def main():
    root = Path(__file__).resolve().parents[3]
    model_dir = os.environ.get("KONTINUUM_MODEL_DIR", ".cache/models/Qwen2.5-3B-Instruct")
    port = int(os.environ.get("KONTINUUM_TEST_PORT", "18435"))

    proc, base, _ = start_server(root, port, model_dir)
    try:
        # Step 1: Seed live facts (`Q-1001`, `Q-2002`) and commit an idempotent linear external write
        http_json(f"{base}/v1/facts/update", "POST", {"id": "Q-1001", "valid": True, "price": 120.0, "label": "supplier-a"})
        http_json(f"{base}/v1/facts/update", "POST", {"id": "Q-2002", "valid": True, "price": 140.0, "label": "supplier-b"})

        w_payload = {
            "write_id": "W-DAG-001",
            "request_id": "dag-init",
            "tool": "reserve_inventory",
            "fact_id": "Q-2002",
            "arguments": {"sku": "GPU-SLAB-01", "qty": 1},
        }
        st_w1, res_w1 = http_json(f"{base}/v1/writes/commit", "POST", w_payload)
        st_w2, res_w2 = http_json(f"{base}/v1/writes/commit", "POST", w_payload)
        assert st_w1 == 200 and st_w2 == 200
        _, writes_list = http_json(f"{base}/v1/writes")
        assert len(writes_list.get("writes", [])) == 1, f"Idempotent write duplicated: {writes_list}"

        # Step 2: Shared Pure Read-Only Subtree (2 concurrent tenants -> must coalesce/memoize!)
        read_pfx = (
            "<|im_start|>system\nYou audit read-only supply-chain quotes deterministically.<|im_end|>\n"
            "<|im_start|>user\nSummarize quote validation checks in one short line.<|im_end|>\n"
            "<|im_start|>assistant\n"
        )
        read_payload = {
            "prefix": read_pfx,
            "tool_ttl_ms": 20000,
            "rounds": [
                {
                    "beam_width": 1,
                    "max_tokens": 10,
                    "branches": [
                        {"id": "chk_a", "suffix": "Check A: ", "max_tokens": 10},
                        {"id": "chk_b", "suffix": "Check B: ", "max_tokens": 10},
                    ],
                }
            ],
        }
        with concurrent.futures.ThreadPoolExecutor(max_workers=2) as ex:
            r_res = list(ex.map(lambda _: http_json(f"{base}/v1/tree/search", "POST", read_payload)[1], range(2)))
        r0_texts = [b["text"] for b in r_res[0]["rounds"][0]["branches"]]
        r1_texts = [b["text"] for b in r_res[1]["rounds"][0]["branches"]]
        assert r0_texts == r1_texts, "Shared pure read-only DAG branches broke 0-ULP parity!"
        _, m_after_read = http_json(f"{base}/metrics")
        saved_pure = m_after_read["single_flight_coalesced"] + m_after_read["result_cache_hits"]
        assert saved_pure >= 1, f"Expected pure read-only sharing >= 1, got {m_after_read}"

        # Step 3: Mixed Stateful Contract Tree + Mid-Flight Selective Fact Invalidation on Q-1001
        hits_before_rw = m_after_read["result_cache_hits"]
        dag_pfx = (
            "<|im_start|>system\nOutput concise one-line JSON purchase actions referencing live quote IDs.<|im_end|>\n"
            "<|im_start|>user\nPlan quote selection using Q-1001 or Q-2002 under budget 200.<|im_end|>\n"
            "<|im_start|>assistant\n"
        )
        rw_payload = {
            "prefix": dag_pfx,
            "tool_ttl_ms": 20000,
            "rounds": [
                {
                    "beam_width": 2,
                    "max_tokens": 20,
                    "branches": [
                        {
                            "id": "watch_q1_a",
                            "suffix": "{\"quote\":\"Q-1001\", \"note\":\"",
                            "max_tokens": 20,
                            "plan_contract": {
                                "max_budget": 200,
                                "max_repairs": 2,
                                "watch_facts": ["Q-1001"],
                                "use_live_facts": True,
                            },
                        },
                        {
                            "id": "watch_q2_a",
                            "suffix": "{\"quote\":\"Q-2002\", \"note\":\"",
                            "max_tokens": 20,
                            "plan_contract": {
                                "max_budget": 200,
                                "max_repairs": 2,
                                "watch_facts": ["Q-2002"],
                                "use_live_facts": True,
                            },
                        },
                    ],
                }
            ],
        }

        def mutate_q1_midflight():
            # Poll `/v1/facts` until `watch_q1_a` has bound Q-1001, eliminating any sleep race!
            deadline = time.time() + 10.0
            while time.time() < deadline:
                _, fl = http_json(f"{base}/v1/facts")
                for fe in fl.get("facts", []):
                    if fe.get("id") == "Q-1001" and fe.get("active_dependents", 0) >= 1:
                        http_json(
                            f"{base}/v1/facts/update",
                            "POST",
                            {"id": "Q-1001", "valid": False, "price": 999.0, "label": "revoked-midflight"},
                        )
                        return
                time.sleep(0.02)

        mut_t = threading.Thread(target=mutate_q1_midflight)
        mut_t.start()
        st_rw, rw_res = http_json(f"{base}/v1/tree/search", "POST", rw_payload)
        mut_t.join()
        assert st_rw == 200, f"Mixed RW tree failed: {st_rw}"

        branches = {b["id"]: b for b in rw_res["rounds"][0]["branches"]}
        q1_pv = branches["watch_q1_a"].get("plan_verification", {})
        q2_pv = branches["watch_q2_a"].get("plan_verification", {})
        assert q1_pv.get("fact_invalidations", 0) >= 1, f"Expected Q-1001 selective invalidation: {q1_pv}"
        assert q2_pv.get("fact_invalidations", 0) == 0, f"Unrelated Q-2002 falsely invalidated: {q2_pv}"
        assert q2_pv.get("repairs", 0) == 0, f"Unrelated Q-2002 falsely repaired: {q2_pv}"
        assert q1_pv.get("external_writes_preserved", 0) >= 1, f"External write lost across rollback: {q1_pv}"

        m_final = wait_slabs_zero(base)
        assert m_final["result_cache_hits"] == hits_before_rw, "Stateful RW branch falsely hit result cache!"
        assert m_final["external_writes_committed"] == 1, f"Write ledger count mutated: {m_final}"
        assert m_final["live_cow_slabs"] == 0, f"KV slab leak after mixed RW DAG: {m_final['live_cow_slabs']}"

        print(
            f"MIXED_RW_DAG_OK | pure_saved={saved_pure} (coal={m_after_read['single_flight_coalesced']}, "
            f"rc={m_after_read['result_cache_hits']}) | q1_invs={q1_pv['fact_invalidations']} | "
            f"q2_invs={q2_pv['fact_invalidations']} | writes_preserved={q1_pv['external_writes_preserved']} | "
            f"gpu_active_ms={m_final['gpu_active_ms']:.2f} | live_cow_slabs={m_final['live_cow_slabs']}"
        )
    finally:
        stop_server(proc)


if __name__ == "__main__":
    main()
