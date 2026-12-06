/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC `--z3` bounded model-checking harness for Round 20 (`M16a` + `M16b`):
 *   - `M16a`: `O(N log N)` doubly-linked-list + lazy-versioned binary min-heap BPE
 *     encoder with exact leftmost tie-breaking, `<= 3*(n-1)` zero-realloc heap bound,
 *     and `O(1)` lock-free 256-byte vocab cache freshness.
 *   - `M16b`: Wait-free `16 KiB` SPSC parallel batch BPE tokenization with
 *     overflow-safe packed UTF-8 slice validation.
 *
 * Negative mutants (`8/8`, all must FAIL with rc=10):
 *   1. MUTANT_M16_BREAK_TIE_RIGHTMOST
 *   2. MUTANT_M16_COMPARE_POS_BEFORE_RANK
 *   3. MUTANT_M16_IGNORE_LEFT_VER
 *   4. MUTANT_M16_IGNORE_RIGHT_VER
 *   5. MUTANT_M16_IGNORE_LINK_NEXT
 *   6. MUTANT_M16_ACCEPT_STALE_BYTE_CACHE
 *   7. MUTANT_M16_UNDERPROVISION_HEAP_CAP
 *   8. MUTANT_M16_SPAN_WRAP_OVERFLOW
 */

#include <assert.h>
#include <stdint.h>

#include "../../../../csrc/include/kont_hotpath_kernels.h"

extern uint32_t nondet_u32(void);
extern int32_t  nondet_s32(void);
extern uint64_t nondet_u64(void);

int main(void) {
    /* 1. Strict total order & leftmost tie-breaking (`(rank asc, pos asc)`). */
    uint32_t ra = nondet_u32();
    uint32_t pa = nondet_u32();
    uint32_t rb = nondet_u32();
    uint32_t pb = nondet_u32();

    assert(kont_m16_bpe_heap_entry_better(ra, pa, ra, pa) == 0);
    if (ra == rb && pa < pb) {
        assert(kont_m16_bpe_heap_entry_better(ra, pa, rb, pb) == 1);
        assert(kont_m16_bpe_heap_entry_better(rb, pb, ra, pa) == 0);
    }
    if (ra < rb && pa > pb) {
        assert(kont_m16_bpe_heap_entry_better(ra, pa, rb, pb) == 1);
        assert(kont_m16_bpe_heap_entry_better(rb, pb, ra, pa) == 0);
    }

    /* 2. Lazy-version staleness guard rejects stale left, stale right, or broken link. */
    uint32_t vl = nondet_u32();
    uint32_t vr = nondet_u32();
    int32_t  rn = nondet_s32();
    if (rn >= 0 && rn < 1000000 && vl < 0xFFFFFFFEu && vr < 0xFFFFFFFEu) {
        assert(kont_m16_bpe_pair_live(vl, vl, rn, rn, vr, vr) == 1);
        assert(kont_m16_bpe_pair_live(vl + 1u, vl, rn, rn, vr, vr) == 0);
        assert(kont_m16_bpe_pair_live(vl, vl, rn, rn, vr + 1u, vr) == 0);
        assert(kont_m16_bpe_pair_live(vl, vl, rn + 1, rn, vr, vr) == 0);
        assert(kont_m16_bpe_pair_live(vl, vl, -1, -1, vr, vr) == 0);
    }

    /* 3. O(1) 256-byte vocab cache freshness guard. */
    uint32_t ready_n = nondet_u32();
    uint32_t tok_n   = nondet_u32();
    if (ready_n == 0u || ready_n != tok_n) {
        assert(kont_m16_bpe_byte_cache_fresh(ready_n, tok_n) == 0);
    } else {
        assert(kont_m16_bpe_byte_cache_fresh(ready_n, tok_n) == 1);
    }

    /* 4. Tight `3 * (n - 1)` heap capacity sufficiency guard. */
    uint32_t n = nondet_u32();
    if (n >= 3u && n <= 100000u) {
        uint32_t max_pushes = 3u * (n - 1u);
        assert(kont_m16_bpe_heap_cap_sufficient(n, max_pushes) == 1);
        assert(kont_m16_bpe_heap_cap_sufficient(n, n) == 0);
    }

    /* 5. M16b overflow-safe packed UTF-8 span bounds guard (must reject uint64 wrap!). */
    uint64_t off     = nondet_u64();
    uint64_t len     = nondet_u64();
    uint64_t buf_len = nondet_u64();
    if (kont_m16_bpe_batch_span_valid(off, len, buf_len)) {
        assert(off <= buf_len);
        assert(len <= buf_len - off);
        assert(off + len >= off); /* zero wrap-around */
        assert(off + len <= buf_len);
    }
    /* Explicit wrap-around witness: off = 2^64 - 8, len = 16 -> off + len wraps to 8 <= 64! */
    assert(kont_m16_bpe_batch_span_valid(UINT64_MAX - 7ULL, 16ULL, 64ULL) == 0);

    return 0;
}
