/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC_FLAGS: --floatbv --bounds-check --signed-overflow-check --unsigned-overflow-check --unwind 8 --unwinding-assertions
 * CBMC_MUTANTS: MUTANT_UNGUARDED_FROZEN_BACKBONE_LATENT_OOD MUTANT_STEP1_DELTA_BLIND_TO_PERIOD2_LIMIT_CYCLE MUTANT_BROKEN_TRIEPOCH_LATENT_TO_DFLASH_HANDOFF MUTANT_LINEAR_ONLY_ENGRAM_PREFETCH_TREE_MISS MUTANT_HARDCODED_PCIE_OFFLOAD_ON_UMA MUTANT_REGRESSIVE_L0_GPU_WAKEUP
 *
 * Bit-Precise IEEE-754 `--floatbv` & C11 Symbolic Verification Harness for RFC-0009 (01.09):
 * 3D Adaptive Compute Spacetime (`D_depth x T_block x B_cone`) & 5-Tier Shannon
 * Thermodynamic Hierarchy (`L0 Morphism TLB` | `S0 Spine` | `S1 Zero-VRAM Engram` |
 * `S2 Minimax Elastic Experts` | `S3 O(1) EMUU Hologram`):
 *   1. Mode-A (trained latent adapter) vs Mode-B (RMS-sphere projected frozen backbone)
 *      manifold safety + scale-invariant Lyapunov & period-`p` (`p <= 3`) limit-cycle
 *      bifurcation into `M-Cone` dark slots.
 *   2. Atomic Tri-Epoch Conservation (`kv_epoch == rec_epoch == dflash_epoch`) across
 *      `LatentLoop -> DFlash` non-causal block crystallization.
 *   3. `S1` Zero-VRAM `Engram` speculative tree-edge union prefetch (`100%` hit on all
 *      surviving `M-Cone` / `DFlash` branches) + hardware-blind `S2` UMA vs PCIe minimax
 *      Host-SIMD offload law (`offload_wall_us <= gpu_only_wall_us`) + `L0` `0`-GPU wakeup.
 */

#include <assert.h>
#include <stdint.h>

extern uint32_t nondet_u32(void);
extern int32_t  nondet_i32(void);

#define MAX_LATENT_STEPS       6u
#define SPHERE_DRIFT_MAX_MILLI 1150u
#define TAU_CERT_MNATS         105u
#define FWHT_TRUST_MAX         16u

typedef enum {
    LATENT_CONTINUE          = 0,
    LATENT_EXIT_TO_DFLASH    = 1,
    LATENT_BIFURCATE_MCONE   = 2,
    LATENT_FALLBACK_DISCRETE = 3
} latent_verdict_t;

static uint8_t latent_manifold_admissible(
    uint8_t has_trained_latent_adapter,
    uint32_t post_rmsnorm_drift_milli
) {
#ifdef MUTANT_UNGUARDED_FROZEN_BACKBONE_LATENT_OOD
    (void)has_trained_latent_adapter;
    (void)post_rmsnorm_drift_milli;
    return 1u;
#else
    if (has_trained_latent_adapter) return 1u;
    return (post_rmsnorm_drift_milli <= SPHERE_DRIFT_MAX_MILLI) ? 1u : 0u;
#endif
}

static latent_verdict_t evaluate_latent_step(
    uint8_t has_trained_adapter,
    uint32_t drift_milli,
    uint32_t step_idx,
    const int32_t tap_hist[4], /* tap_hist[0]=h_k, [1]=h_{k-1}, [2]=h_{k-2}, [3]=h_{k-3} */
    uint32_t entropy_mbits,
    uint32_t calm_floor_mbits
) {
    if (!latent_manifold_admissible(has_trained_adapter, drift_milli)) {
        return LATENT_FALLBACK_DISCRETE;
    }
    if (entropy_mbits <= calm_floor_mbits) {
        return LATENT_EXIT_TO_DFLASH;
    }
    /* Detect fixed-point stall (`p=1`) AND period-2 / period-3 limit cycles! */
    int32_t d1 = tap_hist[0] - tap_hist[1];
    if (d1 < 0) d1 = -d1;
#ifdef MUTANT_STEP1_DELTA_BLIND_TO_PERIOD2_LIMIT_CYCLE
    if (step_idx >= 1u && d1 <= 1) {
        return LATENT_BIFURCATE_MCONE;
    }
#else
    int32_t d2 = tap_hist[0] - tap_hist[2];
    if (d2 < 0) d2 = -d2;
    int32_t d3 = tap_hist[0] - tap_hist[3];
    if (d3 < 0) d3 = -d3;
    if ((step_idx >= 1u && d1 <= 1) ||
        (step_idx >= 2u && d2 <= 1) ||
        (step_idx >= 3u && d3 <= 1)) {
        return LATENT_BIFURCATE_MCONE;
    }
#endif
    if (step_idx + 1u >= MAX_LATENT_STEPS) {
        return LATENT_BIFURCATE_MCONE;
    }
    return LATENT_CONTINUE;
}

typedef struct {
    uint32_t kv_epoch;
    uint32_t rec_epoch;
    uint32_t dflash_epoch;
} tri_epoch_t;

static tri_epoch_t handoff_latent_to_dflash_block(tri_epoch_t cur, uint32_t accepted_block_toks) {
    tri_epoch_t next = cur;
    next.kv_epoch     = cur.kv_epoch + accepted_block_toks;
    next.dflash_epoch = cur.dflash_epoch + accepted_block_toks;
#ifdef MUTANT_BROKEN_TRIEPOCH_LATENT_TO_DFLASH_HANDOFF
    /* Bug: forgets to advance recurrent GDN/Conv1D coordinate by crystallized DFlash block! */
    next.rec_epoch    = cur.rec_epoch + 1u;
#else
    next.rec_epoch    = cur.rec_epoch + accepted_block_toks;
#endif
    return next;
}

/* Bitmask of speculative tree edges (`0..7`) prefetched into Host S1 Engram staging */
static uint8_t s1_engram_prefetch_mask(uint8_t active_tree_edges_mask) {
#ifdef MUTANT_LINEAR_ONLY_ENGRAM_PREFETCH_TREE_MISS
    (void)active_tree_edges_mask;
    return 0x01u; /* Only prefetches trunk edge 0! */
#else
    return active_tree_edges_mask;
#endif
}

/* Hardware-blind S2 Minimax Host-SIMD offload law (works across BOTH PCIe & UMA!) */
static uint8_t s2_should_offload_singleton_cold_expert(
    uint32_t token_load,
    uint32_t gpu_hot_wave_us,
    uint32_t cold_expert_dma_us,
    uint32_t cold_expert_gpu_compute_us,
    uint32_t host_simd_compute_us,
    uint32_t uma_shared_bus_penalty_us
) {
    if (token_load != 1u) return 0u;
#ifdef MUTANT_HARDCODED_PCIE_OFFLOAD_ON_UMA
    (void)gpu_hot_wave_us;
    (void)cold_expert_dma_us;
    (void)cold_expert_gpu_compute_us;
    (void)host_simd_compute_us;
    (void)uma_shared_bus_penalty_us;
    return 1u; /* Blindly offloads singleton cold expert even on UMA! */
#else
    uint32_t no_offload_wall_us =
        gpu_hot_wave_us + cold_expert_dma_us + cold_expert_gpu_compute_us;
    uint32_t gpu_side_us  = gpu_hot_wave_us + uma_shared_bus_penalty_us;
    uint32_t host_side_us = host_simd_compute_us + uma_shared_bus_penalty_us;
    uint32_t offload_wall_us = (gpu_side_us > host_side_us) ? gpu_side_us : host_side_us;
    return (offload_wall_us < no_offload_wall_us) ? 1u : 0u;
#endif
}

static uint32_t l0_morphism_tlb_gpu_wakeups(
    uint8_t l0_hit,
    uint32_t fwht_dist,
    uint32_t risk_lcb_mnats
) {
#ifdef MUTANT_REGRESSIVE_L0_GPU_WAKEUP
    (void)l0_hit;
    (void)fwht_dist;
    (void)risk_lcb_mnats;
    return 1u;
#else
    if (l0_hit && fwht_dist <= FWHT_TRUST_MAX && risk_lcb_mnats <= TAU_CERT_MNATS) {
        return 0u;
    }
    return 1u;
#endif
}

int main(void) {
    /* 1. Mode-A vs Mode-B Latent Manifold & Period-2 Limit-Cycle Detection */
    uint8_t  has_adapter = (uint8_t)(nondet_u32() & 1u);
    uint32_t drift_milli = 800u + (nondet_u32() % 900u); /* [800, 1699] */
    int32_t  osc_a       = (int32_t)(nondet_u32() % 20u) + 5;
    int32_t  period2_taps[4] = { osc_a, -osc_a, osc_a, -osc_a };

    latent_verdict_t v = evaluate_latent_step(
        has_adapter, drift_milli, 2u, period2_taps, 2400u, 900u);

    if (!has_adapter && drift_milli > SPHERE_DRIFT_MAX_MILLI) {
        assert(v == LATENT_FALLBACK_DISCRETE);
    } else {
        /* Period-2 oscillation `[a, -a, a, -a]` MUST immediately bifurcate to M-Cone! */
        assert(v == LATENT_BIFURCATE_MCONE);
    }

    /* 2. Atomic Tri-Epoch Conservation Across `Latent -> DFlash` Block Collapse */
    uint32_t base_ep = nondet_u32() % 4096u;
    uint32_t n_acc   = 2u + (nondet_u32() % 15u); /* [2, 16] DFlash block tokens */
    tri_epoch_t ep0  = { base_ep, base_ep, base_ep };
    tri_epoch_t ep1  = handoff_latent_to_dflash_block(ep0, n_acc);
    assert(ep1.kv_epoch == ep1.rec_epoch);
    assert(ep1.rec_epoch == ep1.dflash_epoch);
    assert(ep1.kv_epoch == base_ep + n_acc);

    /* 3. S1 Speculative Tree-Edge Engram Prefetch (`100%` branch coverage) */
    uint8_t tree_mask     = (uint8_t)((nondet_u32() & 0x7Fu) | 0x03u); /* >= 2 branches */
    uint8_t accepted_bit  = (uint8_t)(1u << (nondet_u32() & 7u));
    if ((tree_mask & accepted_bit) != 0u) {
        uint8_t prefetched = s1_engram_prefetch_mask(tree_mask);
        assert((prefetched & accepted_bit) != 0u);
    }

    /* 4. Hardware-Blind S2 Minimax Host-SIMD Offload Law (PCIe AND Apple UMA!) */
    uint8_t is_uma = (uint8_t)(nondet_u32() & 1u);
    uint32_t gpu_hot_us  = 400u + (nondet_u32() % 300u);
    uint32_t dma_us      = is_uma ? 0u : 1330u;
    uint32_t gpu_cold_us = 35u;
    uint32_t simd_us     = 220u;
    uint32_t uma_tax_us  = is_uma ? 190u : 0u;

    uint8_t do_offload = s2_should_offload_singleton_cold_expert(
        1u, gpu_hot_us, dma_us, gpu_cold_us, simd_us, uma_tax_us);
    uint32_t no_off_wall = gpu_hot_us + dma_us + gpu_cold_us;
    uint32_t g_side      = gpu_hot_us + uma_tax_us;
    uint32_t h_side      = simd_us + uma_tax_us;
    uint32_t off_wall    = (g_side > h_side) ? g_side : h_side;
    uint32_t chosen_wall = do_offload ? off_wall : no_off_wall;
    assert(chosen_wall <= no_off_wall);

    /* 5. L0 Epistemic Morphism TLB Zero-GPU Short-Circuit */
    uint32_t wakes = l0_morphism_tlb_gpu_wakeups(1u, 8u, 72u);
    assert(wakes == 0u);

    return 0;
}
