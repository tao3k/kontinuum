/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Hardware-Agnostic Device Execution VTable & Platform-Neutral ABI
 * (`kont_exec_*`) separating Kontinuum's portable core substrate (COW arena,
 * two-tier HBM<->DRAM offload, Radix-TTL, BPE, batch contexts) from pluggable
 * hardware accelerators:
 *   - `csrc/backends/cpu/`    : Portable Linux / macOS CPU backend
 *   - `csrc/backends/metal/`  : Apple Silicon Metal unified-memory backend
 *   - `csrc/backends/cuda/`   : Linux NVIDIA CUDA backend (`-DKONT_ENABLE_CUDA`)
 *   - `csrc/backends/ascend/` : Linux Huawei Ascend CANN/ACL NPU backend (`-DKONT_ENABLE_ASCEND`)
 */

#ifndef KONTINUUM_DEVICE_H
#define KONTINUUM_DEVICE_H

#include "kontinuum_substrate.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    KONT_DEV_AUTO   = 0,
    KONT_DEV_CPU    = 1,
    KONT_DEV_METAL  = 2,
    KONT_DEV_CUDA   = 3,
    KONT_DEV_ASCEND = 4
} kont_device_backend_t;

/* Unified opaque execution context & generation-scoped ticket (ABI-identical
 * to `kont_metal_ticket_t` for zero-copy pass-through on Metal/CUDA/Ascend). */
typedef struct kont_exec_ctx kont_exec_ctx_t;
typedef kont_metal_ticket_t  kont_exec_ticket_t;

/* Pluggable hardware backend VTable contract. Every accelerator backend
 * (CPU, Metal, CUDA, Huawei Ascend NPU) implements this interface. */
typedef struct {
    kont_device_backend_t id;
    const char          *name;
    int32_t            (*available)(void);
    const char        *(*device_name)(void);
    void              *(*ctx_create)(const kont_model_t *model,
                                     kont_arena_t *arena,
                                     uint32_t max_batch,
                                     uint32_t max_seq_len);
    void               (*ctx_destroy)(void *impl);
    int32_t            (*zero_copy_arena)(const void *impl);
    kont_exec_ticket_t (*submit_ticket)(void *impl,
                                        kont_batch_ctx_t *bctx,
                                        int32_t deterministic_gemm,
                                        int32_t compute_logits);
    kont_ticket_status_t (*ticket_status)(void *impl, kont_exec_ticket_t ticket);
    int32_t            (*await_ticket)(void *impl,
                                       kont_exec_ticket_t ticket,
                                       kont_batch_ctx_t *bctx);
    int32_t            (*inflight_slots)(void *impl);
    uint64_t           (*prefill_us)(void *impl);
    uint64_t           (*decode_us)(void *impl);
    void               (*set_wake_fd)(void *impl, int32_t fd);
} kont_backend_ops_t;

/* Backend descriptor constructors (each implemented in `csrc/backends/<name>/`). */
const kont_backend_ops_t *kont_backend_cpu_ops(void);
const kont_backend_ops_t *kont_backend_metal_ops(void);
const kont_backend_ops_t *kont_backend_cuda_ops(void);
const kont_backend_ops_t *kont_backend_ascend_ops(void);

/* Public platform-neutral execution API (consumed by `server/http-gateway/`). */
int32_t           kont_exec_backend_available(const char *backend_name);
const char       *kont_exec_default_backend_name(void);
kont_exec_ctx_t  *kont_exec_ctx_create_by_name(const char *backend_name,
                                               const kont_model_t *model,
                                               kont_arena_t *arena,
                                               uint32_t max_batch,
                                               uint32_t max_seq_len);
void              kont_exec_ctx_destroy(kont_exec_ctx_t *ectx);
const char       *kont_exec_backend_name(const kont_exec_ctx_t *ectx);
const char       *kont_exec_device_name(const kont_exec_ctx_t *ectx);
int32_t           kont_exec_zero_copy_arena(const kont_exec_ctx_t *ectx);
kont_exec_ticket_t kont_exec_batch_submit_ticket(kont_exec_ctx_t *ectx,
                                                 kont_batch_ctx_t *bctx,
                                                 int32_t deterministic_gemm,
                                                 int32_t compute_logits);
kont_ticket_status_t kont_exec_ticket_status(kont_exec_ctx_t *ectx, kont_exec_ticket_t ticket);
int32_t           kont_exec_batch_await_ticket(kont_exec_ctx_t *ectx,
                                               kont_exec_ticket_t ticket,
                                               kont_batch_ctx_t *bctx);
int32_t           kont_exec_ctx_inflight_slots(kont_exec_ctx_t *ectx);
uint64_t          kont_exec_ctx_prefill_us(kont_exec_ctx_t *ectx);
uint64_t          kont_exec_ctx_decode_us(kont_exec_ctx_t *ectx);
void              kont_exec_ctx_set_wake_fd(kont_exec_ctx_t *ectx, int32_t fd);

#ifdef __cplusplus
}
#endif

#endif /* KONTINUUM_DEVICE_H */
