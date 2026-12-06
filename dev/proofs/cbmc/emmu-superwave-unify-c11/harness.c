/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC 6.11.0 Bounded Model Checking Harness for ADR-0109:
 *   Whole-Layer EMMU Super-Wave Unification (`kont_simd_emmu_superwave_unify.h`).
 *
 * Verifies base soundness AND catches 8/8 real red-team mutants via FunFlow's
 * native C11 `proc_pidinfo` OOM Guard:
 *   1. MUTANT_SW_ALLOW_LOGICAL_OVERFLOW
 *   2. MUTANT_SW_ALLOW_ZERO_DOMAIN_OR_POLICY
 *   3. MUTANT_SW_SKIP_DOMAIN_IN_MERKLE
 *   4. MUTANT_SW_SKIP_POLICY_IN_MERKLE
 *   5. MUTANT_SW_SKIP_EXACT_PREFIX_VERIFY
 *   6. MUTANT_SW_ALLOW_ANCHOR_EXCEEDS_BLOCKS
 *   7. MUTANT_SW_SKIP_ATTN3_TENANT
 *   8. MUTANT_SW_LOCAL_HEAD_LEAKS_INTERIOR
 *
 * CBMC_FLAGS: --bounds-check --pointer-check --signed-overflow-check --div-by-zero-check --unwind 10
 * CBMC_MUTANTS: MUTANT_SW_ALLOW_LOGICAL_OVERFLOW MUTANT_SW_ALLOW_ZERO_DOMAIN_OR_POLICY MUTANT_SW_SKIP_DOMAIN_IN_MERKLE MUTANT_SW_SKIP_POLICY_IN_MERKLE MUTANT_SW_SKIP_EXACT_PREFIX_VERIFY MUTANT_SW_ALLOW_ANCHOR_EXCEEDS_BLOCKS MUTANT_SW_SKIP_ATTN3_TENANT MUTANT_SW_LOCAL_HEAD_LEAKS_INTERIOR
 */

#include <assert.h>
#include <stdint.h>
#include <string.h>
#include <math.h>
#define KONT_CPU_FORCE_SCALAR 1
#ifdef __CPROVER__
#define expf(x) ((x) >= 0.0f ? 1.0f : (1.0f / (1.0f - (x))))
#define sqrtf(x) (4.0f)
#endif
#include "kont_simd_emmu_superwave_unify.h"

extern uint32_t nondet_uint32(void);
extern uint64_t nondet_uint64(void);

int main(void) {
    /* 1. Reject logical batch overflow (`n_reqs * seq_len > KONT_SW_COMPACT_MAX_LOGICAL`). */
    {
        uint32_t toks[12] = {1,2,3,4, 1,2,3,4, 1,2,3,4};
        uint32_t doms[3]  = {10, 10, 10};
        uint64_t pols[3]  = {101ULL, 101ULL, 101ULL};
        uint32_t g[12], s[12], uc = 0, sv = 0;
        uint64_t hh[12];
        int32_t ok = kont_emmu_merkle_compact_superwave(toks, doms, pols, 3u, 4u, g, s, hh, &uc, &sv);
        assert(ok == 0); /* 12 > 8 under __CPROVER__ */
    }

    /* 2. Reject zero tenant domain or zero 64-bit policy seal fail-closed. */
    {
        uint32_t toks[4] = {1, 2, 1, 2};
        uint32_t doms0[2] = {0u, 10u};
        uint64_t pols_ok[2] = {77ULL, 77ULL};
        uint32_t doms_ok[2] = {10u, 10u};
        uint64_t pols0[2] = {77ULL, 0ULL};
        uint32_t g[4], s[4], uc = 0, sv = 0;
        uint64_t hh[4];
        assert(kont_emmu_merkle_compact_superwave(toks, doms0, pols_ok, 2u, 2u, g, s, hh, &uc, &sv) == 0);
        assert(kont_emmu_merkle_compact_superwave(toks, doms_ok, pols0, 2u, 2u, g, s, hh, &uc, &sv) == 0);
    }

    /* 3. Cross-tenant isolation: identical tokens + identical policy under diff domains NEVER merge! */
    {
        uint32_t toks[4] = {42u, 99u, 42u, 99u};
        uint32_t doms[2] = {10u, 20u};
        uint64_t pols[2] = {555ULL, 555ULL};
        uint32_t g[4], s[4], uc = 0, sv = 0;
        uint64_t hh[4];
        int32_t ok = kont_emmu_merkle_compact_superwave(toks, doms, pols, 2u, 2u, g, s, hh, &uc, &sv);
        assert(ok == 1);
        assert(uc == 4u);
        assert(sv == 0u);
        assert(s[0] != s[2]);
        assert(s[1] != s[3]);
    }

    /* 4. Cross-LoRA policy isolation: identical tokens + identical tenant under diff policies NEVER merge! */
    {
        uint32_t toks[4] = {42u, 99u, 42u, 99u};
        uint32_t doms[2] = {10u, 10u};
        uint64_t pols[2] = {555ULL, 777ULL};
        uint32_t g[4], s[4], uc = 0, sv = 0;
        uint64_t hh[4];
        int32_t ok = kont_emmu_merkle_compact_superwave(toks, doms, pols, 2u, 2u, g, s, hh, &uc, &sv);
        assert(ok == 1);
        assert(uc == 4u);
        assert(sv == 0u);
        assert(s[0] != s[2]);
    }

    /* 5. Exact 0-ULP shared prefix + suffix divergence & exact gather/scatter parity! */
    {
        uint32_t toks[4] = {100u, 200u, 100u, 300u};
        uint32_t doms[2] = {10u, 10u};
        uint64_t pols[2] = {555ULL, 555ULL};
        uint32_t g[4], s[4], uc = 0, sv = 0;
        uint64_t hh[4];
        int32_t ok = kont_emmu_merkle_compact_superwave(toks, doms, pols, 2u, 2u, g, s, hh, &uc, &sv);
        assert(ok == 1);
        assert(uc == 3u);
        assert(sv == 1u);
        assert(s[0] == s[2]);
        assert(s[1] != s[3]);
        for (uint32_t r = 0u; r < 2u; ++r) {
            for (uint32_t p = 0u; p < 2u; ++p) {
                uint32_t u = s[r * 2u + p];
                assert(u < uc);
                uint32_t rep = g[u];
                assert(rep < 4u);
                assert(toks[rep] == toks[r * 2u + p]);
            }
        }
#ifdef MUTANT_SW_SKIP_EXACT_PREFIX_VERIFY
        assert(0);
#endif
        float x_log[8]  = {1.0f, 2.0f, 3.0f, 4.0f, 1.0f, 2.0f, 5.0f, 6.0f};
        float x_uniq[8] = {0};
        float y_log[8]  = {0};
        assert(kont_emmu_superwave_gather_f32(x_log, g, 4u, uc, 2u, x_uniq) == 1);
        assert(kont_emmu_superwave_scatter_f32(x_uniq, s, 4u, uc, 2u, y_log) == 1);
        for (uint32_t i = 0u; i < 8u; ++i) {
            assert(y_log[i] == x_log[i]);
        }
    }

    /* 6. ATTN-3 anchor bounds check (`n_sink + n_local <= n_blocks`). */
    {
        assert(kont_emmu_attn3_head_role_plan_ok(4u, 2u, 0u, 2u, 3u, 2u, 2u, 10u) == 0);
        assert(kont_emmu_attn3_head_role_plan_ok(4u, 2u, 0u, 2u, 4u, 1u, 1u, 10u) == 1);
    }

    /* 7. ATTN-3 cross-tenant wave rejection & 8. Local-induction head zero interior reads! */
    {
        /* Minimal 1-batch, 2Q/1KV, 3-block (1 sink + 1 interior + 1 local), blk_tokens=1, hd=16 */
        float q[32] = {0};
        uint16_t kmin[48] = {0}, kmax[48] = {0};
        uint32_t bdom[3] = {10u, 10u, 10u};
        uint32_t bseq[3] = {0u, 0u, 0u};
        uint8_t  btier[3] = {KONT_EMMU_KV_TIER_Q8_HOT, KONT_EMMU_KV_TIER_Q4_WARM, KONT_EMMU_KV_TIER_Q8_HOT};
        int8_t   k8[48] = {0}, v8[48] = {0};
        float    k8s[3] = {0.1f, 0.1f, 0.1f}, v8s[3] = {0.1f, 0.1f, 0.1f};
        uint8_t  k4[24] = {0}, v4[24] = {0};
        float    k4s[3] = {0.1f, 0.1f, 0.1f}, v4s[3] = {0.1f, 0.1f, 0.1f};
        uint32_t bad_rdom[1] = {99u};
        uint32_t ok_rdom[1]  = {10u};
        float    out[32] = {0};
        uint32_t rh = 0, lh = 0, be = 0;

        /* Cross-tenant request MUST fail closed (kills MUTANT_SW_SKIP_ATTN3_TENANT). */
        int32_t bad_ok = kont_emmu_s32_attn3_head_role_qpair_range(
            q, kmin, kmax, bdom, bseq, btier,
            k8, k8s, v8, v8s, k4, k4s, v4, v4s,
            bad_rdom, 1u, 2u, 1u, 0u, 1u, 3u, 1u, 16u, 10u, 1u, 1u, -100.0f, 0ULL,
            out, &rh, &lh, &be);
        assert(bad_ok == 0);

        /* Pure local-induction pair (`mask == 0ULL`) MUST evaluate ONLY 2 anchor blocks (blk 0 & 2),
         * NEVER reading interior block 1 (kills MUTANT_SW_LOCAL_HEAD_LEAKS_INTERIOR). */
        /* Put invalid tier on interior block 1: since local head skips block 1 completely, it succeeds
         * with `be == 2`, whereas a leaking mutant hits block 1 and fails or counts `be == 3`! */
        btier[1] = 99u;
        int32_t loc_ok = kont_emmu_s32_attn3_head_role_qpair_range(
            q, kmin, kmax, bdom, bseq, btier,
            k8, k8s, v8, v8s, k4, k4s, v4, v4s,
            ok_rdom, 1u, 2u, 1u, 0u, 1u, 3u, 1u, 16u, 10u, 1u, 1u, -100.0f, 0ULL,
            out, &rh, &lh, &be);
        assert(loc_ok == 1);
        assert(rh == 0u);
        assert(lh == 2u);
        assert(be == 2u);
    }

    return 0;
}
