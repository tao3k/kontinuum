/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Plane-3 Platform-Neutral Open N-Slot Async Ring Ticket Queue & Fused GPU
 * Router-TopK-Softmax Contract (`csrc/include/kont_emmu_async_ring.h`,
 * `REQ-EMMU-41`).
 *
 * Strict Hexagonal Plane Separation:
 *   - Pure C11 lock-free slot-indexing & QSBR epoch contracts (zero Scheme/Gambit
 *     symbols, zero env-var reads, zero model-family names, zero vendor-specific
 *     assumptions).
 *   - Open ring depth `N in [2..16]` (power-of-two, zero closed-cardinality locks).
 */

#ifndef KONT_EMMU_ASYNC_RING_H
#define KONT_EMMU_ASYNC_RING_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_ASYNC_RING_MIN_DEPTH      2u
#define KONT_ASYNC_RING_MAX_DEPTH      16u
#define KONT_ROUTER_MAX_EXPERTS        512u
#define KONT_ROUTER_MAX_TOP_K          16u

typedef struct kont_emmu_async_ring_state {
    uint32_t ring_depth;                              /* Power-of-two open depth in [2..16]. */
    uint64_t submit_seq;                              /* Monotonic submitted ticket count. */
    uint64_t complete_seq;                            /* Monotonic retired ticket count. */
    uint64_t slot_ticket[KONT_ASYNC_RING_MAX_DEPTH];  /* Active ticket seq occupying slot. */
    uint64_t slot_epoch[KONT_ASYNC_RING_MAX_DEPTH];   /* Pinned VPT bank epoch for QSBR safety. */
    uint8_t  slot_busy[KONT_ASYNC_RING_MAX_DEPTH];    /* 1 iff command buffer in-flight. */
} kont_emmu_async_ring_state_t;

/* Validate open power-of-two ring depth (`2, 4, 8, 16`). */
static inline int kont_emmu_async_ring_depth_ok(uint32_t ring_depth) {
    if (ring_depth < KONT_ASYNC_RING_MIN_DEPTH || ring_depth > KONT_ASYNC_RING_MAX_DEPTH) return 0;
    if ((ring_depth & (ring_depth - 1u)) != 0u) return 0;
    return 1;
}

/* Initialize ring state fail-closed. */
static inline int kont_emmu_async_ring_init(kont_emmu_async_ring_state_t *st, uint32_t ring_depth) {
    if (!st || !kont_emmu_async_ring_depth_ok(ring_depth)) return -1;
    st->ring_depth = ring_depth;
    st->submit_seq = 0ULL;
    st->complete_seq = 0ULL;
    for (uint32_t i = 0u; i < KONT_ASYNC_RING_MAX_DEPTH; ++i) {
        st->slot_ticket[i] = 0ULL;
        st->slot_epoch[i] = 0ULL;
        st->slot_busy[i] = 0u;
    }
    return 0;
}

/* Number of currently in-flight submissions (`<= ring_depth`). */
static inline uint64_t kont_emmu_async_ring_in_flight(const kont_emmu_async_ring_state_t *st) {
    if (!st || st->submit_seq < st->complete_seq) return (uint64_t)KONT_ASYNC_RING_MAX_DEPTH + 1ULL;
    return st->submit_seq - st->complete_seq;
}

/* Acquire the next free ring slot fail-closed without aliasing any busy slot. */
static inline int kont_emmu_async_ring_acquire(kont_emmu_async_ring_state_t *st,
                                               uint64_t vpt_dispatch_epoch,
                                               uint32_t *out_slot,
                                               uint64_t *out_ticket_seq) {
    if (!st || !out_slot || !out_ticket_seq) return -1;
    if (!kont_emmu_async_ring_depth_ok(st->ring_depth)) return -1;
    if (st->submit_seq < st->complete_seq) return -1;
    if (st->submit_seq == UINT64_MAX) return -1;
    if ((st->submit_seq - st->complete_seq) >= (uint64_t)st->ring_depth) return -2; /* Ring full */

    uint64_t next_ticket = st->submit_seq + 1ULL;
    uint32_t slot = (uint32_t)((next_ticket - 1ULL) & (uint64_t)(st->ring_depth - 1u));
    if (st->slot_busy[slot] != 0u) return -3; /* Anti-aliasing fail-closed guard */

    st->slot_busy[slot] = 1u;
    st->slot_ticket[slot] = next_ticket;
    st->slot_epoch[slot] = vpt_dispatch_epoch;
    st->submit_seq = next_ticket;
    *out_slot = slot;
    *out_ticket_seq = next_ticket;
    return 0;
}

/* Retire a completed ticket in FIFO order, releasing its slot & QSBR epoch pin. */
static inline int kont_emmu_async_ring_retire(kont_emmu_async_ring_state_t *st,
                                              uint64_t ticket_seq,
                                              uint32_t *out_slot) {
    if (!st || !kont_emmu_async_ring_depth_ok(st->ring_depth)) return -1;
    if (ticket_seq == 0ULL || ticket_seq > st->submit_seq) return -1;
    if (ticket_seq <= st->complete_seq) return -1; /* Already retired / duplicate wait */
    if (ticket_seq != st->complete_seq + 1ULL) return -2; /* Enforce strict FIFO retirement */

    uint32_t slot = (uint32_t)((ticket_seq - 1ULL) & (uint64_t)(st->ring_depth - 1u));
    if (st->slot_busy[slot] == 0u || st->slot_ticket[slot] != ticket_seq) return -3;

    st->slot_busy[slot] = 0u;
    st->slot_epoch[slot] = 0ULL;
    st->complete_seq = ticket_seq;
    if (out_slot) *out_slot = slot;
    return 0;
}

/* Minimum VPT epoch still pinned by any in-flight async command buffer (0 => idle). */
static inline uint64_t kont_emmu_async_ring_min_pinned_epoch(const kont_emmu_async_ring_state_t *st) {
    if (!st || !kont_emmu_async_ring_depth_ok(st->ring_depth)) return 0ULL;
    uint64_t min_ep = 0ULL;
    for (uint32_t i = 0u; i < st->ring_depth; ++i) {
        if (st->slot_busy[i] != 0u) {
            if (min_ep == 0ULL || st->slot_epoch[i] < min_ep) {
                min_ep = st->slot_epoch[i];
            }
        }
    }
    return min_ep;
}

/* Fused on-GPU Router-TopK-Softmax parameter admissibility contract (`REQ-EMMU-41`). */
static inline int kont_emmu_router_topk_plan_ok(uint32_t batch_tokens,
                                                uint32_t n_experts,
                                                uint32_t top_k,
                                                uint32_t hidden_dim) {
    if (batch_tokens == 0u || n_experts == 0u || top_k == 0u || hidden_dim == 0u) return 0;
    if (n_experts > KONT_ROUTER_MAX_EXPERTS) return 0;
    if (top_k > KONT_ROUTER_MAX_TOP_K || top_k > n_experts) return 0;
    if ((hidden_dim & 63u) != 0u) return 0;
    return 1;
}

#ifdef __cplusplus
}
#endif

#endif /* KONT_EMMU_ASYNC_RING_H */
