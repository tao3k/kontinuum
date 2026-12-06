/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Production C11 Header for Native Multi-Shard GGUF Streaming Open-Strata
 * `KEXB1` Compiler (`REQ-EMMU-24`) & Zero-Copy/L1 Re-Expanding Expert View.
 *
 * Pure Plane-3 Native Actuator:
 *   - Zero hardcoded model names, zero closed 2-tier/3-tier assumptions,
 *     zero Scheme callbacks, zero env-var overrides.
 *   - Driven declaratively by Plane-2 `kont_residency_cmd_t` & open per-expert
 *     `stratum_ids` table (`0 = native`, `1 = compact Q2_0_EMMU`, ...).
 */

#ifndef KONTINUUM_EMMU_GGUF_KEXB_H
#define KONTINUUM_EMMU_GGUF_KEXB_H

#include "kont_emmu_expert_bundle.h"
#include "kont_emmu_q2_codec.h"
#include "kont_residency_contract.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    uint32_t n_shards;
    uint32_t n_layers_compiled;
    uint32_t n_experts_per_layer;
    uint32_t total_slots_compiled;
    uint32_t native_slots;
    uint32_t compact_slots;
    uint32_t fused_gate_up_layout;
    uint64_t source_expert_bytes;
    uint64_t output_bundle_bytes;
    uint64_t evicted_source_bytes;
} kont_gguf_kexb_compile_report_t;

/* Stream layers `[layer_start, layer_start + layer_count)` and experts
 * `[0, expert_limit)` from `n_shards >= 1` GGUF files into an OS-page-aligned
 * `KEXB1` sidecar, evicting finished source GGUF pages per layer via
 * `MADV_DONTNEED` to hold streaming build RSS strictly bounded.
 *
 * `slot_stratum_ids`: optional `[layer_count * expert_limit]` open stratum map
 * lowered from Plane-2 (`NULL` => all slots `KONT_RESIDENCY_STRATUM_NATIVE`). */
int kont_emmu_gguf_compile_kexb_streaming(const kont_residency_cmd_t *cmd,
                                          const char *const *shard_paths,
                                          uint32_t n_shards,
                                          const char *out_kexb_path,
                                          uint32_t layer_start,
                                          uint32_t layer_count,
                                          uint32_t expert_limit,
                                          const uint8_t *slot_stratum_ids,
                                          kont_gguf_kexb_compile_report_t *out_report);

/* Unified expert view resolver:
 *   - If slot is `KONT_RESIDENCY_STRATUM_NATIVE`: zero-copy `KEXB1` mmap pointers!
 *   - If slot is `KONT_RESIDENCY_STRATUM_Q2_EMMU`: verifies CRC32C fail-closed
 *     and re-expands into caller's reusable L1 scratch via ARM64 NEON (`11.46 GiB/s`). */
int kont_emmu_bundle_materialize_q4_view(const kont_emmu_bundle_t *bundle,
                                         uint32_t layer_id,
                                         uint32_t expert_id,
                                         uint32_t verify_crc,
                                         uint8_t *scratch_q4,
                                         size_t scratch_cap,
                                         kont_emmu_bundle_view_t *out_view,
                                         uint32_t *out_was_reexpanded);

#ifdef __cplusplus
}
#endif

#endif /* KONTINUUM_EMMU_GGUF_KEXB_H */
