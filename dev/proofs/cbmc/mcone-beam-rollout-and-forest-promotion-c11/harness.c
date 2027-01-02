/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Bounded C11 CBMC Model-Checking Harness for Wide-Forest Direct M-Cone
 * Promotion (Fast-Path Final-Chunk 1CB vs General-Path Targeted Advance) and
 * Multi-Round Certified Beam-Tree Rollout (Digest Chain & Atomic Rollback).
 *
 * Red-team mutants (each MUST fail CBMC with rc=10):
 *   -DMUTANT_FASTPATH_NONFINAL   (allow fast-path on non-final chunk)
 *   -DMUTANT_SKIP_CERT_MASK      (allow incomplete cert_mask < 0xFF)
 *   -DMUTANT_DROP_DIGEST_CHAIN   (break inter-round cryptographic digest chain)
 *   -DMUTANT_SKIP_ROLLBACK       (leave corrupted pos when a round fails)
 *   -DMUTANT_EXCEED_GDN_CAP      (allow recurrent chunk > 8 nodes)
 *   -DMUTANT_SKIP_POST_RO_RESET  (leave gdn_ro_mode != 0 after promotion)
 */

#include <assert.h>
#include <stdint.h>

#define MAX_GDN_CAP  8u
#define MAX_ATTN_CAP 16u
#define FULL_CERT_MASK 0xFFu
#define MAX_ROUNDS 4u

typedef struct {
  uint32_t branch_count;
  uint32_t chunk_count;
  uint32_t max_chunk_nodes;
  uint32_t is_recurrent;
  uint32_t min_chunk_ro_mode;
  uint32_t selected_branch_idx;
  uint32_t selected_chunk_idx;
  uint32_t fast_path_used;
  uint32_t extra_forward_waves;
  uint32_t pre_pos;
  uint32_t committed_len;
  uint32_t kv_pos;
  uint32_t gdn_pos;
  uint32_t post_ro_mode;
  uint32_t cert_mask;
} wide_forest_promotion_t;

typedef struct {
  uint32_t max_rounds;
  uint32_t rounds_executed;
  uint32_t certified_rounds;
  uint32_t start_pos;
  uint32_t live_pos;
  uint32_t last_certified_pos;
  uint32_t post_ro_mode;
  uint32_t prev_digest;
  uint32_t cur_digest;
  uint32_t digest_chain_intact;
  uint32_t failed_round_occurred;
  uint32_t rolled_back;
} beam_rollout_state_t;

extern uint32_t nondet_u32(void);

static uint32_t step_digest(uint32_t prev, uint32_t round_idx,
                            uint32_t pre_pos, uint32_t post_pos,
                            uint32_t cert_mask) {
  uint32_t h = prev ^ 0x9e3779b9u;
  h = (h * 16777619u) ^ (round_idx + 1u);
  h = (h * 16777619u) ^ pre_pos;
  h = (h * 16777619u) ^ post_pos;
  h = (h * 16777619u) ^ cert_mask;
  return h | 1u;
}

static int run_wide_forest_promotion(wide_forest_promotion_t *f) {
  uint32_t cap = f->is_recurrent ? MAX_GDN_CAP : MAX_ATTN_CAP;
#ifdef MUTANT_EXCEED_GDN_CAP
  if (f->is_recurrent) cap = 10u;
#endif
  if (f->branch_count < 2u || f->chunk_count < 1u) return -4;
  if (f->max_chunk_nodes > cap) return -4;
  if (f->selected_branch_idx >= f->branch_count) return -6;
  if (f->selected_chunk_idx >= f->chunk_count) return -6;
  if (f->committed_len < 2u || f->committed_len > cap) return -6;
  if (f->is_recurrent && (f->min_chunk_ro_mode < 1u || f->min_chunk_ro_mode > 2u)) return -5;

  uint32_t is_final_chunk = ((f->selected_chunk_idx + 1u) == f->chunk_count) ? 1u : 0u;
#ifdef MUTANT_FASTPATH_NONFINAL
  f->fast_path_used = 1u;
  f->extra_forward_waves = 0u;
#else
  if (is_final_chunk) {
    f->fast_path_used = 1u;
    f->extra_forward_waves = 0u;
  } else {
    f->fast_path_used = 0u;
    f->extra_forward_waves = 1u;
  }
#endif

  f->kv_pos = f->pre_pos + f->committed_len;
  f->gdn_pos = f->kv_pos;
#ifdef MUTANT_SKIP_POST_RO_RESET
  f->post_ro_mode = f->is_recurrent ? 2u : 0u;
#else
  f->post_ro_mode = 0u;
#endif

#ifdef MUTANT_SKIP_CERT_MASK
  f->cert_mask = 0x7Fu;
#else
  f->cert_mask = FULL_CERT_MASK;
#endif
  return 0;
}

static void check_wide_forest_promotion(void) {
  wide_forest_promotion_t f;
  f.branch_count = nondet_u32();
  f.chunk_count = nondet_u32();
  f.max_chunk_nodes = nondet_u32();
  f.is_recurrent = nondet_u32() & 1u;
  f.min_chunk_ro_mode = nondet_u32();
  f.selected_branch_idx = nondet_u32();
  f.selected_chunk_idx = nondet_u32();
  f.pre_pos = nondet_u32();
  f.committed_len = nondet_u32();
  f.fast_path_used = 0u;
  f.extra_forward_waves = 0u;
  f.kv_pos = f.pre_pos;
  f.gdn_pos = f.pre_pos;
  f.post_ro_mode = 0u;
  f.cert_mask = 0u;

  __CPROVER_assume(f.branch_count >= 2u && f.branch_count <= 12u);
  __CPROVER_assume(f.chunk_count >= 1u && f.chunk_count <= 4u);
  __CPROVER_assume(f.max_chunk_nodes >= 2u && f.max_chunk_nodes <= 16u);
  __CPROVER_assume(f.pre_pos <= 4096u);
  __CPROVER_assume(f.committed_len >= 2u && f.committed_len <= 16u);
  __CPROVER_assume(f.min_chunk_ro_mode <= 2u);
  __CPROVER_assume(f.selected_branch_idx < f.branch_count);
  __CPROVER_assume(f.selected_chunk_idx < f.chunk_count);

  int rc = run_wide_forest_promotion(&f);
  if (rc == 0) {
    assert(f.max_chunk_nodes <= (f.is_recurrent ? MAX_GDN_CAP : MAX_ATTN_CAP));
    if (f.fast_path_used) {
      assert(f.selected_chunk_idx + 1u == f.chunk_count);
      assert(f.extra_forward_waves == 0u);
    } else {
      assert(f.extra_forward_waves <= 1u);
    }
    assert(f.kv_pos == f.pre_pos + f.committed_len);
    assert(f.gdn_pos == f.kv_pos);
    assert(f.post_ro_mode == 0u);
    assert(f.cert_mask == FULL_CERT_MASK);
  }
}

static void check_multi_round_beam_rollout(void) {
  beam_rollout_state_t st;
  st.max_rounds = nondet_u32();
  st.start_pos = nondet_u32();
  __CPROVER_assume(st.max_rounds >= 1u && st.max_rounds <= MAX_ROUNDS);
  __CPROVER_assume(st.start_pos <= 1024u);

  st.rounds_executed = 0u;
  st.certified_rounds = 0u;
  st.live_pos = st.start_pos;
  st.last_certified_pos = st.start_pos;
  st.post_ro_mode = 0u;
  st.prev_digest = 0x517cc1b7u;
  st.cur_digest = st.prev_digest;
  st.digest_chain_intact = 1u;
  st.failed_round_occurred = 0u;
  st.rolled_back = 0u;

  for (uint32_t r = 0u; r < st.max_rounds; r++) {
    uint32_t fail_this_round = nondet_u32() & 1u;
    uint32_t clen = nondet_u32();
    __CPROVER_assume(clen >= 2u && clen <= 6u);

    uint32_t pre_pos = st.live_pos;
    if (fail_this_round) {
      st.failed_round_occurred = 1u;
#ifdef MUTANT_SKIP_ROLLBACK
      st.live_pos = pre_pos + clen;
      st.rolled_back = 0u;
#else
      st.live_pos = st.last_certified_pos;
      st.post_ro_mode = 0u;
      st.rolled_back = 1u;
#endif
      break;
    }

    st.live_pos = pre_pos + clen;
    st.post_ro_mode = 0u;
    uint32_t expected_next = step_digest(st.cur_digest, r, pre_pos, st.live_pos, FULL_CERT_MASK);
    st.prev_digest = st.cur_digest;
#ifdef MUTANT_DROP_DIGEST_CHAIN
    st.cur_digest = 0u;
#else
    st.cur_digest = expected_next;
#endif
    if (st.cur_digest != expected_next) {
      st.digest_chain_intact = 0u;
    }
    st.last_certified_pos = st.live_pos;
    st.rounds_executed += 1u;
    st.certified_rounds += 1u;
  }

  assert(st.certified_rounds == st.rounds_executed);
  assert(st.digest_chain_intact == 1u);
  assert(st.post_ro_mode == 0u);
  if (st.failed_round_occurred) {
    assert(st.rolled_back == 1u);
    assert(st.live_pos == st.last_certified_pos);
  } else {
    assert(st.rounds_executed == st.max_rounds);
    assert(st.live_pos >= st.start_pos + 2u * st.rounds_executed);
    assert(st.live_pos == st.last_certified_pos);
  }
}

int main(void) {
  check_wide_forest_promotion();
  check_multi_round_beam_rollout();
  return 0;
}
