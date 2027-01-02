/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC_FLAGS: --bounds-check --signed-overflow-check --unsigned-overflow-check --unwind 8 --unwinding-assertions
 * CBMC_MUTANTS: MUTANT_NAIVE_FIXED_ANNIHILATION MUTANT_UNNORMALIZED_QUOTIENT_COMMIT MUTANT_OVER_OCCUPANCY_SPIN_DEADLOCK MUTANT_MISSING_COHERENT_DEVICE_FENCE MUTANT_UNTICKETED_RING_ABA MUTANT_UNSPLIT_MIMO_EXPERT_LEAK MUTANT_MIMO_ALIEN_KV_THRASH MUTANT_EGRAPH_FP_REASSOCIATE MUTANT_UNVERIFIED_TRACE_JIT_SPLICE
 *
 * Bit-Precise IEEE-754 C11 Symbolic Model-Checking & Falsification Harness for
 * RFC-0005 (01.05): Four-Dimensional +1.5-Gen Beyond-Bandwidth Inference Axioms:
 *   1. Dimension I-A : Floor & Quarter-ULP Guarded Super32 IEEE-754 Annihilation
 *                      (`float_bits(O_old + contrib) == float_bits(O_old)`) vs
 *                      Naive `-18.0` cancellation/subnormal leak counterexample.
 *   2. Dimension I-B : Idempotent Canonical-Draft Quotient Bisimulation (`N(y_d) == y_d`)
 *                      vs State-Transcript Schizophrenia on un-normalized draft commits.
 *   3. Dimension II  : CPS Persistent Megakernel Occupancy Lock (`<= 19 * K_res`),
 *                      MSL 3.1 `coherent(device)` release/acquire L1 cache visibility,
 *                      and Monotonic Ticketed-Epoch Ring ABA-freedom across multi-wave loops.
 *   4. Dimension III : Phase-Split Masked MIMO 8x8 Dark-Slot Multiplexing (`0` extra
 *                      MoE expert bytes via `(req & ~spine) == 0`, `0` alien-KV thrash).
 *   5. Dimension IV  : Ordered-Spine POO E-Graph IEEE-754 `0-ULP` Congruence (forbidding
 *                      non-associative `(a+b)+c -> a+(b+c)` drift) & `< 256 B` Byzantine
 *                      Trace-JIT zero-distribution-drift + zero-prompt-leak gate.
 */

#include <assert.h>
#include <stdint.h>

extern uint32_t nondet_u32(void);
extern int32_t  nondet_i32(void);
extern float    nondet_float(void);

#define M2_PRO_GPU_CORES     19u
#define MAX_REGS_PER_THREAD  56u
#define MAX_TG_SRAM_BYTES    32768u
#define SUPER32_BLOCK_TOKENS 32u
#define TRACE_PKT_MAX_BYTES  256u

static uint32_t float_to_bits(float x) {
    union { float f; uint32_t u; } u;
    u.f = x;
    return u.u;
}

static float abs_f32(float x) {
    return (x < 0.0f) ? -x : x;
}

/* ── Dimension I-A: Super32 IEEE-754 Machine-Epsilon Annihilation Gate ── */
static int should_skip_super32_v_block(
    float o_running_coord,
    float exp_gap_upper,   /* upper bound on exp(s_B_max - m_running) >= 0 */
    float v_block_abs_max)
{
    float contrib_upper = 32.0f * exp_gap_upper * v_block_abs_max;
#ifdef MUTANT_NAIVE_FIXED_ANNIHILATION
    /* Red-Team Conjecture Gap: checks ONLY exp(s - m) <= e^-18 (~1.523e-8f),
     * ignoring cancelled/small |o_running_coord|! CBMC falsifies 0-ULP! */
    (void)o_running_coord;
    (void)contrib_upper;
    return (exp_gap_upper <= 1.523e-8f) ? 1 : 0;
#else
    /* Blue-Team Gap-Free Law: requires non-cancelled accumulator floor |O| >= 0.5f
     * and block contribution strictly below 2^-26 * |O| (quarter of FP32 ULP at |O|),
     * guaranteeing round-to-nearest-even sticky-bit annihilation to 0 bits! */
    float o_abs = abs_f32(o_running_coord);
    if (o_abs < 0.5f) return 0;
    return (contrib_upper <= (o_abs * 1.4901161e-8f)) ? 1 : 0; /* 2^-26 = 1.4901161e-8f */
#endif
}

/* ── Dimension I-B: Idempotent Quotient-Space Verification (`N(v) = v & ~1u`) ── */
static uint32_t canonical_norm(uint32_t tok) {
    return tok & ~1u; /* Even token ID is canonical representative of synonym pair {2k, 2k+1} */
}

typedef struct {
    int      accepted_chain;
    uint32_t kv_state_tok;
    uint32_t transcript_tok;
} quotient_commit_t;

static quotient_commit_t verify_quotient_step(uint32_t draft_tok, uint32_t target_tok, int strict_bit_mode) {
    quotient_commit_t res = { 0, 0u, 0u };
    if (strict_bit_mode) {
        if (draft_tok == target_tok) {
            res.accepted_chain = 1;
            res.kv_state_tok   = draft_tok;
            res.transcript_tok = draft_tok;
        } else {
            res.accepted_chain = 0;
            res.kv_state_tok   = target_tok;
            res.transcript_tok = target_tok;
        }
        return res;
    }
#ifdef MUTANT_UNNORMALIZED_QUOTIENT_COMMIT
    /* Red-Team Gap: accepts non-canonical draft_tok (e.g. 2k+1) when N(draft)==N(target),
     * leaving KV cache conditioned on raw draft_tok (2k+1) while committing N(target) (2k)! */
    if (canonical_norm(draft_tok) == canonical_norm(target_tok)) {
        res.accepted_chain = 1;
        res.kv_state_tok   = draft_tok;
        res.transcript_tok = canonical_norm(target_tok);
        return res;
    }
#else
    /* Blue-Team Gap-Free Law: Draft DFA restricts draft_tok to V_N (canonical_norm(d) == d);
     * chain acceptance holds iff draft_tok is ALREADY canonical AND matches canonical_norm(target)! */
    if (draft_tok == canonical_norm(draft_tok) &&
        draft_tok == canonical_norm(target_tok)) {
        res.accepted_chain = 1;
        res.kv_state_tok   = draft_tok;
        res.transcript_tok = draft_tok;
        return res;
    }
#endif
    /* Fallback rewind to canonical target representative */
    res.accepted_chain = 0;
    res.kv_state_tok   = canonical_norm(target_tok);
    res.transcript_tok = canonical_norm(target_tok);
    return res;
}

/* ── Dimension II: CPS Persistent Megakernel Occupancy, Fence & Ticketed Ring ── */
static int admit_cps_megakernel_launch(
    uint32_t regs_per_thread,
    uint32_t sram_bytes,
    uint32_t k_resident_per_core,
    uint32_t launched_threadgroups)
{
    uint32_t max_resident_wgs = M2_PRO_GPU_CORES * k_resident_per_core;
#ifdef MUTANT_OVER_OCCUPANCY_SPIN_DEADLOCK
    (void)max_resident_wgs;
    return (regs_per_thread <= MAX_REGS_PER_THREAD && sram_bytes <= MAX_TG_SRAM_BYTES) ? 1 : 0;
#else
    return (regs_per_thread <= MAX_REGS_PER_THREAD &&
            sram_bytes <= MAX_TG_SRAM_BYTES &&
            launched_threadgroups >= 1u &&
            launched_threadgroups <= max_resident_wgs) ? 1 : 0;
#endif
}

static uint32_t cross_core_read_tile_gen(uint32_t slc_written_gen, uint32_t stale_l1_gen, int has_coherent_fence) {
#ifdef MUTANT_MISSING_COHERENT_DEVICE_FENCE
    (void)has_coherent_fence;
    return stale_l1_gen; /* Bug: relaxed atomic counter without coherent(device) fence reads stale L1! */
#else
    return has_coherent_fence ? slc_written_gen : stale_l1_gen;
#endif
}

static int ring_dependency_satisfied(
    uint32_t consumer_epoch,
    uint32_t deps_per_stage,
    uint32_t producer_epoch,
    uint32_t producer_done_in_epoch)
{
#ifdef MUTANT_UNTICKETED_RING_ABA
    /* Bug: checks only un-ticketed per-stage count (mod deps_per_stage + 1), allowing
     * a fast core in epoch+1 or unreset stale count from epoch-1 to alias consumer_epoch! */
    (void)consumer_epoch;
    (void)producer_epoch;
    return (producer_done_in_epoch == deps_per_stage) ? 1 : 0;
#else
    uint32_t producer_ticket = producer_epoch * deps_per_stage + producer_done_in_epoch;
    uint32_t target_ticket   = consumer_epoch * deps_per_stage + deps_per_stage;
    return (producer_epoch == consumer_epoch && producer_ticket == target_ticket) ? 1 : 0;
#endif
}

/* ── Dimension III: Phase-Split Masked MIMO 8x8 Dark-Slot Router ── */
typedef struct {
    int      admitted_dense;
    int      admitted_attn;
    int      admitted_moe;
    uint32_t extra_expert_bytes;
    uint32_t extra_alien_kv_bytes;
} mimo_row_schedule_t;

static mimo_row_schedule_t schedule_mimo_dark_row(
    int      shares_parent_prefix,
    int      is_single_block_scrub,
    uint32_t alien_kv_bytes,
    uint32_t row_expert_mask,
    uint32_t primary_spine_expert_mask)
{
    mimo_row_schedule_t s = { 1, 0, 0, 0u, 0u };

    /* Phase B: Attention / GDN Recurrence */
#ifdef MUTANT_MIMO_ALIEN_KV_THRASH
    s.admitted_attn = 1;
    if (!shares_parent_prefix && !is_single_block_scrub) {
        s.extra_alien_kv_bytes = alien_kv_bytes;
    }
#else
    if (shares_parent_prefix || is_single_block_scrub) {
        s.admitted_attn = 1;
        s.extra_alien_kv_bytes = 0u;
    }
#endif

    /* Phase C: Routed MoE FFN */
#ifdef MUTANT_UNSPLIT_MIMO_EXPERT_LEAK
    s.admitted_moe = 1;
    if ((row_expert_mask & ~primary_spine_expert_mask) != 0u) {
        s.extra_expert_bytes = 100400000u; /* +100.4 MB DRAM expert stall! */
    }
#else
    if ((row_expert_mask & ~primary_spine_expert_mask) == 0u) {
        s.admitted_moe = 1;
        s.extra_expert_bytes = 0u;
    }
#endif
    return s;
}

/* ── Dimension IV-A: Ordered-Spine POO E-Graph IEEE-754 0-ULP Congruence ── */
static float egraph_rewrite_reduction3(float a, float b, float c, int soa_coalesced_flag) {
    (void)soa_coalesced_flag; /* Layout/register rewrites preserve exact summation tree ((a + b) + c) */
#ifdef MUTANT_EGRAPH_FP_REASSOCIATE
    /* Red-Team Gap: allows algebraic associativity rewrite (a + b) + c -> a + (b + c)! */
    return a + (b + c);
#else
    /* Blue-Team Ordered-Spine Law: reduction spine order is frozen! */
    return (a + b) + c;
#endif
}

/* ── Dimension IV-B: < 256 B Byzantine Trace-JIT Macro-Draft Gate ── */
static int admit_trace_jit_commit(
    uint32_t pkt_bytes,
    int      contains_raw_prompt_tokens,
    int      passed_local_target_0ulp_wave)
{
#ifdef MUTANT_UNVERIFIED_TRACE_JIT_SPLICE
    /* HYPIC-style bug: splices cached/gossiped trace directly without target 0-ULP wave! */
    (void)passed_local_target_0ulp_wave;
    return (pkt_bytes <= TRACE_PKT_MAX_BYTES && !contains_raw_prompt_tokens) ? 1 : 0;
#else
    return (pkt_bytes <= TRACE_PKT_MAX_BYTES &&
            !contains_raw_prompt_tokens &&
            passed_local_target_0ulp_wave) ? 1 : 0;
#endif
}

int main(void) {
    /* 1. Bit-Precise IEEE-754 Super32 Annihilation 0-ULP Proof */
    uint32_t idx = nondet_u32() & 3u;
    /* Representative accumulator magnitudes including 0.0f cancellation & normal scale */
    const float o_samples[4]   = { 0.0f, 1.0e-5f, 0.75f, 4.5f };
    const float exp_samples[4] = { 1.0e-8f, 2.0e-10f, 1.0e-10f, 5.0e-7f };
    const float v_samples[4]   = { 1.0f, 2.0f, 1.5f, 3.0f };
    uint32_t ei = nondet_u32() & 3u;
    uint32_t vi = nondet_u32() & 3u;

    float o_old = o_samples[idx];
    float e_up  = exp_samples[ei];
    float v_val = v_samples[vi];
    float exact_sum = o_old + (32.0f * e_up * v_val);
    int   skip      = should_skip_super32_v_block(o_old, e_up, v_val);
    float fast_sum  = skip ? o_old : exact_sum;
    /* STRICT BIT-FOR-BIT IEEE-754 0-ULP ASSERTION: */
    assert(float_to_bits(fast_sum) == float_to_bits(exact_sum));

    /* 2. Quotient-Space State-Transcript Bisimulation Proof */
    uint32_t d_tok  = nondet_u32() & 15u;
    uint32_t t_tok  = nondet_u32() & 15u;
    int      strict = (int)(nondet_u32() & 1u);
    quotient_commit_t qc = verify_quotient_step(d_tok, t_tok, strict);
    /* Committed KV state token MUST ALWAYS equal committed transcript token (zero schizophrenia)! */
    assert(qc.kv_state_tok == qc.transcript_tok);
    if (!strict) {
        assert(canonical_norm(qc.transcript_tok) == canonical_norm(t_tok));
    } else {
        assert(qc.transcript_tok == t_tok);
    }

    /* 3. CPS Persistent Megakernel Occupancy, L1 Coherency & Ticketed-Epoch ABA Proof */
    uint32_t regs  = (nondet_u32() % 80u) + 16u;
    uint32_t sram  = (nondet_u32() % 49152u);
    uint32_t k_res = (nondet_u32() % 4u) + 1u;
    uint32_t wgs   = (nondet_u32() % 128u) + 1u;
    if (admit_cps_megakernel_launch(regs, sram, k_res, wgs)) {
        assert(regs <= MAX_REGS_PER_THREAD);
        assert(sram <= MAX_TG_SRAM_BYTES);
        assert(wgs <= M2_PRO_GPU_CORES * k_res); /* Zero Watchdog spin-deadlock! */
    }

    uint32_t slc_gen = (nondet_u32() % 1000u) + 2u;
    uint32_t l1_old  = slc_gen - 1u;
    uint32_t obs_gen = cross_core_read_tile_gen(slc_gen, l1_old, 1);
    assert(obs_gen == slc_gen); /* Zero stale Apple GPU L1 cache read! */

    uint32_t c_ep = (nondet_u32() % 16u) + 1u;
    uint32_t p_ep = c_ep - 1u; /* Stale epoch producer that already hit deps_per_stage */
    assert(!ring_dependency_satisfied(c_ep, 8u, p_ep, 8u)); /* Zero ABA epoch aliasing! */
    assert(ring_dependency_satisfied(c_ep, 8u, c_ep, 8u));

    /* 4. Phase-Split Masked MIMO 8x8 Dark-Slot Zero-Bandwidth Proof */
    int      sh_parent = (int)(nondet_u32() & 1u);
    int      is_scrub  = (int)(nondet_u32() & 1u);
    uint32_t alien_kv  = (nondet_u32() % 65536u) + 4096u;
    uint32_t r_mask    = nondet_u32() & 0xFFu;
    uint32_t s_mask    = nondet_u32() & 0xFFu;
    mimo_row_schedule_t ms = schedule_mimo_dark_row(sh_parent, is_scrub, alien_kv, r_mask, s_mask);
    assert(ms.extra_expert_bytes == 0u);
    assert(ms.extra_alien_kv_bytes == 0u);
    if (ms.admitted_moe) {
        assert((r_mask & ~s_mask) == 0u);
    }

    /* 5. Ordered-Spine POO E-Graph IEEE-754 0-ULP Congruence & Byzantine Trace-JIT Gate */
    const float fa_arr[2] = { 1.0f, 16777216.0f };
    const float fb_arr[2] = { -1.0f, 1.0f };
    const float fc_arr[2] = { 1.0e-7f, 1.0f };
    uint32_t ri = nondet_u32() & 1u;
    float orig_red = (fa_arr[ri] + fb_arr[ri]) + fc_arr[ri];
    float egr_red  = egraph_rewrite_reduction3(fa_arr[ri], fb_arr[ri], fc_arr[ri], 1);
    assert(float_to_bits(egr_red) == float_to_bits(orig_red));

    uint32_t pbytes = (nondet_u32() % 512u) + 32u;
    int      raw_leak = (int)(nondet_u32() & 1u);
    int      ver_ok   = (int)(nondet_u32() & 1u);
    if (admit_trace_jit_commit(pbytes, raw_leak, ver_ok)) {
        assert(pbytes <= TRACE_PKT_MAX_BYTES);
        assert(!raw_leak);
        assert(ver_ok);
    }

    return 0;
}
