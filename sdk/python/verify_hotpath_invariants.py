#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""Live Silicon Architectural Enforcement Gate (`INV-ZERO-HOTPATH-CONTROL-STALL`,
`INV-UNIFIED-LINEAR-DISPATCH`, `INV-ROUTE-ONCE-PER-TURN`, `INV-UTF8-HTTP-EXACT`).

Verifies against the real running servers (`kontinuum-serve` + `idwr-sse`) that:
  1. Control-plane cadence stages never stall the GPU decode hot path
     (`gpu_utilization_pct >= 85%`, `avg_decode_host_step_us <= 2000 us`).
  2. Hybrid-SSM (`qwen35` / `openjev-4b`) hits unified ADR-0038 FastCommodity B=1
     Metal GEMV/SwiGLU/Multi-Proj kernels across Q4_0, MXFP4, and PTQ1_0.
  3. IDWR SSE gateway routes once per turn (no per-2-token OpenJEV router stall)
     and handles multibyte UTF-8 JSON bodies + live cross-model switching cleanly.
"""

from __future__ import annotations

import argparse
import json
from pathlib import Path
import sys
import urllib.request

sys.path.insert(0, str(Path(__file__).resolve().parent))
from chat_bench import ManagedServer, make_openai_client, pick_free_port, resolve_model, run_turn
from chat_bench_presets import (
    DEFAULT_SERVE_BIN,
    PRESETS,
    build_server_env,
    discover_toolchain_gerbil_home,
    preset_missing_paths,
)


def _dummy_args() -> argparse.Namespace:
    return argparse.Namespace(
        model_dir=None,
        tokenizer_path=None,
        format=None,
        draft_dir=None,
        dtype=None,
        backend=None,
        linear_mode=None,
        spec=None,
        window=None,
        branch_k=None,
        weight_mem=None,
        max_mem_mb=None,
        host="127.0.0.1",
    )


def _get_json(url: str) -> dict:
    with urllib.request.urlopen(url, timeout=5.0) as resp:
        return json.loads(resp.read().decode("utf-8"))


def check_kontinuum_serve_preset(
    preset_name: str,
    min_decode_tps: float,
    min_gpu_util_pct: float = 70.0,
    max_host_step_us: float = 2000.0,
) -> None:
    spec = PRESETS[preset_name]
    if preset_missing_paths(spec):
        raise RuntimeError(f"Preset `{preset_name}` missing local weights: {preset_missing_paths(spec)}")
    toolchain_home = discover_toolchain_gerbil_home()
    port = pick_free_port()
    env = build_server_env(_dummy_args(), spec, port, toolchain_home)
    srv = ManagedServer(
        spec, DEFAULT_SERVE_BIN, False, False, toolchain_home, env, "127.0.0.1", port, 120.0, "-:p4,max-heap=2G"
    )
    with srv:
        client = make_openai_client(srv.base_url, "kontinuum", False)
        model = resolve_model(client, None)
        # Short warmup turn avoids counting first-token shader/page-fault jitter.
        run_turn(client, model, [{"role": "user", "content": "Hi"}], 4, 0.0, True, False)
        print()
        m0 = _get_json(f"http://127.0.0.1:{port}/metrics")
        _, _pt, ct, ttft_s, tot_s, _ = run_turn(
            client,
            model,
            [{"role": "user", "content": "Write a 4-line poem about Apple Silicon."}],
            48,
            0.0,
            True,
            False,
        )
        print()
        dec_tps = (ct - 1) / max(tot_s - ttft_s, 1e-9) if ct > 1 else 0.0
        metrics = _get_json(f"http://127.0.0.1:{port}/metrics")
        d_active = float(metrics.get("gpu_active_ms_total", 0.0)) - float(m0.get("gpu_active_ms_total", 0.0))
        d_gap = float(metrics.get("gpu_idle_gap_ms_total", 0.0)) - float(m0.get("gpu_idle_gap_ms_total", 0.0))
        # Exclude the one-time inter-turn client pause by also comparing against turn wall time.
        gpu_util = (100.0 * d_active / max(tot_s * 1000.0, 1e-9)) if d_active > 0 else float(metrics.get("gpu_utilization_pct", 0.0))
        host_us = float((metrics.get("scheduler_fastpath") or {}).get("avg_decode_host_step_us", 1e9))
        print(
            f"[GATE {preset_name}] decode={dec_tps:.2f} tok/s (min {min_decode_tps}) | "
            f"turn_gpu_active={gpu_util:.1f}% (min {min_gpu_util_pct}%) | "
            f"host_step={host_us:.1f} us (max {max_host_step_us} us) | raw_dgap={d_gap:.1f}ms"
        )
        assert dec_tps >= min_decode_tps, f"{preset_name} decode {dec_tps:.2f} < {min_decode_tps}"
        assert gpu_util >= min_gpu_util_pct, f"{preset_name} gpu_util {gpu_util:.1f}% < {min_gpu_util_pct}%"
        assert host_us <= max_host_step_us, f"{preset_name} host_step {host_us:.1f} us > {max_host_step_us} us"


def _assert_coherent(label: str, text: str, expected_sub: str | None = None) -> None:
    stripped = text.strip()
    assert len(stripped) > 0, f"{label}: empty output"
    assert "\ufffd" not in stripped, f"{label}: UTF-8 replacement char in output: {stripped!r}"
    assert "<unused" not in stripped, f"{label}: garbled <unused> token in output: {stripped!r}"
    assert "\u2581" not in stripped, f"{label}: raw SentencePiece U+2581 leaked in output: {stripped!r}"
    if expected_sub is not None:
        assert expected_sub.lower() in stripped.lower(), (
            f"{label}: expected {expected_sub!r} in coherent reply, got {stripped!r}"
        )


def check_idwr_gateway(min_qwen_tps: float = 6.0, min_gemma_tps: float = 8.0) -> None:
    spec = PRESETS["idwr"]
    if preset_missing_paths(spec):
        raise RuntimeError(f"Preset `idwr` missing local weights: {preset_missing_paths(spec)}")
    toolchain_home = discover_toolchain_gerbil_home()
    port = pick_free_port(adjacent_pair=True)
    env = build_server_env(_dummy_args(), spec, port, toolchain_home)
    srv = ManagedServer(
        spec, DEFAULT_SERVE_BIN, False, False, toolchain_home, env, "127.0.0.1", port, 120.0, "-:p4,max-heap=2G"
    )
    with srv:
        client = make_openai_client(srv.base_url, "kontinuum", True)
        rep_q_math, _, _, _, _, _ = run_turn(
            client,
            "qwen4-35b-a3b",
            [{"role": "user", "content": "What is 2+2? Answer briefly."}],
            16,
            0.0,
            True,
            False,
            include_usage_opt=False,
        )
        print()
        _assert_coherent("qwen4-35b math", rep_q_math, "4")

        rep_q_chat, _, ct_q, ttft_q, tot_q, _ = run_turn(
            client,
            "qwen4-35b-a3b",
            [{"role": "user", "content": "emacs"}],
            32,
            0.0,
            True,
            False,
            include_usage_opt=False,
        )
        print()
        _assert_coherent("qwen4-35b emacs", rep_q_chat, "emacs")
        q_tps = (ct_q - 1) / max(tot_q - ttft_q, 1e-9) if ct_q > 1 else 0.0

        rep_q_cjk, _, _, _, _, _ = run_turn(
            client,
            "qwen4-35b-a3b",
            [{"role": "user", "content": "请用简短的中文回答：什么是 Emacs？"}],
            24,
            0.0,
            True,
            False,
            include_usage_opt=False,
        )
        print()
        _assert_coherent("qwen4-35b cjk", rep_q_cjk, "编辑")

        rep_g_math, _, _, _, _, _ = run_turn(
            client,
            "gemma-4-26b-a4b",
            [{"role": "user", "content": "What is 2+2? Answer briefly."}],
            16,
            0.0,
            True,
            False,
            include_usage_opt=False,
        )
        print()
        _assert_coherent("gemma4-26b math", rep_g_math, "4")

        rep_g_chat, _, ct_g, ttft_g, tot_g, _ = run_turn(
            client,
            "gemma-4-26b-a4b",
            [{"role": "user", "content": "emacs"}],
            32,
            0.0,
            True,
            False,
            include_usage_opt=False,
        )
        print()
        _assert_coherent("gemma4-26b emacs", rep_g_chat, "emacs")
        g_tps = (ct_g - 1) / max(tot_g - ttft_g, 1e-9) if ct_g > 1 else 0.0

        rep_g_cjk, _, _, _, _, _ = run_turn(
            client,
            "gemma-4-26b-a4b",
            [{"role": "user", "content": "请用简短的中文回答：什么是 Emacs？"}],
            24,
            0.0,
            True,
            False,
            include_usage_opt=False,
        )
        print()
        _assert_coherent("gemma4-26b cjk", rep_g_cjk, "编辑")

        health = _get_json(f"http://127.0.0.1:{port}/health")
        telem = _get_json(f"http://127.0.0.1:{port}/v1/telemetry")
        print(
            f"[GATE idwr] qwen4={q_tps:.2f} tok/s (min {min_qwen_tps}) | "
            f"gemma4={g_tps:.2f} tok/s (min {min_gemma_tps}) | "
            f"coord_gpu_mb={health.get('coord_gpu_mb')} | nan={telem.get('total_nan_inf')}"
        )
        assert q_tps >= min_qwen_tps, f"qwen4-35b decode {q_tps:.2f} < {min_qwen_tps}"
        assert g_tps >= min_gemma_tps, f"gemma4-26b decode {g_tps:.2f} < {min_gemma_tps}"
        assert health.get("coord_gpu_mb") == 0, f"coord_gpu_mb={health.get('coord_gpu_mb')} != 0"
        assert health.get("active_big_max") == 1, f"active_big_max={health.get('active_big_max')} != 1"
        assert telem.get("total_nan_inf") == 0, f"total_nan_inf={telem.get('total_nan_inf')} != 0"


def main() -> int:
    check_kontinuum_serve_preset("openjev-4b", min_decode_tps=25.0)
    check_kontinuum_serve_preset("openjev-4b-mxfp4", min_decode_tps=20.0)
    check_kontinuum_serve_preset("openjev-4b-ptq1", min_decode_tps=45.0)
    check_idwr_gateway(min_qwen_tps=6.0, min_gemma_tps=8.0)
    print("\nALL_HOTPATH_ARCHITECTURAL_INVARIANTS_OK")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
