/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC 6.11.0 `--z3` Bounded Model-Checking Harness for the EMMU (Epistemic MMU) × IDWR
 * Anti-Trap Defense Layer (`dev/proofs/cbmc/epistemic-mmu-anti-trap-c11/harness.c`,
 * REQ-TRAP-1..5):
 *   Directly `#include`s production header `csrc/include/kont_emmu.h`
 *   (ZERO shadow struct copies — single source of truth!).
 *
 * 10 Adversarial Negative Mutants (every single mutant MUST exit rc=10):
 *   1. MUTANT_TRAP_COUPLING_BREAKS_BASELINE
 *   2. MUTANT_TRAP_RUNAWAY_FEEDBACK_NO_BREAKER
 *   3. MUTANT_TRAP_QUARANTINED_LEVER_STILL_FIRES
 *   4. MUTANT_TRAP_SHADOW_HEADER_DRIFT
 *   5. MUTANT_TRAP_SYNTHETIC_ONLY_APPROX
 *   6. MUTANT_TRAP_MICROBENCH_ONLY_PROMOTION
 *   7. MUTANT_TRAP_PLAINTEXT_REGRESSION
 *   8. MUTANT_TRAP_FAT_CROSS_REPO_SEAM
 *   9. MUTANT_TRAP_MODULE_BLOAT_OVER_800L
 *  10. MUTANT_TRAP_AMDAHL_MICRO_BOTTLENECK
 */

#include "../../../../csrc/include/kont_emmu.h"
#include <assert.h>

extern uint32_t nondet_u32(void);

int main(void) {
    /* 1. REQ-TRAP-1a: Unilateral Degradability across ALL 8 subsets */
    for (uint32_t mask = 0u; mask < 8u; ++mask) {
        assert(kont_trap_baseline_exact_on_mask(mask) == 1);
    }

    /* 2. REQ-TRAP-1b: Monotonic Circuit Breaker caps rollbacks at 2 */
    kont_emmu_firewall_state_t st = {
        KONT_TRAP_LEVER_IDWR | KONT_TRAP_LEVER_GDN_APPROX | KONT_TRAP_LEVER_SYM_ESCAPE,
        0u, 0u, 0u, 1u, 1u, 6u, 3u
    };
    kont_trap_record_coupled_rollback(&st);
    assert(st.consecutive_rollbacks == 1u && st.quarantined == 0u);
    kont_trap_record_coupled_rollback(&st);
    assert(st.consecutive_rollbacks == 2u && st.quarantined == 1u && st.breaker_trips == 1u);
    assert((st.enabled_mask & (KONT_TRAP_LEVER_GDN_APPROX | KONT_TRAP_LEVER_SYM_ESCAPE)) == 0u);
    kont_trap_record_coupled_rollback(&st);
    assert(st.consecutive_rollbacks <= KONT_TRAP_MAX_ROLLBACKS);
    assert(kont_trap_optional_approx_allowed(&st) == 0);

    /* 3. REQ-TRAP-2 & REQ-TRAP-3: Verification Truth + Ablation Veto */
    kont_emmu_firewall_state_t ns;
    ns.enabled_mask = nondet_u32() & 7u;
    ns.consecutive_rollbacks = nondet_u32();
    ns.quarantined = nondet_u32() & 1u;
    ns.breaker_trips = nondet_u32();
    ns.prod_header_verified = nondet_u32() & 1u;
    ns.real_weight_calibrated = nondet_u32() & 1u;
    ns.empirical_kl_milli = nondet_u32();
    ns.top1_drop_milli = nondet_u32();

    uint32_t gain = nondet_u32(), acc = nondet_u32(), pt = nondet_u32();
    if (kont_trap_promotion_admitted(&ns, gain, acc, pt)) {
        assert(ns.quarantined == 0u);
        assert(ns.prod_header_verified == 1u);
        assert(ns.real_weight_calibrated == 1u);
        assert(ns.empirical_kl_milli <= KONT_TRAP_MAX_KL_MILLI);
        assert(ns.top1_drop_milli <= KONT_TRAP_MAX_TOP1_DROP);
        assert(gain >= KONT_TRAP_MIN_E2E_GAIN_PCT);
        assert(acc <= KONT_TRAP_MAX_ACC_DROP);
        assert(pt <= KONT_TRAP_MAX_PT_OVERHEAD);
    }

    kont_emmu_firewall_state_t good = { 7u, 0u, 0u, 0u, 1u, 1u, 6u, 4u };
    assert(kont_trap_promotion_admitted(&good, 28u, 2u, 1u) == 1);
    assert(kont_trap_promotion_admitted(&good, 2u, 2u, 1u) == 0);
    assert(kont_trap_promotion_admitted(&good, 28u, 2u, 18u) == 0);
    kont_emmu_firewall_state_t bad_hdr = good; bad_hdr.prod_header_verified = 0u;
    assert(kont_trap_optional_approx_allowed(&bad_hdr) == 0);
    kont_emmu_firewall_state_t bad_cal = good; bad_cal.real_weight_calibrated = 0u;
    assert(kont_trap_optional_approx_allowed(&bad_cal) == 0);

    /* 4. REQ-TRAP-4: Thin 6-Field Seam & < 800L Budget */
    uint32_t sf = nondet_u32(), expi = nondet_u32(), ml = nondet_u32();
    uint32_t ee = nondet_u32(), hw = nondet_u32();
    if (kont_trap_seam_and_budget_admitted(sf, expi, ml, ee, hw)) {
        assert(sf >= 1u && sf <= 6u && expi == 0u && ml < 800u && ee == 0u && hw == 0u);
    }
    assert(kont_trap_seam_and_budget_admitted(6u, 0u, 420u, 0u, 0u) == 1);
    assert(kont_trap_seam_and_budget_admitted(14u, 1u, 420u, 0u, 0u) == 0);
    assert(kont_trap_seam_and_budget_admitted(6u, 0u, 920u, 0u, 0u) == 0);

    /* 5. REQ-TRAP-5: Amdahl >= 15% Hotspot Admission */
    uint32_t ac = nondet_u32(), hs = nondet_u32(), oom = nondet_u32();
    if (kont_trap_amdahl_admitted(ac, hs, oom)) {
        assert(ac == 0u || hs >= 150u || oom != 0u);
    }
    assert(kont_trap_amdahl_admitted(1u, 340u, 0u) == 1);
    assert(kont_trap_amdahl_admitted(1u, 30u, 0u) == 0);
    assert(kont_trap_amdahl_admitted(1u, 10u, 1u) == 1);

    return 0;
}
