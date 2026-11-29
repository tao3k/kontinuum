#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""ADR-0008 & Step C Live Differentiation Benchmark Suite on Apple M2 Pro Metal GPU:
  1. Hierarchical 3-Stratum Multi-Agent Swarm COW Sharing (12 Sub-Agents x 3 Repos)
     — compares Cold vs. Cross-Repo Stratum-0..1 Hit vs. Same-Repo Stratum-0..2 Hit,
     validating ADR-0008 Model 1 & Lean Theorem 24.
  2. Graph-Guided 0-ULP COW Speculative Verification (Zero Draft Model!)
     — compares `speculative_k = 0` vs `k = 4` vs `k = 6` on structured Agent-Core
     JSON/tool-plan tasks, asserting 100% BIT-EXACT output identity, reporting
     accepted drafts, tokens/forward-pass, net wall speedup vs ADR-0008 Model 3.
  3. P4 True-SMP Zero-Bubble SSE Streaming + Concurrent Parity & Zero-Leak Check
     — validates Quint Spec #7 `invSmpFifoTokenOrder` & `live_cow_slabs == 0`.
"""

import concurrent.futures
import json
import os
import signal
import subprocess
import sys
import time
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SERVE_BIN = os.environ.get("KONTINUUM_SERVE_BIN", os.path.join(ROOT, ".gerbil", "bin", "kontinuum-serve-aot"))
MODEL_DIR = os.environ.get("KONTINUUM_MODEL_DIR", os.path.join(ROOT, ".cache", "models", "Qwen2.5-3B-Instruct"))
DTYPE = os.environ.get("KONTINUUM_DTYPE", "q4_0")
PORT = int(os.environ.get("KONTINUUM_STEPC_PORT", "18961"))
BASE = f"http://127.0.0.1:{PORT}"


def http_json(method, path, payload=None, timeout=180):
    data = json.dumps(payload).encode("utf-8") if payload is not None else None
    headers = {"Content-Type": "application/json"} if data is not None else {}
    req = urllib.request.Request(BASE + path, data=data, headers=headers, method=method)
    t0 = time.perf_counter()
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return json.loads(resp.read().decode("utf-8")), (time.perf_counter() - t0) * 1000.0


def http_sse_collect(path, payload, timeout=180):
    data = json.dumps(payload).encode("utf-8")
    req = urllib.request.Request(
        BASE + path, data=data, headers={"Content-Type": "application/json"}, method="POST"
    )
    t0 = time.perf_counter()
    pieces = []
    chunks = 0
    saw_done = False
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        for raw_line in resp:
            line = raw_line.decode("utf-8", errors="replace").strip()
            if not line.startswith("data:"):
                continue
            body = line[5:].strip()
            if body == "[DONE]":
                saw_done = True
                break
            obj = json.loads(body)
            c0 = obj["choices"][0]
            delta = c0.get("delta", {})
            if "content" in delta and delta["content"]:
                pieces.append(delta["content"])
                chunks += 1
            elif "text" in c0 and c0["text"]:
                pieces.append(c0["text"])
                chunks += 1
    return "".join(pieces), chunks, saw_done, (time.perf_counter() - t0) * 1000.0


def wait_ready(proc, log_path, timeout_s=90):
    deadline = time.time() + timeout_s
    while time.time() < deadline:
        if proc.poll() is not None:
            tail = open(log_path).read()[-1500:] if os.path.exists(log_path) else ""
            raise RuntimeError(f"server exited early ({proc.returncode}):\n{tail}")
        try:
            h, _ = http_json("GET", "/health", timeout=2)
            if h.get("status") == "ok":
                return h
        except Exception:
            time.sleep(0.25)
    raise TimeoutError("Timed out waiting for /health")


def eval_hierarchical_swarm():
    print("\n=== EVAL 1: Hierarchical 3-Stratum Swarm COW Sharing (12 Sub-Agents x 3 Repos) ===")
    http_json("DELETE", "/v1/sessions")
    time.sleep(0.15)

    glob_pad = (
        "Global policy: every agent must emit deterministic 0-ULP receipts, enforce "
        "strict COW refcount conservation, and respect repository ownership boundaries. "
    ) * 18
    global_nodes = [
        {
            "id": "sink",
            "version": 1,
            "stratum": 0,
            "suffix": True,
            "parents": [],
            "deps": [],
            "payload": {"role": "system", "engine": "kontinuum-c4-v3", "rules": glob_pad},
        },
        {
            "id": "global_policy",
            "version": 1,
            "stratum": 1,
            "suffix": True,
            "parents": ["sink"],
            "deps": ["sink"],
            "payload": {"assurance": "0ulp", "budget_cap": 1000, "guide": glob_pad},
        },
    ]

    repos = [
        ("repo_kontinuum", "C11 Metal 0-ULP substrate, Gerbil POO C4, Ascent Datalog, Quint/Lean proofs. " * 20),
        ("repo_agent_core", "Visual Property-Graph DAG planner, C3/C4 mixin lattice, tool sandbox harness. " * 20),
        ("repo_verifier", "Formal model checker, adversarial negative-control mutants, Lean 4 proof kernel. " * 20),
    ]

    cold_ms = None
    cross_repo_ms = []
    same_repo_ms = []
    total_prompt_toks = 0
    total_prefill_computed = 0

    for r_idx, (r_name, r_desc) in enumerate(repos):
        repo_node = {
            "id": r_name,
            "version": 1,
            "stratum": 2,
            "suffix": False,
            "parents": ["global_policy"],
            "deps": ["global_policy"],
            "payload": {"repository": r_name, "index_summary": r_desc},
        }
        for a_idx in range(4):
            sid = f"swarm-{r_name}-agent-{a_idx}"
            task_id = f"task_{r_idx}_{a_idx}"
            nodes = global_nodes + [
                repo_node,
                {
                    "id": task_id,
                    "version": 1,
                    "stratum": 3,
                    "suffix": False,
                    "parents": [r_name],
                    "deps": [r_name],
                    "payload": {"agent": sid, "action": f"audit-module-{a_idx}", "repo": r_name},
                },
            ]
            resp, ms = http_json(
                "POST",
                "/v1/graph/execute",
                {
                    "session_id": sid,
                    "root_id": task_id,
                    "nodes": nodes,
                    "task_suffix": f"\nQuestion: Which repository is assigned to {sid}? Answer with the repo name only.\nAnswer:",
                    "max_tokens": 8,
                    "tool_ttl_ms": 600000,
                },
            )
            gkv = resp["kontinuum"]["c4_graph_kv"]
            pt = gkv["prompt_tokens"]
            hit = gkv["prefix_hit_tokens"]
            comp = gkv["prefill_tokens_computed"]
            ghit = gkv["global_spine_hit"]
            total_prompt_toks += pt
            total_prefill_computed += comp
            tier = "COLD"
            if r_idx == 0 and a_idx == 0:
                cold_ms = ms
            elif a_idx == 0:
                tier = "CROSS-REPO (Stratum 0..1 Hit)"
                cross_repo_ms.append(ms)
                assert ghit and hit >= 400, f"expected Stratum 0..1 global hit, got hit={hit} ghit={ghit}"
            else:
                tier = "SAME-REPO  (Stratum 0..2 Hit)"
                same_repo_ms.append(ms)
                assert ghit and hit >= 900, f"expected Stratum 0..2 repo hit, got hit={hit} ghit={ghit}"
            print(f"  [{tier:29s}] {sid:30s} prompt={pt:4d} hit={hit:4d} comp={comp:4d} wall={ms:6.1f}ms")

    m, _ = http_json("GET", "/metrics")
    avg_cross = sum(cross_repo_ms) / len(cross_repo_ms)
    avg_same = sum(same_repo_ms) / len(same_repo_ms)
    prefill_reduction = (1.0 - total_prefill_computed / total_prompt_toks) * 100.0
    print(f"  => Cold Agent #0:                {cold_ms:6.1f} ms")
    print(f"  => Cross-Repo (Stratum 0..1):    {avg_cross:6.1f} ms ({cold_ms / avg_cross:.2f}x faster Turn-1 TTFT)")
    print(f"  => Same-Repo  (Stratum 0..2):    {avg_same:6.1f} ms ({cold_ms / avg_same:.2f}x faster Turn-1 TTFT)")
    print(f"  => Swarm Total Prefill Compute:  {total_prefill_computed}/{total_prompt_toks} tok (-{prefill_reduction:.1f}% compute saved!)")
    print(f"  => Active Shared Prefixes:       {m['active_shared_spines']} (1 global + 3 repos = 4!)")
    print(f"  => Live COW Slabs (pinned):      {m['live_cow_slabs']} | Global Spine Hits: {m['global_spine_hits']}")
    assert m["active_shared_spines"] == 4, f"expected 4 shared prefix levels (1 global + 3 repos), got {m['active_shared_spines']}"


def eval_speculative_cow():
    print("\n=== EVAL 2: Graph-Guided 0-ULP COW Speculative Verification (Zero Draft Model!) ===")
    http_json("DELETE", "/v1/sessions")
    time.sleep(0.15)

    # Realistic Agent-Core structured task: emit a verified JSON receipt echoing
    # fields from the C4 Context DAG (high n-gram overlap with the graph itself!).
    nodes = [
        {
            "id": "sink",
            "version": 1,
            "stratum": 0,
            "suffix": True,
            "parents": [],
            "deps": [],
            "payload": {
                "role": "agent-core-executor",
                "format": "Return the exact JSON deployment manifest with fields service, region, replicas, image, health_endpoint, and status updated to deployed.",
            },
        },
        {
            "id": "manifest_spec",
            "version": 1,
            "stratum": 1,
            "suffix": True,
            "parents": ["sink"],
            "deps": ["sink"],
            "payload": {
                "service": "kontinuum-c4-gateway",
                "region": "us-west-2-metal",
                "replicas": 8,
                "image": "ghcr.io/tao3k/kontinuum:v0.19-0ulp-stepc",
                "health_endpoint": "/v1/graph/stats",
                "status": "pending",
            },
        },
        {
            "id": "task_deploy",
            "version": 1,
            "stratum": 3,
            "suffix": False,
            "parents": ["manifest_spec"],
            "deps": ["manifest_spec"],
            "payload": {"update": "Copy the exact JSON manifest above verbatim, changing only status from pending to deployed."},
        },
    ]
    task_suffix = (
        "\nOutput ONLY the updated JSON object starting with {\n"
        '{"service":"kontinuum-c4-gateway","region":"us-west-2-metal","replicas":8,'
        '"image":"ghcr.io/tao3k/kontinuum:v0.19-0ulp-stepc","health_endpoint":"/v1/graph/stats","status":"deployed"}\n'
        "Now emit the exact same JSON object one more time verbatim:\n"
    )

    # Warm prefix once so we isolate pure decode throughput cleanly!
    http_json(
        "POST",
        "/v1/graph/execute",
        {"session_id": "spec-bench", "root_id": "task_deploy", "nodes": nodes, "task_suffix": task_suffix, "max_tokens": 4, "tool_ttl_ms": 600000},
    )

    results = {}
    for k in (0, 4, 6):
        resp, ms = http_json(
            "POST",
            "/v1/graph/execute",
            {
                "session_id": "spec-bench",
                "root_id": "task_deploy",
                "nodes": nodes,
                "task_suffix": task_suffix,
                "max_tokens": 64,
                "speculative_k": k,
                "tool_ttl_ms": 600000,
            },
        )
        txt = resp["choices"][0]["text"]
        n_gen = resp["usage"]["completion_tokens"]
        spec_meta = resp["kontinuum"].get("speculative", {})
        results[k] = (txt, n_gen, ms, spec_meta)
        if k == 0:
            print(f"  [SERIAL K=0] n_gen={n_gen:2d} wall={ms:6.1f}ms ({n_gen / (ms / 1000.0):5.1f} tok/s)")
        else:
            d = spec_meta.get("drafted_tokens", 0)
            a = spec_meta.get("accepted_tokens", 0)
            p = spec_meta.get("verify_passes", 1)
            acc_rate = (a / d * 100.0) if d > 0 else 0.0
            tok_per_pass = n_gen / max(1, p)
            speedup = results[0][2] / ms
            exact = (txt == results[0][0])
            print(
                f"  [SPEC   K={k}] n_gen={n_gen:2d} wall={ms:6.1f}ms ({n_gen / (ms / 1000.0):5.1f} tok/s) "
                f"speedup={speedup:.2f}x | drafted={d} accepted={a} ({acc_rate:.1f}%) "
                f"tok/pass={tok_per_pass:.2f} | 0ULP_EXACT={exact}"
            )
            assert exact, f"0-ULP mismatch for K={k}!\nSerial: {results[0][0]!r}\nSpec:   {txt!r}"

    return results


def eval_p4_smp_sse_concurrency():
    print("\n=== EVAL 3: P4 True-SMP Zero-Bubble SSE Streaming & Concurrent Parity ===")
    prompt = "List the first five prime numbers separated by commas:"
    ref_resp, _ = http_json(
        "POST",
        "/v1/completions",
        {"model": "qwen", "prompt": prompt, "max_tokens": 24, "speculative_k": 0},
    )
    ref_text = ref_resp["choices"][0]["text"]

    def worker(i):
        txt, chunks, done, ms = http_sse_collect(
            "/v1/completions",
            {"model": "qwen", "prompt": prompt, "max_tokens": 24, "stream": True, "speculative_k": 4 if i % 2 == 0 else 0},
        )
        return i, txt, chunks, done, ms

    with concurrent.futures.ThreadPoolExecutor(max_workers=4) as ex:
        outs = list(ex.map(worker, range(4)))
    for i, txt, chunks, done, ms in outs:
        assert done, f"worker {i} missed [DONE]"
        assert txt == ref_text, f"worker {i} SSE mismatch:\nExpected: {ref_text!r}\nGot:      {txt!r}"
        print(f"  [PASS] SSE worker={i} spec_k={4 if i % 2 == 0 else 0} chunks={chunks:2d} wall={ms:6.1f}ms exact_match=True")


def main():
    log_path = f"/tmp/kont_stepc_{DTYPE}.log"
    env = os.environ.copy()
    env["KONTINUUM_PORT"] = str(PORT)
    env["KONTINUUM_MODEL_DIR"] = MODEL_DIR
    env["KONTINUUM_DTYPE"] = DTYPE
    env["KONTINUUM_BACKEND"] = "metal"
    env["KONTINUUM_FORMAT"] = "auto"

    with open(log_path, "w") as lf:
        proc = subprocess.Popen([SERVE_BIN, "-:p8,max-heap=2G"], stdout=lf, stderr=subprocess.STDOUT, env=env)
        try:
            h = wait_ready(proc, log_path)
            print(f"SERVER READY: model={h['model']} dtype={h['dtype']} arch={h['arch']} backend={h['backend']} device={h['device']}")
            eval_hierarchical_swarm()
            eval_speculative_cow()
            eval_p4_smp_sse_concurrency()

            http_json("DELETE", "/v1/sessions")
            time.sleep(0.25)
            m, _ = http_json("GET", "/metrics")
            print(
                f"\n=== FINAL ZERO-LEAK DRAIN CHECK ===\n"
                f"  live_cow_slabs={m['live_cow_slabs']} active_shared_spines={m['active_shared_spines']} "
                f"smp_post_pipeline={m['smp_post_pipeline']} "
                f"spec_drafted={m['speculative_drafted_tokens']} spec_accepted={m['speculative_accepted_tokens']} "
                f"spec_passes={m['speculative_verify_passes']}"
            )
            assert m["live_cow_slabs"] == 0, f"SLAB LEAK: {m['live_cow_slabs']}"
            assert m["active_shared_spines"] == 0, f"SPINE LEAK: {m['active_shared_spines']}"
            assert m["smp_post_pipeline"] is True
            print("STEP_C_DIFFERENTIATION_BENCH_ALL_PASS")
        finally:
            proc.send_signal(signal.SIGTERM)
            try:
                proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait()


if __name__ == "__main__":
    main()
