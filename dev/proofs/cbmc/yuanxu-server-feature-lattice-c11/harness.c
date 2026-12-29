/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Portable C11 CBMC & Adversarial Mutant Harness:
 * Yuanxu Four-Module Server DAG, POO Feature Bitmask Refinement & `prefix-in`
 * Interface Firewall (`dev/proofs/cbmc/yuanxu-server-feature-lattice-c11/harness.c`).
 *
 * Mutants (`-DMUTANT_ID=1..6`):
 *   1: Permits backward import edge (`consumer_rank <= provider_rank` cycle).
 *   2: Drops `base_contracts_ok` check during feature refinement.
 *   3: Accepts feature missing `refine` procedure (`has_refine == 0`).
 *   4: Overwrites prior feature slot mask instead of monotonic bitwise-OR (`= feat_bit`).
 *   5: Permits deep bypass import (`targets_interface == 0`).
 *   6: Permits unprefixed cross-module import (`has_prefix == 0`).
 */

#include <assert.h>
#include <stdint.h>

#ifdef __CPROVER__
uint8_t nondet_u8(void);
uint32_t nondet_u32(void);
#endif

static inline int server_import_dag_admissible(uint8_t consumer_rank, uint8_t provider_rank) {
    if (consumer_rank > 3u || provider_rank > 3u) {
        return 0;
    }
#if defined(MUTANT_ID) && MUTANT_ID == 1
    return provider_rank <= consumer_rank || consumer_rank == 0u;
#else
    return provider_rank < consumer_rank;
#endif
}

typedef struct {
    uint8_t base_contracts_ok;
    uint32_t slot_mask;
} kont_poo_scope_t;

static inline int apply_yuanxu_feature_c11(
    kont_poo_scope_t in_scope,
    uint32_t feat_bit,
    uint8_t enable,
    uint8_t has_refine,
    kont_poo_scope_t *out_scope
) {
#if !(defined(MUTANT_ID) && MUTANT_ID == 2)
    if (!in_scope.base_contracts_ok) {
        return 0;
    }
#endif
    if (!enable) {
        *out_scope = in_scope;
        return 1;
    }
#if !(defined(MUTANT_ID) && MUTANT_ID == 3)
    if (!has_refine || feat_bit == 0u) {
        return 0;
    }
#else
    if (feat_bit == 0u) {
        return 0;
    }
#endif
    out_scope->base_contracts_ok = in_scope.base_contracts_ok;
#if defined(MUTANT_ID) && MUTANT_ID == 4
    out_scope->slot_mask = feat_bit;
#else
    out_scope->slot_mask = in_scope.slot_mask | feat_bit;
#endif
    return 1;
}

static inline int yuanxu_cross_import_compliant(uint8_t targets_interface, uint8_t has_prefix) {
#if defined(MUTANT_ID) && MUTANT_ID == 5
    (void)targets_interface;
    return has_prefix != 0u;
#elif defined(MUTANT_ID) && MUTANT_ID == 6
    (void)has_prefix;
    return targets_interface != 0u;
#else
    return (targets_interface != 0u) && (has_prefix != 0u);
#endif
}

static void verify_one_sample(
    uint8_t mod_a,
    uint8_t mod_b,
    uint8_t base_ok,
    uint32_t init_mask,
    uint32_t feat_bit,
    uint8_t enable,
    uint8_t has_refine,
    uint8_t targets_iface,
    uint8_t has_pfx
) {
    /* 1. Strict 4-module DAG acyclicity */
    if (mod_a <= 3u && mod_b <= 3u) {
        if (server_import_dag_admissible(mod_a, mod_b)) {
            assert(!server_import_dag_admissible(mod_b, mod_a));
            assert(mod_a != mod_b);
        }
    }

    /* 2. POO Feature refinement preserves base contracts & prior slot bits */
    kont_poo_scope_t s0 = { (uint8_t)(base_ok ? 1u : 0u), init_mask };
    kont_poo_scope_t s1 = { 0u, 0u };
    int ok = apply_yuanxu_feature_c11(s0, feat_bit, enable, has_refine, &s1);
    if (ok) {
        assert(s1.base_contracts_ok == 1u);
        assert((s1.slot_mask & init_mask) == init_mask);
        if (enable) {
            assert(has_refine != 0u);
            assert(feat_bit != 0u);
            assert((s1.slot_mask & feat_bit) == feat_bit);
        }
    }

    /* 3. Cross-module prefix-in interface firewall */
    int imp_ok = yuanxu_cross_import_compliant(targets_iface, has_pfx);
    if (imp_ok) {
        assert(targets_iface != 0u);
        assert(has_pfx != 0u);
    }
}

int main(void) {
#ifdef __CPROVER__
    verify_one_sample(
        nondet_u8(), nondet_u8(), nondet_u8(),
        nondet_u32(), nondet_u32(),
        nondet_u8(), nondet_u8(), nondet_u8(), nondet_u8()
    );
#else
    /* Exhaustive deterministic sweep catching all 6 mutants natively as well */
    for (uint8_t a = 0; a <= 3; ++a) {
        for (uint8_t b = 0; b <= 3; ++b) {
            verify_one_sample(a, b, 0u, 0x05u, 0x08u, 1u, 1u, 0u, 1u);
            verify_one_sample(a, b, 1u, 0x05u, 0x08u, 1u, 0u, 1u, 0u);
            verify_one_sample(a, b, 1u, 0x05u, 0x08u, 1u, 1u, 1u, 1u);
        }
    }
#endif
    return 0;
}
