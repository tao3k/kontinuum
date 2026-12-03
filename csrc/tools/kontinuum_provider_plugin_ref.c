/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Reference Layer-4 Dynamic Shared-Library Provider Plugin
 * (`csrc/tools/kontinuum_provider_plugin_ref.c`).
 *
 * Compiles standalone into a real `.dylib`/`.so` with ZERO linkage against
 * `libkontinuum_substrate` (depends ONLY on `csrc/include/kont_provider_plugin.h`),
 * proving Kontinuum's Layer-4 external CUTLASS + FlashInfer plugin ABI end-to-end
 * via real OS `dlopen()` / `dlsym()` / `dlclose()`.
 */

#include "kont_provider_plugin.h"

#include <stdatomic.h>
#include <stddef.h>
#include <stdint.h>

static _Atomic uint64_t g_ref_linear_calls = 0ULL;
static _Atomic uint64_t g_ref_attn_calls   = 0ULL;

static int32_t ref_available(void) {
    return 1;
}

static int32_t ref_cutlass_encode_gemm(const kont_linear_gemm_desc_t *desc) {
    if (!desc || !desc->buf_a || !desc->buf_w || !desc->buf_c) return -1;
    /* Fail-closed custody: FastCommodity ONLY; refuse Audit0ULP cleanly! */
    if (desc->mode == KONT_LINEAR_MODE_AUDIT_0ULP) return 0;
    if (desc->B == 0u || desc->N == 0u || desc->K == 0u) return 0;
    atomic_fetch_add_explicit(&g_ref_linear_calls, 1ULL, memory_order_relaxed);
    return 1;
}

static int32_t ref_flashinfer_encode_attn(const kont_attn_provider_desc_t *desc) {
    if (!desc || !desc->q_buf || !desc->kv_slab_buf || !desc->out_buf) return -1;
    /* Fail-closed custody: FastCommodity ONLY; refuse Audit0ULP cleanly! */
    if (desc->mode == KONT_LINEAR_MODE_AUDIT_0ULP) return 0;
    if (desc->B == 0u || desc->n_heads == 0u || desc->head_dim == 0u) return 0;
    atomic_fetch_add_explicit(&g_ref_attn_calls, 1ULL, memory_order_relaxed);
    return 1;
}

static const kont_linear_ops_t k_ref_cutlass_ops = {
    .id                  = KONT_LINEAR_PROV_CUDA_CUTLASS,
    .name                = "cuda-cutlass-ref-plugin",
    .device_backend      = KONT_BACKEND_CUDA,
    .supports_audit_0ulp = 0,
    .dtype_mask          = KONT_LINEAR_DTYPE_BIT(KONT_DTYPE_F32) |
                           KONT_LINEAR_DTYPE_BIT(KONT_DTYPE_F16) |
                           KONT_LINEAR_DTYPE_BIT(KONT_DTYPE_BF16) |
                           KONT_LINEAR_DTYPE_BIT(KONT_DTYPE_FP8_E4M3),
    .available           = ref_available,
    .encode_gemm         = ref_cutlass_encode_gemm
};

static const kont_attn_provider_ops_t k_ref_flashinfer_ops = {
    .id                  = KONT_ATTN_PROV_FLASHINFER,
    .name                = "cuda-flashinfer-ref-plugin",
    .device_backend      = KONT_BACKEND_CUDA,
    .supports_audit_0ulp = 0,
    .attn_kind_mask      = KONT_ATTN_KIND_BIT_GQA | KONT_ATTN_KIND_BIT_MLA,
    .kv_dtype_mask       = KONT_LINEAR_DTYPE_BIT(KONT_DTYPE_F32) |
                           KONT_LINEAR_DTYPE_BIT(KONT_DTYPE_F16) |
                           KONT_LINEAR_DTYPE_BIT(KONT_DTYPE_Q8_0),
    .available           = ref_available,
    .encode_attn         = ref_flashinfer_encode_attn
};

static void ref_plugin_shutdown(void) {
    atomic_store_explicit(&g_ref_linear_calls, 0ULL, memory_order_release);
    atomic_store_explicit(&g_ref_attn_calls, 0ULL, memory_order_release);
}

#if defined(__GNUC__) || defined(__clang__)
__attribute__((visibility("default")))
#endif
int32_t kont_provider_plugin_init_v1(kont_provider_plugin_desc_t *out_desc) {
    if (!out_desc) return 0;
    out_desc->magic       = KONT_PROVIDER_PLUGIN_MAGIC;
    out_desc->abi_version = KONT_PROVIDER_PLUGIN_ABI_V1;
    out_desc->struct_size = (uint32_t)sizeof(kont_provider_plugin_desc_t);
    out_desc->flags       = KONT_PROVIDER_FLAG_LINEAR |
                            KONT_PROVIDER_FLAG_ATTN |
                            KONT_PROVIDER_FLAG_CUDA_BAREPTR;
    out_desc->plugin_name = "kont-ref-cutlass-flashinfer-v1";
    out_desc->linear_ops  = &k_ref_cutlass_ops;
    out_desc->attn_ops    = &k_ref_flashinfer_ops;
    out_desc->shutdown    = ref_plugin_shutdown;
    return 1;
}
