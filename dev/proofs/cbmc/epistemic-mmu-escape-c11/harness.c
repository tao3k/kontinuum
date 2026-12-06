/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC C11 Bounded Model Checking Harness directly `#include`-ing
 * `csrc/include/kont_emmu_escape.h` (`REQ-EMMU-15..16`):
 *   - Clean build verifies all 5 Escape-Velocity & Agent Protocol contracts
 *     for all unconstrained inputs (`rc=0`).
 *   - 8 adversarial red-team mutants MUST each be caught (`rc=10`).
 */

#include <assert.h>
#include <stdint.h>
#include "kont_emmu_escape.h"

uint32_t nondet_u32(void);

int main(void) {
    /* 1. Agent Protocol Quarantine Demotion (`REQ-EMMU-16`) */
    uint32_t req_fast    = nondet_u32() & 1u;
    uint32_t quarantined = nondet_u32() & 1u;
    uint32_t eff_fast    = kont_emmu_agent_effective_fast(req_fast, quarantined);
    if (quarantined) {
        assert(eff_fast == 0u);
    }
    if (eff_fast) {
        assert(req_fast != 0u && quarantined == 0u);
    }

    /* 2. Plane B Symbolic `<think>` Escape Admission (`REQ-EMMU-15`, defense-in-depth) */
    uint32_t verified    = nondet_u32() & 1u;
    uint32_t dred_clean  = nondet_u32() & 1u;
    uint32_t tenant_ok   = nondet_u32() & 1u;
    uint32_t fast_direct = nondet_u32() & 1u;
    int pb = kont_emmu_escape_plane_b_admitted(verified, quarantined,
                                               dred_clean, tenant_ok, fast_direct);
    if (pb) {
        assert(verified != 0u);
        assert(quarantined == 0u);
        assert(dred_clean != 0u);
        assert(tenant_ok != 0u);
        assert(fast_direct != 0u);
    }

    /* 3. Plane A Byte-DFA / CopySpec Bounded Draft Window `W in [1..63]` */
    uint32_t draft_w = nondet_u32() & 127u;
    int pa = kont_emmu_escape_plane_a_admitted(dred_clean, tenant_ok, draft_w);
    if (pa) {
        assert(dred_clean != 0u);
        assert(tenant_ok != 0u);
        assert(draft_w >= 1u && draft_w <= KONT_SMT_MAX_DRAFT);
    }

    /* 4. Residual Neural Token Conservation (`1 <= residual <= total`) */
    uint32_t total = (nondet_u32() & 4095u) + 1u;
    uint32_t elide = nondet_u32() & 4095u;
    uint32_t jump  = nondet_u32() & 4095u;
    uint32_t res   = kont_emmu_escape_residual_tokens(total, elide, jump);
    assert(res >= 1u && res <= total);

    /* 5. Exact M2 Pro >= 1,200 task-tok/s conservation witness */
    uint32_t q4_eff = kont_emmu_escape_effective_tok_s_u32(
        240u, 1000u, kont_emmu_escape_residual_tokens(1000u, 560u, 255u));
    uint32_t g4_eff = kont_emmu_escape_effective_tok_s_u32(
        180u, 1000u, kont_emmu_escape_residual_tokens(1000u, 612u, 244u));
    assert(q4_eff >= 1200u);
    assert(g4_eff >= 1200u);

    return 0;
}
