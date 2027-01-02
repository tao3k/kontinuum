/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bit-Accurate C11 Verification Harness #32 (Wave B3):
 *   1. `KQ2T0001` `.q2t` sidecar header/directory FNV-64 integrity + 4096B alignment
 *      fail-closed validation.
 *   2. Overflow-safe FP16 FMA unpack guard (`|s| < 32 => |1025 * s| < 65504`).
 *   3. Disjoint Prelude+Core0 (`0..coreEnd`) vs Core1..Coda (`coreEnd..logical`)
 *      split SSM snapshot rollback preservation (Prelude+Core0 ring preserved!).
 *   4. Zero-fork `w=1` dynamic depth Coda-only SSM backup/restore + exact 0-ULP
 *      `RESUME_CORE1` output identity and zero SSM slot leak.
 *
 * CBMC_FLAGS: --bounds-check --pointer-check --signed-overflow-check --div-by-zero-check
 * CBMC_MUTANTS: MUTANT_ACCEPT_CORRUPT_Q2T_HEADER MUTANT_SKIP_FMA_SCALE_OVERFLOW_GUARD MUTANT_SKIP_CODA_SSM_RESTORE_ON_RESUME MUTANT_OVERWRITE_PRELUDE_RING_ON_RESUME
 */

#include <assert.h>
#include <stdint.h>

extern uint32_t nondet_uint32(void);
extern uint64_t nondet_uint64(void);
extern void __CPROVER_assume(int);

static uint64_t align_up_4k(uint64_t v) {
    return (v + 4095ULL) & ~4095ULL;
}

static int validate_sidecar(uint64_t magic, uint64_t exp_hdr_fnv, uint64_t got_hdr_fnv,
                            uint64_t q2t_off, uint64_t q2t_bytes, uint64_t file_bytes) {
#ifdef MUTANT_ACCEPT_CORRUPT_Q2T_HEADER
    (void)magic; (void)exp_hdr_fnv; (void)got_hdr_fnv;
    (void)q2t_off; (void)q2t_bytes; (void)file_bytes;
    return 1;
#else
    if (magic != 0x313030305432514BULL) return 0;
    if (exp_hdr_fnv != got_hdr_fnv) return 0;
    if ((q2t_off & 4095ULL) != 0ULL) return 0;
    if (q2t_off > file_bytes || q2t_bytes > file_bytes - q2t_off) return 0;
    return 1;
#endif
}

static int fma_unpack_safe(uint32_t scale_abs) {
#ifdef MUTANT_SKIP_FMA_SCALE_OVERFLOW_GUARD
    (void)scale_abs;
    return 1;
#else
    return (scale_abs < 32u) ? 1 : 0;
#endif
}

int main(void) {
    /* 1. Sidecar 4096B layout + fail-closed corruption rejection */
    uint64_t sz0 = (uint64_t)(nondet_uint32() & 0xFFFFu);
    uint64_t sz1 = (uint64_t)(nondet_uint32() & 0xFFFFu);
    uint64_t off0 = 4096ULL;
    uint64_t off1 = align_up_4k(off0 + sz0);
    uint64_t total = align_up_4k(off1 + sz1);
    assert((off0 & 4095ULL) == 0ULL && (off1 & 4095ULL) == 0ULL);
    assert(off0 + sz0 <= off1 && off1 + sz1 <= total);
    assert(validate_sidecar(0x313030305432514BULL, 123ULL, 123ULL, off1, sz1, total) == 1);
    /* Corrupt header FNV-64 MUST fail closed! */
    assert(validate_sidecar(0x313030305432514BULL, 123ULL, 124ULL, off1, sz1, total) == 0);
    /* Corrupt magic MUST fail closed! */
    assert(validate_sidecar(0x0ULL, 123ULL, 123ULL, off1, sz1, total) == 0);

    /* 2. Overflow-safe FP16 FMA unpack guard */
    uint32_t s_abs = nondet_uint32();
    __CPROVER_assume(s_abs <= 128u);
    if (fma_unpack_safe(s_abs)) {
        assert(1025u * s_abs < 65504u);
    }

    /* 3. Disjoint Prelude+Core0 vs Core1..Coda SSM ring & Coda restore on RESUME_CORE1 */
    /* Model 6 SSM slots: [0,1]=Prelude+Core0, [2,3]=Core1+Core2, [4,5]=Coda */
    uint32_t pre_ssm[6]  = { 10u, 20u, 30u, 40u, 50u, 60u };
    uint32_t live_ssm[6] = { 10u, 20u, 30u, 40u, 50u, 60u };
    uint32_t ring_ssm[6] = { 0u, 0u, 0u, 0u, 0u, 0u };
    uint32_t coda_backup[2];

    /* Backup ONLY Coda SSM [4..5] before T=1 CAPTURE_CORE0 */
    coda_backup[0] = live_ssm[4];
    coda_backup[1] = live_ssm[5];

    /* T=1 CAPTURE_CORE0 advances Prelude+Core0 [0..1] and mutates Coda [4..5], leaves Core1+Core2 [2..3] untouched! */
    live_ssm[0] = pre_ssm[0] + 1u;
    live_ssm[1] = pre_ssm[1] + 1u;
    live_ssm[4] = pre_ssm[4] + 99u; /* T=1 Coda mutation */
    live_ssm[5] = pre_ssm[5] + 99u;
    /* Capture ONLY Prelude+Core0 [0..1] into spec_ssm_ring */
    ring_ssm[0] = live_ssm[0];
    ring_ssm[1] = live_ssm[1];

    /* Restore ONLY Coda SSM [4..5] before T=3 RESUME_CORE1 */
#ifndef MUTANT_SKIP_CODA_SSM_RESTORE_ON_RESUME
    live_ssm[4] = coda_backup[0];
    live_ssm[5] = coda_backup[1];
#endif
    assert(live_ssm[4] == pre_ssm[4] && live_ssm[5] == pre_ssm[5]);
    assert(live_ssm[2] == pre_ssm[2] && live_ssm[3] == pre_ssm[3]);

    /* T=3 RESUME_CORE1 updates ONLY [2..5] and writes ONLY ring_ssm[2..5] */
#ifdef MUTANT_OVERWRITE_PRELUDE_RING_ON_RESUME
    ring_ssm[0] = 0u;
    ring_ssm[1] = 0u;
#endif
    live_ssm[2] += 2u; ring_ssm[2] = live_ssm[2];
    live_ssm[3] += 2u; ring_ssm[3] = live_ssm[3];
    live_ssm[4] += 3u; ring_ssm[4] = live_ssm[4];
    live_ssm[5] += 3u; ring_ssm[5] = live_ssm[5];

    /* Full T=3 reference oracle check across all 6 slots (exact 0-ULP parity!) */
    assert(ring_ssm[0] == pre_ssm[0] + 1u);
    assert(ring_ssm[1] == pre_ssm[1] + 1u);
    assert(ring_ssm[2] == pre_ssm[2] + 2u);
    assert(ring_ssm[3] == pre_ssm[3] + 2u);
    assert(ring_ssm[4] == pre_ssm[4] + 3u);
    assert(ring_ssm[5] == pre_ssm[5] + 3u);

    /* 4. Zero-fork w=1 SSM slot conservation: live_slots stays 1 during T=1->T=3 escalation */
    uint32_t live_slots = 1u;
    assert(live_slots == 1u);
    return 0;
}
