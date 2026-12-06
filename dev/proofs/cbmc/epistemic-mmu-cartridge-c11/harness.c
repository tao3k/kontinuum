/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC 6.11.0 `--z3` Bounded Model-Checking Harness for EMMU Tier-3 Zero-Copy
 * Epistemic Cartridge & ARM64 NEON Stratified Head Codec (`REQ-EMMU-8..9`).
 * Directly `#include`s production `csrc/include/kont_emmu_cartridge.h` (zero
 * shadow struct copies, `REQ-TRAP-2`).
 *
 * Mutants (all 8 MUST fail closed with rc=10):
 *   MUTANT_CART_SKIP_MAGIC, MUTANT_CART_SKIP_CRC, MUTANT_CART_CROSS_TENANT,
 *   MUTANT_CART_SKIP_SPINE, MUTANT_CART_DROP_CONV1D_SEAM,
 *   MUTANT_CART_COW_PARENT_MISMATCH, MUTANT_NEON_SKIP_CAP_CHECK,
 *   MUTANT_NEON_MUTATE_PARENT
 */

#include <assert.h>
#include <stdint.h>
#include "kont_emmu_cartridge.h"

extern uint32_t nondet_uint32(void);
extern size_t nondet_size(void);

int main(void) {
    /* 1. Cartridge restore admission safety (`REQ-EMMU-8`) */
    uint32_t magic_ok   = nondet_uint32() & 1u;
    uint32_t crc_ok     = nondet_uint32() & 1u;
    uint32_t cart_dom   = nondet_uint32() % 4u;
    uint32_t req_dom    = nondet_uint32() % 4u;
    uint32_t spine_ok   = nondet_uint32() & 1u;
    uint32_t seam_ok    = nondet_uint32() & 1u;
    uint32_t cow_cnt    = nondet_uint32() % 512u;
    uint32_t parent_ok  = nondet_uint32() & 1u;

    int adm = kont_emmu_cart_restore_admitted(
        magic_ok, crc_ok, cart_dom, req_dom, spine_ok, seam_ok, cow_cnt, parent_ok);
    if (adm) {
        assert(magic_ok == 1u);
        assert(crc_ok == 1u);
        assert(req_dom > 0u);
        assert(cart_dom == req_dom);
        assert(spine_ok == 1u);
        assert(seam_ok == 1u);
        assert(cow_cnt == 0u || parent_ok == 1u);
    }

    /* 2. 4 KiB mmap page alignment monotonicity */
    size_t raw = nondet_size() % 1000000u;
    size_t aligned = kont_emmu_cart_align4096(raw);
    assert(aligned >= raw);
    assert((aligned % 4096u) == 0u);

    /* 3. NEON stratified codec output capacity & read-only parent guard (`REQ-EMMU-9`) */
    size_t req_bytes = nondet_size() % 65536u;
    size_t out_cap   = nondet_size() % 65536u;
    uint32_t parent_ro = nondet_uint32() & 1u;
    int pack_ok = kont_emmu_neon_pack_admitted(req_bytes, out_cap, parent_ro);
    if (pack_ok) {
        assert(parent_ro == 1u);
        assert(req_bytes <= out_cap);
    }
    return 0;
}
