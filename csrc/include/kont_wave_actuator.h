/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Unified Backend-Agnostic Stateless C Wave Actuator Vtable (`ADR-0154`, `REQ-MPLAT-1`).
 *
 * Strictly zero control-plane policy (`policy_bits == 0`):
 *   - Scheme owns ALL batch loops, stratum slicing, async DMA fences, SRFI-226
 *     delimited-continuation capture/resume, EMMU-KV compaction planning, GDN
 *     Chunked-WY `commit=k` advancement, and PLAS-CJK speculative tree reshaping.
 *   - Every hardware backend (`cpu`, `metal`, `cuda`, `rocm`, `vulkan`, `ascend`)
 *     implements only these thin, stateless slice-submission primitives.
 *   - Every ticket carries `(backend_id, slot_id, wave_epoch)` so cross-backend
 *     ticket aliasing is impossible (`PlasCjkMultiPlatformSafety.lean` Thm 32,
 *     Quint `inv16_backendTicketIsolated`).
 */

#ifndef KONT_WAVE_ACTUATOR_H
#define KONT_WAVE_ACTUATOR_H

#include "kont_backend.h"

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Backend-isolated async execution/DMA ticket (`slot_id < 0` indicates failure). */
typedef struct kont_wave_ticket {
    kont_backend_id_t backend_id;
    int32_t           slot_id;
    uint64_t          wave_epoch;
} kont_wave_ticket_t;

/* Non-blocking ticket / DMA completion status codes. */
typedef enum {
    KONT_WAVE_TICKET_ERROR     = -1,
    KONT_WAVE_TICKET_WRONG_BE  = -2, /* Cross-backend ticket mismatch (fail-closed) */
    KONT_WAVE_TICKET_STALE_EP  = -3, /* Stale wave_epoch (fail-closed) */
    KONT_WAVE_TICKET_PENDING   =  0,
    KONT_WAVE_TICKET_COMPLETED =  1
} kont_wave_ticket_status_t;

/* Memory topology enum matching `AcceleratorProfileContract`. */
typedef enum {
    KONT_MEM_TOPO_UNIFIED  = 0, /* Shared host/device zero-copy UMA (e.g., Metal, CPU) */
    KONT_MEM_TOPO_DISCRETE = 1  /* Separate device HBM + host RAM with DMA (e.g., CUDA, Ascend, ROCm) */
} kont_mem_topology_t;

/* Static backend-neutral stateless wave actuator vtable (`policy_bits` MUST be 0). */
typedef struct kont_wave_actuator_ops {
    kont_backend_id_t   backend_id;
    const char         *name;
    kont_mem_topology_t memory_topology;
    uint32_t            policy_bits;          /* MUST be 0 (Scheme owns all policy) */
    uint8_t             zero_ulp_qualified;   /* 1 iff hardware 0-ULP qualification passed */
    uint8_t             _reserved[3];

    /* Read-only compiled graph & position inspection. */
    int32_t  (*op_count)(const void *ctx);
    int32_t  (*op_kind)(const void *ctx, int32_t op_idx);
    int32_t  (*pos)(const void *ctx);
    int32_t  (*set_pos)(void *ctx, int32_t new_pos);
    int32_t  (*max_seq)(const void *ctx);
    int32_t  (*has_recurrent)(const void *ctx);

    /* Async wave lifecycle (non-blocking; Scheme fibers yield on PENDING). */
    int32_t  (*begin_wave)(void *ctx, const int32_t *tokens, int32_t n_tokens,
                           int32_t save_rec_mode, const uint8_t *plan_bytes,
                           uint32_t plan_len, uint64_t wave_epoch);

    /* Optional async host-to-device DMA staging (may be NULL or immediate COMPLETED on UMA). */
    kont_wave_ticket_t (*stage_h2d)(void *ctx, const void *host_src, uint64_t n_bytes,
                                    uint64_t wave_epoch);
    int32_t            (*poll_dma)(void *ctx, kont_wave_ticket_t dma_ticket);
    int32_t            (*wait_dma)(void *ctx, kont_wave_ticket_t dma_ticket);

    /* Submit compiled op slice `[op_start, op_end)` on backend stream / command buffer. */
    kont_wave_ticket_t (*submit_op_range)(void *ctx, int32_t op_start, int32_t op_end,
                                          int32_t n_tokens, int32_t pos, int32_t run_lmhead,
                                          uint32_t active_topk_and_budget,
                                          uint64_t wave_epoch);
    int32_t  (*poll_ticket)(void *ctx, kont_wave_ticket_t ticket);
    int32_t  (*wait_ticket)(void *ctx, kont_wave_ticket_t ticket, uint32_t *out_nan_flag);
    void     (*release_tickets)(void *ctx);
    int32_t  (*end_wave)(void *ctx, int32_t n_tokens, int32_t run_lmhead,
                         int32_t advance_pos, int32_t *out_next_tokens,
                         uint32_t out_meta4[4]);

    /* State commitment & recurrent Chunked-WY `commit=k` hooks (`ADR-0094`). */
    int32_t  (*compact_kv_plan)(void *ctx, const uint8_t *plan_bytes, uint32_t plan_len);
    int32_t  (*recur_snapshot)(void *ctx);
    int32_t  (*recur_restore)(void *ctx);
    int32_t  (*recur_replay)(void *ctx, int32_t n_accepted);

    /* Single-token fallback / exact baseline step (`B = 1`). */
    int32_t  (*step)(void *ctx, int32_t token_id, float temperature,
                     uint64_t seed, uint32_t out_meta4[4]);
} kont_wave_actuator_ops_t;

static inline int32_t kont_wave_ticket_validate(const kont_wave_actuator_ops_t *ops,
                                                kont_wave_ticket_t ticket,
                                                uint64_t expected_epoch) {
    if (!ops || ticket.slot_id < 0) return KONT_WAVE_TICKET_ERROR;
    if (ticket.backend_id != ops->backend_id) return KONT_WAVE_TICKET_WRONG_BE;
    if (ticket.wave_epoch != expected_epoch) return KONT_WAVE_TICKET_STALE_EP;
    return KONT_WAVE_TICKET_COMPLETED;
}

#ifdef __cplusplus
}
#endif

#endif /* KONT_WAVE_ACTUATOR_H */
