/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Red-Team Model Checking Harness for Physical Elastic Multi-Precision
 * MoE Slab Materialization (low-bit Q2_0_EMMU + EoRA residual codec),
 * Zero-Allocation Fused Matvec, and Bounded Direct-Ring Cold Streaming.
 *
 * Baseline: 0 assertion failures (`VERIFICATION SUCCESSFUL`).
 * Mutants (`-DMUTANT_1` .. `-DMUTANT_6`): 6/6 killed (`rc = 10`).
 */

#include <assert.h>
#include <stdint.h>

extern uint32_t nondet_uint(void);
extern int32_t  nondet_int(void);
extern uint8_t  nondet_uchar(void);
extern void     __CPROVER_assume(int);

enum {
  BLOCK_WEIGHTS   = 32u,
  F32_BLOCK_BYTES = 128u,
  Q4_BLOCK_BYTES  = 18u,
  Q2_BLOCK_BYTES  = 10u
};

typedef enum {
  TIER_BASE_CORE     = 0,
  TIER_Q4_HOT        = 1,
  TIER_Q2_EORA       = 2,
  TIER_Q2_WARM       = 3,
  TIER_COLD_UNLOADED = 4
} PhysicalTier;

typedef enum {
  PATH_EXACT_FP32   = 0,
  PATH_FUSED_Q2EORA = 1,
  PATH_FUSED_Q2WARM = 2,
  PATH_FAIL_CLOSED  = 3
} ExecPath;

typedef struct {
  PhysicalTier tier;
  uint32_t     hot_bytes;
  uint32_t     q2_bytes;
  uint32_t     eora_bytes;
} SlabHandle;

static uint32_t eora_factor_bytes(uint32_t rows, uint32_t cols, uint32_t rank, uint32_t elem_b) {
  return rank * (rows + cols) * elem_b;
}

static int eora_rank_admissible(uint32_t n_blocks, uint32_t rows, uint32_t cols,
                                uint32_t rank, uint32_t elem_b) {
#ifdef MUTANT_1
  /* Adversarial Mutant: skip byte-dominance bound vs Q4_0 */
  (void)n_blocks; (void)rows; (void)cols; (void)elem_b;
  return rank > 0u;
#else
  if (rank == 0u) return 0;
  uint32_t q2_b   = n_blocks * Q2_BLOCK_BYTES;
  uint32_t q4_b   = n_blocks * Q4_BLOCK_BYTES;
  uint32_t eora_b = eora_factor_bytes(rows, cols, rank, elem_b);
  return (q2_b + eora_b) < q4_b;
#endif
}

static uint32_t live_bytes(const SlabHandle *h) {
  return h->hot_bytes + h->q2_bytes + h->eora_bytes;
}

static SlabHandle demote_handle(const SlabHandle *h, uint32_t q2_b, uint32_t eora_b) {
  SlabHandle out = *h;
  if (h->tier == TIER_Q4_HOT) {
    out.tier = TIER_Q2_EORA;
#ifdef MUTANT_2
    /* Adversarial Mutant: forget to drop hot buffer on Hot -> Q2_EoRA demotion */
    out.hot_bytes = h->hot_bytes;
#else
    out.hot_bytes = 0u;
#endif
    out.q2_bytes   = q2_b;
    out.eora_bytes = eora_b;
  } else if (h->tier == TIER_Q2_EORA) {
    out.tier       = TIER_Q2_WARM;
    out.hot_bytes  = 0u;
    out.q2_bytes   = h->q2_bytes;
    out.eora_bytes = 0u;
  } else if (h->tier == TIER_Q2_WARM) {
    out.tier       = TIER_COLD_UNLOADED;
    out.hot_bytes  = 0u;
    out.q2_bytes   = 0u;
    out.eora_bytes = 0u;
  }
  return out;
}

static ExecPath select_exec_path(PhysicalTier tier, int exact_lossless,
                                 int grammar_constrained, int seal_valid) {
#ifdef MUTANT_5
  /* Adversarial Mutant: ignore tampered 64-bit integrity seal */
  (void)seal_valid;
#else
  if (!seal_valid) return PATH_FAIL_CLOSED;
#endif
#ifdef MUTANT_4
  /* Adversarial Mutant: ignore grammar_constrained fail-closed requirement */
  if (exact_lossless) return PATH_EXACT_FP32;
#else
  if (exact_lossless || grammar_constrained) return PATH_EXACT_FP32;
#endif
  if (tier == TIER_Q2_EORA) return PATH_FUSED_Q2EORA;
  if (tier == TIER_Q2_WARM) return PATH_FUSED_Q2WARM;
  return PATH_EXACT_FP32;
}

static int direct_ring_read_admissible(uint32_t ring_cap, uint32_t backing_bytes,
                                       uint32_t offset, uint32_t slab_bytes,
                                       uint64_t exp_seal, uint64_t act_seal) {
  if (ring_cap == 0u || slab_bytes == 0u) return 0;
#ifndef MUTANT_6
  if (offset > backing_bytes || slab_bytes > (backing_bytes - offset)) return 0;
#endif
#ifndef MUTANT_5
  if (exp_seal != act_seal) return 0;
#endif
  return 1;
}

static void verify_byte_lattice_and_release(void) {
  uint32_t r_blk  = (uint32_t)(nondet_uchar() & 3u) + 1u;
  uint32_t c_blk  = (uint32_t)(nondet_uchar() & 3u) + 1u;
  uint32_t rank   = (uint32_t)(nondet_uchar() & 7u) + 1u;
  uint32_t elem_b = 4u;

  uint32_t rows     = r_blk << 5;
  uint32_t cols     = c_blk << 5;
  uint32_t n_blocks = r_blk * cols;
  uint32_t q2_b     = n_blocks * Q2_BLOCK_BYTES;
  uint32_t q4_b     = n_blocks * Q4_BLOCK_BYTES;
  uint32_t f32_b    = n_blocks * F32_BLOCK_BYTES;
  uint32_t eora_b   = eora_factor_bytes(rows, cols, rank, elem_b);

  assert(q2_b < q4_b && q4_b < f32_b);

  if (eora_rank_admissible(n_blocks, rows, cols, rank, elem_b)) {
    assert(q2_b + eora_b < q4_b);

    SlabHandle h0 = { TIER_Q4_HOT, q4_b, 0u, 0u };
    SlabHandle h1 = demote_handle(&h0, q2_b, eora_b);
    SlabHandle h2 = demote_handle(&h1, q2_b, eora_b);
    SlabHandle h3 = demote_handle(&h2, q2_b, eora_b);

    assert(live_bytes(&h1) < live_bytes(&h0));
    assert(live_bytes(&h2) < live_bytes(&h1));
    assert(live_bytes(&h3) < live_bytes(&h2));
    assert(live_bytes(&h3) == 0u);
    assert(h1.hot_bytes == 0u && h2.eora_bytes == 0u);
  }
}

static void verify_eora_pythagorean_and_fused_matvec(void) {
  int32_t r[2], u[2], q[2], v[2], x[2];
  uint8_t dir = nondet_uchar() & 3u;
  if (dir == 0u)      { u[0] = 1; u[1] = 0; }
  else if (dir == 1u) { u[0] = 0; u[1] = 1; }
  else if (dir == 2u) { u[0] = 1; u[1] = 1; }
  else                { u[0] = 2; u[1] = 1; }

  int32_t u_scale = (int32_t)(nondet_uchar() & 3u) - 1;

  int32_t s = u[0] * u[0] + u[1] * u[1];
  int32_t p = 0, r2 = 0;
  for (int i = 0; i < 2; ++i) {
    r[i] = (int32_t)(nondet_uchar() & 7u) - 3;
    q[i] = (int32_t)(nondet_uchar() & 7u) - 3;
    v[i] = (int32_t)(nondet_uchar() & 3u) - 1;
    x[i] = (int32_t)(nondet_uchar() & 3u) - 1;
    p  += r[i] * u[i];
    r2 += r[i] * r[i];
  }
  __CPROVER_assume(p != 0);

  int32_t post_e2 = 0;
  for (int i = 0; i < 2; ++i) {
#ifdef MUTANT_3
    /* Adversarial Mutant: wrong sign (+ p*u instead of - p*u) */
    int32_t ei = s * r[i] + p * u[i];
#else
    int32_t ei = s * r[i] - p * u[i];
#endif
    post_e2 += ei * ei;
  }
  assert(post_e2 == s * (s * r2 - p * p));
  assert(post_e2 < s * s * r2);

  /* Fused low-bit + EoRA matvec algebraic equivalence (zero dense buffer!) */
  int32_t dense_dot = 0, q_dot = 0, v_dot = 0;
  for (int i = 0; i < 2; ++i) {
    int32_t w_eff = q[i] + u_scale * v[i];
    dense_dot += w_eff * x[i];
    q_dot     += q[i] * x[i];
    v_dot     += v[i] * x[i];
  }
  assert(dense_dot == q_dot + u_scale * v_dot);
}

static void verify_zero_ulp_fail_closed_dispatch(void) {
  PhysicalTier tier = (PhysicalTier)(nondet_uchar() % 5u);
  int exact_lossless      = nondet_uchar() & 1u;
  int grammar_constrained = nondet_uchar() & 1u;
  int seal_valid          = nondet_uchar() & 1u;

  ExecPath p = select_exec_path(tier, exact_lossless, grammar_constrained, seal_valid);

  if (!seal_valid) {
    assert(p == PATH_FAIL_CLOSED);
  } else if (exact_lossless || grammar_constrained) {
    assert(p == PATH_EXACT_FP32);
  } else if (tier == TIER_BASE_CORE || tier == TIER_Q4_HOT) {
    assert(p == PATH_EXACT_FP32);
  }
}

static void verify_direct_ring_bounds_and_seal(void) {
  uint32_t ring_cap   = nondet_uint();
  uint32_t backing_b  = nondet_uint();
  uint32_t offset     = nondet_uint();
  uint32_t slab_b     = nondet_uint();
  uint64_t exp_seal   = (uint64_t)nondet_uint() | ((uint64_t)nondet_uint() << 32);
  uint64_t act_seal   = (uint64_t)nondet_uint() | ((uint64_t)nondet_uint() << 32);

  __CPROVER_assume(ring_cap >= 1024u && ring_cap <= 65536u);
  __CPROVER_assume(backing_b <= 1048576u);
  __CPROVER_assume(offset <= 1048576u);
  __CPROVER_assume(slab_b <= 262144u);

  int ok = direct_ring_read_admissible(ring_cap, backing_b, offset, slab_b, exp_seal, act_seal);
  if (ok) {
    assert(offset <= backing_b);
    assert(slab_b <= (backing_b - offset));
    assert(exp_seal == act_seal);

    uint32_t rem = slab_b;
    uint32_t copied = 0u;
    uint32_t peak_ring = 0u;
    for (int step = 0; step < 8 && rem > 0u; ++step) {
      uint32_t chunk = (rem < ring_cap) ? rem : ring_cap;
      assert(chunk <= ring_cap);
      if (chunk > peak_ring) peak_ring = chunk;
      rem    -= chunk;
      copied += chunk;
    }
    assert(peak_ring <= ring_cap);
    assert(copied + rem == slab_b);
  }
}

int main(void) {
  verify_byte_lattice_and_release();
  verify_eora_pythagorean_and_fused_matvec();
  verify_zero_ulp_fail_closed_dispatch();
  verify_direct_ring_bounds_and_seal();
  return 0;
}
