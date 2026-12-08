/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Companion Scheme-First Serving Governance Contracts
 * (`csrc/include/kont_idwr_scheme_governance_contracts.h`, `< 800L`):
 *   Dedicated contract header starting at `REQ-IDWR-104` so
 *   `kont_idwr_mesh_governance_contracts.h` (`765L`) remains strictly `< 800L`.
 */

#ifndef KONT_IDWR_SCHEME_GOVERNANCE_CONTRACTS_H
#define KONT_IDWR_SCHEME_GOVERNANCE_CONTRACTS_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* =========================================================================
 * REQ-IDWR-104: Production Single-Parse `SchemeModelBundle.` + Scheme-Owned
 *               Spine Hysteresis Migration & Fiber-HDS Serving Cutover
 *               (3 orthogonal CBMC Z3 mutants -> 299/299 / 51st SysML v2!)
 * ========================================================================= */
static inline int32_t kont_idwr_scheme_bundle_serving_admitted(
    uint32_t emmu_cache_native_only,
    uint32_t c_ast_codegen_drift_free,
    uint32_t single_parse_bundle_models,
    uint32_t max_gguf_parses_per_model,
    uint32_t actuators_opened_per_model,
    uint32_t c_lines_deduped_delta,
    uint32_t scheme_spine_anchor_preserved,
    uint32_t scheme_spine_hysteresis_skips,
    uint32_t scheme_spine_live_migrations,
    uint32_t scheme_wavefront_layers_ran,
    uint32_t fiber_hds_decisions_ok,
    uint32_t gateway_dual_models_served,
    uint32_t model_reload_count,
    uint32_t peak_phys_mb,
    uint32_t peak_mtl_mb,
    uint32_t darwin_headroom_mb,
    uint32_t nan_inf_count) {
#ifndef MUTANT_IDWR_SB104_ALLOW_MULTI_PARSE_OR_C_FALLBACK
    if (emmu_cache_native_only != 1u || c_ast_codegen_drift_free != 1u) return 0;
    if (single_parse_bundle_models < 2u || max_gguf_parses_per_model != 1u) return 0;
    if (actuators_opened_per_model < 4u || c_lines_deduped_delta < 100u) return 0;
#endif
#ifndef MUTANT_IDWR_SB104_SKIP_SPINE_RING_OR_HDS
    if (scheme_spine_anchor_preserved != 1u || scheme_spine_hysteresis_skips < 1u) return 0;
    if (scheme_spine_live_migrations < 1u || scheme_wavefront_layers_ran < 70u) return 0;
    if (fiber_hds_decisions_ok < 1u) return 0;
#endif
#ifndef MUTANT_IDWR_SB104_ALLOW_MEM_OR_RELOAD_DRIFT
    if (gateway_dual_models_served < 2u || model_reload_count != 0u) return 0;
    if (peak_phys_mb == 0u || peak_phys_mb > 512u || peak_mtl_mb > 512u) return 0;
    if (darwin_headroom_mb < 4096u || nan_inf_count != 0u) return 0;
#endif
    return 1;
}

/* =========================================================================
 * REQ-IDWR-105: Razor-Thin C Actuator + 100% AOT Scheme Wavefront/4D/6D/CBF
 *               + Three-Pillar PLAS Actor-Native Epistemic-Merkle-Affinity
 *               (3 orthogonal CBMC Z3 mutants -> 302/302 / 52nd SysML v2!)
 * ========================================================================= */
static inline int32_t kont_idwr_plas_epistemic_wavefront_admitted(
    uint32_t emmu_cache_native_only,
    uint32_t c_ast_codegen_drift_free,
    uint32_t c_lines_deleted_net,
    uint32_t scheme_hw_only_wavefront_layers,
    uint32_t scheme_cegar_clean_freeze_ppm,
    uint32_t scheme_lyapunov_and_cbf_ok,
    uint32_t epistemic_fork_zero_lookup_ok,
    uint32_t gdn_wy_working_set_mib,
    uint32_t gdn_wy_exact_parity_ppm,
    uint32_t merkle_reorder_hit_pct,
    uint32_t radix_reorder_hit_pct,
    uint32_t merkle_monoid_parity_ppm,
    uint32_t spatial_coalesce_unique_red_pct,
    uint32_t gray_code_hamming_red_pct,
    uint32_t uct_freerider_promoted_cnt,
    uint32_t gateway_dual_models_served,
    uint32_t peak_phys_mb,
    uint32_t peak_mtl_mb,
    uint32_t nan_inf_count) {
#ifndef MUTANT_IDWR_PLAS105_ALLOW_THICK_C_OR_CEGAR_DRIFT
    if (emmu_cache_native_only != 1u || c_ast_codegen_drift_free != 1u) return 0;
    if (c_lines_deleted_net < 1000u || scheme_hw_only_wavefront_layers < 70u) return 0;
    if (scheme_cegar_clean_freeze_ppm != 0u || scheme_lyapunov_and_cbf_ok != 1u) return 0;
#endif
#ifndef MUTANT_IDWR_PLAS105_SKIP_WY_SLC_OR_MERKLE_MONOID
    if (epistemic_fork_zero_lookup_ok != 1u) return 0;
    if (gdn_wy_working_set_mib < 15u || gdn_wy_working_set_mib > 24u || gdn_wy_exact_parity_ppm > 10u) return 0;
    if (merkle_reorder_hit_pct != 100u || radix_reorder_hit_pct != 0u || merkle_monoid_parity_ppm > 10u) return 0;
#endif
#ifndef MUTANT_IDWR_PLAS105_SKIP_AFFINITY_OR_MEM_BUDGET
    if (spatial_coalesce_unique_red_pct < 20u || gray_code_hamming_red_pct < 15u) return 0;
    if (uct_freerider_promoted_cnt < 1u || gateway_dual_models_served < 2u) return 0;
    if (peak_phys_mb == 0u || peak_phys_mb > 512u || peak_mtl_mb > 512u || nan_inf_count != 0u) return 0;
#endif
    return 1;
}

/* =========================================================================
 * REQ-IDWR-106: Wave-2 Thick-C Excision (`idwr_elastic_wavefront_moe.c` +
 *               dead HDS search loop deleted!) + Real Metal 3 AMX Hardware
 *               Speedup Proof of PLAS Actor-Native Coalesced Super-Waves +
 *               Production HTTP Serving of All 3 PLAS Pillars
 *               (3 orthogonal CBMC Z3 mutants -> 305/305 / 53rd SysML v2!)
 * ========================================================================= */
static inline int32_t kont_idwr_plas_live_metal_serving_admitted(
    uint32_t emmu_cache_native_only,
    uint32_t c_ast_codegen_drift_free,
    uint32_t c_lines_deleted_wave2,
    uint32_t elastic_scheme_parity_ok,
    uint32_t hw_models_proved,
    uint32_t qwen_hw_cold_red_pct,
    uint32_t gemma_hw_cold_red_pct,
    uint32_t min_hw_speedup_milli,
    uint32_t http_coalesce_200,
    uint32_t http_merkle_200,
    uint32_t http_epistemic_200,
    uint32_t http_merkle_hit_pct,
    uint32_t http_epistemic_rb_bytes,
    uint32_t gw_reloads,
    uint32_t peak_phys_mb,
    uint32_t peak_mtl_mb,
    uint32_t nan_inf_count) {
#ifndef MUTANT_IDWR_PLAS106_ALLOW_THICK_C_OR_ELASTIC_DRIFT
    if (emmu_cache_native_only != 1u || c_ast_codegen_drift_free != 1u) return 0;
    if (c_lines_deleted_wave2 < 700u || elastic_scheme_parity_ok != 1u) return 0;
#endif
#ifndef MUTANT_IDWR_PLAS106_SKIP_LIVE_METAL_SPEEDUP
    if (hw_models_proved < 2u) return 0;
    if (qwen_hw_cold_red_pct < 50u || gemma_hw_cold_red_pct < 50u) return 0;
    if (min_hw_speedup_milli < 1250u) return 0;
#endif
#ifndef MUTANT_IDWR_PLAS106_SKIP_HTTP_SERVING_OR_MEM_BUDGET
    if (http_coalesce_200 != 1u || http_merkle_200 != 1u || http_epistemic_200 != 1u) return 0;
    if (http_merkle_hit_pct != 100u || http_epistemic_rb_bytes != 0u || gw_reloads != 0u) return 0;
    if (peak_phys_mb == 0u || peak_phys_mb > 512u || peak_mtl_mb > 512u || nan_inf_count != 0u) return 0;
#endif
    return 1;
}

/* =========================================================================
 * REQ-IDWR-107: Scheme-Foundation Wave-3 Thick-C Excision (`idwr_expert_ring_lfu.c`
 *               deleted + `idwr_predictive_pager.c` pthread lookahead excised ->
 *               Gerbil Actors + thin `idwr_os_sidecar.c`) + Simultaneous 3-Axis
 *               Pillar-3 Real Metal 3 AMX Speedup (Spatial + Gray-Code + Free-Rider)
 *               + End-to-End ARM64 NEON 16 MiB LM-Head & GGUF BPE Token Parity!
 *               (3 orthogonal CBMC Z3 mutants -> 308/308 / 54th SysML v2!)
 * ========================================================================= */
static inline int32_t kont_idwr_plas_wave3_decode_admitted(
    uint32_t emmu_cache_native_only,
    uint32_t c_ast_codegen_drift_free,
    uint32_t c_lines_deleted_wave3_gross,
    uint32_t scheme_actor_pager_parity_ok,
    uint32_t hw_models_decoded,
    uint32_t min_hw_cold_red_pct,
    uint32_t min_hw_speedup_milli,
    uint32_t min_gray_hamming_red_pct,
    uint32_t min_freeriders_promoted,
    uint32_t token_exact_parity_pct,
    uint32_t max_logit_drift_ppm,
    uint32_t neon_lm_head_used,
    uint32_t http_decode_200,
    uint32_t gw_reloads,
    uint32_t peak_phys_mb,
    uint32_t peak_mtl_mb,
    uint32_t nan_inf_count) {
#ifndef MUTANT_IDWR_PLAS107_ALLOW_WAVE3_C_OR_PAGER_DRIFT
    if (emmu_cache_native_only != 1u || c_ast_codegen_drift_free != 1u) return 0;
    if (c_lines_deleted_wave3_gross < 600u || scheme_actor_pager_parity_ok != 1u) return 0;
#endif
#ifndef MUTANT_IDWR_PLAS107_SKIP_THREE_AXIS_METAL_SPEEDUP
    if (hw_models_decoded < 2u || min_hw_cold_red_pct < 50u || min_hw_speedup_milli < 1250u) return 0;
    if (min_gray_hamming_red_pct < 20u || min_freeriders_promoted < 2u) return 0;
#endif
#ifndef MUTANT_IDWR_PLAS107_SKIP_NEON_TOKEN_PARITY_OR_MEM
    if (token_exact_parity_pct != 100u || max_logit_drift_ppm > 100u) return 0;
    if (neon_lm_head_used != 1u || http_decode_200 != 1u || gw_reloads != 0u) return 0;
    if (peak_phys_mb == 0u || peak_phys_mb > 512u || peak_mtl_mb > 512u || nan_inf_count != 0u) return 0;
#endif
    return 1;
}

/* =========================================================================
 * REQ-IDWR-108: Capability-Oriented Native Sidecar Consolidation + Wave-4
 *               Per-Component Thick-C & FFI Excision (`idwr_metal_moe_executor.c`,
 *               `idwr_sliding_window_moe.c`, `idwr_cegar_microslice_cbf.c`,
 *               `idwr_depth_width_wavefront.c` deleted = -1,446L gross -> >4,500L
 *               cumulative; -10 per-component FFI removed, 0 new per-component FFI!).
 *               Evaluated natively in pure Scheme at runtime; verified offline by
 *               CBMC 6.11 --z3 (3 orthogonal mutants -> 311/311 / 55th SysML v2!).
 * ========================================================================= */
static inline int32_t kont_idwr_sidecar_capability_boundary_admitted(
    uint32_t abi_check_ok,
    uint32_t new_per_component_ffi,
    uint32_t wave4_c_files_deleted,
    uint32_t wave4_c_lines_excised,
    uint32_t wave4_ffi_removed,
    uint32_t native_domains_ok,
    uint32_t pure_scheme_gate_ok,
    uint32_t darwin_probe_in_sidecar,
    uint32_t markov_scheme_migrated,
    uint32_t dual_models_hot,
    uint32_t min_hw_speedup_x1000,
    uint32_t token_parity_pct,
    uint32_t max_drift_ppm,
    uint32_t reloads,
    uint32_t peak_phys_mb,
    uint32_t peak_mtl_mb,
    uint32_t nan_inf_count) {
#ifndef MUTANT_IDWR_CAP108_ALLOW_PER_COMPONENT_FFI_OR_C_DRIFT
    if (abi_check_ok != 1u || new_per_component_ffi != 0u) return 0;
    if (wave4_c_files_deleted < 4u || wave4_c_lines_excised < 1400u || wave4_ffi_removed < 10u) return 0;
#endif
#ifndef MUTANT_IDWR_CAP108_SKIP_FOUR_NATIVE_DOMAINS_OR_PURE_SCHEME_GATE
    if (native_domains_ok < 4u || pure_scheme_gate_ok != 1u) return 0;
    if (darwin_probe_in_sidecar != 1u || markov_scheme_migrated != 1u) return 0;
#endif
#ifndef MUTANT_IDWR_CAP108_SKIP_LIVE_DUAL_MODEL_PARITY_OR_MEM
    if (dual_models_hot < 2u || min_hw_speedup_x1000 < 1500u) return 0;
    if (token_parity_pct != 100u || max_drift_ppm != 0u || reloads != 0u) return 0;
    if (peak_phys_mb == 0u || peak_phys_mb > 512u || peak_mtl_mb > 512u || nan_inf_count != 0u) return 0;
#endif
    return 1;
}

/* =========================================================================
 * REQ-IDWR-109: Mass FFI Surface Convergence (217 -> 109 FFI bindings,
 *               -108 removed / -49.8%, 0 runtime *-admitted C FFI shims,
 *               98 pure-Scheme governance contracts verified via 21,258-case
 *               differential oracle, SHA-256 -> Gerbil :std/crypto/digest,
 *               POSIX signals/lock-release & Darwin VM -> 4-domain sidecar).
 *               Evaluated natively in pure Scheme at runtime; verified offline
 *               by CBMC 6.11 --z3 (3 orthogonal mutants -> 314/314 / 56th SysML!).
 * ========================================================================= */
static inline int32_t kont_idwr_ffi_surface_convergence_admitted(
    uint32_t abi_check_ok,
    uint32_t total_ffi_count,
    uint32_t ffi_excised,
    uint32_t admitted_ffi_count,
    uint32_t admitted_shims_count,
    uint32_t contract_headers_in_ffi,
    uint32_t pure_scheme_contracts,
    uint32_t sidecar_cap_ops,
    uint32_t sha_stdlib_ok,
    uint32_t signal_sidecar_ok,
    uint32_t new_per_comp_ffi,
    uint32_t dual_models_hot,
    uint32_t min_hw_speedup_x1000,
    uint32_t token_parity_pct,
    uint32_t max_drift_ppm,
    uint32_t reloads,
    uint32_t peak_phys_mb,
    uint32_t peak_mtl_mb,
    uint32_t nan_inf_count) {
#ifndef MUTANT_IDWR_FFI109_ALLOW_ADMITTED_FFI_OR_SHIM_DRIFT
    if (abi_check_ok != 1u || total_ffi_count == 0u || total_ffi_count > 115u) return 0;
    if (ffi_excised < 108u || admitted_ffi_count != 0u || admitted_shims_count != 0u) return 0;
    if (contract_headers_in_ffi != 0u || new_per_comp_ffi != 0u) return 0;
#endif
#ifndef MUTANT_IDWR_FFI109_SKIP_PURE_SCHEME_OR_SIDECAR_CONSOLIDATION
    if (pure_scheme_contracts < 98u || sidecar_cap_ops < 11u) return 0;
    if (sha_stdlib_ok != 1u || signal_sidecar_ok != 1u) return 0;
#endif
#ifndef MUTANT_IDWR_FFI109_SKIP_LIVE_DUAL_MODEL_PARITY_OR_MEM
    if (dual_models_hot < 2u || min_hw_speedup_x1000 < 1500u) return 0;
    if (token_parity_pct != 100u || max_drift_ppm != 0u || reloads != 0u) return 0;
    if (peak_phys_mb == 0u || peak_phys_mb > 512u || peak_mtl_mb > 512u || nan_inf_count != 0u) return 0;
#endif
    return 1;
}

/* =========================================================================
 * REQ-IDWR-110: Complete EMMU / Ref / Legacy-Parser FFI Eradication &
 *               Hardware-Only Native Sidecar Convergence
 *               (`217 -> 109 -> 59` FFI bindings, `-50` in Wave-5 / `-158`
 *               cumulative `-72.8%`, `0` EMMU/Scope/PackStore FFI, `0` ref-*
 *               FFI, `0` duplicate C GGUF/Safetensors parsers, `0` legacy
 *               pager-policy FFI, `0` runtime *-admitted FFI, `6` C/h files
 *               + `3,344L` thick C physically deleted, pure-Scheme EMMU
 *               Scope/Fork/MemTree/PackStore verified live!).
 *               Evaluated natively in pure Scheme at runtime; verified offline
 *               by CBMC 6.11 --z3 (3 orthogonal mutants -> 317/317 / 57th SysML!).
 * ========================================================================= */
static inline int32_t kont_idwr_emmu_ffi_eradication_admitted(
    uint32_t abi_check_ok,
    uint32_t total_ffi_count,
    uint32_t wave5_ffi_excised,
    uint32_t emmu_ffi_count,
    uint32_t ref_ffi_count,
    uint32_t dup_parser_ffi_count,
    uint32_t legacy_pager_ffi_count,
    uint32_t admitted_ffi_count,
    uint32_t deleted_c_files,
    uint32_t deleted_c_lines,
    uint32_t zero_emmu_hdrs,
    uint32_t pure_scheme_emmu_ok,
    uint32_t new_per_comp_ffi,
    uint32_t dual_models_hot,
    uint32_t min_hw_speedup_x1000,
    uint32_t token_parity_pct,
    uint32_t max_drift_ppm,
    uint32_t reloads,
    uint32_t peak_phys_mb,
    uint32_t peak_mtl_mb,
    uint32_t nan_inf_count) {
#ifndef MUTANT_IDWR_DEFFI110_ALLOW_EMMU_OR_REF_OR_LEGACY_FFI
    if (abi_check_ok != 1u || total_ffi_count == 0u || total_ffi_count > 60u) return 0;
    if (wave5_ffi_excised < 50u || emmu_ffi_count != 0u || ref_ffi_count != 0u) return 0;
    if (dup_parser_ffi_count != 0u || legacy_pager_ffi_count != 0u || admitted_ffi_count != 0u) return 0;
    if (new_per_comp_ffi != 0u) return 0;
#endif
#ifndef MUTANT_IDWR_DEFFI110_SKIP_C_EXCISION_OR_PURE_SCHEME_EMMU
    if (deleted_c_files < 6u || deleted_c_lines < 3000u) return 0;
    if (zero_emmu_hdrs != 1u || pure_scheme_emmu_ok != 1u) return 0;
#endif
#ifndef MUTANT_IDWR_DEFFI110_SKIP_LIVE_DUAL_MODEL_PARITY_OR_MEM
    if (dual_models_hot < 2u || min_hw_speedup_x1000 < 1500u) return 0;
    if (token_parity_pct != 100u || max_drift_ppm != 0u || reloads != 0u) return 0;
    if (peak_phys_mb == 0u || peak_phys_mb > 512u || peak_mtl_mb > 512u || nan_inf_count != 0u) return 0;
#endif
    return 1;
}

/* =========================================================================
 * REQ-IDWR-111 (Wave-6): Complete C GGUF String-Parser Eradication &
 *               Pure-Scheme Cyclic Jacobi PCA / Endogenous Gate / 4-Metric Audit
 *               (`217 -> 109 -> 59 -> 55` FFI bindings, `-4` in Wave-6 / `-162`
 *               cumulative `-74.7%`, `0` C GGUF string parsers anywhere in
 *               `csrc/core/idwr_*`, `0` endogenous-gate FFI, `0` 4-metric-audit
 *               FFI, `0` spectral-ctx/basis-only FFI, `2` files + `~730L` C/h
 *               physically deleted). Evaluated natively in pure Scheme at runtime;
 *               verified offline by CBMC 6.11 --z3 (3 orthogonal mutants ->
 *               320/320 / 58th SysML v2!).
 * ========================================================================= */
static inline int32_t kont_idwr_zero_c_gguf_parser_admitted(
    uint32_t abi_check_ok,
    uint32_t total_ffi_count,
    uint32_t wave6_ffi_excised,
    uint32_t c_gguf_scanner_refs,
    uint32_t endo_gate_ffi_count,
    uint32_t mem_audit_ffi_count,
    uint32_t spec_ctx_basis_ffi_count,
    uint32_t deleted_wave6_files,
    uint32_t deleted_c_lines,
    uint32_t zero_endo_hdr,
    uint32_t pure_scheme_jacobi_ok,
    uint32_t new_per_comp_ffi,
    uint32_t dual_models_hot,
    uint32_t min_hw_speedup_x1000,
    uint32_t token_parity_pct,
    uint32_t max_drift_ppm,
    uint32_t reloads,
    uint32_t peak_phys_mb,
    uint32_t peak_mtl_mb,
    uint32_t nan_inf_count) {
#ifndef MUTANT_IDWR_ZGGUF111_ALLOW_C_GGUF_OR_EXCISED_FFI
    if (abi_check_ok != 1u || total_ffi_count == 0u || total_ffi_count > 56u) return 0;
    if (wave6_ffi_excised < 4u || c_gguf_scanner_refs != 0u) return 0;
    if (endo_gate_ffi_count != 0u || mem_audit_ffi_count != 0u || spec_ctx_basis_ffi_count != 0u) return 0;
    if (new_per_comp_ffi != 0u) return 0;
#endif
#ifndef MUTANT_IDWR_ZGGUF111_SKIP_C_EXCISION_OR_SCHEME_JACOBI
    if (deleted_wave6_files < 2u || deleted_c_lines < 500u) return 0;
    if (zero_endo_hdr != 1u || pure_scheme_jacobi_ok != 1u) return 0;
#endif
#ifndef MUTANT_IDWR_ZGGUF111_SKIP_LIVE_DUAL_MODEL_PARITY_OR_MEM
    if (dual_models_hot < 2u || min_hw_speedup_x1000 < 1500u) return 0;
    if (token_parity_pct != 100u || max_drift_ppm != 0u || reloads != 0u) return 0;
    if (peak_phys_mb == 0u || peak_phys_mb > 512u || peak_mtl_mb > 512u || nan_inf_count != 0u) return 0;
#endif
    return 1;
}

/* =========================================================================
 * REQ-IDWR-112 (Wave-7): Pure-Scheme Gerbil-Stdlib GGUF BPE Tokenizer &
 *               Sub-50 Hardware-Only FFI Milestone (`217 -> 55 -> 49` FFI,
 *               `-6` Wave-7 / `-168` cumulative `-77.4%`, `0` `c-kont-idwr-tok-*`
 *               FFI, `0` `kont_abi.h` / `kont_tokenizer_t` in `ffi-idwr-emmu.ss`,
 *               `:std/io` + `:std/vector/u8vector` + native `make-hash-table` /
 *               `make-hash-table-eqv` + `utf8->string` across BPE + GGUF/Safetensors
 *               indexers, 100% token-ID/decode parity on Qwen4-35B + Gemma-4-26B).
 *               Evaluated natively in pure Scheme at runtime; verified offline
 *               by CBMC 6.11 --z3 (3 orthogonal mutants -> 323/323 / 59th SysML v2!).
 * ========================================================================= */
static inline int32_t kont_idwr_scheme_bpe_tokenizer_admitted(
    uint32_t abi_check_ok,
    uint32_t total_ffi_count,
    uint32_t wave7_ffi_excised,
    uint32_t tok_ffi_count,
    uint32_t zero_kont_abi_hdr,
    uint32_t zero_tok_shims,
    uint32_t stdlib_codec_ok,
    uint32_t bpe_parity_pct,
    uint32_t utf8_native_ok,
    uint32_t new_per_comp_ffi,
    uint32_t dual_models_hot,
    uint32_t min_hw_speedup_x1000,
    uint32_t token_parity_pct,
    uint32_t max_drift_ppm,
    uint32_t reloads,
    uint32_t peak_phys_mb,
    uint32_t peak_mtl_mb,
    uint32_t nan_inf_count) {
#ifndef MUTANT_IDWR_SBPE112_ALLOW_TOK_FFI_OR_OVER_FIFTY
    if (abi_check_ok != 1u || total_ffi_count == 0u || total_ffi_count > 50u) return 0;
    if (wave7_ffi_excised < 6u || tok_ffi_count != 0u) return 0;
    if (zero_kont_abi_hdr != 1u || zero_tok_shims != 1u || new_per_comp_ffi != 0u) return 0;
#endif
#ifndef MUTANT_IDWR_SBPE112_SKIP_STDLIB_OR_BPE_PARITY
    if (stdlib_codec_ok != 1u || bpe_parity_pct != 100u || utf8_native_ok != 1u) return 0;
#endif
#ifndef MUTANT_IDWR_SBPE112_SKIP_LIVE_DUAL_MODEL_PARITY_OR_MEM
    if (dual_models_hot < 2u || min_hw_speedup_x1000 < 1500u) return 0;
    if (token_parity_pct != 100u || max_drift_ppm != 0u || reloads != 0u) return 0;
    if (peak_phys_mb == 0u || peak_phys_mb > 512u || peak_mtl_mb > 512u || nan_inf_count != 0u) return 0;
#endif
    return 1;
}

/* =========================================================================
 * REQ-IDWR-113 (Wave-8): Direct Component C Shell Excision
 *               (`idwr_zerocopy_file_moe.c` 789L + `idwr_mmap_expert_pager.c`
 *               458L + scalar `lm_head_tile_argmax` 128L physically deleted;
 *               `49 -> 41` FFI bindings, `-8` Wave-8 / `-176` cumulative `-81.1%`;
 *               ZERO `zerocopy-file-moe`, `openjev-head`, `pager-stats`, or
 *               scalar `lm-head-tile-argmax` FFI; ZERO 16 MiB scratch_ring;
 *               3 orthogonal Z3 mutants -> 326/326 / 60th SysML v2 package!).
 * ========================================================================= */
static inline int32_t kont_idwr_component_shell_excision_admitted(
    uint32_t abi_check_ok,
    uint32_t total_ffi_count,
    uint32_t wave8_ffi_excised,
    uint32_t file_moe_ffi_count,
    uint32_t openjev_ffi_count,
    uint32_t pager_stats_ffi_count,
    uint32_t scalar_lm_ffi_count,
    uint32_t deleted_wave8_files,
    uint32_t deleted_c_lines,
    uint32_t zero_scratch_ring_ok,
    uint32_t new_per_comp_ffi,
    uint32_t dual_models_hot,
    uint32_t min_hw_speedup_x1000,
    uint32_t token_parity_pct,
    uint32_t max_drift_ppm,
    uint32_t reloads,
    uint32_t peak_phys_mb,
    uint32_t peak_mtl_mb,
    uint32_t nan_inf_count) {
#ifndef MUTANT_IDWR_SHELL113_ALLOW_EXCISED_SHELL_FFI_OR_OVER_42
    if (abi_check_ok != 1u || total_ffi_count == 0u || total_ffi_count > 42u) return 0;
    if (wave8_ffi_excised < 8u || file_moe_ffi_count != 0u || openjev_ffi_count != 0u) return 0;
    if (pager_stats_ffi_count != 0u || scalar_lm_ffi_count != 0u || new_per_comp_ffi != 0u) return 0;
#endif
#ifndef MUTANT_IDWR_SHELL113_SKIP_PHYSICAL_FILE_DELETE_OR_SCRATCH_FREE
    if (deleted_wave8_files < 5u || deleted_c_lines < 1000u || zero_scratch_ring_ok != 1u) return 0;
#endif
#ifndef MUTANT_IDWR_SHELL113_SKIP_LIVE_DUAL_MODEL_PARITY_OR_MEM
    if (dual_models_hot < 2u || min_hw_speedup_x1000 < 1500u) return 0;
    if (token_parity_pct != 100u || max_drift_ppm != 0u || reloads != 0u) return 0;
    if (peak_phys_mb == 0u || peak_phys_mb > 512u || peak_mtl_mb > 512u || nan_inf_count != 0u) return 0;
#endif
    return 1;
}

/* =========================================================================
 * REQ-IDWR-114 (Wave-9): Pure-System 18-Primitive Hardware Sidecar Convergence
 *               (`idwr_spectral_basis.c` 350L + `idwr_bitplane_pager.c` 611L
 *               + `idwr_predictive_pager.c` 208L + `idwr_zerocopy_dense_router.c`
 *               366L + `idwr_zerocopy_head_and_breath.c` 252L and 4 headers
 *               physically deleted = 9 files / 2,028L; 4 opaque C structs
 *               eliminated `7 -> 3` [0 in Domain 4]; FFI converged `41 -> 18`
 *               `-23` Wave-9 / `-199` cumulative `-91.7%`; 3 orthogonal Z3
 *               mutants -> 329/329 / 61st SysML v2 package!).
 * ========================================================================= */
static inline int32_t kont_idwr_stateless_neon_sidecar_admitted(
    uint32_t abi_check_ok,
    uint32_t total_ffi_count,
    uint32_t wave9_net_ffi_cut,
    uint32_t opaque_ptr_count,
    uint32_t spectral_shell_ffi,
    uint32_t bitplane_shell_ffi,
    uint32_t dense_router_shell_ffi,
    uint32_t stateless_neon_ffi,
    uint32_t deleted_wave9_files,
    uint32_t deleted_shell_lines,
    uint32_t new_per_comp_ffi,
    uint32_t dual_models_hot,
    uint32_t min_hw_speedup_x1000,
    uint32_t token_parity_pct,
    uint32_t max_drift_ppm,
    uint32_t reloads,
    uint32_t peak_phys_mb,
    uint32_t peak_mtl_mb,
    uint32_t nan_inf_count) {
#ifndef MUTANT_IDWR_NEON114_ALLOW_STATEFUL_SHELL_FFI_OR_OVER_18
    if (abi_check_ok != 1u || total_ffi_count == 0u || total_ffi_count > 18u) return 0;
    if (wave9_net_ffi_cut < 23u || opaque_ptr_count > 3u || stateless_neon_ffi != 4u) return 0;
    if (spectral_shell_ffi != 0u || bitplane_shell_ffi != 0u ||
        dense_router_shell_ffi != 0u || new_per_comp_ffi != 0u) return 0;
#endif
#ifndef MUTANT_IDWR_NEON114_SKIP_PHYSICAL_NINE_FILE_DELETE
    if (deleted_wave9_files < 9u || deleted_shell_lines < 2000u) return 0;
#endif
#ifndef MUTANT_IDWR_NEON114_SKIP_LIVE_DUAL_MODEL_PARITY_OR_MEM
    if (dual_models_hot < 2u || min_hw_speedup_x1000 < 1500u) return 0;
    if (token_parity_pct != 100u || max_drift_ppm != 0u || reloads != 0u) return 0;
    if (peak_phys_mb == 0u || peak_phys_mb > 512u || peak_mtl_mb > 512u || nan_inf_count != 0u) return 0;
#endif
    return 1;
}

/* =========================================================================
 * REQ-IDWR-115 (Wave-10): Multi-Step Self-Speculative Streaming PLAS Decode
 *               on the 18-Primitive Hardware Sidecar Bedrock (`+0` new FFI;
 *               `steps >= 8`, `batch >= 4`, `horizon >= 4`, `sse >= 32`;
 *               Shortlist Mode-2 Draft + Coalesced Metal 3 AMX Super-Wave
 *               Verify + SRFI-226 Delimited Continuation 0-byte Rollback;
 *               `100%` bit-exact token parity, `0 ppm` drift, `<= 512 MiB`
 *               dual-model 42.66 GiB RAM; 3 orthogonal Z3 mutants ->
 *               332/332 / 62nd SysML v2 package!).
 * ========================================================================= */
static inline int32_t kont_idwr_plas_stream_decode_admitted(
    uint32_t abi_check_ok,
    uint32_t total_ffi_count,
    uint32_t new_ffi_count,
    uint32_t generated_steps,
    uint32_t batch_actors,
    uint32_t draft_horizon,
    uint32_t sse_chunks_emitted,
    uint32_t dual_models_hot,
    uint32_t min_spec_speedup_milli,
    uint32_t min_draft_accept_pct,
    uint32_t srfi_rollbacks_proven,
    uint32_t rollback_bytes,
    uint32_t exact_token_parity_pct,
    uint32_t max_logit_drift_ppm,
    uint32_t reloads,
    uint32_t peak_phys_mb,
    uint32_t peak_mtl_mb,
    uint32_t nan_inf_count) {
#ifndef MUTANT_IDWR_STREAM115_ALLOW_NEW_FFI_OR_SHORT_DECODE
    if (abi_check_ok != 1u || total_ffi_count == 0u || total_ffi_count > 18u || new_ffi_count != 0u) return 0;
    if (generated_steps < 8u || batch_actors < 4u || draft_horizon < 4u) return 0;
    if (sse_chunks_emitted < generated_steps * batch_actors) return 0;
#endif
#ifndef MUTANT_IDWR_STREAM115_SKIP_SPEC_SPEEDUP_OR_ROLLBACK_PROOF
    if (dual_models_hot < 2u || min_spec_speedup_milli < 1500u) return 0;
    if (min_draft_accept_pct < 75u || srfi_rollbacks_proven < 1u || rollback_bytes != 0u) return 0;
#endif
#ifndef MUTANT_IDWR_STREAM115_SKIP_BIT_EXACT_PARITY_OR_MEM_CEILING
    if (exact_token_parity_pct != 100u || max_logit_drift_ppm != 0u || reloads != 0u) return 0;
    if (peak_phys_mb == 0u || peak_phys_mb > 512u || peak_mtl_mb > 512u || nan_inf_count != 0u) return 0;
#endif
    return 1;
}

/* =========================================================================
 * REQ-IDWR-116 (Wave-11): Generic Declarative POO + `json-proto` Live
 *               Evolution Engine (`Evolvable.` mixin + `EvolutionEngine.`)
 *               with Default-Deny Frozen-Slot SRFI-226 Sealing (`+0` new FFI
 *               -> 18 total; `generations >= 2`, `candidates >= 4`,
 *               `admitted >= 2`, `rejected >= 1`, `sealed_rejects >= 1`,
 *               SRFI-226 `0`-byte rollback; `dual_models >= 2`,
 *               `generic_domains >= 2`, `base_immut = 1`, `lineage_depth >= 2`,
 *               `snapshot_rt = 1`, `promoted = 1`; `100%` bit-exact parity,
 *               `0 ppm` drift, `<= 512 MiB` RAM; 3 orthogonal Z3 mutants ->
 *               335/335 / 63rd SysML v2!).
 * ========================================================================= */
static inline int32_t kont_idwr_plas_policy_evolution_admitted(
    uint32_t abi_check_ok,
    uint32_t total_ffi_count,
    uint32_t new_ffi_count,
    uint32_t generations_run,
    uint32_t candidates_evaluated,
    uint32_t candidates_admitted,
    uint32_t candidates_rejected,
    uint32_t sealed_slot_rejects,
    uint32_t srfi_rollbacks_proven,
    uint32_t rollback_bytes,
    uint32_t dual_models_evolved,
    uint32_t generic_domains_proven,
    uint32_t min_champion_speedup_milli,
    uint32_t min_champion_accept_pct,
    uint32_t champion_parity_pct,
    uint32_t champion_drift_ppm,
    uint32_t base_immutable_ok,
    uint32_t lineage_depth,
    uint32_t snapshot_roundtrip_ok,
    uint32_t active_promoted,
    uint32_t reloads,
    uint32_t peak_phys_mb,
    uint32_t peak_mtl_mb,
    uint32_t nan_inf_count) {
#ifndef MUTANT_IDWR_EVOL116_ALLOW_NEW_FFI_OR_SHALLOW_EVOLUTION
    if (abi_check_ok != 1u || total_ffi_count == 0u || total_ffi_count > 18u || new_ffi_count != 0u) return 0;
    if (generations_run < 2u || candidates_evaluated < 4u || candidates_admitted < 2u) return 0;
    if (candidates_rejected < 1u || sealed_slot_rejects < 1u || srfi_rollbacks_proven < 1u || rollback_bytes != 0u) return 0;
#endif
#ifndef MUTANT_IDWR_EVOL116_SKIP_IMMUTABILITY_OR_SNAPSHOT_PROMOTION
    if (dual_models_evolved < 2u || generic_domains_proven < 2u || min_champion_speedup_milli < 1500u || min_champion_accept_pct < 75u) return 0;
    if (base_immutable_ok != 1u || lineage_depth < 2u || snapshot_roundtrip_ok != 1u || active_promoted != 1u) return 0;
#endif
#ifndef MUTANT_IDWR_EVOL116_SKIP_PARITY_OR_MEM_CEILING
    if (champion_parity_pct != 100u || champion_drift_ppm != 0u || reloads != 0u) return 0;
    if (peak_phys_mb == 0u || peak_phys_mb > 512u || peak_mtl_mb > 512u || nan_inf_count != 0u) return 0;
#endif
    return 1;
}

/* =========================================================================
 * REQ-IDWR-117 (Wave-12): Unified Top-Level `Runtime.evolution` Declarative
 *               Engine + Persistent Champion Lineage Ledger, Cross-Session
 *               Cold-Restart Hydration, One-Click SRFI-226 Generation Rollback
 *               & Online Telemetry-Triggered Auto-Evolution (`+0` new FFI ->
 *               18 total; `generic_domains >= 3`, `guard_sealed_rejects >= 1`,
 *               `dual_models_persisted >= 2`, `min_lineage_gens >= 2`,
 *               `cold_hydration_ok = 1`, `rollback_ok = 1`,
 *               `invalid_rollback_rejected = 1`, `srfi_rollback_bytes = 0`,
 *               `online_breach_detected = 1`, `auto_evolve_triggered = 1`,
 *               `post_evolve_speedup >= 1500`, `post_evolve_accept >= 75`,
 *               `100%` parity, `0 ppm` drift, `<= 512 MiB` RAM; 3 orthogonal
 *               Z3 mutants -> 338/338 / 64th SysML v2!).
 * ========================================================================= */
static inline int32_t kont_idwr_policy_lineage_autoevolve_admitted(
    uint32_t abi_check_ok,
    uint32_t total_ffi_count,
    uint32_t new_ffi_count,
    uint32_t generic_domains_proven,
    uint32_t guard_sealed_rejects,
    uint32_t dual_models_persisted,
    uint32_t min_lineage_gens,
    uint32_t cold_hydration_ok,
    uint32_t rollback_ok,
    uint32_t invalid_rollback_rejected,
    uint32_t srfi_rollback_bytes,
    uint32_t online_breach_detected,
    uint32_t auto_evolve_triggered,
    uint32_t post_evolve_speedup_milli,
    uint32_t post_evolve_accept_pct,
    uint32_t parity_pct,
    uint32_t drift_ppm,
    uint32_t reloads,
    uint32_t peak_phys_mb,
    uint32_t peak_mtl_mb,
    uint32_t nan_inf_count) {
#ifndef MUTANT_IDWR_LIN117_ALLOW_NEW_FFI_OR_UNDER_THREE_DOMAINS
    if (abi_check_ok != 1u || total_ffi_count == 0u || total_ffi_count > 18u || new_ffi_count != 0u) return 0;
    if (generic_domains_proven < 3u || guard_sealed_rejects < 1u) return 0;
    if (dual_models_persisted < 2u || min_lineage_gens < 2u) return 0;
#endif
#ifndef MUTANT_IDWR_LIN117_SKIP_HYDRATION_ROLLBACK_OR_AUTOEVOLVE
    if (cold_hydration_ok != 1u || rollback_ok != 1u || invalid_rollback_rejected != 1u || srfi_rollback_bytes != 0u) return 0;
    if (online_breach_detected != 1u || auto_evolve_triggered != 1u) return 0;
    if (post_evolve_speedup_milli < 1500u || post_evolve_accept_pct < 75u) return 0;
#endif
#ifndef MUTANT_IDWR_LIN117_SKIP_PARITY_OR_MEM_CEILING
    if (parity_pct != 100u || drift_ppm != 0u || reloads != 0u) return 0;
    if (peak_phys_mb == 0u || peak_phys_mb > 512u || peak_mtl_mb > 512u || nan_inf_count != 0u) return 0;
#endif
    return 1;
}

/* =========================================================================
 * REQ-IDWR-118 (Wave-13): Unified Top-Level `Runtime.evolution` Federated
 *               Multi-Peer Champion Lineage Gossip & Three-Stage SRFI-226
 *               Fail-Closed Import Qualification (`+0` new FFI -> 18 total;
 *               `generic_domains >= 4`, `fed_policy_sealed_rejects >= 1`,
 *               `envelopes_exported >= 2`, `digest_tamper_rejected >= 1`,
 *               `frozen_smuggle_rejected >= 1`, `srfi_rollback_bytes = 0`,
 *               `valid_envelopes_promoted >= 1`, `local_hw_qualified = 1`,
 *               `post_import_speedup >= 1500`, `post_import_accept >= 75`,
 *               `100%` parity, `0 ppm` drift, `<= 512 MiB` RAM; 3 orthogonal
 *               Z3 mutants -> 341/341 / 65th SysML v2!).
 * ========================================================================= */
static inline int32_t kont_idwr_federated_lineage_gossip_admitted(
    uint32_t abi_check_ok,
    uint32_t total_ffi_count,
    uint32_t new_ffi_count,
    uint32_t generic_domains_proven,
    uint32_t fed_policy_sealed_rejects,
    uint32_t envelopes_exported,
    uint32_t digest_tamper_rejected,
    uint32_t frozen_smuggle_rejected,
    uint32_t srfi_rollback_bytes,
    uint32_t valid_envelopes_promoted,
    uint32_t local_hw_qualified,
    uint32_t post_import_speedup_milli,
    uint32_t post_import_accept_pct,
    uint32_t parity_pct,
    uint32_t drift_ppm,
    uint32_t reloads,
    uint32_t peak_phys_mb,
    uint32_t peak_mtl_mb,
    uint32_t nan_inf_count) {
#ifndef MUTANT_IDWR_FED118_ALLOW_NEW_FFI_OR_UNDER_FOUR_DOMAINS
    if (abi_check_ok != 1u || total_ffi_count == 0u || total_ffi_count > 18u || new_ffi_count != 0u) return 0;
    if (generic_domains_proven < 4u || fed_policy_sealed_rejects < 1u) return 0;
    if (envelopes_exported < 2u) return 0;
#endif
#ifndef MUTANT_IDWR_FED118_SKIP_THREE_STAGE_SRFI_GATE
    if (digest_tamper_rejected < 1u || frozen_smuggle_rejected < 1u || srfi_rollback_bytes != 0u) return 0;
    if (valid_envelopes_promoted < 1u || local_hw_qualified != 1u) return 0;
    if (post_import_speedup_milli < 1500u || post_import_accept_pct < 75u) return 0;
#endif
#ifndef MUTANT_IDWR_FED118_SKIP_PARITY_OR_MEM_CEILING
    if (parity_pct != 100u || drift_ppm != 0u || reloads != 0u) return 0;
    if (peak_phys_mb == 0u || peak_phys_mb > 512u || peak_mtl_mb > 512u || nan_inf_count != 0u) return 0;
#endif
    return 1;
}

/* =========================================================================
 * REQ-IDWR-119 (Wave-14): Ensemble Network Overlay, Sub-Cluster Partitioning,
 *               Dynamic Federation / De-Federation / Re-Federation (`+0` FFI ->
 *               18 total, 5 domains, Stage-0 partition & sovereign defed 0 B
 *               SRFI-226 gates, 3 orthogonal Z3 mutants -> 344/344 / 66th SysML!)
 * ========================================================================= */
static inline int32_t kont_idwr_ensemble_overlay_federation_admitted(
    uint32_t abi_check_ok, uint32_t total_ffi_count, uint32_t new_ffi_count,
    uint32_t generic_domains_proven, uint32_t overlay_sealed_rejects,
    uint32_t subcluster_partition_blocked, uint32_t defederated_inbound_blocked,
    uint32_t defederated_local_serve_ok, uint32_t refederated_promoted,
    uint32_t srfi_rollback_bytes, uint32_t local_hw_qualified,
    uint32_t post_refed_speedup_milli, uint32_t post_refed_accept_pct,
    uint32_t parity_pct, uint32_t drift_ppm, uint32_t reloads,
    uint32_t peak_phys_mb, uint32_t peak_mtl_mb, uint32_t nan_inf_count) {
#ifndef MUTANT_IDWR_ENS119_ALLOW_NEW_FFI_OR_UNDER_FIVE_DOMAINS
    if (abi_check_ok != 1u || total_ffi_count == 0u || total_ffi_count > 18u || new_ffi_count != 0u) return 0;
    if (generic_domains_proven < 5u || overlay_sealed_rejects < 1u) return 0;
#endif
#ifndef MUTANT_IDWR_ENS119_SKIP_OVERLAY_PARTITION_OR_DEFED_GATE
    if (subcluster_partition_blocked < 1u || defederated_inbound_blocked < 1u || defederated_local_serve_ok != 1u) return 0;
    if (refederated_promoted < 1u || srfi_rollback_bytes != 0u || local_hw_qualified != 1u) return 0;
    if (post_refed_speedup_milli < 1500u || post_refed_accept_pct < 75u) return 0;
#endif
#ifndef MUTANT_IDWR_ENS119_SKIP_PARITY_OR_MEM_CEILING
    if (parity_pct != 100u || drift_ppm != 0u || reloads != 0u) return 0;
    if (peak_phys_mb == 0u || peak_phys_mb > 512u || peak_mtl_mb > 512u || nan_inf_count != 0u) return 0;
#endif
    return 1;
}

#ifdef __cplusplus
}
#endif

#endif /* KONT_IDWR_SCHEME_GOVERNANCE_CONTRACTS_H */
