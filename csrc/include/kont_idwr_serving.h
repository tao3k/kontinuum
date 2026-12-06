/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Sibling C11 Formal Contract Header for Phase 42+ Delimited Serving Plane (`REQ-IDWR-39+`).
 * Split cleanly from `kont_idwr_mesh.h` (`768L`) so every formal header stays `< 800L`.
 */

#ifndef KONT_IDWR_SERVING_H
#define KONT_IDWR_SERVING_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

static inline int32_t kont_idwr_http_resilient_search_admitted(
    uint32_t branches_explored,
    uint32_t branches_pruned,
    uint32_t tokens_saved_by_prune,
    uint32_t sigkill_recovered,
    uint32_t http_zero_500_ok,
    uint32_t sse_done_sentinel,
    uint32_t max_active_big_models,
    uint32_t coord_gpu_mb,
    uint32_t total_nan_inf) {
    if (branches_explored < 3u || branches_explored > 64u) return 0;
#ifdef MUTANT_IDWR_HSRCH_SKIP_PRUNE
    (void)branches_pruned; (void)tokens_saved_by_prune;
#else
    if (branches_pruned < 1u || branches_pruned >= branches_explored || tokens_saved_by_prune < 4u) return 0;
#endif
#ifdef MUTANT_IDWR_HSRCH_DROP_CRASH_HEAL
    (void)sigkill_recovered; (void)http_zero_500_ok; (void)sse_done_sentinel;
#else
    if (sigkill_recovered < 1u || http_zero_500_ok != 1u || sse_done_sentinel != 1u) return 0;
#endif
#ifdef MUTANT_IDWR_HSRCH_EXCEED_ACTIVE_BIG
    (void)max_active_big_models;
#else
    if (max_active_big_models > 1u) return 0;
#endif
    if (coord_gpu_mb != 0u || total_nan_inf != 0u) return 0;
    return 1;
}

#ifdef __cplusplus
}
#endif

#endif /* KONT_IDWR_SERVING_H */
