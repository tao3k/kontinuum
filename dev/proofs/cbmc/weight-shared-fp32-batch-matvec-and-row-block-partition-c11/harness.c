/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bounded Model Checking & Adversarial Red-Team Harness for:
 *   1. Cache-Line-Aligned (64B = 16 f32) Disjoint Output-Row-Block SMP Partition;
 *   2. Complete Disjoint 8/4/3/2/1 Batch Weight-Pass Tiling Cover;
 *   3. Non-Associative Left-Associated 0-ULP Hoisted-Weight Equivalence & Tail Handling.
 */

#include <assert.h>
#include <stdint.h>

extern uint16_t nondet_uint16(void);
extern int16_t nondet_int16(void);

static uint16_t row_block_lo(uint16_t rows, uint16_t sh_sel, uint16_t n_shards, uint16_t k) {
  if (k == 0) return 0;
  if (k >= n_shards) return rows;
#ifdef MUTANT_UNALIGNED_INTERIOR
  return (uint16_t)((k * rows) >> sh_sel);
#else
  if ((uint16_t)(n_shards << 4) <= rows) {
    uint16_t blocks = rows >> 4;
    return (uint16_t)(((k * blocks) >> sh_sel) << 4);
  }
  return (uint16_t)((k * rows) >> sh_sel);
#endif
}

static uint16_t row_block_hi(uint16_t rows, uint16_t sh_sel, uint16_t n_shards, uint16_t k) {
#ifdef MUTANT_OVERLAP_SHARD
  uint16_t hi = row_block_lo(rows, sh_sel, n_shards, (uint16_t)(k + 1));
  return (k + 1 < n_shards && hi < rows) ? (uint16_t)(hi + 1) : hi;
#elif defined(MUTANT_DROP_TAIL_ROWS)
  if (k + 1 == n_shards && (uint16_t)(n_shards << 4) <= rows) {
    return (uint16_t)((rows >> 4) << 4);
  }
  return row_block_lo(rows, sh_sel, n_shards, (uint16_t)(k + 1));
#else
  return row_block_lo(rows, sh_sel, n_shards, (uint16_t)(k + 1));
#endif
}

/* Non-associative synthetic rounding addition modeling IEEE-754 FP64 ordering sensitivity. */
static int16_t nonassoc_add(int16_t a, int16_t b) {
  return (int16_t)((a + b) >> 1);
}

static int16_t dot_scalar_left(const int16_t *p, uint16_t cols) {
  int16_t acc = 0;
  for (uint16_t i = 0; i < cols; i++) {
    acc = nonassoc_add(acc, p[i]);
  }
  return acc;
}

static int16_t dot_hoisted_4x(const int16_t *p, uint16_t cols) {
  int16_t acc = 0;
  uint16_t c4 = cols & (uint16_t)~3u;
  for (uint16_t i = 0; i < c4; i += 4) {
#ifdef MUTANT_TREE_REDUCE_ULP_DRIFT
    int16_t p01 = nonassoc_add(p[i], p[i + 1]);
    int16_t p23 = nonassoc_add(p[i + 2], p[i + 3]);
    acc = nonassoc_add(acc, nonassoc_add(p01, p23));
#else
    acc = nonassoc_add(
            nonassoc_add(
              nonassoc_add(
                nonassoc_add(acc, p[i]),
                p[i + 1]),
              p[i + 2]),
            p[i + 3]);
#endif
  }
#ifndef MUTANT_SKIP_TAIL_COLS
  for (uint16_t i = c4; i < cols; i++) {
    acc = nonassoc_add(acc, p[i]);
  }
#endif
  return acc;
}

int main(void) {
  /* 1. Cache-Line-Aligned Disjoint Output-Row-Block SMP Partition */
  uint16_t rows = nondet_uint16();
  uint16_t sh_sel = nondet_uint16();
  __CPROVER_assume(sh_sel <= 3);
  uint16_t n_shards = (uint16_t)(1u << sh_sel);
  __CPROVER_assume(rows >= n_shards && rows <= 160);

  uint16_t total = 0;
  for (uint16_t k = 0; k < n_shards; k++) {
    uint16_t lo = row_block_lo(rows, sh_sel, n_shards, k);
    uint16_t hi = row_block_hi(rows, sh_sel, n_shards, k);
    assert(lo <= hi && hi <= rows);
    if (k == 0) assert(lo == 0);
    if (k + 1 < n_shards) {
      uint16_t next_lo = row_block_lo(rows, sh_sel, n_shards, (uint16_t)(k + 1));
      assert(hi <= next_lo); /* zero write-write race */
      assert(hi == next_lo); /* exact contiguity */
    }
    if (k > 0 && (uint16_t)(n_shards << 4) <= rows) {
      assert((lo & 15u) == 0); /* 64B cache-line aligned interior boundary */
    }
    total = (uint16_t)(total + (hi - lo));
  }
  assert(total == rows);

  /* 2. Complete Disjoint 8/4/3/2/1 Batch Weight-Pass Tiling Cover */
  uint16_t m = nondet_uint16();
  __CPROVER_assume(m <= 20);
  uint16_t base = 0;
  uint16_t passes = 0;
  while (base < m) {
    uint16_t rem = (uint16_t)(m - base);
    uint16_t w = (rem >= 8) ? 8 : (rem >= 4) ? 4 : (rem >= 3) ? 3 : (rem >= 2) ? 2 : 1;
#ifdef MUTANT_WRONG_TILE_SUM
    if (rem == 7) w = 8;
#endif
    assert(w == 8 || w == 4 || w == 3 || w == 2 || w == 1);
    assert(base + w <= m);
    base = (uint16_t)(base + w);
    passes++;
  }
  assert(base == m);
  assert(passes <= m);
  if (m == 8) assert(passes == 1);

  /* 3. Non-Associative Left-Associated 0-ULP Hoisted-Weight Equivalence */
  uint16_t cols = nondet_uint16();
  __CPROVER_assume(cols >= 1 && cols <= 7);
  int16_t prod[7];
  for (uint16_t i = 0; i < 7; i++) {
    prod[i] = nondet_int16();
    __CPROVER_assume(prod[i] >= -64 && prod[i] <= 64);
  }
  assert(dot_hoisted_4x(prod, cols) == dot_scalar_left(prod, cols));
  return 0;
}
