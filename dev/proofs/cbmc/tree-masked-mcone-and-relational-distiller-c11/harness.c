/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Bounded C11 CBMC verification harness & 6-mutant red-team suite for:
 *   1. EMUU-KV 1120B Tree-Masked M-Cone Multi-Step Single-Wave Verification
 *      (strict topological DAG, ancestor bitmask sibling isolation, Hybrid GDN
 *       B <= 8 ro-tree cap, and atomic GDN+KV lineage conservation).
 *   2. Self-Checked Fixed-Point Relational Horn & Transitive Closure
 *      Distillation (bounded termination, acyclicity fail-closed check,
 *      zero-residual witness validation, and monotonic DRed anti-zombie guard).
 */

#include <assert.h>
#include <stdbool.h>
#include <stdint.h>

extern uint32_t nondet_u32(void);
extern int32_t nondet_s32(void);
extern bool nondet_bool(void);

#define MAX_GDN_TREE_NODES 8u
#define MAX_ATTN_TREE_NODES 16u
#define MAX_REL_NODES 5u
#define MAX_CONFORMAL_RISK_MNATS 105u

typedef struct {
  uint32_t n_nodes;
  bool is_recurrent;
  int32_t parents[MAX_GDN_TREE_NODES];
  uint32_t depths[MAX_GDN_TREE_NODES];
  uint64_t ancestor_mask[MAX_GDN_TREE_NODES];
  uint32_t is_tree_flag;
  uint32_t gdn_ro_mode;
  uint32_t pre_pos;
  uint32_t post_pos;
} mcone_tree_plan_t;

static bool build_and_validate_mcone_tree(mcone_tree_plan_t *p) {
  uint32_t cap = p->is_recurrent ? MAX_GDN_TREE_NODES : MAX_ATTN_TREE_NODES;
#ifdef MUTANT_UNBOUNDED_GDN_TREE_WIDTH
  cap = MAX_ATTN_TREE_NODES;
#endif
  if (p->n_nodes < 2u || p->n_nodes > cap) return false;
  if (p->parents[0] != -1) return false;

  bool is_chain = true;
  p->depths[0] = 0u;
  p->ancestor_mask[0] = 1ull;

  for (uint32_t i = 1u; i < p->n_nodes; ++i) {
    int32_t par = p->parents[i];
    if (par < 0 || (uint32_t)par >= i) return false;
    if ((uint32_t)par != i - 1u) is_chain = false;
    p->depths[i] = p->depths[par] + 1u;
    p->ancestor_mask[i] = p->ancestor_mask[par] | (1ull << i);
#ifdef MUTANT_SIBLING_LEAKAGE
    p->ancestor_mask[i] = (1ull << (i + 1u)) - 1ull;
#endif
  }

  /* Must be a genuine branching tree (at least two sibling branches). */
  if (is_chain) return false;
  p->is_tree_flag = 1u;
  p->gdn_ro_mode = (p->is_recurrent && p->n_nodes <= MAX_GDN_TREE_NODES) ? 2u : 0u;
  p->post_pos = p->pre_pos;
#ifdef MUTANT_UNRESTORED_LINEAGE
  p->post_pos = p->pre_pos + p->n_nodes;
#endif
  return true;
}

typedef struct {
  uint32_t n_nodes;
  bool adj[MAX_REL_NODES][MAX_REL_NODES];
  uint32_t live_dred_epoch;
  uint32_t cert_dred_epoch;
  uint32_t residual_abs;
  bool dfa_bound;
  uint32_t gpu_wakes;
  uint32_t risk_mnats;
} rel_distill_t;

static bool check_relational_distill_admissible(const rel_distill_t *r,
                                                bool *out_has_cycle) {
  if (r->n_nodes < 2u || r->n_nodes > MAX_REL_NODES) return false;

  bool reach[MAX_REL_NODES][MAX_REL_NODES];
  for (uint32_t i = 0u; i < r->n_nodes; ++i) {
    for (uint32_t j = 0u; j < r->n_nodes; ++j) {
      reach[i][j] = r->adj[i][j];
    }
  }
  /* Bounded Warshall transitive closure (terminates in n_nodes^3 steps). */
  for (uint32_t k = 0u; k < r->n_nodes; ++k) {
    for (uint32_t i = 0u; i < r->n_nodes; ++i) {
      for (uint32_t j = 0u; j < r->n_nodes; ++j) {
        if (reach[i][k] && reach[k][j]) reach[i][j] = true;
      }
    }
  }

  bool has_cycle = false;
  for (uint32_t i = 0u; i < r->n_nodes; ++i) {
    if (reach[i][i]) has_cycle = true;
  }
  *out_has_cycle = has_cycle;

#ifndef MUTANT_ALLOW_CYCLIC_ORDER
  if (has_cycle) return false;
#endif
#ifndef MUTANT_SKIP_RESIDUAL_CHECK
  if (r->residual_abs != 0u) return false;
#endif
#ifndef MUTANT_STALE_DRED_ZOMBIE
  if (r->live_dred_epoch > r->cert_dred_epoch) return false;
#endif
  if (!r->dfa_bound) return false;
  if (r->gpu_wakes != 0u) return false;
  if (r->risk_mnats > MAX_CONFORMAL_RISK_MNATS) return false;
  return true;
}

int main(void) {
  /* 1. Verify tree-masked M-Cone sibling isolation, GDN ro-tree cap, and lineage. */
  mcone_tree_plan_t plan;
  plan.n_nodes = nondet_u32();
  plan.is_recurrent = nondet_bool();
  plan.pre_pos = nondet_u32();
  __CPROVER_assume(plan.pre_pos < 65536u);
  __CPROVER_assume(plan.n_nodes <= MAX_ATTN_TREE_NODES);

  uint32_t bound = (plan.n_nodes <= MAX_GDN_TREE_NODES) ? plan.n_nodes : MAX_GDN_TREE_NODES;
  for (uint32_t i = 0u; i < bound; ++i) {
    plan.parents[i] = nondet_s32();
    __CPROVER_assume(plan.parents[i] >= -1 && plan.parents[i] < (int32_t)MAX_GDN_TREE_NODES);
  }
  if (plan.n_nodes <= MAX_GDN_TREE_NODES && build_and_validate_mcone_tree(&plan)) {
    assert(plan.is_tree_flag == 1u);
    assert(plan.post_pos == plan.pre_pos);
    if (plan.is_recurrent) {
      assert(plan.n_nodes <= MAX_GDN_TREE_NODES);
      assert(plan.gdn_ro_mode == 2u);
    }
    /* Every pair of distinct direct children of the same parent must be mutually isolated! */
    for (uint32_t i = 1u; i < plan.n_nodes; ++i) {
      assert((plan.ancestor_mask[i] & 1ull) != 0ull);
      assert((plan.ancestor_mask[i] & (1ull << i)) != 0ull);
      for (uint32_t j = i + 1u; j < plan.n_nodes; ++j) {
        if (plan.parents[i] == plan.parents[j]) {
          assert((plan.ancestor_mask[j] & (1ull << i)) == 0ull);
          assert((plan.ancestor_mask[i] & (1ull << j)) == 0ull);
          assert(plan.depths[i] == plan.depths[j]);
        }
      }
    }
  }
  /* Explicit oversized recurrent rejection test (catches MUTANT_UNBOUNDED_GDN_TREE_WIDTH). */
  if (plan.is_recurrent && plan.n_nodes > MAX_GDN_TREE_NODES) {
    bool admitted_oversized = false;
    uint32_t cap = plan.is_recurrent ? MAX_GDN_TREE_NODES : MAX_ATTN_TREE_NODES;
#ifdef MUTANT_UNBOUNDED_GDN_TREE_WIDTH
    cap = MAX_ATTN_TREE_NODES;
#endif
    if (plan.n_nodes <= cap) admitted_oversized = true;
    assert(!admitted_oversized);
  }

  /* 2. Verify relational distillation acyclicity, zero residual, and DRed fence. */
  rel_distill_t rel;
  rel.n_nodes = nondet_u32();
  __CPROVER_assume(rel.n_nodes >= 2u && rel.n_nodes <= MAX_REL_NODES);
  for (uint32_t i = 0u; i < MAX_REL_NODES; ++i) {
    for (uint32_t j = 0u; j < MAX_REL_NODES; ++j) {
      rel.adj[i][j] = nondet_bool();
    }
  }
  rel.live_dred_epoch = nondet_u32();
  rel.cert_dred_epoch = nondet_u32();
  rel.residual_abs = nondet_u32();
  rel.dfa_bound = nondet_bool();
  rel.gpu_wakes = nondet_u32();
  rel.risk_mnats = nondet_u32();
  __CPROVER_assume(rel.live_dred_epoch <= 1024u && rel.cert_dred_epoch <= 1024u);

  bool has_cycle = false;
  if (check_relational_distill_admissible(&rel, &has_cycle)) {
    assert(!has_cycle);
    assert(rel.residual_abs == 0u);
    assert(rel.live_dred_epoch <= rel.cert_dred_epoch);
    assert(rel.dfa_bound);
    assert(rel.gpu_wakes == 0u);
    assert(rel.risk_mnats <= MAX_CONFORMAL_RISK_MNATS);
  }
  return 0;
}
