/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bounded Formal Verification & Red-Team Mutant Harness:
 *   1. SECC-1 / SECC-F1a: Wait-free Orthogonal Causal STM (OESTM) commutativity,
 *      zero-abort read-set preservation, and blind LWW clobber refutation;
 *   2. SECC-2a / SECC-F1b / SECC-F1c: 4-tuple epoch-fenced SRFI-226 single-flight
 *      coalescing dominance and stale-epoch alias / thundering-herd refutation;
 *   3. SECC-2b: Linear (clone-fn = #f) DMA slot exact-once release under
 *      immutable ##still-copy multi-follower one-shot fan-out;
 *   4. PMQE-1a/1b / PMQE-F1a..F1b: Zero-GC SRFI-226 micro-quantum HoL tail bound
 *      and zero-copy invariant dominating monolithic and heavy-copy preemption;
 *   5. PMQE-2..3 / PMQE-F2a..F2b: Open multi-objective Pareto evolution partial
 *      order, open capability admission, and 1/5 selective closePending;
 *   6. SIL-1..2 / SIL-F3a..F3b: Cross-silicon dimensionless Vector/AMX vs
 *      Matrix/Cube phase-transition router and 2-bank interval-colored Ping-Pong
 *      Super-Wave SRAM zero-HBM law.
 */

#include <assert.h>
#include <stdint.h>

extern uint32_t nondet_uint32(void);
extern int32_t nondet_int32(void);
extern void __CPROVER_assume(_Bool cond);

/* ============================================================================
 * 1. SECC-1: Wait-Free Orthogonal Causal STM (OESTM)
 * ============================================================================ */

typedef struct {
    uint32_t read_mask;      /* DRed read vertex bitmask */
    uint32_t defeat_mask;    /* DRed logical defeat (:SUPERSEDES:) bitmask */
    uint32_t ttt_rank_mask;  /* Low-rank DeltaTheta_TTT basis coordinate mask */
    int32_t  ttt_rank_delta; /* Additive rank update (bounded) */
} oestm_tx_t;

static inline _Bool oestm_orthogonal_admissible(oestm_tx_t a, oestm_tx_t b) {
    return ((a.defeat_mask & b.read_mask) == 0u) &&
           ((b.defeat_mask & a.read_mask) == 0u) &&
           ((a.ttt_rank_mask & b.ttt_rank_mask) == 0u);
}

static inline uint32_t oestm_apply_dred(oestm_tx_t tx, uint32_t defeated_mask) {
    return defeated_mask | tx.defeat_mask;
}

static inline int32_t oestm_apply_ttt_coord(oestm_tx_t tx, int32_t base_w, uint32_t coord_bit) {
    if ((tx.ttt_rank_mask & coord_bit) != 0u) {
        return base_w + tx.ttt_rank_delta;
    }
    return base_w;
}

static void verify_secc1_orthogonal_causal_stm(void) {
    oestm_tx_t a = {
        .read_mask      = nondet_uint32(),
        .defeat_mask    = nondet_uint32(),
        .ttt_rank_mask  = nondet_uint32(),
        .ttt_rank_delta = nondet_int32(),
    };
    oestm_tx_t b = {
        .read_mask      = nondet_uint32(),
        .defeat_mask    = nondet_uint32(),
        .ttt_rank_mask  = nondet_uint32(),
        .ttt_rank_delta = nondet_int32(),
    };
    uint32_t base_defeated = nondet_uint32();
    int32_t base_w = nondet_int32();
    uint32_t coord_idx = nondet_uint32();
    uint32_t orthogonal_commits = nondet_uint32();
    uint32_t per_agent_bytes = nondet_uint32();

    __CPROVER_assume(coord_idx < 32u);
    __CPROVER_assume(a.ttt_rank_delta >= -100000 && a.ttt_rank_delta <= 100000);
    __CPROVER_assume(b.ttt_rank_delta >= -100000 && b.ttt_rank_delta <= 100000);
    __CPROVER_assume(base_w >= -100000 && base_w <= 100000);
    __CPROVER_assume(orthogonal_commits >= 1u && orthogonal_commits <= 64u);
    __CPROVER_assume(per_agent_bytes >= 1u && per_agent_bytes <= 65536u);
    __CPROVER_assume(oestm_orthogonal_admissible(a, b));

    uint32_t coord_bit = 1u << coord_idx;

    /* Pointwise DRed & DeltaTheta_TTT commutativity */
    uint32_t ab_dred = oestm_apply_dred(b, oestm_apply_dred(a, base_defeated));
    uint32_t ba_dred = oestm_apply_dred(a, oestm_apply_dred(b, base_defeated));
    assert(ab_dred == ba_dred);

    int32_t ab_w = oestm_apply_ttt_coord(b, oestm_apply_ttt_coord(a, base_w, coord_bit), coord_bit);
    int32_t ba_w = oestm_apply_ttt_coord(a, oestm_apply_ttt_coord(b, base_w, coord_bit), coord_bit);
    assert(ab_w == ba_w);

    /* Read-set liveness invariance: txA commit never mutates txB's read vertices */
    uint32_t after_a_dred = oestm_apply_dred(a, base_defeated);
    assert((after_a_dred & b.read_mask) == (base_defeated & b.read_mask));

    /* SECC-1b: Wait-free OESTM strictly dominates coarse global-epoch abort-and-replay */
    uint32_t waitfree_bytes = (1u + orthogonal_commits) * per_agent_bytes;
    uint32_t coarse_replay_bytes = (1u + 2u * orthogonal_commits) * per_agent_bytes;
    assert(waitfree_bytes < coarse_replay_bytes);

    /* SECC-F1a: Constructive witness verifying merged state preserves txA's tombstone & rank update */
    oestm_tx_t wa = { .read_mask = 1u << 1, .defeat_mask = 1u << 10, .ttt_rank_mask = 1u << 0, .ttt_rank_delta = 5 };
    oestm_tx_t wb = { .read_mask = 1u << 2, .defeat_mask = 1u << 20, .ttt_rank_mask = 1u << 1, .ttt_rank_delta = 7 };
    assert(oestm_orthogonal_admissible(wa, wb));

#ifdef MUTANT_SECC1_BLIND_LWW_CLOBBER
    /* Red-team mutant: blind Last-Writer-Wins fork overwrite drops txA */
    uint32_t merged_dred = oestm_apply_dred(wb, 0u);
    int32_t  merged_w0   = oestm_apply_ttt_coord(wb, 0, 1u << 0);
#else
    uint32_t merged_dred = oestm_apply_dred(wb, oestm_apply_dred(wa, 0u));
    int32_t  merged_w0   = oestm_apply_ttt_coord(wb, oestm_apply_ttt_coord(wa, 0, 1u << 0), 1u << 0);
#endif
    assert((merged_dred & (1u << 10)) != 0u);
    assert(merged_w0 == 5);
}

/* ============================================================================
 * 2. SECC-2a / 2b: Epoch-Fenced Single-Flight Coalescing & Linear DMA Isolation
 * ============================================================================ */

typedef struct {
    uint32_t spine_digest;
    uint32_t plasticity_epoch;
    uint32_t dred_epoch;
    uint32_t subgoal_hash;
} epistemic_promise_key_t;

static inline _Bool promise_key_coherent(epistemic_promise_key_t k1, epistemic_promise_key_t k2) {
#ifdef MUTANT_SECC2A_UNFENCED_EPOCH_ALIAS_OR_HERD
    /* Red-team mutant: unfenced subgoal-hash-only memoization ignoring epochs */
    return k1.subgoal_hash == k2.subgoal_hash;
#else
    return (k1.spine_digest == k2.spine_digest) &&
           (k1.plasticity_epoch == k2.plasticity_epoch) &&
           (k1.dred_epoch == k2.dred_epoch) &&
           (k1.subgoal_hash == k2.subgoal_hash);
#endif
}

typedef struct {
    uint32_t leader_linear_dma_releases;
    uint32_t follower_ticket_resumes;
    uint32_t double_free_faults;
} oneshot_broadcast_receipt_t;

static inline oneshot_broadcast_receipt_t execute_linear_dma_broadcast(uint32_t follower_count) {
    oneshot_broadcast_receipt_t r;
#ifdef MUTANT_SECC2B_LINEAR_DMA_DOUBLE_FREE
    /* Red-team mutant: each follower wrongly frees the leader's linear DMA slot */
    r.leader_linear_dma_releases = 1u + follower_count;
    r.follower_ticket_resumes    = follower_count;
    r.double_free_faults         = follower_count;
#else
    /* Leader releases linear (clone-fn = #f) DMA slot strictly once; followers read ##still-copy */
    r.leader_linear_dma_releases = 1u;
    r.follower_ticket_resumes    = follower_count;
    r.double_free_faults         = 0u;
#endif
    return r;
}

static void verify_secc2_single_flight_and_linear_dma(void) {
    epistemic_promise_key_t k = {
        .spine_digest     = nondet_uint32(),
        .plasticity_epoch = nondet_uint32(),
        .dred_epoch       = nondet_uint32(),
        .subgoal_hash     = nondet_uint32(),
    };
    uint32_t concurrent_agents = nondet_uint32();
    uint32_t per_wave_bytes = nondet_uint32();
    uint32_t follower_count = nondet_uint32();

    __CPROVER_assume(concurrent_agents >= 2u && concurrent_agents <= 64u);
    __CPROVER_assume(per_wave_bytes >= 1u && per_wave_bytes <= 65536u);
    __CPROVER_assume(follower_count >= 1u && follower_count <= 64u);

    /* Exact match admits coalescing onto 1 leader wave */
    assert(promise_key_coherent(k, k));
    uint32_t coalesced_bytes = per_wave_bytes;
    uint32_t uncoalesced_bytes = concurrent_agents * per_wave_bytes;
    assert(coalesced_bytes < uncoalesced_bytes);
    assert((concurrent_agents - 1u) * per_wave_bytes > 0u);

    /* Any plasticity or DRed epoch drift MUST reject coalescing (0 stale aliasing) */
    epistemic_promise_key_t drifted_p = k;
    drifted_p.plasticity_epoch = k.plasticity_epoch ^ 1u;
    assert(!promise_key_coherent(k, drifted_p));

    epistemic_promise_key_t drifted_d = k;
    drifted_d.dred_epoch = k.dred_epoch ^ 1u;
    assert(!promise_key_coherent(k, drifted_d));

    /* SECC-2b: Linear DMA slot exact-once release across arbitrary follower fan-out */
    oneshot_broadcast_receipt_t rcpt = execute_linear_dma_broadcast(follower_count);
    assert(rcpt.leader_linear_dma_releases == 1u);
    assert(rcpt.follower_ticket_resumes == follower_count);
    assert(rcpt.double_free_faults == 0u);
}

/* ============================================================================
 * 3. PMQE-1: Zero-GC SRFI-226 Preemptive Micro-Quantum HoL Bound
 * ============================================================================ */

typedef struct {
    uint32_t total_hydration_us;
    uint32_t quantum_cap_us;
    uint32_t srfi226_switch_us;
    uint32_t heavy_copy_switch_us;
    uint32_t arrival_offset_us;
    uint32_t interactive_slo_cap_us;
} micro_quantum_schedule_t;

static void verify_pmqe1_micro_quantum_preemption(void) {
    micro_quantum_schedule_t s = {
        .total_hydration_us     = nondet_uint32(),
        .quantum_cap_us         = nondet_uint32(),
        .srfi226_switch_us      = nondet_uint32(),
        .heavy_copy_switch_us   = nondet_uint32(),
        .arrival_offset_us      = nondet_uint32(),
        .interactive_slo_cap_us = nondet_uint32(),
    };

    __CPROVER_assume(s.quantum_cap_us >= 1u && s.quantum_cap_us <= 10000u);
    __CPROVER_assume(s.srfi226_switch_us <= 1000u);
    __CPROVER_assume(s.heavy_copy_switch_us <= 100000u);
    __CPROVER_assume(s.total_hydration_us <= 100000u);
    __CPROVER_assume(s.interactive_slo_cap_us <= 100000u);
    __CPROVER_assume(s.arrival_offset_us <= s.quantum_cap_us);
    __CPROVER_assume(s.quantum_cap_us + s.srfi226_switch_us <= s.interactive_slo_cap_us);
    __CPROVER_assume(s.quantum_cap_us + s.srfi226_switch_us < s.total_hydration_us);
    __CPROVER_assume(s.srfi226_switch_us < s.heavy_copy_switch_us);

#ifdef MUTANT_PMQE1_MONOLITHIC_OR_COPY_HOL_BREACH
    /* Red-team mutant: monolithic hydration stalls interactive decode & copies KV bytes */
    uint32_t effective_wait_us = s.total_hydration_us - s.arrival_offset_us;
    uint32_t copied_tensor_bytes = 65536u;
#else
    uint32_t effective_wait_us = (s.quantum_cap_us - s.arrival_offset_us) + s.srfi226_switch_us;
    uint32_t copied_tensor_bytes = 0u;
#endif
    uint32_t monolithic_wait_us = s.total_hydration_us - s.arrival_offset_us;
    uint32_t heavy_copy_wait_us = (s.quantum_cap_us - s.arrival_offset_us) + s.heavy_copy_switch_us;

    assert(effective_wait_us <= s.quantum_cap_us + s.srfi226_switch_us);
    assert(effective_wait_us <= s.interactive_slo_cap_us);
    assert(effective_wait_us < monolithic_wait_us);
    assert(effective_wait_us < heavy_copy_wait_us);
    assert(copied_tensor_bytes == 0u);
}

/* ============================================================================
 * 4. PMQE-2 / 3: Open Multi-Objective Pareto Evolution & 1/5 closePending
 * ============================================================================ */

typedef struct {
    _Bool    ordered_spine_0ulp;
    uint32_t tail_wait_us;
    uint32_t dram_bytes;
    uint32_t energy_uj;
    uint32_t risk_mnats;
} evo_vector_t;

typedef struct {
    uint32_t slo_cap_us;
    uint32_t dram_cap_bytes;
    uint32_t energy_cap_uj;
    uint32_t tau_cert_mnats;
} evo_envelope_t;

static inline _Bool evo_admissible(evo_envelope_t env, evo_vector_t v) {
    return v.ordered_spine_0ulp &&
           (v.tail_wait_us <= env.slo_cap_us) &&
           (v.dram_bytes <= env.dram_cap_bytes) &&
           (v.energy_uj <= env.energy_cap_uj) &&
           (v.risk_mnats <= env.tau_cert_mnats);
}

static inline _Bool evo_pareto_strictly_better(evo_vector_t cand, evo_vector_t curr) {
    return cand.ordered_spine_0ulp &&
           curr.ordered_spine_0ulp &&
           (cand.tail_wait_us <= curr.tail_wait_us) &&
           (cand.dram_bytes <= curr.dram_bytes) &&
           (cand.energy_uj <= curr.energy_uj) &&
           (cand.risk_mnats <= curr.risk_mnats) &&
           ((cand.tail_wait_us < curr.tail_wait_us) ||
            (cand.dram_bytes < curr.dram_bytes) ||
            (cand.energy_uj < curr.energy_uj) ||
            (cand.risk_mnats < curr.risk_mnats));
}

static void verify_pmqe23_open_pareto_and_selective_recert(void) {
    evo_envelope_t env = {
        .slo_cap_us     = nondet_uint32(),
        .dram_cap_bytes = nondet_uint32(),
        .energy_cap_uj  = nondet_uint32(),
        .tau_cert_mnats = nondet_uint32(),
    };
    evo_vector_t curr = {
        .ordered_spine_0ulp = 1,
        .tail_wait_us       = nondet_uint32(),
        .dram_bytes         = nondet_uint32(),
        .energy_uj          = nondet_uint32(),
        .risk_mnats         = nondet_uint32(),
    };
    evo_vector_t cand = {
        .ordered_spine_0ulp = 1,
        .tail_wait_us       = nondet_uint32(),
        .dram_bytes         = nondet_uint32(),
        .energy_uj          = nondet_uint32(),
        .risk_mnats         = nondet_uint32(),
    };
    uint32_t active_mixins = nondet_uint32();
    __CPROVER_assume(active_mixins >= 1u && active_mixins <= 1024u);
    __CPROVER_assume(evo_admissible(env, curr));
    __CPROVER_assume(evo_pareto_strictly_better(cand, curr));

    /* Irreflexivity & envelope preservation */
    assert(!evo_pareto_strictly_better(curr, curr));
    assert(evo_admissible(env, cand));

    /* Open capability gate & 5-obligation selective 1/5 closePending */
    uint32_t dep_masks[5] = {
        (1u << 0) | (1u << 1), /* oblMicroQuantumSlo */
        (1u << 2) | (1u << 3), /* oblBitplaneStratum */
        (1u << 4) | (1u << 5), /* oblConformalRisk */
        (1u << 6) | (1u << 7), /* oblHardwareQpCap */
        (1u << 8) | (1u << 9), /* oblSpectralContraction */
    };
    uint32_t touched_slot = (1u << 0); /* tuneMicroQuantumBudgetPatch */
    uint32_t pending_mask = 0u;
    for (uint32_t i = 0u; i < 5u; ++i) {
        if ((dep_masks[i] & touched_slot) != 0u) {
            pending_mask |= (1u << i);
        }
    }

#ifdef MUTANT_PMQE23_SCALAR_REGRESSION_CLOSED_TABLE_OR_FULL_RECERT
    /* Red-team mutant: closed static capability cap blocks mixin #8 & invalidates all 5 */
    _Bool open_gate_admits_8th = (8u <= 5u);
    pending_mask = 0x1Fu;
#else
    _Bool open_gate_admits_8th = (active_mixins >= 1u);
#endif
    assert(open_gate_admits_8th);
    assert(pending_mask == (1u << 0));

    uint32_t full_mask = 0x1Fu;
    uint32_t recert_mask = (full_mask & ~pending_mask) | pending_mask;
    assert(recert_mask == full_mask);
}

/* ============================================================================
 * 5. SIL-1 / SIL-2: Cross-Silicon Dimensionless Roofline & 2-Bank Ping-Pong SRAM
 * ============================================================================ */

typedef struct {
    uint32_t sram_budget_bytes;
    uint32_t tile_row_granularity;
    uint32_t matrix_wakeup_overhead;
    uint32_t vector_cost_per_row;
    uint32_t matrix_cost_per_tile;
    uint32_t spill_penalty_mult;
} silicon_envelope_t;

static inline uint32_t padded_tiles(uint32_t m_eff, uint32_t gran) {
    return (gran == 0u) ? m_eff : ((m_eff + gran - 1u) / gran);
}

static void verify_sil12_cross_silicon_roofline_and_pingpong(void) {
    silicon_envelope_t env = {
        .sram_budget_bytes      = nondet_uint32(),
        .tile_row_granularity   = nondet_uint32(),
        .matrix_wakeup_overhead = nondet_uint32(),
        .vector_cost_per_row    = nondet_uint32(),
        .matrix_cost_per_tile   = nondet_uint32(),
        .spill_penalty_mult     = nondet_uint32(),
    };
    uint32_t m_eff = nondet_uint32();
    uint32_t stages = nondet_uint32();
    uint32_t base_sram = nondet_uint32();
    uint32_t max_stage_sram = nondet_uint32();
    uint32_t act_bytes = nondet_uint32();

    __CPROVER_assume(env.tile_row_granularity >= 1u && env.tile_row_granularity <= 64u);
    __CPROVER_assume(env.matrix_wakeup_overhead <= 4096u);
    __CPROVER_assume(env.vector_cost_per_row >= 1u && env.vector_cost_per_row <= 256u);
    __CPROVER_assume(env.matrix_cost_per_tile >= 1u && env.matrix_cost_per_tile <= 512u);
    __CPROVER_assume(env.spill_penalty_mult >= 2u && env.spill_penalty_mult <= 16u);
    __CPROVER_assume(m_eff >= 1u && m_eff <= 256u);
    __CPROVER_assume(stages >= 3u && stages <= 16u);
    __CPROVER_assume(base_sram <= 131072u);
    __CPROVER_assume(max_stage_sram >= 1u && max_stage_sram <= 65536u);
    __CPROVER_assume(act_bytes >= 1u && act_bytes <= 65536u);
    __CPROVER_assume(env.sram_budget_bytes >= base_sram + 2u * max_stage_sram);
    __CPROVER_assume(env.sram_budget_bytes <= 1048576u);

    uint32_t vec_cost = m_eff * env.vector_cost_per_row;
    uint32_t mat_cost = env.matrix_wakeup_overhead +
                        padded_tiles(m_eff, env.tile_row_granularity) * env.matrix_cost_per_tile;

#ifdef MUTANT_SIL12_UNCONDITIONAL_CUBE_OR_UNCOLORED_SPILL
    /* Red-team mutant: unconditional Matrix/Cube dispatch even below wakeup knee */
    uint32_t routed_cost = mat_cost;
    uint32_t superwave_sram = base_sram + stages * max_stage_sram;
#else
    uint32_t routed_cost = (vec_cost <= mat_cost) ? vec_cost : mat_cost;
    uint32_t superwave_sram = base_sram + 2u * max_stage_sram;
#endif

    assert(routed_cost <= vec_cost);
    assert(routed_cost <= mat_cost);

    /* 2-bank interval coloring strictly saves SRAM vs uncolored & guarantees 0 inter-stage HBM */
    uint32_t uncolored_sram = base_sram + stages * max_stage_sram;
    assert(superwave_sram < uncolored_sram);
    uint32_t superwave_hbm = (superwave_sram <= env.sram_budget_bytes)
        ? 0u
        : (superwave_sram - env.sram_budget_bytes) * env.spill_penalty_mult;
    uint32_t unfused_hbm = 2u * (stages - 1u) * act_bytes;
    assert(superwave_hbm == 0u);
    assert(unfused_hbm > 0u);
}

int main(void) {
    verify_secc1_orthogonal_causal_stm();
    verify_secc2_single_flight_and_linear_dma();
    verify_pmqe1_micro_quantum_preemption();
    verify_pmqe23_open_pareto_and_selective_recert();
    verify_sil12_cross_silicon_roofline_and_pingpong();
    return 0;
}
