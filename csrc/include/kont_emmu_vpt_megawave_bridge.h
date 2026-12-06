/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors */
/* SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later */
/*
 * Pure-C11 Single-Source Formal Contract & Merkle-Epistemic Mega-Wave Header
 * (`csrc/include/kont_emmu_vpt_megawave_bridge.h`, `ADR-0110`, `policy_bits == 0`):
 *
 * Bridges Gerbil-Scheme `Runtime.emmu +vpt-megawave-live` directly to Apple
 * Silicon Metal 3 VPT Mega-Wave (`REQ-EMMU-62..67`):
 *   1. Extended Exact 0-ULP Radix Merkle Compaction (`B_logical <= 4,096 -> B_unique`,
 *      zero heap, fail-closed tenant + 64-bit policy-seal + exact token prefix).
 *   2. Formally Proven Compositional Monotone Spine-Join & Conservative
 *      Max-Surprisal Aggregation:
 *        - `unique_spine[u]     = OR_{i -> u} logical_spine[i]` (0 spine drops!)
 *        - `unique_surprisal[u] = MAX_{i -> u} logical_surprisal[i]`
 *   3. Linear 2-Bank Async Metal 3 VPT Bridge FSM (`IDLE -> INFLIGHT -> IDLE`)
 *      with strict non-zero tenant binding and SLC headroom validation.
 */
#ifndef KONT_EMMU_VPT_MEGAWAVE_BRIDGE_H
#define KONT_EMMU_VPT_MEGAWAVE_BRIDGE_H

#include <stdint.h>
#include <stddef.h>
#include <string.h>
#include <math.h>

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_VPT_MEGA_CAP_MERKLE_4096      (1u << 0)
#define KONT_VPT_MEGA_CAP_SPINE_JOIN       (1u << 1)
#define KONT_VPT_MEGA_CAP_METAL3_LIVE      (1u << 2)
#define KONT_VPT_MEGA_CAP_ONLINE_EXFOLD    (1u << 3)

#define KONT_VPT_MEGA_SLOTS                2u
#define KONT_VPT_MEGA_STATE_IDLE           0u
#define KONT_VPT_MEGA_STATE_INFLIGHT       1u
#define KONT_VPT_MEGA_MAX_EXPERTS          512u
#define KONT_VPT_MEGA_MAX_LAYERS           64u
#define KONT_VPT_MEGA_MAX_TOPK             16u

#ifdef __CPROVER__
#define KONT_VPT_MEGA_MAX_LOGICAL          4u
#define KONT_VPT_MEGA_HT_SIZE              8u
#define KONT_VPT_MEGA_SPINE_WORDS          1u
#else
#define KONT_VPT_MEGA_MAX_LOGICAL          4096u
#define KONT_VPT_MEGA_HT_SIZE              8192u
#define KONT_VPT_MEGA_SPINE_WORDS          128u
#endif
#define KONT_VPT_MEGA_HT_MASK              (KONT_VPT_MEGA_HT_SIZE - 1u)

static inline uint64_t kont_vpt_mega_hash_step(uint64_t h, uint64_t v) {
#ifdef __CPROVER__
    return (h ^ v) + 0x9e3779b97f4a7c15ULL;
#else
    return (h ^ v) * 1099511628211ULL;
#endif
}

/* 1. Extended Exact 0-ULP Mega-Wave Radix Merkle Compaction (`B_logical <= 4,096`):
 *    Stack-only open-addressing hash table (zero heap), fail-closed non-zero
 *    tenant isolation + 64-bit policy-seal + exact token-prefix verification. */
static inline int32_t kont_vpt_megawave_merkle_compact(
    const uint32_t *tokens,
    const uint32_t *req_domains,
    const uint64_t *req_policy_seals,
    uint32_t n_reqs,
    uint32_t seq_len,
    uint32_t *out_gather_idx,
    uint32_t *out_scatter_map,
    uint64_t *out_unique_hashes,
    uint32_t *out_unique_count,
    uint32_t *out_saved_tokens)
{
    if (!tokens || !req_domains || !req_policy_seals ||
        !out_gather_idx || !out_scatter_map || !out_unique_hashes ||
        !out_unique_count || !out_saved_tokens) {
        return 0;
    }
    if (n_reqs == 0u || seq_len == 0u) return 0;
    if ((uint64_t)n_reqs * (uint64_t)seq_len > (uint64_t)KONT_VPT_MEGA_MAX_LOGICAL) {
        return 0;
    }
    for (uint32_t r = 0u; r < n_reqs; ++r) {
        if (req_domains[r] == 0u) return 0;
    }

    const uint32_t b_logical = n_reqs * seq_len;
    uint32_t ht_uid[KONT_VPT_MEGA_HT_SIZE];
    uint64_t ht_hash[KONT_VPT_MEGA_HT_SIZE];
    uint32_t rep_req[KONT_VPT_MEGA_MAX_LOGICAL];
    uint32_t rep_pos[KONT_VPT_MEGA_MAX_LOGICAL];

    for (uint32_t i = 0u; i < KONT_VPT_MEGA_HT_SIZE; ++i) {
        ht_uid[i] = 0xFFFFFFFFu;
        ht_hash[i] = 0ULL;
    }

    uint32_t unique_count = 0u;
    for (uint32_t r = 0u; r < n_reqs; ++r) {
        const uint32_t dom = req_domains[r];
        const uint64_t pol = req_policy_seals[r];
        uint64_t h = 14695981039346656037ULL;
        h = kont_vpt_mega_hash_step(h, (uint64_t)dom);
        h = kont_vpt_mega_hash_step(h, pol);

        for (uint32_t p = 0u; p < seq_len; ++p) {
            const uint32_t log_idx = r * seq_len + p;
            const uint32_t tok = tokens[log_idx];
            h = kont_vpt_mega_hash_step(h, ((uint64_t)p << 32) ^ (uint64_t)tok);

            uint32_t slot = (uint32_t)(h ^ (h >> 32)) & KONT_VPT_MEGA_HT_MASK;
            uint32_t found_u = 0xFFFFFFFFu;
            for (uint32_t probe = 0u; probe < KONT_VPT_MEGA_HT_SIZE; ++probe) {
                uint32_t uid = ht_uid[slot];
                if (uid == 0xFFFFFFFFu) {
                    break;
                }
                if (ht_hash[slot] == h) {
                    uint32_t rr = rep_req[uid];
                    uint32_t rp = rep_pos[uid];
                    if (rp == p && req_domains[rr] == dom && req_policy_seals[rr] == pol) {
                        int exact = 1;
                        const uint32_t *ra = tokens + (size_t)rr * (size_t)seq_len;
                        const uint32_t *rb = tokens + (size_t)r * (size_t)seq_len;
                        for (uint32_t k = 0u; k <= p; ++k) {
                            if (ra[k] != rb[k]) { exact = 0; break; }
                        }
                        if (exact) {
                            found_u = uid;
                            break;
                        }
                    }
                }
                slot = (slot + 1u) & KONT_VPT_MEGA_HT_MASK;
            }

            if (found_u != 0xFFFFFFFFu) {
                out_scatter_map[log_idx] = found_u;
            } else {
                if (unique_count >= b_logical) return 0;
                uint32_t uid = unique_count++;
                ht_uid[slot] = uid;
                ht_hash[slot] = h;
                rep_req[uid] = r;
                rep_pos[uid] = p;
                out_gather_idx[uid] = log_idx;
                out_scatter_map[log_idx] = uid;
                out_unique_hashes[uid] = h;
            }
        }
    }

    *out_unique_count = unique_count;
    *out_saved_tokens = b_logical - unique_count;
    return 1;
}

/* 2. Formally Proven Compositional Monotone Spine-Join & Conservative
 *    Max-Surprisal Aggregation (`ADR-0110` × `REQ-EMMU-62..67`):
 *      - `unique_spine_bits[u] = OR_{i : scatter_map[i] == u} logical_spine_bits[i]`
 *      - `unique_surprisal[u]  = MAX_{i : scatter_map[i] == u} logical_surprisal[i]`
 *    Guarantees ZERO protected-spine bypasses and ZERO high-surprisal downgrades
 *    across Merkle-compacted super-waves/mega-waves! */
static inline int32_t kont_vpt_megawave_epistemic_join(
    const uint32_t *scatter_map,
    uint32_t b_logical,
    uint32_t b_unique,
    const uint32_t *logical_spine_bits,
    uint32_t logical_spine_words,
    const float *logical_surprisal,
    uint32_t *out_unique_spine_bits,
    uint32_t unique_spine_words,
    float *out_unique_surprisal,
    uint32_t *out_unique_prot_count)
{
    if (!scatter_map || !out_unique_spine_bits || !out_unique_surprisal) return 0;
    if (b_logical == 0u || b_unique == 0u || b_unique > b_logical) return 0;
    if (b_logical > KONT_VPT_MEGA_MAX_LOGICAL) return 0;
    uint32_t need_u_words = (b_unique + 31u) >> 5u;
    uint32_t need_l_words = (b_logical + 31u) >> 5u;
    if (unique_spine_words < need_u_words) return 0;
    if (logical_spine_bits && logical_spine_words < need_l_words) return 0;

    for (uint32_t w = 0u; w < need_u_words; ++w) out_unique_spine_bits[w] = 0u;
    for (uint32_t u = 0u; u < b_unique; ++u) out_unique_surprisal[u] = -1.0f;

    uint32_t prot_cnt = 0u;
    for (uint32_t i = 0u; i < b_logical; ++i) {
        uint32_t u = scatter_map[i];
        if (u >= b_unique) return 0;
        if (logical_spine_bits) {
            uint32_t bit = (logical_spine_bits[i >> 5u] >> (i & 31u)) & 1u;
            if (bit != 0u) {
                uint32_t prev = (out_unique_spine_bits[u >> 5u] >> (u & 31u)) & 1u;
                if (prev == 0u) {
                    out_unique_spine_bits[u >> 5u] |= (1u << (u & 31u));
                    prot_cnt++;
                }
            }
        }
        float sc = 1.0f;
        if (logical_surprisal) {
            sc = logical_surprisal[i];
            if (!(sc >= 0.0f && sc <= 1.0f)) return 0; /* fail-closed NaN / out-of-range */
        }
        if (out_unique_surprisal[u] < 0.0f || sc > out_unique_surprisal[u]) {
            out_unique_surprisal[u] = sc;
        }
    }
    for (uint32_t u = 0u; u < b_unique; ++u) {
        if (out_unique_surprisal[u] < 0.0f) return 0; /* unreferenced unique slot */
    }
    if (out_unique_prot_count) *out_unique_prot_count = prot_cnt;
    return 1;
}

/* 3. Linear 2-Bank Async Metal 3 VPT Mega-Wave Bridge FSM (`policy_bits == 0`): */
typedef struct {
    uint32_t state;
    uint32_t bound_domain;
    uint32_t b_logical;
    uint32_t b_unique;
    uint32_t layer_start;
    uint32_t layer_count;
    uint64_t epoch;
    uint64_t submits_total;
    uint64_t awaits_total;
} kont_vpt_mega_slot_fsm_t;

typedef struct {
    uint32_t initialized;
    uint32_t n_layers;
    uint32_t n_experts;
    uint32_t hidden_dim;
    uint32_t sparse_ffn_dim;
    uint32_t shared_ffn_dim;
    uint32_t max_batch;
    uint32_t top_k;
    kont_vpt_mega_slot_fsm_t slots[KONT_VPT_MEGA_SLOTS];
} kont_vpt_mega_ring_fsm_t;

static inline int32_t kont_vpt_mega_fsm_init(
    kont_vpt_mega_ring_fsm_t *fsm,
    uint32_t n_layers,
    uint32_t n_experts,
    uint32_t hidden_dim,
    uint32_t sparse_ffn_dim,
    uint32_t shared_ffn_dim,
    uint32_t max_batch,
    uint32_t top_k)
{
    if (!fsm) return 0;
    if (n_layers == 0u || n_layers > KONT_VPT_MEGA_MAX_LAYERS) return 0;
    if (n_experts == 0u || n_experts > KONT_VPT_MEGA_MAX_EXPERTS) return 0;
    if (hidden_dim < 256u || (hidden_dim & 63u) != 0u) return 0;
    if (sparse_ffn_dim < 256u || (sparse_ffn_dim & 63u) != 0u) return 0;
    if (shared_ffn_dim > 0u && (shared_ffn_dim & 31u) != 0u) return 0;
    if (max_batch == 0u || max_batch > KONT_VPT_MEGA_MAX_LOGICAL) return 0;
    if (top_k == 0u || top_k > KONT_VPT_MEGA_MAX_TOPK || top_k > n_experts) return 0;
    fsm->initialized = 1u;
    fsm->n_layers = n_layers;
    fsm->n_experts = n_experts;
    fsm->hidden_dim = hidden_dim;
    fsm->sparse_ffn_dim = sparse_ffn_dim;
    fsm->shared_ffn_dim = shared_ffn_dim;
    fsm->max_batch = max_batch;
    fsm->top_k = top_k;
    for (uint32_t s = 0u; s < KONT_VPT_MEGA_SLOTS; ++s) {
        fsm->slots[s].state = KONT_VPT_MEGA_STATE_IDLE;
        fsm->slots[s].bound_domain = 0u;
        fsm->slots[s].b_logical = 0u;
        fsm->slots[s].b_unique = 0u;
        fsm->slots[s].layer_start = 0u;
        fsm->slots[s].layer_count = 0u;
        fsm->slots[s].epoch = 0ULL;
        fsm->slots[s].submits_total = 0ULL;
        fsm->slots[s].awaits_total = 0ULL;
    }
    return 1;
}

static inline int32_t kont_vpt_mega_fsm_begin_submit(
    kont_vpt_mega_ring_fsm_t *fsm,
    uint32_t slot,
    uint32_t b_logical,
    uint32_t b_unique,
    uint32_t layer_start,
    uint32_t layer_count,
    uint32_t tenant_domain,
    uint64_t epoch)
{
    if (!fsm || fsm->initialized == 0u) return 0;
    if (slot >= KONT_VPT_MEGA_SLOTS) return 0;
    if (slot != (uint32_t)(epoch & 1ULL)) return 0;
    if (tenant_domain == 0u) return 0;
    if (b_logical == 0u || b_unique == 0u || b_unique > b_logical || b_logical > fsm->max_batch) {
        return 0;
    }
    if (layer_count == 0u || layer_start >= fsm->n_layers ||
        layer_count > (fsm->n_layers - layer_start)) {
        return 0;
    }
    kont_vpt_mega_slot_fsm_t *sf = &fsm->slots[slot];
    if (sf->state != KONT_VPT_MEGA_STATE_IDLE) return 0;
    sf->state = KONT_VPT_MEGA_STATE_INFLIGHT;
    sf->bound_domain = tenant_domain;
    sf->b_logical = b_logical;
    sf->b_unique = b_unique;
    sf->layer_start = layer_start;
    sf->layer_count = layer_count;
    sf->epoch = epoch;
    sf->submits_total++;
    return 1;
}

static inline int32_t kont_vpt_mega_fsm_end_await(
    kont_vpt_mega_ring_fsm_t *fsm,
    uint32_t slot,
    uint32_t expected_domain,
    uint32_t *out_b_logical,
    uint32_t *out_b_unique,
    uint32_t *out_layer_count)
{
    if (!fsm || fsm->initialized == 0u) return 0;
    if (slot >= KONT_VPT_MEGA_SLOTS) return 0;
    if (expected_domain == 0u) return 0;
    kont_vpt_mega_slot_fsm_t *sf = &fsm->slots[slot];
    if (sf->state != KONT_VPT_MEGA_STATE_INFLIGHT) return 0;
    if (sf->bound_domain != expected_domain) return 0;
    if (out_b_logical)   *out_b_logical   = sf->b_logical;
    if (out_b_unique)    *out_b_unique    = sf->b_unique;
    if (out_layer_count) *out_layer_count = sf->layer_count;
    sf->state = KONT_VPT_MEGA_STATE_IDLE;
    sf->bound_domain = 0u;
    sf->awaits_total++;
    return 1;
}

/* Exported C11 ABI (`csrc/core/substrate_vpt_megawave_bridge.c`) */
uint32_t kont_substrate_vpt_megawave_caps(void);

void *kont_substrate_vpt_megawave_open(uint32_t n_layers,
                                       uint32_t n_experts,
                                       uint32_t hidden_dim,
                                       uint32_t sparse_ffn_dim,
                                       uint32_t shared_ffn_dim,
                                       uint32_t max_batch,
                                       uint32_t top_k,
                                       uint32_t ram_budget_mib,
                                       uint32_t min_headroom_mib);

void kont_substrate_vpt_megawave_close(void *handle);

uint64_t kont_substrate_vpt_megawave_weight_bytes(void *handle);
uint32_t kont_substrate_vpt_megawave_hidden_dim(void *handle);
uint32_t kont_substrate_vpt_megawave_slot_b_logical(void *handle, uint32_t slot);

/* cfg_u32[13]:
 *   [0] slot, [1] n_reqs, [2] seq_len, [3] layer_start, [4] layer_count,
 *   [5] waves_fused, [6] group_cap, [7] bypass_tau_bps, [8] tau_fold_bps,
 *   [9] cold_tail_max, [10] min_hot_tokens, [11] flags (bit0=merkle, bit1=serpentine, bit2=ws_shuf),
 *   [12] tenant_domain
 * out_stats_u32[4]: [0]=b_logical, [1]=b_unique, [2]=saved_tokens, [3]=unique_prot_cnt */
int32_t kont_substrate_vpt_megawave_submit_async(void *handle,
                                                 const float *x_logical,
                                                 const uint32_t *tokens,
                                                 const uint32_t *req_domains,
                                                 const uint64_t *req_policy_seals,
                                                 const uint32_t *logical_spine_bits,
                                                 uint32_t logical_spine_words,
                                                 const float *logical_surprisal,
                                                 const uint32_t *cfg_u32_13,
                                                 uint64_t epoch,
                                                 uint32_t *out_stats_u32_4);

/* out_metrics_f64[2]: [0]=gpu_ms, [1]=eff_tok_per_sec
 * out_counts_u32[5]:  [0]=b_logical, [1]=b_unique, [2]=prot_bypasses, [3]=unprot_bypasses, [4]=nan_count */
int32_t kont_substrate_vpt_megawave_await(void *handle,
                                          uint32_t slot,
                                          uint32_t expected_domain,
                                          float *y_logical_out,
                                          double *out_metrics_f64_2,
                                          uint32_t *out_counts_u32_5);

int32_t kont_substrate_vpt_megawave_refresh_online_exfold(void *handle,
                                                          uint32_t slot,
                                                          uint32_t layer_start,
                                                          uint32_t layer_count,
                                                          uint32_t max_slc_pinned,
                                                          uint64_t expert_bytes,
                                                          uint64_t slc_budget_bytes,
                                                          uint64_t slc_total_bytes,
                                                          uint32_t min_cos_bps,
                                                          double *out_gpu_ms);

#ifdef __cplusplus
}
#endif

#endif /* KONT_EMMU_VPT_MEGAWAVE_BRIDGE_H */
