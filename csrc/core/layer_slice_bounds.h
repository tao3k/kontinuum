/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Single-Source Pure C11 Layer-Slice Plan Resolver & OS Page-Span Bounds Guards
 * (`csrc/core/layer_slice_bounds.h`, Stage X-2 / X-4A, ADR-0062).
 *
 * Included directly by both production `csrc/core/kont_internal.h` /
 * `csrc/core/layer_slice.c` and CBMC harness
 * `dev/proofs/cbmc/layer-slice-bounds-c11/harness.c`.
 */

#ifndef KONT_LAYER_SLICE_BOUNDS_H
#define KONT_LAYER_SLICE_BOUNDS_H

#include <stddef.h>
#include <stdint.h>

#ifndef KONT_SLICE_ENTRY_EMBED
#define KONT_SLICE_ENTRY_EMBED   (1u << 0)
#define KONT_SLICE_ENTRY_LOAD_X  (1u << 1)
#define KONT_SLICE_EXIT_SAVE_X   (1u << 2)
#define KONT_SLICE_EXIT_LOGITS   (1u << 3)
#define KONT_SLICE_KEEP_GPU_X    (1u << 4)
#endif

typedef struct {
    uint32_t ls;
    uint32_t le;
    uint8_t  is_sliced;
    uint8_t  entry_load_x;
    uint8_t  exit_save_x;
    uint8_t  exit_logits;
    uint8_t  keep_gpu_x;
} kont_slice_plan_t;

static inline kont_slice_plan_t kont_resolve_slice_plan_fields(uint32_t ls_in,
                                                               uint32_t le_in,
                                                               uint32_t flags_in,
                                                               uint32_t n_layers) {
    kont_slice_plan_t sp = { 0u, n_layers, 0u, 0u, 0u, 1u, 0u };
    if (le_in > ls_in && n_layers > 0u) {
        uint32_t ls = (ls_in < n_layers) ? ls_in : 0u;
#ifdef MUTANT_SKIP_LE_CLAMP
        uint32_t le = le_in;
#else
        uint32_t le = (le_in <= n_layers) ? le_in : n_layers;
#endif
        if (le > ls) {
            uint32_t fl = flags_in;
#ifdef MUTANT_IGNORE_SCHEME_FLAGS
            fl = 0u;
#endif
            if (fl == 0u) {
                fl = ((ls > 0u) ? KONT_SLICE_ENTRY_LOAD_X : KONT_SLICE_ENTRY_EMBED) |
                     ((le < n_layers) ? KONT_SLICE_EXIT_SAVE_X : KONT_SLICE_EXIT_LOGITS);
            }
            sp.ls           = ls;
            sp.le           = le;
            sp.is_sliced    = (ls > 0u || le < n_layers ||
                               (fl & (KONT_SLICE_ENTRY_LOAD_X | KONT_SLICE_EXIT_SAVE_X))) ? 1u : 0u;
            sp.entry_load_x = (fl & KONT_SLICE_ENTRY_LOAD_X) ? 1u : 0u;
            sp.exit_save_x  = (fl & KONT_SLICE_EXIT_SAVE_X)  ? 1u : 0u;
            sp.exit_logits  = (fl & KONT_SLICE_EXIT_LOGITS)  ? 1u : 0u;
#ifdef MUTANT_DROP_KEEP_GPU_X
            sp.keep_gpu_x   = 0u;
#else
            sp.keep_gpu_x   = (fl & KONT_SLICE_KEEP_GPU_X)   ? 1u : 0u;
#endif
        }
    }
    return sp;
}

/* Overflow-free outward page alignment for `F_RDADVISE` / `MADV_WILLNEED`,
 * strictly clamped inside `[mmap_lo, mmap_hi]`. `psz` must be a power of 2 >= 4096. */
static inline int kont_slice_align_prefetch_span(uintptr_t lo, uintptr_t hi,
                                                 uintptr_t mmap_lo, uintptr_t mmap_hi,
                                                 size_t psz,
                                                 uintptr_t *p_lo_out, uintptr_t *p_hi_out) {
    if (psz < 4096u || (psz & (psz - 1u)) != 0u || mmap_hi <= mmap_lo ||
        lo < mmap_lo || hi > mmap_hi || hi <= lo) {
        return 0;
    }
    uintptr_t mask = (uintptr_t)(psz - 1u);
    uintptr_t p_lo = lo & ~mask;
    if (p_lo < mmap_lo) p_lo = mmap_lo;
    uintptr_t p_hi = (hi <= UINTPTR_MAX - mask) ? ((hi + mask) & ~mask) : mmap_hi;
    if (p_hi > mmap_hi) p_hi = mmap_hi;
    if (p_hi <= p_lo) return 0;
    if (p_lo_out) *p_lo_out = p_lo;
    if (p_hi_out) *p_hi_out = p_hi;
    return 1;
}

/* Global-tensor overlap guard + strict inward full-page shrink for `MADV_DONTNEED`.
 * Guarantees:
 *   1. Returned `[p_lo, p_hi)` NEVER overlaps any `[globals[g], globals[g] + glens[g])`.
 *   2. Returned `[p_lo, p_hi)` is strictly inside `[lo, hi)` (never touches adjacent
 *      hot-layer partial pages) and is full-page aligned. */
static inline int kont_slice_clamp_evict_span(uintptr_t lo, uintptr_t hi,
                                              const uintptr_t *globals,
                                              const size_t *glens,
                                              size_t n_globals,
                                              size_t psz,
                                              uintptr_t *p_lo_out, uintptr_t *p_hi_out) {
    if (psz < 4096u || (psz & (psz - 1u)) != 0u || hi <= lo) return 0;
#ifndef MUTANT_SKIP_GLOBAL_GUARD
    for (size_t g = 0u; g < n_globals; ++g) {
        if (globals[g] == 0u || glens[g] == 0u) continue;
        uintptr_t glo = globals[g];
        if (glo > UINTPTR_MAX - glens[g]) return 0;
        uintptr_t ghi = glo + glens[g];
        if (glo < hi && ghi > lo) {
            if (glo <= lo && ghi < hi) lo = ghi;
            else if (glo > lo && ghi >= hi) hi = glo;
            else return 0;
        }
    }
#endif
    if (hi <= lo) return 0;
    uintptr_t mask = (uintptr_t)(psz - 1u);
#ifdef MUTANT_OUTWARD_EVICT_ALIGN
    uintptr_t p_lo = lo & ~mask;
    uintptr_t p_hi = (hi <= UINTPTR_MAX - mask) ? ((hi + mask) & ~mask) : hi;
#else
    if (lo > UINTPTR_MAX - mask) return 0;
    uintptr_t p_lo = (lo + mask) & ~mask;
    uintptr_t p_hi = hi & ~mask;
#endif
    if (p_hi <= p_lo) return 0;
    if (p_lo_out) *p_lo_out = p_lo;
    if (p_hi_out) *p_hi_out = p_hi;
    return 1;
}

/* Multi-span global-tensor exclusion + strict inward full-page shrink (ActiveWeightProbe.lean
 * + weight_window_decisions.qnt `nativeSpanTest`): splits `[lo, hi)` around any global tensor
 * sitting strictly inside `[lo, hi)` into up to `max_spans` disjoint full-page runs, never
 * overlapping any `[globals[g], globals[g] + glens[g])` and never crossing `[lo, hi)`. */
static inline size_t kont_slice_split_evict_spans(uintptr_t lo, uintptr_t hi,
                                                  const uintptr_t *globals,
                                                  const size_t *glens,
                                                  size_t n_globals,
                                                  size_t psz,
                                                  uintptr_t *out_lo,
                                                  uintptr_t *out_hi,
                                                  size_t max_spans) {
    if (psz < 4096u || (psz & (psz - 1u)) != 0u || hi <= lo ||
        !out_lo || !out_hi || max_spans == 0u) {
        return 0u;
    }
    size_t cap = (max_spans < 8u) ? max_spans : 8u;
    uintptr_t seg_lo[8], seg_hi[8];
    size_t n_seg = 1u;
    seg_lo[0] = lo;
    seg_hi[0] = hi;
    for (size_t g = 0u; g < n_globals; ++g) {
        if (!globals || !glens || globals[g] == 0u || glens[g] == 0u) continue;
        uintptr_t glo = globals[g];
        if (glo > UINTPTR_MAX - glens[g]) return 0u;
        uintptr_t ghi = glo + glens[g];
        uintptr_t nxt_lo[8], nxt_hi[8];
        size_t n_nxt = 0u;
        for (size_t s = 0u; s < cap; ++s) {
            if (s >= n_seg) break;
            uintptr_t a = seg_lo[s], b = seg_hi[s];
            if (ghi <= a || glo >= b) {
                if (n_nxt < cap) { nxt_lo[n_nxt] = a; nxt_hi[n_nxt] = b; n_nxt++; }
            } else {
                if (glo > a && n_nxt < cap) { nxt_lo[n_nxt] = a;   nxt_hi[n_nxt] = glo; n_nxt++; }
                if (ghi < b && n_nxt < cap) { nxt_lo[n_nxt] = ghi; nxt_hi[n_nxt] = b;   n_nxt++; }
            }
        }
        n_seg = n_nxt;
        for (size_t s = 0u; s < cap; ++s) {
            if (s >= n_seg) break;
            seg_lo[s] = nxt_lo[s];
            seg_hi[s] = nxt_hi[s];
        }
    }
    uintptr_t mask = (uintptr_t)(psz - 1u);
    size_t out_n = 0u;
    for (size_t s = 0u; s < cap; ++s) {
        if (s >= n_seg) break;
        if (seg_lo[s] > UINTPTR_MAX - mask) continue;
        uintptr_t p_lo = (seg_lo[s] + mask) & ~mask;
        uintptr_t p_hi = seg_hi[s] & ~mask;
        if (p_hi > p_lo) {
            out_lo[out_n] = p_lo;
            out_hi[out_n] = p_hi;
            out_n++;
        }
    }
    return out_n;
}

#endif /* KONT_LAYER_SLICE_BOUNDS_H */
