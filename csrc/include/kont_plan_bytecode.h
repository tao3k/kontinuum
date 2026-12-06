/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Unbounded Scheme-Compiled Execution Plan Bytecode ABI (`kont_plan_bytecode.h`).
 *
 * Implements Route 2 Level 1 of `composable-continuation-program-and-plan-ir.org`
 * and mirrors `dev/proofs/lean/ComposableContinuationProgramAndPlanIr.lean`
 * (`PlanOp`, `planAudit0UlpAdmissible`, `opScratchNonAliasing`) bit-for-bit:
 *   - Replaces fixed 32-bit flag exhaustion with an unbounded flat instruction
 *     stream (`kont_plan_op_t[]`, up to `KONT_PLAN_MAX_OPS = 4096`).
 *   - Supports both compact per-layer programs (`layer_idx == KONT_PLAN_LAYER_PER_ITER`)
 *     and full heterogeneous unrolled multi-layer programs (e.g. 64-layer Qwen3.5
 *     3:1 Hybrid-SSM + GQA with explicit per-layer op sequences).
 *   - Enforces fail-closed per-op `Audit0ULP` custody (including Layer-4 external
 *     linear/attention providers), static scratch-slot non-aliasing coloring, and
 *     canonical FNV-64 digest integrity in pure C11 (verified by CBMC #40).
 */

#ifndef KONT_PLAN_BYTECODE_H
#define KONT_PLAN_BYTECODE_H

#include "kont_model_spec.h"
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_PLAN_MAGIC            0x4B504C4Eu /* "KPLN" */
#define KONT_PLAN_VERSION          1u
#define KONT_PLAN_MAX_OPS          4096u
#define KONT_PLAN_LAYER_PER_ITER   0xFFFFu
#define KONT_PLAN_WORDS_PER_OP     4u

/* Logical scratch buffer slots colored statically by Scheme (`compiler/graph-ir/plan-bytecode.ss`). */
typedef enum {
    KONT_SCRATCH_X        = 0,
    KONT_SCRATCH_XB       = 1,
    KONT_SCRATCH_XB2      = 2,
    KONT_SCRATCH_Q        = 3,
    KONT_SCRATCH_K        = 4,
    KONT_SCRATCH_V        = 5,
    KONT_SCRATCH_HB       = 6,
    KONT_SCRATCH_HB2      = 7,
    KONT_SCRATCH_X_ROT    = 8,
    KONT_SCRATCH_SSM_O    = 9,
    KONT_SCRATCH_KV_CACHE = 10,
    KONT_SCRATCH_COUNT    = 11,
    KONT_SCRATCH_NONE     = 255
} kont_plan_scratch_slot_t;

/* Flat execution plan opcodes (primitive dispatch table across CPU, Metal, CUDA). */
typedef enum {
    KONT_PLAN_OP_RMSNORM_ATT            = 0,
    KONT_PLAN_OP_QKV_PROJ               = 1,
    KONT_PLAN_OP_QK_NORM                = 2,
    KONT_PLAN_OP_ROPE_SCATTER           = 3,
    KONT_PLAN_OP_GQA_ATTN               = 4,
    KONT_PLAN_OP_MLA_LATENT_PROJ        = 5,
    KONT_PLAN_OP_MLA_DENSE_ATTN         = 6,
    KONT_PLAN_OP_MLA_SPARSE_DSA         = 7,
    KONT_PLAN_OP_O_PROJ                 = 8,
    KONT_PLAN_OP_RESIDUAL_RMS_FFN       = 9,
    KONT_PLAN_OP_DENSE_SWIGLU_FFN       = 10,
    KONT_PLAN_OP_SPARSE_MOE_FFN         = 11,
    KONT_PLAN_OP_RESIDUAL_ADD           = 12,
    KONT_PLAN_OP_SSM_DELTANET           = 13,
    KONT_PLAN_OP_RESIDUAL_RMS_NEXT      = 14,
    KONT_PLAN_OP_FWHT_ROTATE            = 15,
    KONT_PLAN_OP_RMSNORM_FWHT_FUSED     = 16,
    KONT_PLAN_OP_RESIDUAL_RMS_FWHT_NEXT = 17,
    KONT_PLAN_OP_EXT_PROVIDER_LINEAR    = 18,
    KONT_PLAN_OP_EXT_PROVIDER_ATTN      = 19,
    KONT_PLAN_OP_LOOP_WORKSPACE_ENTER   = 20,
    KONT_PLAN_OP_LOOP_CROSS_PASS_MIX    = 21,
    KONT_PLAN_OP_LOOP_ANCHOR_SAVE       = 22, /* param0: 0=X->anchor, 1=X->m_prev, 2=m_prev->s_ref */
    KONT_PLAN_OP_LOOP_CD_HIDDEN         = 23, /* LoopCD-Hidden(omega, rms_match) on X & s_ref */
    /* Model-blind Hyper-Connections, PLE, QSA & Super-CB fusion opcodes */
    KONT_PLAN_OP_HC_PRE_MIX             = 24, /* param0: 0=attn_hc, 1=mlp_hc, 2=final_hc */
    KONT_PLAN_OP_HC_POST_INJECT         = 25, /* param0: 0=attn, 1=mlp */
    KONT_PLAN_OP_PLE_GATHER_PROJ        = 26, /* N-gram PLE gather + proj + 4-stream inject */
    KONT_PLAN_OP_QSA_PREP_INDEX         = 27, /* QSA Q/K/V/Index-QK + norm + M-RoPE + index select */
    KONT_PLAN_OP_QSA_SPARSE_ATTN        = 28, /* QSA sparse GQA attention + sigmoid gate + o_proj */
    KONT_PLAN_OP_GDN_MOE_SUPER_RUN      = 29, /* param0: consecutive GDN+MoE layer run length */
    KONT_PLAN_OP_QSA_POST_MOE_FUSED     = 30, /* Fused QSA sparse_attn + o_proj + HC post + MoE + HC post */
    /* IDWR (Inline Decision-Wave Router, REQ-IDWR-1): unpositioned option-set
     * bidirectional interactor + shared permutation-equivariant decision head
     * (0 B persistent KV, <= 128 B off-heap result writeback). */
    KONT_PLAN_OP_SET_INTERACT_DECIDE    = 31,
    KONT_PLAN_OP_COUNT                  = 32
} kont_plan_opcode_t;

/* Per-instruction custody & fusion flags (bitmask in `kont_plan_op_t.flags`). */
#define KONT_PLAN_OP_FLAG_AUDIT_0ULP_OK   (1u << 0) /* Certified 0-ULP batch-invariant op */
#define KONT_PLAN_OP_FLAG_ALLOW_INPLACE   (1u << 1) /* Explicit in-place accumulation (e.g. QK-Norm, X+=XB2) */
#define KONT_PLAN_OP_FLAG_FUSED_NEXT_RMS  (1u << 2) /* Fused post-FFN residual + next-layer RMSNorm */
#define KONT_PLAN_OP_FLAG_USE_EXT_PROV    (1u << 3) /* Dispatches through Layer-4 External Provider ABI */
#define KONT_PLAN_OP_FLAG_KNOWN_MASK      0x0Fu

/* Single 16-byte instruction in flat Scheme-compiled `Plan Bytecode`.
 * Exact wire encoding (4 x uint32_t little-endian words for zero-copy FFI):
 *   word0 = (uint32_t)opcode | ((uint32_t)src_slot_a << 16) | ((uint32_t)src_slot_b << 24)
 *   word1 = (uint32_t)dst_slot | ((uint32_t)flags << 8) | ((uint32_t)layer_idx << 16)
 *   word2 = param0
 *   word3 = param1 */
typedef struct {
    uint16_t opcode;
    uint8_t  src_slot_a;
    uint8_t  src_slot_b;
    uint8_t  dst_slot;
    uint8_t  flags;
    uint16_t layer_idx;
    uint32_t param0;
    uint32_t param1;
} kont_plan_op_t;

typedef struct {
    uint32_t        magic;
    uint32_t        version;
    uint32_t        op_count;
    uint32_t        n_layers;
    uint32_t        regime;           /* 0=decode, 1=prefill, 2=mixed */
    uint32_t        generation;
    uint8_t         require_0ulp;
    uint8_t         scheme_owned;
    uint8_t         unrolled_layers;  /* 1 iff ops carry explicit per-layer `layer_idx < n_layers` */
    uint8_t         _pad;
    uint32_t        ext_provider_ops; /* Count of ops targeting Layer-4 External Providers */
    uint32_t        fused_saved_ops;  /* Telemetry: ops eliminated by Scheme fusion passes */
    uint64_t        plan_digest_fnv64;
    kont_plan_op_t *ops;
} kont_plan_program_t;

/* Canonical FNV-64 digest over program header + full flat op stream. */
uint64_t kont_plan_program_digest_fnv64(const kont_plan_program_t *prog);

/* Fail-closed C11 validator mirroring Lean `planAudit0UlpAdmissible` & `opScratchNonAliasing`.
 * Returns 1 iff valid, 0 on any violation (bad magic/version, unknown opcode/flag,
 * out-of-range scratch slot or layer_idx, Audit0ULP downgrade, scratch aliasing, or digest mismatch). */
int32_t kont_plan_program_validate(const kont_plan_program_t *prog, uint8_t require_0ulp);

/* Unpack a flat Scheme `u32vector` (`4 * op_count` words) into an owned validated program.
 * Returns NULL fail-closed on any validation error. */
kont_plan_program_t *kont_plan_program_create_from_u32(
    const uint32_t *words,
    uint32_t op_count,
    uint32_t n_layers,
    uint32_t regime,
    uint32_t generation,
    uint8_t  require_0ulp,
    uint8_t  scheme_owned,
    uint32_t fused_saved_ops,
    uint64_t expected_digest);

/* Deep-copy an owned program (used during atomic plan hot-swap / preservation). */
kont_plan_program_t *kont_plan_program_clone(const kont_plan_program_t *src);

void kont_plan_program_destroy(kont_plan_program_t *prog);

/* Map `kont_plan_opcode_t` onto canonical `kont_graph_op_kind_t` (or -1 if extended/meta op). */
int32_t kont_plan_opcode_to_graph_op(uint16_t opcode);

/* Extract the contiguous slice of ops for physical layer `layer_idx` (works uniformly for
 * both compact per-layer plans and full unrolled multi-layer plans). Returns op count. */
uint32_t kont_plan_program_layer_ops(const kont_plan_program_t *prog,
                                     uint32_t layer_idx,
                                     const kont_plan_op_t **out_ops);

/* Unified Backend-Agnostic Plan Bytecode VM (`kont_plan_vm_exec`, P3):
 *   Single shared interpreter loop driving CPU, Apple Metal (GQA, MLA-MoE, Hybrid-SSM),
 *   and NVIDIA CUDA forward execution over validated Scheme-compiled `kont_plan_program_t`
 *   programs (or default `fallback_ops` when no custom plan is installed).
 *   Enforces fail-closed per-op `Audit0ULP` custody & opcode bounds right before dispatch. */
#define KONT_PLAN_VM_ERR        0
#define KONT_PLAN_VM_CONT       1
#define KONT_PLAN_VM_LAYER_DONE 2
#define KONT_PLAN_VM_STOP       3

typedef struct {
    uint64_t ops_dispatched;
    uint64_t fused_ops_dispatched;
    uint32_t layers_executed;
    uint32_t _pad;
} kont_plan_vm_stats_t;

typedef int32_t (*kont_plan_vm_op_fn)(void *ctx,
                                      uint32_t layer_idx,
                                      const kont_plan_op_t *plan_op,
                                      int32_t graph_op,
                                      int32_t is_last_layer);

int32_t kont_plan_vm_exec_range(const kont_plan_program_t *prog,
                                const int32_t *fallback_graph_ops,
                                uint32_t fallback_op_count,
                                uint32_t layer_start,
                                uint32_t layer_end,
                                uint32_t total_layers,
                                uint8_t require_0ulp,
                                kont_plan_vm_op_fn exec_op,
                                void *ctx,
                                kont_plan_vm_stats_t *stats_out);

int32_t kont_plan_vm_exec(const kont_plan_program_t *prog,
                          const int32_t *fallback_graph_ops,
                          uint32_t fallback_op_count,
                          uint32_t n_layers,
                          uint8_t require_0ulp,
                          kont_plan_vm_op_fn exec_op,
                          void *ctx,
                          kont_plan_vm_stats_t *stats_out);

/* Stage XV-3 (ADR-0065): Unified Backend-Agnostic Looped Recurrent-Depth Plan VM.
 * Drives Prelude / Hot Core [core_start..core_end) x T / Rolling Coda [core_end..n_layers)
 * and all 4 stateless Looped opcodes (LOOP_ANCHOR_SAVE, LOOP_WORKSPACE_ENTER,
 * LOOP_CROSS_PASS_MIX, LOOP_CD_HIDDEN) with semantic 3-stage layer slicing and
 * 0-ULP Prelude+Core0 skip across Metal, CPU, and CUDA. */
typedef struct {
    uint32_t core_start;
    uint32_t core_end;
    uint32_t active_passes;
    uint32_t max_passes;
    uint32_t coda_lora_layers;
    uint8_t  loop_cd_enabled;
    uint8_t  loop_cd_ref_first;
    uint8_t  stage_mode; /* 0=full, 1=capture_core0, 2=resume_core1, 3=capture_core0_only */
    uint8_t  _pad;
} kont_plan_loop_desc_t;

typedef struct {
    uint32_t phys_layer;
    uint32_t cache_slot;
    int32_t  lora_mode;      /* -1=none, 0=core_lora, 1=coda_lora */
    uint32_t lora_idx;
    int32_t  lora_pass_idx;  /* pass-1 for core_lora, else -1 */
    int32_t  fused_rms_prev; /* 1 iff prev layer fused this layer's rms_att */
    int32_t  has_next_rms;   /* 1 iff this layer may fuse next_rms_layer's rms_att */
    uint32_t next_rms_layer;
    int32_t  is_final_exec;  /* 1 iff final executed layer of the whole model */
} kont_plan_loop_step_t;

typedef int32_t (*kont_plan_vm_loop_op_fn)(void *ctx,
                                           const kont_plan_loop_step_t *step,
                                           const kont_plan_op_t *plan_op,
                                           int32_t graph_op);

int32_t kont_plan_vm_exec_looped_range(const kont_plan_program_t *prog,
                                       const int32_t *fallback_graph_ops,
                                       uint32_t fallback_op_count,
                                       const kont_plan_loop_desc_t *loop,
                                       uint32_t layer_start,
                                       uint32_t layer_end,
                                       uint32_t total_layers,
                                       uint8_t require_0ulp,
                                       kont_plan_vm_loop_op_fn exec_op,
                                       void *ctx,
                                       kont_plan_vm_stats_t *stats_out);

/* Unified Cross-Backend ModelSpec Plan-VM Dispatch (CPU, Metal, CUDA):
 * Eliminates per-backend enum->int32 fallback-op conversion and stats boilerplate. */
int32_t kont_plan_vm_exec_spec_range(const kont_plan_program_t *prog,
                                     const kont_graph_op_kind_t *fallback_spec_ops,
                                     uint32_t fallback_op_count,
                                     uint32_t layer_start,
                                     uint32_t layer_end,
                                     uint32_t total_layers,
                                     uint8_t require_0ulp,
                                     kont_plan_vm_op_fn exec_op,
                                     void *ctx,
                                     uint64_t *eng_dispatch_acc,
                                     uint64_t *bc_dispatch_acc);

int32_t kont_plan_vm_exec_spec_looped_range(const kont_plan_program_t *prog,
                                            const kont_graph_op_kind_t *fallback_spec_ops,
                                            uint32_t fallback_op_count,
                                            const kont_plan_loop_desc_t *loop,
                                            uint32_t layer_start,
                                            uint32_t layer_end,
                                            uint32_t total_layers,
                                            uint8_t require_0ulp,
                                            kont_plan_vm_loop_op_fn exec_op,
                                            void *ctx,
                                            uint64_t *eng_dispatch_acc,
                                            uint64_t *bc_dispatch_acc);

/* Native C11 self-test verifying unbounded >32-op plans, fail-closed Audit0ULP custody,
 * static scratch non-aliasing, digest tamper rejection, unrolled layer slicing, and VM exec. */
int32_t kont_plan_bytecode_self_test(void);

#ifdef __cplusplus
}
#endif

#endif /* KONT_PLAN_BYTECODE_H */
