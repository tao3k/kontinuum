/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC_FLAGS: -Icsrc/include --bounds-check --signed-overflow-check --unsigned-overflow-check
 * CBMC_MUTANTS: MUTANT_WIN_EXCEED_MAXBUF MUTANT_WIN_UNALIGNED_STRIDE MUTANT_WIN_ALLOW_STRADDLE_OOB MUTANT_SUBPAGE_TRUNCATE_END MUTANT_SUBPAGE_SKIP_MAXBUF MUTANT_Q2_WRONG_BLOCK_SIZE MUTANT_Q2_PACK_SHIFT_CORRUPT MUTANT_Q2_NIBBLE_OOB
 *
 * Bit-Accurate C11 Verification Harness (`epistemic-mmu-metal-window-codec-c11`):
 * Directly `#include`s production `kont_metal_mmap_window.h` & `kont_emmu_q2_codec.h`
 * and proves:
 *   1. `kont_metal_window_stride` is strictly OS-page-aligned and `<= max_buf_len`.
 *   2. `kont_metal_window_resolve` never returns an out-of-bounds window relative offset
 *      and cleanly flags window-straddling tensors for sub-page NoCopy wrapping.
 *   3. `kont_metal_subpage_nocopy_bounds` guarantees `page_lo % page == 0`,
 *      `page_len % page == 0`, `page_len <= max_buf_len`, and full tensor coverage.
 *   4. `kont_emmu_q2_0_bytes` is strictly `< kont_emmu_q4_0_bytes` (`1.80x` ratio).
 *   5. `kont_emmu_q2_pack4 / unpack_lane` is a lossless bijection across all 4 lanes.
 *   6. `kont_emmu_q2_sym_to_q4_nibble` always emits valid Q4_0 nibbles in `[0..15]`.
 */

#include <assert.h>
#include <stdint.h>

#include "../../../../csrc/include/kont_metal_mmap_window.h"
#include "../../../../csrc/include/kont_emmu_q2_codec.h"

extern uint64_t nondet_u64(void);
extern uint32_t nondet_u32(void);
extern uint8_t  nondet_u8(void);

int main(void) {
    /* 1. Window stride & count safety across dynamic OS page sizes (4 KiB / 16 KiB) */
    uint32_t shift = nondet_u32();
    __CPROVER_assume(shift == 12u || shift == 14u);
    uint64_t page = UINT64_C(1) << shift;

    uint32_t max_buf_pages = nondet_u32();
    __CPROVER_assume(max_buf_pages == 8u || max_buf_pages == 16u || max_buf_pages == 32u);
    uint64_t max_buf = (uint64_t)max_buf_pages * page;
    uint64_t stride = kont_metal_window_stride(max_buf, page);
    assert(stride > 0u);
    assert(stride <= max_buf);
    assert((stride % page) == 0u);

    /* 2. Window resolution never overflows window boundary */
    uint32_t mmap_pages = nondet_u32();
    __CPROVER_assume(mmap_pages >= 1u && mmap_pages <= 64u);
    uint64_t mmap_sz = (uint64_t)mmap_pages * page;
    uint32_t n_win = kont_metal_window_count(mmap_sz, stride);
    assert(n_win >= 1u && n_win <= KONT_METAL_MMAP_MAX_WINDOWS);

    uint64_t off = (uint64_t)nondet_u32();
    uint64_t len = (uint64_t)nondet_u32();
    __CPROVER_assume(off < mmap_sz && len > 0u && len <= mmap_sz - off);
    uint32_t widx = 0u;
    uint64_t rel  = 0u;
    uint32_t rc = kont_metal_window_resolve(off, len, mmap_sz, stride, n_win, &widx, &rel);
    if (rc == KONT_METAL_WIN_HIT) {
        assert(widx < n_win);
        uint64_t w_start = (uint64_t)widx * stride;
        uint64_t w_end   = (w_start + stride > mmap_sz) ? mmap_sz : (w_start + stride);
        assert(rel == off - w_start);
        assert(rel + len <= (w_end - w_start));
    }

    /* 3. Sub-page downward-rounded NoCopy bounds cover unaligned/straddling tensor */
    uint64_t ptr_addr = (uint64_t)nondet_u32();
    uint64_t tlen     = (uint64_t)nondet_u32();
    __CPROVER_assume(tlen > 0u && tlen <= max_buf + page);
    uint64_t plo = 0u, plen = 0u, sub = 0u;
    int sok = kont_metal_subpage_nocopy_bounds(ptr_addr, tlen, page, max_buf, &plo, &plen, &sub);
    if (sok) {
        assert((plo % page) == 0u);
        assert((plen % page) == 0u);
        assert(plen <= max_buf);
        assert(plo <= ptr_addr);
        assert(sub == ptr_addr - plo);
        assert(sub + tlen <= plen);
        assert((sub & 3u) == 0u);
    }

    /* 4. Dual-tier Q2_0_EMMU compression ratio & overflow safety */
    uint64_t nblk = nondet_u64();
    __CPROVER_assume(nblk >= 1u && nblk <= (UINT64_C(1) << 28));
    uint64_t b4 = kont_emmu_q4_0_bytes(nblk);
    uint64_t b2 = kont_emmu_q2_0_bytes(nblk);
    assert(b2 < b4);
    assert(5u * b4 == 9u * b2);

    /* 5. Lossless 2-bit pack/unpack bijection across all 4 lanes */
    uint8_t a = nondet_u8() & 3u;
    uint8_t b = nondet_u8() & 3u;
    uint8_t c = nondet_u8() & 3u;
    uint8_t d = nondet_u8() & 3u;
    uint8_t pk = kont_emmu_q2_pack4(a, b, c, d);
    assert(kont_emmu_q2_unpack_lane(pk, 0u) == a);
    assert(kont_emmu_q2_unpack_lane(pk, 1u) == b);
    assert(kont_emmu_q2_unpack_lane(pk, 2u) == c);
    assert(kont_emmu_q2_unpack_lane(pk, 3u) == d);

    /* 6. Q2 -> Q4_0 LUT strictly preserves valid nibble bounds [0..15] */
    uint8_t sym = nondet_u8() & 3u;
    uint8_t nib = kont_emmu_q2_sym_to_q4_nibble(sym);
    assert(nib <= 15u);

    return 0;
}
