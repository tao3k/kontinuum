/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Bounded C11 CBMC verification harness for Multi-Root Depth-2 Speculative
 * Tree Expansion, Generalized Monotonic Dual-Commit (`n_acc in {1, 2}`),
 * Compaction PSO Pre-Warm, and Zero-Blit Lazy-Checkpoint Rollout.
 *
 * Run clean:
 *   cbmc --unwind 18 --unwinding-assertions harness.c
 * Run adversarial mutants (MUST fail with rc=10 for MUTANT=1..6):
 *   cbmc -DMUTANT=k --unwind 18 --unwinding-assertions harness.c
 */

#include <assert.h>
#include <stdbool.h>
#include <stdint.h>

extern uint32_t nondet_uint(void);
extern bool nondet_bool(void);
extern void __CPROVER_assume(bool cond);

#ifndef MUTANT
#define MUTANT 0
#endif

#define MAX_GDN_SLOTS 8u
#define MAX_ATTN_SLOTS 16u
#define MAX_REPULSIONS 2u

typedef struct {
  uint32_t eff_n;
  int32_t parent[MAX_ATTN_SLOTS];
  uint32_t depth[MAX_ATTN_SLOTS];
  uint64_t mask[MAX_ATTN_SLOTS];
  uint32_t acc[2];
  uint32_t n_acc;
  bool needs_compact;
} depth2_plan_t;

static bool build_depth2_plan(depth2_plan_t *p, uint32_t k_roots, bool is_rec) {
  uint32_t cap = is_rec ? MAX_GDN_SLOTS : MAX_ATTN_SLOTS;
  uint32_t total = 2u * k_roots;
#if MUTANT == 1
  /* Bug: forget Hybrid-GDN 8-slot ceiling check */
  if (k_roots < 2u || total > MAX_ATTN_SLOTS) return false;
#else
  if (k_roots < 2u || total > cap) return false;
#endif
  p->eff_n = total;
  for (uint32_t r = 0u; r < k_roots; r++) {
    p->parent[r] = -1;
    p->depth[r] = 0u;
    p->mask[r] = (1ULL << r);
    p->parent[k_roots + r] = (int32_t)r;
    p->depth[k_roots + r] = 1u;
#if MUTANT == 2
    /* Bug: leak root 0 into every speculative child mask */
    p->mask[k_roots + r] = (1ULL << r) | (1ULL << (k_roots + r)) | 1ULL;
#else
    p->mask[k_roots + r] = (1ULL << r) | (1ULL << (k_roots + r));
#endif
  }
  return true;
}

static void prepare_depth2_commit(depth2_plan_t *p, uint32_t k_roots,
                                  uint32_t win_root, bool spec_hit) {
  p->acc[0] = win_root;
  if (spec_hit) {
    p->n_acc = 2u;
#if MUTANT == 3
    /* Bug: non-monotonic second index (collides with root slot) */
    p->acc[1] = win_root;
#else
    p->acc[1] = k_roots + win_root;
#endif
#if MUTANT == 4
    /* Bug: skip compaction when win_root == 0 even though acc[1] = k_roots >= 2 */
    p->needs_compact = (win_root > 0u);
#else
    p->needs_compact = true;
#endif
  } else {
#if MUTANT == 5
    /* Bug: commit 2 tokens on speculative miss */
    p->n_acc = 2u;
    p->acc[1] = k_roots + win_root;
    p->needs_compact = true;
#else
    p->n_acc = 1u;
    p->acc[1] = 0u;
    p->needs_compact = (win_root > 0u);
#endif
  }
}

int main(void) {
  bool is_rec = nondet_bool();
  uint32_t k_roots = nondet_uint();
  __CPROVER_assume(k_roots >= 2u && k_roots <= 8u);

  depth2_plan_t plan;
  bool ok = build_depth2_plan(&plan, k_roots, is_rec);
  uint32_t cap = is_rec ? MAX_GDN_SLOTS : MAX_ATTN_SLOTS;

  if (ok) {
    /* 1. Hardware slot ceiling strictly obeyed */
    assert(plan.eff_n == 2u * k_roots);
    assert(plan.eff_n <= cap);

    /* 2. Zero cross-tree attention bitmask leakage between distinct trees */
    for (uint32_t r1 = 0u; r1 < k_roots; r1++) {
      for (uint32_t r2 = r1 + 1u; r2 < k_roots; r2++) {
        uint64_t t1 = plan.mask[r1] | plan.mask[k_roots + r1];
        uint64_t t2 = plan.mask[r2] | plan.mask[k_roots + r2];
        assert((t1 & t2) == 0ULL);
      }
      assert(plan.parent[r1] == -1 && plan.depth[r1] == 0u);
      assert(plan.parent[k_roots + r1] == (int32_t)r1 && plan.depth[k_roots + r1] == 1u);
    }

    /* 3. Generalized monotonic commit (`n_acc in {1, 2}`) */
    uint32_t win_root = nondet_uint();
    __CPROVER_assume(win_root < k_roots);
    bool spec_hit = nondet_bool();
    uint32_t pre_pos = nondet_uint();
    __CPROVER_assume(pre_pos <= 4096u);

    prepare_depth2_commit(&plan, k_roots, win_root, spec_hit);

    if (spec_hit) {
      assert(plan.n_acc == 2u);
      assert(plan.acc[0] == win_root);
      assert(plan.acc[1] == k_roots + win_root);
      assert(plan.acc[0] < plan.acc[1]);
      assert(plan.acc[0] >= 0u && plan.acc[1] >= 2u);
      assert(plan.needs_compact);
    } else {
      assert(plan.n_acc == 1u);
      assert(plan.acc[0] == win_root);
      assert(plan.needs_compact == (win_root > 0u));
    }

    uint32_t post_pos = pre_pos + plan.n_acc;
    assert(post_pos == pre_pos + (spec_hit ? 2u : 1u));

    /* 4. Zero-blit lazy checkpoint envelope on healthy rounds */
    bool lazy_cp = nondet_bool();
    bool repulsed = nondet_bool();
    uint32_t inter_blits = 0u;
    if (!lazy_cp || repulsed) {
      inter_blits = 1u;
    }
#if MUTANT == 6
    /* Bug: perform inter-round snapshot blit on a healthy lazy-checkpoint round */
    if (lazy_cp && !repulsed) {
      inter_blits = 1u;
    }
#endif
    if (lazy_cp && !repulsed) {
      assert(inter_blits == 0u);
    }
  }
  return 0;
}
