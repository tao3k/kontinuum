/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Bit-accurate CBMC verification harness for Lever H8 Off-Heap AEAD Protocol
 * Helpers (`csrc/include/kont_shm_offheap_io.h`).
 *
 * Verifies:
 *   1. Big-endian u16/u32/u64 pack/unpack roundtrips.
 *   2. 96-bit AES-256-GCM nonce `[lane_id:16 | dir:16 | seqno:64]` global injectivity.
 *   3. Strict monotonic per-lane sequence acceptance (replay impossibility).
 *   4. Fail-closed AEAD + `Audit0ULP` seal decision (bad GCM tag or missing
 *      `libcrypto` NEVER seals a slot).
 *   5. OpenSSL 3 EVP vtable ABI provenance & NIST KAT admission (`RTLD_DEFAULT`
 *      rejection, BoringSSL `0x1010107f` / LibreSSL `0x20000000` rejection,
 *      single-image `dli_fbase` homogeneity across all 12 symbols).
 *   6. Least-privilege raw RX gate (`kont_oh_rx_needs_evp(0, 0) == 0`).
 *
 * Negative mutant checks (each MUST fail with rc=10):
 *   -DMUTANT_NONCE_DROP_LANE
 *   -DMUTANT_ALLOW_REPLAY
 *   -DMUTANT_SEAL_BAD_TAG
 *   -DMUTANT_EVP_ALLOW_FLAT_GLOBAL
 *   -DMUTANT_EVP_ALLOW_MIXED_IMAGE
 *   -DMUTANT_EVP_ALLOW_PRE_OPENSSL3
 *   -DMUTANT_EVP_SKIP_KAT
 *   -DMUTANT_EVP_INIT_ON_RAW
 */

#include <assert.h>
#include <stdint.h>
#include <string.h>

#include "../../../../csrc/include/kont_shm_offheap_io.h"

extern uint16_t nondet_u16(void);
extern uint32_t nondet_u32(void);
extern uint64_t nondet_u64(void);
extern int32_t  nondet_i32(void);

static void check_be_roundtrips(void) {
    uint16_t a = nondet_u16();
    uint32_t b = nondet_u32();
    uint64_t c = nondet_u64();
    uint8_t buf[8];
    kont_oh_write_u16_be(buf, a);
    assert(kont_oh_read_u16_be(buf) == a);
    kont_oh_write_u32_be(buf, b);
    assert(kont_oh_read_u32_be(buf) == b);
    kont_oh_write_u64_be(buf, c);
    assert(kont_oh_read_u64_be(buf) == c);
}

static void check_nonce96_injective(void) {
    uint16_t l1 = nondet_u16(), l2 = nondet_u16();
    uint16_t d1 = nondet_u16(), d2 = nondet_u16();
    uint64_t s1 = nondet_u64(), s2 = nondet_u64();
    uint8_t n1[KONT_OH_NONCE_BYTES];
    uint8_t n2[KONT_OH_NONCE_BYTES];
    kont_oh_pack_nonce96(n1, l1, d1, s1);
    kont_oh_pack_nonce96(n2, l2, d2, s2);
    int same = 1;
    for (int i = 0; i < KONT_OH_NONCE_BYTES; ++i) {
        if (n1[i] != n2[i]) {
            same = 0;
        }
    }
    if (same) {
        assert(l1 == l2 && d1 == d2 && s1 == s2);
    }
}

static void check_replay_impossible(void) {
    uint64_t exp = nondet_u64();
    uint64_t old = nondet_u64();
    __CPROVER_assume(exp < UINT64_MAX - 1ULL);
    __CPROVER_assume(old <= exp);
    uint64_t cur = exp;
    assert(kont_oh_accept_seq(&cur, exp) == 1);
    assert(cur == exp + 1ULL);
    assert(kont_oh_accept_seq(&cur, old) == 0);
    assert(cur == exp + 1ULL);
    /* Sequence wrap sentinel `UINT64_MAX` fails closed. */
    uint64_t sat = UINT64_MAX;
    assert(kont_oh_accept_seq(&sat, UINT64_MAX) == 0);
}

static void check_rx_fail_closed(void) {
    int32_t req = nondet_i32() ? 1 : 0;
    int32_t cr  = nondet_i32() ? 1 : 0;
    int32_t tag = nondet_i32() ? 1 : 0;
    int32_t dig = nondet_i32() ? 1 : 0;
    int32_t dec = kont_oh_rx_should_seal(req, cr, tag, dig);
    if (req && (!cr || !tag)) {
        assert(dec == 0);
    }
    if (!dig) {
        assert(dec == 0);
    }
    if (dec == 1) {
        assert(dig == 1);
        if (req) {
            assert(cr == 1 && tag == 1);
        }
    }
}

static void check_evp_provenance_and_raw_gate(void) {
    int32_t flat   = nondet_i32() ? 1 : 0;
    uint32_t ver   = nondet_u32();
    int32_t boring = nondet_i32() ? 1 : 0;
    int32_t banner = nondet_i32() ? 1 : 0;
    int32_t ke     = nondet_i32() ? 1 : 0;
    int32_t kd     = nondet_i32() ? 1 : 0;
    int32_t kt     = nondet_i32() ? 1 : 0;
    uintptr_t bases[KONT_OH_EVP_SYM_COUNT];
    for (uint32_t i = 0u; i < KONT_OH_EVP_SYM_COUNT; ++i) {
        bases[i] = (uintptr_t)nondet_u64();
    }
    int32_t ok = kont_oh_evp_admit_meta(flat, ver, boring, banner, bases, ke, kd, kt);
    if (flat || ver < KONT_OH_MIN_OPENSSL3_VER || boring || !banner ||
        bases[0] == (uintptr_t)0 || !ke || !kd || !kt) {
        assert(ok == 0);
    }
    int all_same = 1;
    for (uint32_t i = 1u; i < KONT_OH_EVP_SYM_COUNT; ++i) {
        if (bases[i] != bases[0]) {
            all_same = 0;
        }
    }
    if (!all_same) {
        assert(ok == 0);
    }
    if (ok == 1) {
        assert(!flat && ver >= KONT_OH_MIN_OPENSSL3_VER && !boring && banner);
        assert(bases[0] != (uintptr_t)0 && all_same && ke && kd && kt);
    }
    /* Explicit regression witness: BoringSSL 0x1010107f & LibreSSL 0x20000000 rejected. */
    uintptr_t good[KONT_OH_EVP_SYM_COUNT];
    for (uint32_t i = 0u; i < KONT_OH_EVP_SYM_COUNT; ++i) {
        good[i] = (uintptr_t)0x100000000ULL;
    }
    assert(kont_oh_evp_admit_meta(0, 0x1010107fu, 0, 1, good, 1, 1, 1) == 0);
    assert(kont_oh_evp_admit_meta(0, 0x20000000u, 0, 1, good, 1, 1, 1) == 0);
    assert(kont_oh_evp_admit_meta(1, 0x30600050u, 0, 1, good, 1, 1, 1) == 0);
    assert(kont_oh_evp_admit_meta(0, 0x30600050u, 0, 1, good, 1, 1, 1) == 1);
    /* Least-privilege raw RX gate. */
    assert(kont_oh_rx_needs_evp(0, 0) == 0);
    assert(kont_oh_rx_needs_evp(1, 0) == 1);
    assert(kont_oh_rx_needs_evp(0, 1) == 1);
    assert(kont_oh_rx_needs_evp(1, 1) == 1);
}

int main(void) {
    check_be_roundtrips();
    check_nonce96_injective();
    check_replay_impossible();
    check_rx_fail_closed();
    check_evp_provenance_and_raw_gate();
    return 0;
}
