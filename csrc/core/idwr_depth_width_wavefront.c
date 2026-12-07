/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Razor-Thin Metal Activation Input Loader & Spine Strata Hardware Query
 * (`csrc/core/idwr_depth_width_wavefront.c`, `REQ-IDWR-105`).
 *
 * ALL 4D Epistemic Depth x Width Early-Exit, Zero-Recompute Continuation Escalation,
 * and MoE Wavefront Planning/Scheduling now live 100% in AOT-compiled Scheme
 * (`server/idwr-mesh/scheme-wavefront-runtime.ss` + `depth-width-wavefront.ss`). */

#include "idwr_spine_lda_planner.h"
#include "kont_idwr_scheme_abi.h"

#include <string.h>

int32_t kont_idwr_spine_lda_set_input_act(kont_idwr_spine_lda_wavefront_t *ew,
                                          const float *in_act_f32,
                                          uint32_t n_elems) {
    if (!ew || !in_act_f32 || ew->hidden_dim == 0u) return 0;
    size_t max_elems = (size_t)ew->wave_tokens * (size_t)ew->hidden_dim;
    size_t copy_n = ((size_t)n_elems < max_elems) ? (size_t)n_elems : max_elems;
    if (copy_n == 0u || (copy_n % (size_t)ew->hidden_dim) != 0u) return 0;
    uint32_t active_tok = (uint32_t)(copy_n / (size_t)ew->hidden_dim);
    return kont_slda_hw_act_io(ew, 1u, active_tok, 0u, (float *)in_act_f32, (uint32_t)copy_n, NULL, NULL);
}

uint32_t kont_slda_hw_spine_strata(const kont_idwr_spine_lda_wavefront_t *ew,
                                   uint32_t layer_idx,
                                   uint32_t slot_idx) {
    if (!ew || layer_idx >= ew->total_layers || slot_idx >= ew->spine_cnt[layer_idx]) return 0u;
    return ew->spine[layer_idx][slot_idx].active ? ew->spine[layer_idx][slot_idx].n_strata : 0u;
}
