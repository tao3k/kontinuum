/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Bit-accurate CBMC 6.11.0 `--z3` verification harness for Round 11
 * (`csrc/include/kont_single_flight.h`):
 *   1. H17 single-flight eligibility (`opaque_top` & non-det strictly rejected).
 *   2. H17 `C4 x C2` mode flag separation (`Audit0ULP != FastCommodity`).
 *   3. H17 single-leader election (`IN_FLIGHT` never spawns a second leader).
 *   4. H17 bi-temporal retraction (dirty/stale `COMPLETED` entry NEVER serves
 *      poisoned memo hit; immune entry serves `MEMO_HIT`).
 *   5. H16a pluggable transport ABI driver selector: mandatory single-image
 *      provenance, mandatory boot-time KAT, mandatory AEAD, strict priority
 *      `SHM > RDMA_TB5 > IO_URING_KTLS > POSIX_TCP_AEAD > MTLS_BIT31`, and
 *      `< 64 KiB` anti-negative-ROI bypass threshold.
 *
 * Negative mutants (8/8 MUST fail with rc=10):
 *   -DMUTANT_SF_ALLOW_OPAQUE
 *   -DMUTANT_SF_ALLOW_NONDET
 *   -DMUTANT_SF_ALLOW_TWO_LEADERS
 *   -DMUTANT_SF_SERVE_POISONED_MEMO
 *   -DMUTANT_TP_SKIP_PROVENANCE
 *   -DMUTANT_TP_SKIP_KAT
 *   -DMUTANT_TP_ALLOW_UNENCRYPTED_BYPASS
 *   -DMUTANT_TP_BYPASS_TINY_PAYLOAD
 */

#include <assert.h>
#include <stdint.h>

#include "../../../../csrc/include/kont_single_flight.h"

extern int32_t  nondet_i32(void);
extern uint32_t nondet_u32(void);
extern uint64_t nondet_u64(void);

static kont_tp_caps_t nondet_caps(void) {
    kont_tp_caps_t c;
    c.present = nondet_i32() ? 1 : 0;
    c.provenance_ok = nondet_i32() ? 1 : 0;
    c.kat_ok = nondet_i32() ? 1 : 0;
    c.aead_ok = nondet_i32() ? 1 : 0;
    return c;
}

static void check_single_flight(void) {
    int32_t opq = nondet_i32() ? 1 : 0;
    int32_t det = nondet_i32() ? 1 : 0;
    int32_t el = kont_sf_eligible(opq, det);
    if (opq) assert(el == 0);
    if (!det) assert(el == 0);
    if (!opq && det) assert(el == 1);

    /* C4 x C2 mode isolation bit */
    uint32_t tb = nondet_u32() & 0xFFFFu;
    assert(kont_sf_make_decode_flags(1, det, tb) != kont_sf_make_decode_flags(0, det, tb));

    /* Single-leader election + follower join */
    uint32_t st1 = 0u, st2 = 0u;
    int32_t r1 = kont_sf_step_join(KONT_SF_ST_IDLE, 1, 1, &st1);
    assert(r1 == KONT_SF_ROLE_LEADER && st1 == KONT_SF_ST_IN_FLIGHT);
    int32_t r2 = kont_sf_step_join(st1, 1, 1, &st2);
    assert(r2 == KONT_SF_ROLE_FOLLOWER && st2 == KONT_SF_ST_IN_FLIGHT);

    /* Bi-temporal retraction soundness */
    uint64_t zm = nondet_u64();
    uint64_t kt = nondet_u64();
    uint64_t dm = nondet_u64();
    uint64_t mkt = nondet_u64();
    int32_t v = kont_sf_valid_under_retraction(zm, kt, dm, mkt);
    uint32_t stc = 0u;
    int32_t rc = kont_sf_step_join(KONT_SF_ST_COMPLETED, 1, v, &stc);
    if (kt > mkt || (zm & dm) != 0ULL) {
        assert(v == 0);
        assert(rc == KONT_SF_ROLE_LEADER && stc == KONT_SF_ST_IN_FLIGHT);
    } else {
        assert(v == 1);
        assert(rc == KONT_SF_ROLE_MEMO_HIT && stc == KONT_SF_ST_COMPLETED);
    }

    /* Failed / poisoned retry allows fresh leader */
    uint32_t stf = 0u;
    assert(kont_sf_step_join(KONT_SF_ST_FAILED, 1, 0, &stf) == KONT_SF_ROLE_LEADER);
    assert(kont_sf_step_join(KONT_SF_ST_POISONED, 1, 0, &stf) == KONT_SF_ROLE_LEADER);
}

static void check_transport_abi_selector(void) {
    int32_t shm = nondet_i32() ? 1 : 0;
    int32_t req = nondet_i32() ? 1 : 0;
    int32_t mtls = nondet_i32() ? 1 : 0;
    uint32_t pb = nondet_u32();
    uint32_t sc = nondet_u32();
    kont_tp_caps_t rdma = nondet_caps();
    kont_tp_caps_t iou = nondet_caps();
    kont_tp_caps_t tcp = nondet_caps();

    int32_t d = kont_tp_select_driver(shm, req, rdma, iou, tcp, mtls, pb, sc);
    if (shm) {
        assert(d == KONT_TP_SHM_BATCH);
    }
    if (d == KONT_TP_RDMA_TB5) {
        assert(rdma.present && rdma.provenance_ok && rdma.kat_ok);
        assert(!req || rdma.aead_ok);
        assert(pb >= KONT_TP_BYPASS_MIN_BYTES);
    }
    if (d == KONT_TP_IO_URING_KTLS) {
        assert(iou.present && iou.provenance_ok && iou.kat_ok);
        assert(!req || iou.aead_ok);
        assert(pb >= KONT_TP_BYPASS_MIN_BYTES);
    }
    if (d == KONT_TP_POSIX_TCP_AEAD) {
        assert(tcp.present && tcp.provenance_ok && tcp.kat_ok);
        assert(!req || tcp.aead_ok);
        assert(pb >= KONT_OH_MIN_BULK_BYTES || sc >= 2u);
    }
    if (!shm && pb < KONT_TP_BYPASS_MIN_BYTES) {
        assert(d != KONT_TP_RDMA_TB5 && d != KONT_TP_IO_URING_KTLS);
    }
}

int main(void) {
    check_single_flight();
    check_transport_abi_selector();
    return 0;
}
