/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Red-Team Bounded Model Checking Harness for Bounded Exact-Window
 * Cold-Ring Caching, Autonomous Regime-Gated Prewave EoRA Refinement,
 * and Atomic Coalesced Tri-Backend (Metal/CUDA/Ascend) 256B Layer Tapes.
 *
 * Baseline:
 *   cbmc --bounds-check --signed-overflow-check --unwind 12 --unwinding-assertions \
 *     --slice-formula dev/proofs/cbmc/elastic-slab-exact-window-and-layer-tape-c11/harness.c
 *
 * Red-Team Mutants (all must fail with rc = 10):
 *   -DMUTANT_1 : skip generation check on exact-window cache hit (ABA stale read)
 *   -DMUTANT_2 : skip seal_valid check on exact-window cache hit (tampered bypass)
 *   -DMUTANT_3 : exceed window_cap on exact-window insertion (unbounded footprint)
 *   -DMUTANT_4 : allow autonomous refinement work during REGIME_CRITICAL_SURVIVAL
 *   -DMUTANT_5 : emit partial layer 256B records before checking trailing expert seal
 *   -DMUTANT_6 : allow lowbit dtype_code == 1 under grammar_constrained
 */

#include <assert.h>
#include <stdint.h>

extern uint32_t nondet_u32(void);
extern _Bool    nondet_bool(void);
extern void     __CPROVER_assume(_Bool cond);

#define MAX_WIN_SLOTS 4U
#define MAX_K_EFF     4U
#define MAX_TAPE_RECS 8U

#define REGIME_NOMINAL           0U
#define REGIME_COEXIST_TRIM      1U
#define REGIME_PRESSURE_CONTRACT 2U
#define REGIME_CRITICAL_SURVIVAL 3U

#define BACKEND_METAL  0U
#define BACKEND_CUDA   1U
#define BACKEND_ASCEND 2U

#define TIER_BASE_CORE     0U
#define TIER_HOT_RESIDENT  1U
#define TIER_LOWBIT_EORA   2U
#define TIER_LOWBIT_WARM   3U
#define TIER_COLD_UNLOADED 4U

typedef struct {
  _Bool    valid;
  uint32_t layer;
  uint32_t eid;
  uint32_t generation;
  uint32_t seal;
  uint32_t lru_tick;
} exact_win_slot_t;

typedef struct {
  uint32_t layer;
  uint32_t eid;
  uint32_t generation;
  uint32_t seal;
  _Bool    seal_valid;
} slab_id_t;

typedef struct {
  exact_win_slot_t slots[MAX_WIN_SLOTS];
  uint32_t         cap;
  uint32_t         tick;
} exact_win_cache_t;

static _Bool exact_win_slot_matches(const exact_win_slot_t *w, const slab_id_t *s) {
  if (!w->valid) return 0;
#ifndef MUTANT_2
  if (!s->seal_valid) return 0;
#endif
  if (w->layer != s->layer || w->eid != s->eid || w->seal != s->seal) return 0;
#ifndef MUTANT_1
  if (w->generation != s->generation) return 0;
#endif
  return 1;
}

static uint32_t exact_win_count_valid(const exact_win_cache_t *c) {
  uint32_t n = 0U;
  for (uint32_t i = 0U; i < MAX_WIN_SLOTS; ++i) {
    if (c->slots[i].valid) n += 1U;
  }
  return n;
}

static int32_t exact_win_lookup(exact_win_cache_t *c, const slab_id_t *s) {
  for (uint32_t i = 0U; i < c->cap && i < MAX_WIN_SLOTS; ++i) {
    if (exact_win_slot_matches(&c->slots[i], s)) {
      c->tick += 1U;
      c->slots[i].lru_tick = c->tick;
      return (int32_t)i;
    }
  }
  return -1;
}

static void exact_win_invalidate(exact_win_cache_t *c, uint32_t layer, uint32_t eid) {
  for (uint32_t i = 0U; i < MAX_WIN_SLOTS; ++i) {
    if (c->slots[i].valid && c->slots[i].layer == layer && c->slots[i].eid == eid) {
      c->slots[i].valid = 0;
    }
  }
}

static void exact_win_insert(exact_win_cache_t *c, const slab_id_t *s) {
  if (c->cap == 0U || !s->seal_valid) return;
  uint32_t victim = 0U;
  _Bool    found_empty = 0;
  uint32_t min_tick = 0xFFFFFFFFU;
#ifdef MUTANT_3
  uint32_t limit = MAX_WIN_SLOTS;
#else
  uint32_t limit = (c->cap < MAX_WIN_SLOTS) ? c->cap : MAX_WIN_SLOTS;
#endif
  for (uint32_t i = 0U; i < limit; ++i) {
    if (!c->slots[i].valid) {
      victim = i;
      found_empty = 1;
      break;
    }
    if (c->slots[i].lru_tick < min_tick) {
      min_tick = c->slots[i].lru_tick;
      victim = i;
    }
  }
  (void)found_empty;
  c->tick += 1U;
  c->slots[victim].valid      = 1;
  c->slots[victim].layer      = s->layer;
  c->slots[victim].eid        = s->eid;
  c->slots[victim].generation = s->generation;
  c->slots[victim].seal       = s->seal;
  c->slots[victim].lru_tick   = c->tick;
}

static uint32_t prewave_refinement_budget(uint32_t regime) {
  if (regime == REGIME_NOMINAL) return 2U;
  if (regime == REGIME_COEXIST_TRIM) return 1U;
#ifdef MUTANT_4
  if (regime == REGIME_CRITICAL_SURVIVAL) return 1U;
#endif
  return 0U;
}

typedef struct {
  _Bool    admitted;
  uint32_t dtype_code;
  _Bool    eora_epilogue;
  uint32_t dispatch_count;
  uint32_t block_x;
} expert_plan_t;

static expert_plan_t plan_expert(uint32_t backend, uint32_t tier, uint32_t eora_rank,
                                 _Bool exact_lossless, _Bool grammar_constrained,
                                 _Bool seal_valid) {
  expert_plan_t p;
  p.block_x = (backend == BACKEND_ASCEND) ? 16U : 32U;
  if (!seal_valid) {
    p.admitted = 0; p.dtype_code = 0U; p.eora_epilogue = 0; p.dispatch_count = 0U;
    return p;
  }
#ifdef MUTANT_6
  if (exact_lossless) {
#else
  if (exact_lossless || grammar_constrained) {
#endif
    p.admitted = 1; p.dtype_code = 0U; p.eora_epilogue = 0; p.dispatch_count = 1U;
    return p;
  }
  if (tier == TIER_LOWBIT_EORA && eora_rank > 0U) {
    p.admitted = 1; p.dtype_code = 1U; p.eora_epilogue = 1; p.dispatch_count = 2U;
    return p;
  }
  if (tier == TIER_LOWBIT_EORA || tier == TIER_LOWBIT_WARM) {
    p.admitted = 1; p.dtype_code = 1U; p.eora_epilogue = 0; p.dispatch_count = 1U;
    return p;
  }
  p.admitted = 1; p.dtype_code = 0U; p.eora_epilogue = 0; p.dispatch_count = 1U;
  return p;
}

typedef struct {
  uint32_t pso_id;
  uint32_t block_x;
  uint32_t dtype_code;
  uint32_t eid;
} tape_rec_t;

typedef struct {
  _Bool    admitted;
  uint32_t emitted;
  uint32_t eora_epilogues;
  uint32_t lowbit_dispatches;
} layer_tape_receipt_t;

static layer_tape_receipt_t pack_layer_tape(uint32_t backend, uint32_t k_eff,
                                            const uint32_t *tiers, const uint32_t *ranks,
                                            const _Bool *seals, _Bool exact_lossless,
                                            _Bool grammar_constrained, uint32_t max_records,
                                            tape_rec_t *tape) {
  layer_tape_receipt_t r = {0, 0U, 0U, 0U};
  expert_plan_t plans[MAX_K_EFF];
  uint32_t total = 0U;
  _Bool    all_ok = 1;

  for (uint32_t i = 0U; i < k_eff && i < MAX_K_EFF; ++i) {
    plans[i] = plan_expert(backend, tiers[i], ranks[i], exact_lossless, grammar_constrained, seals[i]);
    if (!plans[i].admitted) all_ok = 0;
    total += plans[i].dispatch_count;
  }

#ifdef MUTANT_5
  uint32_t cursor = 0U;
  for (uint32_t i = 0U; i < k_eff && i < MAX_K_EFF; ++i) {
    if (!plans[i].admitted) {
      r.admitted = 0;
      r.emitted = cursor;
      return r;
    }
    if (cursor < max_records && cursor < MAX_TAPE_RECS) {
      tape[cursor].pso_id     = 1U;
      tape[cursor].block_x    = plans[i].block_x;
      tape[cursor].dtype_code = plans[i].dtype_code;
      tape[cursor].eid        = i;
      cursor += 1U;
    }
  }
  r.admitted = 1; r.emitted = cursor;
  return r;
#else
  if (!all_ok || total > max_records || total > MAX_TAPE_RECS) {
    return r;
  }
  uint32_t cursor = 0U;
  for (uint32_t i = 0U; i < k_eff && i < MAX_K_EFF; ++i) {
    tape[cursor].pso_id     = 1U;
    tape[cursor].block_x    = plans[i].block_x;
    tape[cursor].dtype_code = plans[i].dtype_code;
    tape[cursor].eid        = i;
    cursor += 1U;
    if (plans[i].dtype_code == 1U) r.lowbit_dispatches += 1U;
    if (plans[i].eora_epilogue) {
      tape[cursor].pso_id     = 2U;
      tape[cursor].block_x    = plans[i].block_x;
      tape[cursor].dtype_code = plans[i].dtype_code;
      tape[cursor].eid        = i;
      cursor += 1U;
      r.eora_epilogues += 1U;
    }
  }
  r.admitted = 1;
  r.emitted  = cursor;
  return r;
#endif
}

int main(void) {
  /* 1. Exact-window cache boundedness, ABA generation guard & fail-closed seal */
  exact_win_cache_t cache;
  for (uint32_t i = 0U; i < MAX_WIN_SLOTS; ++i) {
    cache.slots[i].valid = 0;
    cache.slots[i].layer = 0U;
    cache.slots[i].eid = 0U;
    cache.slots[i].generation = 0U;
    cache.slots[i].seal = 0U;
    cache.slots[i].lru_tick = 0U;
  }
  cache.cap  = 2U;
  cache.tick = 0U;

  slab_id_t s0 = { 0U, 3U, 1U, 0x1111U, 1 };
  slab_id_t s1 = { 0U, 4U, 1U, 0x2222U, 1 };
  slab_id_t s2 = { 1U, 5U, 1U, 0x3333U, 1 };

  exact_win_insert(&cache, &s0);
  exact_win_insert(&cache, &s1);
  exact_win_insert(&cache, &s2);
  assert(exact_win_count_valid(&cache) <= cache.cap);

  /* Freshly inserted s2 must hit */
  assert(exact_win_lookup(&cache, &s2) >= 0);

  /* ABA generation bump must invalidate hit immediately */
  slab_id_t s2_next_gen = s2;
  s2_next_gen.generation = s2.generation + 1U;
  assert(exact_win_lookup(&cache, &s2_next_gen) < 0);

  /* Seal failure must fail closed immediately */
  slab_id_t s2_tampered = s2;
  s2_tampered.seal_valid = 0;
  assert(exact_win_lookup(&cache, &s2_tampered) < 0);

  /* Explicit invalidation removes entry */
  exact_win_invalidate(&cache, s2.layer, s2.eid);
  assert(exact_win_lookup(&cache, &s2) < 0);

  /* 2. Autonomous regime-gated prewave refinement budget */
  uint32_t regime  = nondet_u32();
  uint32_t pending = nondet_u32();
  __CPROVER_assume(regime <= REGIME_CRITICAL_SURVIVAL);
  __CPROVER_assume(pending <= 64U);
  uint32_t bud = prewave_refinement_budget(regime);
  uint32_t run = (pending < bud) ? pending : bud;
  assert(bud <= 2U);
  assert(run <= pending);
  if (regime == REGIME_PRESSURE_CONTRACT || regime == REGIME_CRITICAL_SURVIVAL) {
    assert(bud == 0U && run == 0U);
  }

  /* 3. Atomic coalesced tri-backend 256B layer MoE superwave tape */
  uint32_t backend = nondet_u32();
  uint32_t k_eff   = nondet_u32();
  uint32_t max_rec = nondet_u32();
  _Bool    ex      = nondet_bool();
  _Bool    gr      = nondet_bool();
  __CPROVER_assume(backend <= BACKEND_ASCEND);
  __CPROVER_assume(k_eff >= 1U && k_eff <= MAX_K_EFF);
  __CPROVER_assume(max_rec <= MAX_TAPE_RECS);

  uint32_t tiers[MAX_K_EFF];
  uint32_t ranks[MAX_K_EFF];
  _Bool    seals[MAX_K_EFF];
  _Bool    any_bad_seal = 0;
  for (uint32_t i = 0U; i < MAX_K_EFF; ++i) {
    tiers[i] = nondet_u32();
    ranks[i] = nondet_u32();
    seals[i] = nondet_bool();
    __CPROVER_assume(tiers[i] <= TIER_COLD_UNLOADED);
    __CPROVER_assume(ranks[i] <= 4U);
    if (i < k_eff && !seals[i]) any_bad_seal = 1;
  }

  tape_rec_t tape[MAX_TAPE_RECS];
  layer_tape_receipt_t rcpt = pack_layer_tape(backend, k_eff, tiers, ranks, seals,
                                              ex, gr, max_rec, tape);
  assert(rcpt.emitted <= max_rec);
  assert(rcpt.emitted <= (k_eff << 1U));
  if (any_bad_seal) {
    assert(!rcpt.admitted && rcpt.emitted == 0U);
  }
  if (rcpt.admitted && (ex || gr)) {
    assert(rcpt.lowbit_dispatches == 0U);
    assert(rcpt.eora_epilogues == 0U);
    assert(rcpt.emitted == k_eff);
    for (uint32_t j = 0U; j < rcpt.emitted; ++j) {
      assert(tape[j].dtype_code == 0U);
      assert(tape[j].block_x == ((backend == BACKEND_ASCEND) ? 16U : 32U));
    }
  }
  return 0;
}
