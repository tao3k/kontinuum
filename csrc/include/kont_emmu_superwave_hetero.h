/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Plane-3 Platform-Neutral Parameterized Super-Wave OOPP, Weight-Stationary Router
 * & Heterogeneous CPU-P-Core + GPU-MoE Ping-Pong Async Engine Contract
 * (`REQ-EMMU-58..59`, `ADR-0097`, `ADR-0104`, `ADR-0106`,
 * `csrc/include/kont_emmu_superwave_hetero.h`).
 *
 * Strict Hexagonal & Parameterized Design:
 *   - Pure C11 contract predicates (zero Scheme/Gambit symbols, zero env-var
 *     reads, zero model-family names, zero vendor-specific assumptions).
 *   - Tile geometry (`tile_m`, `tile_k`, `group_cap`) and batch/slot ceilings
 *     are explicit runtime/profile parameters, NOT hardcoded into API names.
 */

#ifndef KONT_EMMU_SUPERWAVE_HETERO_H
#define KONT_EMMU_SUPERWAVE_HETERO_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_SUPERWAVE_MAX_BATCH         1024u
#define KONT_SUPERWAVE_MAX_PAIRS         8192u
#define KONT_SUPERWAVE_MAX_GROUPS        640u
#define KONT_SUPERWAVE_MAX_EXPERTS       512u
#define KONT_SUPERWAVE_MAX_TOPK          16u
#define KONT_SUPERWAVE_ROUTER_MIN_BATCH  65u
#define KONT_HETERO_MIN_SLOTS            2u
#define KONT_HETERO_MAX_SLOTS            8u

/* REQ-EMMU-58: Parameterized Super-Wave MoE Plan Contract:
 *   - Validates `(batch_tokens, n_experts, top_k, hidden_dim, ffn_dim, group_cap)`
 *     against bounded active pairs and wave groups for any power-of-two `group_cap`. */
static inline int kont_superwave_plan_ok(uint32_t batch_tokens,
                                         uint32_t n_experts,
                                         uint32_t top_k,
                                         uint32_t hidden_dim,
                                         uint32_t ffn_dim,
                                         uint32_t group_cap) {
    if (batch_tokens == 0u || batch_tokens > KONT_SUPERWAVE_MAX_BATCH) return 0;
    if (n_experts == 0u || n_experts > KONT_SUPERWAVE_MAX_EXPERTS) return 0;
    if (top_k == 0u || top_k > KONT_SUPERWAVE_MAX_TOPK) return 0;
    if (group_cap < 16u || group_cap > 256u || (group_cap & (group_cap - 1u)) != 0u) return 0;
    uint32_t pairs = batch_tokens * top_k;
    if (pairs > KONT_SUPERWAVE_MAX_PAIRS) return 0;
    uint32_t worst_groups = n_experts + (pairs / group_cap);
    if (worst_groups > KONT_SUPERWAVE_MAX_GROUPS) return 0;
    if (hidden_dim < 256u || (hidden_dim & 31u) != 0u) return 0;
    if (ffn_dim < 256u || (ffn_dim & 31u) != 0u) return 0;
    return 1;
}

/* REQ-EMMU-58: Parameterized Weight-Stationary Router Contract:
 *   - Validates router dimensions against profile-selected `(tile_m, tile_k)`. */
static inline int kont_superwave_router_ws_ok(uint32_t batch_tokens,
                                              uint32_t n_experts,
                                              uint32_t hidden_dim,
                                              uint32_t tile_m,
                                              uint32_t tile_k) {
    if (batch_tokens < KONT_SUPERWAVE_ROUTER_MIN_BATCH ||
        batch_tokens > KONT_SUPERWAVE_MAX_BATCH) return 0;
    if (n_experts == 0u || n_experts > KONT_SUPERWAVE_MAX_EXPERTS) return 0;
    if (tile_m < 32u || tile_m > 256u || (tile_m & (tile_m - 1u)) != 0u) return 0;
    if (tile_k < 32u || tile_k > 128u || (tile_k & (tile_k - 1u)) != 0u) return 0;
    if (hidden_dim < tile_k || (hidden_dim & (tile_k - 1u)) != 0u) return 0;
    return 1;
}

/* REQ-EMMU-58: Parameterized Super-Wave OOPP-1 AST-Protected Pyramidal Compaction Contract:
 *   - Strictly preserves Sink + Local-Tail + Spine-Pinned structural tokens up to `max_batch`. */
static inline int kont_superwave_oopp_compact_ok(uint32_t prev_tokens,
                                                 uint32_t next_tokens,
                                                 uint32_t max_batch,
                                                 uint32_t sink_tokens,
                                                 uint32_t tail_tokens,
                                                 uint32_t spine_pinned) {
    if (max_batch == 0u || max_batch > KONT_SUPERWAVE_MAX_BATCH) return 0;
    if (prev_tokens == 0u || prev_tokens > max_batch) return 0;
    if (next_tokens == 0u || next_tokens > prev_tokens) return 0;
    uint64_t pinned = (uint64_t)sink_tokens + (uint64_t)tail_tokens + (uint64_t)spine_pinned;
    if (pinned > (uint64_t)next_tokens) return 0;
    return 1;
}

/* REQ-EMMU-59: Heterogeneous CPU-Stage0 (I8MM Q8_0 GDN + Super32 + Spec-Tree) ||
 * GPU-FFN Ping-Pong Engine Disjoint Slot Contract (`ADR-0104`, `ADR-0106`):
 *   - Enforces open N-slot ring (`2 <= n_slots <= 8`) with strictly disjoint
 *     active slots (`cpu_slot != gpu_slot`) -> zero write-write or read-write races! */
static inline int kont_hetero_pingpong_slot_disjoint(uint32_t cpu_slot,
                                                     uint32_t gpu_slot,
                                                     uint32_t n_slots) {
    if (n_slots < KONT_HETERO_MIN_SLOTS || n_slots > KONT_HETERO_MAX_SLOTS) return 0;
    if (cpu_slot >= n_slots || gpu_slot >= n_slots) return 0;
    return (cpu_slot != gpu_slot) ? 1 : 0;
}

/* REQ-EMMU-59: Bounded Async In-Flight Wave Window Contract. */
static inline int kont_hetero_pingpong_epoch_safe(uint64_t wave_epoch,
                                                  uint64_t committed_epoch,
                                                  uint32_t n_slots) {
    if (n_slots < KONT_HETERO_MIN_SLOTS || n_slots > KONT_HETERO_MAX_SLOTS) return 0;
    if (wave_epoch < committed_epoch) return 0;
    return ((wave_epoch - committed_epoch) < (uint64_t)n_slots) ? 1 : 0;
}

/* REQ-EMMU-59: Exact Ping-Pong Overlap Envelope (`max(T_cpu, T_gpu) <= T_cpu + T_gpu`). */
static inline uint64_t kont_hetero_wall_ms_envelope(uint64_t cpu_stage0_us,
                                                    uint64_t gpu_ffn_us) {
    return (cpu_stage0_us >= gpu_ffn_us) ? cpu_stage0_us : gpu_ffn_us;
}

/* REQ-EMMU-59: Single-Primary Smooth-OS Admission Gate for Heterogeneous Scratch. */
static inline int kont_hetero_admit_scratch_ok(uint32_t active_primaries,
                                               uint32_t os_pressure_level,
                                               uint64_t cpu_scratch_bytes,
                                               uint64_t gpu_scratch_bytes,
                                               uint64_t avail_budget_bytes) {
    if (active_primaries != 1u) return 0;
    if (os_pressure_level >= 2u) return 0;
    if (cpu_scratch_bytes > avail_budget_bytes) return 0;
    if (gpu_scratch_bytes > (avail_budget_bytes - cpu_scratch_bytes)) return 0;
    return 1;
}

#ifdef __cplusplus
}
#endif

#endif /* KONT_EMMU_SUPERWAVE_HETERO_H */
