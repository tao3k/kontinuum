/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Razor-Thin Metal Activation Park Helper (`csrc/core/idwr_cegar_microslice_cbf.c`,
 * `REQ-IDWR-105`).
 *
 * ALL 6D CEGAR Counterexample Micro-Slice Surgical Tail Escalation, Empirical Discrete
 * Lyapunov Contraction Gate, and Control-Barrier Function (CBF) Dual-Model Co-Residency
 * scheduling/loops now live 100% in AOT-compiled Scheme (`server/idwr-mesh/cegar-microslice-cbf.ss`
 * + `scheme-wavefront-runtime.ss`). */

#include "kont_idwr_cegar_cbf.h"
#include "kont_idwr_scheme_abi.h"
#include "idwr_spine_lda_planner.h"

int32_t kont_idwr_continuation_park(kont_idwr_spine_lda_wavefront_t *ew,
                                    uint32_t parked_layer,
                                    uint32_t parity,
                                    float *out_frame_f32,
                                    uint32_t frame_cap,
                                    uint64_t out_meta_u64_4[4]) {
    if (!ew || !out_frame_f32 || !out_meta_u64_4 || parked_layer > ew->total_layers) return 0;
    size_t elems = (size_t)ew->wave_tokens * (size_t)ew->hidden_dim;
    if ((size_t)frame_cap < elems) return 0;
    if (!kont_slda_hw_act_io(ew, 2u, ew->wave_tokens, parity & 1u, out_frame_f32, (uint32_t)elems, NULL, NULL)) {
        return 0;
    }
    out_meta_u64_4[0] = (uint64_t)parked_layer;
    out_meta_u64_4[1] = (uint64_t)(parity & 1u);
    out_meta_u64_4[2] = (uint64_t)(elems * sizeof(float));
    out_meta_u64_4[3] = (uint64_t)(elems * sizeof(uint16_t));
    return 1;
}
