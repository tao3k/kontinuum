/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Red-Team Bounded Model Checking Harness for Elastic MoE Slab
 * Quad-LUT Vectorized Kernels, Two-Phase Non-Blocking Generation-Guarded
 * Async EoRA Refinement, Split-Lane Word-Wide Sealing, and Tri-Backend
 * Indirect Dispatch Descriptors.
 *
 * Baseline:
 *   cbmc --bounds-check --signed-overflow-check --unwind 16 --unwinding-assertions \
 *     --slice-formula dev/proofs/cbmc/elastic-slab-vector-kernel-c11/harness.c
 *
 * Red-Team Mutants (all must fail with rc = 10):
 *   -DMUTANT_1 : corrupt quad-LUT bit shift
 *   -DMUTANT_2 : drop generation ABA guard on async EoRA install
 *   -DMUTANT_3 : drop Shannon byte ceiling on EoRA install
 *   -DMUTANT_4 : drop word-wide seal tail-byte coverage
 *   -DMUTANT_5 : allow low-bit dtype under grammar constraint
 *   -DMUTANT_6 : emit GPU dispatch when seal_valid == 0
 */

#include <assert.h>
#include <stdint.h>

extern uint32_t nondet_u32(void);
extern uint16_t nondet_u16(void);
extern int8_t   nondet_s8(void);
extern uint8_t  nondet_u8(void);
extern _Bool    nondet_bool(void);
extern void     __CPROVER_assume(_Bool cond);

#define TIER_BASE_CORE     0U
#define TIER_HOT_RESIDENT  1U
#define TIER_LOWBIT_EORA   2U
#define TIER_LOWBIT_WARM   3U
#define TIER_COLD_UNLOADED 4U

#define BACKEND_METAL  0U
#define BACKEND_CUDA   1U
#define BACKEND_ASCEND 2U

static int32_t mul_sym_level(uint32_t code, int32_t x) {
  switch (code & 3U) {
    case 0U: return -(x + x + x);
    case 1U: return -x;
    case 2U: return x;
    default: return x + x + x;
  }
}

static int32_t scalar_quad_dot(uint8_t pk, int32_t x0, int32_t x1, int32_t x2, int32_t x3) {
  return mul_sym_level((uint32_t)pk & 3U, x0) +
         mul_sym_level(((uint32_t)pk >> 2U) & 3U, x1) +
         mul_sym_level(((uint32_t)pk >> 4U) & 3U, x2) +
         mul_sym_level(((uint32_t)pk >> 6U) & 3U, x3);
}

static int32_t lut_quad_dot(uint8_t pk, int32_t x0, int32_t x1, int32_t x2, int32_t x3) {
  int32_t t0 = mul_sym_level((uint32_t)pk & 3U, x0);
  int32_t t1 = mul_sym_level(((uint32_t)pk >> 2U) & 3U, x1);
#ifdef MUTANT_1
  int32_t t2 = mul_sym_level(((uint32_t)pk >> 3U) & 3U, x2);
#else
  int32_t t2 = mul_sym_level(((uint32_t)pk >> 4U) & 3U, x2);
#endif
  int32_t t3 = mul_sym_level(((uint32_t)pk >> 6U) & 3U, x3);
  return t0 + t1 + t2 + t3;
}

typedef struct {
  uint32_t tier;
  uint32_t generation;
  uint32_t hot_bytes;
  uint32_t lowbit_bytes;
  uint32_t eora_bytes;
  uint32_t eora_rank;
} slab_slot_t;

typedef struct {
  uint32_t target_gen;
  uint32_t rank;
  uint32_t eora_bytes;
  uint32_t q4_equiv_bytes;
} refinement_job_t;

static uint32_t slab_live_bytes(const slab_slot_t *s) {
  return s->hot_bytes + s->lowbit_bytes + s->eora_bytes;
}

static uint32_t fast_pack_demote(slab_slot_t *s, uint32_t lowbit_bytes) {
  s->tier         = TIER_LOWBIT_EORA;
  s->generation  += 1U;
  s->hot_bytes    = 0U;
  s->lowbit_bytes = lowbit_bytes;
  s->eora_bytes   = 0U;
  s->eora_rank    = 0U;
  return s->generation;
}

static void evict_or_promote(slab_slot_t *s, uint32_t next_tier,
                             uint32_t hot_b, uint32_t low_b) {
  s->tier         = next_tier;
  s->generation  += 1U;
  s->hot_bytes    = hot_b;
  s->lowbit_bytes = low_b;
  s->eora_bytes   = 0U;
  s->eora_rank    = 0U;
}

static _Bool try_install_refinement(slab_slot_t *s, const refinement_job_t *job) {
#ifdef MUTANT_2
  _Bool gen_ok = 1;
#else
  _Bool gen_ok = (s->generation == job->target_gen) && (s->tier == TIER_LOWBIT_EORA);
#endif
#ifdef MUTANT_3
  _Bool byte_ok = (job->rank > 0U);
#else
  _Bool byte_ok = (job->rank > 0U) && (s->lowbit_bytes + job->eora_bytes < job->q4_equiv_bytes);
#endif
  if (gen_ok && byte_ok) {
    s->eora_bytes = job->eora_bytes;
    s->eora_rank  = job->rank;
    return 1;
  }
  return 0;
}

static uint32_t covered_seal_bytes(uint32_t len) {
  uint32_t words = len >> 2U;
#ifdef MUTANT_4
  return words << 2U;
#else
  return (words << 2U) + (len & 3U);
#endif
}

typedef struct {
  _Bool    admitted;
  uint32_t dtype_code;
  _Bool    eora_epilogue;
  uint32_t dispatch_count;
  uint32_t block_x;
  uint32_t grid_x;
} gpu_dispatch_plan_t;

static uint32_t backend_tile_width(uint32_t backend) {
  if (backend == BACKEND_ASCEND) return 16U;
  return 32U;
}

static gpu_dispatch_plan_t plan_gpu_dispatch(uint32_t backend, uint32_t tier,
                                             uint32_t rows, uint32_t rank,
                                             _Bool exact_lossless,
                                             _Bool grammar_constrained,
                                             _Bool seal_valid) {
  uint32_t bx = backend_tile_width(backend);
  uint32_t gx = (backend == BACKEND_ASCEND) ? ((rows + 15U) >> 4U) : ((rows + 31U) >> 5U);
  gpu_dispatch_plan_t p = {0, 0U, 0, 0U, bx, 0U};

#ifndef MUTANT_6
  if (!seal_valid) {
    return p;
  }
#endif

#ifdef MUTANT_5
  if (exact_lossless) {
#else
  if (exact_lossless || grammar_constrained) {
#endif
    p.admitted       = 1;
    p.dtype_code     = 0U;
    p.eora_epilogue  = 0;
    p.dispatch_count = 1U;
    p.grid_x         = gx;
    return p;
  }

  if (tier == TIER_LOWBIT_EORA && rank > 0U) {
    p.admitted       = 1;
    p.dtype_code     = 1U;
    p.eora_epilogue  = 1;
    p.dispatch_count = 2U;
    p.grid_x         = gx;
    return p;
  }
  if (tier == TIER_LOWBIT_EORA || tier == TIER_LOWBIT_WARM) {
    p.admitted       = 1;
    p.dtype_code     = 1U;
    p.eora_epilogue  = 0;
    p.dispatch_count = 1U;
    p.grid_x         = gx;
    return p;
  }
  p.admitted       = 1;
  p.dtype_code     = 0U;
  p.eora_epilogue  = 0;
  p.dispatch_count = 1U;
  p.grid_x         = gx;
  return p;
}

int main(void) {
  /* Quad-LUT exact equivalence and block-scale factorization */
  uint8_t pk = nondet_u8();
  int32_t x0 = (int32_t)nondet_s8();
  int32_t x1 = (int32_t)nondet_s8();
  int32_t x2 = (int32_t)nondet_s8();
  int32_t x3 = (int32_t)nondet_s8();
  __CPROVER_assume(x0 >= -16 && x0 <= 16 && x1 >= -16 && x1 <= 16);
  __CPROVER_assume(x2 >= -16 && x2 <= 16 && x3 >= -16 && x3 <= 16);

  int32_t sdot = scalar_quad_dot(pk, x0, x1, x2, x3);
  int32_t ldot = lut_quad_dot(pk, x0, x1, x2, x3);
  assert(ldot == sdot);
  int32_t w0 = mul_sym_level((uint32_t)pk & 3U, x0);
  int32_t w1 = mul_sym_level(((uint32_t)pk >> 2U) & 3U, x1);
  int32_t w2 = mul_sym_level(((uint32_t)pk >> 4U) & 3U, x2);
  int32_t w3 = mul_sym_level(((uint32_t)pk >> 6U) & 3U, x3);
  int32_t d_ldot   = ldot + ldot;
  int32_t dist_dot = (w0 + w0) + (w1 + w1) + (w2 + w2) + (w3 + w3);
  assert(d_ldot == dist_dot);

  /* Two-phase non-blocking demotion and generation-guarded ABA safety */
  uint32_t nblocks = (uint32_t)nondet_u16();
  __CPROVER_assume(nblocks >= 1U && nblocks <= 1024U);
  uint32_t fp32_b = nblocks << 7U;
  uint32_t q4_b   = (nblocks << 4U) + (nblocks << 1U);
  uint32_t low_b  = (nblocks << 3U) + (nblocks << 1U);

  slab_slot_t slot = {TIER_HOT_RESIDENT, 1U, fp32_b, 0U, 0U, 0U};
  uint32_t gen1 = fast_pack_demote(&slot, low_b);
  assert(slot.hot_bytes == 0U);
  assert(slot.eora_bytes == 0U);
  assert(slab_live_bytes(&slot) == low_b);
  assert(slab_live_bytes(&slot) < q4_b);

  uint32_t req_eora_b = (uint32_t)nondet_u16();
  __CPROVER_assume(req_eora_b >= 1U && req_eora_b <= q4_b);
  refinement_job_t job = {gen1, 2U, req_eora_b, q4_b};
  _Bool installed = try_install_refinement(&slot, &job);
  if (installed) {
    assert(slab_live_bytes(&slot) < q4_b);
  }

  /* ABA stale-generation rejection after eviction to cold */
  evict_or_promote(&slot, TIER_COLD_UNLOADED, 0U, 0U);
  refinement_job_t stale_job = {gen1, 2U, 16U, q4_b};
  _Bool stale_ok = try_install_refinement(&slot, &stale_job);
  assert(!stale_ok);
  assert(slab_live_bytes(&slot) == 0U);

  /* Split-lane 64-bit fixnum product headroom across full 32-bit symbolic lane (0x01000193 = 16777619) */
  uint64_t lane = (uint64_t)nondet_u32();
  uint64_t prod = (lane << 24) + (lane << 8) + (lane << 7) + (lane << 4) + (lane << 1) + lane;
  assert(prod < (1ULL << 61));

  uint32_t payload_len = (uint32_t)nondet_u16();
  __CPROVER_assume(payload_len >= 1U && payload_len <= 65535U);
  assert(covered_seal_bytes(payload_len) == payload_len);

  /* Tri-backend indirect GPU dispatch admissibility */
  uint32_t backend = (uint32_t)nondet_u8();
  uint32_t tier    = (uint32_t)nondet_u8();
  uint32_t rows    = (uint32_t)nondet_u16();
  uint32_t rank    = (uint32_t)nondet_u8();
  _Bool exact_l    = nondet_bool();
  _Bool grammar_c  = nondet_bool();
  _Bool seal_ok    = nondet_bool();
  __CPROVER_assume(backend <= BACKEND_ASCEND);
  __CPROVER_assume(tier <= TIER_COLD_UNLOADED);
  __CPROVER_assume(rows >= 1U && rows <= 4096U);
  __CPROVER_assume(rank <= 8U);

  gpu_dispatch_plan_t dp = plan_gpu_dispatch(backend, tier, rows, rank,
                                             exact_l, grammar_c, seal_ok);
  if (!seal_ok) {
    assert(!dp.admitted && dp.dispatch_count == 0U && dp.grid_x == 0U);
  } else {
    assert(dp.admitted);
    assert(dp.block_x == 16U || dp.block_x == 32U);
    uint32_t covered = (dp.block_x == 16U) ? (dp.grid_x << 4U) : (dp.grid_x << 5U);
    assert(covered >= rows);
    if (exact_l || grammar_c) {
      assert(dp.dtype_code == 0U && !dp.eora_epilogue && dp.dispatch_count == 1U);
    }
  }
  return 0;
}
