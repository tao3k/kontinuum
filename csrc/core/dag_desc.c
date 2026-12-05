/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Pure C11 Lowered Compute DAG Digest & Fail-Closed Validator (`dag_desc.c`).
 * Zero OS/POSIX/Metal/CUDA dependencies so both production engines and CBMC
 * bit-accurate symbolic verification (`dev/proofs/cbmc/scheme-dag-desc-c11/`)
 * verify the exact same implementation.
 */

#include "kont_dag_desc.h"

#include <string.h>

static inline uint64_t dag_fnv64_mix_u32(uint64_t h, uint32_t v) {
    h ^= (uint64_t)v;
    h *= 1099511628211ULL;
    return h;
}

uint64_t kont_dag_desc_digest_fnv64(const kont_dag_desc_t *d) {
    if (!d) return 0ULL;
    uint64_t h = 14695981039346656037ULL;
    h = dag_fnv64_mix_u32(h, d->flags);
    h = dag_fnv64_mix_u32(h, d->cpu_gqa_min_ops);
    h = dag_fnv64_mix_u32(h, d->cpu_mla_min_ops);
    h = dag_fnv64_mix_u32(h, d->cpu_ssm_min_ops);
    h = dag_fnv64_mix_u32(h, (uint32_t)d->metal_moe_4sg_min_batch);
    h = dag_fnv64_mix_u32(h, (uint32_t)d->metal_moe_4sg_min_dim);
    h = dag_fnv64_mix_u32(h, (uint32_t)d->metal_moe_rms_min_batch);
    h = dag_fnv64_mix_u32(h, (uint32_t)d->metal_fused_swiglu_max_b);
    h = dag_fnv64_mix_u32(h, (uint32_t)d->metal_multi_proj_max_b);
    h = dag_fnv64_mix_u32(h, (uint32_t)d->cuda_graph_max_batch);
    return (h == 0ULL) ? 1ULL : h;
}

uint64_t kont_dag_desc_compute_digest_fields(uint32_t flags,
                                             uint32_t cpu_gqa_min_ops,
                                             uint32_t cpu_mla_min_ops,
                                             uint32_t cpu_ssm_min_ops,
                                             uint32_t metal_moe_4sg_min_batch,
                                             uint32_t metal_moe_4sg_min_dim,
                                             uint32_t metal_moe_rms_min_batch,
                                             uint32_t metal_fused_swiglu_max_b,
                                             uint32_t metal_multi_proj_max_b,
                                             uint32_t cuda_graph_max_batch) {
    kont_dag_desc_t tmp;
    memset(&tmp, 0, sizeof(tmp));
    tmp.flags                    = flags;
    tmp.cpu_gqa_min_ops          = cpu_gqa_min_ops;
    tmp.cpu_mla_min_ops          = cpu_mla_min_ops;
    tmp.cpu_ssm_min_ops          = cpu_ssm_min_ops;
    tmp.metal_moe_4sg_min_batch  = (uint16_t)metal_moe_4sg_min_batch;
    tmp.metal_moe_4sg_min_dim    = (uint16_t)metal_moe_4sg_min_dim;
    tmp.metal_moe_rms_min_batch  = (uint16_t)metal_moe_rms_min_batch;
    tmp.metal_fused_swiglu_max_b = (uint16_t)metal_fused_swiglu_max_b;
    tmp.metal_multi_proj_max_b   = (uint16_t)metal_multi_proj_max_b;
    tmp.cuda_graph_max_batch     = (uint16_t)cuda_graph_max_batch;
    return kont_dag_desc_digest_fnv64(&tmp);
}

void kont_dag_desc_init_default(kont_dag_desc_t *out, uint8_t require_0ulp) {
    if (!out) return;
    memset(out, 0, sizeof(*out));
    out->flags = KONT_DAG_DEFAULT_FLAGS |
                 (require_0ulp ? KONT_DAG_REQUIRE_0ULP : KONT_DAG_FAST_ONLY_FLAGS_MASK);
    out->cpu_gqa_min_ops          = KONT_DAG_DEFAULT_CPU_MIN_OPS;
    out->cpu_mla_min_ops          = KONT_DAG_DEFAULT_CPU_MIN_OPS;
    out->cpu_ssm_min_ops          = KONT_DAG_DEFAULT_CPU_MIN_OPS;
    out->metal_moe_4sg_min_batch  = (uint16_t)KONT_DAG_DEFAULT_MOE_4SG_MIN_B;
    out->metal_moe_4sg_min_dim    = (uint16_t)KONT_DAG_DEFAULT_MOE_4SG_MIN_DIM;
    out->metal_moe_rms_min_batch  = (uint16_t)KONT_DAG_DEFAULT_MOE_RMS_MIN_B;
    out->metal_fused_swiglu_max_b = (uint16_t)KONT_DAG_DEFAULT_SWIGLU_MAX_B;
    out->metal_multi_proj_max_b   = (uint16_t)KONT_DAG_DEFAULT_MULTI_PROJ_MAX_B;
    out->cuda_graph_max_batch     = (uint16_t)KONT_DAG_DEFAULT_CUDA_GRAPH_MAX_B;
    out->generation               = 0u;
    out->dag_digest_fnv64         = kont_dag_desc_digest_fnv64(out);
}

int32_t kont_dag_desc_validate(const kont_dag_desc_t *d, uint8_t require_0ulp) {
    if (!d) return 0;
    /* Reject unknown/unrecognized flag bits fail-closed. */
    if ((d->flags & ~KONT_DAG_KNOWN_FLAGS_MASK) != 0u) return 0;
    /* Custody non-downgrade: Audit0ULP graphs MUST carry KONT_DAG_REQUIRE_0ULP
     * and MUST NEVER enable non-deterministic FastCommodity flags
     * (FAST_B1_DECODE, GDN_STATE_F16, PTQ1_AMX_PREFILL). */
#ifndef MUTANT_ALLOW_AUDIT_DOWNGRADE
    if (require_0ulp && ((d->flags & KONT_DAG_REQUIRE_0ULP) == 0u)) return 0;
    if ((require_0ulp || ((d->flags & KONT_DAG_REQUIRE_0ULP) != 0u)) &&
        ((d->flags & KONT_DAG_FAST_ONLY_FLAGS_MASK) != 0u)) return 0;
#endif
    /* Threshold upper/lower bounds check (prevents overflow or disabled-by-zero traps). */
#ifndef MUTANT_SKIP_BOUNDS_CHECK
    if (d->cpu_gqa_min_ops > KONT_DAG_MAX_CPU_MIN_OPS) return 0;
    if (d->cpu_mla_min_ops > KONT_DAG_MAX_CPU_MIN_OPS) return 0;
    if (d->cpu_ssm_min_ops > KONT_DAG_MAX_CPU_MIN_OPS) return 0;
    if (d->metal_moe_4sg_min_batch == 0u ||
        d->metal_moe_4sg_min_batch > KONT_DAG_MAX_METAL_MOE_BATCH) return 0;
    if (d->metal_moe_4sg_min_dim > KONT_DAG_MAX_METAL_MOE_DIM) return 0;
    if (d->metal_moe_rms_min_batch == 0u ||
        d->metal_moe_rms_min_batch > KONT_DAG_MAX_METAL_MOE_BATCH) return 0;
    if (d->metal_fused_swiglu_max_b > KONT_DAG_MAX_METAL_SWIGLU_BATCH) return 0;
    if (d->metal_multi_proj_max_b > KONT_DAG_MAX_METAL_MULTI_BATCH) return 0;
    if (d->cuda_graph_max_batch > KONT_DAG_MAX_CUDA_GRAPH_BATCH) return 0;
#endif
    /* Canonical non-zero digest binding (detects forged or corrupted descriptors). */
#ifndef MUTANT_FORGE_ZERO_DIGEST
    if (d->dag_digest_fnv64 == 0ULL) return 0;
    if (d->dag_digest_fnv64 != kont_dag_desc_digest_fnv64(d)) return 0;
#endif
    return 1;
}
