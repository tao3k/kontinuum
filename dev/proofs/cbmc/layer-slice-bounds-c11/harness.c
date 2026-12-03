/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bit-Accurate C11 Verification Harness (Stage X-2 / X-4A, ADR-0062):
 *   Pure Declarative Layer-Slice Plan Resolver, Prefetch Page-Alignment Bounds,
 *   and Global-Tensor-Protected Inward `MADV_DONTNEED` Eviction Guard
 *   (`csrc/core/layer_slice_bounds.h`).
 *
 *   Directly `#include`s production `layer_slice_bounds.h` and proves:
 *     1. Slice bounds safety: for all symbolic `(ls_in, le_in, flags_in, n_layers)`
 *        with `n_layers > 0`, `0 <= sp.ls < sp.le <= n_layers` holds universally.
 *     2. Scheme declarative flag sovereignty: non-zero Scheme action bitmask
 *        governs `entry_load_x`, `exit_save_x`, `exit_logits` verbatim.
 *     3. Prefetch span boundedness: `mmap_lo <= p_lo < p_hi <= mmap_hi` with
 *        zero pointer wraparound.
 *     4. Global-tensor eviction immunity & inward full-page shrink: evicted
 *        `[p_lo, p_hi)` is strictly inside `[lo, hi)`, full-page aligned, and
 *        NEVER overlaps any global tensor (`tok_embed`, `rms_final`, `lm_head`).
 *
 * CBMC_FLAGS: --bounds-check --pointer-check --signed-overflow-check --div-by-zero-check
 * CBMC_MUTANTS: MUTANT_SKIP_LE_CLAMP MUTANT_IGNORE_SCHEME_FLAGS MUTANT_SKIP_GLOBAL_GUARD MUTANT_OUTWARD_EVICT_ALIGN MUTANT_DROP_KEEP_GPU_X
 */

#include <assert.h>
#include <stdint.h>

#include "layer_slice_bounds.h"

extern uint32_t nondet_uint32(void);
extern uintptr_t nondet_uintptr(void);

int main(void) {
    /* 1. Symbolic slice bounds safety across arbitrary uint32_t inputs. */
    uint32_t n_layers = nondet_uint32();
    uint32_t ls_in    = nondet_uint32();
    uint32_t le_in    = nondet_uint32();
    uint32_t flags_in = nondet_uint32();
    __CPROVER_assume(n_layers >= 1u && n_layers <= 256u);

    kont_slice_plan_t sp = kont_resolve_slice_plan_fields(ls_in, le_in, flags_in, n_layers);
    assert(sp.ls < sp.le);
    assert(sp.le <= n_layers);

    /* Default (0, 0, 0) yields unsliced full model with zero slice overhead. */
    kont_slice_plan_t full = kont_resolve_slice_plan_fields(0u, 0u, 0u, n_layers);
    assert(full.ls == 0u && full.le == n_layers);
    assert(full.is_sliced == 0u && full.entry_load_x == 0u &&
           full.exit_save_x == 0u && full.exit_logits == 1u);

    /* 2. Scheme declarative flag sovereignty (catches MUTANT_IGNORE_SCHEME_FLAGS & MUTANT_DROP_KEEP_GPU_X). */
    if (n_layers >= 4u) {
        kont_slice_plan_t custom = kont_resolve_slice_plan_fields(
            0u, 2u, KONT_SLICE_ENTRY_LOAD_X | KONT_SLICE_EXIT_LOGITS | KONT_SLICE_KEEP_GPU_X, n_layers);
        assert(custom.ls == 0u && custom.le == 2u);
        assert(custom.entry_load_x == 1u);
        assert(custom.exit_save_x == 0u);
        assert(custom.exit_logits == 1u);
        assert(custom.keep_gpu_x == 1u);
        kont_slice_plan_t no_keep = kont_resolve_slice_plan_fields(
            0u, 2u, KONT_SLICE_ENTRY_EMBED | KONT_SLICE_EXIT_SAVE_X, n_layers);
        assert(no_keep.keep_gpu_x == 0u);
    }

    /* 3. Prefetch outward page alignment strictly bounded inside [mmap_lo, mmap_hi]. */
    const size_t psz = 16384u; /* Apple Silicon 16 KiB VM page size */
    uintptr_t mmap_lo = nondet_uintptr();
    uintptr_t mmap_sz = nondet_uintptr();
    uintptr_t off_lo  = nondet_uintptr();
    uintptr_t off_hi  = nondet_uintptr();
    __CPROVER_assume(mmap_lo >= 0x100000u && mmap_lo <= 0x10000000u);
    __CPROVER_assume((mmap_lo & (psz - 1u)) == 0u);
    __CPROVER_assume(mmap_sz >= psz && mmap_sz <= 0x4000000u);
    __CPROVER_assume(off_lo < off_hi && off_hi <= mmap_sz);
    uintptr_t mmap_hi = mmap_lo + mmap_sz;

    uintptr_t pf_lo = 0u, pf_hi = 0u;
    int pf_ok = kont_slice_align_prefetch_span(mmap_lo + off_lo, mmap_lo + off_hi,
                                               mmap_lo, mmap_hi, psz, &pf_lo, &pf_hi);
    assert(pf_ok == 1);
    assert(pf_lo >= mmap_lo && pf_lo <= mmap_lo + off_lo);
    assert(pf_hi <= mmap_hi && pf_hi >= mmap_lo + off_hi);
    assert(pf_lo < pf_hi);

    /* 4. Global-tensor eviction immunity + strict inward full-page shrink
     *    (catches MUTANT_SKIP_GLOBAL_GUARD & MUTANT_OUTWARD_EVICT_ALIGN). */
    uintptr_t ev_lo_in = mmap_lo + off_lo;
    uintptr_t ev_hi_in = mmap_lo + off_hi;
    uintptr_t g_off    = nondet_uintptr();
    size_t    g_len    = nondet_uint32();
    __CPROVER_assume(g_off < mmap_sz && g_len >= 1u && g_len <= 65536u);
    __CPROVER_assume(g_off + g_len <= mmap_sz);

    uintptr_t globals[2] = { mmap_lo, mmap_lo + g_off };
    size_t    glens[2]   = { 4096u, g_len };
    uintptr_t ev_lo = 0u, ev_hi = 0u;
    if (kont_slice_clamp_evict_span(ev_lo_in, ev_hi_in, globals, glens, 2u, psz, &ev_lo, &ev_hi)) {
        /* Strictly inside input range (never touches adjacent partial hot pages) */
        assert(ev_lo >= ev_lo_in && ev_hi <= ev_hi_in);
        assert(ev_lo < ev_hi);
        /* Strictly full-page aligned */
        assert((ev_lo & (psz - 1u)) == 0u);
        assert((ev_hi & (psz - 1u)) == 0u);
        /* Disjoint from EVERY global shared tensor! */
        for (size_t g = 0u; g < 2u; ++g) {
            uintptr_t glo = globals[g];
            uintptr_t ghi = glo + glens[g];
            assert(ev_hi <= glo || ev_lo >= ghi);
        }
    }

    return 0;
}
