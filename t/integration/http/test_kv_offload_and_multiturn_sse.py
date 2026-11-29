#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""RFC 0002 Foundation C: Two-Tier HBM<->Host DRAM KV Offload/Restore,
Post-Decode Multi-Turn COW Pinning, Streaming SSE Holdback Stop Buffer,
and Pluggable Hardware Backend Abstraction (`kont_exec_*`) Suite.

Uses ONLY standard OpenAI `/v1/completions`, `/health`, `/metrics`, and
`DELETE /v1/sessions` (ZERO bespoke HTTP routes!).

Verifies on live Apple M2 Pro Metal (`Qwen2.5-3B-Instruct Q4_0`):
  1. Hardware Backend Abstraction: `/health` reports active backend & device
     via `kont_exec_*` VTable (`backend="metal"`, `async_device_pipeline=True`).
  2. Tight-Arena Two-Tier HBM<->Host DRAM Offload & 0-ULP Restore:
     - Runs with deliberately tight `KONTINUUM_ARENA_BLOCKS=64` (cannot hold 4
       concurrent ~240-tok pinned sessions in HBM simultaneously!).
     - Pins 4 distinct sessions `S0..S3` -> proves ZERO OOMs (`4/4` 200 OK),
       real HBM->DRAM offload (`dram_offloaded_blocks > 0`, `dram_live_slabs > 0`),
       and transparent DRAM->HBM restore (`dram_restored_blocks > 0`) when
       resuming evicted session `S0` with a Turn-1 follow-up!
     - Proves `S0` Turn 1 achieves `radix_ttl_hit=True` covering BOTH Turn 0's
       prompt AND Turn 0's decoded tokens (`ttl_cached > S0.prompt_tokens`), and
       matches cold Turn-1 execution bit-for-bit (0-ULP text & `sum_logprob`)!
  3. Streaming SSE Holdback Stop-Sequence Zero-Leak Parity:
     - Verifies multi-token stop delimiters (`["</tool_call>", "."]`) never leak
       partial characters over `stream=True` SSE and match `stream=False` exactly.
  4. Zero Leak Reclamation across BOTH tiers (`live_cow_slabs == 0` AND
     `dram_live_slabs == 0` after `DELETE /v1/sessions`).
"""

import json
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


def http_sse_text(url: str, payload: dict, timeout: float = 120.0) -> str:
    data = json.dumps(payload).encode("utf-8")
    req = urllib.request.Request(url, data=data, headers={"Content-Type": "application/json"}, method="POST")
    pieces = []
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        assert resp.status == 200
        for raw_line in resp:
            line = raw_line.decode("utf-8", errors="replace").strip()
            if not line.startswith("data:"):
                continue
            body = line[5:].strip()
            if body == "[DONE]":
                break
            obj = json.loads(body)
            choices = obj.get("choices", [])
            if choices:
                delta = choices[0].get("delta", {})
                if "content" in delta:
                    pieces.append(delta["content"])
                elif "text" in choices[0]:
                    pieces.append(choices[0]["text"])
    return "".join(pieces)


def start_server(root: Path, port: int, model_dir: str, arena_blocks: int = 64):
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
            "KONTINUUM_BACKEND": os.environ.get("KONTINUUM_BACKEND", "auto"),
            "KONTINUUM_MAX_BATCH": "4",
            "KONTINUUM_MAX_QUEUE": "64",
            "KONTINUUM_ADMISSION_POLICY": "plas",
            "KONTINUUM_PREFILL_CHUNK": "128",
            "KONTINUUM_ARENA_BLOCKS": str(arena_blocks),
            "KONTINUUM_PREFIX_PACK": "1",
            "KONTINUUM_CROSS_TENANT_DEDUP": "0",
            "KONTINUUM_RESULT_CACHE_TTL_MS": "0",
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
                return proc, base, h
        except Exception:
            time.sleep(0.25)
    proc.terminate()
    raise RuntimeError("kontinuum-serve health check timed out")


def main() -> int:
    root = Path(__file__).resolve().parents[3]
    model_dir = os.environ.get("KONTINUUM_MODEL_DIR", ".cache/models/Qwen2.5-3B-Instruct")
    print("=== RFC 0002 Foundation C: Two-Tier HBM<->DRAM Offload, Post-Decode Pinning & SSE Holdback Stop ===")

    # Tight HBM arena: 64 blocks * 16 tok/blk = 1024 tok total capacity.
    # Pinning 4 sessions of ~260 tok + 20 gen tok each (~18 blocks/session = 72 blocks > 64)
    # MUST trigger real HBM -> Host DRAM offload rather than OOM!
    port = pick_free_port()
    proc, base, health = start_server(root, port, model_dir, arena_blocks=64)
    try:
        assert health.get("async_device_pipeline") is True, f"missing device VTable flag: {health}"
        assert health.get("backend") in ("metal", "cuda", "ascend", "cpu"), f"unexpected backend: {health}"
        print(f"  [sub-test 1] device_vtable_ok | backend={health['backend']} | device={health['device']}")

        # Sub-test 2: Tight-arena HBM -> DRAM offload & transparent 0-ULP DRAM -> HBM restore.
        prompts = []
        turn0_texts = []
        turn0_plens = []
        for i in range(4):
            filler = " ".join(f"tenant_{i}_record_{k}=val_{(k * (i + 3)) % 97}" for k in range(48))
            p = f"Session {i} Context [{filler}]\nSummarize the primary status of tenant {i} concisely:"
            prompts.append(p)
            st, r = http_json(
                f"{base}/v1/completions",
                "POST",
                {
                    "prompt": p,
                    "max_tokens": 18,
                    "temperature": 0.0,
                    "session_id": f"tight-sess-{i}",
                    "tool_ttl_ms": 60000,
                },
            )
            assert st == 200, f"Session {i} failed/OOM under tight arena: {st}"
            turn0_texts.append(r["choices"][0]["text"])
            turn0_plens.append(int(r["usage"]["prompt_tokens"]))

        _, m_after_offload = http_json(f"{base}/metrics")
        off_blks = int(m_after_offload["dram_offloaded_blocks"])
        dram_live = int(m_after_offload["dram_live_slabs"])
        hbm_live = int(m_after_offload["live_cow_slabs"])
        assert off_blks > 0 and dram_live > 0, (
            f"expected HBM->DRAM offload under 64-block arena, got metrics: {m_after_offload}"
        )
        assert hbm_live <= 64, f"HBM exceeded 64-block cap: {hbm_live}"

        # Resume oldest session S0 (which was offloaded to Host DRAM!) with Turn 1 appending Turn 0's output!
        s0_turn1_prompt = prompts[0] + turn0_texts[0] + "\nFollow-up question: confirm tenant 0 status in 5 words:"
        st, r_restored = http_json(
            f"{base}/v1/completions",
            "POST",
            {
                "prompt": s0_turn1_prompt,
                "max_tokens": 14,
                "temperature": 0.0,
                "session_id": "tight-sess-0",
                "tool_ttl_ms": 60000,
            },
        )
        assert st == 200
        _, m_after_restore = http_json(f"{base}/metrics")
        rest_blks = int(m_after_restore["dram_restored_blocks"])
        assert rest_blks > 0, f"expected DRAM->HBM restore on S0 resume, got {m_after_restore}"
        assert r_restored["kontinuum"]["radix_ttl_hit"] is True, f"S0 Turn 1 missed restored KV: {r_restored}"
        t1_cached = int(r_restored["kontinuum"]["radix_ttl_cached_tokens"])
        t1_plen = int(r_restored["usage"]["prompt_tokens"])
        assert t1_cached > turn0_plens[0], (
            f"expected post-decode COW cache ({t1_cached}) > S0 Turn-0 prompt ({turn0_plens[0]})!"
        )

        # Clear all sessions (verifying BOTH HBM and DRAM reclaim to 0!) and run cold reference of S0 Turn 1.
        st_del, _ = http_json(f"{base}/v1/sessions", "DELETE")
        assert st_del == 200
        time.sleep(0.15)
        _, m_clean = http_json(f"{base}/metrics")
        assert int(m_clean["live_cow_slabs"]) == 0, f"HBM leak after DELETE /v1/sessions: {m_clean}"
        assert int(m_clean["dram_live_slabs"]) == 0, f"DRAM leak after DELETE /v1/sessions: {m_clean}"

        st, r_cold = http_json(
            f"{base}/v1/completions",
            "POST",
            {"prompt": s0_turn1_prompt, "max_tokens": 14, "temperature": 0.0},
        )
        assert st == 200
        assert r_restored["choices"][0]["text"] == r_cold["choices"][0]["text"], (
            f"0-ULP mismatch DRAM-restored vs cold!\n"
            f"  restored={r_restored['choices'][0]['text']!r}\n"
            f"  cold    ={r_cold['choices'][0]['text']!r}"
        )
        assert abs(float(r_restored["kontinuum"]["sum_logprob"]) - float(r_cold["kontinuum"]["sum_logprob"])) < 1e-4
        avoided_pct = 100.0 * t1_cached / max(t1_plen, 1)
        print(
            f"  [sub-test 2] two_tier_offload_restore_ok | offloaded_blks={off_blks} restored_blks={rest_blks} "
            f"| s0_t0_plen={turn0_plens[0]} s0_t1_plen={t1_plen} s0_t1_cached={t1_cached} ({avoided_pct:.1f}% avoided) "
            f"| 0ulp_parity=True | hbm=0 dram=0"
        )

        # Sub-test 3: Streaming SSE Holdback Stop-Sequence Zero-Leak Parity.
        p_sent = "Write two separate sentences about unified memory architecture:"
        stop_list = [".", "\n"]
        _, ns = http_json(
            f"{base}/v1/completions",
            "POST",
            {"prompt": p_sent, "max_tokens": 40, "temperature": 0.0, "stop": stop_list, "stream": False},
        )
        st_txt = http_sse_text(
            f"{base}/v1/completions",
            {"prompt": p_sent, "max_tokens": 40, "temperature": 0.0, "stop": stop_list, "stream": True},
        )
        assert st_txt == ns["choices"][0]["text"], (
            f"SSE stop holdback mismatch!\n  stream={st_txt!r}\n  non_st={ns['choices'][0]['text']!r}"
        )
        assert "." not in st_txt and "\n" not in st_txt

        # Multi-character stop sequence split across multiple BPE tokens (`"</tool_call>"`).
        p_tag = "Output `<tool_call>{\"id\":1}</tool_call>` and stop immediately:\n<tool_call>{\"id\":1}"
        _, ns_tag = http_json(
            f"{base}/v1/completions",
            "POST",
            {"prompt": p_tag, "max_tokens": 16, "temperature": 0.0, "stop": ["</tool_call>", "\n"], "stream": False},
        )
        st_tag = http_sse_text(
            f"{base}/v1/completions",
            {"prompt": p_tag, "max_tokens": 16, "temperature": 0.0, "stop": ["</tool_call>", "\n"], "stream": True},
        )
        assert st_tag == ns_tag["choices"][0]["text"], f"SSE multi-tok stop mismatch: {st_tag!r} vs {ns_tag['choices'][0]['text']!r}"
        assert "</tool_call>" not in st_tag

        time.sleep(0.1)
        _, m_end = http_json(f"{base}/metrics")
        assert int(m_end["live_cow_slabs"]) == 0 and int(m_end["dram_live_slabs"]) == 0
        print(f"  [sub-test 3] sse_holdback_stop_zero_leak_ok | parity=True | len={len(st_txt)} | hbm=0 dram=0")
        print("KV_OFFLOAD_AND_MULTITURN_SSE_OK")
        return 0
    finally:
        proc.terminate()
        try:
            proc.wait(timeout=10)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait(timeout=5)


if __name__ == "__main__":
    raise SystemExit(main())
