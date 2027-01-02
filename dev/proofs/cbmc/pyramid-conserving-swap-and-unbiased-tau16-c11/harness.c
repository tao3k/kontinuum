/*
 * CBMC C11 Bounded Verification Harness for Phase D (`PCS-1..PCS-4`):
 * Pyramid-Conserving Bijective T1 <-> Q3/Q2 Swap, Unbiased tau16 Calibration,
 * Compact OOV-Backed Draft FR-Spec Shortlist & Topic-Shift Calibration Hygiene.
 *
 * Strictly zero undefined behavior, zero signed overflow, and 100% mutant kill.
 */
#include <assert.h>
#include <stdbool.h>
#include <stdint.h>

extern uint32_t nondet_u32(void);
extern uint8_t  nondet_u8(void);
extern void __CPROVER_assume(bool);

static inline uint32_t u32_min(uint32_t a, uint32_t b) { return a < b ? a : b; }
static inline uint32_t u32_max(uint32_t a, uint32_t b) { return a > b ? a : b; }

static uint32_t pcs_t1_q3_atomic_swap(
    uint8_t cl, uint8_t pf, uint8_t q2s,
    uint32_t cfrk, uint32_t prs, uint32_t swp,
    uint8_t ov, uint8_t iq4, uint8_t iq2,
    uint32_t q2c, uint32_t q2l,
    uint8_t inq, uint32_t islt, uint8_t hf) {
#ifdef MUTANT_1
    /* Mutant 1: fail to block permanent ZeroUlpExact (`cfrk >= 2`). */
    if (cl || !q2s || prs > 0u || swp > 0u || !ov || iq4 || iq2 || q2c == 0u) return 0u;
#elif defined(MUTANT_2)
    /* Mutant 2: fail to gate on OS memory pressure / swapout. */
    if (cl || !q2s || cfrk >= 2u || !ov || iq4 || iq2 || q2c == 0u) return 0u;
#else
    if (cl || !q2s || cfrk >= 2u || prs > 0u || swp > 0u || !ov || iq4 || iq2 || q2c == 0u) return 0u;
#endif
#ifdef MUTANT_3
    /* Mutant 3: legacy drop bug — require q2l < q2c even on bijective swap! */
    if (inq && islt < q2c && q2l < q2c) return 1u;
#else
    if (inq && islt < q2c) return 1u;
#endif
    if (!pf && q2l < q2c && hf) return 2u;
    return 0u;
}

static uint32_t pcs_unbiased_tau16_milli(
    uint8_t first16, uint32_t cur_t8, uint32_t cur_t16, uint32_t obs_r) {
    uint32_t t8  = u32_min(6000u, u32_max(1000u, cur_t8));
    uint32_t t16 = u32_min(6000u, u32_max(t8, cur_t16));
    uint32_t obs = u32_min(6000u, u32_max(t8, obs_r));
    if (first16) {
#ifdef MUTANT_4
        /* Mutant 4: un-clamped first16 overwrite lets spike jump > t16 + 200. */
        return obs;
#else
        if (obs <= t16) return obs;
        return (t16 + u32_min(obs, t16 + 400u)) / 2u;
#endif
    } else {
#ifdef MUTANT_5
        /* Mutant 5: violate monotonicity floor `< t8`. */
        if (obs < t16) return obs / 2u;
        return (3u * t16 + u32_min(obs, t16 + 350u)) / 4u;
#else
        if (obs < t16) return (t16 + obs) / 2u;
        return (3u * t16 + u32_min(obs, t16 + 350u)) / 4u;
#endif
    }
}

static uint32_t pcs_compact_draft_frspec_k(
    uint8_t has_oov, uint32_t kt, uint32_t vs, uint32_t bcap) {
    uint32_t clamp_cap = u32_max(16384u, u32_min(65536u, bcap));
    uint32_t eff0      = (clamp_cap / 64u) * 64u;
    uint32_t qv        = (vs + 3u) / 4u;
    uint32_t vfloor    = u32_max(32768u, ((qv + 63u) / 64u) * 64u);
#ifdef MUTANT_6
    /* Mutant 6: fixed 32768 truncation violates V/4 coverage on 262K vocab! */
    uint32_t eff = (has_oov && vs >= 131072u && kt >= 32768u) ? u32_min(eff0, 32768u) : eff0;
#else
    uint32_t eff = (has_oov && vs >= 131072u && kt >= 32768u)
                     ? u32_min(eff0, u32_min(65536u, vfloor))
                     : eff0;
#endif
    uint32_t bounded = u32_min(kt, vs);
    uint32_t aligned = (bounded / 64u) * 64u;
#ifdef MUTANT_7
    /* Mutant 7: break 64-alignment on large aligned vocab. */
    if (aligned < 256u) return u32_min(bounded, eff);
    return (aligned <= eff) ? (aligned + 1u) : eff;
#else
    if (aligned < 256u) return u32_min(bounded, eff);
    if (aligned <= eff) return aligned;
    return eff;
#endif
}

static uint8_t pcs_topic_shift_cal_reset(uint32_t saved, uint32_t old_pos, uint32_t new_pos) {
    if (old_pos == 0u) return 0u;
    if (saved == 0u) return 1u;
#ifdef MUTANT_8
    /* Mutant 8: reset even on genuine multi-turn follow-up (`saved > 8`). */
    return (saved <= 32u && new_pos >= 16u && saved * 4u <= new_pos * 2u) ? 1u : 0u;
#else
    return (saved <= 8u && new_pos >= 16u && saved * 4u <= new_pos) ? 1u : 0u;
#endif
}

int main(void) {
    /* PCS-1 symbolic verification */
    uint8_t  cl   = nondet_u8() & 1u;
    uint8_t  pf   = nondet_u8() & 1u;
    uint8_t  q2s  = nondet_u8() & 1u;
    uint32_t cfrk = nondet_u32();
    uint32_t prs  = nondet_u32();
    uint32_t swp  = nondet_u32();
    uint8_t  ov   = nondet_u8() & 1u;
    uint8_t  iq4  = nondet_u8() & 1u;
    uint8_t  iq2  = nondet_u8() & 1u;
    uint32_t q2c  = nondet_u32();
    uint32_t q2l  = nondet_u32();
    uint8_t  inq  = nondet_u8() & 1u;
    uint32_t islt = nondet_u32();
    uint8_t  hf   = nondet_u8() & 1u;
    __CPROVER_assume(cfrk <= 4u && prs <= 3u && swp <= 3u && q2c <= 512u && q2l <= 512u && islt <= 512u);

    uint32_t act = pcs_t1_q3_atomic_swap(cl, pf, q2s, cfrk, prs, swp, ov, iq4, iq2, q2c, q2l, inq, islt, hf);
    assert(act <= 2u);
    if (cfrk >= 2u) assert(act == 0u);
    if (prs > 0u || swp > 0u) assert(act == 0u);
    /* Full 9 T1 + 119 Q3 = 128/128 bijective swap MUST return 1 on both decode and warm prefill! */
    assert(pcs_t1_q3_atomic_swap(0u, 0u, 1u, 0u, 0u, 0u, 1u, 0u, 0u, 119u, 119u, 1u, 42u, 0u) == 1u);
    assert(pcs_t1_q3_atomic_swap(0u, 1u, 1u, 0u, 0u, 0u, 1u, 0u, 0u, 119u, 119u, 1u, 42u, 0u) == 1u);
    /* Cold prefill (incoming not in Q3) suppresses free-slot spill! */
    assert(pcs_t1_q3_atomic_swap(0u, 1u, 1u, 0u, 0u, 0u, 1u, 0u, 0u, 119u, 10u, 0u, 0u, 1u) == 0u);

    /* PCS-2 symbolic verification */
    uint8_t  f16  = nondet_u8() & 1u;
    uint32_t t8   = nondet_u32();
    uint32_t t16  = nondet_u32();
    uint32_t obs  = nondet_u32();
    __CPROVER_assume(t8 <= 8000u && t16 <= 8000u && obs <= 12000u);

    uint32_t nt16 = pcs_unbiased_tau16_milli(f16, t8, t16, obs);
    uint32_t lo   = u32_min(6000u, u32_max(1000u, t8));
    assert(nt16 >= lo && nt16 <= 6000u);
    if (f16 && t8 >= 1000u && t8 <= t16 && t16 <= 6000u) {
        assert(nt16 <= t16 + 200u);
    }
    assert(pcs_unbiased_tau16_milli(1u, 2130u, 2900u, 3400u) == 3100u);
    assert(pcs_unbiased_tau16_milli(1u, 2130u, 2900u, 2650u) == 2650u);

    /* PCS-3 symbolic verification */
    uint8_t  oov  = nondet_u8() & 1u;
    uint32_t kt   = nondet_u32();
    uint32_t vs   = nondet_u32();
    uint32_t bcap = nondet_u32();
    __CPROVER_assume(kt <= 300000u && vs <= 300000u && bcap <= 100000u);

    uint32_t dk = pcs_compact_draft_frspec_k(oov, kt, vs, bcap);
    assert(dk <= u32_min(kt, vs));
    assert(dk <= 65536u);
    if (u32_min(kt, vs) >= 256u) assert((dk % 64u) == 0u);
    assert(pcs_compact_draft_frspec_k(1u, 88064u, 262144u, 65536u) == 65536u);
    assert(pcs_compact_draft_frspec_k(1u, 88064u, 151936u, 65536u) == 38016u);
    assert(pcs_compact_draft_frspec_k(1u, 65536u, 131072u, 65536u) == 32768u);

    /* PCS-4 symbolic verification */
    uint32_t sv = nondet_u32();
    uint32_t op = nondet_u32();
    uint32_t np = nondet_u32();
    __CPROVER_assume(sv <= 4096u && op <= 4096u && np <= 4096u);

    uint8_t rst = pcs_topic_shift_cal_reset(sv, op, np);
    if (op == 0u) assert(rst == 0u);
    if (sv > 8u)  assert(rst == 0u);
    assert(pcs_topic_shift_cal_reset(4u, 160u, 32u) == 1u);
    assert(pcs_topic_shift_cal_reset(24u, 123u, 64u) == 0u);
    return 0;
}
