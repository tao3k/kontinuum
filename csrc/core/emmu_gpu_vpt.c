/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Plane-3 Open-Strata GPU Expert Virtual Page Table Implementation (`REQ-EMMU-28`).
 *
 * Pure C11 Actuator:
 *   - OS-page-aligned, pre-faulted multi-bank VPT backing (zero-copy Metal NoCopy).
 *   - Atomic active-bank publication with QSBR epoch fencing (zero torn PTE reads).
 *   - Exact cross-bank per-stratum refcounting (zero GPU use-after-free).
 *   - ZERO Scheme/Gambit runtime dependencies, ZERO env-var reads, ZERO model names.
 */

#include "kont_emmu_gpu_vpt.h"

#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

struct kont_emmu_gpu_vpt {
    uint32_t n_layers;
    uint32_t n_experts;
    uint32_t total_ptes;
    uint32_t cap_strata;
    uint32_t bank_count;
    uint64_t os_page_bytes;
    size_t   bank_aligned_bytes;

    kont_gpu_expert_pte_t   *banks[KONT_GPU_VPT_MAX_BANKS];
    _Atomic uint64_t         bank_in_flight_epoch[KONT_GPU_VPT_MAX_BANKS];
    _Atomic uint32_t         active_bank;
    uint32_t                 staging_dirty;
    uint32_t                 staging_bank;

    kont_gpu_stratum_desc_t *strata;

    _Atomic uint64_t total_pte_updates;
    _Atomic uint64_t total_bank_flips;
    _Atomic uint64_t total_stratum_registrations;
    _Atomic uint64_t total_stratum_retirements;
    _Atomic uint64_t rejected_bounds_errors;
    _Atomic uint64_t rejected_qsbr_busy;
};

static size_t vpt_align_up_size(size_t val, uint64_t page) {
    size_t p = (size_t)page;
    return (val + p - 1u) & ~(p - 1u);
}

static void vpt_prefault_pages(void *base, size_t bytes, uint64_t os_page_bytes) {
    volatile uint8_t *p = (volatile uint8_t *)base;
    size_t step = (size_t)os_page_bytes;
    for (size_t off = 0u; off < bytes; off += step) {
        p[off] = 0u;
    }
}

static void vpt_add_pte_refs(kont_emmu_gpu_vpt_t *v, const kont_gpu_expert_pte_t *p, int delta) {
    if ((p->dtype_flags & KONT_GPU_VPT_PTE_VALID_BIT) == 0u) return;
    uint32_t gs = 0u, us = 0u, ds = 0u;
    kont_gpu_vpt_pte_strata(p, &gs, &us, &ds);
    uint32_t sids[3] = { gs, us, ds };
    for (uint32_t k = 0u; k < 3u; ++k) {
        if (sids[k] < v->cap_strata) {
            if (delta > 0) v->strata[sids[k]].refcount += 1u;
            else if (v->strata[sids[k]].refcount > 0u) v->strata[sids[k]].refcount -= 1u;
        }
    }
}

static void vpt_recompute_stratum_refs(kont_emmu_gpu_vpt_t *v) {
    for (uint32_t s = 0u; s < v->cap_strata; ++s) {
        v->strata[s].refcount = 0u;
    }
    for (uint32_t b = 0u; b < v->bank_count; ++b) {
        const kont_gpu_expert_pte_t *ptes = v->banks[b];
        for (uint32_t i = 0u; i < v->total_ptes; ++i) {
            vpt_add_pte_refs(v, &ptes[i], +1);
        }
    }
}

static int vpt_ensure_staging_ready(kont_emmu_gpu_vpt_t *v, uint64_t gpu_safe_epoch) {
    uint32_t active = atomic_load_explicit(&v->active_bank, memory_order_acquire);
    uint32_t next_b = (active + 1u) % v->bank_count;
    if (v->staging_dirty && v->staging_bank == next_b) {
        return 0;
    }
    uint64_t inflight = atomic_load_explicit(&v->bank_in_flight_epoch[next_b], memory_order_acquire);
    if (!kont_gpu_vpt_bank_mutable(active, next_b, v->bank_count, inflight, gpu_safe_epoch)) {
        atomic_fetch_add_explicit(&v->rejected_qsbr_busy, 1ULL, memory_order_relaxed);
        return -1;
    }
    /* Snapshot current active bank into quiescent staging bank before delta updates. */
    memcpy(v->banks[next_b], v->banks[active], (size_t)v->total_ptes * sizeof(kont_gpu_expert_pte_t));
    vpt_recompute_stratum_refs(v);
    v->staging_bank = next_b;
    v->staging_dirty = 1u;
    return 0;
}

int kont_emmu_gpu_vpt_create(const kont_residency_cmd_t *cmd,
                             uint32_t n_layers,
                             uint32_t n_experts,
                             uint32_t cap_strata,
                             uint32_t bank_count,
                             uint64_t os_page_bytes,
                             kont_emmu_gpu_vpt_t **out_vpt) {
    if (!cmd || !out_vpt) return -1;
    if (!kont_residency_cmd_admitted(cmd)) return -1;
    if (n_layers == 0u || n_experts == 0u) return -1;
    if (cap_strata == 0u || cap_strata > KONT_GPU_VPT_MAX_STRATA) return -1;
    if (bank_count < KONT_GPU_VPT_MIN_BANKS || bank_count > KONT_GPU_VPT_MAX_BANKS) return -1;
    if (os_page_bytes == 0ULL || (os_page_bytes & (os_page_bytes - 1ULL)) != 0ULL) return -1;

    uint64_t total64 = (uint64_t)n_layers * (uint64_t)n_experts;
    if (total64 == 0ULL || total64 > (uint64_t)UINT32_MAX / 2u) return -1;

    kont_emmu_gpu_vpt_t *v = (kont_emmu_gpu_vpt_t *)calloc(1u, sizeof(*v));
    if (!v) return -1;
    v->n_layers = n_layers;
    v->n_experts = n_experts;
    v->total_ptes = (uint32_t)total64;
    v->cap_strata = cap_strata;
    v->bank_count = bank_count;
    v->os_page_bytes = os_page_bytes;

    size_t raw_bytes = (size_t)v->total_ptes * sizeof(kont_gpu_expert_pte_t);
    v->bank_aligned_bytes = vpt_align_up_size(raw_bytes, os_page_bytes);

    v->strata = (kont_gpu_stratum_desc_t *)calloc(cap_strata, sizeof(kont_gpu_stratum_desc_t));
    if (!v->strata) {
        free(v);
        return -1;
    }

    for (uint32_t b = 0u; b < bank_count; ++b) {
        void *mem = NULL;
        if (posix_memalign(&mem, (size_t)os_page_bytes, v->bank_aligned_bytes) != 0 || !mem) {
            kont_emmu_gpu_vpt_destroy(v);
            return -1;
        }
        memset(mem, 0, v->bank_aligned_bytes);
        vpt_prefault_pages(mem, v->bank_aligned_bytes, os_page_bytes);
        v->banks[b] = (kont_gpu_expert_pte_t *)mem;
        atomic_init(&v->bank_in_flight_epoch[b], 0ULL);
    }

    atomic_init(&v->active_bank, 0u);
    v->staging_dirty = 0u;
    v->staging_bank = 1u;
    atomic_init(&v->total_pte_updates, 0ULL);
    atomic_init(&v->total_bank_flips, 0ULL);
    atomic_init(&v->total_stratum_registrations, 0ULL);
    atomic_init(&v->total_stratum_retirements, 0ULL);
    atomic_init(&v->rejected_bounds_errors, 0ULL);
    atomic_init(&v->rejected_qsbr_busy, 0ULL);

    *out_vpt = v;
    return 0;
}

void kont_emmu_gpu_vpt_destroy(kont_emmu_gpu_vpt_t *vpt) {
    if (!vpt) return;
    for (uint32_t b = 0u; b < vpt->bank_count && b < KONT_GPU_VPT_MAX_BANKS; ++b) {
        free(vpt->banks[b]);
        vpt->banks[b] = NULL;
    }
    free(vpt->strata);
    free(vpt);
}

int kont_emmu_gpu_vpt_register_stratum(kont_emmu_gpu_vpt_t *vpt,
                                       const kont_residency_cmd_t *cmd,
                                       uint32_t stratum_id,
                                       uint64_t base_gpu_va,
                                       uint64_t byte_len,
                                       void *host_base_ptr,
                                       void *metal_buf_opaque,
                                       uint32_t stratum_kind,
                                       uint32_t flags) {
    if (!vpt || !cmd) return -1;
    if (!kont_residency_cmd_admitted(cmd)) return -1;
    if (stratum_id >= vpt->cap_strata) return -1;
    if (byte_len == 0ULL || base_gpu_va > UINT64_MAX - byte_len) {
        atomic_fetch_add_explicit(&vpt->rejected_bounds_errors, 1ULL, memory_order_relaxed);
        return -1;
    }
    kont_gpu_stratum_desc_t *s = &vpt->strata[stratum_id];
    if (s->active != 0u && s->refcount > 0u) {
        /* Refuse overwriting an active referenced stratum in place. */
        atomic_fetch_add_explicit(&vpt->rejected_qsbr_busy, 1ULL, memory_order_relaxed);
        return -1;
    }
    s->base_gpu_va = base_gpu_va;
    s->byte_len = byte_len;
    s->retire_epoch = 0ULL;
    s->host_base_ptr = host_base_ptr;
    s->metal_buf_opaque = metal_buf_opaque;
    s->active = 1u;
    s->refcount = 0u;
    s->stratum_kind = stratum_kind;
    s->flags = flags;
    atomic_fetch_add_explicit(&vpt->total_stratum_registrations, 1ULL, memory_order_relaxed);
    return 0;
}

int kont_emmu_gpu_vpt_stage_pte(kont_emmu_gpu_vpt_t *vpt,
                                const kont_residency_cmd_t *cmd,
                                uint32_t layer,
                                uint32_t expert,
                                const kont_gpu_expert_pte_t *pte,
                                uint64_t gpu_safe_epoch) {
    if (!vpt || !cmd || !pte) return -1;
    if (!kont_residency_cmd_admitted(cmd)) return -1;

    uint64_t idx = 0ULL;
    if (!kont_gpu_vpt_index(layer, expert, vpt->n_layers, vpt->n_experts, &idx)) {
        atomic_fetch_add_explicit(&vpt->rejected_bounds_errors, 1ULL, memory_order_relaxed);
        return -1;
    }
    if (!kont_gpu_vpt_pte_valid(pte, vpt->strata, vpt->cap_strata)) {
        atomic_fetch_add_explicit(&vpt->rejected_bounds_errors, 1ULL, memory_order_relaxed);
        return -1;
    }
    if (vpt_ensure_staging_ready(vpt, gpu_safe_epoch) != 0) {
        return -2; /* Caller must wait for GPU QSBR fence before mutating staging bank. */
    }

    kont_gpu_expert_pte_t *dst = &vpt->banks[vpt->staging_bank][idx];
    vpt_add_pte_refs(vpt, dst, -1);

    kont_gpu_expert_pte_t clean = *pte;
    clean.dtype_flags |= KONT_GPU_VPT_PTE_VALID_BIT;
    clean.generation = dst->generation + 1u;
    *dst = clean;
    vpt_add_pte_refs(vpt, dst, +1);

    atomic_fetch_add_explicit(&vpt->total_pte_updates, 1ULL, memory_order_relaxed);
    return 0;
}

int kont_emmu_gpu_vpt_publish_bank(kont_emmu_gpu_vpt_t *vpt,
                                   const kont_residency_cmd_t *cmd,
                                   uint64_t gpu_safe_epoch,
                                   uint32_t *out_active_bank) {
    if (!vpt || !cmd) return -1;
    if (!kont_residency_cmd_admitted(cmd)) return -1;

    uint32_t cur = atomic_load_explicit(&vpt->active_bank, memory_order_acquire);
    if (!vpt->staging_dirty) {
        if (out_active_bank) *out_active_bank = cur;
        return 0;
    }
    uint32_t st = vpt->staging_bank;
    uint64_t inflight = atomic_load_explicit(&vpt->bank_in_flight_epoch[st], memory_order_acquire);
    if (!kont_gpu_vpt_bank_mutable(cur, st, vpt->bank_count, inflight, gpu_safe_epoch)) {
        atomic_fetch_add_explicit(&vpt->rejected_qsbr_busy, 1ULL, memory_order_relaxed);
        return -2;
    }

    atomic_store_explicit(&vpt->active_bank, st, memory_order_release);
    vpt->staging_dirty = 0u;
    atomic_fetch_add_explicit(&vpt->total_bank_flips, 1ULL, memory_order_relaxed);
    if (out_active_bank) *out_active_bank = st;
    return 0;
}

int kont_emmu_gpu_vpt_mark_bank_in_flight(kont_emmu_gpu_vpt_t *vpt,
                                          uint32_t bank_idx,
                                          uint64_t gpu_dispatch_epoch) {
    if (!vpt || bank_idx >= vpt->bank_count) return -1;
    uint64_t cur = atomic_load_explicit(&vpt->bank_in_flight_epoch[bank_idx], memory_order_acquire);
    while (gpu_dispatch_epoch > cur) {
        if (atomic_compare_exchange_weak_explicit(&vpt->bank_in_flight_epoch[bank_idx],
                                                  &cur, gpu_dispatch_epoch,
                                                  memory_order_release,
                                                  memory_order_acquire)) {
            break;
        }
    }
    return 0;
}

int kont_emmu_gpu_vpt_retire_stratum(kont_emmu_gpu_vpt_t *vpt,
                                     const kont_residency_cmd_t *cmd,
                                     uint32_t stratum_id,
                                     uint64_t gpu_safe_epoch) {
    if (!vpt || !cmd || stratum_id >= vpt->cap_strata) return -1;
    if (!kont_residency_cmd_admitted(cmd)) return -1;

    kont_gpu_stratum_desc_t *s = &vpt->strata[stratum_id];
    if (s->active == 0u) return 0;

    /* Sync any stale quiescent shadow banks that still point to the draining stratum. */
    uint32_t active = atomic_load_explicit(&vpt->active_bank, memory_order_acquire);
    for (uint32_t b = 0u; b < vpt->bank_count; ++b) {
        if (b == active) continue;
        uint64_t inflight = atomic_load_explicit(&vpt->bank_in_flight_epoch[b], memory_order_acquire);
        if (inflight <= gpu_safe_epoch) {
            memcpy(vpt->banks[b], vpt->banks[active],
                   (size_t)vpt->total_ptes * sizeof(kont_gpu_expert_pte_t));
        }
    }
    vpt_recompute_stratum_refs(vpt);

    if (!kont_gpu_vpt_stratum_retirable(s->refcount, s->retire_epoch, gpu_safe_epoch)) {
        atomic_fetch_add_explicit(&vpt->rejected_qsbr_busy, 1ULL, memory_order_relaxed);
        return -2;
    }

    s->active = 0u;
    s->retire_epoch = gpu_safe_epoch;
    s->metal_buf_opaque = NULL;
    s->host_base_ptr = NULL;
    atomic_fetch_add_explicit(&vpt->total_stratum_retirements, 1ULL, memory_order_relaxed);
    return 0;
}

int kont_emmu_gpu_vpt_bank_backing(const kont_emmu_gpu_vpt_t *vpt,
                                   uint32_t bank_idx,
                                   void **out_base_ptr,
                                   size_t *out_aligned_bytes) {
    if (!vpt || bank_idx >= vpt->bank_count || !out_base_ptr || !out_aligned_bytes) return -1;
    *out_base_ptr = (void *)vpt->banks[bank_idx];
    *out_aligned_bytes = vpt->bank_aligned_bytes;
    return 0;
}

int kont_emmu_gpu_vpt_active_bank(const kont_emmu_gpu_vpt_t *vpt,
                                  uint32_t *out_bank_idx,
                                  const kont_gpu_expert_pte_t **out_ptes,
                                  size_t *out_aligned_bytes) {
    if (!vpt || !out_bank_idx || !out_ptes || !out_aligned_bytes) return -1;
    uint32_t active = atomic_load_explicit(&vpt->active_bank, memory_order_acquire);
    *out_bank_idx = active;
    *out_ptes = vpt->banks[active];
    *out_aligned_bytes = vpt->bank_aligned_bytes;
    return 0;
}

int kont_emmu_gpu_vpt_collect_active_strata(const kont_emmu_gpu_vpt_t *vpt,
                                            void **out_metal_bufs,
                                            uint32_t cap_out,
                                            uint32_t *out_count) {
    return kont_emmu_gpu_vpt_collect_strata_for_mask(vpt, UINT64_MAX,
                                                     out_metal_bufs, cap_out, out_count);
}

int kont_emmu_gpu_vpt_collect_strata_for_mask(const kont_emmu_gpu_vpt_t *vpt,
                                              uint64_t stratum_mask,
                                              void **out_metal_bufs,
                                              uint32_t cap_out,
                                              uint32_t *out_count) {
    if (!vpt || !out_metal_bufs || !out_count) return -1;
    uint32_t n = 0u;
    for (uint32_t s = 0u; s < vpt->cap_strata && s < 64u && n < cap_out; ++s) {
        if (((stratum_mask >> s) & 1ULL) != 0ULL &&
            vpt->strata[s].active != 0u &&
            vpt->strata[s].metal_buf_opaque != NULL) {
            out_metal_bufs[n++] = vpt->strata[s].metal_buf_opaque;
        }
    }
    *out_count = n;
    return 0;
}

int kont_emmu_gpu_vpt_get_stats(const kont_emmu_gpu_vpt_t *vpt,
                                kont_gpu_vpt_stats_t *out_stats) {
    if (!vpt || !out_stats) return -1;
    uint32_t active_strata = 0u;
    for (uint32_t s = 0u; s < vpt->cap_strata; ++s) {
        if (vpt->strata[s].active != 0u) active_strata += 1u;
    }
    out_stats->total_pte_updates = atomic_load_explicit(&vpt->total_pte_updates, memory_order_relaxed);
    out_stats->total_bank_flips = atomic_load_explicit(&vpt->total_bank_flips, memory_order_relaxed);
    out_stats->total_stratum_registrations = atomic_load_explicit(&vpt->total_stratum_registrations, memory_order_relaxed);
    out_stats->total_stratum_retirements = atomic_load_explicit(&vpt->total_stratum_retirements, memory_order_relaxed);
    out_stats->rejected_bounds_errors = atomic_load_explicit(&vpt->rejected_bounds_errors, memory_order_relaxed);
    out_stats->rejected_qsbr_busy = atomic_load_explicit(&vpt->rejected_qsbr_busy, memory_order_relaxed);
    out_stats->active_bank = atomic_load_explicit(&vpt->active_bank, memory_order_acquire);
    out_stats->active_strata_count = active_strata;
    out_stats->n_layers = vpt->n_layers;
    out_stats->n_experts = vpt->n_experts;
    return 0;
}
