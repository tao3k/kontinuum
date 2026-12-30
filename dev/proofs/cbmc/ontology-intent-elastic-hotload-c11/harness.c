/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC C11 Bounded Model Checking & Mutant-Killing Harness for Hardware-Adaptive
 * Elastic Surge Hot-Loading, Ontology-Memory 3-Plane Intent Residency & Causal
 * Zero-Zombie Unload, Prefill-Squatter-Free Continuous Hot-Reload, and Async
 * F_NOCACHE Compute-I/O Overlap + Wave-Union Amortization (`OEH-1..OEH-4`).
 *
 * Run baseline:
 *   cbmc harness.c --bounds-check --pointer-check --signed-overflow-check --unsigned-overflow-check
 * Run mutant checks:
 *   for m in 1 2 3 4 5 6; do cbmc -DMUTANT=$m harness.c; done (ALL MUST FAIL!)
 */

#include <assert.h>
#include <stdbool.h>
#include <stdint.h>

#ifndef MUTANT
#define MUTANT 0
#endif

extern uint64_t nondet_u64(void);
extern uint32_t nondet_u32(void);
extern bool nondet_bool(void);
extern void __CPROVER_assume(bool);

static inline uint32_t min_u32(uint32_t a, uint32_t b) { return a < b ? a : b; }
static inline uint32_t max_u32(uint32_t a, uint32_t b) { return a > b ? a : b; }

static inline uint32_t oeh_ceil_mib_from_kib(uint32_t kib) {
    return (kib + 1023u) / 1024u;
}

typedef struct {
    uint32_t base_floor_mib;
    uint32_t surge_extra_mib;
    uint32_t base_t1_cap;
    uint32_t surge_t1_cap;
    uint32_t t2_slots;
} oeh_envelope_t;

static oeh_envelope_t oeh_adaptive_envelope(
    uint32_t total_ram_mib, uint32_t avail_mib, uint32_t dense_mib, uint32_t kv_base_mib,
    uint32_t n_layers, uint32_t n_experts, uint32_t top_k, uint32_t slice_kib,
    uint32_t pressure_level, uint32_t swapout_pps, uint32_t intent_demand_bps)
{
    uint32_t hw_safe   = (total_ram_mib * 65u) / 100u;
    uint32_t min_stage = min_u32(n_experts, max_u32(1u, top_k));
    uint32_t min_viab  = dense_mib + kv_base_mib + oeh_ceil_mib_from_kib(min_stage * slice_kib);
    uint32_t raw_floor = (total_ram_mib * 11u) / 100u;
    uint32_t calm_fl   = min_u32(hw_safe, max_u32(min_viab, raw_floor));
    uint32_t base_fl   = (pressure_level >= 2u || swapout_pps > 0u)
                           ? min_u32(calm_fl, (hw_safe * 60u) / 100u)
                           : calm_fl;
    uint32_t want_st   = (slice_kib == 0u)
                           ? 0u
                           : min_u32(n_experts, max_u32(min_stage, min_u32(64u, 131072u / slice_kib)));
    uint32_t t2_slots  = (dense_mib + kv_base_mib + oeh_ceil_mib_from_kib(want_st * slice_kib) <= base_fl)
                           ? want_st : min_stage;
    uint32_t t2_mib    = oeh_ceil_mib_from_kib(t2_slots * slice_kib);
    uint32_t fixed_mib = dense_mib + kv_base_mib + t2_mib;
    uint32_t base_rem  = (base_fl > fixed_mib) ? (base_fl - fixed_mib) : 0u;
    uint32_t layer_kib = n_layers * slice_kib;
    uint32_t base_cap  = (layer_kib == 0u) ? 0u : min_u32(n_experts, (base_rem * 1024u) / layer_kib);

    bool stop_surge =
#if MUTANT == 1
        /* Mutant 1: forgets OS pressure_level contraction gate! */
        (swapout_pps > 0u || intent_demand_bps == 0u ||
         n_layers == 0u || n_experts == 0u || slice_kib == 0u || base_cap >= n_experts);
#else
        (pressure_level > 0u || swapout_pps > 0u || intent_demand_bps == 0u ||
         n_layers == 0u || n_experts == 0u || slice_kib == 0u || base_cap >= n_experts);
#endif
    if (stop_surge) {
        oeh_envelope_t out = { base_fl, 0u, base_cap, 0u, t2_slots };
        return out;
    }
    uint32_t avail_cap   = (avail_mib * 35u) / 100u;
    uint32_t hw_room     = (hw_safe > base_fl) ? (hw_safe - base_fl) : 0u;
    uint32_t raw_surge   =
#if MUTANT == 2
        /* Mutant 2: ignores avail_mib 35% cap! */
        hw_room;
#else
        min_u32(avail_cap, hw_room);
#endif
    uint32_t dem_surge   = (raw_surge * min_u32(10000u, intent_demand_bps)) / 10000u;
    uint32_t rem_exp     = n_experts - base_cap;
    uint32_t max_need    = oeh_ceil_mib_from_kib(n_layers * rem_exp * slice_kib);
    uint32_t surge_extra = min_u32(dem_surge, max_need);
    uint32_t surge_cap   = min_u32(rem_exp, (surge_extra * 1024u) / layer_kib);
    oeh_envelope_t out = { base_fl, surge_extra, base_cap, surge_cap, t2_slots };
    return out;
}

static uint32_t oeh_ontology_residency_action(
    bool is_base_core, uint32_t role_plane, uint32_t gql_hop,
    bool dred_defeated, bool clause_closed,
    uint32_t inflight_pins, uint32_t affinity_q16, uint32_t min_preload_q16)
{
#if MUTANT == 3
    /* Mutant 3: omits Base-Core frame invariance! */
    (void)is_base_core;
#else
    if (is_base_core) return 0u;
#endif
    if (dred_defeated || clause_closed) {
#if MUTANT == 4
        /* Mutant 4: unloads inflight-pinned slot immediately (UAF!) */
        (void)inflight_pins;
        return 1u;
#else
        return (inflight_pins > 0u) ? 2u : 1u;
#endif
    }
    if (gql_hop == 0u && affinity_q16 >= min_preload_q16) return 3u;
    if (gql_hop == 1u && (role_plane == 1u || role_plane == 2u) && affinity_q16 >= min_preload_q16) return 4u;
    return 0u;
}

static uint32_t oeh_continuous_hotreload_decision(
    bool slot_pinned, bool is_prefill, bool victim_decode_touched,
    bool is_ontology_predicted, bool in_tier2_ring,
    uint32_t slot_idx, uint32_t base_core_cap,
    uint32_t slot_gpu_epoch, uint32_t completed_epoch,
    uint32_t cand_hits, uint32_t victim_freq, uint32_t hyst)
{
#if MUTANT == 5
    /* Mutant 5: omits QSBR completed_epoch < slot_gpu_epoch WAR guard! */
    (void)slot_gpu_epoch; (void)completed_epoch;
    if (slot_pinned || slot_idx < base_core_cap) return 0u;
#else
    if (slot_pinned || slot_idx < base_core_cap || completed_epoch < slot_gpu_epoch) return 0u;
#endif
    if (is_prefill && victim_decode_touched) return 0u;
    bool admit = (!is_prefill && !victim_decode_touched)
        ? (is_ontology_predicted || cand_hits >= 1u)
        : (is_ontology_predicted || cand_hits >= victim_freq + hyst);
    if (!admit) return 0u;
#if MUTANT == 6
    /* Mutant 6: forces redundant NVMe re-read instead of 0-NVMe Tier-2 blit! */
    (void)in_tier2_ring;
    return 1u;
#else
    return in_tier2_ring ? 2u : 1u;
#endif
}

static uint32_t oeh_eff_wave_latency_us(uint32_t t_gpu_us, uint32_t t_async_io_us) {
    return max_u32(t_gpu_us, t_async_io_us);
}

static uint32_t oeh_cold_nvme_kib_per_token(
    uint32_t batch_width, uint32_t unique_cold, uint32_t slice_kib, bool ring_hit)
{
    if (ring_hit || batch_width == 0u) return 0u;
    return (unique_cold * slice_kib) / batch_width;
}

int main(void) {
    /* 1. OEH-1: Hardware-Adaptive Base Floor & Elastic Surge Conservation */
    uint32_t tram  = nondet_u32();
    uint32_t avail = nondet_u32();
    uint32_t dense = nondet_u32();
    uint32_t kv    = nondet_u32();
    uint32_t nl    = nondet_u32();
    uint32_t ne    = nondet_u32();
    uint32_t tk    = nondet_u32();
    uint32_t sk    = nondet_u32();
    uint32_t prs   = nondet_u32();
    uint32_t swp   = nondet_u32();
    uint32_t dem   = nondet_u32();
    __CPROVER_assume(tram == 8192u || tram == 16384u || tram == 32768u || tram == 65536u);
    __CPROVER_assume(avail <= tram);
    __CPROVER_assume(dense >= 512u && dense <= 2560u && kv >= 256u && kv <= 1024u);
    __CPROVER_assume(nl == 24u || nl == 30u || nl == 40u);
    __CPROVER_assume(ne == 64u || ne == 128u || ne == 256u);
    __CPROVER_assume(tk == 4u || tk == 8u);
    __CPROVER_assume(sk == 1992u || sk == 3148u || sk == 3267u);
    __CPROVER_assume(prs <= 2u && swp <= 1u && dem <= 10000u);

    oeh_envelope_t env = oeh_adaptive_envelope(tram, avail, dense, kv, nl, ne, tk, sk, prs, swp, dem);
    uint32_t hw_safe = (tram * 65u) / 100u;
    assert(env.base_floor_mib + env.surge_extra_mib <= hw_safe);
    assert(env.surge_extra_mib <= (avail * 35u) / 100u);
    assert(env.base_t1_cap + env.surge_t1_cap <= ne);
    if (prs > 0u || swp > 0u || dem == 0u) {
        assert(env.surge_extra_mib == 0u && env.surge_t1_cap == 0u);
    }

    /* Concrete M2 Pro witness checking mutant 2 (avail cap) & pressure contraction */
    oeh_envelope_t w_press = oeh_adaptive_envelope(32768u, 14000u, 1800u, 500u, 30u, 128u, 8u, 3148u, 1u, 0u, 6000u);
    assert(w_press.surge_extra_mib == 0u && w_press.surge_t1_cap == 0u);
    oeh_envelope_t w_tight_av = oeh_adaptive_envelope(32768u, 2000u, 1800u, 500u, 30u, 128u, 8u, 3148u, 0u, 0u, 10000u);
    assert(w_tight_av.surge_extra_mib <= 700u);

    /* 2. OEH-2: Ontology-Memory 3-Plane Residency & Causal Unload */
    bool is_bc = nondet_bool();
    uint32_t plane = nondet_u32();
    uint32_t hop   = nondet_u32();
    bool def   = nondet_bool();
    bool cls   = nondet_bool();
    uint32_t pins  = nondet_u32();
    uint32_t aff   = nondet_u32();
    uint32_t minp  = nondet_u32();
    __CPROVER_assume(plane <= 2u && hop <= 4u && pins <= 16u && aff <= 65536u && minp <= 65536u);

    uint32_t oact = oeh_ontology_residency_action(is_bc, plane, hop, def, cls, pins, aff, minp);
    assert(oact <= 4u);
    if (is_bc) assert(oact == 0u);
    if (!is_bc && (def || cls) && pins > 0u) assert(oact == 2u);
    if (!is_bc && (def || cls) && pins == 0u) assert(oact == 1u);
    if (!is_bc && !def && !cls && hop == 0u && aff >= minp) assert(oact == 3u);
    if (!is_bc && !def && !cls && hop == 1u && (plane == 1u || plane == 2u) && aff >= minp) assert(oact == 4u);

    /* 3. OEH-3: Prefill-Squatter-Free Continuous Hot-Reload & Zero-NVMe Blit */
    bool sp  = nondet_bool();
    bool pf  = nondet_bool();
    bool vdt = nondet_bool();
    bool op  = nondet_bool();
    bool t2  = nondet_bool();
    uint32_t sidx = nondet_u32();
    uint32_t bcap = nondet_u32();
    uint32_t sge  = nondet_u32();
    uint32_t cep  = nondet_u32();
    uint32_t ch   = nondet_u32();
    uint32_t vf   = nondet_u32();
    uint32_t hy   = nondet_u32();
    __CPROVER_assume(sidx <= 128u && bcap <= 64u && sge <= 1000u && cep <= 1000u);
    __CPROVER_assume(ch <= 256u && vf <= 256u && hy <= 32u);

    uint32_t hact = oeh_continuous_hotreload_decision(sp, pf, vdt, op, t2, sidx, bcap, sge, cep, ch, vf, hy);
    assert(hact <= 2u);
    if (sp || sidx < bcap || cep < sge) assert(hact == 0u);
    if (pf && vdt) assert(hact == 0u);
    if (!sp && !pf && !vdt && sidx >= bcap && cep >= sge && ch >= 1u) {
        assert(hact == (t2 ? 2u : 1u));
    }

    /* 4. OEH-4: Async Overlap & Wave-Union Amortization */
    uint32_t tg = nondet_u32();
    uint32_t ti = nondet_u32();
    uint32_t bw = nondet_u32();
    uint32_t uc = nondet_u32();
    bool rh = nondet_bool();
    __CPROVER_assume(tg <= 100000u && ti <= 100000u);
    __CPROVER_assume(bw == 1u || bw == 2u || bw == 4u || bw == 8u);
    __CPROVER_assume(uc <= bw * tk);
    uint32_t eff = oeh_eff_wave_latency_us(tg, ti);
    assert(eff <= tg + ti);
    if (tg > 0u && ti > 0u) assert(eff < tg + ti);
    if (rh) assert(oeh_cold_nvme_kib_per_token(bw, uc, sk, true) == 0u);
    assert(oeh_cold_nvme_kib_per_token(bw, uc, sk, false) <= tk * sk);

    return 0;
}
