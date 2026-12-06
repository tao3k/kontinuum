/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Plane-3 Platform-Neutral Speculative / Multi-Agent Affinity Wave Packer
 * Contract (`csrc/include/kont_emmu_wave_packer.h`, `REQ-EMMU-43`).
 *
 * Strict Hexagonal Plane Separation:
 *   - Pure C11 starvation-free affinity-packing admission & greedy batch
 *     coalescer (zero Scheme/Gambit symbols, zero env-var reads, zero
 *     model-family names, zero vendor-specific assumptions).
 *   - Groups pending speculative-tree / concurrent-agent requests sharing
 *     64-bit hot-expert affinity sketches into low-entropy waves (`<= max_batch`,
 *     union popcount `<= max_union_bits`), while guaranteeing bounded latency
 *     fairness (`wait_epochs >= max_defer_epochs` MUST force-admit!).
 */

#ifndef KONT_EMMU_WAVE_PACKER_H
#define KONT_EMMU_WAVE_PACKER_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_WAVE_PACKER_MAX_PENDING   256u
#define KONT_WAVE_PACKER_MAX_BATCH     64u

typedef struct kont_wave_packer_req {
    uint32_t req_id;
    uint32_t token_count;         /* Tokens contributed by this branch/request (>= 1). */
    uint32_t wait_epochs;         /* Scheduling epochs already waited (fairness counter). */
    uint64_t expert_sketch_mask;  /* 64-bucket folded hot-expert affinity bitmask. */
} kont_wave_packer_req_t;

typedef struct kont_wave_packer_policy {
    uint32_t max_batch_tokens;    /* Hard wave token ceiling (1..64). */
    uint32_t max_union_bits;      /* Max 64-bit sketch union popcount for cohesive packing (1..64). */
    uint32_t max_defer_epochs;    /* Starvation ceiling: wait >= max_defer MUST force-admit! */
} kont_wave_packer_policy_t;

typedef struct kont_wave_packer_plan {
    uint32_t selected_count;      /* Number of requests packed into this wave. */
    uint32_t total_tokens;        /* Sum of token_count across selected requests. */
    uint64_t union_sketch_mask;   /* Bitwise OR of selected expert_sketch_mask. */
    uint32_t union_bits;          /* Popcount of union_sketch_mask (cohesion witness). */
    uint32_t forced_fair_count;   /* Requests admitted via starvation-free override. */
} kont_wave_packer_plan_t;

static inline uint32_t kont_wave_popcount64(uint64_t x) {
    /* O(1) branchless SWAR 64-bit popcount (zero loops, exact for all u64). */
    x = x - ((x >> 1u) & 0x5555555555555555ULL);
    x = (x & 0x3333333333333333ULL) + ((x >> 2u) & 0x3333333333333333ULL);
    x = (x + (x >> 4u)) & 0x0F0F0F0F0F0F0F0FULL;
    x = x + (x >> 8u);
    x = x + (x >> 16u);
    x = x + (x >> 32u);
    return (uint32_t)(x & 0x7Fu);
}

static inline int kont_wave_packer_policy_ok(const kont_wave_packer_policy_t *p) {
    if (!p) return 0;
    if (p->max_batch_tokens == 0u || p->max_batch_tokens > KONT_WAVE_PACKER_MAX_BATCH) return 0;
    if (p->max_union_bits == 0u || p->max_union_bits > 64u) return 0;
    if (p->max_defer_epochs == 0u) return 0;
    return 1;
}

/* Fail-closed admission predicate for adding `req` to an in-progress wave:
 *   - Rejects if `cur_tokens + req.token_count > max_batch_tokens`.
 *   - Starvation-free override: if `req.wait_epochs >= max_defer_epochs`, ADMIT
 *     unconditionally (as long as token capacity permits)!
 *   - Otherwise admits iff `popcount(cur_mask | req.mask) <= max_union_bits`
 *     (or wave is currently empty so progress is always guaranteed!). */
static inline int kont_wave_packer_can_admit(const kont_wave_packer_policy_t *p,
                                             uint32_t cur_tokens,
                                             uint64_t cur_mask,
                                             const kont_wave_packer_req_t *req,
                                             int *out_forced_fair) {
    if (out_forced_fair) *out_forced_fair = 0;
    if (!kont_wave_packer_policy_ok(p) || !req || req->token_count == 0u) return 0;
    if (cur_tokens > p->max_batch_tokens) return 0;
    if (req->token_count > p->max_batch_tokens - cur_tokens) return 0;

    if (req->wait_epochs >= p->max_defer_epochs) {
        if (out_forced_fair) *out_forced_fair = 1;
        return 1;
    }
    if (cur_tokens == 0u) return 1; /* Always admit anchor request for forward progress */

    uint32_t ubits = kont_wave_popcount64(cur_mask | req->expert_sketch_mask);
    return (ubits <= p->max_union_bits) ? 1 : 0;
}

/* Deterministic starvation-free greedy affinity wave packer:
 *   Pass 1: Admit all starving requests (`wait_epochs >= max_defer_epochs`) first.
 *   Pass 2: Seed with the oldest remaining request if wave is empty.
 *   Pass 3: Greedily pack remaining requests maximizing sketch overlap
 *           `popcount(union_mask & req.mask)` while staying within `max_union_bits`. */
static inline int kont_wave_packer_build_plan(const kont_wave_packer_policy_t *p,
                                              const kont_wave_packer_req_t *reqs,
                                              uint32_t n_reqs,
                                              uint32_t *out_selected_indices,
                                              uint32_t cap_indices,
                                              kont_wave_packer_plan_t *out_plan) {
    if (!kont_wave_packer_policy_ok(p) || !reqs || !out_selected_indices || !out_plan) return -1;
    if (n_reqs == 0u || n_reqs > KONT_WAVE_PACKER_MAX_PENDING || cap_indices < n_reqs) return -1;

    uint8_t picked[KONT_WAVE_PACKER_MAX_PENDING];
    for (uint32_t i = 0u; i < n_reqs; ++i) picked[i] = 0u;

    uint32_t sel_cnt = 0u, tot_tok = 0u, forced = 0u;
    uint64_t umask = 0ULL;

    /* Pass 1: Starvation-free priority admission */
    for (uint32_t i = 0u; i < n_reqs; ++i) {
        if (reqs[i].wait_epochs >= p->max_defer_epochs) {
            int ff = 0;
            if (kont_wave_packer_can_admit(p, tot_tok, umask, &reqs[i], &ff)) {
                picked[i] = 1u;
                out_selected_indices[sel_cnt++] = i;
                tot_tok += reqs[i].token_count;
                umask |= reqs[i].expert_sketch_mask;
                if (ff) forced += 1u;
            }
        }
    }

    /* Pass 2: Greedy maximum-overlap affinity packing */
    for (uint32_t step = 0u; step < n_reqs; ++step) {
        uint32_t best_idx = n_reqs;
        uint32_t best_ovl = 0u;
        int found = 0;
        for (uint32_t i = 0u; i < n_reqs; ++i) {
            if (picked[i]) continue;
            int ff = 0;
            if (!kont_wave_packer_can_admit(p, tot_tok, umask, &reqs[i], &ff)) continue;
            uint32_t ovl = (tot_tok == 0u) ? reqs[i].wait_epochs
                                           : kont_wave_popcount64(umask & reqs[i].expert_sketch_mask);
            if (!found || ovl > best_ovl) {
                found = 1;
                best_ovl = ovl;
                best_idx = i;
            }
        }
        if (!found) break;
        picked[best_idx] = 1u;
        out_selected_indices[sel_cnt++] = best_idx;
        tot_tok += reqs[best_idx].token_count;
        umask |= reqs[best_idx].expert_sketch_mask;
    }

    out_plan->selected_count = sel_cnt;
    out_plan->total_tokens = tot_tok;
    out_plan->union_sketch_mask = umask;
    out_plan->union_bits = kont_wave_popcount64(umask);
    out_plan->forced_fair_count = forced;
    return 0;
}

#ifdef __cplusplus
}
#endif

#endif /* KONT_EMMU_WAVE_PACKER_H */
