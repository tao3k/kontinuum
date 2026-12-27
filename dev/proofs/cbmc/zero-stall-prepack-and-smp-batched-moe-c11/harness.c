/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC red-team bounded verification harness for Zero-Stall Pre-Packed Elastic
 * Yield, Two-Phase Lock-Free SMP Expert-Group Batching, Live Layer-Major 256B
 * Tape Capture, and Cross-Layer Bounded Exact-Window Lookahead Prefetch.
 *
 * Baseline must verify with 0 failures; each MUTANT_1..MUTANT_6 must fail
 * (exit code 10) proving the assertions reject real soundness bugs.
 */

#include <assert.h>
#include <stdbool.h>
#include <stdint.h>

extern uint32_t nondet_u32(void);
extern uint64_t nondet_u64(void);
extern bool nondet_bool(void);

enum CoexistRegime {
  REGIME_NOMINAL = 0,
  REGIME_COEXIST_TRIM = 1,
  REGIME_PRESSURE_CONTRACT = 2,
  REGIME_CRITICAL_SURVIVAL = 3
};

enum SlabTier {
  TIER_BASE_CORE = 0,
  TIER_HOT_RESIDENT = 1,
  TIER_LOWBIT_EORA = 2,
  TIER_LOWBIT_WARM = 3,
  TIER_COLD_UNLOADED = 4
};

struct PrepackSlot {
  uint32_t tier;
  uint32_t generation;
  uint32_t hot_bytes;
  uint32_t lowbit_bytes;
  bool prepack_present;
  uint32_t prepack_gen;
  uint32_t prepack_bytes;
  bool prepack_seal_ok;
};

static uint32_t prepack_prewave_budget(uint32_t regime) {
#ifdef MUTANT_1
  /* Mutant 1: illegally pre-packs during foreground pressure! */
  return (regime == REGIME_CRITICAL_SURVIVAL) ? 0u : 2u;
#else
  return (regime == REGIME_NOMINAL) ? 4u : 0u;
#endif
}

static bool can_use_prepack(const struct PrepackSlot *s) {
#ifdef MUTANT_2
  /* Mutant 2: omits ABA generation check, reusing stale pre-packed weights! */
  return s->prepack_present && s->prepack_seal_ok;
#else
  return s->prepack_present && (s->prepack_gen == s->generation) && s->prepack_seal_ok;
#endif
}

static uint32_t slot_live_bytes(const struct PrepackSlot *s) {
  return s->hot_bytes + s->lowbit_bytes + (s->prepack_present ? s->prepack_bytes : 0u);
}

static uint32_t burst_demote_to_lowbit_eora(struct PrepackSlot *s, uint32_t lowbit_sz) {
  uint32_t burst_packs = 0u;
  bool hit = can_use_prepack(s);
  s->generation += 1u;
  if (s->hot_bytes > 0u) {
    if (hit) {
      /* O(1) atomic pointer swap from pre-packed sidecar; zero burst packs! */
      s->lowbit_bytes = s->prepack_bytes;
      s->prepack_present = false;
      s->prepack_bytes = 0u;
      s->prepack_gen = 0u;
      s->hot_bytes = 0u;
      burst_packs = 0u;
    } else {
      /* Safe fallback: synchronous pack when no valid prepack exists. */
      s->lowbit_bytes = lowbit_sz;
      s->prepack_present = false;
      s->prepack_bytes = 0u;
      s->prepack_gen = 0u;
      s->hot_bytes = 0u;
      burst_packs = 3u;
    }
  }
  s->tier = TIER_LOWBIT_EORA;
  return burst_packs;
}

static void drop_to_cold(struct PrepackSlot *s) {
  s->generation += 1u;
  s->hot_bytes = 0u;
  s->lowbit_bytes = 0u;
#ifdef MUTANT_3
  /* Mutant 3: leaks pre-packed shadow bytes on cold unload! */
#else
  s->prepack_present = false;
  s->prepack_bytes = 0u;
  s->prepack_gen = 0u;
#endif
  s->tier = TIER_COLD_UNLOADED;
}

static bool group_is_parallel_readonly(uint32_t path_kind, bool has_hot_fp32) {
  /* path_kind: 0 = dense, 1 = fused-lowbit-eora/warm, 2 = exact-fp32 */
#ifdef MUTANT_4
  /* Mutant 4: dispatches cold exact-fp32 reads in parallel -> backing-dev race! */
  (void)has_hot_fp32;
  return true;
#else
  if (path_kind == 0u || path_kind == 1u) {
    return true;
  }
  return has_hot_fp32;
#endif
}

static bool tape_emit_layer_bounded(uint32_t *cursor, uint32_t tape_cap,
                                    uint32_t layer_recs, bool all_admitted) {
#ifdef MUTANT_5
  /* Mutant 5: omits tape capacity preflight before advancing cursor! */
  if (!all_admitted) {
    return false;
  }
  *cursor += layer_recs;
  return true;
#else
  if (!all_admitted) {
    return false;
  }
  if (layer_recs > tape_cap || *cursor > tape_cap - layer_recs) {
    return false;
  }
  *cursor += layer_recs;
  return true;
#endif
}

static bool admit_lookahead_prefetch(bool exact_lossless, uint32_t regime,
                                     uint32_t cap, uint32_t *used,
                                     uint32_t cand_freq, uint32_t min_victim_freq) {
#ifdef MUTANT_6
  /* Mutant 6: ignores elastic-mode / pressure guard and prefetches under pressure! */
  (void)exact_lossless;
  (void)regime;
  if (cap == 0u) {
    return false;
  }
  if (*used < cap) {
    *used += 1u;
    return true;
  }
  return cand_freq > min_victim_freq;
#else
  if (!exact_lossless || regime != REGIME_NOMINAL || cap == 0u) {
    return false;
  }
  if (*used < cap) {
    *used += 1u;
    return true;
  }
  return cand_freq > min_victim_freq;
#endif
}

static void verify_prepack_yield_and_aba(void) {
  uint32_t regime = nondet_u32();
  __CPROVER_assume(regime <= REGIME_CRITICAL_SURVIVAL);
  uint32_t budget = prepack_prewave_budget(regime);
  if (regime != REGIME_NOMINAL) {
    assert(budget == 0u);
  } else {
    assert(budget > 0u);
  }

  /* Case A: Fresh sealed prepack -> 0 burst packs, O(1) swap, exact live bytes. */
  struct PrepackSlot s1 = {
    .tier = TIER_HOT_RESIDENT,
    .generation = 7u,
    .hot_bytes = 1024u,
    .lowbit_bytes = 0u,
    .prepack_present = true,
    .prepack_gen = 7u,
    .prepack_bytes = 80u,
    .prepack_seal_ok = true
  };
  uint32_t packs1 = burst_demote_to_lowbit_eora(&s1, 80u);
  assert(packs1 == 0u);
  assert(s1.hot_bytes == 0u);
  assert(!s1.prepack_present);
  assert(slot_live_bytes(&s1) == 80u);
  assert(s1.generation == 8u);

  /* Case B: Stale generation prepack must be rejected (ABA safety). */
  struct PrepackSlot s2 = {
    .tier = TIER_HOT_RESIDENT,
    .generation = 9u,
    .hot_bytes = 1024u,
    .lowbit_bytes = 0u,
    .prepack_present = true,
    .prepack_gen = 8u,
    .prepack_bytes = 80u,
    .prepack_seal_ok = true
  };
  assert(!can_use_prepack(&s2));
  uint32_t packs2 = burst_demote_to_lowbit_eora(&s2, 80u);
  assert(packs2 == 3u);
  assert(slot_live_bytes(&s2) == 80u);

  /* Case C: Cold drop leaks zero shadow bytes. */
  struct PrepackSlot s3 = {
    .tier = TIER_HOT_RESIDENT,
    .generation = 4u,
    .hot_bytes = 1024u,
    .lowbit_bytes = 0u,
    .prepack_present = true,
    .prepack_gen = 4u,
    .prepack_bytes = 80u,
    .prepack_seal_ok = true
  };
  drop_to_cold(&s3);
  assert(slot_live_bytes(&s3) == 0u);
}

static void verify_smp_disjoint_and_isolation(void) {
  /* Verify two-phase read-only isolation for cold exact-fp32 reads. */
  assert(group_is_parallel_readonly(0u, false));
  assert(group_is_parallel_readonly(1u, false));
  assert(group_is_parallel_readonly(2u, true));
  assert(!group_is_parallel_readonly(2u, false));

  /* Verify disjoint (row, k_idx) write ownership across B=4, topk=2 -> 8 cells. */
  uint32_t chosen[4][2];
  uint32_t write_count[4][2] = {{0}};
  uint32_t par_out[4][2] = {{0}};
  uint32_t ser_out[4][2] = {{0}};

  for (uint32_t r = 0u; r < 4u; r++) {
    uint32_t e0 = nondet_u32();
    uint32_t e1 = nondet_u32();
    __CPROVER_assume(e0 < 4u && e1 < 4u && e0 != e1);
    chosen[r][0] = e0;
    chosen[r][1] = e1;
  }

  /* Serial reference execution in row-major order. */
  for (uint32_t r = 0u; r < 4u; r++) {
    for (uint32_t k = 0u; k < 2u; k++) {
      ser_out[r][k] = (r + 1u) * 16u + chosen[r][k];
    }
  }

  /* Expert-grouped execution in reverse expert order (simulating arbitrary SMP order). */
  for (uint32_t rev = 0u; rev < 4u; rev++) {
    uint32_t eid = 3u - rev;
    for (uint32_t r = 0u; r < 4u; r++) {
      for (uint32_t k = 0u; k < 2u; k++) {
        if (chosen[r][k] == eid) {
          write_count[r][k] += 1u;
          par_out[r][k] = (r + 1u) * 16u + eid;
        }
      }
    }
  }

  /* Every (row, k) cell is written exactly once and matches serial bit-for-bit. */
  for (uint32_t r = 0u; r < 4u; r++) {
    for (uint32_t k = 0u; k < 2u; k++) {
      assert(write_count[r][k] == 1u);
      assert(par_out[r][k] == ser_out[r][k]);
    }
    /* Fixed chosen-order accumulation matches serial identically. */
    uint32_t acc_ser = ser_out[r][0] + ser_out[r][1];
    uint32_t acc_par = par_out[r][0] + par_out[r][1];
    assert(acc_par == acc_ser);
  }
}

static void verify_live_tape_and_lookahead(void) {
  uint32_t cursor = 0u;
  uint32_t cap = 16u;
  for (uint32_t l = 0u; l < 4u; l++) {
    uint32_t recs = nondet_u32();
    bool ok = nondet_bool();
    __CPROVER_assume(recs <= 8u);
    uint32_t before = cursor;
    bool emitted = tape_emit_layer_bounded(&cursor, cap, recs, ok);
    assert(cursor <= cap);
    if (!emitted) {
      assert(cursor == before);
    } else {
      assert(ok && cursor == before + recs);
    }
  }

  /* Lookahead prefetch bounds & elastic/pressure zero-I/O invariant. */
  bool exact = nondet_bool();
  uint32_t regime = nondet_u32();
  uint32_t wcap = nondet_u32();
  uint32_t used = nondet_u32();
  uint32_t cfreq = nondet_u32();
  uint32_t vfreq = nondet_u32();
  __CPROVER_assume(regime <= REGIME_CRITICAL_SURVIVAL);
  __CPROVER_assume(wcap <= 8u && used <= wcap);
  __CPROVER_assume(cfreq <= 16u && vfreq <= 16u);

  uint32_t used_before = used;
  bool admitted = admit_lookahead_prefetch(exact, regime, wcap, &used, cfreq, vfreq);
  assert(used <= wcap);
  if (!exact || regime != REGIME_NOMINAL || wcap == 0u) {
    assert(!admitted);
    assert(used == used_before);
  } else if (admitted && used_before == wcap) {
    assert(cfreq > vfreq);
    assert(used == wcap);
  }
}

int main(void) {
  verify_prepack_yield_and_aba();
  verify_smp_disjoint_and_isolation();
  verify_live_tape_and_lookahead();
  return 0;
}
