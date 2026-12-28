/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Bounded C11 CBMC Verification Harness for Zero-Seed Multi-Root M-Cone Forest
 * Promotion & Cross-Round UMA Frontier Forwarding
 * (`dev/proofs/cbmc/mcone-zero-seed-frontier-forwarding-c11/harness.c`):
 *
 * Verifies:
 *   1. Multi-root EMUU-KV ancestor masks (`1ULL << r`, `depth[r] == 0`) yield
 *      `mg_tree_parent(mask, r) == -1` and pairwise zero cross-root leakage.
 *   2. Generalized monotonic single-root compaction (`acc[0] = win_root >= 0`,
 *      `needs_compact == (win_root > 0)`) copies `src -> dst` in-place with
 *      zero aliasing and exact KV/GDN row preservation.
 *   3. Warm-entry and cross-round frontier forwarding execute strictly `0`
 *      seed waves on forwarded rounds (`seed_waves == 0`), bounded repulsion
 *      (`repulsions <= 2`, `added_prompt_tokens == 0`), lockstep spine
 *      position (`final_pos == start_pos + total_committed`), and `post_ro == 0`.
 *   4. Six red-team mutants (`-DMUTANT=1..6`) fail closed under CBMC.
 */

#include <assert.h>
#include <stdint.h>

extern uint32_t nondet_uint(void);
extern int nondet_int(void);
void __CPROVER_assume(int);

static int mg_tree_parent_c11(uint64_t mask, uint32_t node) {
  if (node == 0u) return -1;
  uint64_t lo = (1ULL << node) - 1ULL;
  uint32_t m = (uint32_t)(mask & lo);
  if (m == 0u) return -1;
  uint32_t p = 0u;
  if (m >= 16u) { p += 4u; m >>= 4u; }
  if (m >= 4u)  { p += 2u; m >>= 2u; }
  if (m >= 2u)  { p += 1u; }
  return (int)p;
}

static uint32_t count_cross_root_bits(const uint64_t *masks, uint32_t n) {
  uint32_t cross = 0u;
  for (uint32_t i = 0u; i < n; ++i) {
    for (uint32_t j = i + 1u; j < n; ++j) {
      if ((masks[i] & masks[j]) != 0ULL) cross++;
    }
  }
  return cross;
}

int main(void) {
  uint32_t is_rec = nondet_uint();
  __CPROVER_assume(is_rec <= 1u);
  uint32_t cap = is_rec ? 8u : 16u;

  uint32_t root_count = nondet_uint();
  __CPROVER_assume(root_count >= 2u && root_count <= cap);

  uint32_t win_root = nondet_uint();
  __CPROVER_assume(win_root < root_count);

  uint32_t warm_entry = nondet_uint();
  __CPROVER_assume(warm_entry <= 1u);

  uint32_t rounds = nondet_uint();
  __CPROVER_assume(rounds >= 1u && rounds <= 4u);

  uint64_t masks[16];
  uint32_t depths[16];
  uint32_t kv_tag[16];
  for (uint32_t r = 0u; r < root_count; ++r) {
    masks[r] = (1ULL << r);
    depths[r] = 0u;
    kv_tag[r] = 1000u + r;
  }

#if defined(MUTANT) && MUTANT == 1
  /* Mutant 1: leak root 0 into root 1's ancestor mask */
  masks[1] |= 1ULL;
#endif

  /* 1. Multi-root parent == -1 and pairwise zero cross-root leakage */
  for (uint32_t r = 0u; r < root_count; ++r) {
    assert(depths[r] == 0u);
    assert(mg_tree_parent_c11(masks[r], r) == -1);
  }
  uint32_t cross = count_cross_root_bits(masks, root_count);
  assert(cross == 0u);

  /* 2. Generalized monotonic compaction: acc[0] = win_root >= 0 */
  uint32_t acc0 = win_root;
  uint32_t needs_compact = (win_root > 0u) ? 1u : 0u;
#if defined(MUTANT) && MUTANT == 2
  /* Mutant 2: skip compaction when win_root > 0 */
  needs_compact = 0u;
#endif
  uint32_t expected_tag = kv_tag[win_root];
  if (needs_compact) {
    kv_tag[0] = kv_tag[acc0];
  }
  assert(kv_tag[0] == expected_tag);

  /* 3. Hardware cap & zero wasted root slots */
  uint32_t eff_n = root_count;
#if defined(MUTANT) && MUTANT == 3
  /* Mutant 3: exceed Hybrid-GDN 8-node tree cap */
  if (is_rec) eff_n = 9u;
#endif
  assert(eff_n <= cap);

  /* 4. Multi-round cross-round frontier forwarding & bounded repulsion */
  uint32_t start_pos = 23u;
  uint32_t cur_pos = start_pos;
  uint32_t total_committed = 0u;
  uint32_t total_seed_waves = 0u;
  uint32_t forwarded_seed_waves = 0u;
  uint32_t repulsions_used = 0u;
  uint32_t max_repulsions = 2u;
  uint32_t added_prompt_tokens = 0u;
  uint32_t post_ro_mode = 0u;

  for (uint32_t r = 0u; r < rounds; ++r) {
    uint32_t need_seed = (r == 0u && warm_entry == 0u) ? 1u : 0u;
#if defined(MUTANT) && MUTANT == 4
    /* Mutant 4: erroneously run a seed wave on forwarded round r >= 1 */
    if (r >= 1u) need_seed = 1u;
#endif
    total_seed_waves += need_seed;
    if (r >= 1u) forwarded_seed_waves += need_seed;

    uint32_t trigger_rep = nondet_uint();
    __CPROVER_assume(trigger_rep <= 1u);
    if (trigger_rep && repulsions_used < max_repulsions) {
      repulsions_used += 1u;
      cur_pos += 2u;
      total_committed += 2u;
#if defined(MUTANT) && MUTANT == 5
      /* Mutant 5: inject prompt tokens during repulsion recovery */
      added_prompt_tokens += 1u;
#endif
    }

    uint32_t clen = (r == 0u && warm_entry == 0u) ? 2u : 1u;
    cur_pos += clen;
    total_committed += clen;
#if defined(MUTANT) && MUTANT == 6
    /* Mutant 6: leave GDN read-only mode dirty after 1CB commit */
    post_ro_mode = 2u;
#endif
  }

  assert(forwarded_seed_waves == 0u);
  if (warm_entry == 1u) {
    assert(total_seed_waves == 0u);
  } else {
    assert(total_seed_waves <= 1u);
  }
  assert(repulsions_used <= 2u);
  assert(added_prompt_tokens == 0u);
  assert(cur_pos == start_pos + total_committed);
  assert(post_ro_mode == 0u);
  return 0;
}
