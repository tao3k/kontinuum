/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Linux Huawei Ascend NPU (CANN / AscendCL) Backend VTable Adapter
 * (`csrc/backends/ascend/`).
 *
 * Contract for Ascend NPU activation (`-DKONT_ENABLE_ASCEND` with libascendcl):
 *   1. Double-buffered `aclrtStream` + `aclrtEvent` generation-scoped tickets
 *      preserving deferred COW KV slab release (`invNoGpuUseAfterFree`).
 *   2. Deterministic 0-ULP Cube/Vector GEMM + Split-8 Paged GQA over HBM slabs.
 *   3. Counter-based SplitMix64 masked sampler + exact FP32 logprob output.
 *   4. Two-tier HBM <-> Host DRAM KV slab offload/restore via `aclrtMemcpyAsync`.
 */

#include "kontinuum_device.h"

#ifdef KONT_ENABLE_ASCEND
extern int32_t     kont_ascend_available(void);
extern const char *kont_ascend_device_name(void);
extern void       *kont_ascend_ctx_create(const kont_model_t *m, kont_arena_t *a, uint32_t mb, uint32_t msl);
extern void        kont_ascend_ctx_destroy(void *impl);
extern int32_t     kont_ascend_zero_copy_arena(const void *impl);
extern kont_exec_ticket_t   kont_ascend_submit_ticket(void *impl, kont_batch_ctx_t *bc, int32_t det, int32_t logits);
extern kont_ticket_status_t kont_ascend_ticket_status(void *impl, kont_exec_ticket_t tk);
extern int32_t     kont_ascend_await_ticket(void *impl, kont_exec_ticket_t tk, kont_batch_ctx_t *bc);
extern int32_t     kont_ascend_inflight_slots(void *impl);
extern uint64_t    kont_ascend_prefill_us(void *impl);
extern uint64_t    kont_ascend_decode_us(void *impl);

static const kont_backend_ops_t k_ascend_ops = {
    .id              = KONT_DEV_ASCEND,
    .name            = "ascend",
    .available       = kont_ascend_available,
    .device_name     = kont_ascend_device_name,
    .ctx_create      = kont_ascend_ctx_create,
    .ctx_destroy     = kont_ascend_ctx_destroy,
    .zero_copy_arena = kont_ascend_zero_copy_arena,
    .submit_ticket   = kont_ascend_submit_ticket,
    .ticket_status   = kont_ascend_ticket_status,
    .await_ticket    = kont_ascend_await_ticket,
    .inflight_slots  = kont_ascend_inflight_slots,
    .prefill_us      = kont_ascend_prefill_us,
    .decode_us       = kont_ascend_decode_us,
    .set_wake_fd     = NULL
};
#else
static int32_t ascend_unavail(void) { return 0; }
static const char *ascend_unavail_name(void) { return "ascend (CANN/ACL not enabled in this build)"; }

static const kont_backend_ops_t k_ascend_ops = {
    .id              = KONT_DEV_ASCEND,
    .name            = "ascend",
    .available       = ascend_unavail,
    .device_name     = ascend_unavail_name,
    .ctx_create      = NULL,
    .ctx_destroy     = NULL,
    .zero_copy_arena = NULL,
    .submit_ticket   = NULL,
    .ticket_status   = NULL,
    .await_ticket    = NULL,
    .inflight_slots  = NULL,
    .prefill_us      = NULL,
    .decode_us       = NULL,
    .set_wake_fd     = NULL
};
#endif

const kont_backend_ops_t *kont_backend_ascend_ops(void) {
    return &k_ascend_ops;
}
