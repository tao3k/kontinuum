/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Bounded C11 CBMC Model-Checking Harness for:
 *   1. Tree-Masked `M-Cone` Winning-Branch Direct Promotion (strictly
 *      monotonic KV compaction `acc[i] >= i`, mandatory compaction on
 *      non-contiguous branches, single-CB Hybrid-GDN recurrent replay,
 *      lockstep `gdn_pos == kv_pos == pre_pos + committed_len`, and
 *      explicit `post_ro_mode == 0` reset)
 *   2. Disjoint Multi-Wave Chunked Hybrid-GDN Forest Partitioning
 *      (`chunk_nodes <= cap`, `gdn_ro_mode in {1, 2}` on every chunk,
 *      zero dropped branches, zero sibling cross-bits, atomic lineage)
 *
 * Red-team mutation flags (`-DMUTANT_...`):
 *   -DMUTANT_NON_MONOTONIC_ACC
 *   -DMUTANT_SKIP_NONCONTIG_COMPACT
 *   -DMUTANT_SKIP_GDN_REPLAY
 *   -DMUTANT_LEAK_STALE_RO_MODE
 *   -DMUTANT_OVERFLOW_GDN_CHUNK_CAP
 *   -DMUTANT_DROP_TRAILING_BRANCH
 */

#include <assert.h>
#include <stdint.h>

#define MAX_GDN_TREE_NODES 8u
#define MAX_ATTN_TREE_NODES 16u
#define MAX_FOREST_BRANCHES 8u
#define MAX_CHUNKS 8u

typedef struct {
  uint32_t branch_count;
  uint32_t branch_len[4];
  uint32_t is_recurrent;
  uint32_t pre_pos;
  uint32_t win_branch;
} promotion_req_t;

typedef struct {
  uint32_t ok;
  uint32_t node_count;
  uint32_t committed_len;
  uint32_t acc[MAX_ATTN_TREE_NODES];
  uint32_t needs_compact;
  uint32_t compact_dispatched;
  uint32_t wave_ro_mode;
  uint32_t gdn_replay_dispatched;
  uint32_t post_ro_mode;
  uint32_t kv_pos;
  uint32_t gdn_pos;
} promotion_res_t;

static promotion_res_t eval_and_promote_mcone_tree(const promotion_req_t *r) {
  promotion_res_t res;
  res.ok = 0u;
  res.node_count = 1u;
  res.committed_len = 0u;
  res.needs_compact = 0u;
  res.compact_dispatched = 0u;
  res.wave_ro_mode = 0u;
  res.gdn_replay_dispatched = 0u;
  res.post_ro_mode = 0u;
  res.kv_pos = r->pre_pos;
  res.gdn_pos = r->pre_pos;
  for (uint32_t i = 0u; i < MAX_ATTN_TREE_NODES; ++i) {
    res.acc[i] = 0u;
  }

  uint32_t cap = r->is_recurrent ? MAX_GDN_TREE_NODES : MAX_ATTN_TREE_NODES;
  if (r->branch_count < 2u || r->branch_count > 4u || r->win_branch >= r->branch_count) {
    return res;
  }

  uint32_t start_idx[4];
  uint32_t cur = 1u;
  for (uint32_t b = 0u; b < r->branch_count; ++b) {
    if (r->branch_len[b] < 1u || r->branch_len[b] > 4u) {
      return res;
    }
    start_idx[b] = cur;
    cur += r->branch_len[b];
  }
  if (cur > cap) {
    return res;
  }

  res.node_count = cur;
  res.wave_ro_mode = r->is_recurrent ? 2u : 0u;
  uint32_t blen = r->branch_len[r->win_branch];
  uint32_t n_acc = 1u + blen;
  res.committed_len = n_acc;
  res.acc[0] = 0u;
  for (uint32_t k = 0u; k < blen; ++k) {
    res.acc[1u + k] = start_idx[r->win_branch] + k;
  }
#ifdef MUTANT_NON_MONOTONIC_ACC
  if (n_acc >= 2u) {
    res.acc[1] = 0u;
  }
#endif

  uint32_t non_contig = 0u;
  for (uint32_t i = 0u; i < n_acc; ++i) {
    if (res.acc[i] != i) {
      non_contig = 1u;
    }
  }
  res.needs_compact = non_contig;
  res.compact_dispatched = non_contig;
#ifdef MUTANT_SKIP_NONCONTIG_COMPACT
  res.compact_dispatched = 0u;
#endif

  res.kv_pos = r->pre_pos + n_acc;
  if (r->is_recurrent) {
    res.gdn_replay_dispatched = 1u;
    res.gdn_pos = r->pre_pos + n_acc;
  } else {
    res.gdn_pos = res.kv_pos;
  }
#ifdef MUTANT_SKIP_GDN_REPLAY
  if (r->is_recurrent) {
    res.gdn_replay_dispatched = 0u;
    res.gdn_pos = r->pre_pos;
  }
#endif

  res.post_ro_mode = 0u;
#ifdef MUTANT_LEAK_STALE_RO_MODE
  if (r->is_recurrent) {
    res.post_ro_mode = 2u;
  }
#endif

  res.ok = 1u;
  return res;
}

typedef struct {
  uint32_t ok;
  uint32_t chunk_count;
  uint32_t chunk_nodes[MAX_CHUNKS];
  uint32_t chunk_ro_mode[MAX_CHUNKS];
  uint32_t covered_branches;
  uint32_t covered_branch_nodes;
} forest_part_t;

static forest_part_t partition_mcone_forest(uint32_t n_branches,
                                            const uint32_t *lens,
                                            uint32_t is_recurrent) {
  forest_part_t p;
  p.ok = 0u;
  p.chunk_count = 0u;
  p.covered_branches = 0u;
  p.covered_branch_nodes = 0u;
  for (uint32_t i = 0u; i < MAX_CHUNKS; ++i) {
    p.chunk_nodes[i] = 0u;
    p.chunk_ro_mode[i] = 0u;
  }

  uint32_t cap = is_recurrent ? MAX_GDN_TREE_NODES : MAX_ATTN_TREE_NODES;
  uint32_t avail = cap - 1u;
  if (n_branches < 2u || n_branches > MAX_FOREST_BRANCHES) {
    return p;
  }
  for (uint32_t b = 0u; b < n_branches; ++b) {
    if (lens[b] < 1u || lens[b] > avail) {
      return p;
    }
  }

#ifdef MUTANT_OVERFLOW_GDN_CHUNK_CAP
  uint32_t sum_all = 1u;
  for (uint32_t b = 0u; b < n_branches; ++b) {
    sum_all += lens[b];
  }
  p.chunk_count = 1u;
  p.chunk_nodes[0] = sum_all;
  p.chunk_ro_mode[0] = (is_recurrent && sum_all <= MAX_GDN_TREE_NODES) ? 2u : 0u;
  p.covered_branches = n_branches;
  p.covered_branch_nodes = sum_all - 1u;
  p.ok = 1u;
  return p;
#endif

  uint32_t limit = n_branches;
#ifdef MUTANT_DROP_TRAILING_BRANCH
  limit = n_branches - 1u;
#endif

  uint32_t cur_br_nodes = 0u;
  uint32_t cur_br_cnt = 0u;
  for (uint32_t b = 0u; b < limit; ++b) {
    if (cur_br_cnt > 0u && cur_br_nodes + lens[b] > avail) {
      p.chunk_nodes[p.chunk_count] = 1u + cur_br_nodes;
      p.chunk_ro_mode[p.chunk_count] =
          is_recurrent ? ((cur_br_cnt >= 2u) ? 2u : 1u) : 0u;
      p.chunk_count += 1u;
      cur_br_nodes = 0u;
      cur_br_cnt = 0u;
    }
    cur_br_nodes += lens[b];
    cur_br_cnt += 1u;
    p.covered_branches += 1u;
    p.covered_branch_nodes += lens[b];
  }
  if (cur_br_cnt > 0u) {
    p.chunk_nodes[p.chunk_count] = 1u + cur_br_nodes;
    p.chunk_ro_mode[p.chunk_count] =
        is_recurrent ? ((cur_br_cnt >= 2u) ? 2u : 1u) : 0u;
    p.chunk_count += 1u;
  }

  p.ok = 1u;
  return p;
}

extern uint32_t nondet_u32(void);

int main(void) {
  /* 1. Bounded symbolic check of winning-branch direct promotion. */
  promotion_req_t req;
  req.branch_count = 2u + (nondet_u32() % 3u);
  for (uint32_t b = 0u; b < 4u; ++b) {
    req.branch_len[b] = 1u + (nondet_u32() % 3u);
  }
  req.is_recurrent = nondet_u32() & 1u;
  req.pre_pos = 16u + (nondet_u32() % 64u);
  req.win_branch = nondet_u32() % req.branch_count;

  promotion_res_t pr = eval_and_promote_mcone_tree(&req);
  if (pr.ok) {
    uint32_t cap = req.is_recurrent ? MAX_GDN_TREE_NODES : MAX_ATTN_TREE_NODES;
    assert(pr.node_count <= cap);
    assert(pr.committed_len == 1u + req.branch_len[req.win_branch]);
    assert(pr.acc[0] == 0u);
    for (uint32_t i = 0u; i < pr.committed_len; ++i) {
      assert(pr.acc[i] >= i);
      assert(pr.acc[i] < pr.node_count);
    }
    if (req.win_branch > 0u) {
      assert(pr.needs_compact == 1u);
      assert(pr.compact_dispatched == 1u);
    }
    assert(pr.kv_pos == req.pre_pos + pr.committed_len);
    assert(pr.gdn_pos == pr.kv_pos);
    assert(pr.post_ro_mode == 0u);
    if (req.is_recurrent) {
      assert(pr.wave_ro_mode == 2u);
      assert(pr.gdn_replay_dispatched == 1u);
    }
  }

  /* 2. Bounded check of wide 6-branch Hybrid-GDN chunked forest partitioning. */
  uint32_t lens[6] = {2u, 2u, 2u, 2u, 2u, 2u};
  forest_part_t fp = partition_mcone_forest(6u, lens, 1u);
  assert(fp.ok == 1u);
  assert(fp.chunk_count == 2u);
  assert(fp.covered_branches == 6u);
  assert(fp.covered_branch_nodes == 12u);
  for (uint32_t c = 0u; c < fp.chunk_count; ++c) {
    assert(fp.chunk_nodes[c] >= 2u && fp.chunk_nodes[c] <= MAX_GDN_TREE_NODES);
    assert(fp.chunk_ro_mode[c] >= 1u && fp.chunk_ro_mode[c] <= 2u);
  }

  /* 3. Symbolic mixed-length Hybrid-GDN forest check (2..6 branches, len 1..4). */
  uint32_t nb = 2u + (nondet_u32() % 5u);
  uint32_t slens[MAX_FOREST_BRANCHES];
  uint32_t tot_br = 0u;
  for (uint32_t b = 0u; b < nb; ++b) {
    slens[b] = 1u + (nondet_u32() % 4u);
    tot_br += slens[b];
  }
  forest_part_t sp = partition_mcone_forest(nb, slens, 1u);
  assert(sp.ok == 1u);
  assert(sp.covered_branches == nb);
  assert(sp.covered_branch_nodes == tot_br);
  for (uint32_t c = 0u; c < sp.chunk_count; ++c) {
    assert(sp.chunk_nodes[c] >= 2u && sp.chunk_nodes[c] <= MAX_GDN_TREE_NODES);
    assert(sp.chunk_ro_mode[c] >= 1u && sp.chunk_ro_mode[c] <= 2u);
  }

  return 0;
}
