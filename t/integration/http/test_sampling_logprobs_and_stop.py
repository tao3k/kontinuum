#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""RFC 0002 Phase J: Live Metal Batch-Invariant GPU Sampler, Exact Masked Logprobs,
Stop-Sequence Truncation, Axis-5 MergeKey Isolation & Logprob-Guided Tree Search Suite.

Verifies on live Apple Silicon Metal (`Qwen2.5-3B-Instruct Q4_0`):
  1. Exact Masked GPU Logprobs & Greedy 0-ULP Parity (`B=1` vs `B=4`).
  2. Counter-Based Stochastic 0-ULP Batch-Invariance (`T=0.85, top_p=0.9, top_k=40, seed=4242`)
     across solo (`B=1`) vs concurrently batched (`B=6`) execution, plus genuine
     cross-seed diversity (`seed=4242` vs `seed=9999`).
  3. Axis-5 `ContinuationMergeKey` Enforcement: identical stochastic `(T, top_p, seed)`
     coalesces/memoizes bit-for-bit, while distinct seeds NEVER falsely coalesce.
  4. Real Stop-Sequence Truncation (`stop=[".", "\n"]`, `finish_reason == "stop"`).
  5. Seeded Diverse COW Tree Generation (`POST /v1/tree/generate`, 6 branches sharing
     1 prefix with auto-derived seeds) & Real Logprob-Guided Depth-2 Beam Search
     (`POST /v1/tree/search`), asserting `live_cow_slabs == 0`.
"""

import concurrent.futures
import json
import math
import os
import socket
import subprocess
import sys
import time
import urllib.request
from pathlib import Path


def pick_free_port() -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        s.bind(("127.0.0.1", 0))
        return int(s.getsockname()[1])


def http_json(url: str, method: str = "GET", payload=None, timeout: float = 120.0):
    data = None if payload is None else json.dumps(payload).encode("utf-8")
    headers = {"Content-Type": "application/json"} if data is not None else {}
    req = urllib.request.Request(url, data=data, headers=headers, method=method)
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return resp.status, json.loads(resp.read().decode("utf-8"))


def start_server(root: Path, port: int, model_dir: str, dedup: int = 0, cache_ttl: int = 0):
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
            "KONTINUUM_MAX_QUEUE": "64",
            "KONTINUUM_ADMISSION_POLICY": "plas",
            "KONTINUUM_PREFILL_CHUNK": "128",
            "KONTINUUM_ARENA_BLOCKS": "1024",
            "KONTINUUM_PREFIX_PACK": "1",
            "KONTINUUM_CROSS_TENANT_DEDUP": str(dedup),
            "KONTINUUM_RESULT_CACHE_TTL_MS": str(cache_ttl),
            "KONTINUUM_PLAN_SOURCE": str(root / "server" / "http-gateway" / "plan-semantics.ss"),
        }
    )
    proc = subprocess.Popen(
        [str(bin_path), "-:p4"],
        cwd=str(root),
        env=env,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
    )
    base = f"http://127.0.0.1:{port}"
    deadline = time.time() + 90.0
    while time.time() < deadline:
        if proc.poll() is not None:
            out = proc.stdout.read() if proc.stdout else ""
            raise RuntimeError(f"kontinuum-serve exited early ({proc.returncode}):\n{out}")
        try:
            st, h = http_json(f"{base}/health", timeout=2.0)
            if st == 200 and h.get("status") == "ok":
                return proc, base
        except Exception:
            time.sleep(0.25)
    proc.terminate()
    raise RuntimeError("kontinuum-serve health check timed out")


def stop_server(proc):
    proc.terminate()
    try:
        proc.wait(timeout=10)
    except subprocess.TimeoutExpired:
        proc.kill()
        proc.wait(timeout=5)


def main() -> int:
    root = Path(__file__).resolve().parents[3]
    model_dir = os.environ.get("KONTINUUM_MODEL_DIR", ".cache/models/Qwen2.5-3B-Instruct")
    print("=== RFC 0002 Phase J: Metal 0-ULP Sampler, Exact Logprobs, Stop Sequences & Logprob Tree Search ===")

    # Server 1: dedup=0 to test true solo vs batched GPU batch-invariance without coalescing.
    port1 = pick_free_port()
    proc1, base1 = start_server(root, port1, model_dir, dedup=0, cache_ttl=0)
    try:
        # Sub-test 1: Greedy logprobs + 0-ULP invariance solo vs batched.
        p_ref = "Explain why copy-on-write KV slabs avoid redundant prefill in one sentence:"
        st, solo_g = http_json(
            f"{base1}/v1/completions",
            "POST",
            {"prompt": p_ref, "max_tokens": 14, "temperature": 0.0, "logprobs": True},
        )
        assert st == 200
        g_txt = solo_g["choices"][0]["text"]
        g_meta = solo_g["kontinuum"]
        g_lps = g_meta["token_logprobs"]
        g_sum = float(g_meta["sum_logprob"])
        g_avg = float(g_meta["avg_logprob"])
        assert len(g_lps) == solo_g["usage"]["completion_tokens"] and len(g_lps) > 0
        assert all(math.isfinite(x) and x <= 1e-6 for x in g_lps), f"invalid logprobs: {g_lps}"
        assert g_sum < 0.0 and abs(sum(g_lps) - g_sum) < 1e-3, f"sum mismatch: {sum(g_lps)} vs {g_sum}"
        assert abs(g_avg - g_sum / len(g_lps)) < 1e-4

        # Sub-test 2: Stochastic counter-based 0-ULP batch-invariance (B=1 vs B=6).
        p_sto = "List three creative names for a distributed systems scheduler:"
        sto_req = {
            "prompt": p_sto,
            "max_tokens": 16,
            "temperature": 0.85,
            "top_p": 0.9,
            "top_k": 40,
            "seed": 4242,
            "logprobs": True,
        }
        st, solo_s = http_json(f"{base1}/v1/completions", "POST", sto_req)
        assert st == 200
        s_txt_solo = solo_s["choices"][0]["text"]
        s_sum_solo = float(solo_s["kontinuum"]["sum_logprob"])
        assert s_sum_solo < 0.0 and math.isfinite(s_sum_solo)

        # Fire p_sto + p_ref concurrently inside a 6-way mixed batch with 4 distinct prompts.
        distractors = [
            {"prompt": f"Distractor query #{i}: describe hash table probing strategy {i}:", "max_tokens": 16, "temperature": 0.7, "seed": 1000 + i}
            for i in range(4)
        ]
        with concurrent.futures.ThreadPoolExecutor(max_workers=6) as pool:
            f_sto = pool.submit(http_json, f"{base1}/v1/completions", "POST", sto_req)
            f_gre = pool.submit(
                http_json,
                f"{base1}/v1/completions",
                "POST",
                {"prompt": p_ref, "max_tokens": 14, "temperature": 0.0, "logprobs": True},
            )
            f_dis = [pool.submit(http_json, f"{base1}/v1/completions", "POST", d) for d in distractors]
            _, bat_s = f_sto.result()
            _, bat_g = f_gre.result()
            for f in f_dis:
                st_d, _ = f.result()
                assert st_d == 200

        assert bat_g["choices"][0]["text"] == g_txt, "greedy 0-ULP mismatch solo vs batched!"
        assert bat_s["choices"][0]["text"] == s_txt_solo, (
            f"stochastic 0-ULP mismatch solo vs batched!\n  solo={s_txt_solo!r}\n  bat ={bat_s['choices'][0]['text']!r}"
        )
        assert abs(float(bat_s["kontinuum"]["sum_logprob"]) - s_sum_solo) < 1e-5, (
            f"stochastic logprob drift: {bat_s['kontinuum']['sum_logprob']} vs {s_sum_solo}"
        )

        # Verify distinct seed produces a different trajectory (genuinely stochastic).
        sto_req_diff = dict(sto_req, seed=9999)
        _, diff_s = http_json(f"{base1}/v1/completions", "POST", sto_req_diff)
        assert diff_s["choices"][0]["text"] != s_txt_solo, "expected distinct seed to sample different trajectory!"
        print(
            f"  [sub-test 1+2] greedy_avg_lp={g_avg:.4f} | stochastic_0ulp(B=1==B=6)=True "
            f"(sum_lp={s_sum_solo:.4f}) | cross_seed_diverse=True"
        )

        # Sub-test 4: Real stop-sequence truncation (`stop=[".", "\n"]`).
        st, stop_res = http_json(
            f"{base1}/v1/completions",
            "POST",
            {
                "prompt": "Write two separate sentences about Apple Silicon unified memory:",
                "max_tokens": 40,
                "temperature": 0.0,
                "stop": [".", "\n"],
            },
        )
        assert st == 200
        stop_txt = stop_res["choices"][0]["text"]
        stop_reason = stop_res["choices"][0]["finish_reason"]
        stop_toks = stop_res["usage"]["completion_tokens"]
        assert stop_reason == "stop", f"expected finish_reason='stop', got {stop_reason!r}"
        assert stop_toks < 40, f"expected early stop before 40 tokens, got {stop_toks}"
        assert "." not in stop_txt and "\n" not in stop_txt, f"stop delimiter leaked in text: {stop_txt!r}"
        print(f"  [sub-test 4] stop_seq_truncation_ok | toks={stop_toks}/40 | reason={stop_reason} | text={stop_txt[:60]!r}")

        # Sub-test 5a: Seeded Diverse COW Tree Generation (`POST /v1/tree/generate`).
        shared_prefix = (
            "System Architecture Context: "
            + " ".join(f"node_{k}=active" for k in range(32))
            + "\nPropose one short engineering slogan for Kontinuum:"
        )
        st, tree_res = http_json(
            f"{base1}/v1/tree/generate",
            "POST",
            {
                "prefix": shared_prefix,
                "max_tokens": 14,
                "temperature": 0.9,
                "top_p": 0.92,
                "top_k": 50,
                "seed": 100,
                "branches": [{"id": f"s{i}", "suffix": ""} for i in range(6)],
            },
        )
        assert st == 200
        brs = tree_res["branches"]
        assert len(brs) == 6
        uniq_txts = {b["text"] for b in brs}
        seeds = {b["seed"] for b in brs}
        assert len(seeds) == 6, f"expected 6 distinct auto-derived seeds, got {seeds}"
        assert len(uniq_txts) >= 3, f"expected >=3 diverse continuations, got {len(uniq_txts)}: {uniq_txts}"
        assert all(float(b["avg_logprob"]) < 0.0 and math.isfinite(float(b["avg_logprob"])) for b in brs)
        assert tree_res["tree_metrics"]["radix_ttl_hits"] >= 5
        assert tree_res["tree_metrics"]["live_cow_slabs"] == 0
        best_score = max(float(b["score"]) for b in brs if b["accepted"])
        assert abs(float(tree_res["winner"]["score"]) - best_score) < 1e-6

        # Sub-test 5b: Real Logprob-Guided Depth-2 Beam Search (`POST /v1/tree/search`).
        st, srch_res = http_json(
            f"{base1}/v1/tree/search",
            "POST",
            {
                "prefix": shared_prefix,
                "temperature": 0.85,
                "top_p": 0.9,
                "top_k": 40,
                "seed": 500,
                "rounds": [
                    {"max_tokens": 10, "beam_width": 2, "branches": [{"id": f"r0_b{i}", "suffix": ""} for i in range(4)]},
                    {"max_tokens": 10, "beam_width": 1, "branches": [{"id": f"r1_b{i}", "suffix": ""} for i in range(2)]},
                ],
            },
        )
        assert st == 200
        r0_scores = [float(b["score"]) for b in srch_res["rounds"][0]["branches"]]
        r1_lps = [float(b["avg_logprob"]) for b in srch_res["rounds"][1]["branches"]]
        assert len(set(round(x, 5) for x in r0_scores)) >= 2, f"expected non-tied logprob scores: {r0_scores}"
        assert all(x < 0.0 and math.isfinite(x) for x in r1_lps), f"invalid depth-2 logprobs: {r1_lps}"
        assert srch_res["search_metrics"]["live_cow_slabs"] == 0
        print(
            f"  [sub-test 5] diverse_cow_tree(uniq={len(uniq_txts)}/6, ttl_hits={tree_res['tree_metrics']['radix_ttl_hits']}) "
            f"| logprob_beam_d2(winner_lp={float(srch_res['winner']['avg_logprob']):.4f}) | live=0"
        )
    finally:
        stop_server(proc1)

    # Server 2: dedup=1, cache_ttl=30000 to verify Axis-5 MergeKey coalescing & isolation.
    port2 = pick_free_port()
    proc2, base2 = start_server(root, port2, model_dir, dedup=1, cache_ttl=30000)
    try:
        p_ax5 = "Give a concise technical definition of delimited continuations:"
        req_s1 = {"prompt": p_ax5, "max_tokens": 14, "temperature": 0.85, "top_p": 0.9, "top_k": 40, "seed": 777}
        req_s2 = {"prompt": p_ax5, "max_tokens": 14, "temperature": 0.85, "top_p": 0.9, "top_k": 40, "seed": 888}

        # Concurrent identical seed=777 -> MUST safely coalesce or cache-hit bit-for-bit!
        with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
            fa = pool.submit(http_json, f"{base2}/v1/completions", "POST", req_s1)
            fb = pool.submit(http_json, f"{base2}/v1/completions", "POST", req_s1)
            _, ra = fa.result()
            _, rb = fb.result()
        assert ra["choices"][0]["text"] == rb["choices"][0]["text"]
        assert abs(float(ra["kontinuum"]["sum_logprob"]) - float(rb["kontinuum"]["sum_logprob"])) < 1e-5
        _, m_after_same = http_json(f"{base2}/metrics")
        same_saved = int(m_after_same["single_flight_coalesced"]) + int(m_after_same["result_cache_hits"])
        assert same_saved >= 1, f"expected same-seed coalesce or cache hit, got metrics: {m_after_same}"

        # Staggered request with SAME prompt & temp but DIFFERENT seed=888 -> MUST NOT hit seed=777 cache!
        hits_before = int(m_after_same["result_cache_hits"])
        _, rc = http_json(f"{base2}/v1/completions", "POST", req_s2)
        _, m_after_diff = http_json(f"{base2}/metrics")
        assert int(m_after_diff["result_cache_hits"]) == hits_before, "Axis-5 violation: cross-seed cache collision!"
        assert rc["choices"][0]["text"] != ra["choices"][0]["text"], "expected seed=888 to diverge from seed=777!"
        assert int(m_after_diff["live_cow_slabs"]) == 0
        print(
            f"  [sub-test 3] axis5_merge_key_ok | same_seed_saved={same_saved} | "
            f"cross_seed_isolated=True | live=0"
        )
    finally:
        stop_server(proc2)

    print("SAMPLING_LOGPROBS_STOP_OK")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
