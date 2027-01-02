/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Red-Team Bounded Model Checking Harness for:
 *   1. Dynamic-CC Tensor Core (`cc_major >= 8 && warp == 32`) Gate & Native
 *      `OOPP x EMMU-KV` Block-Sparse `DRed` Poison-Zero Isolation (`REQ-EDVM-63`),
 *   2. Exact `Q5_K` 5th-Bit Extraction Algebraic Identity & Async `bit 29`/`bit 55`
 *      Double-Buffered Over-VRAM Pipeline Overlap Bound (`REQ-EDVM-64`).
 *
 * Baseline: 0 assertion failures (`VERIFICATION SUCCESSFUL`).
 * Adversarial Mutants (`-DMUTANT_1` .. `-DMUTANT_5`): 5/5 killed (`rc = 10`).
 * CBMC_FLAGS: --bounds-check --signed-overflow-check --unwind 8 --unwinding-assertions
 * CBMC_MUTANTS: MUTANT_1 MUTANT_2 MUTANT_3 MUTANT_4 MUTANT_5
 */

#include <assert.h>
#include <stdint.h>

extern uint32_t nondet_uint(void);
extern uint8_t  nondet_uchar(void);
extern int8_t   nondet_schar(void);

static int tc_mma_supported(uint32_t cc_major, uint32_t warp_size) {
#ifdef MUTANT_1
  /* Adversarial: admit cc_major == 7 where mma.sync.m16n8k16 is illegal */
  return (cc_major >= 7u && warp_size == 32u) ? 1 : 0;
#else
  return (cc_major >= 8u && warp_size == 32u) ? 1 : 0;
#endif
}

static uint32_t oopp_block_weight_sum(uint32_t active_val, uint32_t poison_val,
                                      uint32_t mask_active, uint32_t mask_retracted) {
  uint32_t acc = 0u;
  if (mask_active != 0u) acc += active_val;
#ifdef MUTANT_2
  /* Adversarial: ignore OOPP block mask on DRed-retracted block -> leaks poison! */
  (void)mask_retracted;
  acc += poison_val;
#else
  if (mask_retracted != 0u) acc += poison_val;
#endif
  return acc;
}

static uint8_t q5k_unpack_lane(uint8_t ql_nib, uint8_t qh_byte, uint8_t bit_pos) {
#ifdef MUTANT_3
  /* Adversarial: shift high bit into bit 3 (+8) instead of bit 4 (+16) */
  return (uint8_t)((ql_nib & 15u) | (((qh_byte >> bit_pos) & 1u) << 3u));
#else
  return (uint8_t)((ql_nib & 15u) | (((qh_byte >> bit_pos) & 1u) << 4u));
#endif
}

static uint32_t double_buffer_step_ms(uint32_t dma_ms, uint32_t comp_ms) {
#ifdef MUTANT_4
  /* Adversarial: serialize copy + compute (no async overlap) */
  return dma_ms + comp_ms;
#else
  return (dma_ms >= comp_ms) ? dma_ms : comp_ms;
#endif
}

static int fits_vram_zero_tax(uint32_t weights_mib, uint32_t scratch_mib,
                              uint32_t tax_mib, uint32_t free_mib) {
#ifdef MUTANT_5
  /* Adversarial: omit tax_mib from admission check */
  (void)tax_mib;
  return (weights_mib + scratch_mib < free_mib) ? 1 : 0;
#else
  return (weights_mib + scratch_mib + tax_mib < free_mib) ? 1 : 0;
#endif
}

int main(void) {
  /* 1. Dynamic-CC Tensor Core gate (`cc_major >= 8 && warp == 32`) */
  uint32_t cc = nondet_uint();
  uint32_t ws = nondet_uint();
  if (tc_mma_supported(cc, ws)) {
    assert(cc >= 8u);
    assert(ws == 32u);
  }

  /* 2. OOPP x EMMU-KV DRed-retracted block poison immunity */
  uint32_t act_v = 150u;
  uint32_t poi_v = 9900u;
  uint32_t got   = oopp_block_weight_sum(act_v, poi_v, 1u, 0u);
  assert(got == act_v);

  /* 3. Exact Q5_K 5-bit unsigned quant value equivalence (`0..31`) */
  uint8_t ql  = nondet_uchar() & 15u;
  uint8_t qh  = nondet_uchar();
  uint8_t bp  = nondet_uchar() & 7u;
  uint8_t ref = (uint8_t)(ql + (((qh >> bp) & 1u) ? 16u : 0u));
  assert(q5k_unpack_lane(ql, qh, bp) == ref);

  /* 4. Async bit-29/bit-55 double-buffer strictly faster than serial copy+compute */
  uint32_t dma = nondet_uint();
  uint32_t cmp = nondet_uint();
  if (dma > 0u && dma <= 10000u && cmp > 0u && cmp <= 10000u) {
    assert(double_buffer_step_ms(dma, cmp) < dma + cmp);
  }

  /* 5. Zero-PyTorch-tax VRAM admission catches overflow when tax > headroom */
  assert(fits_vram_zero_tax(20455u, 100u, 0u, 22564u) == 1);
  assert(fits_vram_zero_tax(20455u, 100u, 3200u, 22564u) == 0);

  return 0;
}
