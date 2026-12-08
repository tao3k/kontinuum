/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ADR-0074 Modular C11 Contiguous `(gate|up|down)` Expert Slab Transfer,
 * Live Tier-1 Hot-Slab Dispatch Resolution & Apple Metal Zero-Copy Verification
 * (`csrc/core/lazy_expert_slab_xfer.c`).
 *
 * Split cleanly out of `lazy_expert_model.c` to keep every C11 translation
 * unit strictly below the 800-line modularity ceiling.
 */

#include "kont_internal.h"
#include "kont_lazy_expert_overclock.h"

#include <stdlib.h>
#include <string.h>

#if defined(__unix__) || defined(__APPLE__)
#include <unistd.h>
#endif

static uint64_t lazy_slab_digest64(const uint8_t *p, uint64_t n) {
    uint64_t h = 14695981039346656037ULL;
    for (uint64_t i = 0ULL; i < n; ++i) { h ^= (uint64_t)p[i]; h *= 1099511628211ULL; }
    return h;
}

uint64_t kont_model_lazy_expert_slab_bytes(const kont_model_t *m,
                                           uint32_t layer, uint32_t expert) {
    if (!m || !m->lazy_oc || !m->mmap_base || m->mmap_size == 0u) return 0ULL;
    const kont_lazy_expert_extents_t *ext = kont_model_lazy_slot_extents(m, layer, expert);
    if (!ext || !kont_lazy_extents_all_in_bounds(ext, (uint64_t)m->mmap_size)) return 0ULL;
    uint64_t sum = 0ULL;
    for (uint32_t s = 0u; s < ext->count; ++s) {
        if (sum > UINT64_MAX - ext->len[s]) return 0ULL;
        sum += ext->len[s];
    }
    return sum;
}

int32_t kont_model_lazy_export_expert_to_addr(const kont_model_t *m,
                                              uint32_t layer, uint32_t expert,
                                              uint64_t dst_addr, uint64_t dst_cap,
                                              uint64_t *out_bytes, uint64_t *out_digest) {
    if (out_bytes)  *out_bytes  = 0ULL;
    if (out_digest) *out_digest = 0ULL;
    if (!m || !m->lazy_oc || dst_addr == 0ULL || !out_bytes || !out_digest) return 0;
    if (layer >= m->lazy_oc->n_layers || expert >= m->lazy_oc->n_experts) return 0;
    const uint64_t sum = kont_model_lazy_expert_slab_bytes(m, layer, expert);
    if (sum == 0ULL || sum > dst_cap) return 0;
    uint8_t *dst = (uint8_t *)(uintptr_t)dst_addr;
    const uint64_t idx = (uint64_t)layer * (uint64_t)m->lazy_oc->n_experts + (uint64_t)expert;
    if (m->lazy_hot_pool_slabs && m->lazy_hot_pool_slabs[idx] &&
        m->lazy_hot_pool_slab_lens && m->lazy_hot_pool_slab_lens[idx] == sum) {
        memcpy(dst, m->lazy_hot_pool_slabs[idx], (size_t)sum);
    } else {
        const kont_lazy_expert_extents_t *ext = kont_model_lazy_slot_extents(m, layer, expert);
        if (!ext || !kont_lazy_extents_all_in_bounds(ext, (uint64_t)m->mmap_size)) return 0;
        uint64_t cur = 0ULL;
        for (uint32_t s = 0u; s < ext->count; ++s) {
            memcpy(dst + cur, (const uint8_t *)m->mmap_base + ext->off[s], (size_t)ext->len[s]);
            cur += ext->len[s];
        }
    }
    *out_bytes  = sum;
    *out_digest = lazy_slab_digest64(dst, sum);
    return 1;
}

int32_t kont_model_lazy_import_expert_from_addr(kont_model_t *m,
                                                uint32_t layer, uint32_t expert,
                                                uint64_t src_addr, uint64_t src_len,
                                                uint64_t expected_digest) {
    if (!m || !m->lazy_oc || src_addr == 0ULL || src_len == 0ULL) return 0;
    if (layer >= m->lazy_oc->n_layers || expert >= m->lazy_oc->n_experts) return 0;
    const uint64_t expect_len = kont_model_lazy_expert_slab_bytes(m, layer, expert);
    if (expect_len == 0ULL || src_len != expect_len) return 0;
    const uint8_t *src = (const uint8_t *)(uintptr_t)src_addr;
    const uint64_t actual_digest = lazy_slab_digest64(src, src_len);
    if (actual_digest != expected_digest) return 0;
    const kont_lazy_expert_extents_t *ext = kont_model_lazy_slot_extents(m, layer, expert);
    if (!ext || !kont_lazy_extents_all_in_bounds(ext, (uint64_t)m->mmap_size)) return 0;
    uint64_t cur = 0ULL;
    for (uint32_t s = 0u; s < ext->count; ++s) {
        if (memcmp(src + cur, (const uint8_t *)m->mmap_base + ext->off[s], (size_t)ext->len[s]) != 0) {
            return 0;
        }
        cur += ext->len[s];
    }
    if (kont_model_lazy_load_expert(m, layer, expert) != 1) return 0;
    const uint64_t idx = (uint64_t)layer * (uint64_t)m->lazy_oc->n_experts + (uint64_t)expert;
    if (m->lazy_oc->hot_pool_flags && m->lazy_oc->hot_pool_flags[idx] == 0u &&
        m->lazy_hot_pool_slabs && m->lazy_hot_pool_slab_lens) {
        const uint64_t oc_amx = KONT_ATOMIC_LOAD(&m->lazy_oc->oc_lane_bytes[KONT_OC_AMX_PRETRANS], memory_order_acquire);
        const uint64_t hp_b   = KONT_ATOMIC_LOAD(&m->lazy_oc->hot_pool_bytes, memory_order_acquire);
        if (kont_lazy_slab_transfer_admissible(m->lazy_oc->expert_bytes, oc_amx, hp_b,
                                               expected_digest, actual_digest) == 1) {
            void *buf = NULL;
            size_t align = 16384u;
#if defined(__unix__) || defined(__APPLE__)
            long ps = sysconf(_SC_PAGESIZE);
            if (ps >= 4096L) align = (size_t)ps;
#endif
            if (posix_memalign(&buf, align, ((size_t)src_len + align - 1u) & ~(align - 1u)) == 0 && buf != NULL) {
                memcpy(buf, src, (size_t)src_len);
                m->lazy_hot_pool_slabs[idx]     = buf;
                m->lazy_hot_pool_slab_lens[idx] = src_len;
                m->lazy_oc->hot_pool_flags[idx] = 1u;
                KONT_ATOMIC_FETCH_ADD(&m->lazy_oc->hot_pool_slots, 1u, memory_order_acq_rel);
                KONT_ATOMIC_FETCH_ADD(&m->lazy_oc->hot_pool_bytes, m->lazy_oc->expert_bytes, memory_order_acq_rel);
                KONT_ATOMIC_FETCH_ADD(&m->lazy_oc->hot_pool_promotions, 1ULL, memory_order_relaxed);
                return 2;
            }
        }
    }
    return 1;
}

int32_t kont_model_lazy_resolve_expert_slab(const kont_model_t *m,
                                            uint32_t layer, uint32_t expert,
                                            const void **out_gate, const void **out_up,
                                            const void **out_down,
                                            uint64_t *out_gate_len, uint64_t *out_up_len,
                                            uint64_t *out_down_len) {
    if (!m || !m->lazy_oc) return 0;
    if (layer >= m->lazy_oc->n_layers || expert >= m->lazy_oc->n_experts) return 0;
    if (!m->lazy_oc->hot_pool_flags ||
        !m->lazy_hot_pool_slabs || !m->lazy_hot_pool_slab_lens) return 0;
    const uint64_t idx = (uint64_t)layer * (uint64_t)m->lazy_oc->n_experts + (uint64_t)expert;
    if (m->lazy_oc->hot_pool_flags[idx] == 0u || !m->lazy_hot_pool_slabs[idx]) return 0;
    const kont_lazy_expert_extents_t *ext = kont_model_lazy_slot_extents(m, layer, expert);
    if (!ext || ext->count != 3u) return 0;
    const uint64_t slen = m->lazy_hot_pool_slab_lens[idx];
    if (kont_lazy_tier1_offsets_ok(ext->len[0], ext->len[1], ext->len[2], slen) != 1) return 0;
    const uint8_t *base = (const uint8_t *)m->lazy_hot_pool_slabs[idx];
    if (out_gate)     *out_gate     = (const void *)base;
    if (out_up)       *out_up       = (const void *)(base + ext->len[0]);
    if (out_down)     *out_down     = (const void *)(base + ext->len[0] + ext->len[1]);
    if (out_gate_len) *out_gate_len = ext->len[0];
    if (out_up_len)   *out_up_len   = ext->len[1];
    if (out_down_len) *out_down_len = ext->len[2];
    KONT_ATOMIC_FETCH_ADD(&((kont_model_t *)m)->lazy_oc->hot_pool_dispatch_hits, 1ULL, memory_order_relaxed);
    return 1;
}

int32_t kont_model_lazy_export_expert_slab_bytes(const kont_model_t *m,
                                                 uint32_t layer, uint32_t expert,
                                                 uint8_t *dst_buf, uint64_t dst_cap,
                                                 uint64_t *out_bytes, uint64_t *out_digest) {
    if (!dst_buf) return 0;
    return kont_model_lazy_export_expert_to_addr(
        m, layer, expert, (uint64_t)(uintptr_t)dst_buf, dst_cap, out_bytes, out_digest);
}

int32_t kont_model_lazy_import_expert_slab_bytes(kont_model_t *m,
                                                 uint32_t layer, uint32_t expert,
                                                 const uint8_t *src_buf, uint64_t src_len,
                                                 uint64_t expected_digest) {
    if (!src_buf) return 0;
    return kont_model_lazy_import_expert_from_addr(
        m, layer, expert, (uint64_t)(uintptr_t)src_buf, src_len, expected_digest);
}

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)
extern int32_t kont_metal_verify_nocopy_ptr(void *ptr, uint64_t aligned_len);
#endif

int32_t kont_model_lazy_hot_slab_metal_nocopy_ok(const kont_model_t *m,
                                                 uint32_t layer, uint32_t expert) {
    if (!m || !m->lazy_oc) return 0;
    if (layer >= m->lazy_oc->n_layers || expert >= m->lazy_oc->n_experts) return 0;
    if (!m->lazy_oc->hot_pool_flags ||
        !m->lazy_hot_pool_slabs || !m->lazy_hot_pool_slab_lens) return 0;
    const uint64_t idx = (uint64_t)layer * (uint64_t)m->lazy_oc->n_experts + (uint64_t)expert;
    if (m->lazy_oc->hot_pool_flags[idx] == 0u || !m->lazy_hot_pool_slabs[idx]) return 0;
    uint64_t align = 16384ULL;
#if defined(__unix__) || defined(__APPLE__)
    long ps = sysconf(_SC_PAGESIZE);
    if (ps >= 4096L) align = (uint64_t)ps;
#endif
    const uint64_t slen = m->lazy_hot_pool_slab_lens[idx];
    const uint64_t aligned_len = (slen + align - 1ULL) & ~(align - 1ULL);
    if ((((uintptr_t)m->lazy_hot_pool_slabs[idx]) & (uintptr_t)(align - 1ULL)) != 0u) return 0;
#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)
    return kont_metal_verify_nocopy_ptr(m->lazy_hot_pool_slabs[idx], aligned_len);
#else
    (void)aligned_len;
    return 1;
#endif
}

uint64_t kont_model_lazy_set_cooldown_epochs(kont_model_t *m, uint64_t new_cooldown) {
    if (!m || !m->lazy_oc) return 0ULL;
    return kont_lazy_set_cooldown_epochs(m->lazy_oc, new_cooldown);
}

uint64_t kont_model_lazy_get_cooldown_epochs(const kont_model_t *m) {
    if (!m || !m->lazy_oc) return 0ULL;
    return kont_lazy_get_cooldown_epochs(m->lazy_oc);
}
