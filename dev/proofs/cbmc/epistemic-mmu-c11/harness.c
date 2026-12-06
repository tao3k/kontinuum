/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC 6.11.0 `--z3` Bounded Model-Checking Harness for EMMU (Epistemic MMU) v1
 * (`dev/proofs/cbmc/epistemic-mmu-c11/harness.c`, REQ-EMMU-1..5 & REQ-TRAP-2):
 *   Directly `#include`s production header `csrc/include/kont_emmu.h`
 *   (ZERO shadow struct copies — single source of truth!).
 *
 * 12 Adversarial Negative Mutants (every single mutant MUST exit rc=10):
 *   1. MUTANT_EMMU_UNIFIED_HASH_CASCADE
 *   2. MUTANT_EMMU_SIBLING_CROSS_ATTN_LEAK
 *   3. MUTANT_EMMU_MIXED_128B_FALSE_SHARING
 *   4. MUTANT_EMMU_RAW_GPU_PTR_IN_CONT
 *   5. MUTANT_EMMU_TRUNCATED_32B_SUPER32
 *   6. MUTANT_EMMU_96MB_FULL_WY_MATRIX
 *   7. MUTANT_EMMU_SKIP_CONV1D_SEAM
 *   8. MUTANT_EMMU_UNBOUNDED_SLOW_HEAD_REUSE
 *   9. MUTANT_EMMU_EXPONENTIAL_GDN_FORK
 *  10. MUTANT_EMMU_LOSSY_FILTER_FALSE_HIT
 *  11. MUTANT_EMMU_SKIP_ABA_OR_TENANT_CHECK
 *  12. MUTANT_EMMU_UNVERIFIED_OR_LEAKY_ESCAPE
 */

#include "../../../../csrc/include/kont_emmu.h"
#include <assert.h>

extern uint32_t nondet_u32(void);
extern uint64_t nondet_u64(void);

int main(void) {
    /* 1. REQ-EMMU-1: Split-Merkle & Scoped Sibling Isolation */
    uint32_t sep = nondet_u32(), hit = nondet_u32(), leak = nondet_u32();
    if (kont_emmu_split_merkle_admitted(sep, hit, leak)) {
        assert(sep != 0u && hit != 0u && leak == 0u);
    }
    assert(kont_emmu_split_merkle_admitted(1u, 1u, 0u) == 1);
    assert(kont_emmu_split_merkle_admitted(0u, 0u, 0u) == 0);
    assert(kont_emmu_split_merkle_admitted(1u, 1u, 1u) == 0);

    /* 2. REQ-EMMU-2: Dual-Plane 64B Disjoint 128B Apple Silicon L2 Lines */
    uint32_t rsz = nondet_u32(), csz = nondet_u32(), n = nondet_u32();
    uint32_t rawp = nondet_u32(), aba = nondet_u32(), s32 = nondet_u32();
    uint64_t ba = nondet_u64(), bb = nondet_u64();
    uint32_t i = nondet_u32(), j = nondet_u32();
    if (n <= 4096u && ba <= (1ULL << 40) && bb <= (1ULL << 40) && i < n && j < n &&
        kont_emmu_dual_plane_admitted(rsz, csz, ba, bb, n, rawp, aba, s32)) {
        assert(rsz == 64u && csz == 64u);
        assert(rawp == 0u && aba != 0u && s32 != 0u);
        assert(((ba + (uint64_t)i * 64u) >> 7u) != ((bb + (uint64_t)j * 64u) >> 7u));
    }
    assert(kont_emmu_dual_plane_admitted(64u, 64u, 0x10000u, 0x20000u, 256u, 0u, 1u, 1u) == 1);
    assert(kont_emmu_dual_plane_admitted(128u, 0u, 0x10000u, 0x10000u, 256u, 0u, 1u, 1u) == 0);
    assert(kont_emmu_dual_plane_admitted(64u, 64u, 0x10000u, 0x20000u, 256u, 1u, 1u, 1u) == 0);
    assert(kont_emmu_dual_plane_admitted(64u, 64u, 0x10000u, 0x20000u, 256u, 0u, 1u, 0u) == 0);

    /* 3. REQ-EMMU-3: GDN Spectral Contraction Gate & conv1d Seam */
    uint32_t opb = nondet_u32(), sf = nondet_u32(), rho = nondet_u32();
    uint32_t c1d = nondet_u32(), kl = nondet_u32();
    if (kont_emmu_gdn_reuse_admitted(opb, sf, rho, c1d, kl)) {
        assert(opb <= KONT_EMMU_MAX_OP_BYTES);
        assert(c1d != 0u && kl <= KONT_EMMU_MAX_KL_MILLI);
        assert(sf != 0u || rho <= KONT_EMMU_MAX_FAST_RHO_Q16);
    }
    assert(kont_emmu_gdn_reuse_admitted(6144u, 0u, 524u, 1u, 6u) == 1);
    assert(kont_emmu_gdn_reuse_admitted(98304000u, 0u, 524u, 1u, 6u) == 0);
    assert(kont_emmu_gdn_reuse_admitted(4096u, 0u, 524u, 0u, 6u) == 0);
    assert(kont_emmu_gdn_reuse_admitted(4096u, 0u, 40632u, 1u, 6u) == 0);

    /* 4. REQ-EMMU-4: Hybrid O(K) Stratification & Sound One-Sided DRed Filter */
    uint32_t kb = nondet_u32(), gs = nondet_u32(), ec = nondet_u32();
    uint32_t da = nondet_u32(), alive = nondet_u32();
    uint64_t dig = nondet_u64();
    if (kont_emmu_hybrid_coherence_admitted(kb, gs, ec, da, dig, alive)) {
        assert(kb >= 1u && kb <= KONT_EMMU_MAX_BRANCHES);
        assert(gs >= 1u && gs <= kb);
        assert(ec != 0u && da != 0u);
        if (dig == 0u) assert(alive != 0u);
    }
    assert(kont_emmu_hybrid_coherence_admitted(12u, 12u, 1u, 1u, 0u, 1u) == 1);
    assert(kont_emmu_hybrid_coherence_admitted(12u, 4096u, 1u, 1u, 0u, 1u) == 0);
    assert(kont_emmu_hybrid_coherence_admitted(12u, 12u, 1u, 1u, 0u, 0u) == 0);

    /* 5. ABA-Free & Weaver-Tenant-Isolated Virtual Capability Resume */
    uint32_t sg = nondet_u32(), cg = nondet_u32(), sd = nondet_u32(), cd = nondet_u32();
    if (kont_emmu_cap_resume_admitted(sg, cg, sd, cd, alive)) {
        assert(alive != 0u && sg != 0u && sg == cg && sd != 0u && sd == cd);
    }
    assert(kont_emmu_cap_resume_admitted(7u, 7u, 1u, 1u, 1u) == 1);
    assert(kont_emmu_cap_resume_admitted(8u, 7u, 1u, 1u, 1u) == 0);
    assert(kont_emmu_cap_resume_admitted(7u, 7u, 2u, 1u, 1u) == 0);

    /* 6. REQ-EMMU-5: Verified-Only Symbolic Escape & Zero Tier-1 Leak */
    uint32_t ph = nondet_u32(), ver = nondet_u32(), halt = nondet_u32();
    uint32_t rec = nondet_u32(), pin = nondet_u32();
    if (kont_emmu_symbolic_escape_admitted(ph, ver, halt, rec, pin)) {
        assert(ph == KONT_EMMU_PHASE_LIQUID && ver != 0u && halt != 0u && rec != 0u && pin == 0u);
    }
    assert(kont_emmu_symbolic_escape_admitted(KONT_EMMU_PHASE_LIQUID, 1u, 1u, 1u, 0u) == 1);
    assert(kont_emmu_symbolic_escape_admitted(KONT_EMMU_PHASE_LIQUID, 0u, 1u, 1u, 0u) == 0);
    assert(kont_emmu_symbolic_escape_admitted(KONT_EMMU_PHASE_LIQUID, 1u, 1u, 1u, 1u) == 0);

    return 0;
}
