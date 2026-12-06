/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Production C11 Single-Source-of-Truth ABI & Contract Header for
 * EMMU (Epistemic MMU) v1 + Anti-Trap Defense Layer (`REQ-EMMU-1..5`, `REQ-TRAP-1..5`).
 *
 * Verified directly (zero shadow copies per REQ-TRAP-2) by:
 *   - `dev/proofs/cbmc/epistemic-mmu-c11/harness.c` (12/12 mutants killed)
 *   - `dev/proofs/cbmc/epistemic-mmu-anti-trap-c11/harness.c` (10/10 mutants killed)
 *   - `dev/proofs/lean/EmmuTheory.lean` & `EmmuConcurrentInductiveSafety.lean`
 *   - `dev/proofs/lean/EmmuAntiTrapFirewalls.lean`
 */

#ifndef KONTINUUM_EMMU_H
#define KONTINUUM_EMMU_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

enum {
    KONT_EMMU_MAX_OP_BYTES         = 8192u,
    KONT_EMMU_MAX_FAST_RHO_Q16     = 3277u, /* ~0.05 in UQ0.16 (0.05 * 65535) */
    KONT_EMMU_MAX_KL_MILLI         = 15u,
    KONT_EMMU_MAX_BRANCHES         = 20u,
    KONT_EMMU_PHASE_FREE           = 0u,
    KONT_EMMU_PHASE_PLASMA         = 1u,
    KONT_EMMU_PHASE_LIQUID         = 2u,
    KONT_EMMU_PHASE_CRYSTALLINE    = 3u,
    KONT_EMMU_PHASE_SYMBOLIC       = 4u,

    KONT_EMMU_ROLE_SPINE           = 0u,
    KONT_EMMU_ROLE_SCOPE_HDR       = 1u,
    KONT_EMMU_ROLE_SIBLING_BODY    = 2u,
    KONT_EMMU_ROLE_DEF_USE_BRIDGE  = 3u,
    KONT_EMMU_ROLE_TAIL            = 4u,

    KONT_EMMU_FLAG_PHYS_PINNED     = 1u << 0,
    KONT_EMMU_FLAG_DRED_ALIVE      = 1u << 1,
    KONT_EMMU_FLAG_VERIFIED        = 1u << 2,
    KONT_EMMU_FLAG_CONV1D_DIRTY    = 1u << 3,
    KONT_EMMU_FLAG_NONEOF_DEAD     = 1u << 4,

    KONT_TRAP_LEVER_IDWR           = 1u << 0,
    KONT_TRAP_LEVER_GDN_APPROX     = 1u << 1,
    KONT_TRAP_LEVER_SYM_ESCAPE     = 1u << 2,
    KONT_TRAP_MAX_ROLLBACKS        = 2u,
    KONT_TRAP_MAX_KL_MILLI         = 15u,
    KONT_TRAP_MAX_TOP1_DROP        = 15u,
    KONT_TRAP_MIN_E2E_GAIN_PCT     = 10u,
    KONT_TRAP_MAX_ACC_DROP         = 5u,
    KONT_TRAP_MAX_PT_OVERHEAD      = 2u,
    KONT_TRAP_MAX_SEAM_FIELDS      = 6u,
    KONT_TRAP_MAX_MODULE_LINES     = 799u,
    KONT_TRAP_MIN_HOTSPOT_PM       = 150u /* 15.0% in permille */
};

/* Plane A: P-Core Read-Only Hot Index Slot (64B exact; 2 slots per 128B M2 L2 line).
 * Published under even/odd `seq_ver`; NEVER touched by E-core pricing/drift sweeps. */
typedef struct __attribute__((aligned(64))) {
    uint8_t  h_spine[32];         /* [0..31]  KDF-salted spine contract digest */
    uint8_t  ghost_sig[16];       /* [32..47] 128-bit LSH/SimHash ghost resonance trigger */
    uint32_t seq_ver;             /* [48..51] M12 Seqlock even=quiescent, odd=E-core publish/DRed */
    uint32_t epoch_gen;           /* [52..55] Monotonic ABA-free generation counter */
    uint32_t weaver_domain_tag;   /* [56..59] Weaver KDF tenant custody isolation digest */
    uint16_t token_len_aligned;   /* [60..61] 64-token Wave Tile aligned length */
    uint16_t gdn_max_rho_q16;     /* [62..63] max_h(rho_{C,h}) in UQ0.16 spectral gate */
} kont_emmu_read_slot_t;

/* Plane B: E-Core Mutable Control, Pricing & Thermodynamic Plane (64B exact).
 * Resides in a separate 128B-aligned arena disjoint from Plane A (zero false sharing). */
typedef struct __attribute__((aligned(64))) {
    uint64_t dusa_active_mask;     /* [0..7]   Epoch-compacted active choice mask */
    uint64_t dred_inval_digest;    /* [8..15]  Sound one-sided filter (0 => certified alive) */
    uint64_t moe_routing_sketch;   /* [16..23] Deep MoE expert prefetch bitmask */
    float    shadow_price;         /* [24..27] Verified-work * graph-decay dynamic price */
    float    eps_drift_acc;        /* [28..31] Bounded layer-wise drift ledger */
    uint32_t verified_work_us;     /* [32..35] Eliminated branches + tool verification work */
    uint32_t super32_slab_idx;     /* [36..39] Index into exact columnar Super32 slab */
    uint32_t phys_slab_or_nvme_id; /* [40..43] Tier-1/2 physical slab or Tier-3 NVMe block */
    uint32_t scope_gdn_ckpt_id;    /* [44..47] Scope-Header exact GDN snapshot ID */
    uint32_t dred_epoch;           /* [48..51] Last E-core DRed fixpoint epoch */
    uint32_t resource_epoch;       /* [52..55] External mutable source epoch */
    uint16_t slow_head_mask_idx;   /* [56..57] Sparse slow-head descriptor index */
    uint8_t  thermo_phase;         /* [58]     KONT_EMMU_PHASE_* */
    uint8_t  segment_role;         /* [59]     KONT_EMMU_ROLE_* */
    uint32_t flags;                /* [60..63] KONT_EMMU_FLAG_* */
} kont_emmu_ctrl_slot_t;

/* Runtime Anti-Trap Firewall State (32B aligned, zero heap alloc). */
typedef struct __attribute__((aligned(32))) {
    uint32_t enabled_mask;
    uint32_t consecutive_rollbacks;
    uint32_t quarantined;
    uint32_t breaker_trips;
    uint32_t prod_header_verified;
    uint32_t real_weight_calibrated;
    uint32_t empirical_kl_milli;
    uint32_t top1_drop_milli;
} kont_emmu_firewall_state_t;

/* SRFI-226 Virtual Capability Handle (16B value; holds ZERO raw GPU pointers). */
typedef struct {
    uint32_t slot_idx;
    uint32_t epoch_gen;
    uint32_t weaver_domain_tag;
    uint32_t reserved;
} kont_emmu_virt_cap_t;

/* Wait-free P-core Seqlock read snapshot. */
typedef struct {
    kont_emmu_read_slot_t read_slot;
    uint32_t                 slot_idx;
    uint32_t                 retries;
} kont_emmu_read_snap_t;

/* Dual-Plane 128B-disjoint EMMU (Epistemic MMU) Arena handle. */
typedef struct {
    kont_emmu_read_slot_t  *plane_a;
    kont_emmu_ctrl_slot_t  *plane_b;
    uint32_t                   capacity;
    uint32_t                   next_gen;
    kont_emmu_firewall_state_t firewall;
} kont_emmu_arena_t;

#ifndef __cplusplus
_Static_assert(sizeof(kont_emmu_read_slot_t) == 64u, "Plane A must be exactly 64B");
_Static_assert(sizeof(kont_emmu_ctrl_slot_t) == 64u, "Plane B must be exactly 64B");
_Static_assert(offsetof(kont_emmu_read_slot_t, gdn_max_rho_q16) == 62u, "Plane A tight packing");
_Static_assert(offsetof(kont_emmu_ctrl_slot_t, flags) == 60u, "Plane B tight packing");
_Static_assert(sizeof(kont_emmu_firewall_state_t) == 32u, "Firewall state must be 32B");
#endif

/* --- Pure C11 Contract Admission Predicates (Single Source for Runtime & CBMC) --- */

static inline int kont_emmu_split_merkle_admitted(uint32_t sep_hashes,
                                                  uint32_t ancestor_spine_hit,
                                                  uint32_t sibling_leak) {
#ifdef MUTANT_EMMU_UNIFIED_HASH_CASCADE
    (void)sep_hashes; (void)ancestor_spine_hit;
    return (sibling_leak == 0u) ? 1 : 0;
#elif defined(MUTANT_EMMU_SIBLING_CROSS_ATTN_LEAK)
    (void)sibling_leak;
    return (sep_hashes != 0u && ancestor_spine_hit != 0u) ? 1 : 0;
#else
    return (sep_hashes != 0u && ancestor_spine_hit != 0u && sibling_leak == 0u) ? 1 : 0;
#endif
}

static inline int kont_emmu_dual_plane_admitted(uint32_t read_sz, uint32_t ctrl_sz,
                                                uint64_t base_a, uint64_t base_b, uint32_t n_slots,
                                                uint32_t raw_gpu_ptr, uint32_t aba_checked,
                                                uint32_t super32_slab) {
#ifdef MUTANT_EMMU_MIXED_128B_FALSE_SHARING
    (void)read_sz; (void)ctrl_sz; (void)base_a; (void)base_b; (void)n_slots;
    return (raw_gpu_ptr == 0u && aba_checked != 0u && super32_slab != 0u) ? 1 : 0;
#elif defined(MUTANT_EMMU_RAW_GPU_PTR_IN_CONT)
    (void)raw_gpu_ptr;
    if (read_sz != 64u || ctrl_sz != 64u || n_slots == 0u) return 0;
    if ((base_b & 127u) != 0u || base_a > base_b) return 0;
    if ((base_b - base_a) < (uint64_t)n_slots * 64u) return 0;
    return (aba_checked != 0u && super32_slab != 0u) ? 1 : 0;
#elif defined(MUTANT_EMMU_TRUNCATED_32B_SUPER32)
    (void)super32_slab;
    if (read_sz != 64u || ctrl_sz != 64u || n_slots == 0u) return 0;
    if ((base_b & 127u) != 0u || base_a > base_b) return 0;
    if ((base_b - base_a) < (uint64_t)n_slots * 64u) return 0;
    return (raw_gpu_ptr == 0u && aba_checked != 0u) ? 1 : 0;
#else
    if (read_sz != 64u || ctrl_sz != 64u || n_slots == 0u) return 0;
    if ((base_b & 127u) != 0u || base_a > base_b) return 0;
    if ((base_b - base_a) < (uint64_t)n_slots * 64u) return 0;
    return (raw_gpu_ptr == 0u && aba_checked != 0u && super32_slab != 0u) ? 1 : 0;
#endif
}

static inline int kont_emmu_gdn_reuse_admitted(uint32_t op_bytes, uint32_t scope_fork,
                                               uint32_t rho_q16, uint32_t conv1d_checked,
                                               uint32_t kl_milli) {
#ifdef MUTANT_EMMU_96MB_FULL_WY_MATRIX
    (void)op_bytes;
    if (conv1d_checked == 0u || kl_milli > KONT_EMMU_MAX_KL_MILLI) return 0;
    return (scope_fork != 0u || rho_q16 <= KONT_EMMU_MAX_FAST_RHO_Q16) ? 1 : 0;
#elif defined(MUTANT_EMMU_SKIP_CONV1D_SEAM)
    (void)conv1d_checked;
    if (op_bytes > KONT_EMMU_MAX_OP_BYTES || kl_milli > KONT_EMMU_MAX_KL_MILLI) return 0;
    return (scope_fork != 0u || rho_q16 <= KONT_EMMU_MAX_FAST_RHO_Q16) ? 1 : 0;
#elif defined(MUTANT_EMMU_UNBOUNDED_SLOW_HEAD_REUSE)
    (void)scope_fork; (void)rho_q16;
    return (op_bytes <= KONT_EMMU_MAX_OP_BYTES && conv1d_checked != 0u &&
            kl_milli <= KONT_EMMU_MAX_KL_MILLI) ? 1 : 0;
#else
    if (op_bytes > KONT_EMMU_MAX_OP_BYTES) return 0;
    if (conv1d_checked == 0u) return 0;
    if (kl_milli > KONT_EMMU_MAX_KL_MILLI) return 0;
    return (scope_fork != 0u || rho_q16 <= KONT_EMMU_MAX_FAST_RHO_Q16) ? 1 : 0;
#endif
}

static inline int kont_emmu_hybrid_coherence_admitted(uint32_t k_branches, uint32_t gdn_states,
                                                      uint32_t epoch_compact, uint32_t dred_auth,
                                                      uint64_t filter_digest, uint32_t dred_alive) {
#ifdef MUTANT_EMMU_EXPONENTIAL_GDN_FORK
    (void)gdn_states;
    if (k_branches == 0u || k_branches > KONT_EMMU_MAX_BRANCHES) return 0;
    if (epoch_compact == 0u || dred_auth == 0u) return 0;
    if (dred_alive == 0u && filter_digest == 0u) return 0;
    return 1;
#elif defined(MUTANT_EMMU_LOSSY_FILTER_FALSE_HIT)
    (void)filter_digest; (void)dred_alive;
    if (k_branches == 0u || k_branches > KONT_EMMU_MAX_BRANCHES) return 0;
    if (gdn_states == 0u || gdn_states > k_branches) return 0;
    return (epoch_compact != 0u && dred_auth != 0u) ? 1 : 0;
#else
    if (k_branches == 0u || k_branches > KONT_EMMU_MAX_BRANCHES) return 0;
    if (gdn_states == 0u || gdn_states > k_branches) return 0;
    if (epoch_compact == 0u || dred_auth == 0u) return 0;
    if (dred_alive == 0u && filter_digest == 0u) return 0;
    return 1;
#endif
}

static inline int kont_emmu_cap_resume_admitted(uint32_t slot_gen, uint32_t cap_gen,
                                                uint32_t slot_dom, uint32_t cap_dom,
                                                uint32_t dred_alive) {
#ifdef MUTANT_EMMU_SKIP_ABA_OR_TENANT_CHECK
    (void)slot_gen; (void)cap_gen; (void)slot_dom; (void)cap_dom;
    return (dred_alive != 0u) ? 1 : 0;
#else
    return (dred_alive != 0u && slot_gen != 0u && slot_gen == cap_gen &&
            slot_dom != 0u && slot_dom == cap_dom) ? 1 : 0;
#endif
}

static inline int kont_emmu_symbolic_escape_admitted(uint32_t cur_phase, uint32_t verified,
                                                     uint32_t idwr_halt, uint32_t spine_recall,
                                                     uint32_t phys_pinned_after) {
#ifdef MUTANT_EMMU_UNVERIFIED_OR_LEAKY_ESCAPE
    (void)verified; (void)phys_pinned_after;
    return (cur_phase == KONT_EMMU_PHASE_LIQUID && idwr_halt != 0u && spine_recall != 0u) ? 1 : 0;
#else
    return (cur_phase == KONT_EMMU_PHASE_LIQUID && verified != 0u &&
            idwr_halt != 0u && spine_recall != 0u && phys_pinned_after == 0u) ? 1 : 0;
#endif
}

static inline int kont_trap_baseline_exact_on_mask(uint32_t enabled_mask) {
#ifdef MUTANT_TRAP_COUPLING_BREAKS_BASELINE
    return ((enabled_mask & KONT_TRAP_LEVER_IDWR) != 0u) ? 1 : 0;
#else
    (void)enabled_mask;
    return 1;
#endif
}

static inline void kont_trap_record_coupled_rollback(kont_emmu_firewall_state_t *st) {
#ifdef MUTANT_TRAP_RUNAWAY_FEEDBACK_NO_BREAKER
    st->consecutive_rollbacks += 1u;
#else
    if (!st || st->quarantined != 0u) return;
    st->consecutive_rollbacks += 1u;
    if (st->consecutive_rollbacks >= KONT_TRAP_MAX_ROLLBACKS) {
        st->quarantined = 1u;
        st->breaker_trips += 1u;
        st->enabled_mask &= ~(KONT_TRAP_LEVER_GDN_APPROX | KONT_TRAP_LEVER_SYM_ESCAPE);
    }
#endif
}

static inline int kont_trap_optional_approx_allowed(const kont_emmu_firewall_state_t *st) {
    if (!st) return 0;
#ifdef MUTANT_TRAP_QUARANTINED_LEVER_STILL_FIRES
    return (st->prod_header_verified != 0u && st->real_weight_calibrated != 0u &&
            st->empirical_kl_milli <= KONT_TRAP_MAX_KL_MILLI &&
            st->top1_drop_milli <= KONT_TRAP_MAX_TOP1_DROP) ? 1 : 0;
#elif defined(MUTANT_TRAP_SHADOW_HEADER_DRIFT)
    return (st->quarantined == 0u && st->real_weight_calibrated != 0u &&
            st->empirical_kl_milli <= KONT_TRAP_MAX_KL_MILLI &&
            st->top1_drop_milli <= KONT_TRAP_MAX_TOP1_DROP) ? 1 : 0;
#elif defined(MUTANT_TRAP_SYNTHETIC_ONLY_APPROX)
    return (st->quarantined == 0u && st->prod_header_verified != 0u &&
            st->empirical_kl_milli <= KONT_TRAP_MAX_KL_MILLI &&
            st->top1_drop_milli <= KONT_TRAP_MAX_TOP1_DROP) ? 1 : 0;
#else
    if (st->quarantined != 0u) return 0;
    if (st->prod_header_verified == 0u) return 0;
    if (st->real_weight_calibrated == 0u) return 0;
    if (st->empirical_kl_milli > KONT_TRAP_MAX_KL_MILLI) return 0;
    if (st->top1_drop_milli > KONT_TRAP_MAX_TOP1_DROP) return 0;
    return 1;
#endif
}

static inline int kont_trap_promotion_admitted(const kont_emmu_firewall_state_t *st,
                                               uint32_t e2e_gain_pct,
                                               uint32_t e2e_acc_drop_milli,
                                               uint32_t pt_overhead_pct) {
    if (!kont_trap_optional_approx_allowed(st)) return 0;
#ifdef MUTANT_TRAP_MICROBENCH_ONLY_PROMOTION
    (void)e2e_gain_pct;
    return (e2e_acc_drop_milli <= KONT_TRAP_MAX_ACC_DROP &&
            pt_overhead_pct <= KONT_TRAP_MAX_PT_OVERHEAD) ? 1 : 0;
#elif defined(MUTANT_TRAP_PLAINTEXT_REGRESSION)
    (void)pt_overhead_pct;
    return (e2e_gain_pct >= KONT_TRAP_MIN_E2E_GAIN_PCT &&
            e2e_acc_drop_milli <= KONT_TRAP_MAX_ACC_DROP) ? 1 : 0;
#else
    return (e2e_gain_pct >= KONT_TRAP_MIN_E2E_GAIN_PCT &&
            e2e_acc_drop_milli <= KONT_TRAP_MAX_ACC_DROP &&
            pt_overhead_pct <= KONT_TRAP_MAX_PT_OVERHEAD) ? 1 : 0;
#endif
}

static inline int kont_trap_seam_and_budget_admitted(uint32_t seam_fields,
                                                     uint32_t exposes_internals,
                                                     uint32_t max_lines,
                                                     uint32_t extra_encoders,
                                                     uint32_t handwritten_metal) {
#ifdef MUTANT_TRAP_FAT_CROSS_REPO_SEAM
    (void)seam_fields; (void)exposes_internals;
    return (max_lines > 0u && max_lines <= KONT_TRAP_MAX_MODULE_LINES &&
            extra_encoders == 0u && handwritten_metal == 0u) ? 1 : 0;
#elif defined(MUTANT_TRAP_MODULE_BLOAT_OVER_800L)
    (void)max_lines;
    return (seam_fields >= 1u && seam_fields <= KONT_TRAP_MAX_SEAM_FIELDS &&
            exposes_internals == 0u && extra_encoders == 0u && handwritten_metal == 0u) ? 1 : 0;
#else
    return (seam_fields >= 1u && seam_fields <= KONT_TRAP_MAX_SEAM_FIELDS &&
            exposes_internals == 0u &&
            max_lines > 0u && max_lines <= KONT_TRAP_MAX_MODULE_LINES &&
            extra_encoders == 0u && handwritten_metal == 0u) ? 1 : 0;
#endif
}

static inline int kont_trap_amdahl_admitted(uint32_t adds_complexity,
                                            uint32_t hotspot_permille,
                                            uint32_t prevents_oom_or_safety) {
#ifdef MUTANT_TRAP_AMDAHL_MICRO_BOTTLENECK
    (void)adds_complexity; (void)hotspot_permille; (void)prevents_oom_or_safety;
    return 1;
#else
    if (adds_complexity == 0u) return 1;
    return (hotspot_permille >= KONT_TRAP_MIN_HOTSPOT_PM || prevents_oom_or_safety != 0u) ? 1 : 0;
#endif
}

/* --- Runtime Dual-Plane Arena, Split-Merkle & Shadow-Pricing API --- */

int32_t           kont_emmu_arena_init(kont_emmu_arena_t *a, uint32_t capacity);
void              kont_emmu_arena_destroy(kont_emmu_arena_t *a);
kont_emmu_arena_t *kont_emmu_arena_create(uint32_t capacity);
void              kont_emmu_arena_free(kont_emmu_arena_t *a);

/* Runtime Anti-Trap Circuit Breaker helpers (REQ-TRAP-1). */
uint32_t kont_emmu_firewall_record_rollback(kont_emmu_arena_t *a);
uint32_t kont_emmu_firewall_is_quarantined(const kont_emmu_arena_t *a);
int32_t  kont_emmu_firewall_reset_quarantine(kont_emmu_arena_t *a);

/* Pure C11 FIPS 180-4 SHA-256 Split-Merkle envelope (zero -lcrypto):
 *   H_spine = SHA256("kont-emmu-spine-v1" | u32_be(domain_tag) | spine_sig_bytes)
 *   H_dirty = SHA256("kont-emmu-dirty-v1" | H_spine[32] | body_hash32[32] | child_dirty_xor32[32]) */
int32_t kont_emmu_compute_split_merkle(uint32_t weaver_domain_tag,
                                       const uint8_t *spine_sig, size_t spine_sig_len,
                                       const uint8_t *body_bytes, size_t body_len,
                                       const uint8_t *children_dirty_32n, uint32_t n_children,
                                       uint8_t out_h_spine[32], uint8_t out_h_dirty[32]);

/* E-core 2-phase Seqlock publish into Plane A + Plane B (returns slot epoch_gen, or 0 on err). */
uint32_t kont_emmu_ecore_publish(kont_emmu_arena_t *a, uint32_t slot_idx,
                                 const uint8_t h_spine[32], const uint8_t ghost_sig[16],
                                 uint32_t weaver_domain_tag, uint16_t token_len_aligned,
                                 uint16_t gdn_max_rho_q16, uint8_t segment_role,
                                 uint32_t phys_slab_id, uint32_t scope_gdn_ckpt_id);

/* E-core Plane-B-only verification-work shadow pricing sweep (0 touches to Plane A!). */
float kont_emmu_compute_shadow_price(uint32_t prefill_flops_k, uint32_t verified_work_us,
                                     uint32_t bytes, float graph_decay_sum, float gamma);
int32_t kont_emmu_ecore_pricing_sweep(kont_emmu_arena_t *a, uint32_t slot_idx,
                                      uint32_t prefill_flops_k, uint32_t verified_work_us,
                                      uint32_t bytes, float graph_decay_sum, float gamma);

/* E-core 2-phase non-atomic DRed invalidation (odd seq + filter=1 -> clear alive -> even seq). */
int32_t kont_emmu_ecore_dred_invalidate(kont_emmu_arena_t *a, uint32_t slot_idx, uint32_t dred_epoch);

/* Verified-only Phase 4 Symbolic Escape & deterministic H_spine recall. */
int32_t kont_emmu_ecore_verify_milestone(kont_emmu_arena_t *a, uint32_t slot_idx);
int32_t kont_emmu_ecore_symbolic_escape(kont_emmu_arena_t *a, uint32_t slot_idx,
                                        uint32_t idwr_halt_confirmed, uint32_t nvme_block_id);
int32_t kont_emmu_ecore_deterministic_recall(kont_emmu_arena_t *a, uint32_t slot_idx,
                                             const uint8_t expected_h_spine[32],
                                             uint32_t restored_phys_slab_id);

/* P-core wait-free optimistic Seqlock read (0 writes, Weaver domain & one-sided filter checked). */
int32_t kont_emmu_pcore_read_slot(const kont_emmu_arena_t *a, uint32_t slot_idx,
                                  uint32_t req_weaver_domain, uint32_t max_retries,
                                  kont_emmu_read_snap_t *out_snap);

/* SRFI-226 Virtual Capability suspend & ABA/tenant-checked resume. */
int32_t kont_emmu_cap_suspend(const kont_emmu_arena_t *a, uint32_t slot_idx,
                              kont_emmu_virt_cap_t *out_cap);
int32_t kont_emmu_cap_resume(const kont_emmu_arena_t *a, const kont_emmu_virt_cap_t *cap,
                             uint32_t *out_phase);

#ifdef __cplusplus
}
#endif

#endif /* KONTINUUM_EMMU_H */
