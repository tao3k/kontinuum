/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Pluggable Compute Backend Vtable, Deterministic 6-Tuple Kernel Registry,
 * Refcounted Execution Plans, and Backend-Isolated Execution Tickets (ADR-0006).
 *
 * Formally specified by `dev/proofs/quint/engine-plugin-dispatch/` and
 * Lean 4 Theorems 15-16 (`dev/proofs/lean/ContinuationKV.lean`).
 */

#ifndef KONT_BACKEND_H
#define KONT_BACKEND_H

#include "kont_dag_desc.h"
#include "kont_plan_bytecode.h"
#include "kont_tensor.h"

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct kont_arena     kont_arena_t;
typedef struct kont_batch_ctx kont_batch_ctx_t;
typedef struct kont_engine    kont_engine_t;

typedef enum {
    KONT_BACKEND_AUTO   = -1,
    KONT_BACKEND_CPU    = 0,
    KONT_BACKEND_METAL  = 1,
    KONT_BACKEND_CUDA   = 2,
    KONT_BACKEND_ROCM   = 3,
    KONT_BACKEND_VULKAN = 4,
    KONT_BACKEND_ASCEND = 5,
    KONT_BACKEND_COUNT  = 6
} kont_backend_id_t;

typedef enum {
    KONT_DEVICE_CLASS_CPU          = 0,
    KONT_DEVICE_CLASS_DISCRETE_GPU = 1,
    KONT_DEVICE_CLASS_UNIFIED_GPU  = 2,
    KONT_DEVICE_CLASS_NPU          = 3
} kont_device_class_t;

typedef enum {
    KONT_OS_LINUX  = 1u << 0, /* Primary production server OS (CPU/CUDA/Ascend/ROCm/Vulkan) */
    KONT_OS_DARWIN = 1u << 1, /* Local Apple Silicon dev/edge OS (CPU/Metal) */
    KONT_OS_POSIX  = (1u << 0) | (1u << 1)
} kont_os_mask_t;

typedef struct kont_backend_descriptor {
    kont_backend_id_t   backend_id;
    const char         *name;
    const char         *vendor;
    const char         *runtime_api;
    kont_device_class_t device_class;
    uint32_t            supported_os_mask;
    uint8_t             supports_vmm;
    uint8_t             supports_0ulp_contract;
} kont_backend_descriptor_t;

typedef enum {
    KONT_OP_EMBED         = 0,
    KONT_OP_RMSNORM       = 1,
    KONT_OP_RESIDUAL_RMS  = 2,
    KONT_OP_GEMM          = 3,
    KONT_OP_ROPE_SCATTER  = 4,
    KONT_OP_ATTN          = 5,
    KONT_OP_SWIGLU        = 6,
    KONT_OP_LM_HEAD       = 7,
    KONT_OP_BITSET_ARGMAX = 8,
    KONT_OP_COUNT         = 9
} kont_op_kind_t;

typedef enum {
    KONT_REGIME_DECODE  = 0,
    KONT_REGIME_PREFILL = 1,
    KONT_REGIME_MIXED   = 2
} kont_exec_regime_t;

/* 6-tuple deterministic kernel lookup key (Lean Theorem 15). */
typedef struct kont_kernel_key {
    kont_backend_id_t backend_id;
    kont_op_kind_t    op_kind;
    kont_dtype_t      weight_dtype;
    kont_dtype_t      act_dtype;
    kont_dtype_t      kv_dtype;
    uint8_t           require_0ulp;
} kont_kernel_key_t;

typedef struct kont_kernel_entry {
    kont_kernel_key_t key;
    const char       *kernel_name;
    uint8_t           det_0ulp_certified;
    uint8_t           min_batch;
    uint8_t           max_batch; /* 0 = unbounded */
    uint8_t           priority;
    void             *impl_handle;
} kont_kernel_entry_t;

/* Refcounted compiled execution plan (hot-swappable under in-flight tickets,
 * Lean Theorem 16 & Quint `invNoPlanUseAfterDestroy`). */
typedef struct kont_exec_plan {
    uint64_t           plan_id;
    kont_backend_id_t  backend_id;
    uint32_t           state_kind;
    kont_dtype_t       weight_dtype;
    kont_exec_regime_t regime;
    uint8_t            require_0ulp;
    uint32_t           _reserved;
    kont_dag_desc_t      dag;               /* Scheme-lowered immutable Compute DAG descriptor */
    kont_plan_program_t *plan_bytecode;     /* Optional Scheme-compiled unbounded Plan Bytecode */
    void                *backend_data;
    void             (*destroy_backend_data)(void *data);
    void              *_refcount_storage; /* opaque internal atomic refcount */
} kont_exec_plan_t;

/* Value ticket for one physical backend submission (`slot_id < 0` on failure).
 * Carries `backend_id`, `queue_instance`, `submit_epoch`, and `plan_id` to
 * enforce strict FIFO retirement and cross-backend isolation. */
typedef struct kont_exec_ticket {
    int32_t  backend_id;
    int32_t  slot_id;
    uint64_t queue_instance;
    uint64_t submit_epoch;
    uint64_t plan_id;
} kont_exec_ticket_t;

typedef struct kont_backend_info {
    kont_backend_id_t backend_id;
    const char       *name;
    const char       *device_name;
    int32_t           available;
    int32_t           has_unified_memory;
    uint32_t          working_set_mb;
    int32_t           supports_async_pipeline;
    uint32_t          native_dtype_mask;
} kont_backend_info_t;

typedef struct kont_gpu_timeline_stats {
    uint64_t cmd_count;
    double   gpu_active_ms_total;       /* Raw sum of (GPUEndTime - GPUStartTime) across cmds. */
    double   gpu_union_active_ms_total; /* Exact time-interval union (deduplicates overlapping cmds). */
    double   gpu_overlap_ms_total;      /* Overlapped cmd time: raw_sum - interval_union >= 0. */
    double   gpu_window_ms_total;       /* Total span [first GPUStartTime, last GPUEndTime] in ms. */
    double   gpu_gap_ms_total;          /* Uncovered gaps inside measurement window (union + gap = window). */
    double   host_wait_ms_total;
    double   last_gpu_active_ms;
    double   last_gpu_gap_ms;
    double   last_host_wait_ms;
    uint64_t lineage_gqa_batches;
    uint64_t lineage_shared_slabs_saved;
    uint64_t lineage_kv_bytes_saved;
} kont_gpu_timeline_stats_t;

typedef struct kont_backend_ops {
    kont_backend_id_t backend_id;
    const char       *name;
    int32_t         (*probe)(kont_backend_info_t *info_out);
    void           *(*ctx_create)(const kont_model_t *model, kont_arena_t *arena,
                                  uint32_t max_batch, uint32_t max_seq_len);
    void            (*ctx_destroy)(void *ctx);
    int32_t         (*ctx_zero_copy_arena)(const void *ctx);
    void           *(*plan_compile)(void *ctx, kont_exec_regime_t regime, uint8_t require_0ulp);
    void            (*plan_destroy)(void *plan_data);
    kont_exec_ticket_t (*submit_ticket)(void *ctx, kont_exec_plan_t *plan, kont_batch_ctx_t *bctx,
                                        int32_t deterministic_gemm, int32_t compute_logits);
    int32_t         (*await_ticket)(void *ctx, kont_exec_ticket_t ticket, kont_batch_ctx_t *bctx);
    int32_t         (*inflight_slots)(void *ctx);
    uint64_t        (*batch_logits_fnv64)(const void *ctx, uint32_t batch_idx);
    int32_t         (*batch_logits_equal)(const void *ctx, uint32_t idx_a, uint32_t idx_b);
    const float    *(*batch_logits_ptr)(const void *ctx, uint32_t batch_idx);
    int32_t         (*verify_0ulp)(kont_op_kind_t op_kind, kont_dtype_t w_dtype,
                                   uint32_t dim, uint32_t batch_size);
    uint64_t        (*bench_bitset_152k)(uint32_t batch_size, uint32_t iters);
    int32_t         (*gpu_timeline_stats)(const void *ctx, kont_gpu_timeline_stats_t *out);
    void            (*gpu_timeline_reset)(void *ctx);
    void            (*set_wake_fd)(void *ctx, int32_t wake_fd);
    int32_t         (*ticket_status)(void *ctx, kont_exec_ticket_t ticket);
} kont_backend_ops_t;

/* Backend & 6-Tuple Kernel Registry API. */
const char                      *kont_host_os_name(void);
const char                      *kont_host_arch_name(void);
uint32_t                         kont_backend_count(void);
const kont_backend_descriptor_t *kont_backend_descriptor(kont_backend_id_t id);
const char                      *kont_backend_vendor(const char *backend_name);
const char                      *kont_backend_runtime_api(const char *backend_name);
int32_t                          kont_backend_device_class(const char *backend_name);
uint32_t                         kont_backend_os_mask(const char *backend_name);
int32_t                    kont_backend_register(const kont_backend_ops_t *ops);
int32_t                    kont_backend_parse(const char *name);
const char                *kont_backend_name_of(kont_backend_id_t id);
int32_t                    kont_backend_probe(const char *backend_name, kont_backend_info_t *info_out);
int32_t                    kont_backend_available(const char *backend_name);
const char                *kont_backend_device_name(const char *backend_name);
int32_t                    kont_backend_has_unified_memory(const char *backend_name);
uint32_t                   kont_backend_working_set_mb(const char *backend_name);
int32_t                    kont_backend_verify_0ulp(const char *backend_name, int32_t op_kind,
                                                    int32_t w_dtype, uint32_t dim, uint32_t batch_size);
uint64_t                   kont_backend_bench_bitset_152k(const char *backend_name,
                                                          uint32_t batch_size, uint32_t iters);

int32_t                    kont_registry_register_kernel(const kont_kernel_entry_t *entry);
const kont_kernel_entry_t *kont_registry_select_kernel(const kont_kernel_key_t *key, uint32_t batch_size);
uint32_t                   kont_registry_kernel_count(int32_t backend_id);
const char                *kont_registry_lookup_name(int32_t backend_id, int32_t op_kind,
                                                     int32_t w_dtype, int32_t a_dtype,
                                                     int32_t kv_dtype, int32_t require_0ulp,
                                                     uint32_t batch_size);

/* Unified Backend-Agnostic Inference Engine API. */
kont_engine_t      *kont_engine_create(const char *backend_name, const kont_model_t *model,
                                       kont_arena_t *arena, uint32_t max_batch, uint32_t max_seq_len);
void                kont_engine_destroy(kont_engine_t *eng);
int32_t             kont_engine_backend_id(const kont_engine_t *eng);
const char         *kont_engine_backend_name(const kont_engine_t *eng);
const char         *kont_engine_device_name(const kont_engine_t *eng);
int32_t             kont_engine_has_unified_memory(const kont_engine_t *eng);
uint32_t            kont_engine_working_set_mb(const kont_engine_t *eng);
int32_t             kont_engine_supports_async_pipeline(const kont_engine_t *eng);
int32_t             kont_engine_zero_copy_arena(const kont_engine_t *eng);
int32_t             kont_engine_hotswap_plan(kont_engine_t *eng, int32_t regime, int32_t require_0ulp);
int32_t             kont_engine_install_dag(kont_engine_t *eng, int32_t regime,
                                            int32_t require_0ulp,
                                            const kont_dag_desc_t *dag);
int32_t             kont_engine_install_scheme_dag(kont_engine_t *eng,
                                                   int32_t regime,
                                                   int32_t require_0ulp,
                                                   uint64_t dag_digest_fnv64,
                                                   uint32_t flags,
                                                   uint32_t cpu_gqa_min_ops,
                                                   uint32_t cpu_mla_min_ops,
                                                   uint32_t cpu_ssm_min_ops,
                                                   uint32_t metal_moe_4sg_min_batch,
                                                   uint32_t metal_moe_4sg_min_dim,
                                                   uint32_t metal_moe_rms_min_batch,
                                                   uint32_t metal_fused_swiglu_max_b,
                                                   uint32_t metal_multi_proj_max_b,
                                                   uint32_t cuda_graph_max_batch,
                                                   uint32_t generation);
uint64_t            kont_engine_active_dag_digest(const kont_engine_t *eng);
uint32_t            kont_engine_active_dag_flags(const kont_engine_t *eng);
uint32_t            kont_engine_active_dag_generation(const kont_engine_t *eng);
int32_t             kont_engine_active_dag_copy(const kont_engine_t *eng, kont_dag_desc_t *out);
int32_t             kont_engine_install_plan_bytecode(kont_engine_t *eng,
                                                      int32_t regime,
                                                      int32_t require_0ulp,
                                                      const uint32_t *words,
                                                      uint32_t op_count,
                                                      uint32_t n_layers,
                                                      uint32_t generation,
                                                      uint32_t fused_saved_ops,
                                                      uint64_t expected_digest);
uint64_t            kont_engine_active_plan_digest(const kont_engine_t *eng);
uint32_t            kont_engine_active_plan_op_count(const kont_engine_t *eng);
uint32_t            kont_engine_active_plan_scheme_owned(const kont_engine_t *eng);
uint32_t            kont_engine_active_plan_ext_provider_ops(const kont_engine_t *eng);
uint32_t            kont_engine_active_plan_unrolled_layers(const kont_engine_t *eng);
uint32_t            kont_engine_active_plan_fused_saved_ops(const kont_engine_t *eng);
uint64_t            kont_engine_active_plan_id(const kont_engine_t *eng);
uint32_t            kont_engine_active_plan_refcount(const kont_engine_t *eng);
kont_exec_ticket_t  kont_engine_submit_ticket(kont_engine_t *eng, kont_batch_ctx_t *bctx,
                                              int32_t deterministic_gemm, int32_t compute_logits);
int32_t             kont_engine_await_ticket(kont_engine_t *eng, kont_exec_ticket_t ticket,
                                             kont_batch_ctx_t *bctx);
void                kont_engine_set_wake_fd(kont_engine_t *eng, int32_t wake_fd);
int32_t             kont_engine_ticket_status(kont_engine_t *eng, kont_exec_ticket_t ticket);
int32_t             kont_engine_batch_exec(kont_engine_t *eng, kont_batch_ctx_t *bctx,
                                           int32_t deterministic_gemm, int32_t compute_logits);
int32_t             kont_engine_inflight_slots(kont_engine_t *eng);
uint64_t            kont_engine_batch_logits_fnv64(const kont_engine_t *eng, uint32_t batch_idx);
int32_t             kont_engine_batch_logits_equal(const kont_engine_t *eng, uint32_t idx_a, uint32_t idx_b);
const float        *kont_engine_batch_logits_ptr(const kont_engine_t *eng, uint32_t batch_idx);
int32_t             kont_engine_gpu_timeline_stats(const kont_engine_t *eng, kont_gpu_timeline_stats_t *out);
void                kont_engine_gpu_timeline_reset(kont_engine_t *eng);
uint64_t            kont_engine_gpu_cmd_count(const kont_engine_t *eng);
double              kont_engine_gpu_active_ms_total(const kont_engine_t *eng);
double              kont_engine_gpu_union_active_ms_total(const kont_engine_t *eng);
double              kont_engine_gpu_overlap_ms_total(const kont_engine_t *eng);
double              kont_engine_gpu_window_ms_total(const kont_engine_t *eng);
double              kont_engine_gpu_gap_ms_total(const kont_engine_t *eng);
double              kont_engine_gpu_host_wait_ms_total(const kont_engine_t *eng);
double              kont_engine_gpu_last_active_ms(const kont_engine_t *eng);
double              kont_engine_gpu_last_gap_ms(const kont_engine_t *eng);
uint64_t            kont_engine_lineage_gqa_batches(const kont_engine_t *eng);
uint64_t            kont_engine_lineage_slabs_saved(const kont_engine_t *eng);
uint64_t            kont_engine_lineage_kv_bytes_saved(const kont_engine_t *eng);
int32_t             kont_verify_lineage_gqa_0ulp(uint32_t head_dim, uint32_t batch_size,
                                                 uint32_t shared_tokens, uint32_t private_tokens);

#ifdef __cplusplus
}
#endif

#endif /* KONT_BACKEND_H */
