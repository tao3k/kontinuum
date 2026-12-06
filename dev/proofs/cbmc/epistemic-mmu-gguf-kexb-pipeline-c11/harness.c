/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC_FLAGS: -Icsrc/include --bounds-check --signed-overflow-check --unsigned-overflow-check
 * CBMC_MUTANTS: MUTANT_CONTRACT_SKIP_VERSION MUTANT_CONTRACT_ALLOW_NON_PLANE2 MUTANT_CONTRACT_ALLOW_ZERO_STRATA MUTANT_CONTRACT_ALLOW_STRATUM_OOB MUTANT_CONTRACT_ALLOW_HOTPATH_CALLBACK MUTANT_GGUF_ALLOW_SHARD_OOB MUTANT_GGUF_ALLOW_SPAN_OVERFLOW MUTANT_COMPACT_DOWNGRADE_PINNED_HOT
 *
 * Bit-Accurate C11 Verification Harness (`epistemic-mmu-gguf-kexb-pipeline-c11`):
 * Directly `#include`s production `csrc/include/kont_residency_contract.h` and proves:
 *   1. `kont_residency_cmd_admitted` strictly enforces Plane-2 origin, contract
 *      version, open strata count in `[1..KONT_RESIDENCY_MAX_OPEN_STRATA]`,
 *      valid `target_stratum_id < open_strata_count`, and `zero_hotpath_callback == 1`.
 *   2. `kont_gguf_kexb_span_ok` strictly enforces valid `shard_idx < n_shards`
 *      and wraparound-free `file_off + byte_len <= shard_size`.
 *   3. `kont_residency_compact_stratum_admitted` strictly forbids downgrading
 *      any pinned hot expert (`is_pinned_hot == 1`) to compact encoding.
 */

#include <assert.h>
#include <stdint.h>

#include "../../../../csrc/include/kont_residency_contract.h"

extern uint32_t nondet_u32(void);
extern uint64_t nondet_u64(void);

int main(void) {
    /* 1. Plane-2 -> Plane-3 Boundary Command Contract */
    kont_residency_cmd_t cmd;
    cmd.contract_version      = nondet_u32();
    cmd.plane_origin          = nondet_u32();
    cmd.open_strata_count     = nondet_u32();
    cmd.target_stratum_id     = nondet_u32();
    cmd.zero_hotpath_callback = nondet_u32();
    cmd.lookahead_depth       = nondet_u32();
    cmd.cooldown_epochs       = nondet_u32();

    int admitted = kont_residency_cmd_admitted(&cmd);
    if (admitted) {
        assert(cmd.contract_version == KONT_RESIDENCY_CONTRACT_VER);
        assert(cmd.plane_origin == KONT_PLANE_2_SCHEME_POLICY);
        assert(cmd.open_strata_count >= 1u);
        assert(cmd.open_strata_count <= KONT_RESIDENCY_MAX_OPEN_STRATA);
        assert(cmd.target_stratum_id < cmd.open_strata_count);
        assert(cmd.zero_hotpath_callback == 1u);
    }

    /* 2. Multi-shard GGUF span bounds safety */
    uint32_t sidx = nondet_u32();
    uint32_t nsh  = nondet_u32();
    uint64_t off  = nondet_u64();
    uint64_t len  = nondet_u64();
    uint64_t sz   = nondet_u64();
    __CPROVER_assume(nsh >= 1u && nsh <= 16u);
    __CPROVER_assume(sz <= (UINT64_C(1) << 40));
    int span_ok = kont_gguf_kexb_span_ok(sidx, nsh, off, len, sz);
    if (span_ok) {
        assert(sidx < nsh);
        assert(len > 0u);
        assert(off <= sz);
        assert(off + len <= sz);
    }

    /* 3. Pinned hot slots are NEVER downgraded to compact encoding */
    uint32_t pinned = nondet_u32() & 1u;
    uint32_t sid    = nondet_u32();
    uint32_t scnt   = nondet_u32();
    uint32_t dtype  = nondet_u32();
    uint64_t blen   = nondet_u64();
    __CPROVER_assume(scnt <= KONT_RESIDENCY_MAX_OPEN_STRATA);
    __CPROVER_assume(blen <= (UINT64_C(1) << 30));
    int cmp_ok = kont_residency_compact_stratum_admitted(pinned, sid, scnt, dtype, blen);
    if (cmp_ok) {
        assert(pinned == 0u);
        assert(scnt >= 1u && sid < scnt);
        assert(dtype == 2u);
        assert(blen > 0u && (blen % 18u) == 0u);
    }

    return 0;
}
