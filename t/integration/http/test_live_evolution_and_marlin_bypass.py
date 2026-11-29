#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""Live HTTP/1.1 integration & adversarial test for Kontinuum's engine-side
Four-Plane Live Evolution (`/v1/engine/epoch`, `/v1/engine/evolution/admit`)
and Marlin-Class Bi-Temporal Zero-Thinking Bypass (`/v1/marlin/query/route`).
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
SERVE_BIN = os.path.join(
    ROOT, ".gerbil", "service" if sys.platform == "darwin" else "bin", "kontinuum-serve"
)
MODEL_DIR = os.environ.get(
    "KONTINUUM_MODEL_DIR", os.path.join(ROOT, ".cache", "models", "Qwen2.5-0.5B-Instruct")
)
QUANT = os.environ.get("KONTINUUM_QUANT", "q4")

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


def http_json(url: str, payload=None):
    data = None if payload is None else json.dumps(payload).encode("utf-8")
    headers = {"Content-Type": "application/json"} if data is not None else {}
    req = urllib.request.Request(url, data=data, headers=headers, method="POST" if data is not None else "GET")
    with urllib.request.urlopen(req, timeout=15) as resp:
        return resp.status, json.loads(resp.read().decode("utf-8"))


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


def main():
    assert os.path.exists(SERVE_BIN), f"missing {SERVE_BIN}; run `just build-server` first"
    assert os.path.isdir(MODEL_DIR), f"missing model dir {MODEL_DIR}"
    port = pick_free_port()
    base = f"http://127.0.0.1:{port}"
    env = os.environ.copy()
    env.update(
        {
            "KONTINUUM_PORT": str(port),
            "KONTINUUM_MODEL_DIR": MODEL_DIR,
            "KONTINUUM_QUANT": QUANT,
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

        # 1. GET /v1/evolution/epoch -> genesis Epoch 1
        st, ep = http_json(f"{base}/v1/evolution/epoch")
        assert st == 200 and ep["epoch_id"] == 1 and ep["worker_healthy"] is True, ep
        p100 = ep["producer_digest"]
        p200 = {**p100, "prefix_layer": 12}

        # 2. Unverified native-eval with valid Metal MSL -> sandboxed + qualified-0ulp on live Metal GPU
        st, r_eval = http_json(
            f"{base}/v1/evolution/admit",
            {
                "artifact_sha256": "sha-http-metal-ok",
                "trust_domain": "native-eval",
                "certified": False,
                "producer_digest": p100,
                "msl_source": VALID_MSL,
                "msl_fn_name": "kont_http_cand_ok",
                "eval_dim": 512,
                "eval_batch": 8,
            },
        )
        assert st == 200 and r_eval["status"] == "sandboxed" and r_eval["published_epoch"] == 1, r_eval
        mq = r_eval["metal_qualification"]
        assert mq["status"] == "qualified-0ulp" and mq["exact_0ulp"] is True and mq["weight_intact"] is True, mq
        assert mq["isolated_subprocess"] is True, mq
        print(
            f"[LIVE METAL SUBPROCESS rmsnorm_f32] hot-compile={mq['compile_us']} us, "
            f"baseline={mq['baseline_us']} us, candidate={mq['candidate_us']} us, "
            f"isolated={mq['isolated_subprocess']}, status={mq['status']}"
        )

        # 3. Unverified native-eval with drifting MSL mutant -> diff-mismatch caught!
        st, r_drift = http_json(
            f"{base}/v1/evolution/admit",
            {
                "artifact_sha256": "sha-http-metal-drift",
                "trust_domain": "native-eval",
                "certified": False,
                "producer_digest": p100,
                "msl_source": DRIFT_MSL,
                "msl_fn_name": "kont_http_cand_drift",
            },
        )
        assert st == 200 and r_drift["metal_qualification"]["status"] == "diff-mismatch", r_drift

        # 4. Unverified native-prod -> declined fail-closed
        st, r_uncert = http_json(
            f"{base}/v1/evolution/admit",
            {
                "artifact_sha256": "sha-uncert-prod",
                "trust_domain": "native-prod",
                "certified": False,
                "producer_digest": p100,
            },
        )
        assert st == 200 and r_uncert["status"] == "declined" and r_uncert["admissible_routes"] == ["decline"], r_uncert

        # 5. Managed logic rollout with matching ProducerDigest -> Epoch 2 (live-reuse-kv)
        st, r_v2 = http_json(
            f"{base}/v1/evolution/admit",
            {
                "artifact_sha256": "sha-policy-v2",
                "trust_domain": "managed-logic",
                "certified": True,
                "parser_rev": 2,
                "extra_workspace_cells": 1,
                "expected_epoch": 1,
                "producer_digest": p100,
                "kv_root": {"root_id": 10, "producer_digest": p100, "token_count": 4096, "readable": True},
            },
        )
        assert st == 200 and r_v2["status"] == "published" and r_v2["published_epoch"] == 2, r_v2
        assert r_v2["selected_route"] == "live-reuse-kv" and r_v2["kv_reusable"] is True, r_v2

        # 6. Certified native-prod with changed ProducerDigest -> Epoch 3 (live-recompute-kv, reuse blocked!)
        st, r_v3 = http_json(
            f"{base}/v1/evolution/admit",
            {
                "artifact_sha256": "sha-kernel-v3",
                "trust_domain": "native-prod",
                "certified": True,
                "parser_rev": 2,
                "extra_workspace_cells": 1,
                "expected_epoch": 2,
                "producer_digest": p200,
                "kv_root": {"root_id": 10, "producer_digest": p100, "token_count": 4096, "readable": True},
            },
        )
        assert st == 200 and r_v3["status"] == "published" and r_v3["published_epoch"] == 3, r_v3
        assert r_v3["selected_route"] == "live-recompute-kv" and r_v3["kv_reusable"] is False, r_v3

        # 7. Peer-B budget surge violation -> declined
        st, r_surge = http_json(
            f"{base}/v1/evolution/admit",
            {
                "artifact_sha256": "sha-surge",
                "trust_domain": "managed-logic",
                "certified": True,
                "extra_workspace_cells": 12,
                "expected_epoch": 3,
                "peer_b_protected": True,
                "producer_digest": p200,
            },
        )
        assert st == 200 and r_surge["status"] == "declined" and r_surge["peer_budget_ok"] is False, r_surge

        # 8. Dry-run causal bypass routing via unified POST /v1/evolution/calibrate (action="route")
        base_ev = {
            "evidence_id": 1,
            "query_digest": 777,
            "lineage_root_id": 10,
            "producer_digest": p200,
            "sealed_cut": {"valid_time": 10, "knowledge_time": 5},
            "dep_keys": [101, 102],
            "taint_clean": True,
            "from_0ulp": True,
            "payload": {"decision": "approve_vendor_A", "verified_by": "0ulp-evidence"},
        }
        st, m_bypass = http_json(
            f"{base}/v1/evolution/calibrate",
            {
                "action": "route",
                "evidence": base_ev,
                "query_digest": 777,
                "producer_digest": p200,
                "query_cut": {"valid_time": 10, "knowledge_time": 6},
                "temporal_events": [{"subject_key": 999, "valid_time": 10, "knowledge_time": 6}],
                "kv_prefix_clean": True,
                "policy_authorized": True,
                "delta_tokens": 48,
                "full_tokens": 512,
            },
        )
        assert st == 200 and m_bypass["selected_tier"] == "tier-bypass", m_bypass
        assert m_bypass["thinking_tokens"] == 0 and m_bypass["tokens_saved"] == 512, m_bypass
        assert m_bypass["bypass_payload"]["decision"] == "approve_vendor_A", m_bypass

        # 9. Late knowledgeTime retraction on dep key 102 (validTime unchanged!) -> Tier-1 Linear Delta!
        st, m_delta = http_json(
            f"{base}/v1/evolution/calibrate",
            {
                "action": "route",
                "evidence": base_ev,
                "query_digest": 777,
                "producer_digest": p200,
                "query_cut": {"valid_time": 10, "knowledge_time": 6},
                "temporal_events": [{"subject_key": 102, "valid_time": 10, "knowledge_time": 6}],
                "kv_prefix_clean": True,
                "policy_authorized": True,
                "delta_tokens": 48,
                "full_tokens": 512,
            },
        )
        assert st == 200 and m_delta["selected_tier"] == "tier-linear-delta" and m_delta["cone_dirty"] is True, m_delta
        assert m_delta["thinking_tokens"] == 48 and m_delta["bypass_payload"] is False, m_delta

        # 10. Non-0-ULP provenance blocks Tier-0 bypass even when cone is clean!
        st, m_nondet = http_json(
            f"{base}/v1/evolution/calibrate",
            {
                "action": "route",
                "evidence": {**base_ev, "from_0ulp": False},
                "query_digest": 777,
                "producer_digest": p200,
                "query_cut": {"valid_time": 10, "knowledge_time": 6},
                "temporal_events": [],
                "kv_prefix_clean": True,
                "policy_authorized": True,
                "delta_tokens": 48,
                "full_tokens": 512,
            },
        )
        assert st == 200 and m_nondet["selected_tier"] == "tier-linear-delta", m_nondet
        assert "tier-bypass" not in m_nondet["admissible_tiers"], m_nondet

        # 11. Tainted evidence fails closed uniquely to tier-decline!
        st, m_taint = http_json(
            f"{base}/v1/evolution/calibrate",
            {
                "action": "route",
                "evidence": {**base_ev, "taint_clean": False},
                "query_digest": 777,
                "producer_digest": p200,
                "query_cut": {"valid_time": 10, "knowledge_time": 6},
                "temporal_events": [],
                "kv_prefix_clean": True,
                "policy_authorized": True,
                "delta_tokens": 48,
                "full_tokens": 512,
            },
        )
        assert st == 200 and m_taint["selected_tier"] == "tier-decline", m_taint
        assert m_taint["admissible_tiers"] == ["tier-decline"], m_taint

        # 12. Real Q4_0 SGMM 8x64 candidate PSO hot-compiled & 0-ULP + B=1==B=8 verified in isolated OS subprocess!
        st, r_q4_ok = http_json(
            f"{base}/v1/evolution/admit",
            {
                "artifact_sha256": "sha-http-q4-ok",
                "trust_domain": "native-eval",
                "certified": False,
                "producer_digest": p200,
                "eval_op": "gemm_q4_0",
                "msl_source": VALID_Q4_SGMM_MSL,
                "msl_fn_name": "kont_http_q4_8x64_ok",
                "eval_dim": 256,
                "eval_batch": 8,
            },
        )
        assert st == 200 and r_q4_ok["status"] == "sandboxed" and r_q4_ok["published_epoch"] == 3, r_q4_ok
        mq4 = r_q4_ok["metal_qualification"]
        assert mq4["status"] == "qualified-0ulp" and mq4["exact_0ulp"] is True, mq4
        assert mq4["weight_intact"] is True and mq4["isolated_subprocess"] is True, mq4
        print(
            f"[LIVE METAL SUBPROCESS gemm_q4_0]   hot-compile={mq4['compile_us']} us, "
            f"baseline={mq4['baseline_us']} us, candidate={mq4['candidate_us']} us, "
            f"isolated={mq4['isolated_subprocess']}, status={mq4['status']}"
        )

        # 13. Real Q4_0 SGMM drifting mutant caught in isolated OS subprocess!
        st, r_q4_drift = http_json(
            f"{base}/v1/evolution/admit",
            {
                "artifact_sha256": "sha-http-q4-drift",
                "trust_domain": "native-eval",
                "certified": False,
                "producer_digest": p200,
                "eval_op": "gemm_q4_0",
                "msl_source": DRIFT_Q4_SGMM_MSL,
                "msl_fn_name": "kont_http_q4_8x64_drift",
                "eval_dim": 256,
                "eval_batch": 8,
            },
        )
        assert st == 200 and r_q4_drift["metal_qualification"]["status"] == "diff-mismatch", r_q4_drift

        # 14. Weight-mutating GPU kernel in isolated OS subprocess -> trips server fail-closed latch while server stays alive!
        st, r_corrupt = http_json(
            f"{base}/v1/evolution/admit",
            {
                "artifact_sha256": "sha-http-corrupt-w",
                "trust_domain": "native-eval",
                "certified": False,
                "producer_digest": p200,
                "eval_op": "rmsnorm_f32",
                "msl_source": CORRUPT_WEIGHT_MSL,
                "msl_fn_name": "kont_http_corrupt_w",
            },
        )
        assert st == 200 and r_corrupt["worker_healthy"] is False, r_corrupt
        assert r_corrupt["metal_qualification"]["status"] == "weight-mutated-fault", r_corrupt
        assert r_corrupt["metal_qualification"]["isolated_subprocess"] is True, r_corrupt

        # 15. Latched server fails closed on subsequent admit; POST /v1/evolution/admit action=reset_worker cleanly re-arms!
        st, r_latched = http_json(
            f"{base}/v1/evolution/admit",
            {
                "artifact_sha256": "sha-after-fault",
                "trust_domain": "managed-logic",
                "certified": True,
                "expected_epoch": 3,
                "producer_digest": p200,
            },
        )
        assert st == 200 and r_latched["status"] == "declined" and r_latched["worker_healthy"] is False, r_latched
        st, r_reset = http_json(f"{base}/v1/evolution/admit", {"action": "reset_worker"})
        assert st == 200 and r_reset["worker_healthy"] is True and r_reset["status"] == "reset-ok", r_reset
        st, ep_end = http_json(f"{base}/v1/evolution/epoch")
        assert st == 200 and ep_end["epoch_id"] == 3 and ep_end["worker_healthy"] is True, ep_end

        # 16. Context-Graph anti-hallucination calibration: 1,000,000x fake speedup -> score 0 + exact broken edges!
        st, cal_bad = http_json(
            f"{base}/v1/evolution/calibrate",
            {
                "llm_claimed_pass": True,
                "evidence": {
                    "expected_sha": "sha-h",
                    "receipt_sha": "sha-h",
                    "expected_producer": p200,
                    "receipt_producer": p100,
                    "cmd_receipt_ok": True,
                    "hw_receipt_ok": False,
                    "user_spec_ok": True,
                    "bitemporal_clean": True,
                    "taint_clean": True,
                },
                "weights": {"token_saving": 10, "latency_gain": 2, "kv_reuse": 5, "peer_headroom": 3},
                "metrics": {"token_saving": 1000000, "latency_gain": 1000000, "kv_reuse_bonus": 1000, "peer_headroom": 1000},
            },
        )
        assert st == 200 and cal_bad["verdict"] == "calibrated-reject", cal_bad
        assert cal_bad["hallucination_caught"] is True and cal_bad["effective_score"] == 0, cal_bad
        assert "hw-unverified" in cal_bad["broken_edges"] and "producer-mismatch" in cal_bad["broken_edges"], cal_bad

        # 17. Context-Graph verified candidate promotes with positive weighted score & empty broken_edges!
        st, cal_ok = http_json(
            f"{base}/v1/evolution/calibrate",
            {
                "llm_claimed_pass": False,
                "evidence": {
                    "expected_sha": "sha-ok",
                    "receipt_sha": "sha-ok",
                    "expected_producer": p200,
                    "receipt_producer": p200,
                    "cmd_receipt_ok": True,
                    "hw_receipt_ok": True,
                    "user_spec_ok": True,
                    "bitemporal_clean": True,
                    "taint_clean": True,
                },
                "weights": {"token_saving": 10, "latency_gain": 2, "kv_reuse": 5, "peer_headroom": 3},
                "metrics": {"token_saving": 512, "latency_gain": 10, "kv_reuse_bonus": 100, "peer_headroom": 20},
            },
        )
        assert st == 200 and cal_ok["verdict"] == "promote" and cal_ok["broken_edges"] == [], cal_ok
        assert cal_ok["effective_score"] == 5700 and cal_ok["hallucination_caught"] is False, cal_ok

        # 18. Real Split-8 COW-Coalesced FlashGQA Merge candidate PSO hot-compiled & 0-ULP verified in isolated OS subprocess!
        st, r_fg_ok = http_json(
            f"{base}/v1/evolution/admit",
            {
                "artifact_sha256": "sha-http-flashgqa-ok",
                "trust_domain": "native-eval",
                "certified": False,
                "producer_digest": p200,
                "eval_op": "flash_gqa_s8_merge",
                "msl_source": VALID_FLASH_GQA_MERGE_MSL,
                "msl_fn_name": "kont_http_flash_merge_ok",
                "eval_dim": 8,
                "eval_batch": 8,
            },
        )
        assert st == 200 and r_fg_ok["status"] == "sandboxed", r_fg_ok
        mfg = r_fg_ok["metal_qualification"]
        assert mfg["status"] == "qualified-0ulp" and mfg["exact_0ulp"] is True and mfg["isolated_subprocess"] is True, mfg
        print(
            f"[LIVE METAL SUBPROCESS flash_gqa_s8] hot-compile={mfg['compile_us']} us, "
            f"baseline={mfg['baseline_us']} us, candidate={mfg['candidate_us']} us, "
            f"isolated={mfg['isolated_subprocess']}, status={mfg['status']}"
        )

        # 19. FlashGQA drifting mutant caught in isolated OS subprocess!
        st, r_fg_drift = http_json(
            f"{base}/v1/evolution/admit",
            {
                "artifact_sha256": "sha-http-flashgqa-drift",
                "trust_domain": "native-eval",
                "certified": False,
                "producer_digest": p200,
                "eval_op": "flash_gqa_s8_merge",
                "msl_source": DRIFT_FLASH_GQA_MERGE_MSL,
                "msl_fn_name": "kont_http_flash_merge_drift",
                "eval_dim": 8,
                "eval_batch": 8,
            },
        )
        assert st == 200 and r_fg_drift["metal_qualification"]["status"] == "diff-mismatch", r_fg_drift

        # 20. Turn 1: Native POST /v1/completions with `causal_context` -> Cold Real Qwen2.5 Metal GPU Decode + Auto-Seal!
        st, r_t1 = http_json(
            f"{base}/v1/completions",
            {
                "prompt": "Plan summary for vendor A budget approval:",
                "max_tokens": 16,
                "causal_context": {
                    "query_digest": 9001,
                    "producer_digest": p200,
                    "query_cut": {"valid_time": 10, "knowledge_time": 5},
                    "dep_keys": ["FACT-101", "FACT-102"],
                    "policy_authorized": True,
                    "taint_clean": True,
                },
            },
        )
        t1 = r_t1["kontinuum"]["causal_bypass"]
        t1_text = r_t1["choices"][0]["text"]
        assert st == 200 and t1["selected_tier"] == "tier-full-cold" and t1["gpu_executed"] is True, r_t1
        assert t1["thinking_tokens"] > 0 and t1["auto_sealed"] is True and len(t1_text) > 0, r_t1

        # 21. Turn 2: Unrelated fact FACT-999 retracted via unified POST /v1/facts/update ->
        #             Native POST /v1/completions hits Tier-0 Zero-Thinking Bypass (0 GPU tokens, sub-ms!)
        st, _ = http_json(
            f"{base}/v1/facts/update",
            {"id": "FACT-999", "retract": True, "valid_time": 10, "knowledge_time": 6},
        )
        assert st == 200
        st, r_t2 = http_json(
            f"{base}/v1/completions",
            {
                "prompt": "Plan summary for vendor A budget approval:",
                "max_tokens": 16,
                "causal_context": {
                    "query_digest": 9001,
                    "producer_digest": p200,
                    "query_cut": {"valid_time": 10, "knowledge_time": 6},
                    "dep_keys": ["FACT-101", "FACT-102"],
                    "policy_authorized": True,
                    "taint_clean": True,
                },
            },
        )
        t2 = r_t2["kontinuum"]["causal_bypass"]
        t2_text = r_t2["choices"][0]["text"]
        assert st == 200 and t2["selected_tier"] == "tier-bypass" and t2["gpu_executed"] is False, r_t2
        assert t2["thinking_tokens"] == 0 and t2["tokens_saved"] == t1["thinking_tokens"], r_t2
        assert t2_text == t1_text, (t2_text, t1_text)
        speedup = t1["wall_ms"] / max(t2["wall_ms"], 0.001)
        print(
            f"[LIVE TIER-0 BYPASS via /v1/completions vs REAL QWEN2.5 METAL GPU] "
            f"cold_gpu={t1['wall_ms']:.2f} ms ({t1['thinking_tokens']} tok) -> "
            f"tier0_bypass={t2['wall_ms']:.3f} ms (0 tok, saved={t2['tokens_saved']} tok, speedup={speedup:.1f}x)"
        )

        # 22. Turn 3: Late knowledge_time retraction on dep FACT-102 via unified POST /v1/facts/update
        #             (valid_time unchanged!) -> Tier-0 blocked, re-runs real GPU!
        st, _ = http_json(
            f"{base}/v1/facts/update",
            {"id": "FACT-102", "retract": True, "valid_time": 10, "knowledge_time": 7},
        )
        assert st == 200
        st, r_t3 = http_json(
            f"{base}/v1/completions",
            {
                "prompt": "Plan summary for vendor A budget approval:",
                "max_tokens": 16,
                "causal_context": {
                    "query_digest": 9001,
                    "producer_digest": p200,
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

        print("LIVE_EVOLUTION_AND_CAUSAL_BYPASS_HTTP_OK (22/22 checks passed, unified Plan A API + top-level modules/)")
    finally:
        proc.terminate()
        try:
            proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            proc.kill()


if __name__ == "__main__":
    main()
