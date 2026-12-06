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

#ifdef __cplusplus
}
#endif

#endif /* KONT_IDWR_WAVEFRONT_CONTRACTS_H */
