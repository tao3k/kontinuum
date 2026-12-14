;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Profile-Driven Hardware Backend Declarations for `DecisionHead`
;;; (`reasoning/decision-head/decision-head-backend-profiles.ss`).
;;;
;;; Architectural Principle:
;;;   `DecisionHead` itself is 100% hardware-agnostic. Machine/accelerator
;;;   backends (Apple Silicon Metal, NVIDIA CUDA, ROCm, Vulkan, portable CPU)
;;;   are composable `:clan/poo/type` sealed `Record` + `.mix` Profiles —
;;;   NEVER separate per-machine DecisionHead modules.
;;;   Callers pass any `Profiles.platforms` hardware record (e.g.
;;;   `(.@ AppleSiliconProProfile. hardware)` or `(.@ CudaAdaProfile. hardware)`),
;;;   any `DecisionHeadBackendProfile.`, or a backend symbol into
;;;   `resolve-decision-head-backend-profile` / `decision-head-mount-backend!`.
;;;
;;; Strictly ZERO direct C/FFI imports.

(import (only-in :clan/poo/object .@ .cc .def .has? .mix .o object?)
        (only-in :clan/poo/type define-type Record Symbol String Bool Object Exactly element?)
        (only-in :clan/poo/number Integer)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-os-port-kind))

(export
  DecisionHeadKernelNamesContract
  DecisionHeadBackendProfileContract
  DecisionHeadDefaultKernelNames.
  DecisionHeadBackendProfileBase.
  PortableCpuDecisionHeadBackendProfile.
  AppleMetalDecisionHeadBackendProfile.
  CudaDecisionHeadBackendProfile.
  derive-decision-head-backend-profile
  resolve-decision-head-backend-profile)

(define-type DecisionHeadKernelNamesContract
  (.cc (Record linear: [String]
               add-broadcast: [String]
               layernorm: [String]
               set-attn: [String]
               bilinear: [String]
               concat-qo: [String]
               scale-logits: [String])
       identity: 'reasoning/temporal-causality/decision-head-kernel-names
       sealed: #t))

(define-type DecisionHeadBackendProfileContract
  (.cc (Record profile-id: [Symbol]
               backend: [Symbol]
               shader-language: [Symbol]
               zero-copy-resident?: [Bool]
               zero-ffi?: [(Exactly #t)]
               max-options: [Integer]
               max-head-dim: [Integer]
               align-bytes: [Integer]
               kernel-names: [DecisionHeadKernelNamesContract]
               kernel-source: [String])
       identity: 'reasoning/temporal-causality/decision-head-backend-profile
       sealed: #t))

(.def DecisionHeadDefaultKernelNames.
  linear: "dh_linear_f32"
  add-broadcast: "dh_add_broadcast_f32"
  layernorm: "dh_layernorm_f32"
  set-attn: "dh_set_attn_f32"
  bilinear: "dh_bilinear_logits_f32"
  concat-qo: "dh_concat_qo_f32"
  scale-logits: "dh_scale_logits_f32")

(.def DecisionHeadBackendProfileBase.
  profile-id: 'decision-head-backend-portable-cpu
  backend: 'portable-cpu
  shader-language: 'cpu-flonum
  zero-copy-resident?: #f
  zero-ffi?: #t
  max-options: 32
  max-head-dim: 256
  align-bytes: 256
  kernel-names: DecisionHeadDefaultKernelNames.
  kernel-source: "")

(def (derive-decision-head-backend-profile base (overrides :~ (lambda (x) (element? Object x))))
  (let ((derived (.mix overrides base)))
    (unless (element? DecisionHeadBackendProfileContract derived)
      (error "derive-decision-head-backend-profile: derived profile violates sealed contract" derived))
    derived))

(def PortableCpuDecisionHeadBackendProfile.
  DecisionHeadBackendProfileBase.)

;; Dimension-agnostic multi-kind MSL kernel bundle (7 ops covering all 3
;; `DecisionHeadKindSymbol`s for ANY H/D/L/NH/HD/F) bound strictly as a
;; Profile extension via `.mix` — zero Metal coupling in DecisionHead logic.
(def +dh-msl-kernel-source+
"
#include <metal_stdlib>
using namespace metal;

inline float dh_gelu_exact(float x) {
    float z = x * 0.7071067811865475f;
    float az = fabs(z);
    float t = 1.0f / (1.0f + 0.3275911f * az);
    float poly = t * (0.254829592f + t * (-0.284496736f + t * (1.421413741f +
                 t * (-1.453152027f + t * 1.061405429f))));
    float erfa = 1.0f - poly * exp(-az * az);
    float erfv = (z < 0.0f) ? -erfa : erfa;
    return 0.5f * x * (1.0f + erfv);
}

kernel void dh_linear_f32(
    device const float* A     [[buffer(0)]],
    device const float* B     [[buffer(1)]],
    device const float* bias  [[buffer(2)]],
    device float*       C     [[buffer(3)]],
    constant uint&      M     [[buffer(4)]],
    constant uint&      N     [[buffer(5)]],
    constant uint&      K     [[buffer(6)]],
    constant uint&      has_b [[buffer(7)]],
    constant uint&      mode  [[buffer(8)]],
    uint3 tgid [[threadgroup_position_in_grid]],
    uint  tid  [[thread_index_in_threadgroup]])
{
    uint sg   = tid >> 5;
    uint lane = tid & 31u;
    uint m    = tgid.y;
    uint n    = (tgid.x << 2) + sg;
    if (m >= M || n >= N) return;

    device const float* a_row = A + m * K;
    device const float* b_row = B + n * K;
    float acc = 0.0f;
    if ((K & 3u) == 0u) {
        device const float4* a4 = reinterpret_cast<device const float4*>(a_row);
        device const float4* b4 = reinterpret_cast<device const float4*>(b_row);
        uint k4 = K >> 2;
        for (uint i = lane; i < k4; i += 32u) {
            acc += dot(a4[i], b4[i]);
        }
    } else {
        for (uint i = lane; i < K; i += 32u) {
            acc += a_row[i] * b_row[i];
        }
    }
    acc = simd_sum(acc);
    if (lane == 0u) {
        if (has_b != 0u) acc += bias[n];
        uint idx = m * N + n;
        if (mode == 1u) {
            C[idx] = dh_gelu_exact(acc);
        } else if (mode == 2u) {
            C[idx] += acc;
        } else if (mode == 3u) {
            C[idx] = acc / (1.0f + exp(-acc));
        } else if (mode == 4u) {
            C[idx] = (acc > 0.0f) ? acc : 0.0f;
        } else {
            C[idx] = acc;
        }
    }
}

kernel void dh_add_broadcast_f32(
    device float*       opts  [[buffer(0)]],
    device const float* q_emb [[buffer(1)]],
    constant uint&      D     [[buffer(2)]],
    uint3 tgid [[threadgroup_position_in_grid]],
    uint  tid  [[thread_index_in_threadgroup]])
{
    uint off = tgid.x * D;
    for (uint d = tid; d < D; d += 256u) {
        opts[off + d] += q_emb[d];
    }
}

kernel void dh_layernorm_f32(
    device const float* X   [[buffer(0)]],
    device const float* W   [[buffer(1)]],
    device const float* B   [[buffer(2)]],
    device float*       Out [[buffer(3)]],
    constant uint&      D   [[buffer(4)]],
    constant float&     eps [[buffer(5)]],
    uint3 tgid [[threadgroup_position_in_grid]],
    uint  tid  [[thread_index_in_threadgroup]])
{
    threadgroup float sm[8];
    uint sg   = tid >> 5;
    uint lane = tid & 31u;
    uint off  = tgid.x * D;

    float s = 0.0f;
    for (uint d = tid; d < D; d += 256u) s += X[off + d];
    s = simd_sum(s);
    if (lane == 0u) sm[sg] = s;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (tid == 0u) {
        float tot = 0.0f;
        for (uint i = 0u; i < 8u; ++i) tot += sm[i];
        sm[0] = tot / float(D);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    float mean = sm[0];

    float v = 0.0f;
    for (uint d = tid; d < D; d += 256u) {
        float diff = X[off + d] - mean;
        v += diff * diff;
    }
    v = simd_sum(v);
    if (lane == 0u) sm[sg] = v;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (tid == 0u) {
        float tot = 0.0f;
        for (uint i = 0u; i < 8u; ++i) tot += sm[i];
        sm[0] = rsqrt(tot / float(D) + eps);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    float inv_s = sm[0];

    for (uint d = tid; d < D; d += 256u) {
        float norm = (X[off + d] - mean) * inv_s;
        Out[off + d] = norm * W[d] + B[d];
    }
}

kernel void dh_set_attn_f32(
    device const float* qkv      [[buffer(0)]],
    device float*       attn_out [[buffer(1)]],
    constant uint&      K        [[buffer(2)]],
    constant uint&      D        [[buffer(3)]],
    constant uint&      HD       [[buffer(4)]],
    constant float&     inv_shd  [[buffer(5)]],
    uint3 tgid [[threadgroup_position_in_grid]],
    uint  tid  [[thread_index_in_threadgroup]])
{
    threadgroup float partial[8];
    threadgroup float scores[32];
    uint i      = tgid.x;
    uint hd     = tgid.y;
    uint sg     = tid >> 5;
    uint lane   = tid & 31u;
    uint n_sg   = (HD + 31u) >> 5;
    uint stride = 3u * D;
    uint h_off  = hd * HD;
    float qv    = (tid < HD) ? qkv[i * stride + h_off + tid] : 0.0f;

    for (uint j = 0u; j < K; ++j) {
        float k_val = (tid < HD) ? qkv[j * stride + D + h_off + tid] : 0.0f;
        float dot = simd_sum(qv * k_val);
        if (lane == 0u && sg < 8u) partial[sg] = dot;
        threadgroup_barrier(mem_flags::mem_threadgroup);
        if (tid == 0u) {
            float tot = 0.0f;
            for (uint s = 0u; s < n_sg; ++s) tot += partial[s];
            scores[j] = tot * inv_shd;
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    if (tid == 0u) {
        float smax = -1e30f;
        for (uint j = 0u; j < K; ++j) smax = max(smax, scores[j]);
        float denom = 0.0f;
        for (uint j = 0u; j < K; ++j) {
            float e = exp(scores[j] - smax);
            scores[j] = e;
            denom += e;
        }
        float inv_d = (denom > 0.0f) ? (1.0f / denom) : (1.0f / float(K));
        for (uint j = 0u; j < K; ++j) scores[j] *= inv_d;
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);

    if (tid < HD) {
        float out_v = 0.0f;
        for (uint j = 0u; j < K; ++j) {
            out_v += scores[j] * qkv[j * stride + 2u * D + h_off + tid];
        }
        attn_out[i * D + h_off + tid] = out_v;
    }
}

kernel void dh_bilinear_logits_f32(
    device const float* qc     [[buffer(0)]],
    device const float* oc     [[buffer(1)]],
    device float*       logits [[buffer(2)]],
    constant uint&      D      [[buffer(3)]],
    constant float&     scale  [[buffer(4)]],
    uint3 tgid [[threadgroup_position_in_grid]],
    uint  tid  [[thread_index_in_threadgroup]])
{
    threadgroup float sm[8];
    uint sg   = tid >> 5;
    uint lane = tid & 31u;
    uint off  = tgid.x * D;
    float acc = 0.0f;
    for (uint d = tid; d < D; d += 256u) {
        acc += qc[d] * oc[off + d];
    }
    acc = simd_sum(acc);
    if (lane == 0u) sm[sg] = acc;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (tid == 0u) {
        float tot = 0.0f;
        for (uint i = 0u; i < 8u; ++i) tot += sm[i];
        logits[tgid.x] = tot * scale;
    }
}

kernel void dh_concat_qo_f32(
    device const float* q_h  [[buffer(0)]],
    device const float* o_h  [[buffer(1)]],
    device float*       out  [[buffer(2)]],
    constant uint&      H    [[buffer(3)]],
    uint3 tgid [[threadgroup_position_in_grid]],
    uint  tid  [[thread_index_in_threadgroup]])
{
    uint k = tgid.x;
    uint dst = k * (2u * H);
    uint src = k * H;
    for (uint d = tid; d < H; d += 256u) {
        out[dst + d]     = q_h[d];
        out[dst + H + d] = o_h[src + d];
    }
}

kernel void dh_scale_logits_f32(
    device float*   logits [[buffer(0)]],
    constant uint&  K      [[buffer(1)]],
    constant float& inv_t  [[buffer(2)]],
    uint tid [[thread_index_in_threadgroup]])
{
    if (tid < K) logits[tid] *= inv_t;
}
")

(def AppleMetalDecisionHeadBackendProfile.
  (derive-decision-head-backend-profile
    DecisionHeadBackendProfileBase.
    (.o profile-id: 'decision-head-backend-apple-metal
        backend: 'apple-metal
        shader-language: 'msl
        zero-copy-resident?: #t
        kernel-source: +dh-msl-kernel-source+)))

(def CudaDecisionHeadBackendProfile.
  (derive-decision-head-backend-profile
    DecisionHeadBackendProfileBase.
    (.o profile-id: 'decision-head-backend-cuda
        backend: 'cuda
        shader-language: 'cuda-ptx
        zero-copy-resident?: #t
        kernel-source: "")))

(def (%default-host-backend-symbol)
  (if (eq? (host-os-port-kind) 'macos)
    'apple-metal
    'portable-cpu))

(def (%backend-sym->profile (sym : :symbol))
  (case sym
    ((apple-metal)  AppleMetalDecisionHeadBackendProfile.)
    ((cuda)         CudaDecisionHeadBackendProfile.)
    ((portable-cpu) PortableCpuDecisionHeadBackendProfile.)
    (else           PortableCpuDecisionHeadBackendProfile.)))

;; Resolve a sealed `DecisionHeadBackendProfile.` from:
;;   - an existing `DecisionHeadBackendProfileContract` object (returned directly),
;;   - a `Profiles.platforms` hardware record / host profile (e.g. `AppleSiliconProProfile.`
;;     or `(.@ AppleSiliconProProfile. hardware)` or `CudaAdaProfile.`),
;;   - a backend symbol (`'apple-metal`, `'cuda`, `'portable-cpu`), or
;;   - `#f` (auto-detects active host backend).
(def (resolve-decision-head-backend-profile (spec #f))
  (cond
    ((not spec)
     (%backend-sym->profile (%default-host-backend-symbol)))
    ((element? DecisionHeadBackendProfileContract spec)
     spec)
    ((symbol? spec)
     (%backend-sym->profile spec))
    ((and (object? spec) (.has? spec backend))
     (%backend-sym->profile (.@ spec backend)))
    ((and (object? spec) (.has? spec hardware)
          (object? (.@ spec hardware)) (.has? (.@ spec hardware) backend))
     (%backend-sym->profile (.@ (.@ spec hardware) backend)))
    (else
     (error "resolve-decision-head-backend-profile: unsupported backend/profile spec" spec))))
