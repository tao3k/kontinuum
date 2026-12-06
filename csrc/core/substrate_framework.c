/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Stateless C Substrate Mechanism Framework Capability Probe (`ADR-0089`).
 * Reports compiled ISA capabilities, pool width, and microkernel tile geometry
 * to the Gerbil-SMP Scheme Dynamic Framework with strict `policy_bits == 0`
 * and canonical FNV-64 integrity digest. Zero policy, zero `getenv()`.
 */

#include "kont_abi.h"
#include "kont_gemm_4b4r_neon.h"
#include "kont_substrate_framework.h"

#include <pthread.h>
#include <string.h>
#if defined(__APPLE__) && (defined(__aarch64__) || defined(_M_ARM64))
#include <sys/sysctl.h>
#endif

#if !defined(KONT_CPU_FORCE_SCALAR) && !defined(KONT_FORCE_SCALAR_SIMD) && \
    defined(__APPLE__) && (defined(__aarch64__) || defined(_M_ARM64))
static int32_t kont_substrate_sysctl_flag(const char *name) {
    int32_t val = 0;
    size_t sz = sizeof(val);
    if (sysctlbyname(name, &val, &sz, NULL, 0) == 0 && val != 0) return 1;
    return 0;
}
#endif

static pthread_once_t g_substrate_isa_once = PTHREAD_ONCE_INIT;
static uint32_t       g_substrate_isa_mask = 0u;

static void kont_substrate_probe_isa_once(void) {
    uint32_t isa_mask = KONT_SUBSTRATE_CAP_PLAN_BYTECODE |
                        KONT_SUBSTRATE_CAP_LOCKFREE_POOL |
                        KONT_SUBSTRATE_CAP_Q4_4B32R |
                        KONT_SUBSTRATE_CAP_Q8_4B4R |
                        KONT_SUBSTRATE_CAP_GQA_GROUP4;

#if !defined(KONT_CPU_FORCE_SCALAR) && !defined(KONT_FORCE_SCALAR_SIMD) && \
    (defined(__aarch64__) || defined(_M_ARM64))
    isa_mask |= KONT_SUBSTRATE_CAP_ARM64_NEON |
                KONT_SUBSTRATE_CAP_GDN_COL16 |
                KONT_SUBSTRATE_CAP_NGRAM_NEON |
                KONT_SUBSTRATE_CAP_BITSET_NEON;
#if defined(__ARM_FP16_FORMAT_IEEE) || defined(__ARM_FEATURE_FP16_SCALAR_ARITHMETIC)
    isa_mask |= KONT_SUBSTRATE_CAP_HW_FP16;
#endif
#if defined(__APPLE__)
    if (kont_substrate_sysctl_flag("hw.optional.arm.FEAT_DotProd")) {
        isa_mask |= KONT_SUBSTRATE_CAP_ARM_SDOT;
    }
    if (kont_substrate_sysctl_flag("hw.optional.arm.FEAT_I8MM")) {
        isa_mask |= KONT_SUBSTRATE_CAP_ARM_I8MM |
                    KONT_SUBSTRATE_CAP_Q4K_I8MM |
                    KONT_SUBSTRATE_CAP_FUSED_GLU_I8MM |
                    KONT_SUBSTRATE_CAP_Q6K_I8MM |
                    KONT_SUBSTRATE_CAP_MIXED_LAYER_GRAPH |
                    KONT_SUBSTRATE_CAP_RMSNORM_Q8_FUSED |
                    KONT_SUBSTRATE_CAP_STREAM_SPARSE_LMHEAD |
                    KONT_SUBSTRATE_CAP_GDN_CHUNKED_WY |
                    KONT_SUBSTRATE_CAP_GDN_PREFIX_COMMIT |
                    KONT_SUBSTRATE_CAP_EMMU_SUPER32_ATTN |
                    KONT_SUBSTRATE_CAP_EMMU_STRAT_GDN_WY |
                    KONT_SUBSTRATE_CAP_EMMU_BATCHED_SUPER32 |
                    KONT_SUBSTRATE_CAP_EMMU_NEON_STRAT_CODEC |
                    KONT_SUBSTRATE_CAP_EMMU_FUSED_PIPELINE |
                    KONT_SUBSTRATE_CAP_EMMU_FP16_KV_2D |
                    KONT_SUBSTRATE_CAP_EMMU_INT8_I8MM_KV |
                    KONT_SUBSTRATE_CAP_EMMU_MIXED_KV_1024X |
                KONT_SUBSTRATE_CAP_EMMU_TIER_MIGRATE_OVERLAP |
                KONT_SUBSTRATE_CAP_EMMU_MERKLE_HYBRID |
                KONT_SUBSTRATE_CAP_EMMU_SPEC_TREE_I8MM_GDN |
                KONT_SUBSTRATE_CAP_EMMU_METAL_ASYNC_FFN;
    }
#else
#if defined(__ARM_FEATURE_DOTPROD)
    isa_mask |= KONT_SUBSTRATE_CAP_ARM_SDOT;
#endif
#if defined(__ARM_FEATURE_MATMUL_INT8)
    isa_mask |= KONT_SUBSTRATE_CAP_ARM_I8MM |
                KONT_SUBSTRATE_CAP_Q4K_I8MM |
                KONT_SUBSTRATE_CAP_FUSED_GLU_I8MM |
                KONT_SUBSTRATE_CAP_Q6K_I8MM |
                KONT_SUBSTRATE_CAP_MIXED_LAYER_GRAPH |
                KONT_SUBSTRATE_CAP_RMSNORM_Q8_FUSED |
                KONT_SUBSTRATE_CAP_STREAM_SPARSE_LMHEAD |
                KONT_SUBSTRATE_CAP_GDN_CHUNKED_WY |
                KONT_SUBSTRATE_CAP_GDN_PREFIX_COMMIT |
                KONT_SUBSTRATE_CAP_EMMU_SUPER32_ATTN |
                KONT_SUBSTRATE_CAP_EMMU_STRAT_GDN_WY |
                KONT_SUBSTRATE_CAP_EMMU_BATCHED_SUPER32 |
                KONT_SUBSTRATE_CAP_EMMU_NEON_STRAT_CODEC |
                KONT_SUBSTRATE_CAP_EMMU_FUSED_PIPELINE |
                KONT_SUBSTRATE_CAP_EMMU_FP16_KV_2D |
                KONT_SUBSTRATE_CAP_EMMU_INT8_I8MM_KV |
                KONT_SUBSTRATE_CAP_EMMU_MIXED_KV_1024X |
                KONT_SUBSTRATE_CAP_EMMU_TIER_MIGRATE_OVERLAP |
                KONT_SUBSTRATE_CAP_EMMU_MERKLE_HYBRID |
                KONT_SUBSTRATE_CAP_EMMU_SPEC_TREE_I8MM_GDN |
                KONT_SUBSTRATE_CAP_EMMU_METAL_ASYNC_FFN;
#endif
#endif
#endif
    g_substrate_isa_mask = isa_mask;
}

void kont_substrate_framework_query_caps(kont_substrate_framework_caps_t *out) {
    if (!out) return;
    memset(out, 0, sizeof(*out));
    pthread_once(&g_substrate_isa_once, kont_substrate_probe_isa_once);
    const uint32_t isa_mask = g_substrate_isa_mask;

    uint32_t pool_thr = kont_cpu_pool_thread_count();
    if (pool_thr < 1u) pool_thr = 1u;

    out->magic             = KONT_SUBSTRATE_FW_MAGIC;
    out->abi_version       = KONT_SUBSTRATE_FW_ABI_VERSION;
    out->role_mask         = KONT_SUBSTRATE_ROLE_ALLOWED_MASK;
    out->policy_bits       = KONT_SUBSTRATE_POLICY_NONE;
    out->isa_caps_mask     = isa_mask;
    out->pool_threads      = pool_thr;
    out->k_tile_blks       = KONT_GEMM_4B4R_K_TILE_BLKS;
    out->r_panel_rows      = KONT_GEMM_4B4R_R_PANEL;
    out->deltanet_col_tile = 16u;
    out->reserved          = 0u;
    out->digest_fnv64      = kont_substrate_fw_caps_digest(out);
}

int32_t kont_substrate_framework_pack_caps_u64(uint64_t *out6) {
    if (!out6) return 0;
    kont_substrate_framework_caps_t c;
    kont_substrate_framework_query_caps(&c);
    if (!kont_substrate_fw_caps_valid(&c)) return 0;
    out6[0] = (uint64_t)c.magic             | ((uint64_t)c.abi_version << 32);
    out6[1] = (uint64_t)c.role_mask         | ((uint64_t)c.policy_bits << 32);
    out6[2] = (uint64_t)c.isa_caps_mask     | ((uint64_t)c.pool_threads << 32);
    out6[3] = (uint64_t)c.k_tile_blks       | ((uint64_t)c.r_panel_rows << 32);
    out6[4] = (uint64_t)c.deltanet_col_tile | ((uint64_t)c.reserved << 32);
    out6[5] = c.digest_fnv64;
    return 1;
}
