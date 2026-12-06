/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC C11 Bounded Model Checking Harness directly `#include`-ing
 * `csrc/include/kont_emmu_packstore.h` (`REQ-EMMU-12`):
 *   - Clean build verifies all 4 Pack-Store safety contracts hold for all
 *     unconstrained inputs (`rc=0`).
 *   - 8 adversarial red-team mutants MUST each be caught (`rc=10`).
 */

#include <assert.h>
#include <stdint.h>
#include "kont_emmu_packstore.h"

uint32_t nondet_u32(void);
uint64_t nondet_u64(void);

int main(void) {
    /* 1. Restore admission: DRed retraction, cross-tenant, CRC, seam, CoW parent */
    uint32_t entry_state   = nondet_u32() & 3u;
    uint32_t entry_domain  = nondet_u32();
    uint32_t req_domain    = nondet_u32();
    uint32_t spine_matched = nondet_u32() & 1u;
    uint32_t crc_ok        = nondet_u32() & 1u;
    uint32_t seam_ok       = nondet_u32() & 1u;
    uint32_t cow_cnt       = nondet_u32();
    uint32_t parent_ok     = nondet_u32() & 1u;

    int r_adm = kont_emmu_pack_restore_admitted(entry_state, entry_domain,
                                                req_domain, spine_matched,
                                                crc_ok, seam_ok, cow_cnt, parent_ok);
    if (r_adm) {
        assert(entry_state == KONT_EMMU_PACK_STATE_LIVE);
        assert(entry_state != KONT_EMMU_PACK_STATE_RETRACTED);
        assert(req_domain != 0u);
        assert(entry_domain == req_domain);
        assert(spine_matched != 0u);
        assert(crc_ok != 0u);
        assert(seam_ok != 0u);
        if (cow_cnt > 0u) assert(parent_ok != 0u);
    }

    /* 2. Tenant-scoped exact head-blob deduplication */
    uint32_t blob_domain = nondet_u32();
    uint32_t d_req_dom   = nondet_u32();
    uint32_t blob_tier   = nondet_u32();
    uint32_t req_tier    = nondet_u32();
    uint64_t blob_hash   = nondet_u64();
    uint64_t req_hash    = nondet_u64();
    uint32_t exact_bytes = nondet_u32() & 1u;

    int d_adm = kont_emmu_pack_dedup_admitted(blob_domain, d_req_dom,
                                              blob_tier, req_tier,
                                              blob_hash, req_hash, exact_bytes);
    if (d_adm) {
        assert(d_req_dom != 0u);
        assert(blob_domain == d_req_dom);
        assert(blob_tier == req_tier);
        assert(blob_hash != 0u && blob_hash == req_hash);
        assert(exact_bytes != 0u);
    }

    /* 3. Write-once publish immutability */
    uint32_t put_dom      = nondet_u32();
    uint32_t already_live = nondet_u32() & 1u;
    uint32_t put_seam     = nondet_u32() & 1u;
    int p_adm = kont_emmu_pack_put_admitted(put_dom, already_live, put_seam);
    if (p_adm) {
        assert(put_dom != 0u);
        assert(already_live == 0u);
        assert(put_seam != 0u);
    }

    /* 4. Generational compaction live-preservation & tombstone elimination */
    uint32_t old_gen     = nondet_u32() & 0xFFFFu;
    uint32_t new_gen     = nondet_u32() & 0x1FFFFu;
    uint32_t live_before = nondet_u32() & 0xFFFFu;
    uint32_t live_after  = nondet_u32() & 0xFFFFu;
    uint32_t ret_after   = nondet_u32() & 0xFFFFu;
    uint32_t rename_ok   = nondet_u32() & 1u;
    int c_adm = kont_emmu_pack_compact_admitted(old_gen, new_gen, live_before,
                                                live_after, ret_after, rename_ok);
    if (c_adm) {
        assert(new_gen == old_gen + 1u);
        assert(live_after == live_before);
        assert(ret_after == 0u);
        assert(rename_ok != 0u);
    }

    return 0;
}
