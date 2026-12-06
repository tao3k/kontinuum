/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Phase 18 Formal Contract Extension (`csrc/include/kont_idwr_mesh.h`, `< 80L`):
 *   - `REQ-IDWR-15`: True-SMP Actor Mailbox Coalescing & Multi-Tenant Scope Isolation Soundness.
 */
#ifndef KONT_IDWR_MESH_H
#define KONT_IDWR_MESH_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

static inline int32_t kont_idwr_actor_coalesce_admitted(uint32_t batch_m,
                                                        uint32_t same_scope,
                                                        uint32_t same_domain,
                                                        uint32_t max_batch_m,
                                                        uint32_t reply_count) {
    if (max_batch_m == 0u || max_batch_m > 16u) return 0;
    if (batch_m == 0u || batch_m > max_batch_m) return 0;
    if (same_scope != 1u) return 0;
#ifdef MUTANT_IDWR_ACTOR_COALESCE_CROSS_TENANT
    (void)same_domain;
#else
    if (same_domain != 1u) return 0;
#endif
#ifdef MUTANT_IDWR_ACTOR_DROP_COALESCED_REPLY
    (void)reply_count;
#else
    if (reply_count != batch_m) return 0;
#endif
    return 1;
}

static inline int32_t kont_idwr_multi_oracle_consolidate_admitted(uint32_t n_oracles,
                                                                  uint32_t all_passed,
                                                                  uint32_t req_domain,
                                                                  uint32_t target_domain,
                                                                  uint32_t digest_sealed,
                                                                  uint32_t atomic_commit) {
    if (n_oracles == 0u || n_oracles > 16u) return 0;
#ifdef MUTANT_IDWR_CONSOLIDATE_UNVERIFIED_PATCH
    (void)all_passed;
#else
    if (all_passed != 1u) return 0;
#endif
#ifdef MUTANT_IDWR_CONSOLIDATE_CROSS_TENANT_MEM
    (void)req_domain; (void)target_domain;
#else
    if (req_domain == 0u || target_domain == 0u || req_domain != target_domain) return 0;
#endif
    if (digest_sealed != 1u || atomic_commit != 1u) return 0;
    return 1;
}

#ifdef __cplusplus
}
#endif

#endif /* KONT_IDWR_MESH_H */
