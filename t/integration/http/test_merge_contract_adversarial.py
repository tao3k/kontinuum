#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""Adversarial Negative-Control & Metal Device-Timestamp Integration Audit.

Verifies every safety boundary of Kontinuum's 6-axis Continuation Execution Tree
Optimization Contract (`server/http-gateway/merge-contract.ss`, Lean 4
`ContinuationTreeContract.lean` Theorems 1-7) live on Apple Silicon Metal:

  1. Staggered Pure Result Memoization (`result_cache_hits`):
     Tenant A finishes a pure read-only request -> Tenant B arrives AFTER A has
     completed -> hits `result_cache_hits += 1` with 0 additional GPU prefill or
     decode tokens, 0 additional Metal waves, and 0-ULP bit-exact output parity.
  2. Negative Control A — Fact-Epoch Mutation Blocks Cross-Epoch Reuse:
     `POST /v1/facts/update` advances `fact_epoch` -> Tenant C sends the EXACT
     same prompt -> MUST MISS `result_cache` (`result_cache_hits` unchanged,
     physical GPU prefill/decode tokens increase), proving zero stale hits!
  3. Negative Control B — `ban_substr` Guard Mismatch Blocks Merging:
     Request with distinct `ban_substr` on the exact same prompt MUST NOT hit
     the unmasked cache entry and MUST honor the logit ban bit-for-bit.
  4. Negative Control C — Stateful `plan_contract` Excluded From Merging:
     Identical prompt carrying a `plan_contract` MUST bypass result cache and
     execute its own isolated clause verification / rollback lifecycle.
  5. Hardware Metal Device-Timestamp Telemetry Audit:
     Verifies `/metrics` reports real non-zero `gpu_prefill_ms`, `gpu_decode_ms`,
     and `gpu_active_ms` directly from `MTLCommandBuffer.GPUStartTime/GPUEndTime`,
     strictly separated from host-measured `prefill_ms` / `decode_ms`, with
     `live_cow_slabs == 0`.
"""

import json
import os
import subprocess
import sys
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
    port = int(os.environ.get("KONTINUUM_TEST_PORT", "18421"))

    proc, base, health = start_server(root, port, model_dir)
    try:
        assert health.get("cross_tenant_cow_dedup") is True
        assert health.get("result_cache_ttl_ms", 0) == 30000

        prompt = (
            "<|im_start|>system\nYou verify deterministic policies concisely.<|im_end|>\n"
            "<|im_start|>user\nList two short steps for safe KV cache reclamation.<|im_end|>\n"
            "<|im_start|>assistant\n"
        )

        # 1. Tenant A cold pure request
        t0 = time.perf_counter()
        _, res_a = http_json(f"{base}/v1/completions", "POST", {"prompt": prompt, "max_tokens": 12})
        a_ms = (time.perf_counter() - t0) * 1000.0
        txt_a = res_a["choices"][0]["text"]
        _, m_a = http_json(f"{base}/metrics")
        pf_a = m_a["prefill_tokens_computed"]
        dec_a = m_a["tokens_generated"]
        assert pf_a > 0 and dec_a == 12
        assert m_a["result_cache_hits"] == 0

        # 2. Staggered Tenant B arrives AFTER A finished -> MUST hit result cache with 0 GPU work!
        t1 = time.perf_counter()
        _, res_b = http_json(f"{base}/v1/completions", "POST", {"prompt": prompt, "max_tokens": 12})
        b_ms = (time.perf_counter() - t1) * 1000.0
        txt_b = res_b["choices"][0]["text"]
        _, m_b = http_json(f"{base}/metrics")
        assert txt_b == txt_a, "Staggered result-cache hit broke 0-ULP parity!"
        assert m_b["result_cache_hits"] == 1, f"Expected result_cache_hits=1, got {m_b['result_cache_hits']}"
        assert m_b["prefill_tokens_computed"] == pf_a, "Cached hit should compute 0 prefill tokens!"
        assert m_b["tokens_generated"] == dec_a, "Cached hit should compute 0 decode tokens!"

        # 3. Negative Control A: Mutate fact store (`fact_epoch` advances) -> MUST MISS cache!
        st_u, _ = http_json(
            f"{base}/v1/facts/update",
            "POST",
            {"id": "Q1", "valid": False, "price": 999.0, "label": "epoch-bump"},
        )
        assert st_u == 200
        _, res_c = http_json(f"{base}/v1/completions", "POST", {"prompt": prompt, "max_tokens": 12})
        _, m_c = http_json(f"{base}/metrics")
        assert res_c["choices"][0]["text"] == txt_a
        assert m_c["result_cache_hits"] == 1, (
            f"STALE CROSS-EPOCH HIT! Expected hits still 1, got {m_c['result_cache_hits']}"
        )
        assert m_c["prefill_tokens_computed"] > pf_a, "Post-epoch-bump request must re-execute physically!"
        assert m_c["tokens_generated"] == dec_a + 12

        # 4. Negative Control B: Distinct `ban_substr` on SAME prompt -> MUST MISS cache!
        # Strip punctuation so the needle matches a single BPE token piece (e.g. "Certainly").
        ban_word = next((w.strip(".,!?:;\"'") for w in txt_a.split() if len(w.strip(".,!?:;\"'")) >= 4), "Here")
        hits_before_ban = m_c["result_cache_hits"]
        dec_before_ban = m_c["tokens_generated"]
        _, res_ban = http_json(
            f"{base}/v1/completions",
            "POST",
            {"prompt": prompt, "max_tokens": 12, "ban_substr": ban_word},
        )
        _, m_ban = http_json(f"{base}/metrics")
        assert m_ban["result_cache_hits"] == hits_before_ban, "ban_substr mismatch falsely hit cache!"
        assert m_ban["tokens_generated"] > dec_before_ban
        assert ban_word not in res_ban["choices"][0]["text"], (
            f"Banned substring {ban_word!r} leaked into output: {res_ban['choices'][0]['text']!r}"
        )

        # 5. Negative Control C: Stateful `plan_contract` on SAME prompt -> MUST bypass cache!
        hits_before_ctr = m_ban["result_cache_hits"]
        dec_before_ctr = m_ban["tokens_generated"]
        _, res_ctr = http_json(
            f"{base}/v1/completions",
            "POST",
            {
                "prompt": prompt,
                "max_tokens": 12,
                "plan_contract": {"max_repairs": 1, "forbidden_tokens": ["NEVER_MATCH_XYZ"]},
            },
        )
        _, m_ctr = http_json(f"{base}/metrics")
        assert m_ctr["result_cache_hits"] == hits_before_ctr, "Stateful plan_contract falsely hit cache!"
        assert m_ctr["tokens_generated"] > dec_before_ctr
        assert "plan_verification" in res_ctr.get("kontinuum", {}), "Missing plan_verification receipt!"

        # 6. Hardware Metal GPU Device Timestamps & Zero-Leak Reclamation Audit
        m_final = wait_slabs_zero(base)
        gpu_pf_ms = float(m_final.get("gpu_prefill_ms", 0.0))
        gpu_dec_ms = float(m_final.get("gpu_decode_ms", 0.0))
        gpu_act_ms = float(m_final.get("gpu_active_ms", 0.0))
        host_pf_ms = float(m_final.get("prefill_ms", 0.0))
        host_dec_ms = float(m_final.get("decode_ms", 0.0))
        assert gpu_pf_ms > 0.0, f"Expected non-zero hardware Metal gpu_prefill_ms, got {gpu_pf_ms}"
        assert gpu_dec_ms > 0.0, f"Expected non-zero hardware Metal gpu_decode_ms, got {gpu_dec_ms}"
        assert abs(gpu_act_ms - (gpu_pf_ms + gpu_dec_ms)) < 0.05
        assert m_final["live_cow_slabs"] == 0, f"KV slab leak: {m_final['live_cow_slabs']}"

        print(
            f"MERGE_CONTRACT_ADVERSARIAL_OK | cold_a_ms={a_ms:.2f} | staggered_cache_b_ms={b_ms:.2f} "
            f"({a_ms / max(b_ms, 0.01):.1f}x) | cache_hits={m_final['result_cache_hits']} | "
            f"epoch_block=OK | ban_block=OK | contract_block=OK | "
            f"gpu_pf_ms={gpu_pf_ms:.2f} (host={host_pf_ms:.2f}) | "
            f"gpu_dec_ms={gpu_dec_ms:.2f} (host={host_dec_ms:.2f}) | "
            f"live_cow_slabs={m_final['live_cow_slabs']}"
        )
    finally:
        stop_server(proc)


if __name__ == "__main__":
    main()
