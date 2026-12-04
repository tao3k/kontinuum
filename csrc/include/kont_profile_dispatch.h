/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Model-Blind Flat Kernel Dispatch Policy Table & SSM Budget Guard ABI
 * (`csrc/include/kont_profile_dispatch.h`):
 *   Single stable C11 wire contract lowered from Kontinuum's Scheme POO
 *   Kernel & Runtime Profiles (`profiles/inference-profiles/runtime-core.ss`).
 *
 *   Mirrors `dev/proofs/lean/ProfileDrivenModelKernelFramework.lean` Theorems 2, 4, 6:
 *     - Fail-closed `Audit0ULP` custody (`enforce_0ulp => rule.audit_0ulp_ok == 1`).
 *     - Strict hardware SRAM ceiling (`rule.sram_bytes <= tbl->max_sram_bytes`).
 *     - Overflow-free SSM speculative ring row budget (`rows * slot_bytes <= budget`).
 *     - Canonical non-zero FNV-64 tamper-evident table digest verification.
 */

#ifndef KONT_PROFILE_DISPATCH_H
#define KONT_PROFILE_DISPATCH_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_KDT_MAGIC          0x4B4B4454u /* "KKDT" */
#define KONT_KDT_VERSION        1u
#define KONT_KDT_MAX_RULES      256u
#define KONT_KDT_WORDS_PER_RULE 8u

/* Canonical operator kinds in flat Kernel Dispatch Policy Tables. */
typedef enum {
    KONT_KOP_ANY          = 0u,
    KONT_KOP_LINEAR       = 1u,
    KONT_KOP_FUSED_SWIGLU = 2u,
    KONT_KOP_DELTANET_SSM = 3u,
    KONT_KOP_CONV1D_SSM   = 4u,
    KONT_KOP_SSM_AB_PROJ  = 5u,
    KONT_KOP_FLASH_GQA    = 6u,
    KONT_KOP_LINEAGE_GQA  = 7u,
    KONT_KOP_FUSED_MULTI  = 8u
} kont_kernel_op_kind_t;

/* Canonical weight dtype codes in flat Kernel Dispatch Policy Tables. */
typedef enum {
    KONT_KDTYPE_ANY   = 0u,
    KONT_KDTYPE_Q2T   = 1u,
    KONT_KDTYPE_PTQ1  = 2u,
    KONT_KDTYPE_Q4_0  = 3u,
    KONT_KDTYPE_FP8   = 4u,
    KONT_KDTYPE_MXFP4 = 5u
} kont_kernel_dtype_kind_t;

/* Execution regime filter codes. */
typedef enum {
    KONT_KREGIME_ANY   = 0u,
    KONT_KREGIME_FAST  = 1u,
    KONT_KREGIME_AUDIT = 2u
} kont_kernel_regime_kind_t;

/* Canonical certified kernel slot IDs (matching `runtime-core.ss`). */
typedef enum {
    KONT_KSLOT_GENESIS_0ULP         = 0u,
    KONT_KSLOT_M_Q2T_SWIGLU_BM8     = 101u,
    KONT_KSLOT_M_Q2T_SWIGLU_BM4     = 102u,
    KONT_KSLOT_M_Q2T_SWIGLU_B1      = 103u,
    KONT_KSLOT_M_Q2T_SWIGLU_0ULP_B8 = 104u,
    KONT_KSLOT_M_Q2T_SWIGLU_0ULP_B4 = 105u,
    KONT_KSLOT_M_Q2T_GEMM_BM4       = 106u,
    KONT_KSLOT_M_Q2T_AMX_DIRA       = 107u,
    KONT_KSLOT_M_Q2T_GEMM_0ULP_B4   = 108u,
    /* Stage X-3 (ADR-0061) Raw PTQ1_0 (1.75 bpw) + Full 27B POO Dispatch Slots: */
    KONT_KSLOT_M_PTQ1_GEMM_BM4        = 109u,
    KONT_KSLOT_M_PTQ1_GEMM_BM8        = 110u,
    KONT_KSLOT_M_PTQ1_SWIGLU_BM4      = 111u,
    KONT_KSLOT_M_PTQ1_SWIGLU_BM8      = 112u,
    KONT_KSLOT_M_PTQ1_AMX_SWIGLU_64X32 = 113u,
    KONT_KSLOT_M_PTQ1_AMX_GEMM_64X64  = 114u,
    KONT_KSLOT_M_Q2T_AMX_SWIGLU_64X32 = 115u,
    KONT_KSLOT_M_DELTANET_CHUNK16_AMX = 116u,
    KONT_KSLOT_M_CONV1D_PAR_0ULP      = 117u,
    KONT_KSLOT_M_SSM_AB_AMX32         = 118u,
    KONT_KSLOT_M_SSM_AB_BM8_0ULP      = 119u,
    KONT_KSLOT_M_FLASH_GQA_FA2_D256   = 120u,
    KONT_KSLOT_M_FLASH_GQA_COW4_D256  = 121u,
    KONT_KSLOT_M_LINEAGE_SUPER32_D256 = 122u,
    KONT_KSLOT_M_LINEAGE_LIN4_D256    = 123u,
    /* Stage XV-2 (ADR-0065) Raw PTQ1_0 Audit0ULP Fusion & Full KDT Convergence Slots: */
    KONT_KSLOT_M_PTQ1_GEMM_0ULP_B1    = 124u,
    KONT_KSLOT_M_PTQ1_GEMM_0ULP_B4    = 125u,
    KONT_KSLOT_M_PTQ1_GEMM_0ULP_B8    = 126u,
    KONT_KSLOT_M_PTQ1_SWIGLU_0ULP_B1  = 127u,
    KONT_KSLOT_M_PTQ1_SWIGLU_0ULP_B4  = 128u,
    KONT_KSLOT_M_PTQ1_SWIGLU_0ULP_B8  = 129u,
    KONT_KSLOT_M_PTQ1_MULTI_0ULP_B1   = 130u,
    KONT_KSLOT_M_PTQ1_MULTI_0ULP_B4   = 131u,
    KONT_KSLOT_M_PTQ1_MULTI_0ULP_B8   = 132u,
    KONT_KSLOT_M_Q2T_AMX_16X16        = 133u,
    KONT_KSLOT_M_Q2T_AMX_64X64        = 134u,
    KONT_KSLOT_M_FUSED_QKV_EXT        = 135u,
    /* Stage XVII-4: Raw PTQ1_0 Single-Weight-Sweep (8*MT)x32 Direct-A AMX KDT Slots: */
    KONT_KSLOT_M_PTQ1_AMX_GEMM_8X32    = 136u,
    KONT_KSLOT_M_PTQ1_AMX_GEMM_16X32   = 137u,
    KONT_KSLOT_M_PTQ1_AMX_GEMM_24X32   = 138u,
    KONT_KSLOT_M_PTQ1_AMX_SWIGLU_8X32  = 139u,
    KONT_KSLOT_M_PTQ1_AMX_SWIGLU_16X32 = 140u,
    KONT_KSLOT_M_PTQ1_AMX_SWIGLU_24X32 = 141u,
    /* Stage XVIII-1 (ADR-0069): 2x-Occupancy CLUT + Staged-sA Raw PTQ1_0 AMX KDT Slots (slot 142 retired): */
    KONT_KSLOT_M_PTQ1_AMX_GEMM_16X32_CLUT   = 143u,
    KONT_KSLOT_M_PTQ1_AMX_GEMM_32X32_CLUT   = 144u,
    KONT_KSLOT_M_PTQ1_AMX_SWIGLU_16X32_CLUT = 145u,
    KONT_KSLOT_M_PTQ1_AMX_SWIGLU_32X32_CLUT = 146u,
    /* Stage XX/XXII (ADR-0072): K64-Split Pre-Transposed Fused-F32 TG-LUT AMX KDT Slots (2x occ, 0 f32->f16): */
    KONT_KSLOT_M_PTQ1_AMX_GEMM_8X64_K64     = 147u,
    KONT_KSLOT_M_PTQ1_AMX_GEMM_16X64_K64    = 148u,
    KONT_KSLOT_M_PTQ1_AMX_GEMM_32X64_K64    = 149u,
    KONT_KSLOT_M_PTQ1_AMX_SWIGLU_32X64_K64  = 150u,
    KONT_KSLOT_M_PTQ1_AMX_SWIGLU_16X64_K64  = 151u,
    KONT_KSLOT_M_PTQ1_AMX_MULTI3_8X64_K64   = 152u,
    KONT_KSLOT_CU_Q2T_GEMM_BM8      = 201u,
    KONT_KSLOT_CU_Q2T_GEMM_BM8_0ULP = 202u,
    KONT_KSLOT_CU_Q2T_SWIGLU_BM8    = 203u,
    KONT_KSLOT_CU_Q2T_SWIGLU_0ULP   = 204u,
    KONT_KSLOT_CU_EXT_LINEAR_PROV   = 205u,
    KONT_KSLOT_CU_PTQ1_ALG_0ULP     = 206u,
    KONT_KSLOT_CU_EXT_ATTN_PROV     = 207u,
    KONT_KSLOT_CU_FLASH_GQA_SPLIT8  = 208u,
    KONT_KSLOT_CU_LINEAGE_GQA_0ULP  = 209u,
    KONT_KSLOT_CU_SSM_GDN_Q8_FAST   = 210u,
    KONT_KSLOT_CU_SSM_GDN_F16_FAST  = 211u,
    KONT_KSLOT_CU_SSM_GDN_F32_0ULP  = 212u,
    /* Stage XIX-2 (ADR-0070): CUDA Ampere/Hopper Raw PTQ1_0 16x32 & 32x32 CLUT Tensor-Core KDT Slots */
    KONT_KSLOT_CU_PTQ1_TC_GEMM_16X32 = 213u,
    KONT_KSLOT_CU_PTQ1_TC_GEMM_32X32 = 214u,
    KONT_KSLOT_CPU_SIMD_4BX4N_0ULP  = 301u
} kont_kernel_slot_id_t;

/* 32-byte wire-exact flat dispatch rule (8 x uint32_t words for zero-copy FFI):
 *   w0 = op_kind | (weight_dtype << 16)
 *   w1 = regime  | (audit_0ulp_ok << 8)
 *   w2 = min_b
 *   w3 = max_b
 *   w4 = min_n
 *   w5 = max_n
 *   w6 = sram_bytes
 *   w7 = kernel_slot_id */
typedef struct {
    uint16_t op_kind;
    uint16_t weight_dtype;
    uint8_t  regime;
    uint8_t  audit_0ulp_ok;
    uint16_t _pad;
    uint32_t min_b;
    uint32_t max_b;
    uint32_t min_n;
    uint32_t max_n;
    uint32_t sram_bytes;
    uint32_t kernel_slot_id;
} kont_kernel_dispatch_rule_t;

typedef struct {
    uint32_t                    magic;
    uint32_t                    version;
    uint32_t                    rule_count;
    uint32_t                    max_sram_bytes;
    uint32_t                    generation;
    uint8_t                     require_0ulp;
    uint8_t                     _pad[3];
    uint64_t                    digest_fnv64;
    kont_kernel_dispatch_rule_t rules[KONT_KDT_MAX_RULES];
} kont_kernel_dispatch_table_t;

/* Canonical FNV-64 digest matching Scheme `kernel-dispatch-table-digest-fnv64` bit-for-bit. */
uint64_t kont_kernel_dispatch_digest_fnv64(const kont_kernel_dispatch_table_t *tbl);

/* Fail-closed validator: returns 1 iff valid, 0 on any violation. */
int32_t kont_kernel_dispatch_validate(const kont_kernel_dispatch_table_t *tbl,
                                      uint8_t require_0ulp);

/* Deterministic first-match lookup mirroring Lean `selectKernelRule`.
 * Always respects `max_sram_bytes` and `enforce_0ulp = (require_0ulp || tbl->require_0ulp)`. */
uint32_t kont_kernel_dispatch_select(const kont_kernel_dispatch_table_t *tbl,
                                     uint16_t op_kind,
                                     uint16_t weight_dtype,
                                     uint8_t  regime,
                                     uint32_t B,
                                     uint32_t N,
                                     uint8_t  require_0ulp,
                                     uint32_t fallback_slot_id);

/* Overflow-free SSM speculative ring row budget (Lean Thm 4):
 * returns floor((ring_budget_mib * 1 MiB) / ssm_slot_bytes), or 0 on invalid inputs. */
uint32_t kont_ssm_ring_max_rows_checked(uint32_t ring_budget_mib, uint32_t ssm_slot_bytes);

/* Process-wide lock-free double-buffered install / lookup for backend hot loops. */
int32_t  kont_kernel_dispatch_install_u32(const uint32_t *words,
                                          uint32_t rule_count,
                                          uint32_t max_sram_bytes,
                                          uint8_t  require_0ulp,
                                          uint32_t generation,
                                          uint64_t expected_digest);
uint32_t kont_kernel_dispatch_active_select(uint16_t op_kind,
                                            uint16_t weight_dtype,
                                            uint8_t  regime,
                                            uint32_t B,
                                            uint32_t N,
                                            uint8_t  require_0ulp,
                                            uint32_t fallback_slot_id);
uint64_t kont_kernel_dispatch_active_digest(void);
uint32_t kont_kernel_dispatch_active_generation(void);
uint32_t kont_kernel_dispatch_active_rule_count(void);
void     kont_kernel_dispatch_reset(void);

#ifdef __cplusplus
}
#endif

#endif /* KONT_PROFILE_DISPATCH_H */
