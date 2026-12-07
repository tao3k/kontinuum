/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Razor-Thin Metal Activation Park Helper (`csrc/include/kont_idwr_cegar_cbf.h`,
 * `REQ-IDWR-105`).
 *
 * ALL 6D CEGAR Counterexample Micro-Slice Surgical Tail Escalation, Empirical Discrete
 * Lyapunov Contraction Gate, and Control-Barrier Function (CBF) Dual-Model Co-Residency
 * logic live 100% in AOT-compiled Scheme (`server/idwr-mesh/cegar-microslice-cbf.ss`). */

#ifndef KONT_IDWR_CEGAR_CBF_H
#define KONT_IDWR_CEGAR_CBF_H

#include "kont_idwr_head.h"
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

int32_t kont_idwr_continuation_park(kont_idwr_spine_lda_wavefront_t *ew,
                                    uint32_t parked_layer,
                                    uint32_t parity,
                                    float *out_frame_f32,
                                    uint32_t frame_cap,
                                    uint64_t out_meta_u64_4[4]);

#ifdef __cplusplus
}
#endif

#endif /* KONT_IDWR_CEGAR_CBF_H */
