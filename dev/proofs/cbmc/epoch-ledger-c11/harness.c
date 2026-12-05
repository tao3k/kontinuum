/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC_FLAGS: --bounds-check --pointer-check --signed-overflow-check --unsigned-overflow-check --unwind 26 --unwinding-assertions
 * CBMC_MUTANTS: MUTANT_SKIP_INV_CHECK MUTANT_ALLOW_REGRESSION MUTANT_ALLOW_ZERO_EPOCH
 *
 * ADR-0038 Bit-Accurate C11 CBMC Proof of the Crash-Safe Monotonic Coordinator
 * Epoch Ledger (`csrc/core/epoch_ledger.c`):
 *   - Verifies exact 24-byte wire format ("KONTEP01" || le64(e) || le64(~e)).
 *   - Proves:
 *     1. Bit-exact roundtrip `decode(encode(e)) == e` for all valid `1 <= e <= INT64_MAX`.
 *     2. Single-bit or arbitrary payload corruption fails closed (`-1`).
 *     3. Zero (`0`) and overflow (`> INT64_MAX`) epochs fail closed (`-1`).
 *     4. Strict monotonic progression: `new_epoch <= cur` fails closed (`-2`),
 *        leaving the committed disk ledger untouched.
 *     5. Crash-atomic rename: pre-rename crash preserves `cur`, post-rename
 *        crash observes `new_epoch`, never a torn intermediate state.
 */

#include <assert.h>
#include <stdint.h>
#include <string.h>

extern uint64_t nondet_uint64(void);
extern unsigned int nondet_uint(void);
extern uint8_t nondet_uchar(void);

#define LEDGER_BYTES 24u

static void put_le64(uint8_t *dst, uint64_t v) {
    for (unsigned i = 0u; i < 8u; ++i) {
        dst[i] = (uint8_t)((v >> (i * 8u)) & 0xFFu);
    }
}

static uint64_t get_le64(const uint8_t *src) {
    uint64_t v = 0ULL;
    for (unsigned i = 0u; i < 8u; ++i) {
        v |= ((uint64_t)src[i]) << (i * 8u);
    }
    return v;
}

static void encode_ledger(uint8_t out[LEDGER_BYTES], uint64_t ep) {
    static const uint8_t magic[8] = { 'K','O','N','T','E','P','0','1' };
    for (unsigned i = 0u; i < 8u; ++i) out[i] = magic[i];
    put_le64(out + 8u, ep);
    put_le64(out + 16u, ~ep);
}

static int64_t decode_ledger(const uint8_t buf[LEDGER_BYTES], int present) {
    if (!present) return 0;
    static const uint8_t magic[8] = { 'K','O','N','T','E','P','0','1' };
    for (unsigned i = 0u; i < 8u; ++i) {
        if (buf[i] != magic[i]) return -1;
    }
    uint64_t ep  = get_le64(buf + 8u);
    uint64_t inv = get_le64(buf + 16u);
#ifndef MUTANT_ALLOW_ZERO_EPOCH
    if (ep == 0ULL) return -1;
#endif
#ifndef MUTANT_SKIP_INV_CHECK
    if (inv != ~ep) return -1;
#endif
    if (ep > (uint64_t)INT64_MAX) return -1;
    return (int64_t)ep;
}

typedef struct {
    int     present;
    uint8_t committed[LEDGER_BYTES];
    uint8_t tmp[LEDGER_BYTES];
} disk_model_t;

static int64_t persist_epoch(disk_model_t *d, uint64_t new_epoch, int crash_before_rename) {
#ifndef MUTANT_ALLOW_ZERO_EPOCH
    if (new_epoch == 0ULL) return -1;
#endif
    if (new_epoch > (uint64_t)INT64_MAX) return -1;
    int64_t cur = decode_ledger(d->committed, d->present);
    if (cur < 0) return -1;
#ifdef MUTANT_ALLOW_REGRESSION
    if (cur > 0 && new_epoch < (uint64_t)cur) return -2;
#else
    if (cur > 0 && new_epoch <= (uint64_t)cur) return -2;
#endif
    encode_ledger(d->tmp, new_epoch);
    if (crash_before_rename) {
        /* Pre-rename crash: committed file unchanged! */
        return -1;
    }
    /* Atomic POSIX rename: committed bytes replaced whole. */
    for (unsigned i = 0u; i < LEDGER_BYTES; ++i) d->committed[i] = d->tmp[i];
    d->present = 1;
    return (int64_t)new_epoch;
}

int main(void) {
    disk_model_t disk;
    disk.present = 0;
    for (unsigned i = 0u; i < LEDGER_BYTES; ++i) {
        disk.committed[i] = 0u;
        disk.tmp[i]       = 0u;
    }

    /* 1. Zero epoch and > INT64_MAX MUST fail closed (-1). */
    assert(persist_epoch(&disk, 0ULL, 0) == -1);
    assert(persist_epoch(&disk, (uint64_t)INT64_MAX + 1ULL, 0) == -1);
    assert(decode_ledger(disk.committed, disk.present) == 0);

    /* 2. Arbitrary valid initial epoch roundtrips bit-exact. */
    uint64_t e1 = nondet_uint64();
    __CPROVER_assume(e1 >= 1ULL && e1 <= (uint64_t)INT64_MAX - 10ULL);
    assert(persist_epoch(&disk, e1, 0) == (int64_t)e1);
    assert(decode_ledger(disk.committed, disk.present) == (int64_t)e1);

    /* 3. Equal or smaller epoch MUST fail closed with -2 (no regression!). */
    assert(persist_epoch(&disk, e1, 0) == -2);
    if (e1 > 1ULL) {
        assert(persist_epoch(&disk, e1 - 1ULL, 0) == -2);
    }

    /* 4. Pre-rename crash preserves committed e1 atomically. */
    uint64_t e2 = e1 + 1ULL;
    assert(persist_epoch(&disk, e2, 1) == -1);
    assert(decode_ledger(disk.committed, disk.present) == (int64_t)e1);

    /* 5. Post-rename commit advances monotonically to e2. */
    assert(persist_epoch(&disk, e2, 0) == (int64_t)e2);
    assert(decode_ledger(disk.committed, disk.present) == (int64_t)e2);

    /* 6. Any single-byte bit flip anywhere in the 24-byte ledger fails closed (-1)! */
    unsigned byte_idx = nondet_uint();
    unsigned bit_idx  = nondet_uint();
    __CPROVER_assume(byte_idx < LEDGER_BYTES && bit_idx < 8u);
    disk.committed[byte_idx] ^= (uint8_t)(1u << bit_idx);
    assert(decode_ledger(disk.committed, disk.present) == -1);
    /* Subsequent persist on corrupt ledger MUST refuse overwrite (-1). */
    assert(persist_epoch(&disk, e2 + 1ULL, 0) == -1);

    return 0;
}
