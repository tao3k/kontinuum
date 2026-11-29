#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""Live Portable C11 CPU Backend (`KONTINUUM_BACKEND=cpu`) Q4_0 Golden Reference
& Cross-Backend (`CPU` vs `Metal`) Parity Integration Suite.

Verifies end-to-end on real HuggingFace `Qwen2.5-0.5B-Instruct Q4_0` weights
using ONLY standard OpenAI `/v1/completions`, `/v1/chat/completions`, `/health`,
`/metrics`, and `DELETE /v1/sessions` (ZERO new `/v1/*` routes):
  1. `KONTINUUM_BACKEND=cpu` routes through `kont_exec_*` VTable with
     `backend="cpu"`, `async_metal_pipeline=False`, `exec_plan_backend="cpu"`,
     and `exec_plan_pack_width=4` (hardware-agnostic `kernel/tile-schedule`).
  2. Multi-threaded portable C11 Q4_0 forward pass + SplitMix64 masked sampler
     delivers real coherent generations, finite negative `token_logprobs`, and
     strict 0-ULP batch invariance (`B=1 == B=4` for both greedy and seeded
     stochastic sampling).
  3. Byte-Level DFA `response_format` (`json_schema`) and multi-turn post-decode
     COW KV pinning (`radix_ttl_hit=True`) operate identically on CPU FP16 KV
     slabs with zero leaks (`live_cow_slabs=0`, `dram_live_slabs=0`).
  4. Cross-backend parity: compares `KONTINUUM_BACKEND=cpu` against
     `KONTINUUM_BACKEND=metal` on the exact same `Qwen2.5-0.5B-Instruct Q4_0`
     weights and prompts.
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
CPU_MODEL_DIR = os.environ.get(
    "KONTINUUM_CPU_MODEL_DIR",
    os.path.join(ROOT, ".cache", "models", "Qwen2.5-0.5B-Instruct"),
)
if not os.path.isdir(CPU_MODEL_DIR):
    CPU_MODEL_DIR = os.environ.get(
        "KONTINUUM_MODEL_DIR",
        os.path.join(ROOT, ".cache", "models", "Qwen2.5-3B-Instruct"),
    )


def free_port() -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def http_json(port: int, path: str, payload=None, method=None, timeout=180):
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


def start_server(port: int, backend: str, arena_blocks: int = 256):
    env = os.environ.copy()
    env.update(
        {
            "KONTINUUM_PORT": str(port),
            "KONTINUUM_MODEL_DIR": CPU_MODEL_DIR,
            "KONTINUUM_QUANT": "q4",
            "KONTINUUM_BACKEND": backend,
            "KONTINUUM_MAX_BATCH": "8",
            "KONTINUUM_PREFILL_CHUNK": "64",
            "KONTINUUM_ARENA_BLOCKS": str(arena_blocks),
            "KONTINUUM_RESULT_CACHE_TTL_MS": "0",
        }
    )
    log_f = open(f"/tmp/kont_cpu_q4_{backend}_{port}.log", "wb")
    proc = subprocess.Popen(
        [SERVE_BIN, "-:p4,max-heap=4G"],
        env=env,
        stdout=log_f,
        stderr=subprocess.STDOUT,
    )
    t0 = time.time()
    while time.time() - t0 < 90:
        if proc.poll() is not None:
            log_f.close()
            raise RuntimeError(f"Server ({backend}) exited early rc={proc.returncode}")
        try:
            st, body = http_json(port, "/health", timeout=3)
            if st == 200 and body.get("status") == "ok":
                return proc, log_f, body
        except Exception:
            pass
        time.sleep(0.25)
    proc.kill()
    log_f.close()
    raise TimeoutError(f"Server ({backend}) did not become ready")


def stop_server(proc, log_f):
    proc.terminate()
    try:
        proc.wait(timeout=10)
    except Exception:
        proc.kill()
    log_f.close()


def main():
    # --- Sub-test 1, 2, 3: Live `KONTINUUM_BACKEND=cpu` on real Q4_0 weights ---
    cpu_port = free_port()
    cpu_proc, cpu_log, cpu_health = start_server(cpu_port, "cpu")
    try:
        assert cpu_health.get("backend") == "cpu", cpu_health
        assert cpu_health.get("async_metal_pipeline") is False, cpu_health
        assert cpu_health.get("async_device_pipeline") is True, cpu_health
        assert cpu_health.get("exec_plan_backend") == "cpu", cpu_health
        assert cpu_health.get("exec_plan_pack_width") == 4, cpu_health
        assert cpu_health.get("structured_outputs_dfa") is True, cpu_health
        print(
            f"[sub-test 1] cpu_backend_health_ok | backend={cpu_health['backend']} "
            f"device={cpu_health['device']!r} pack_w={cpu_health['exec_plan_pack_width']}"
        )

        # Sub-test 2: Greedy + Stochastic 0-ULP batch invariance (`B=1 == B=4`) & logprobs
        greedy_prompt = "The capital of France is"
        st_g1, r_g1 = http_json(
            cpu_port,
            "/v1/completions",
            {"prompt": greedy_prompt, "max_tokens": 12, "temperature": 0.0, "logprobs": True},
        )
        assert st_g1 == 200, r_g1
        txt_g1 = r_g1["choices"][0]["text"]
        lp_g1 = r_g1["kontinuum"]["sum_logprob"]
        tok_lps = r_g1["kontinuum"]["token_logprobs"]
        assert "Paris" in txt_g1, f"Unexpected CPU Q4_0 greedy output: {txt_g1!r}"
        assert len(tok_lps) == 12 and all(x <= 0.0 for x in tok_lps), tok_lps

        stoch_prompt = "List two colors:"
        st_s1, r_s1 = http_json(
            cpu_port,
            "/v1/completions",
            {
                "prompt": stoch_prompt,
                "max_tokens": 10,
                "temperature": 0.8,
                "top_p": 0.9,
                "top_k": 40,
                "seed": 1337,
                "logprobs": True,
            },
        )
        assert st_s1 == 200, r_s1
        txt_s1 = r_s1["choices"][0]["text"]
        lp_s1 = r_s1["kontinuum"]["sum_logprob"]

        with concurrent.futures.ThreadPoolExecutor(max_workers=4) as ex:
            futs = [
                ex.submit(
                    http_json,
                    cpu_port,
                    "/v1/completions",
                    {"prompt": greedy_prompt, "max_tokens": 12, "temperature": 0.0, "logprobs": True},
                ),
                ex.submit(
                    http_json,
                    cpu_port,
                    "/v1/completions",
                    {
                        "prompt": stoch_prompt,
                        "max_tokens": 10,
                        "temperature": 0.8,
                        "top_p": 0.9,
                        "top_k": 40,
                        "seed": 1337,
                        "logprobs": True,
                    },
                ),
                ex.submit(
                    http_json,
                    cpu_port,
                    "/v1/completions",
                    {"prompt": "2 + 2 =", "max_tokens": 8, "temperature": 0.0},
                ),
                ex.submit(
                    http_json,
                    cpu_port,
                    "/v1/completions",
                    {"prompt": "The sun rises in the", "max_tokens": 8, "temperature": 0.0},
                ),
            ]
            bres = [f.result() for f in futs]
        for sc, bd in bres:
            assert sc == 200, (sc, bd)
        assert bres[0][1]["choices"][0]["text"] == txt_g1, (bres[0][1]["choices"][0]["text"], txt_g1)
        assert bres[0][1]["kontinuum"]["sum_logprob"] == lp_g1
        assert bres[1][1]["choices"][0]["text"] == txt_s1, (bres[1][1]["choices"][0]["text"], txt_s1)
        assert bres[1][1]["kontinuum"]["sum_logprob"] == lp_s1
        print(
            f"[sub-test 2] cpu_q4_0ulp_batch_invariance_ok | greedy={txt_g1!r} "
            f"lp={lp_g1:.4f} stoch_0ulp=True"
        )

        # Sub-test 3: Byte-DFA `json_schema` + multi-turn post-decode COW pinning on CPU
        schema = {
            "type": "object",
            "properties": {
                "capital": {"type": "string"},
                "verified": {"type": "boolean"},
            },
            "required": ["capital", "verified"],
        }
        st_dfa, r_dfa = http_json(
            cpu_port,
            "/v1/chat/completions",
            {
                "messages": [{"role": "user", "content": "Return the capital of France in JSON."}],
                "max_tokens": 32,
                "temperature": 0.0,
                "response_format": {
                    "type": "json_schema",
                    "json_schema": {"name": "cap", "strict": True, "schema": schema},
                },
            },
        )
        assert st_dfa == 200, r_dfa
        dfa_txt = r_dfa["choices"][0]["message"]["content"]
        dfa_obj = json.loads(dfa_txt)
        assert isinstance(dfa_obj["capital"], str) and isinstance(dfa_obj["verified"], bool), dfa_obj

        turn0_prompt = "System context: project Kontinuum runs portable C11 Q4_0 across Linux and macOS. Question: What is 3+4? Answer:"
        st_t0, r_t0 = http_json(
            cpu_port,
            "/v1/completions",
            {
                "prompt": turn0_prompt,
                "max_tokens": 8,
                "temperature": 0.0,
                "session_id": "cpu-sess-0",
                "tool_ttl_ms": 60000,
            },
        )
        assert st_t0 == 200, r_t0
        t0_gen = r_t0["choices"][0]["text"]
        t0_plen = r_t0["usage"]["prompt_tokens"]

        st_t1, r_t1 = http_json(
            cpu_port,
            "/v1/completions",
            {
                "prompt": turn0_prompt + t0_gen + "\nFollow-up: What is 5+5? Answer:",
                "max_tokens": 8,
                "temperature": 0.0,
                "session_id": "cpu-sess-0",
                "tool_ttl_ms": 60000,
            },
        )
        assert st_t1 == 200, r_t1
        assert r_t1["kontinuum"]["radix_ttl_hit"] is True, r_t1
        assert r_t1["kontinuum"]["radix_ttl_cached_tokens"] > t0_plen, (
            r_t1["kontinuum"]["radix_ttl_cached_tokens"],
            t0_plen,
        )

        http_json(cpu_port, "/v1/sessions", method="DELETE")
        time.sleep(0.25)
        _, m_cpu = http_json(cpu_port, "/metrics")
        assert m_cpu["live_cow_slabs"] == 0 and m_cpu["dram_live_slabs"] == 0, m_cpu
        print(
            f"[sub-test 3] cpu_dfa_and_multiturn_cow_ok | dfa={dfa_obj} "
            f"ttl_cached={r_t1['kontinuum']['radix_ttl_cached_tokens']}>{t0_plen} hbm=0 dram=0"
        )
    finally:
        stop_server(cpu_proc, cpu_log)

    # --- Sub-test 4: Cross-Backend Parity (`CPU` vs `Metal`) on identical Q4_0 weights ---
    if sys.platform == "darwin":
        metal_port = free_port()
        metal_proc, metal_log, metal_health = start_server(metal_port, "metal")
        try:
            assert metal_health.get("backend") == "metal", metal_health
            st_mg, r_mg = http_json(
                metal_port,
                "/v1/completions",
                {"prompt": greedy_prompt, "max_tokens": 12, "temperature": 0.0, "logprobs": True},
            )
            assert st_mg == 200, r_mg
            txt_mg = r_mg["choices"][0]["text"]
            lp_mg = r_mg["kontinuum"]["sum_logprob"]
            lp_delta = abs(lp_mg - lp_g1)
            assert txt_mg == txt_g1, f"CPU vs Metal greedy divergence: cpu={txt_g1!r} metal={txt_mg!r}"
            assert lp_delta < 0.05, f"CPU vs Metal logprob drift too large: {lp_delta}"
            print(
                f"[sub-test 4] cross_backend_cpu_vs_metal_parity_ok | "
                f"exact_text_match=True | lp_cpu={lp_g1:.4f} lp_metal={lp_mg:.4f} delta={lp_delta:.5f}"
            )
        finally:
            stop_server(metal_proc, metal_log)

    print("CPU_BACKEND_Q4_AND_PARITY_OK")


if __name__ == "__main__":
    main()
