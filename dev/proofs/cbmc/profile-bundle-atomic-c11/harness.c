/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bit-Accurate C11 Verification Harness:
 *   Unified Atomic Profile Bundle & 64-Byte Runtime Policy Validator
 *   (`csrc/core/profile_bundle.c` + `csrc/core/profile_dispatch.c`).
 *
 *   Directly `#include`s production `profile_dispatch.c` and `profile_bundle.c`:
 *     - Fixed 64-byte ABI size of `kont_runtime_policy_t`.
 *     - Fail-closed Band-5 monotonic `Audit0ULP` custody (`floor_0ulp=1 => require_0ulp=1`).
 *     - Watermark monotonicity (`50 <= soft < hard < crit <= 100`) & bounded knobs.
 *     - Canonical FNV-64 tamper-evident policy & unified bundle digest verification.
 *
 * CBMC_FLAGS: --bounds-check --pointer-check --signed-overflow-check --div-by-zero-check
 * CBMC_MUTANTS: MUTANT_BUNDLE_ALLOW_0ULP_DOWNGRADE MUTANT_BUNDLE_ACCEPT_FORGED_DIGEST
 */

#include <assert.h>
#include <stdint.h>
#include <string.h>

#include "kont_profile_bundle.h"
#include "profile_dispatch.c"
#include "profile_bundle.c"

extern uint8_t nondet_uint8(void);

static void init_valid_bundle(kont_profile_bundle_t *b, uint32_t spec_w,
                              uint32_t soft_p, uint32_t hard_p, uint32_t crit_p,
                              uint8_t req0, uint32_t gen) {
    memset(b, 0, sizeof(*b));
    b->magic        = KONT_PBUNDLE_MAGIC;
    b->version      = KONT_PBUNDLE_VERSION;
    b->generation   = gen;
    b->require_0ulp = req0;
    b->has_kdt      = 1u;

    b->kdt_snapshot.magic          = KONT_KDT_MAGIC;
    b->kdt_snapshot.version        = KONT_KDT_VERSION;
    b->kdt_snapshot.rule_count     = 1u;
    b->kdt_snapshot.max_sram_bytes = 32768u;
    b->kdt_snapshot.generation     = gen;
    b->kdt_snapshot.require_0ulp   = req0;
    b->kdt_snapshot.rules[0] = (kont_kernel_dispatch_rule_t){
        KONT_KOP_ANY, KONT_KDTYPE_ANY, KONT_KREGIME_ANY, 1u, 0u,
        1u, 65536u, 1u, 1048576u, 2048u, KONT_KSLOT_GENESIS_0ULP
    };
    b->kdt_snapshot.digest_fnv64 = kont_kernel_dispatch_digest_fnv64(&b->kdt_snapshot);

    b->policy.ssm_ring_max_rows    = 8u;
    b->policy.spine_slot_cap       = 12u;
    b->policy.kv_dtype             = 2u;
    b->policy.ssm_dtype            = 0u;
    b->policy.spec_window          = spec_w;
    b->policy.prefill_chunk_tokens = 512u;
    b->policy.max_unified_mb       = 4096u;
    b->policy.soft_pct             = soft_p;
    b->policy.hard_pct             = hard_p;
    b->policy.crit_pct             = crit_p;
    b->policy.rolling_cold_layers  = 0u;
    b->policy.policy_flags         = KONT_RPOLICY_FLAG_REQUIRE_POO |
                                     KONT_RPOLICY_FLAG_PREEMPT_ON_HARD |
                                     (req0 ? KONT_RPOLICY_FLAG_REQUIRE_0ULP : 0u);
    b->policy.pool_workers         = 4u;
    b->policy.kv_slice_slabs       = 192u;
    b->policy.digest_fnv64         = kont_runtime_policy_digest_fnv64(&b->policy);

    b->wbt_digest_fnv64    = 0x1111222233334444ULL;
    b->plan_digest_fnv64   = 0x5555666677778888ULL;
    b->kdt_digest_fnv64    = b->kdt_snapshot.digest_fnv64;
    b->policy_digest_fnv64 = b->policy.digest_fnv64;
    b->bundle_digest_fnv64 = kont_profile_bundle_digest_fnv64(
        b->wbt_digest_fnv64, b->plan_digest_fnv64,
        b->kdt_digest_fnv64, b->policy_digest_fnv64, b->require_0ulp);
}

int main(void) {
    assert(sizeof(kont_runtime_policy_t) == 64u);

    /* 1. Concrete representative profiles under Audit0ULP=1 (fast FNV-64 SAT) */
    uint8_t prof_sel = nondet_uint8();
    __CPROVER_assume(prof_sel < 3u);
    uint32_t spec_w = (prof_sel == 0u) ? 0u : ((prof_sel == 1u) ? 4u : 16u);
    uint32_t soft_p = (prof_sel == 0u) ? 75u : 80u;
    uint32_t hard_p = (prof_sel == 0u) ? 90u : 92u;
    uint32_t crit_p = (prof_sel == 0u) ? 96u : 98u;

    kont_profile_bundle_t b1;
    init_valid_bundle(&b1, spec_w, soft_p, hard_p, crit_p, 1u, 1u);
    assert(b1.bundle_digest_fnv64 != 0ULL);
    assert(kont_profile_bundle_validate(&b1, 1u) == 1);

    /* 2. Band-5 monotonic Audit0ULP floor: active floor=1 MUST reject require_0ulp=0 bundle */
    kont_profile_bundle_t b_down;
    init_valid_bundle(&b_down, spec_w, soft_p, hard_p, crit_p, 0u, 2u);
    assert(kont_profile_bundle_validate(&b_down, 0u) == 1);
    assert(kont_profile_bundle_validate(&b_down, 1u) == 0);

    /* 3. Policy flag downgrade (require_0ulp=1 without policy 0ULP bit) MUST be rejected */
    kont_profile_bundle_t b_flag = b1;
    b_flag.policy.policy_flags &= ~KONT_RPOLICY_FLAG_REQUIRE_0ULP;
    b_flag.policy.digest_fnv64 = kont_runtime_policy_digest_fnv64(&b_flag.policy);
    b_flag.policy_digest_fnv64 = b_flag.policy.digest_fnv64;
    b_flag.bundle_digest_fnv64 = kont_profile_bundle_digest_fnv64(
        b_flag.wbt_digest_fnv64, b_flag.plan_digest_fnv64,
        b_flag.kdt_digest_fnv64, b_flag.policy_digest_fnv64, 1u);
    assert(kont_profile_bundle_validate(&b_flag, 1u) == 0);

    /* 4. Forged bundle digest OR forged policy digest MUST be rejected fail-closed */
    kont_profile_bundle_t b_tamper = b1;
    b_tamper.bundle_digest_fnv64 ^= 1ULL;
    assert(kont_profile_bundle_validate(&b_tamper, 1u) == 0);

    kont_profile_bundle_t b_ptamper = b1;
    b_ptamper.policy.digest_fnv64 ^= 1ULL;
    assert(kont_runtime_policy_validate(&b_ptamper.policy, 1u) == 0);

    /* 5. Non-monotonic watermarks MUST be rejected fail-closed */
    kont_profile_bundle_t b_wm = b1;
    b_wm.policy.soft_pct = 95u;
    b_wm.policy.hard_pct = 92u;
    b_wm.policy.digest_fnv64 = kont_runtime_policy_digest_fnv64(&b_wm.policy);
    assert(kont_runtime_policy_validate(&b_wm.policy, 1u) == 0);

    return 0;
}
