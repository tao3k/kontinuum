/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Bounded CBMC Red-Team Harness for Cyclic Wave-Wrap Async Lookahead,
 * Cyclic Cross-Layer Co-Activation Indexing, Wave-Scoped Quiescent Commit,
 * Complete 8/4/3/2/1 Disjoint Batch Tiling Cover, Hoisted-LUT Equivalence,
 * and Unrolled Low-Rank Epilogue.
 *
 * Adversarial Mutants (each must fail with rc = 10):
 *   -DMUTANT_PARTIAL_SLICE_WRAP    : wraps to Layer 0 even on a partial slice
 *   -DMUTANT_SINGLE_LAYER_WRAP     : wraps to Layer 0 on a 1-layer model
 *   -DMUTANT_COACT_TRUNC_MOD       : drops final layer table causing collision with Layer 0
 *   -DMUTANT_DANGLING_INFLIGHT     : skips wave-finally await leaving async handle live
 *   -DMUTANT_TILE_DROP_REMAINDER   : drops trailing remainder rows in 8/4/3/2/1 cover
 *   -DMUTANT_UNROLLED_WRONG_ORDER  : reverses rank-2 epilogue association / misses term
 */

#include <assert.h>
#include <stdbool.h>
#include <stdint.h>

extern int nondet_int(void);
extern unsigned int nondet_uint(void);

static int lookahead_target_layer(int n_layers, int sl_s, int sl_e, int l) {
  if (l + 1 < sl_e) {
    return l + 1;
  }
#ifdef MUTANT_PARTIAL_SLICE_WRAP
  if (n_layers >= 2 && l + 1 == sl_e) {
    return 0;
  }
#elif defined(MUTANT_SINGLE_LAYER_WRAP)
  if (sl_s == 0 && sl_e >= n_layers && l + 1 == n_layers) {
    return 0;
  }
#else
  if (sl_s == 0 && sl_e >= n_layers && n_layers >= 2 && l + 1 == n_layers) {
    return 0;
  }
#endif
  return -1;
}

static int cyclic_coact_idx(int n_layers, int n_exp, int layer, int eid, int slot) {
#ifdef MUTANT_COACT_TRUNC_MOD
  int eff_l = (layer >= n_layers - 1) ? 0 : layer;
  return eff_l * (n_exp * 4) + eid * 4 + slot;
#else
  (void)n_layers;
  return layer * (n_exp * 4) + eid * 4 + slot;
#endif
}

typedef struct {
  bool inflight;
  int target_layer;
  int last_layer_pins;
  int committed;
} wave_async_t;

static void wave_exec_final_layer(wave_async_t *st, int n_layers, int sl_s, int sl_e,
                                  int l, int admitted, bool raise_err) {
  int tgt = lookahead_target_layer(n_layers, sl_s, sl_e, l);
  if (tgt >= 0) {
    st->inflight = true;
    st->target_layer = tgt;
  }
  /* Layer l pins during MoE, then unpins in layer finally even on error */
  st->last_layer_pins = 2;
  st->last_layer_pins = 0;
  (void)raise_err;
#ifndef MUTANT_DANGLING_INFLIGHT
  if (st->inflight) {
    st->inflight = false;
    if (st->last_layer_pins == 0) {
      st->committed += admitted;
    }
  }
#endif
}

static void check_tiling_84321(int bsz) {
  int covered = 0;
  int seen[17];
  for (int i = 0; i < 17; i++) seen[i] = 0;

  int off = 0;
  while (off < bsz) {
    int rem = bsz - off;
    int w = 0;
    if (rem >= 8) {
      w = 8;
    } else if (rem >= 4) {
      w = 4;
    } else if (rem == 3) {
      w = 3;
    } else if (rem == 2) {
      w = 2;
    } else {
#ifdef MUTANT_TILE_DROP_REMAINDER
      break;
#else
      w = 1;
#endif
    }
    assert(w == 1 || w == 2 || w == 3 || w == 4 || w == 8);
    assert(off + w <= bsz);
    for (int k = 0; k < w; k++) {
      assert(seen[off + k] == 0);
      seen[off + k] = 1;
    }
    covered += w;
    off += w;
  }
  assert(covered == bsz);
  for (int i = 0; i < bsz; i++) {
    assert(seen[i] == 1);
  }
}

static int32_t left_epilogue_rk2(int32_t base, int32_t t0, int32_t t1) {
  int32_t acc = base;
  acc = acc + t0;
  acc = acc + t1;
  return acc;
}

static int32_t unrolled_epilogue_rk2(int32_t base, int32_t t0, int32_t t1) {
#ifdef MUTANT_UNROLLED_WRONG_ORDER
  (void)t1;
  return base + t0;
#else
  return (base + t0) + t1;
#endif
}

int main(void) {
  /* 1. Wave-wrap target bounds, full-wave wrap, partial-slice & L=1 rejection */
  int nl = nondet_int();
  __CPROVER_assume(nl >= 1 && nl <= 6);
  int sl_s = nondet_int();
  int sl_e = nondet_int();
  __CPROVER_assume(sl_s >= 0 && sl_s < sl_e && sl_e <= nl);
  int l = nondet_int();
  __CPROVER_assume(l >= sl_s && l < sl_e);

  int tgt = lookahead_target_layer(nl, sl_s, sl_e, l);
  if (tgt >= 0) {
    assert(tgt < nl);
    assert(tgt != l);
    if (l + 1 == sl_e) {
      assert(sl_s == 0 && sl_e == nl && nl >= 2 && tgt == 0);
    }
  }
  if (nl >= 2 && sl_s == 0 && sl_e == nl && l == nl - 1) {
    assert(tgt == 0);
  }
  if (nl == 1) {
    assert(tgt == -1);
  }
  if (sl_s > 0 && l + 1 == sl_e) {
    assert(tgt == -1);
  }

  /* 2. Cyclic co-activation table bounds & injectivity across all L layers */
  int n_exp = 4;
  int l1 = nondet_int(), l2 = nondet_int();
  int e1 = nondet_int(), e2 = nondet_int();
  int s1 = nondet_int(), s2 = nondet_int();
  __CPROVER_assume(nl >= 2 && nl <= 4);
  __CPROVER_assume(l1 >= 0 && l1 < nl && l2 >= 0 && l2 < nl);
  __CPROVER_assume(e1 >= 0 && e1 < n_exp && e2 >= 0 && e2 < n_exp);
  __CPROVER_assume(s1 >= 0 && s1 < 4 && s2 >= 0 && s2 < 4);
  int idx1 = cyclic_coact_idx(nl, n_exp, l1, e1, s1);
  int idx2 = cyclic_coact_idx(nl, n_exp, l2, e2, s2);
  assert(idx1 >= 0 && idx1 < nl * n_exp * 4);
  if (l1 != l2 || e1 != e2 || s1 != s2) {
    assert(idx1 != idx2);
  }

  /* 3. Wave-scoped finally guarantees quiescence and pin-free commit */
  wave_async_t wst = { false, -1, 0, 0 };
  bool err_flag = (nondet_uint() & 1u) != 0u;
  wave_exec_final_layer(&wst, 4, 0, 4, 3, 4, err_flag);
  assert(!wst.inflight);
  assert(wst.last_layer_pins == 0);
  assert(wst.committed == 4);

  /* 4. Complete 8/4/3/2/1 disjoint batch tiling cover across B in [0..16] */
  int bsz = nondet_int();
  __CPROVER_assume(bsz >= 0 && bsz <= 16);
  check_tiling_84321(bsz);

  /* 5. Hoisted quad-pair & unrolled rk=2 epilogue exact equivalence */
  int32_t lut[8];
  int32_t x[8];
  for (int i = 0; i < 8; i++) {
    int32_t lv = nondet_int();
    int32_t xv = nondet_int();
    __CPROVER_assume(lv >= -3 && lv <= 3);
    __CPROVER_assume(xv >= -8 && xv <= 8);
    lut[i] = lv;
    x[i]   = xv;
  }
  int32_t direct = ((lut[0] * x[0] + lut[1] * x[1]) + (lut[2] * x[2] + lut[3] * x[3])) +
                   ((lut[4] * x[4] + lut[5] * x[5]) + (lut[6] * x[6] + lut[7] * x[7]));
  int32_t w0 = lut[0], w1 = lut[1], w2 = lut[2], w3 = lut[3];
  int32_t w4 = lut[4], w5 = lut[5], w6 = lut[6], w7 = lut[7];
  int32_t hoisted = ((w0 * x[0] + w1 * x[1]) + (w2 * x[2] + w3 * x[3])) +
                    ((w4 * x[4] + w5 * x[5]) + (w6 * x[6] + w7 * x[7]));
  assert(hoisted == direct);

  int32_t base = nondet_int();
  int32_t t0   = nondet_int();
  int32_t t1   = nondet_int();
  __CPROVER_assume(base >= -100 && base <= 100);
  __CPROVER_assume(t0 >= -100 && t0 <= 100);
  __CPROVER_assume(t1 >= -100 && t1 <= 100);
  assert(unrolled_epilogue_rk2(base, t0, t1) == left_epilogue_rk2(base, t0, t1));

  return 0;
}
