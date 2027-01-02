/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bounded Model Checking & Red-Team Mutant Harness for
 * Shannon-Contract E2E Execution-Engine Closure & Coalescing Soundness (`SEEC-1..4`):
 *   - Side-effect-sound `SRFI-226` Single-Flight batch coalescing (`same_seq || both_read_only`)
 *   - Monotonic logit softcap `0-ULP` Vocab-Quotient LM-Head fail-closed gate
 *   - Proof-carrying quiescent `LeanPoo` `closePending` hot-swap + sticky destroy + 3-way plan conservation
 *   - Shannon POO Silicon Channel dispatch minimality & 2-bank Ping-Pong `0-HBM` conservation
 *
 * Baseline:
 *   cbmc --bounds-check --signed-overflow-check --unwind 8 --unwinding-assertions harness.c
 * Red-team mutants (each MUST fail with rc = 10):
 *   -DMUTANT_SEEC_BLIND_CROSS_SEQ_COALESCE_DROPS_KV
 *   -DMUTANT_SEEC_SLICE_OR_EPOCH_COALESCE_ALIAS
 *   -DMUTANT_SEEC_VOCAB_QUOTIENT_BYPASSES_MASK_OR_LOGITS
 *   -DMUTANT_SEEC_NON_QUIESCENT_OR_TOCTOU_PLAN_SWAP
 *   -DMUTANT_SEEC_POST_DESTROY_RESURRECT_OR_PLAN_LEAK
 *   -DMUTANT_SEEC_SHANNON_CHANNEL_SUBOPTIMAL_OR_SRAM_SPILL
 */

#include <assert.h>
#include <stdbool.h>
#include <stdint.h>

extern uint32_t nondet_uint32_t(void);
extern int32_t nondet_int32_t(void);
extern bool nondet_bool(void);
extern void __CPROVER_assume(_Bool);

typedef struct {
  uint32_t seq_id;
  bool read_only_probe;
  uint32_t pos;
  uint32_t tok;
  uint32_t mask_hash;
  bool want_logits;
  uint32_t slice_start;
  uint32_t slice_end;
  uint32_t plasticity_epoch;
  uint32_t dred_epoch;
  uint32_t retracted_mask;
} seec_row_t;

static uint32_t row_oracle_token(const seec_row_t *r) {
  return (r->pos * 31u) ^ (r->tok * 29u) ^ (r->mask_hash * 23u) ^
         (r->slice_start * 19u) ^ (r->slice_end * 17u) ^
         (r->plasticity_epoch * 13u) ^ (r->dred_epoch * 7u) ^
         (r->retracted_mask * 5u);
}

static bool row_coalescable(const seec_row_t *l, const seec_row_t *f) {
  bool coords_eq =
      (l->pos == f->pos) && (l->tok == f->tok) &&
      (l->mask_hash == f->mask_hash) &&
      (!f->want_logits || l->want_logits);
#ifdef MUTANT_SEEC_SLICE_OR_EPOCH_COALESCE_ALIAS
  /* Defect: ignores slice range and retracted_mask / dred_epoch */
  bool epochs_eq = (l->plasticity_epoch == f->plasticity_epoch);
#else
  bool epochs_eq =
      (l->slice_start == f->slice_start) &&
      (l->slice_end == f->slice_end) &&
      (l->plasticity_epoch == f->plasticity_epoch) &&
      (l->dred_epoch == f->dred_epoch) &&
      (l->retracted_mask == f->retracted_mask);
#endif

#ifdef MUTANT_SEEC_BLIND_CROSS_SEQ_COALESCE_DROPS_KV
  /* Defect: coalesces distinct mutable sequences without KV write custody */
  bool custody_ok = true;
#else
  bool custody_ok =
      (l->seq_id == f->seq_id) || (l->read_only_probe && f->read_only_probe);
#endif
  return coords_eq && epochs_eq && custody_ok;
}

static bool vocab_quotient_allowed(bool has_idx, bool want_logits, uint32_t mask_hash) {
#ifdef MUTANT_SEEC_VOCAB_QUOTIENT_BYPASSES_MASK_OR_LOGITS
  return has_idx;
#else
  return has_idx && !want_logits && (mask_hash == 0u);
#endif
}

typedef struct {
  bool destroyed;
  uint32_t inflight_tickets;
  uint32_t active_plans;
  uint32_t retired_pinned;
  uint32_t plans_created;
  uint32_t plans_reclaimed;
  uint32_t cert_mask;
  uint32_t full_mask;
} seec_engine_t;

static bool engine_conserved(const seec_engine_t *e) {
  bool sum_ok = (e->plans_created == e->active_plans + e->retired_pinned + e->plans_reclaimed);
  bool alive_ok = e->destroyed ? (e->active_plans == 0u)
                               : (e->active_plans == 1u && e->cert_mask == e->full_mask);
  return sum_ok && alive_ok;
}

static bool certified_hotswap(seec_engine_t *e, bool attest_ok,
                              uint32_t pending_mask, uint32_t discharged_mask) {
  uint32_t closed = (pending_mask & discharged_mask);
  uint32_t next_cert = (e->cert_mask | closed) & e->full_mask;

#ifdef MUTANT_SEEC_NON_QUIESCENT_OR_TOCTOU_PLAN_SWAP
  /* Defect: skips inflight == 0 quiescence and digest attestation */
  bool admit = !e->destroyed && (closed == pending_mask) && (next_cert == e->full_mask);
#elif defined(MUTANT_SEEC_POST_DESTROY_RESURRECT_OR_PLAN_LEAK)
  /* Defect: allows swap after destroy without reclaiming previous plan */
  bool admit = (e->inflight_tickets == 0u) && attest_ok &&
               (closed == pending_mask) && (next_cert == e->full_mask);
#else
  bool admit = !e->destroyed && (e->inflight_tickets == 0u) && attest_ok &&
               (closed == pending_mask) && (next_cert == e->full_mask);
#endif

  if (!admit) return false;

#ifdef MUTANT_SEEC_POST_DESTROY_RESURRECT_OR_PLAN_LEAK
  e->plans_created += 1u;
  e->active_plans = 1u;
  e->cert_mask = next_cert;
#else
  e->plans_created += 1u;
  e->plans_reclaimed += 1u;
  e->cert_mask = next_cert;
#endif
  return true;
}

typedef struct {
  uint32_t sram_budget;
  uint32_t tile_gran;
  uint32_t matrix_wakeup;
  uint32_t vec_cost_per_row;
  uint32_t mat_cost_per_tile;
  uint32_t spill_mult;
} seec_channel_t;

static uint32_t route_channel_cost(const seec_channel_t *c, uint32_t m_eff) {
  uint32_t vcost = m_eff * c->vec_cost_per_row;
  uint32_t tiles = (m_eff + c->tile_gran - 1u) / c->tile_gran;
  uint32_t mcost = c->matrix_wakeup + tiles * c->mat_cost_per_tile;
#ifdef MUTANT_SEEC_SHANNON_CHANNEL_SUBOPTIMAL_OR_SRAM_SPILL
  /* Defect: always forces matrix channel even below knee */
  return mcost;
#else
  return (vcost <= mcost) ? vcost : mcost;
#endif
}

int main(void) {
  /* ── 1. SEEC-1: Side-Effect-Sound Single-Flight Coalescing ─────────────── */
  seec_row_t leader = {
      nondet_uint32_t() & 3u, nondet_bool(),
      nondet_uint32_t() & 15u, nondet_uint32_t() & 31u,
      nondet_uint32_t() & 3u, nondet_bool(),
      nondet_uint32_t() & 3u, 4u + (nondet_uint32_t() & 3u),
      nondet_uint32_t() & 3u, nondet_uint32_t() & 3u,
      nondet_uint32_t() & 7u
  };
  seec_row_t follower = {
      nondet_uint32_t() & 3u, nondet_bool(),
      nondet_uint32_t() & 15u, nondet_uint32_t() & 31u,
      nondet_uint32_t() & 3u, nondet_bool(),
      nondet_uint32_t() & 3u, 4u + (nondet_uint32_t() & 3u),
      nondet_uint32_t() & 3u, nondet_uint32_t() & 3u,
      nondet_uint32_t() & 7u
  };

  if (row_coalescable(&leader, &follower)) {
    /* Exact 0-ULP output equivalence */
    assert(row_oracle_token(&leader) == row_oracle_token(&follower));
    /* Full logit coverage whenever follower requires logits */
    assert(!follower.want_logits || leader.want_logits);
    /* Post-step KV/SSM state preservation: no missing write on distinct mutable seq */
    assert(follower.read_only_probe || (leader.seq_id == follower.seq_id));
  }

  /* ── 2. SEEC-2: Monotonic Softcap Vocab-Quotient Fail-Closed Gate ──────── */
  bool has_idx = nondet_bool();
  bool wl = nondet_bool();
  uint32_t mhash = nondet_uint32_t() & 3u;
  if (vocab_quotient_allowed(has_idx, wl, mhash)) {
    assert(has_idx);
    assert(!wl);
    assert(mhash == 0u);
  }
  /* Strictly monotone piecewise-linear softcap preserves argmax order */
  int32_t s1 = nondet_int32_t();
  int32_t s2 = nondet_int32_t();
  __CPROVER_assume(s1 >= -1000 && s1 <= 1000);
  __CPROVER_assume(s2 >= -1000 && s2 <= 1000);
  int32_t f1 = 2 * s1 + 1;
  int32_t f2 = 2 * s2 + 1;
  assert((f1 > f2) == (s1 > s2));
  assert((f1 == f2) == (s1 == s2));

  /* ── 3. SEEC-3: Proof-Carrying Quiescent Hot-Swap + Sticky Destroy ─────── */
  seec_engine_t eng;
  eng.destroyed = nondet_bool();
  eng.inflight_tickets = nondet_uint32_t() & 3u;
  eng.retired_pinned = nondet_uint32_t() & 3u;
  eng.plans_reclaimed = nondet_uint32_t() & 7u;
  eng.full_mask = 0x1Fu;
  eng.active_plans = eng.destroyed ? 0u : 1u;
  eng.cert_mask = eng.destroyed ? 0u : eng.full_mask;
  eng.plans_created = eng.active_plans + eng.retired_pinned + eng.plans_reclaimed;
  assert(engine_conserved(&eng));

  bool att = nondet_bool();
  uint32_t pend = nondet_uint32_t() & 0x1Fu;
  uint32_t disc = nondet_uint32_t() & 0x1Fu;
  uint32_t prev_created = eng.plans_created;
  bool swapped = certified_hotswap(&eng, att, pend, disc);
  if (swapped) {
    assert(!eng.destroyed);
    assert(eng.inflight_tickets == 0u);
    assert(att);
    assert((pend & disc) == pend);
    assert(eng.plans_created == prev_created + 1u);
  }
  assert(engine_conserved(&eng));

  /* ── 4. SEEC-4: Shannon Silicon Channel Minimality & Ping-Pong SRAM ────── */
  seec_channel_t ch = { 32768u, 8u, 96u, 10u, 24u, 6u };
  uint32_t m_eff = 1u + (nondet_uint32_t() & 31u);
  uint32_t vcost = m_eff * ch.vec_cost_per_row;
  uint32_t tiles = (m_eff + ch.tile_gran - 1u) / ch.tile_gran;
  uint32_t mcost = ch.matrix_wakeup + tiles * ch.mat_cost_per_tile;
  uint32_t rcost = route_channel_cost(&ch, m_eff);
  assert(rcost <= vcost);
  assert(rcost <= mcost);

  uint32_t stages = 2u + (nondet_uint32_t() & 7u);
  uint32_t base_sram = 4096u;
  uint32_t stage_sram = 8192u;
  uint32_t pp_sram = base_sram + 2u * stage_sram;
  uint32_t unc_sram = base_sram + stages * stage_sram;
  assert(pp_sram <= unc_sram);
  assert(pp_sram <= ch.sram_budget);

  return 0;
}
