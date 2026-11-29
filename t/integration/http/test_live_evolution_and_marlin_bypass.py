#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""Live HTTP/1.1 integration & adversarial test for Kontinuum's sealed 5-route
server (`/health`, `/v1/models`, `/metrics`, `/v1/chat/completions`, `/v1/completions`).
All client interactions (`fact_updates`, `context_graph`, `causal_context`,
`ProducerDigest` KV guards, and Marlin OpenAI chat) converge strictly inside
standard OpenAI `/v1/completions` and `/v1/chat/completions` (ZERO legacy routes).
"""

import json
import os
import socket
import subprocess
import sys
import time
import urllib.error
import urllib.request

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "../../.."))
_SERVE_CANDIDATES = [
    os.path.join(ROOT, ".gerbil", "bin", "kontinuum-serve"),
    os.path.join(ROOT, ".gerbil", "service", "kontinuum-serve"),
]
SERVE_BIN = next((p for p in _SERVE_CANDIDATES if os.path.exists(p)), _SERVE_CANDIDATES[0])
MODEL_DIR = os.environ.get(
    "KONTINUUM_MODEL_DIR", os.path.join(ROOT, ".cache", "models", "Qwen2.5-0.5B-Instruct")
)
QUANT = os.environ.get("KONTINUUM_QUANT", "q4")
DTYPE = os.environ.get("KONTINUUM_DTYPE", "q4_0")

VALID_MSL = """#include <metal_stdlib>
using namespace metal;
struct RmsParams { uint B; uint H; float eps; };
kernel void kont_http_cand_ok(
    device const float* X [[buffer(0)]],
    device const float* weight [[buffer(1)]],
    device float* Y [[buffer(2)]],
    constant RmsParams& p [[buffer(3)]],
    uint b [[threadgroup_position_in_grid]],
    uint tid [[thread_index_in_threadgroup]]) {
  if (b >= p.B) return;
  threadgroup float sdata[256];
  uint base = b * p.H;
  float partial = 0.0f;
  for (uint i = tid; i < p.H; i += 256u) { float v = X[base + i]; partial = partial + (v * v); }
  sdata[tid] = partial;
  threadgroup_barrier(mem_flags::mem_threadgroup);
  for (uint s = 128u; s > 0u; s >>= 1u) { if (tid < s) sdata[tid] = sdata[tid] + sdata[tid + s]; threadgroup_barrier(mem_flags::mem_threadgroup); }
  float inv = 1.0f / sqrt(sdata[0] / float(p.H) + p.eps);
  for (uint i = tid; i < p.H; i += 256u) Y[base + i] = X[base + i] * inv * weight[i];
}
"""

DRIFT_MSL = """#include <metal_stdlib>
using namespace metal;
struct RmsParams { uint B; uint H; float eps; };
kernel void kont_http_cand_drift(
    device const float* X [[buffer(0)]],
    device const float* weight [[buffer(1)]],
    device float* Y [[buffer(2)]],
    constant RmsParams& p [[buffer(3)]],
    uint b [[threadgroup_position_in_grid]],
    uint tid [[thread_index_in_threadgroup]]) {
  if (b >= p.B) return;
  uint base = b * p.H;
  for (uint i = tid; i < p.H; i += 256u) Y[base + i] = X[base + i] * weight[i] + 0.001f;
}
"""

CORRUPT_WEIGHT_MSL = """#include <metal_stdlib>
using namespace metal;
struct RmsParams { uint B; uint H; float eps; };
kernel void kont_http_corrupt_w(
    device const float* X [[buffer(0)]],
    device float* weight [[buffer(1)]],
    device float* Y [[buffer(2)]],
    constant RmsParams& p [[buffer(3)]],
    uint b [[threadgroup_position_in_grid]],
    uint tid [[thread_index_in_threadgroup]]) {
  if (b == 0 && tid == 0) weight[0] = -999.0f;
  if (b >= p.B) return;
  uint base = b * p.H;
  for (uint i = tid; i < p.H; i += 256u) Y[base + i] = X[base + i];
}
"""

VALID_Q4_SGMM_MSL = """#include <metal_stdlib>
#include <metal_simdgroup_matrix>
using namespace metal;
struct Q4GemmParams { ulong qs_offset_bytes; uint B; uint N; uint K; uint _pad; };
inline half4 q4_clamp_h4(float4 v) { return half4(clamp(v, -65504.0f, 65504.0f)); }
inline void q4_unpack_h4(uint w, half d, threadgroup half4* dst) {
    half m8d = half(-8.0h) * d;
    dst[0] = fma(half4(half(w & 0xFu), half((w >> 4u) & 0xFu),
                       half((w >> 8u) & 0xFu), half((w >> 12u) & 0xFu)), d, m8d);
    dst[1] = fma(half4(half((w >> 16u) & 0xFu), half((w >> 20u) & 0xFu),
                       half((w >> 24u) & 0xFu), half((w >> 28u) & 0xFu)), d, m8d);
}
kernel void kont_http_q4_8x64_ok(
    device const float* A    [[buffer(0)]],
    device const uchar* W_q4 [[buffer(1)]],
    device float*       C    [[buffer(2)]],
    constant Q4GemmParams& p [[buffer(3)]],
    uint2 tgid               [[threadgroup_position_in_grid]],
    uint  tid                [[thread_index_in_threadgroup]],
    uint  sg                 [[simdgroup_index_in_threadgroup]])
{
    uint b0 = tgid.y * 8u;
    uint n0 = tgid.x * 64u;
    threadgroup half sA[8][72];
    threadgroup half sW[64][72];
    simdgroup_float8x8 c0 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c1 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    uint sg_n = sg * 16u;
    ulong nb = ulong(p.K >> 5u);
    device const uint4* qw = (device const uint4*)W_q4;
    device const half*  sc = (device const half*)(W_q4 + p.qs_offset_bytes);
    uint r_a = tid >> 4u;
    uint ca0 = (tid & 15u) << 2u;
    uint bg  = b0 + r_a;
    bool valid_a = (bg < p.B);
    uint r_w = tid >> 1u;
    uint bi  = tid & 1u;
    uint ng  = n0 + r_w;
    bool valid_w = (ng < p.N);
    for (ulong blk0 = 0ul; blk0 < nb; blk0 += 2ul) {
        ulong k_base = blk0 << 5u;
        if (valid_a && (k_base + ulong(ca0) < ulong(p.K))) {
            *(threadgroup half4*)(&sA[r_a][ca0]) =
                q4_clamp_h4(*(device const float4*)(A + ulong(bg) * ulong(p.K) + k_base + ulong(ca0)));
        } else {
            *(threadgroup half4*)(&sA[r_a][ca0]) = half4(0.0h);
        }
        ulong blk = blk0 + ulong(bi);
        threadgroup half4* dst = (threadgroup half4*)(&sW[r_w][bi << 5u]);
        if (valid_w && blk < nb) {
            ulong idx = ulong(ng) * nb + blk;
            uint4 w = qw[idx];
            half d = sc[idx];
            q4_unpack_h4(w.x, d, dst + 0);
            q4_unpack_h4(w.y, d, dst + 2);
            q4_unpack_h4(w.z, d, dst + 4);
            q4_unpack_h4(w.w, d, dst + 6);
        } else {
            for (uint j = 0u; j < 8u; ++j) dst[j] = half4(0.0h);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
        for (uint ks = 0u; ks < 64u; ks += 8u) {
            simdgroup_half8x8 a_m, w0, w1;
            simdgroup_load(a_m, &sA[0][ks], 72);
            simdgroup_load(w0, &sW[sg_n + 0u][ks], 72, ulong2(0, 0), true);
            simdgroup_load(w1, &sW[sg_n + 8u][ks], 72, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(c0, a_m, w0, c0);
            simdgroup_multiply_accumulate(c1, a_m, w1, c1);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
    threadgroup float* sOut = (threadgroup float*)(&sW[0][0]);
    simdgroup_store(c0, sOut + sg_n + 0u, 64);
    simdgroup_store(c1, sOut + sg_n + 8u, 64);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (valid_a) {
        uint ng0 = n0 + ca0;
        for (uint j = 0u; j < 4u; ++j) {
            if (ng0 + j < p.N) C[ulong(bg) * ulong(p.N) + ulong(ng0 + j)] = sOut[r_a * 64u + ca0 + j];
        }
    }
}
"""

DRIFT_Q4_SGMM_MSL = """#include <metal_stdlib>
using namespace metal;
struct Q4GemmParams { ulong qs_offset_bytes; uint B; uint N; uint K; uint _pad; };
kernel void kont_http_q4_8x64_drift(
    device const float* A    [[buffer(0)]],
    device const uchar* W_q4 [[buffer(1)]],
    device float*       C    [[buffer(2)]],
    constant Q4GemmParams& p [[buffer(3)]],
    uint2 tgid               [[threadgroup_position_in_grid]],
    uint  tid                [[thread_index_in_threadgroup]])
{
    uint b0 = tgid.y * 8u + (tid >> 4u);
    uint n0 = tgid.x * 64u + ((tid & 15u) << 2u);
    if (b0 < p.B && n0 < p.N) C[ulong(b0) * ulong(p.N) + ulong(n0)] = 1.25f;
}
"""

VALID_FLASH_GQA_MERGE_MSL = """#include <metal_stdlib>
using namespace metal;
struct RopeScatterParams {
    uint B, H, KV, n_heads, n_kv_heads, head_dim, layer, tokens_per_block,
         block_stride_elems, max_blocks_per_seq, has_bias, rope_neox;
    float rope_theta;
};
kernel void kont_http_flash_merge_ok(
    device const float*         split_O  [[buffer(0)]],
    device const float2*        split_MS [[buffer(1)]],
    device float*               OUT      [[buffer(2)]],
    constant RopeScatterParams& p        [[buffer(3)]],
    uint2 tgid                           [[threadgroup_position_in_grid]],
    uint  lane                           [[thread_index_in_simdgroup]])
{
    uint h = tgid.x;
    uint b = tgid.y;
    if (b >= p.B || h >= p.n_heads) return;
    uint d0 = lane << 2u;
    if (d0 >= p.head_dim) return;
    float g_max = -FLT_MAX;
    float2 ms[8];
    #pragma unroll
    for (uint s = 0u; s < 8u; ++s) {
        ms[s] = split_MS[(ulong(b) * 8ul + ulong(s)) * ulong(p.n_heads) + ulong(h)];
        if (ms[s].y > 0.0f && ms[s].x > g_max) g_max = ms[s].x;
    }
    float g_sum = 0.0f;
    float4 g_out = float4(0.0f);
    #pragma unroll
    for (uint s = 0u; s < 8u; ++s) {
        if (ms[s].y > 0.0f) {
            float sc = exp2(ms[s].x - g_max);
            g_sum = g_sum + ms[s].y * sc;
            ulong off = (ulong(b) * 8ul + ulong(s)) * ulong(p.H) + ulong(h) * ulong(p.head_dim) + ulong(d0);
            g_out = g_out + (*(device const float4*)(split_O + off)) * sc;
        }
    }
    *(device float4*)(OUT + ulong(b) * ulong(p.H) + ulong(h) * ulong(p.head_dim) + ulong(d0)) = g_out / g_sum;
}
"""

DRIFT_FLASH_GQA_MERGE_MSL = """#include <metal_stdlib>
using namespace metal;
struct RopeScatterParams {
    uint B, H, KV, n_heads, n_kv_heads, head_dim, layer, tokens_per_block,
         block_stride_elems, max_blocks_per_seq, has_bias, rope_neox;
    float rope_theta;
};
kernel void kont_http_flash_merge_drift(
    device const float*         split_O  [[buffer(0)]],
    device const float2*        split_MS [[buffer(1)]],
    device float*               OUT      [[buffer(2)]],
    constant RopeScatterParams& p        [[buffer(3)]],
    uint2 tgid                           [[threadgroup_position_in_grid]],
    uint  lane                           [[thread_index_in_simdgroup]])
{
    uint h = tgid.x;
    uint b = tgid.y;
    uint d0 = lane << 2u;
    if (b < p.B && h < p.n_heads && d0 < p.head_dim) {
        *(device float4*)(OUT + ulong(b) * ulong(p.H) + ulong(h) * ulong(p.head_dim) + ulong(d0)) = float4(0.5f);
    }
}
"""


def pick_free_port() -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def http_json(url: str, payload=None, extra_headers=None, allow_error: bool = False):
    data = None if payload is None else json.dumps(payload).encode("utf-8")
    headers = {"Content-Type": "application/json"} if data is not None else {}
    if extra_headers:
        headers.update(extra_headers)
    req = urllib.request.Request(url, data=data, headers=headers, method="POST" if data is not None else "GET")
    try:
        with urllib.request.urlopen(req, timeout=15) as resp:
            return resp.status, json.loads(resp.read().decode("utf-8"))
    except urllib.error.HTTPError as err:
        if not allow_error:
            raise
        raw = err.read().decode("utf-8", errors="replace")
        try:
            body = json.loads(raw) if raw else {}
        except Exception:
            body = {"raw": raw}
        return err.code, body


def wait_health(base: str, proc: subprocess.Popen, timeout_s: float = 20.0):
    deadline = time.time() + timeout_s
    while time.time() < deadline:
        if proc.poll() is not None:
            out = proc.stdout.read().decode("utf-8", errors="replace") if proc.stdout else ""
            raise RuntimeError(f"kontinuum-serve exited early with code {proc.returncode}:\n{out}")
        try:
            st, body = http_json(f"{base}/health")
            if st == 200 and body.get("status") == "ok":
                return
        except Exception:
            time.sleep(0.15)
    raise TimeoutError("kontinuum-serve did not become healthy in time")


def run_metal_eval_worker(op: str, msl_source: str, fn_name: str, dim: int = 512, batch: int = 8, timeout_s: int = 10):
    worker_bin = os.path.join(ROOT, ".gerbil", "runtime", "kontinuum-metal-eval-worker")
    assert os.path.exists(worker_bin), f"missing {worker_bin}; run `just build-substrate` first"
    res = subprocess.run(
        [worker_bin, op, fn_name, str(dim), str(batch), str(timeout_s)],
        input=msl_source,
        text=True,
        capture_output=True,
        timeout=timeout_s + 10,
    )
    assert res.returncode == 0, f"worker exited {res.returncode}: stdout={res.stdout!r} stderr={res.stderr!r}"
    return json.loads(res.stdout.strip().splitlines()[-1])


def main():
    assert os.path.exists(SERVE_BIN), f"missing {SERVE_BIN}; run `just build-serve` first"
    assert os.path.isdir(MODEL_DIR), f"missing model dir {MODEL_DIR}"

    # ── Part 1: Direct Isolated OS-Subprocess Metal GPU 0-ULP Qualification (all 3 Transformer ops) ──
    # 1. rmsnorm_f32 valid -> qualified-0ulp
    mq = run_metal_eval_worker("rmsnorm_f32", VALID_MSL, "kont_http_cand_ok", 512, 8)
    assert mq["status"] == "qualified-0ulp" and mq["exact_0ulp"] is True and mq["weight_intact"] is True and mq["isolated_subprocess"] is True, mq
    print(f"[LIVE METAL SUBPROCESS rmsnorm_f32]  compile={mq['compile_us']} us, base={mq['baseline_us']} us, cand={mq['candidate_us']} us, status={mq['status']}")

    # 2. rmsnorm_f32 drifting mutant -> diff-mismatch
    mq_d = run_metal_eval_worker("rmsnorm_f32", DRIFT_MSL, "kont_http_cand_drift", 512, 8)
    assert mq_d["status"] == "diff-mismatch" and mq_d["exact_0ulp"] is False, mq_d

    # 3. gemm_q4_0 valid SGMM 8x64 (0-ULP + B=1==B=8 + W_q4 integrity) -> qualified-0ulp
    mq4 = run_metal_eval_worker("gemm_q4_0", VALID_Q4_SGMM_MSL, "kont_http_q4_8x64_ok", 256, 8)
    assert mq4["status"] == "qualified-0ulp" and mq4["exact_0ulp"] is True and mq4["weight_intact"] is True and mq4["isolated_subprocess"] is True, mq4
    print(f"[LIVE METAL SUBPROCESS gemm_q4_0]    compile={mq4['compile_us']} us, base={mq4['baseline_us']} us, cand={mq4['candidate_us']} us, status={mq4['status']}")

    # 4. gemm_q4_0 drifting mutant -> diff-mismatch
    mq4_d = run_metal_eval_worker("gemm_q4_0", DRIFT_Q4_SGMM_MSL, "kont_http_q4_8x64_drift", 256, 8)
    assert mq4_d["status"] == "diff-mismatch" and mq4_d["exact_0ulp"] is False, mq4_d

    # 5. flash_gqa_s8_merge valid (8 COW-shared FP16 KV branches) -> qualified-0ulp
    mfg = run_metal_eval_worker("flash_gqa_s8_merge", VALID_FLASH_GQA_MERGE_MSL, "kont_http_flash_merge_ok", 8, 8)
    assert mfg["status"] == "qualified-0ulp" and mfg["exact_0ulp"] is True and mfg["isolated_subprocess"] is True, mfg
    print(f"[LIVE METAL SUBPROCESS flash_gqa_s8] compile={mfg['compile_us']} us, base={mfg['baseline_us']} us, cand={mfg['candidate_us']} us, status={mfg['status']}")

    # 6. flash_gqa_s8_merge drifting mutant -> diff-mismatch
    mfg_d = run_metal_eval_worker("flash_gqa_s8_merge", DRIFT_FLASH_GQA_MERGE_MSL, "kont_http_flash_merge_drift", 8, 8)
    assert mfg_d["status"] == "diff-mismatch" and mfg_d["exact_0ulp"] is False, mfg_d

    # 7. Weight-corrupting GPU kernel -> weight-mutated-fault + worker_healthy=False (fail-closed!)
    mq_c = run_metal_eval_worker("rmsnorm_f32", CORRUPT_WEIGHT_MSL, "kont_http_corrupt_w", 512, 8)
    assert mq_c["status"] == "weight-mutated-fault" and mq_c["weight_intact"] is False and mq_c["worker_healthy"] is False, mq_c

    # ── Part 2: Live SMP `kontinuum-serve` — Strictly Standard OpenAI Endpoints (ZERO extra routes!) ──
    port = pick_free_port()
    base = f"http://127.0.0.1:{port}"
    env = os.environ.copy()
    env.update(
        {
            "KONTINUUM_PORT": str(port),
            "KONTINUUM_MODEL_DIR": MODEL_DIR,
            "KONTINUUM_QUANT": QUANT,
            "KONTINUUM_DTYPE": DTYPE,
        }
    )
    proc = subprocess.Popen(
        [SERVE_BIN, "-:p4,max-heap=2G"],
        cwd=ROOT,
        env=env,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
    )
    try:
        wait_health(base, proc)

        # 8. GET /health exposes live hot-path EpochHandle, ProducerDigest & evidence telemetry
        st, h0 = http_json(f"{base}/health")
        assert st == 200 and h0["epoch_id"] == 1 and isinstance(h0["producer_digest"], dict), h0
        assert h0["sealed_evidence_count"] == 0 and h0["causal_bypass_hits"] == 0, h0
        live_pd = h0["producer_digest"]
        stale_pd = {**live_pd, "prefix_layer": 99}

        # 9. Turn 1: Standard POST /v1/completions with `causal_context` (auto-stamped with live EpochHandle!)
        st, r_t1 = http_json(
            f"{base}/v1/completions",
            {
                "prompt": "Plan summary for vendor A budget approval:",
                "max_tokens": 16,
                "causal_context": {
                    "query_digest": 9001,
                    "query_cut": {"valid_time": 10, "knowledge_time": 5},
                    "dep_keys": ["FACT-101", "FACT-102"],
                    "policy_authorized": True,
                    "taint_clean": True,
                },
            },
        )
        t1 = r_t1["kontinuum"]["causal_bypass"]
        t1_text = r_t1["choices"][0]["text"]
        assert st == 200 and r_t1["kontinuum"]["epoch_id"] == 1, r_t1
        assert t1["selected_tier"] == "tier-full-cold" and t1["gpu_executed"] is True, r_t1
        assert t1["thinking_tokens"] > 0 and t1["auto_sealed"] is True and len(t1_text) > 0, r_t1

        # 10. Turn 2: Unrelated fact FACT-999 retracted INLINE via `fact_updates` inside
        #             standard POST /v1/completions -> hits Tier-0 Zero-Thinking Bypass (0 GPU tokens!)
        st, r_t2 = http_json(
            f"{base}/v1/completions",
            {
                "prompt": "Plan summary for vendor A budget approval:",
                "max_tokens": 16,
                "fact_updates": [
                    {"id": "FACT-999", "retract": True, "valid_time": 10, "knowledge_time": 6},
                ],
                "causal_context": {
                    "query_digest": 9001,
                    "query_cut": {"valid_time": 10, "knowledge_time": 6},
                    "dep_keys": ["FACT-101", "FACT-102"],
                    "policy_authorized": True,
                    "taint_clean": True,
                },
            },
        )
        t2 = r_t2["kontinuum"]["causal_bypass"]
        t2_text = r_t2["choices"][0]["text"]
        assert st == 200 and r_t2["kontinuum"]["fact_updates_applied"] == 1, r_t2
        assert t2["selected_tier"] == "tier-bypass" and t2["gpu_executed"] is False, r_t2
        assert t2["thinking_tokens"] == 0 and t2["tokens_saved"] == t1["thinking_tokens"], r_t2
        assert t2_text == t1_text, (t2_text, t1_text)
        speedup = t1["wall_ms"] / max(t2["wall_ms"], 0.001)
        print(
            f"[LIVE TIER-0 BYPASS via /v1/completions vs REAL QWEN2.5 METAL GPU] "
            f"cold_gpu={t1['wall_ms']:.2f} ms ({t1['thinking_tokens']} tok) -> "
            f"tier0_bypass={t2['wall_ms']:.3f} ms (0 tok, saved={t2['tokens_saved']} tok, speedup={speedup:.1f}x)"
        )

        # 11. Stale/mismatched ProducerDigest blocks Tier-0 bypass (contamination guard!)
        st, r_stale = http_json(
            f"{base}/v1/completions",
            {
                "prompt": "Plan summary for vendor A budget approval:",
                "max_tokens": 16,
                "causal_context": {
                    "query_digest": 9001,
                    "producer_digest": stale_pd,
                    "query_cut": {"valid_time": 10, "knowledge_time": 6},
                    "dep_keys": ["FACT-101", "FACT-102"],
                    "policy_authorized": True,
                    "taint_clean": True,
                },
            },
        )
        assert st == 200 and r_stale["kontinuum"]["causal_bypass"]["gpu_executed"] is True, r_stale

        # 12. Late knowledge_time retraction on dep FACT-102 INLINE via `fact_updates` (valid_time unchanged!) ->
        #     Tier-0 blocked, re-runs GPU!
        st, r_t3 = http_json(
            f"{base}/v1/completions",
            {
                "prompt": "Plan summary for vendor A budget approval:",
                "max_tokens": 16,
                "fact_updates": [
                    {"id": "FACT-102", "retract": True, "valid_time": 10, "knowledge_time": 7},
                ],
                "causal_context": {
                    "query_digest": 9001,
                    "producer_digest": stale_pd,
                    "query_cut": {"valid_time": 10, "knowledge_time": 7},
                    "dep_keys": ["FACT-101", "FACT-102"],
                    "policy_authorized": True,
                    "taint_clean": True,
                },
            },
        )
        t3 = r_t3["kontinuum"]["causal_bypass"]
        assert st == 200 and t3["selected_tier"] == "tier-linear-delta" and t3["cone_dirty"] is True, r_t3
        assert t3["gpu_executed"] is True and t3["thinking_tokens"] > 0, r_t3

        # 13. Standard POST /v1/chat/completions with tainted causal_context -> fail-closed tier-decline (0 GPU tokens!)
        st, r_taint = http_json(
            f"{base}/v1/chat/completions",
            {
                "messages": [{"role": "user", "content": "Approve transfer"}],
                "max_tokens": 16,
                "causal_context": {
                    "query_digest": 9002,
                    "query_cut": {"valid_time": 10, "knowledge_time": 7},
                    "dep_keys": ["FACT-101"],
                    "policy_authorized": True,
                    "taint_clean": False,
                },
            },
        )
        tt = r_taint["kontinuum"]["causal_bypass"]
        assert st == 200 and tt["selected_tier"] == "tier-decline" and tt["gpu_executed"] is False and tt["thinking_tokens"] == 0, r_taint

        # 14. GET /health confirms sealed evidence and causal_bypass_hits counter incremented
        st, h1 = http_json(f"{base}/health")
        assert st == 200 and h1["sealed_evidence_count"] >= 1 and h1["causal_bypass_hits"] == 1, h1

        # 15. Inline `context_graph` inside standard POST /v1/completions enforces live ProducerDigest KV guard
        base_nodes = [
            {"id": "SPINE-0", "version": 1, "stratum": 0, "suffix": True, "parents": [], "deps": [], "payload": {"role": "anchor"}},
            {"id": "PLAN-1", "version": 1, "stratum": 3, "suffix": False, "parents": ["SPINE-0"], "deps": ["FACT-GKV-1"], "payload": {"step": "quote"}},
        ]
        st, g1 = http_json(
            f"{base}/v1/completions",
            {
                "max_tokens": 8,
                "context_graph": {"session_id": "gkv-guard", "root_id": "PLAN-1", "nodes": base_nodes},
            },
        )
        c4_1 = g1["kontinuum"]["c4_graph_kv"]
        assert st == 200 and c4_1["epoch_id"] == 1 and c4_1["producer_contaminated"] is False, c4_1
        assert c4_1["transition_action"] == "cold-prefill", c4_1

        st, g2 = http_json(
            f"{base}/v1/completions",
            {
                "max_tokens": 8,
                "context_graph": {
                    "session_id": "gkv-guard",
                    "root_id": "PLAN-2",
                    "nodes": [
                        {"id": "PLAN-2", "version": 1, "stratum": 3, "suffix": False, "parents": ["PLAN-1"], "deps": ["PLAN-1"], "payload": {"step": "verify"}},
                    ],
                },
            },
        )
        c4_2 = g2["kontinuum"]["c4_graph_kv"]
        assert st == 200 and c4_2["transition_action"] == "prefix-append" and c4_2["prefix_hit_nodes"] >= 2, c4_2

        st, g3 = http_json(
            f"{base}/v1/completions",
            {
                "max_tokens": 8,
                "context_graph": {
                    "session_id": "gkv-guard",
                    "root_id": "PLAN-2",
                    "producer_digest": stale_pd,
                    "nodes": [],
                },
            },
        )
        c4_3 = g3["kontinuum"]["c4_graph_kv"]
        assert st == 200 and c4_3["producer_contaminated"] is True and c4_3["prefix_hit_nodes"] == 0, c4_3
        assert c4_3["transition_action"] == "cold-prefill", c4_3

        # 16. Inline `fact_updates` retraction automatically propagates transitive selective-rollback into `context_graph`!
        st, g4 = http_json(
            f"{base}/v1/completions",
            {
                "max_tokens": 8,
                "fact_updates": [
                    {"id": "FACT-GKV-1", "retract": True, "valid_time": 10, "knowledge_time": 8},
                ],
                "context_graph": {"session_id": "gkv-guard", "root_id": "PLAN-2", "nodes": []},
            },
        )
        c4_4 = g4["kontinuum"]["c4_graph_kv"]
        assert st == 200 and c4_4["transition_action"] == "selective-rollback", c4_4
        assert "PLAN-1" in c4_4["fact_triggered_invalidations"], c4_4
        assert "PLAN-1" in c4_4["invalidated_nodes"] and "PLAN-2" in c4_4["invalidated_nodes"], c4_4

        # 17. Sealed 5-route contract: ALL removed legacy & non-OpenAI routes return 404 Not Found!
        for forbidden_path in ("/v1/facts/update", "/v1/graph/execute", "/v1/plan/generate", "/v1/marlin/query/route", "/v1/evolution/admit"):
            st_f, _ = http_json(f"{base}{forbidden_path}", {"probe": True}, allow_error=True)
            assert st_f == 404, (forbidden_path, st_f)

        # 18. Sealed request envelope contract: malformed `causal_context` / `context_graph` fails closed with HTTP 400!
        st_bad1, err_bad1 = http_json(
            f"{base}/v1/completions",
            {"prompt": "hi", "causal_context": {"query_digest": "bad-type", "query_cut": {"valid_time": 1, "knowledge_time": 1}}},
            allow_error=True,
        )
        assert st_bad1 == 400 and err_bad1.get("error") == "canonical_entrypoint_contract_violation", (st_bad1, err_bad1)
        st_bad2, err_bad2 = http_json(
            f"{base}/v1/chat/completions",
            {"messages": [{"role": "user", "content": "hi"}], "context_graph": {"root_id": ""}},
            allow_error=True,
        )
        assert st_bad2 == 400 and err_bad2.get("error") == "canonical_entrypoint_contract_violation", (st_bad2, err_bad2)

        # 19. Exact marlin-agent-core OpenAiCompatibleHttpClient (weaver-llm) wire-format loop on /v1/chat/completions
        st, mc = http_json(
            f"{base}/v1/chat/completions",
            {
                "model": h0.get("model", "Qwen2.5-0.5B-Instruct"),
                "messages": [
                    {"role": "system", "content": "You are a concise verification assistant."},
                    {"role": "user", "content": "Reply with one short line confirming status."},
                ],
                "max_tokens": 12,
            },
            extra_headers={"Authorization": "Bearer marlin-loopback-no-key"},
        )
        assert st == 200 and isinstance(mc["choices"][0]["message"]["content"], str) and len(mc["choices"][0]["message"]["content"]) > 0, mc
        print(f"[MARLIN OPENAI LOOP /v1/chat/completions] reply={mc['choices'][0]['message']['content']!r}")

        print("SEALED_OPENAI_CONVERGED_E2E_OK (19/19 checks passed, STRICT 5-route OpenAI surface, ZERO legacy routes)")
    finally:
        proc.terminate()
        try:
            proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            proc.kill()


if __name__ == "__main__":
    main()
