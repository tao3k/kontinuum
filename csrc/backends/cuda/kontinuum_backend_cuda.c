/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Linux NVIDIA CUDA Backend VTable Adapter (`csrc/backends/cuda/`).
 * Compiled on all platforms; activates full CUDA stream / cuBLASLt / FlashGQA
 * kernel dispatch when built on Linux with `-DKONT_ENABLE_CUDA` linking
 * `csrc/kontinuum_cuda.cu`, and reports cleanly unavailable otherwise.
 */

#include "kontinuum_device.h"

#ifdef KONT_ENABLE_CUDA
/* Forward declarations implemented by `csrc/kontinuum_cuda.cu` when `-DKONT_ENABLE_CUDA` is enabled. */
extern int32_t     kont_cuda_available(void);
extern const char *kont_cuda_device_name(void);
extern void       *kont_cuda_ctx_create(const kont_model_t *m, kont_arena_t *a, uint32_t mb, uint32_t msl);
extern void        kont_cuda_ctx_destroy(void *impl);
extern int32_t     kont_cuda_zero_copy_arena(const void *impl);
extern kont_exec_ticket_t   kont_cuda_submit_ticket(void *impl, kont_batch_ctx_t *bc, int32_t det, int32_t logits);
extern kont_ticket_status_t kont_cuda_ticket_status(void *impl, kont_exec_ticket_t tk);
extern int32_t     kont_cuda_await_ticket(void *impl, kont_exec_ticket_t tk, kont_batch_ctx_t *bc);
extern int32_t     kont_cuda_inflight_slots(void *impl);
extern uint64_t    kont_cuda_prefill_us(void *impl);
extern uint64_t    kont_cuda_decode_us(void *impl);

static const kont_backend_ops_t k_cuda_ops = {
    .id              = KONT_DEV_CUDA,
    .name            = "cuda",
    .available       = kont_cuda_available,
    .device_name     = kont_cuda_device_name,
    .ctx_create      = kont_cuda_ctx_create,
    .ctx_destroy     = kont_cuda_ctx_destroy,
    .zero_copy_arena = kont_cuda_zero_copy_arena,
    .submit_ticket   = kont_cuda_submit_ticket,
    .ticket_status   = kont_cuda_ticket_status,
    .await_ticket    = kont_cuda_await_ticket,
    .inflight_slots  = kont_cuda_inflight_slots,
    .prefill_us      = kont_cuda_prefill_us,
    .decode_us       = kont_cuda_decode_us,
    .set_wake_fd     = NULL
};
#else
static int32_t cuda_unavail(void) { return 0; }
static const char *cuda_unavail_name(void) { return "cuda (not enabled in this build)"; }

static const kont_backend_ops_t k_cuda_ops = {
    .id              = KONT_DEV_CUDA,
    .name            = "cuda",
    .available       = cuda_unavail,
    .device_name     = cuda_unavail_name,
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

const kont_backend_ops_t *kont_backend_cuda_ops(void) {
    return &k_cuda_ops;
}
