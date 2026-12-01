/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Hardware-Agnostic Device Backend Registry & Runtime Dispatcher (`kont_exec_*`).
 * Auto-selects the highest-priority available accelerator on the host OS
 * (Linux: CUDA -> Ascend NPU -> CPU; macOS: Metal -> CPU) or honors explicit
 * caller selection (`KONTINUUM_BACKEND=auto|cuda|ascend|metal|cpu`).
 */

#include "kontinuum_device.h"

#include <stdlib.h>
#include <string.h>

struct kont_exec_ctx {
    const kont_backend_ops_t *ops;
    void                     *impl;
};

static const kont_exec_ticket_t k_invalid_exec_ticket = { 0ULL, -1, 0ULL };

static const kont_backend_ops_t *resolve_ops_by_name(const char *name) {
    if (!name || name[0] == '\0' || strcmp(name, "auto") == 0) {
        /* Priority order for `auto`:
         *   1. NVIDIA CUDA (Linux GPU)
         *   2. Huawei Ascend CANN/ACL (Linux NPU)
         *   3. Apple Silicon Metal (macOS GPU)
         *   4. Portable CPU fallback (Linux / macOS) */
        const kont_backend_ops_t *candidates[4] = {
            kont_backend_cuda_ops(),
            kont_backend_ascend_ops(),
            kont_backend_metal_ops(),
            kont_backend_cpu_ops()
        };
        for (int i = 0; i < 4; ++i) {
            if (candidates[i] && candidates[i]->available && candidates[i]->available() == 1) {
                return candidates[i];
            }
        }
        return kont_backend_cpu_ops();
    }
    if (strcmp(name, "cuda") == 0)   return kont_backend_cuda_ops();
    if (strcmp(name, "ascend") == 0 || strcmp(name, "npu") == 0) return kont_backend_ascend_ops();
    if (strcmp(name, "metal") == 0)  return kont_backend_metal_ops();
    if (strcmp(name, "cpu") == 0)    return kont_backend_cpu_ops();
    return NULL;
}

int32_t kont_exec_backend_available(const char *backend_name) {
    const kont_backend_ops_t *ops = resolve_ops_by_name(backend_name);
    if (!ops || !ops->available) return 0;
    return ops->available();
}

const char *kont_exec_default_backend_name(void) {
    const kont_backend_ops_t *ops = resolve_ops_by_name("auto");
    return (ops && ops->name) ? ops->name : "cpu";
}

kont_exec_ctx_t *kont_exec_ctx_create_by_name(const char *backend_name,
                                              const kont_model_t *model,
                                              kont_arena_t *arena,
                                              uint32_t max_batch,
                                              uint32_t max_seq_len) {
    const kont_backend_ops_t *ops = resolve_ops_by_name(backend_name);
    if (!ops || !ops->available || ops->available() != 1 || !ops->ctx_create) return NULL;
    void *impl = ops->ctx_create(model, arena, max_batch, max_seq_len);
    if (!impl) return NULL;
    kont_exec_ctx_t *ectx = (kont_exec_ctx_t *)calloc(1, sizeof(kont_exec_ctx_t));
    if (!ectx) {
        if (ops->ctx_destroy) ops->ctx_destroy(impl);
        return NULL;
    }
    ectx->ops = ops;
    ectx->impl = impl;
    return ectx;
}

void kont_exec_ctx_destroy(kont_exec_ctx_t *ectx) {
    if (!ectx) return;
    if (ectx->ops && ectx->ops->ctx_destroy && ectx->impl) {
        ectx->ops->ctx_destroy(ectx->impl);
    }
    free(ectx);
}

const char *kont_exec_backend_name(const kont_exec_ctx_t *ectx) {
    if (!ectx || !ectx->ops || !ectx->ops->name) return "unknown";
    return ectx->ops->name;
}

const char *kont_exec_device_name(const kont_exec_ctx_t *ectx) {
    if (!ectx || !ectx->ops || !ectx->ops->device_name) return "unknown";
    return ectx->ops->device_name();
}

int32_t kont_exec_zero_copy_arena(const kont_exec_ctx_t *ectx) {
    if (!ectx || !ectx->ops || !ectx->ops->zero_copy_arena) return 0;
    return ectx->ops->zero_copy_arena(ectx->impl);
}

kont_exec_ticket_t kont_exec_batch_submit_ticket(kont_exec_ctx_t *ectx,
                                                 kont_batch_ctx_t *bctx,
                                                 int32_t deterministic_gemm,
                                                 int32_t compute_logits) {
    if (!ectx || !ectx->ops || !ectx->ops->submit_ticket) return k_invalid_exec_ticket;
    return ectx->ops->submit_ticket(ectx->impl, bctx, deterministic_gemm, compute_logits);
}

kont_ticket_status_t kont_exec_ticket_status(kont_exec_ctx_t *ectx, kont_exec_ticket_t ticket) {
    if (!ectx || !ectx->ops || !ectx->ops->ticket_status) return KONT_TICKET_UNKNOWN;
    return ectx->ops->ticket_status(ectx->impl, ticket);
}

int32_t kont_exec_batch_await_ticket(kont_exec_ctx_t *ectx,
                                     kont_exec_ticket_t ticket,
                                     kont_batch_ctx_t *bctx) {
    if (!ectx || !ectx->ops || !ectx->ops->await_ticket) return 0;
    return ectx->ops->await_ticket(ectx->impl, ticket, bctx);
}

int32_t kont_exec_ctx_inflight_slots(kont_exec_ctx_t *ectx) {
    if (!ectx || !ectx->ops || !ectx->ops->inflight_slots) return 0;
    return ectx->ops->inflight_slots(ectx->impl);
}

uint64_t kont_exec_ctx_prefill_us(kont_exec_ctx_t *ectx) {
    if (!ectx || !ectx->ops || !ectx->ops->prefill_us) return 0ULL;
    return ectx->ops->prefill_us(ectx->impl);
}

uint64_t kont_exec_ctx_decode_us(kont_exec_ctx_t *ectx) {
    if (!ectx || !ectx->ops || !ectx->ops->decode_us) return 0ULL;
    return ectx->ops->decode_us(ectx->impl);
}

void kont_exec_ctx_set_wake_fd(kont_exec_ctx_t *ectx, int32_t fd) {
    if (!ectx || !ectx->ops || !ectx->ops->set_wake_fd) return;
    ectx->ops->set_wake_fd(ectx->impl, fd);
}
