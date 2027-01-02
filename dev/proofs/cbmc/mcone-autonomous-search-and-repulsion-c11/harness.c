/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Bounded C11 CBMC Model-Checking Harness for Autonomous Self-Expanding M-Cone
 * Beam-Tree Search (Live UMA Top-K Frontier Deduplication, Closed-Loop Bounded
 * Dead-Basin Orthogonal Repulsion, Zero Prompt Bloat, Tier-1 Proof-Frame
 * Certification, and Atomic Lineage Rollback).
 *
 * Red-team mutants (each MUST fail CBMC with rc=10):
 *   -DMUTANT_DUP_FRONTIER            (allow duplicate token in autonomous frontier)
 *   -DMUTANT_EXCEED_REPULSION_BUDGET (allow repulsions_used > max_repulsions)
 *   -DMUTANT_ALPHA_OUT_OF_RANGE      (allow alpha_bps outside [100, 250])
 *   -DMUTANT_PROMPT_BLOAT            (allow added_prompt_tokens > 0 on repulsion)
 *   -DMUTANT_DROP_CERT_MASK          (allow cert_mask < 0xFF)
 *   -DMUTANT_SKIP_ROLLBACK           (leave live_pos corrupted on failed round)
 */

#include <assert.h>
#include <stdint.h>

#define MAX_GDN_CAP      8u
#define MAX_ATTN_CAP     16u
#define MAX_REPULSIONS   2u
#define MIN_ALPHA_BPS    100u
#define MAX_ALPHA_BPS    250u
#define FULL_CERT_MASK   0xFFu
#define MAX_ROUNDS       4u

typedef struct {
  uint32_t requested_rounds;
  uint32_t rounds_executed;
  uint32_t certified_rounds;
  uint32_t is_recurrent;
  uint32_t max_repulsions;
  uint32_t repulsions_used;
  uint32_t added_prompt_tokens;
  uint32_t start_pos;
  uint32_t live_pos;
  uint32_t last_certified_pos;
  uint32_t total_committed_tokens;
  uint32_t post_ro_mode;
  uint32_t cur_digest;
  uint32_t digest_chain_intact;
  uint32_t failed_round_occurred;
  uint32_t rolled_back;
} autonomous_search_state_t;

extern uint32_t nondet_u32(void);

static uint32_t chain_digest(uint32_t prev, uint32_t round_idx,
                             uint32_t pos, uint32_t rep_used, uint32_t mask) {
  return (prev * 16777619u) ^ (round_idx + 1u) ^ (pos << 8) ^ (rep_used << 4) ^ mask;
}

static uint32_t verify_frontier_unique(const uint32_t *toks, uint32_t width, uint32_t vocab) {
  if (width < 2u || width > 8u || vocab < 2u) return 0u;
  for (uint32_t i = 0u; i < width; ++i) {
    if (toks[i] >= vocab) return 0u;
    for (uint32_t j = 0u; j < i; ++j) {
      if (toks[i] == toks[j]) {
#ifndef MUTANT_DUP_FRONTIER
        return 0u;
#endif
      }
    }
  }
  return 1u;
}

static void check_autonomous_search(void) {
  autonomous_search_state_t s;
  s.requested_rounds = (nondet_u32() % MAX_ROUNDS) + 1u;
  s.rounds_executed = 0u;
  s.certified_rounds = 0u;
  s.is_recurrent = nondet_u32() & 1u;
  s.max_repulsions = (nondet_u32() % MAX_REPULSIONS) + 1u;
  s.repulsions_used = 0u;
  s.added_prompt_tokens = 0u;
  s.start_pos = (nondet_u32() % 512u) + 8u;
  s.live_pos = s.start_pos;
  s.last_certified_pos = s.start_pos;
  s.total_committed_tokens = 0u;
  s.post_ro_mode = 0u;
  s.cur_digest = 0x811c9dc5u;
  s.digest_chain_intact = 1u;
  s.failed_round_occurred = 0u;
  s.rolled_back = 0u;

  uint32_t cap = s.is_recurrent ? MAX_GDN_CAP : MAX_ATTN_CAP;
  uint32_t vocab = 1024u;

  for (uint32_t r = 0u; r < s.requested_rounds; ++r) {
    uint32_t basin_hit = nondet_u32() & 1u;
    uint32_t alpha_bps = 150u;
    uint32_t repulsed_now = 0u;

    if (basin_hit) {
      uint32_t can_repel = (s.repulsions_used < s.max_repulsions) ? 1u : 0u;
#ifdef MUTANT_EXCEED_REPULSION_BUDGET
      can_repel = 1u;
#endif
      if (can_repel) {
        alpha_bps = MIN_ALPHA_BPS + (nondet_u32() % (MAX_ALPHA_BPS - MIN_ALPHA_BPS + 1u));
#ifdef MUTANT_ALPHA_OUT_OF_RANGE
        alpha_bps = 310u;
#endif
        s.repulsions_used += 1u;
        repulsed_now = 1u;
#ifdef MUTANT_PROMPT_BLOAT
        s.added_prompt_tokens += 4u;
#endif
        s.post_ro_mode = 0u;
      }
    }

    uint32_t width = (nondet_u32() % 4u) + 2u; /* 2..5 */
    uint32_t toks[8];
    for (uint32_t i = 0u; i < width; ++i) {
      toks[i] = nondet_u32() % vocab;
    }
    uint32_t frontier_ok = verify_frontier_unique(toks, width, vocab);
#ifdef MUTANT_DUP_FRONTIER
    if (width >= 2u) {
      toks[1] = toks[0];
      frontier_ok = verify_frontier_unique(toks, width, vocab);
    }
#endif

    uint32_t depth = (nondet_u32() & 1u) + 1u; /* 1 or 2 */
    uint32_t chunk_nodes = 1u + depth * 2u;
    if (chunk_nodes > cap) chunk_nodes = cap;
    uint32_t committed_len = depth + 1u; /* 2 or 3 */
    uint32_t inject_fail = (nondet_u32() & 7u) == 0u;

    /* Speculatively advance live_pos before certification gate. */
    uint32_t pre_pos = s.live_pos;
    s.live_pos = pre_pos + committed_len;

    uint32_t cert_mask = FULL_CERT_MASK;
#ifdef MUTANT_DROP_CERT_MASK
    cert_mask = 0xEFu;
#endif

    uint32_t alpha_ok = (!repulsed_now) || (alpha_bps >= MIN_ALPHA_BPS && alpha_bps <= MAX_ALPHA_BPS);
    uint32_t round_ok = (!inject_fail) && frontier_ok &&
                        (chunk_nodes >= 2u && chunk_nodes <= cap) &&
                        (s.repulsions_used <= s.max_repulsions) &&
                        (s.added_prompt_tokens == 0u) &&
                        alpha_ok &&
                        (cert_mask == FULL_CERT_MASK) &&
                        (s.post_ro_mode == 0u);

#ifdef MUTANT_DUP_FRONTIER
    /* Force mutant to attempt committing even when duplicate tokens exist. */
    if (!inject_fail) round_ok = 1u;
#endif
#ifdef MUTANT_EXCEED_REPULSION_BUDGET
    if (!inject_fail && basin_hit) round_ok = 1u;
#endif
#ifdef MUTANT_ALPHA_OUT_OF_RANGE
    if (!inject_fail && repulsed_now) round_ok = 1u;
#endif
#ifdef MUTANT_PROMPT_BLOAT
    if (!inject_fail && repulsed_now) round_ok = 1u;
#endif
#ifdef MUTANT_DROP_CERT_MASK
    if (!inject_fail) round_ok = 1u;
#endif

    if (!round_ok) {
      s.failed_round_occurred = 1u;
      s.rolled_back = 1u;
#ifndef MUTANT_SKIP_ROLLBACK
      s.live_pos = s.last_certified_pos;
#endif
      s.post_ro_mode = 0u;
      break;
    }

    /* Post-commit assertions on every accepted round. */
    for (uint32_t i = 0u; i < width; ++i) {
      for (uint32_t j = 0u; j < i; ++j) {
        assert(toks[i] != toks[j]);
      }
    }
    assert(s.repulsions_used <= s.max_repulsions);
    assert(s.repulsions_used <= MAX_REPULSIONS);
    assert(s.added_prompt_tokens == 0u);
    assert(!repulsed_now || (alpha_bps >= MIN_ALPHA_BPS && alpha_bps <= MAX_ALPHA_BPS));
    assert(cert_mask == FULL_CERT_MASK);

    uint32_t next_d = chain_digest(s.cur_digest, r, s.live_pos, s.repulsions_used, cert_mask);
    s.cur_digest = next_d;
    s.last_certified_pos = s.live_pos;
    s.total_committed_tokens += committed_len;
    s.rounds_executed += 1u;
    s.certified_rounds += 1u;
  }

  assert(s.certified_rounds == s.rounds_executed);
  assert(s.post_ro_mode == 0u);
  assert(s.digest_chain_intact == 1u);
  assert(s.added_prompt_tokens == 0u);
  assert(s.repulsions_used <= MAX_REPULSIONS);
  assert(s.live_pos == s.last_certified_pos);
  assert(s.live_pos == s.start_pos + s.total_committed_tokens);
  if (s.failed_round_occurred) {
    assert(s.rolled_back == 1u);
  } else {
    assert(s.rolled_back == 0u);
    assert(s.rounds_executed == s.requested_rounds);
  }
}

int main(void) {
  check_autonomous_search();
  return 0;
}
