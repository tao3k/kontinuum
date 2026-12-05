/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Bit-accurate CBMC verification harness for the production C11 POSIX SHM
 * Slab Ring (`csrc/core/shm_slab_ring.c`).
 *
 * Verifies:
 *   1. 64-bit slot word pack/unpack bijection (`[state:2 | pins:14 | epoch:48]`).
 *   2. Layout alignment & overflow bounds (`compute_layout`).
 *   3. No-UAF: active reader pin (`pins > 0`) strictly blocks `try_recycle`.
 *   4. No-ABA: `try_recycle` and `UNPIN_RECYCLE` strictly bump `epoch += 1`,
 *      so stale descriptors are rejected after re-seal.
 *   5. Pin overflow cap: `pins == KONT_SHM_MAX_PINS (16383)` strictly rejects
 *      additional `try_pin` calls without corrupting `state` bits [63:62].
 *   6. `Audit0ULP` soundness: `require_0ulp = 1` strictly rejects digest
 *      mismatch (bit flip or wrong `want_fnv64`).
 *
 * Negative mutant checks (each MUST fail verification):
 *   -DMUTANT_RECYCLE_PINNED
 *   -DMUTANT_NO_EPOCH_BUMP
 *   -DMUTANT_PIN_OVERFLOW
 *   -DMUTANT_SKIP_DIGEST
 */

#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include <string.h>

/* Apple Clang `<stdatomic.h>` maps C11 atomics to `__c11_atomic_*` builtins
 * which CBMC 6.11 leaves uninterpreted on arm64-darwin. Provide exact
 * `__CPROVER_atomic_{begin,end}` bodies strictly inside the CBMC harness so we
 * model-check the UNMODIFIED production `csrc/core/shm_slab_ring.c`. */
#ifdef __CPROVER__
#include <stdatomic.h>
#undef atomic_init
#undef atomic_load_explicit
#undef atomic_store_explicit
#undef atomic_fetch_add_explicit
#undef atomic_compare_exchange_strong_explicit
#undef atomic_compare_exchange_weak_explicit
#undef atomic_thread_fence

static inline void cbmc_atomic_init_u64(_Atomic uint64_t *p, uint64_t v) {
    *(uint64_t *)p = v;
}
static inline uint64_t cbmc_atomic_load_u64(const _Atomic uint64_t *p) {
    uint64_t v;
    __CPROVER_atomic_begin();
    v = *(const uint64_t *)p;
    __CPROVER_atomic_end();
    return v;
}
static inline uint64_t cbmc_atomic_fetch_add_u64(_Atomic uint64_t *p, uint64_t d) {
    uint64_t old;
    __CPROVER_atomic_begin();
    old = *(uint64_t *)p;
    *(uint64_t *)p = old + d;
    __CPROVER_atomic_end();
    return old;
}
static inline bool cbmc_atomic_cas_u64(_Atomic uint64_t *p, uint64_t *exp, uint64_t des) {
    bool ok;
    __CPROVER_atomic_begin();
    uint64_t cur = *(uint64_t *)p;
    if (cur == *exp) {
        *(uint64_t *)p = des;
        ok = true;
    } else {
        *exp = cur;
        ok = false;
    }
    __CPROVER_atomic_end();
    return ok;
}
#define atomic_init(p, v) cbmc_atomic_init_u64((p), (v))
#define atomic_load_explicit(p, mo) ((void)(mo), cbmc_atomic_load_u64((p)))
#define atomic_fetch_add_explicit(p, d, mo) ((void)(mo), cbmc_atomic_fetch_add_u64((p), (d)))
#define atomic_compare_exchange_strong_explicit(p, e, d, s, f) \
    ((void)(s), (void)(f), cbmc_atomic_cas_u64((p), (e), (d)))
#define atomic_compare_exchange_weak_explicit(p, e, d, s, f) \
    ((void)(s), (void)(f), cbmc_atomic_cas_u64((p), (e), (d)))
#define atomic_thread_fence(mo) ((void)(mo))
#endif

#include "../../../../csrc/core/shm_slab_ring.c"

extern uint32_t nondet_u32(void);
extern uint64_t nondet_u64(void);

static void check_pack_unpack_bijection(void) {
    uint32_t st = nondet_u32();
    uint32_t pins = nondet_u32();
    uint64_t ep = nondet_u64();
    __CPROVER_assume(st <= 3u);
    __CPROVER_assume(pins <= KONT_SHM_MAX_PINS);
    __CPROVER_assume(ep <= KONT_SHM_EPOCH_MAX);

    uint64_t w = kont_shm_pack_word(st, pins, ep);
    assert(kont_shm_unpack_state(w) == st);
    assert(kont_shm_unpack_pins(w) == pins);
    assert(kont_shm_unpack_epoch(w) == ep);
}

static void check_layout_bounds(void) {
    /* Verify both valid boundary cases and symbolic power-of-two/arbitrary small ranges
     * without triggering redundant 64x64 SAT multiplier bit-blasting. */
    uint32_t n_slots = nondet_u32();
    uint32_t slot_bytes = nondet_u32();
    __CPROVER_assume(n_slots <= 1024u || n_slots == KONT_SHM_MAX_SLOTS || n_slots == KONT_SHM_MAX_SLOTS + 1u);
    __CPROVER_assume(slot_bytes <= 65536u || slot_bytes == KONT_SHM_MAX_SLOT_BYTES || slot_bytes == KONT_SHM_MAX_SLOT_BYTES + 1u);
    uint64_t off = 0ULL;
    uint64_t tot = 0ULL;
    if (compute_layout(n_slots, slot_bytes, &off, &tot)) {
        assert(n_slots >= 1u && n_slots <= KONT_SHM_MAX_SLOTS);
        assert(slot_bytes >= 1u && slot_bytes <= KONT_SHM_MAX_SLOT_BYTES);
        assert((off & (KONT_SHM_PAGE_ALIGN - 1u)) == 0ULL);
        assert(off >= sizeof(kont_shm_header_t) + ((uint64_t)n_slots << 6));
        assert(tot > off);
        assert(tot - off == (uint64_t)n_slots * (uint64_t)slot_bytes);
    } else {
        assert(n_slots == 0u || n_slots > KONT_SHM_MAX_SLOTS ||
               slot_bytes == 0u || slot_bytes > KONT_SHM_MAX_SLOT_BYTES);
    }
}

static void check_pin_blocks_recycle_and_no_aba(void) {
    kont_shm_slot_t sl = {0};

    uint64_t ep0 = nondet_u64();
    __CPROVER_assume(ep0 >= 1ULL && ep0 < KONT_SHM_EPOCH_MAX - 2ULL);
    atomic_init(&sl.word, kont_shm_pack_word(KONT_SHM_STATE_FREE, 0u, ep0));

    uint64_t acq_ep = 0ULL;
    assert(kont_shm_slot_try_acquire_write(&sl, &acq_ep) == 1);
    assert(acq_ep == ep0);
    /* Second concurrent acquire on WRITING slot fails. */
    uint64_t acq_ep2 = 0ULL;
    assert(kont_shm_slot_try_acquire_write(&sl, &acq_ep2) == 0);
    /* Cannot pin while WRITING. */
    assert(kont_shm_slot_try_pin(&sl, ep0) == 0);

    uint64_t dig = nondet_u64();
    assert(kont_shm_slot_seal(&sl, ep0, 65536u, 7u, 3u, 1u, dig) == 1);

    /* Acquire 2 reader pins. */
    assert(kont_shm_slot_try_pin(&sl, ep0) == 1);
    assert(kont_shm_slot_try_pin(&sl, ep0) == 1);

    /* No-UAF: recycle MUST fail while pinned (`pins == 2`). */
    assert(kont_shm_slot_try_recycle(&sl) == 0);

    /* Unpin first reader (still 1 pin -> recycle MUST still fail). */
    int32_t rec = 0;
    assert(kont_shm_slot_unpin(&sl, KONT_SHM_UNPIN_ONLY, &rec) == 1);
    assert(rec == 0);
    assert(kont_shm_slot_try_recycle(&sl) == 0);

    /* Unpin second reader (pins == 0) -> recycle succeeds & bumps epoch! */
    assert(kont_shm_slot_unpin(&sl, KONT_SHM_UNPIN_ONLY, &rec) == 1);
    assert(kont_shm_slot_try_recycle(&sl) == 1);
    uint64_t w_after = atomic_load_explicit(&sl.word, memory_order_acquire);
    assert(kont_shm_unpack_state(w_after) == KONT_SHM_STATE_FREE);
    assert(kont_shm_unpack_pins(w_after) == 0u);
    assert(kont_shm_unpack_epoch(w_after) == ep0 + 1ULL);

    /* Re-acquire and re-seal at new epoch. */
    uint64_t ep1 = 0ULL;
    assert(kont_shm_slot_try_acquire_write(&sl, &ep1) == 1);
    assert(ep1 == ep0 + 1ULL);
    assert(kont_shm_slot_seal(&sl, ep1, 4096u, 8u, 0u, 1u, dig ^ 1ULL) == 1);

    /* No-ABA: stale descriptor with `ep0` MUST be rejected! */
    assert(kont_shm_slot_try_pin(&sl, ep0) == 0);
    /* Fresh descriptor with `ep1` succeeds, and UNPIN_RECYCLE bumps epoch to ep0 + 2. */
    assert(kont_shm_slot_try_pin(&sl, ep1) == 1);
    assert(kont_shm_slot_unpin(&sl, KONT_SHM_UNPIN_RECYCLE, &rec) == 1);
    assert(rec == 1);
    assert(kont_shm_unpack_epoch(atomic_load_explicit(&sl.word, memory_order_acquire)) == ep0 + 2ULL);
}

static void check_pin_overflow_cap(void) {
    kont_shm_slot_t sl = {0};
    uint64_t ep = nondet_u64();
    __CPROVER_assume(ep >= 1ULL && ep <= KONT_SHM_EPOCH_MAX);
    atomic_init(&sl.word, kont_shm_pack_word(KONT_SHM_STATE_SEALED, KONT_SHM_MAX_PINS, ep));

    assert(kont_shm_slot_try_pin(&sl, ep) == 0);
    uint64_t w = atomic_load_explicit(&sl.word, memory_order_acquire);
    assert(kont_shm_unpack_state(w) == KONT_SHM_STATE_SEALED);
    assert(kont_shm_unpack_pins(w) == KONT_SHM_MAX_PINS);
    assert(kont_shm_unpack_epoch(w) == ep);
}

static void check_audit_0ulp_soundness(void) {
    kont_shm_slot_t sl = {0};
    uint64_t ep = nondet_u64();
    uint64_t d_good = nondet_u64();
    uint64_t d_bad = nondet_u64();
    __CPROVER_assume(ep >= 1ULL && ep <= KONT_SHM_EPOCH_MAX);
    __CPROVER_assume(d_bad != d_good);

    atomic_init(&sl.word, kont_shm_pack_word(KONT_SHM_STATE_SEALED, 1u, ep));
    sl.flags = KONT_SHM_FLAG_HAS_DIGEST64;
    sl.digest64 = d_good;

    assert(kont_shm_slot_audit_check(&sl, ep, d_good, d_good, 1) == 1);
    assert(kont_shm_slot_audit_check(&sl, ep, d_bad, d_good, 1) == 0);
    assert(kont_shm_slot_audit_check(&sl, ep, d_good, d_bad, 1) == 0);
    /* Fast mode (`require_0ulp == 0`) still enforces epoch + sealed + pinned. */
    assert(kont_shm_slot_audit_check(&sl, ep, d_bad, d_good, 0) == 1);
    assert(kont_shm_slot_audit_check(&sl, ep ^ 1ULL, d_good, d_good, 0) == 0);
}

static void check_four_domain_qsbr(void) {
    uint64_t ret_ep = nondet_u64();
    uint64_t cpu_ep = nondet_u64();
    uint64_t gpu_ep = nondet_u64();
    uint64_t prk_ep = nondet_u64();
    uint32_t st = nondet_u32();
    uint32_t pins = nondet_u32();
    uint64_t sep = nondet_u64();
    __CPROVER_assume(st <= 3u && pins <= KONT_SHM_MAX_PINS && sep <= KONT_SHM_EPOCH_MAX);
    uint64_t w = kont_shm_pack_word(st, pins, sep);
    int32_t ok = kont_shm_four_domain_reclaimable(ret_ep, cpu_ep, gpu_ep, prk_ep, w);
    int32_t expect = (cpu_ep > ret_ep && gpu_ep > ret_ep && prk_ep > ret_ep && pins == 0u) ? 1 : 0;
    assert(ok == expect);
}

int main(void) {
    check_pack_unpack_bijection();
    check_layout_bounds();
    check_pin_blocks_recycle_and_no_aba();
    check_pin_overflow_cap();
    check_audit_0ulp_soundness();
    check_four_domain_qsbr();
    return 0;
}
