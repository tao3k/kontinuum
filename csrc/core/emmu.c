/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Production C11 Dual-Plane EMMU (Epistemic MMU) Runtime Core (`csrc/core/emmu.c`):
 *   - 128B-aligned disjoint Plane A (64B P-core read-only) & Plane B (64B E-core mutable)
 *   - Boehm C11 atomic acquire/release optimistic Seqlock (`56M+/s` zero-write reads)
 *   - Pure C11 FIPS 180-4 SHA-256 Split-Merkle (`H_spine` / `H_dirty`, zero `-lcrypto`)
 *   - Verification-Work Shadow Pricing (Plane B only -> 0 Plane A invalidation)
 *   - Verified-only Phase 4 Symbolic Escape & deterministic `H_spine` recall
 *   - SRFI-226 ABA-free, tenant-isolated Virtual Capability handles
 */

#include "kont_emmu.h"
#include "kont_offheap_session.h"

#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

static inline uint32_t emmu_load_u32_acq(const uint32_t *p) {
    return atomic_load_explicit((const _Atomic uint32_t *)p, memory_order_acquire);
}

static inline void emmu_store_u32_rel(uint32_t *p, uint32_t v) {
    atomic_store_explicit((_Atomic uint32_t *)p, v, memory_order_release);
}

static inline void emmu_store_u64_rel(uint64_t *p, uint64_t v) {
    atomic_store_explicit((_Atomic uint64_t *)p, v, memory_order_release);
}

static void *emmu_alloc_aligned128(size_t bytes) {
    void *ptr = NULL;
    size_t padded = (bytes + 127u) & ~(size_t)127u;
    if (padded == 0u) padded = 128u;
    if (posix_memalign(&ptr, 128u, padded) != 0) return NULL;
    memset(ptr, 0, padded);
    return ptr;
}

int32_t kont_emmu_arena_init(kont_emmu_arena_t *a, uint32_t capacity) {
    if (!a || capacity == 0u || capacity > (1u << 22)) return 0;
    memset(a, 0, sizeof(*a));
    size_t bytes_a = (size_t)capacity * sizeof(kont_emmu_read_slot_t);
    size_t bytes_b = (size_t)capacity * sizeof(kont_emmu_ctrl_slot_t);
    /* Allocate Plane A and Plane B as two separate 128B-aligned regions
     * with an extra 128B guard margin so they can NEVER share an Apple Silicon L2 line. */
    a->plane_a = (kont_emmu_read_slot_t *)emmu_alloc_aligned128(bytes_a + 128u);
    a->plane_b = (kont_emmu_ctrl_slot_t *)emmu_alloc_aligned128(bytes_b + 128u);
    if (!a->plane_a || !a->plane_b) {
        free(a->plane_a);
        free(a->plane_b);
        memset(a, 0, sizeof(*a));
        return 0;
    }
    a->capacity = capacity;
    a->next_gen = 1u;
    a->firewall.prod_header_verified = 1u;
    for (uint32_t i = 0u; i < capacity; ++i) {
        a->plane_a[i].seq_ver = 2u;           /* bit 1 = invalidated (fail-closed until published) */
        a->plane_b[i].dred_inval_digest = 1u; /* mirror on Plane B */
        a->plane_b[i].thermo_phase = (uint8_t)KONT_EMMU_PHASE_FREE;
    }
    return 1;
}

void kont_emmu_arena_destroy(kont_emmu_arena_t *a) {
    if (!a) return;
    free(a->plane_a);
    free(a->plane_b);
    memset(a, 0, sizeof(*a));
}

kont_emmu_arena_t *kont_emmu_arena_create(uint32_t capacity) {
    kont_emmu_arena_t *a = (kont_emmu_arena_t *)calloc(1u, sizeof(kont_emmu_arena_t));
    if (!a) return NULL;
    if (!kont_emmu_arena_init(a, capacity)) {
        free(a);
        return NULL;
    }
    return a;
}

void kont_emmu_arena_free(kont_emmu_arena_t *a) {
    if (!a) return;
    kont_emmu_arena_destroy(a);
    free(a);
}

uint32_t kont_emmu_firewall_record_rollback(kont_emmu_arena_t *a) {
    if (!a) return 0u;
    kont_trap_record_coupled_rollback(&a->firewall);
    return a->firewall.quarantined;
}

uint32_t kont_emmu_firewall_is_quarantined(const kont_emmu_arena_t *a) {
    return a ? a->firewall.quarantined : 1u;
}

int32_t kont_emmu_firewall_reset_quarantine(kont_emmu_arena_t *a) {
    if (!a) return 0;
    a->firewall.quarantined = 0u;
    a->firewall.consecutive_rollbacks = 0u;
    return 1;
}

int32_t kont_emmu_compute_split_merkle(uint32_t weaver_domain_tag,
                                       const uint8_t *spine_sig, size_t spine_sig_len,
                                       const uint8_t *body_bytes, size_t body_len,
                                       const uint8_t *children_dirty_32n, uint32_t n_children,
                                       uint8_t out_h_spine[32], uint8_t out_h_dirty[32]) {
    if (!out_h_spine || !out_h_dirty) return 0;
    if (spine_sig_len > 0u && !spine_sig) return 0;
    if (body_len > 0u && !body_bytes) return 0;
    if (n_children > 0u && !children_dirty_32n) return 0;

    /* 1. H_spine = SHA256("kont-emmu-spine-v1" | u32_be(domain_tag) | SHA256(spine_sig)) */
    uint8_t sig_hash[32];
    kont_oh_sha256(spine_sig ? spine_sig : (const uint8_t *)"", spine_sig_len, sig_hash);
    static const char dom_spine[] = "kont-emmu-spine-v1";
    uint8_t spine_buf[18 + 4 + 32];
    memcpy(spine_buf, dom_spine, 18u);
    kont_oh_write_u32_be(spine_buf + 18u, weaver_domain_tag);
    memcpy(spine_buf + 22u, sig_hash, 32u);
    kont_oh_sha256(spine_buf, sizeof(spine_buf), out_h_spine);

    /* 2. H_dirty = SHA256("kont-emmu-dirty-v1" | H_spine[32] | SHA256(body) | chain(children_dirty)) */
    uint8_t body_hash[32];
    kont_oh_sha256(body_bytes ? body_bytes : (const uint8_t *)"", body_len, body_hash);

    uint8_t child_acc[32];
    memset(child_acc, 0, sizeof(child_acc));
    for (uint32_t i = 0u; i < n_children; ++i) {
        uint8_t step[64];
        memcpy(step, child_acc, 32u);
        memcpy(step + 32u, children_dirty_32n + (size_t)i * 32u, 32u);
        kont_oh_sha256(step, sizeof(step), child_acc);
    }

    static const char dom_dirty[] = "kont-emmu-dirty-v1";
    uint8_t dirty_buf[18 + 32 + 32 + 32];
    memcpy(dirty_buf, dom_dirty, 18u);
    memcpy(dirty_buf + 18u, out_h_spine, 32u);
    memcpy(dirty_buf + 50u, body_hash, 32u);
    memcpy(dirty_buf + 82u, child_acc, 32u);
    kont_oh_sha256(dirty_buf, sizeof(dirty_buf), out_h_dirty);
    return 1;
}

uint32_t kont_emmu_ecore_publish(kont_emmu_arena_t *a, uint32_t slot_idx,
                                 const uint8_t h_spine[32], const uint8_t ghost_sig[16],
                                 uint32_t weaver_domain_tag, uint16_t token_len_aligned,
                                 uint16_t gdn_max_rho_q16, uint8_t segment_role,
                                 uint32_t phys_slab_id, uint32_t scope_gdn_ckpt_id) {
    if (!a || !a->plane_a || !a->plane_b || slot_idx >= a->capacity ||
        !h_spine || weaver_domain_tag == 0u || a->next_gen == UINT32_MAX) {
        return 0u;
    }
    kont_emmu_read_slot_t *ra = &a->plane_a[slot_idx];
    kont_emmu_ctrl_slot_t *rb = &a->plane_b[slot_idx];

    uint32_t seq0 = emmu_load_u32_acq(&ra->seq_ver);
    if ((seq0 & 1u) != 0u) return 0u; /* writer already active */

    /* Phase 1: Publish odd seq_ver (bit 0 = 1) before mutating Plane A */
    uint32_t base_seq = (seq0 & ~3u);
    emmu_store_u32_rel(&ra->seq_ver, base_seq | 1u);
    atomic_thread_fence(memory_order_release);

    uint32_t gen = a->next_gen++;
    memcpy(ra->h_spine, h_spine, 32u);
    if (ghost_sig) memcpy(ra->ghost_sig, ghost_sig, 16u);
    else           memset(ra->ghost_sig, 0, 16u);
    ra->epoch_gen         = gen;
    ra->weaver_domain_tag = weaver_domain_tag;
    ra->token_len_aligned = token_len_aligned;
    ra->gdn_max_rho_q16   = gdn_max_rho_q16;

    rb->phys_slab_or_nvme_id = phys_slab_id;
    rb->scope_gdn_ckpt_id    = scope_gdn_ckpt_id;
    rb->segment_role         = segment_role;
    rb->thermo_phase         = (uint8_t)KONT_EMMU_PHASE_LIQUID;
    rb->shadow_price         = 1.0f;
    rb->eps_drift_acc        = 0.0f;
    rb->verified_work_us     = 0u;
    emmu_store_u32_rel(&rb->flags, KONT_EMMU_FLAG_PHYS_PINNED | KONT_EMMU_FLAG_DRED_ALIVE);
    emmu_store_u64_rel(&rb->dred_inval_digest, 0u);

    /* Phase 2: Commit quiescent & alive ((seq & 3) == 0, strictly monotonic +4) */
    atomic_thread_fence(memory_order_release);
    emmu_store_u32_rel(&ra->seq_ver, base_seq + 4u);
    return gen;
}

float kont_emmu_compute_shadow_price(uint32_t prefill_flops_k, uint32_t verified_work_us,
                                     uint32_t bytes, float graph_decay_sum, float gamma) {
    float denom = (bytes > 0u) ? (float)bytes : 1.0f;
    float decay = (graph_decay_sum > 0.0f) ? graph_decay_sum : 0.0f;
    float g     = (gamma > 0.0f) ? gamma : 0.0f;
    float num   = (float)prefill_flops_k + g * (float)verified_work_us;
    return (num / denom) * decay;
}

int32_t kont_emmu_ecore_pricing_sweep(kont_emmu_arena_t *a, uint32_t slot_idx,
                                      uint32_t prefill_flops_k, uint32_t verified_work_us,
                                      uint32_t bytes, float graph_decay_sum, float gamma) {
    if (!a || !a->plane_b || slot_idx >= a->capacity) return 0;
    kont_emmu_ctrl_slot_t *rb = &a->plane_b[slot_idx];
    if (rb->thermo_phase == (uint8_t)KONT_EMMU_PHASE_FREE) return 0;
    /* Touches Plane B ONLY — strictly ZERO writes to Plane A (zero L2 false sharing!). */
    rb->verified_work_us = verified_work_us;
    rb->shadow_price = kont_emmu_compute_shadow_price(
        prefill_flops_k, verified_work_us, bytes, graph_decay_sum, gamma);
    return 1;
}

int32_t kont_emmu_ecore_dred_invalidate(kont_emmu_arena_t *a, uint32_t slot_idx, uint32_t dred_epoch) {
    if (!a || !a->plane_a || !a->plane_b || slot_idx >= a->capacity) return 0;
    kont_emmu_read_slot_t *ra = &a->plane_a[slot_idx];
    kont_emmu_ctrl_slot_t *rb = &a->plane_b[slot_idx];

    uint32_t seq0 = emmu_load_u32_acq(&ra->seq_ver);
    if ((seq0 & 1u) != 0u) return 0;

    /* 2-Phase Ordering (matches Lean 4 `EmmuConcurrentInductiveSafety.lean`):
     * Step 1: Bump seq_ver to odd + bit 1 (invalidated) AND set Plane B filter=1 BEFORE clearing DRED_ALIVE. */
    uint32_t base_seq = (seq0 & ~3u);
    emmu_store_u32_rel(&ra->seq_ver, base_seq | 3u);
    emmu_store_u64_rel(&rb->dred_inval_digest, 1u);
    atomic_thread_fence(memory_order_release);

    /* Step 2: Clear DRED_ALIVE & publish even invalidated seq_ver ((seq & 3) == 2). */
    uint32_t fl = emmu_load_u32_acq(&rb->flags);
    emmu_store_u32_rel(&rb->flags, fl & ~KONT_EMMU_FLAG_DRED_ALIVE);
    rb->dred_epoch = dred_epoch;
    atomic_thread_fence(memory_order_release);
    emmu_store_u32_rel(&ra->seq_ver, (base_seq + 4u) | 2u);
    return 1;
}

int32_t kont_emmu_ecore_verify_milestone(kont_emmu_arena_t *a, uint32_t slot_idx) {
    if (!a || !a->plane_b || slot_idx >= a->capacity) return 0;
    kont_emmu_ctrl_slot_t *rb = &a->plane_b[slot_idx];
    uint32_t fl = emmu_load_u32_acq(&rb->flags);
    if (rb->thermo_phase != (uint8_t)KONT_EMMU_PHASE_LIQUID ||
        (fl & KONT_EMMU_FLAG_DRED_ALIVE) == 0u) {
        return 0;
    }
    emmu_store_u32_rel(&rb->flags, fl | KONT_EMMU_FLAG_VERIFIED);
    return 1;
}

int32_t kont_emmu_ecore_symbolic_escape(kont_emmu_arena_t *a, uint32_t slot_idx,
                                        uint32_t idwr_halt_confirmed, uint32_t nvme_block_id) {
    if (!a || !a->plane_b || slot_idx >= a->capacity) return 0;
    if (a->firewall.quarantined != 0u) return 0; /* REQ-TRAP-1 quarantine gate! */
    kont_emmu_ctrl_slot_t *rb = &a->plane_b[slot_idx];
    uint32_t fl = emmu_load_u32_acq(&rb->flags);
    uint32_t verified = ((fl & KONT_EMMU_FLAG_VERIFIED) != 0u) ? 1u : 0u;
    if ((fl & KONT_EMMU_FLAG_DRED_ALIVE) == 0u) return 0;
    if (!kont_emmu_symbolic_escape_admitted(rb->thermo_phase, verified, idwr_halt_confirmed, 1u, 0u)) {
        return 0;
    }
    rb->phys_slab_or_nvme_id = nvme_block_id;
    rb->thermo_phase         = (uint8_t)KONT_EMMU_PHASE_SYMBOLIC;
    emmu_store_u32_rel(&rb->flags, fl & ~KONT_EMMU_FLAG_PHYS_PINNED);
    return 1;
}

int32_t kont_emmu_ecore_deterministic_recall(kont_emmu_arena_t *a, uint32_t slot_idx,
                                             const uint8_t expected_h_spine[32],
                                             uint32_t restored_phys_slab_id) {
    if (!a || !a->plane_a || !a->plane_b || slot_idx >= a->capacity || !expected_h_spine) return 0;
    const kont_emmu_read_slot_t *ra = &a->plane_a[slot_idx];
    kont_emmu_ctrl_slot_t       *rb = &a->plane_b[slot_idx];
    uint32_t fl = emmu_load_u32_acq(&rb->flags);
    if (rb->thermo_phase != (uint8_t)KONT_EMMU_PHASE_SYMBOLIC ||
        (fl & KONT_EMMU_FLAG_DRED_ALIVE) == 0u) {
        return 0;
    }
    if (memcmp(ra->h_spine, expected_h_spine, 32u) != 0) return 0;
    rb->phys_slab_or_nvme_id = restored_phys_slab_id;
    rb->thermo_phase         = (uint8_t)KONT_EMMU_PHASE_LIQUID;
    emmu_store_u32_rel(&rb->flags, fl | KONT_EMMU_FLAG_PHYS_PINNED);
    return 1;
}

int32_t kont_emmu_pcore_read_slot(const kont_emmu_arena_t *a, uint32_t slot_idx,
                                  uint32_t req_weaver_domain, uint32_t max_retries,
                                  kont_emmu_read_snap_t *out_snap) {
    if (!a || !a->plane_a || slot_idx >= a->capacity ||
        req_weaver_domain == 0u || !out_snap) {
        return 0;
    }
    /* STRICTLY PURE PLANE-A READ (ZERO Plane B cache-line touches!):
     *   (s0 & 1u) != 0 -> E-core writer in progress (retry)
     *   (s0 & 2u) != 0 -> Sound one-sided DRed filter invalidated (fail-closed)
     *   (s0 & 3u) == 0 -> Quiescent & DRed-certified ALIVE! */
    const kont_emmu_read_slot_t *ra = &a->plane_a[slot_idx];
    uint32_t tries = (max_retries == 0u) ? 1u : max_retries;

    for (uint32_t attempt = 0u; attempt < tries; ++attempt) {
        uint32_t s0 = emmu_load_u32_acq(&ra->seq_ver);
        if ((s0 & 1u) != 0u) continue;
        if ((s0 & 2u) != 0u) return 0; /* DRed invalidated (0 Plane B reads!) */

        kont_emmu_read_slot_t snap;
        memcpy(&snap, ra, sizeof(snap));

        atomic_thread_fence(memory_order_acquire);
        uint32_t s1 = emmu_load_u32_acq(&ra->seq_ver);
        if (s0 != s1) continue;

        /* Fail-closed Weaver tenant domain isolation check */
        if (snap.epoch_gen == 0u || snap.weaver_domain_tag != req_weaver_domain) {
            return 0;
        }
        out_snap->read_slot = snap;
        out_snap->slot_idx  = slot_idx;
        out_snap->retries   = attempt;
        return 1;
    }
    return 0;
}

int32_t kont_emmu_cap_suspend(const kont_emmu_arena_t *a, uint32_t slot_idx,
                              kont_emmu_virt_cap_t *out_cap) {
    if (!a || !a->plane_a || !a->plane_b || slot_idx >= a->capacity || !out_cap) return 0;
    const kont_emmu_read_slot_t *ra = &a->plane_a[slot_idx];
    const kont_emmu_ctrl_slot_t *rb = &a->plane_b[slot_idx];
    uint32_t s0 = emmu_load_u32_acq(&ra->seq_ver);
    if ((s0 & 1u) != 0u) return 0;
    uint32_t gen = ra->epoch_gen;
    uint32_t dom = ra->weaver_domain_tag;
    uint32_t fl  = emmu_load_u32_acq(&rb->flags);
    atomic_thread_fence(memory_order_acquire);
    if (emmu_load_u32_acq(&ra->seq_ver) != s0) return 0;
    if (gen == 0u || dom == 0u || (fl & KONT_EMMU_FLAG_DRED_ALIVE) == 0u) return 0;
    out_cap->slot_idx          = slot_idx;
    out_cap->epoch_gen         = gen;
    out_cap->weaver_domain_tag = dom;
    out_cap->reserved          = 0u;
    return 1;
}

int32_t kont_emmu_cap_resume(const kont_emmu_arena_t *a, const kont_emmu_virt_cap_t *cap,
                             uint32_t *out_phase) {
    if (!a || !a->plane_a || !a->plane_b || !cap || cap->slot_idx >= a->capacity) return 0;
    const kont_emmu_read_slot_t *ra = &a->plane_a[cap->slot_idx];
    const kont_emmu_ctrl_slot_t *rb = &a->plane_b[cap->slot_idx];
    uint32_t s0 = emmu_load_u32_acq(&ra->seq_ver);
    if ((s0 & 1u) != 0u) return 0;
    uint32_t slot_gen = ra->epoch_gen;
    uint32_t slot_dom = ra->weaver_domain_tag;
    uint32_t fl       = emmu_load_u32_acq(&rb->flags);
    uint8_t  phase    = rb->thermo_phase;
    atomic_thread_fence(memory_order_acquire);
    if (emmu_load_u32_acq(&ra->seq_ver) != s0) return 0;
    uint32_t alive = ((fl & KONT_EMMU_FLAG_DRED_ALIVE) != 0u) ? 1u : 0u;
    if (!kont_emmu_cap_resume_admitted(slot_gen, cap->epoch_gen, slot_dom, cap->weaver_domain_tag, alive)) {
        return 0;
    }
    if (out_phase) *out_phase = (uint32_t)phase;
    return 1;
}
