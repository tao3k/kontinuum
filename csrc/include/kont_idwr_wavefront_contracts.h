/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Feature Namespace: Wavefront & Elastic Spine Breathing Formal C11 Contracts
 * (`csrc/include/kont_idwr_wavefront_contracts.h`, `REQ-IDWR-63+`).
 *
 * Extracted cleanly from `kont_idwr_serving.h` so every header stays strictly
 * `< 800L` while sharing single-source C11 = SysML v2 = CBMC Z3 verification. */

#ifndef KONT_IDWR_WAVEFRONT_CONTRACTS_H
#define KONT_IDWR_WAVEFRONT_CONTRACTS_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

static inline int32_t kont_idwr_elastic_breath_and_head_admitted(
    uint32_t anon_slab_bytes,
    uint32_t cpu_copy_bytes,
    uint32_t mtl_2l_mb,
    uint32_t mtl_1l_mb,
    uint32_t mtl_0l_mb,
    uint32_t mtl_reexpand_mb,
    uint32_t lm_head_tile_mb,
    uint32_t lm_head_parity_ppm,
    uint32_t embd_peak_kb,
    uint32_t max_active_big_models,
    uint32_t total_nan_inf) {
#ifdef MUTANT_IDWR_EBH_SKIP_ZERO_COPY
    (void)anon_slab_bytes; (void)cpu_copy_bytes;
#else
    if (anon_slab_bytes != 0u || cpu_copy_bytes != 0u) return 0;
#endif
#ifdef MUTANT_IDWR_EBH_SKIP_ELASTIC_BREATH
    (void)mtl_2l_mb; (void)mtl_1l_mb; (void)mtl_0l_mb; (void)mtl_reexpand_mb;
#else
    if (mtl_2l_mb == 0u || mtl_2l_mb > 320u ||
        mtl_1l_mb >= mtl_2l_mb || mtl_0l_mb >= mtl_1l_mb ||
        mtl_0l_mb > 48u ||
        mtl_reexpand_mb > mtl_2l_mb + 8u) return 0;
#endif
#ifdef MUTANT_IDWR_EBH_SKIP_ZC_HEAD_PARITY
    (void)lm_head_tile_mb; (void)lm_head_parity_ppm; (void)embd_peak_kb;
#else
    if (lm_head_tile_mb == 0u || lm_head_tile_mb > 24u ||
        lm_head_parity_ppm > 10u ||
        embd_peak_kb == 0u || embd_peak_kb > 1024u) return 0;
#endif
    if (max_active_big_models > 1u || total_nan_inf != 0u) return 0;
    return 1;
}

static inline int32_t kont_idwr_neon_wavefront_lm_head_admitted(
    uint32_t anon_slab_bytes,
    uint32_t peak_tile_mb,
    uint32_t neon_used,
    uint32_t full_vocab_argmax_exact_match,
    uint32_t wavefront_speedup_x,
    uint32_t shortlist_wall_ms,
    uint32_t shortlist_argmax_exact_match,
    uint32_t max_active_big_models,
    uint32_t total_nan_inf) {
#ifdef MUTANT_IDWR_NWL_SKIP_ZERO_COPY_NEON
    (void)anon_slab_bytes; (void)peak_tile_mb; (void)neon_used;
#else
    if (anon_slab_bytes != 0u || peak_tile_mb == 0u || peak_tile_mb > 24u ||
        neon_used != 1u) return 0;
#endif
#ifdef MUTANT_IDWR_NWL_SKIP_WAVE_SPEEDUP_EXACT
    (void)full_vocab_argmax_exact_match; (void)wavefront_speedup_x;
#else
    if (full_vocab_argmax_exact_match != 1u || wavefront_speedup_x < 20u) return 0;
#endif
#ifdef MUTANT_IDWR_NWL_SKIP_SHORTLIST_GATE
    (void)shortlist_wall_ms; (void)shortlist_argmax_exact_match;
#else
    if (shortlist_wall_ms == 0u || shortlist_wall_ms > 50u ||
        shortlist_argmax_exact_match != 1u) return 0;
#endif
    if (max_active_big_models > 1u || total_nan_inf != 0u) return 0;
    return 1;
}

static inline int32_t kont_idwr_e2e_4d_pipeline_admitted(
    uint32_t anon_slab_bytes,
    uint32_t peak_mtl_mb,
    uint32_t peak_lm_tile_mb,
    uint32_t prompt_tokens_encoded,
    uint32_t decoded_tokens_nonempty,
    uint32_t early_exit_layers_skipped,
    uint32_t ascent_lean_thm16_ok,
    uint32_t breathing_leak_mb,
    uint32_t max_active_big_models,
    uint32_t total_nan_inf) {
#ifdef MUTANT_IDWR_E2E4D_SKIP_ZERO_COPY_BUDGET
    (void)anon_slab_bytes; (void)peak_mtl_mb; (void)peak_lm_tile_mb;
#else
    if (anon_slab_bytes != 0u || peak_mtl_mb == 0u || peak_mtl_mb > 320u ||
        peak_lm_tile_mb == 0u || peak_lm_tile_mb > 24u) return 0;
#endif
#ifdef MUTANT_IDWR_E2E4D_SKIP_BPE_DATAFLOW
    (void)prompt_tokens_encoded; (void)decoded_tokens_nonempty;
#else
    if (prompt_tokens_encoded == 0u || decoded_tokens_nonempty == 0u) return 0;
#endif
#ifdef MUTANT_IDWR_E2E4D_SKIP_4D_ASCENT_BREATH
    (void)early_exit_layers_skipped; (void)ascent_lean_thm16_ok; (void)breathing_leak_mb;
#else
    if (early_exit_layers_skipped == 0u || ascent_lean_thm16_ok != 1u ||
        breathing_leak_mb > 8u) return 0;
#endif
    if (max_active_big_models > 1u || total_nan_inf != 0u) return 0;
    return 1;
}

static inline int32_t kont_idwr_zc_dense_router_admitted(
    uint32_t anon_slab_bytes,
    uint32_t total_dense_mb,
    uint32_t peak_layer_dense_mb,
    uint32_t dense_compression_x,
    uint32_t real_router_layers,
    uint32_t real_shexp_executed,
    uint32_t full_model_working_set_mb,
    uint32_t max_active_big_models,
    uint32_t total_nan_inf) {
#ifdef MUTANT_IDWR_ZDR_SKIP_ZERO_COPY_DENSE
    (void)anon_slab_bytes; (void)peak_layer_dense_mb; (void)dense_compression_x;
#else
    if (anon_slab_bytes != 0u || peak_layer_dense_mb == 0u || peak_layer_dense_mb > 96u ||
        dense_compression_x < 15u) return 0;
#endif
#ifdef MUTANT_IDWR_ZDR_SKIP_REAL_ROUTER_SHEXP
    (void)total_dense_mb; (void)real_router_layers; (void)real_shexp_executed;
#else
    if (total_dense_mb < 500u || real_router_layers < 30u || real_router_layers > 64u ||
        real_shexp_executed != 1u) return 0;
#endif
#ifdef MUTANT_IDWR_ZDR_SKIP_SUB300_FULL_MODEL
    (void)full_model_working_set_mb;
#else
    if (full_model_working_set_mb == 0u || full_model_working_set_mb > 320u) return 0;
#endif
    if (max_active_big_models > 1u || total_nan_inf != 0u) return 0;
    return 1;
}

/* REQ-IDWR-67: CEGAR Counterexample Micro-Slice Surgical Tail Escalation +
 * Async Parked Continuation Frame + Discrete Lyapunov Contraction Gate +
 * Control-Barrier Function (CBF) Dynamic Multi-Model Co-Residency (lifting
 * static `active_big <= 1` safely under formal `h(x) = B_safe - sum(W_i) >= 0`). */
static inline int32_t kont_idwr_cegar_cbf_admitted(
    uint32_t anon_slab_bytes,
    uint32_t full_wave_tokens,
    uint32_t cegar_dirty_slots,
    uint32_t clean_freeze_ppm,
    uint32_t dirty_parity_ppm,
    uint32_t cold_load_reduction_pct,
    uint32_t lyapunov_gate_checked,
    uint32_t co_resident_big_models,
    uint32_t cbf_barrier_limit_mb,
    uint32_t dual_mtl_alloc_mb,
    uint32_t dual_phys_footprint_mb,
    uint32_t darwin_headroom_mb,
    uint32_t total_nan_inf) {
#ifdef MUTANT_IDWR_CBF_SKIP_CEGAR_MICROSLICE
    (void)anon_slab_bytes; (void)full_wave_tokens; (void)cegar_dirty_slots;
    (void)clean_freeze_ppm; (void)dirty_parity_ppm; (void)cold_load_reduction_pct;
#else
    if (anon_slab_bytes != 0u || full_wave_tokens == 0u ||
        cegar_dirty_slots == 0u || cegar_dirty_slots >= full_wave_tokens ||
        clean_freeze_ppm != 0u || dirty_parity_ppm > 10u ||
        cold_load_reduction_pct < 50u) return 0;
#endif
#ifdef MUTANT_IDWR_CBF_SKIP_LYAPUNOV_GATE
    (void)lyapunov_gate_checked;
#else
    if (lyapunov_gate_checked != 1u) return 0;
#endif
#ifdef MUTANT_IDWR_CBF_SKIP_DUAL_BARRIER
    (void)co_resident_big_models; (void)cbf_barrier_limit_mb;
    (void)dual_mtl_alloc_mb; (void)dual_phys_footprint_mb; (void)darwin_headroom_mb;
#else
    if (co_resident_big_models < 2u || cbf_barrier_limit_mb == 0u ||
        cbf_barrier_limit_mb > 1024u ||
        dual_mtl_alloc_mb == 0u || dual_mtl_alloc_mb > cbf_barrier_limit_mb ||
        dual_phys_footprint_mb == 0u || dual_phys_footprint_mb > cbf_barrier_limit_mb ||
        darwin_headroom_mb < 4096u) return 0;
#endif
    if (total_nan_inf != 0u) return 0;
    return 1;
}

#ifdef __cplusplus
}
#endif

#endif /* KONT_IDWR_WAVEFRONT_CONTRACTS_H */
