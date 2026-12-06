/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors */
/* SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later */
/*
 * Pure-C11 Formal State-Machine & Contract Header for ADR-0107:
 *   Zero-Copy UMA Async Metal GPU Fused GLU/FFN || CPU EMMU Ping-Pong Overlap
 *   (`Runtime.emmu +metal-async-ffn`, `policy_bits == 0`).
 *
 * Directly verified by CBMC 6.11.0 (`dev/proofs/cbmc/emmu-metal-async-ffn-c11/harness.c`)
 * and included by `csrc/backends/metal/metal_emmu_async_ffn.m` (Darwin Metal MPS)
 * and portable C11 fallback.
 *
 * Formal Invariants:
 *   - RT-1 Cross-Tenant Isolation: `weaver_domain > 0 && weaver_domain == expected_domain`
 *     on submit, AND `slot->bound_domain == expected_domain` on await.
 *   - RT-2 Linear Slot State Machine: `IDLE (0) --submit--> INFLIGHT (1) --await--> IDLE (0)`.
 *     Double-submit or premature-await fails closed (`return 0`).
 *   - RT-3 Disjoint Ping-Pong Slots: `slot_id in {0, 1}` (`MB0 -> 0`, `MB1 -> 1`).
 *   - RT-4 Strict UMA Capacity Bounds: `0 < B <= max_B`, `0 < M <= max_M`, `0 < K <= max_K`,
 *     `act_kind in {0 (SiLU), 1 (GeGLU)}`.
 */
#ifndef KONT_EMMU_METAL_ASYNC_FFN_H
#define KONT_EMMU_METAL_ASYNC_FFN_H

#include <stdint.h>
#include <stddef.h>
#include <math.h>

#define KONT_EMMU_MTL_SLOT_COUNT    2u
#define KONT_EMMU_MTL_STATE_IDLE    0u
#define KONT_EMMU_MTL_STATE_INFLIGHT 1u
#define KONT_EMMU_MTL_ACT_SILU      0u
#define KONT_EMMU_MTL_ACT_GEGLU     1u
#define KONT_EMMU_MTL_MAX_DIM       8192u
#define KONT_EMMU_MTL_MAX_BATCH     256u

typedef struct {
    uint32_t state;        /* KONT_EMMU_MTL_STATE_IDLE or INFLIGHT */
    uint32_t bound_domain; /* Tenant domain locked during INFLIGHT */
    uint32_t inflight_B;
    uint32_t inflight_M;
    uint32_t inflight_K;
    uint32_t inflight_act;
    uint64_t submits_total;
    uint64_t awaits_total;
} kont_emmu_mtl_slot_fsm_t;

typedef struct {
    uint32_t initialized;
    uint32_t max_B;
    uint32_t max_M;
    uint32_t max_K;
    kont_emmu_mtl_slot_fsm_t slots[KONT_EMMU_MTL_SLOT_COUNT];
} kont_emmu_mtl_ring_fsm_t;

static inline int32_t kont_emmu_mtl_fsm_init(
    kont_emmu_mtl_ring_fsm_t *fsm,
    uint32_t max_B,
    uint32_t max_M,
    uint32_t max_K)
{
    if (!fsm) return 0;
    if (max_B == 0u || max_B > KONT_EMMU_MTL_MAX_BATCH) return 0;
    if (max_M == 0u || max_M > KONT_EMMU_MTL_MAX_DIM)   return 0;
    if (max_K == 0u || max_K > KONT_EMMU_MTL_MAX_DIM)   return 0;
    fsm->initialized = 1u;
    fsm->max_B = max_B;
    fsm->max_M = max_M;
    fsm->max_K = max_K;
    for (uint32_t s = 0u; s < KONT_EMMU_MTL_SLOT_COUNT; ++s) {
        fsm->slots[s].state = KONT_EMMU_MTL_STATE_IDLE;
        fsm->slots[s].bound_domain = 0u;
        fsm->slots[s].inflight_B = 0u;
        fsm->slots[s].inflight_M = 0u;
        fsm->slots[s].inflight_K = 0u;
        fsm->slots[s].inflight_act = 0u;
        fsm->slots[s].submits_total = 0ULL;
        fsm->slots[s].awaits_total = 0ULL;
    }
    return 1;
}

static inline int32_t kont_emmu_mtl_fsm_begin_submit(
    kont_emmu_mtl_ring_fsm_t *fsm,
    uint32_t slot_id,
    uint32_t B,
    uint32_t M,
    uint32_t K,
    uint32_t act_kind,
    uint32_t weaver_domain,
    uint32_t expected_domain)
{
    if (!fsm || !fsm->initialized) return 0;
    /* RT-3: disjoint ping-pong slot index strictly in {0, 1} */
    if (slot_id >= KONT_EMMU_MTL_SLOT_COUNT) return 0;
    /* RT-1: zero or cross-tenant domain fails closed */
    if (weaver_domain == 0u || weaver_domain != expected_domain) return 0;
    /* RT-4: strict UMA capacity and activation kind bounds */
    if (B == 0u || B > fsm->max_B || M == 0u || M > fsm->max_M || K == 0u || K > fsm->max_K)
        return 0;
    if (act_kind > KONT_EMMU_MTL_ACT_GEGLU) return 0;
    /* RT-2: linear slot state machine forbids double-submit while INFLIGHT */
    kont_emmu_mtl_slot_fsm_t *sl = &fsm->slots[slot_id];
    if (sl->state != KONT_EMMU_MTL_STATE_IDLE) return 0;

    sl->state        = KONT_EMMU_MTL_STATE_INFLIGHT;
    sl->bound_domain = weaver_domain;
    sl->inflight_B   = B;
    sl->inflight_M   = M;
    sl->inflight_K   = K;
    sl->inflight_act = act_kind;
    sl->submits_total += 1ULL;
    return 1;
}

static inline int32_t kont_emmu_mtl_fsm_finish_await(
    kont_emmu_mtl_ring_fsm_t *fsm,
    uint32_t slot_id,
    uint32_t B,
    uint32_t M,
    uint32_t expected_domain)
{
    if (!fsm || !fsm->initialized) return 0;
    if (slot_id >= KONT_EMMU_MTL_SLOT_COUNT) return 0;
    if (expected_domain == 0u) return 0;
    kont_emmu_mtl_slot_fsm_t *sl = &fsm->slots[slot_id];
    /* RT-2: premature await on IDLE slot fails closed */
    if (sl->state != KONT_EMMU_MTL_STATE_INFLIGHT) return 0;
    /* RT-1: cross-tenant await theft fails closed */
    if (sl->bound_domain != expected_domain) return 0;
    /* RT-4: output shape must match the inflight GPU submission */
    if (sl->inflight_B != B || sl->inflight_M != M) return 0;

    sl->state        = KONT_EMMU_MTL_STATE_IDLE;
    sl->bound_domain = 0u;
    sl->inflight_B   = 0u;
    sl->inflight_M   = 0u;
    sl->inflight_K   = 0u;
    sl->inflight_act = 0u;
    sl->awaits_total += 1ULL;
    return 1;
}

/* Portable C11 activation helper: SiLU(g)*u (act==0) or GeGLU_tanh(g)*u (act==1) */
static inline float kont_emmu_mtl_apply_glu_act(float g, float u, uint32_t act_kind) {
    if (act_kind == KONT_EMMU_MTL_ACT_SILU) {
        float sig = 1.0f / (1.0f + expf(-g));
        return (g * sig) * u;
    } else {
        /* tanh GELU approximation */
        float c = 0.7978845608f * (g + 0.044715f * g * g * g);
        float gelu = 0.5f * g * (1.0f + tanhf(c));
        return gelu * u;
    }
}

#ifdef __cplusplus
extern "C" {
#endif

/* Exported C ABI implemented by csrc/backends/metal/metal_emmu_async_ffn.m (macOS)
 * or portable fallback in substrate_emmu_exec_ops.c (non-Darwin). */
int32_t kont_substrate_emmu_metal_ffn_is_available(void);
int32_t kont_substrate_emmu_metal_ffn_init_pool(
    uint32_t max_B, uint32_t max_M, uint32_t max_K,
    const float *w_gate_f32, const float *w_up_f32);
int32_t kont_substrate_emmu_metal_ffn_submit_async(
    uint32_t slot_id, const float *x_f32,
    uint32_t B, uint32_t M, uint32_t K, uint32_t act_kind,
    uint32_t weaver_domain, uint32_t expected_domain);
int32_t kont_substrate_emmu_metal_ffn_await(
    uint32_t slot_id, float *out_f32,
    uint32_t B, uint32_t M, uint32_t expected_domain);

#ifdef __cplusplus
}
#endif

#endif /* KONT_EMMU_METAL_ASYNC_FFN_H */
