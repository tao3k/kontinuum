/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Bare-Device-Pointer Linear Provider Registry & Fail-Closed Selector
 * (`csrc/backends/linear/kontinuum_linear_registry.c`).
 */

#include "kont_linear_backend.h"

#include <stdatomic.h>
#include <stddef.h>
#include <string.h>

static _Atomic(const kont_linear_ops_t *)        g_external_linear_ops = NULL;
static _Atomic(const kont_attn_provider_ops_t *) g_external_attn_ops   = NULL;

static int32_t avail_metal(void) {
    return kont_backend_available("metal");
}

static int32_t avail_cuda(void) {
    return kont_backend_available("cuda");
}

static int32_t avail_cpu(void) {
    return 1;
}

static const uint32_t k_all_0ulp_dtypes =
    KONT_LINEAR_DTYPE_BIT(KONT_DTYPE_F32)      |
    KONT_LINEAR_DTYPE_BIT(KONT_DTYPE_F16)      |
    KONT_LINEAR_DTYPE_BIT(KONT_DTYPE_Q4_0)     |
    KONT_LINEAR_DTYPE_BIT(KONT_DTYPE_BF16)     |
    KONT_LINEAR_DTYPE_BIT(KONT_DTYPE_FP8_E4M3) |
    KONT_LINEAR_DTYPE_BIT(KONT_DTYPE_Q8_0)     |
    KONT_LINEAR_DTYPE_BIT(KONT_DTYPE_Q4_K_M)   |
    KONT_LINEAR_DTYPE_BIT(KONT_DTYPE_Q6_K)     |
    KONT_LINEAR_DTYPE_BIT(KONT_DTYPE_MXFP4)    |
    KONT_LINEAR_DTYPE_BIT(KONT_DTYPE_PTQ1_0);

static const kont_linear_ops_t k_prov_metal_mps = {
    .id                  = KONT_LINEAR_PROV_METAL_MPS,
    .name                = "metal-mps-bareptr",
    .device_backend      = KONT_BACKEND_METAL,
    .supports_audit_0ulp = 0,
    .dtype_mask          = KONT_LINEAR_DTYPE_BIT(KONT_DTYPE_F32) |
                           KONT_LINEAR_DTYPE_BIT(KONT_DTYPE_F16),
    .available           = avail_metal,
    .encode_gemm         = NULL
};

static const kont_linear_ops_t k_prov_metal_0ulp = {
    .id                  = KONT_LINEAR_PROV_METAL_0ULP,
    .name                = "metal-0ulp-native",
    .device_backend      = KONT_BACKEND_METAL,
    .supports_audit_0ulp = 1,
    .dtype_mask          = k_all_0ulp_dtypes,
    .available           = avail_metal,
    .encode_gemm         = NULL
};

static const kont_linear_ops_t k_prov_cuda_cublaslt = {
    .id                  = KONT_LINEAR_PROV_CUDA_CUBLASLT,
    .name                = "cuda-cublaslt-bareptr",
    .device_backend      = KONT_BACKEND_CUDA,
    .supports_audit_0ulp = 0,
    .dtype_mask          = KONT_LINEAR_DTYPE_BIT(KONT_DTYPE_F32) |
                           KONT_LINEAR_DTYPE_BIT(KONT_DTYPE_F16) |
                           KONT_LINEAR_DTYPE_BIT(KONT_DTYPE_Q4_0),
    .available           = avail_cuda,
    .encode_gemm         = NULL
};

static const kont_linear_ops_t k_prov_cuda_cutlass = {
    .id                  = KONT_LINEAR_PROV_CUDA_CUTLASS,
    .name                = "cuda-cutlass-bareptr",
    .device_backend      = KONT_BACKEND_CUDA,
    .supports_audit_0ulp = 0,
    .dtype_mask          = KONT_LINEAR_DTYPE_BIT(KONT_DTYPE_F32)      |
                           KONT_LINEAR_DTYPE_BIT(KONT_DTYPE_F16)      |
                           KONT_LINEAR_DTYPE_BIT(KONT_DTYPE_BF16)     |
                           KONT_LINEAR_DTYPE_BIT(KONT_DTYPE_FP8_E4M3) |
                           KONT_LINEAR_DTYPE_BIT(KONT_DTYPE_MXFP4)    |
                           KONT_LINEAR_DTYPE_BIT(KONT_DTYPE_Q4_0)     |
                           KONT_LINEAR_DTYPE_BIT(KONT_DTYPE_Q8_0),
    .available           = avail_cuda,
    .encode_gemm         = NULL
};

static const uint32_t k_all_attn_kinds =
    KONT_ATTN_KIND_BIT_GQA | KONT_ATTN_KIND_BIT_MLA | KONT_ATTN_KIND_BIT_DSA_MLA;
static const uint32_t k_all_kv_dtypes =
    KONT_LINEAR_DTYPE_BIT(KONT_DTYPE_F32) |
    KONT_LINEAR_DTYPE_BIT(KONT_DTYPE_F16) |
    KONT_LINEAR_DTYPE_BIT(KONT_DTYPE_Q8_0);

static const kont_attn_provider_ops_t k_attn_cuda_flashinfer = {
    .id                  = KONT_ATTN_PROV_FLASHINFER,
    .name                = "cuda-flashinfer-bareptr",
    .device_backend      = KONT_BACKEND_CUDA,
    .supports_audit_0ulp = 0,
    .attn_kind_mask      = k_all_attn_kinds,
    .kv_dtype_mask       = k_all_kv_dtypes,
    .available           = avail_cuda,
    .encode_attn         = NULL
};

static const kont_attn_provider_ops_t k_attn_cuda_cudnn = {
    .id                  = KONT_ATTN_PROV_CUDNN_SDPA,
    .name                = "cuda-cudnn-sdpa-bareptr",
    .device_backend      = KONT_BACKEND_CUDA,
    .supports_audit_0ulp = 0,
    .attn_kind_mask      = KONT_ATTN_KIND_BIT_GQA,
    .kv_dtype_mask       = KONT_LINEAR_DTYPE_BIT(KONT_DTYPE_F16),
    .available           = avail_cuda,
    .encode_attn         = NULL
};

static const kont_attn_provider_ops_t k_attn_cuda_0ulp = {
    .id                  = KONT_ATTN_PROV_NATIVE_0ULP,
    .name                = "cuda-0ulp-native",
    .device_backend      = KONT_BACKEND_CUDA,
    .supports_audit_0ulp = 1,
    .attn_kind_mask      = k_all_attn_kinds,
    .kv_dtype_mask       = k_all_kv_dtypes,
    .available           = avail_cuda,
    .encode_attn         = NULL
};

static const kont_attn_provider_ops_t k_attn_metal_0ulp = {
    .id                  = KONT_ATTN_PROV_NATIVE_0ULP,
    .name                = "metal-0ulp-native",
    .device_backend      = KONT_BACKEND_METAL,
    .supports_audit_0ulp = 1,
    .attn_kind_mask      = k_all_attn_kinds,
    .kv_dtype_mask       = k_all_kv_dtypes,
    .available           = avail_metal,
    .encode_attn         = NULL
};

static const kont_attn_provider_ops_t k_attn_cpu_0ulp = {
    .id                  = KONT_ATTN_PROV_NATIVE_0ULP,
    .name                = "cpu-0ulp-native",
    .device_backend      = KONT_BACKEND_CPU,
    .supports_audit_0ulp = 1,
    .attn_kind_mask      = k_all_attn_kinds,
    .kv_dtype_mask       = k_all_kv_dtypes,
    .available           = avail_cpu,
    .encode_attn         = NULL
};

static const kont_linear_ops_t k_prov_cpu_accel = {
    .id                  = KONT_LINEAR_PROV_CPU_ACCELERATE,
#if defined(KONT_ENABLE_ACCELERATE) && defined(__APPLE__)
    .name                = "cpu-accelerate-blas",
#else
    .name                = "cpu-c11-native",
#endif
    .device_backend      = KONT_BACKEND_CPU,
    .supports_audit_0ulp = 1,
    .dtype_mask          = k_all_0ulp_dtypes,
    .available           = avail_cpu,
    .encode_gemm         = NULL
};

static kont_backend_id_t resolve_backend_id(const char *backend_name) {
    if (!backend_name || backend_name[0] == '\0' || strcmp(backend_name, "auto") == 0) {
        kont_backend_info_t info;
        if (kont_backend_probe("auto", &info) && info.available) {
            return info.backend_id;
        }
        return KONT_BACKEND_AUTO;
    }
    int32_t parsed = kont_backend_parse(backend_name);
    if (parsed < 0 || parsed >= (int32_t)KONT_BACKEND_COUNT) {
        return KONT_BACKEND_AUTO;
    }
    return (kont_backend_id_t)parsed;
}

static int provider_matches(const kont_linear_ops_t *ops,
                            kont_backend_id_t dev,
                            kont_linear_exec_mode_t mode,
                            uint32_t weight_dtype) {
    if (!ops || !ops->name || !ops->available) return 0;
    if (ops->device_backend != dev) return 0;
    if (weight_dtype >= (uint32_t)KONT_DTYPE_COUNT) return 0;
    if ((ops->dtype_mask & KONT_LINEAR_DTYPE_BIT(weight_dtype)) == 0u) return 0;
    if (mode == KONT_LINEAR_MODE_AUDIT_0ULP && !ops->supports_audit_0ulp) return 0;
    return ops->available() == 1;
}

int32_t kont_linear_parse_mode(const char *mode_str, kont_linear_exec_mode_t *out_mode) {
    if (!out_mode) return 0;
    if (!mode_str || mode_str[0] == '\0' ||
        strcmp(mode_str, "fast") == 0 ||
        strcmp(mode_str, "commodity") == 0) {
        *out_mode = KONT_LINEAR_MODE_FAST_COMMODITY;
        return 1;
    }
    if (strcmp(mode_str, "audit") == 0 || strcmp(mode_str, "0ulp") == 0) {
        *out_mode = KONT_LINEAR_MODE_AUDIT_0ULP;
        return 1;
    }
    return 0;
}

const char *kont_linear_mode_name(kont_linear_exec_mode_t mode) {
    return (mode == KONT_LINEAR_MODE_AUDIT_0ULP) ? "audit" : "fast";
}

int32_t kont_linear_register_external(const kont_linear_ops_t *ops) {
    if (!ops) {
        atomic_store_explicit(&g_external_linear_ops, NULL, memory_order_release);
        return 1;
    }
    if ((ops->id != KONT_LINEAR_PROV_EXTERNAL_C &&
         ops->id != KONT_LINEAR_PROV_CUDA_CUBLASLT &&
         ops->id != KONT_LINEAR_PROV_CUDA_CUTLASS) ||
        !ops->name || ops->name[0] == '\0' ||
        !ops->available || !ops->encode_gemm ||
        ops->dtype_mask == 0u) {
        return 0;
    }
    atomic_store_explicit(&g_external_linear_ops, ops, memory_order_release);
    return 1;
}

const kont_linear_ops_t *kont_linear_get_external(void) {
    return atomic_load_explicit(&g_external_linear_ops, memory_order_acquire);
}

const kont_linear_ops_t *kont_linear_select(kont_backend_id_t dev,
                                            kont_linear_exec_mode_t mode,
                                            uint32_t weight_dtype,
                                            const char *provider_override) {
    const kont_linear_ops_t *ext = kont_linear_get_external();
    const kont_linear_ops_t *builtins[5] = {
        &k_prov_metal_mps,
        &k_prov_cuda_cublaslt,
        &k_prov_cuda_cutlass,
        &k_prov_metal_0ulp,
        &k_prov_cpu_accel
    };

    if (provider_override && provider_override[0] != '\0' &&
        strcmp(provider_override, "auto") != 0) {
        if (ext && strcmp(ext->name, provider_override) == 0) {
            return provider_matches(ext, dev, mode, weight_dtype) ? ext : NULL;
        }
        for (int i = 0; i < 5; ++i) {
            if (strcmp(builtins[i]->name, provider_override) == 0) {
                return provider_matches(builtins[i], dev, mode, weight_dtype) ? builtins[i] : NULL;
            }
        }
        return NULL;
    }

    if (ext && provider_matches(ext, dev, mode, weight_dtype)) {
        return ext;
    }
    if (mode == KONT_LINEAR_MODE_AUDIT_0ULP) {
        /* Fail-closed: only verified 0-ULP providers may satisfy Audit0ULP. */
        if (provider_matches(&k_prov_metal_0ulp, dev, mode, weight_dtype)) return &k_prov_metal_0ulp;
        if (provider_matches(&k_prov_cpu_accel, dev, mode, weight_dtype))  return &k_prov_cpu_accel;
        return NULL;
    }
    /* FastCommodity: prefer vendor commodity bare-pointer provider first, then built-in fallback. */
    for (int i = 0; i < 5; ++i) {
        if (provider_matches(builtins[i], dev, mode, weight_dtype)) {
            return builtins[i];
        }
    }
    return NULL;
}

int32_t kont_linear_resolve_det_flag(const char *backend_name,
                                     const char *mode_str,
                                     uint32_t weight_dtype) {
    kont_linear_exec_mode_t mode = KONT_LINEAR_MODE_FAST_COMMODITY;
    if (!kont_linear_parse_mode(mode_str, &mode)) return -1;
    kont_backend_id_t dev = resolve_backend_id(backend_name);
    if (dev == KONT_BACKEND_AUTO) return -1;
    const kont_linear_ops_t *ops = kont_linear_select(dev, mode, weight_dtype, NULL);
    if (!ops) return -1;
    return (mode == KONT_LINEAR_MODE_AUDIT_0ULP) ? 1 : 0;
}

const char *kont_linear_active_provider_name(const char *backend_name,
                                             const char *mode_str,
                                             uint32_t weight_dtype) {
    kont_linear_exec_mode_t mode = KONT_LINEAR_MODE_FAST_COMMODITY;
    if (!kont_linear_parse_mode(mode_str, &mode)) return "invalid-mode";
    kont_backend_id_t dev = resolve_backend_id(backend_name);
    if (dev == KONT_BACKEND_AUTO) return "invalid-backend";
    const kont_linear_ops_t *ops = kont_linear_select(dev, mode, weight_dtype, NULL);
    return ops ? ops->name : "unavailable";
}

int32_t kont_linear_active_is_0ulp(const char *backend_name,
                                   const char *mode_str,
                                   uint32_t weight_dtype) {
    kont_linear_exec_mode_t mode = KONT_LINEAR_MODE_FAST_COMMODITY;
    if (!kont_linear_parse_mode(mode_str, &mode)) return 0;
    kont_backend_id_t dev = resolve_backend_id(backend_name);
    if (dev == KONT_BACKEND_AUTO) return 0;
    const kont_linear_ops_t *ops = kont_linear_select(dev, mode, weight_dtype, NULL);
    return (ops && ops->supports_audit_0ulp) ? 1 : 0;
}

/* --- Native C11 Self-Test (mirrors `linear_backend_mode_custody.qnt`) --- */

static int32_t g_selftest_ext_calls = 0;
static int32_t selftest_ext_avail(void) { return 1; }
static int32_t selftest_ext_encode(const kont_linear_gemm_desc_t *desc) {
    if (!desc || !desc->buf_a || !desc->buf_w || !desc->buf_c) return -1;
    g_selftest_ext_calls++;
    return 1;
}

int32_t kont_linear_backend_self_test(void) {
    kont_linear_exec_mode_t m = KONT_LINEAR_MODE_AUDIT_0ULP;
    if (!kont_linear_parse_mode("fast", &m) || m != KONT_LINEAR_MODE_FAST_COMMODITY) return 0;
    if (!kont_linear_parse_mode("commodity", &m) || m != KONT_LINEAR_MODE_FAST_COMMODITY) return 0;
    if (!kont_linear_parse_mode("audit", &m) || m != KONT_LINEAR_MODE_AUDIT_0ULP) return 0;
    if (!kont_linear_parse_mode("0ulp", &m) || m != KONT_LINEAR_MODE_AUDIT_0ULP) return 0;
    if (kont_linear_parse_mode("bogus-mode", &m) != 0) return 0;
    if (kont_linear_resolve_det_flag("cpu", "bogus-mode", KONT_DTYPE_Q4_0) != -1) return 0;

    /* 1. Reject invalid external descriptor (missing encode_gemm). */
    kont_linear_ops_t bad_ext = {
        .id = KONT_LINEAR_PROV_EXTERNAL_C,
        .name = "bad-ext",
        .device_backend = KONT_BACKEND_CPU,
        .supports_audit_0ulp = 0,
        .dtype_mask = KONT_LINEAR_DTYPE_BIT(KONT_DTYPE_Q4_0),
        .available = selftest_ext_avail,
        .encode_gemm = NULL
    };
    if (kont_linear_register_external(&bad_ext) != 0) return 0;

    /* 2. Non-0-ULP external C provider (e.g. MPS/ggml/mlx-c fast) MUST be selected under
     *    FastCommodity and MUST NEVER silently satisfy Audit0ULP. */
    kont_linear_ops_t fast_ext = {
        .id = KONT_LINEAR_PROV_EXTERNAL_C,
        .name = "ext-fast-bareptr-test",
        .device_backend = KONT_BACKEND_CPU,
        .supports_audit_0ulp = 0,
        .dtype_mask = KONT_LINEAR_DTYPE_BIT(KONT_DTYPE_Q4_0),
        .available = selftest_ext_avail,
        .encode_gemm = selftest_ext_encode
    };
    if (kont_linear_register_external(&fast_ext) != 1) return 0;
    const kont_linear_ops_t *p_fast =
        kont_linear_select(KONT_BACKEND_CPU, KONT_LINEAR_MODE_FAST_COMMODITY, KONT_DTYPE_Q4_0, NULL);
    const kont_linear_ops_t *p_audit =
        kont_linear_select(KONT_BACKEND_CPU, KONT_LINEAR_MODE_AUDIT_0ULP, KONT_DTYPE_Q4_0, NULL);
    const kont_linear_ops_t *p_audit_override_bad =
        kont_linear_select(KONT_BACKEND_CPU, KONT_LINEAR_MODE_AUDIT_0ULP, KONT_DTYPE_Q4_0, "ext-fast-bareptr-test");

    int ok = (p_fast != NULL && strcmp(p_fast->name, "ext-fast-bareptr-test") == 0) &&
             (p_audit != NULL && p_audit->supports_audit_0ulp == 1 &&
              strcmp(p_audit->name, "ext-fast-bareptr-test") != 0) &&
             (p_audit_override_bad == NULL);

    /* 3. Verify bare-pointer encode_gemm invocation works with zero copies. */
    float dummy_a = 1.0f, dummy_w = 2.0f, dummy_c = 0.0f;
    g_selftest_ext_calls = 0;
    kont_linear_gemm_desc_t desc = {
        .stream_or_cb = NULL,
        .aux_state = NULL,
        .buf_a = &dummy_a,
        .buf_w = &dummy_w,
        .buf_c = &dummy_c,
        .B = 1u, .N = 1u, .K = 1u,
        .weight_dtype = KONT_DTYPE_Q4_0,
        .mode = KONT_LINEAR_MODE_FAST_COMMODITY,
        .prefill = 0
    };
    if (ok && p_fast->encode_gemm(&desc) != 1) ok = 0;
    if (ok && g_selftest_ext_calls != 1) ok = 0;

    /* 4. On Apple Metal, FastCommodity FP16 resolves to metal-mps-bareptr while
     *    Audit0ULP FP16 strictly resolves to metal-0ulp-native (fail-closed). */
    if (ok && avail_metal() == 1) {
        const kont_linear_ops_t *mp_fast =
            kont_linear_select(KONT_BACKEND_METAL, KONT_LINEAR_MODE_FAST_COMMODITY, KONT_DTYPE_F16, NULL);
        const kont_linear_ops_t *mp_audit =
            kont_linear_select(KONT_BACKEND_METAL, KONT_LINEAR_MODE_AUDIT_0ULP, KONT_DTYPE_F16, NULL);
        const kont_linear_ops_t *mp_bad =
            kont_linear_select(KONT_BACKEND_METAL, KONT_LINEAR_MODE_AUDIT_0ULP, KONT_DTYPE_F16, "metal-mps-bareptr");
        if (!mp_fast || strcmp(mp_fast->name, "metal-mps-bareptr") != 0 ||
            !mp_audit || strcmp(mp_audit->name, "metal-0ulp-native") != 0 ||
            mp_bad != NULL) {
            ok = 0;
        }
    }

    kont_linear_register_external(NULL);
    return ok ? 1 : 0;
}

/* --- Layer-4 Bare-Device-Pointer External Attention Provider Registry --- */

static int attn_provider_matches(const kont_attn_provider_ops_t *ops,
                                 kont_backend_id_t dev,
                                 kont_linear_exec_mode_t mode,
                                 uint32_t attn_kind_bit,
                                 uint32_t kv_dtype) {
    if (!ops || !ops->name || !ops->available) return 0;
    if (ops->device_backend != dev) return 0;
    if (attn_kind_bit == 0u || (ops->attn_kind_mask & attn_kind_bit) == 0u) return 0;
    if (kv_dtype >= (uint32_t)KONT_DTYPE_COUNT) return 0;
    if ((ops->kv_dtype_mask & KONT_LINEAR_DTYPE_BIT(kv_dtype)) == 0u) return 0;
    if (mode == KONT_LINEAR_MODE_AUDIT_0ULP && !ops->supports_audit_0ulp) return 0;
    return ops->available() == 1;
}

int32_t kont_attn_register_external(const kont_attn_provider_ops_t *ops) {
    if (!ops) {
        atomic_store_explicit(&g_external_attn_ops, NULL, memory_order_release);
        return 1;
    }
    if ((ops->id != KONT_ATTN_PROV_EXTERNAL_C &&
         ops->id != KONT_ATTN_PROV_FLASHINFER &&
         ops->id != KONT_ATTN_PROV_CUDNN_SDPA) ||
        !ops->name || ops->name[0] == '\0' ||
        !ops->available || !ops->encode_attn ||
        ops->attn_kind_mask == 0u || ops->kv_dtype_mask == 0u) {
        return 0;
    }
    atomic_store_explicit(&g_external_attn_ops, ops, memory_order_release);
    return 1;
}

const kont_attn_provider_ops_t *kont_attn_get_external(void) {
    return atomic_load_explicit(&g_external_attn_ops, memory_order_acquire);
}

const kont_attn_provider_ops_t *kont_attn_select(kont_backend_id_t dev,
                                                 kont_linear_exec_mode_t mode,
                                                 uint32_t attn_kind_bit,
                                                 uint32_t kv_dtype,
                                                 const char *provider_override) {
    const kont_attn_provider_ops_t *ext = kont_attn_get_external();
    const kont_attn_provider_ops_t *builtins[5] = {
        &k_attn_cuda_flashinfer,
        &k_attn_cuda_cudnn,
        &k_attn_cuda_0ulp,
        &k_attn_metal_0ulp,
        &k_attn_cpu_0ulp
    };
    if (provider_override && provider_override[0] != '\0' &&
        strcmp(provider_override, "auto") != 0) {
        if (ext && strcmp(ext->name, provider_override) == 0) {
            return attn_provider_matches(ext, dev, mode, attn_kind_bit, kv_dtype) ? ext : NULL;
        }
        for (int i = 0; i < 5; ++i) {
            if (strcmp(builtins[i]->name, provider_override) == 0) {
                return attn_provider_matches(builtins[i], dev, mode, attn_kind_bit, kv_dtype) ? builtins[i] : NULL;
            }
        }
        return NULL;
    }
    if (ext && attn_provider_matches(ext, dev, mode, attn_kind_bit, kv_dtype)) return ext;
    if (mode == KONT_LINEAR_MODE_AUDIT_0ULP) {
        if (attn_provider_matches(&k_attn_cuda_0ulp,  dev, mode, attn_kind_bit, kv_dtype)) return &k_attn_cuda_0ulp;
        if (attn_provider_matches(&k_attn_metal_0ulp, dev, mode, attn_kind_bit, kv_dtype)) return &k_attn_metal_0ulp;
        if (attn_provider_matches(&k_attn_cpu_0ulp,   dev, mode, attn_kind_bit, kv_dtype)) return &k_attn_cpu_0ulp;
        return NULL;
    }
    for (int i = 0; i < 5; ++i) {
        if (attn_provider_matches(builtins[i], dev, mode, attn_kind_bit, kv_dtype)) return builtins[i];
    }
    return NULL;
}

const char *kont_attn_active_provider_name(const char *backend_name,
                                           const char *mode_str,
                                           uint32_t attn_kind_bit,
                                           uint32_t kv_dtype) {
    kont_linear_exec_mode_t mode = KONT_LINEAR_MODE_FAST_COMMODITY;
    if (!kont_linear_parse_mode(mode_str, &mode)) return "invalid-mode";
    kont_backend_id_t dev = resolve_backend_id(backend_name);
    if (dev == KONT_BACKEND_AUTO) return "invalid-backend";
    const kont_attn_provider_ops_t *ops = kont_attn_select(dev, mode, attn_kind_bit, kv_dtype, NULL);
    return ops ? ops->name : "unavailable";
}

static int32_t g_selftest_attn_calls = 0;
static int32_t selftest_attn_encode(const kont_attn_provider_desc_t *desc) {
    if (!desc || !desc->q_buf || !desc->kv_slab_buf || !desc->out_buf) return -1;
    g_selftest_attn_calls++;
    return 1;
}

int32_t kont_attn_provider_self_test(void) {
    kont_attn_provider_ops_t bad_ops = {
        .id = KONT_ATTN_PROV_FLASHINFER,
        .name = "bad-flashinfer",
        .device_backend = KONT_BACKEND_CPU,
        .supports_audit_0ulp = 0,
        .attn_kind_mask = KONT_ATTN_KIND_BIT_GQA,
        .kv_dtype_mask = KONT_LINEAR_DTYPE_BIT(KONT_DTYPE_F16),
        .available = selftest_ext_avail,
        .encode_attn = NULL
    };
    if (kont_attn_register_external(&bad_ops) != 0) return 0;

    kont_attn_provider_ops_t fast_fi = {
        .id = KONT_ATTN_PROV_FLASHINFER,
        .name = "ext-flashinfer-test",
        .device_backend = KONT_BACKEND_CPU,
        .supports_audit_0ulp = 0,
        .attn_kind_mask = KONT_ATTN_KIND_BIT_GQA | KONT_ATTN_KIND_BIT_MLA,
        .kv_dtype_mask = KONT_LINEAR_DTYPE_BIT(KONT_DTYPE_F16) | KONT_LINEAR_DTYPE_BIT(KONT_DTYPE_Q8_0),
        .available = selftest_ext_avail,
        .encode_attn = selftest_attn_encode
    };
    if (kont_attn_register_external(&fast_fi) != 1) return 0;

    const kont_attn_provider_ops_t *p_fast =
        kont_attn_select(KONT_BACKEND_CPU, KONT_LINEAR_MODE_FAST_COMMODITY,
                         KONT_ATTN_KIND_BIT_GQA, KONT_DTYPE_Q8_0, NULL);
    const kont_attn_provider_ops_t *p_audit =
        kont_attn_select(KONT_BACKEND_CPU, KONT_LINEAR_MODE_AUDIT_0ULP,
                         KONT_ATTN_KIND_BIT_GQA, KONT_DTYPE_Q8_0, NULL);
    const kont_attn_provider_ops_t *p_audit_bad =
        kont_attn_select(KONT_BACKEND_CPU, KONT_LINEAR_MODE_AUDIT_0ULP,
                         KONT_ATTN_KIND_BIT_GQA, KONT_DTYPE_Q8_0, "ext-flashinfer-test");

    int ok = (p_fast != NULL && strcmp(p_fast->name, "ext-flashinfer-test") == 0) &&
             (p_audit != NULL && p_audit->supports_audit_0ulp == 1 &&
              strcmp(p_audit->name, "cpu-0ulp-native") == 0) &&
             (p_audit_bad == NULL);

    float dq = 1.0f, dkv = 2.0f, dout = 0.0f;
    g_selftest_attn_calls = 0;
    kont_attn_provider_desc_t desc;
    memset(&desc, 0, sizeof(desc));
    desc.q_buf = &dq; desc.kv_slab_buf = &dkv; desc.out_buf = &dout;
    desc.B = 1u; desc.n_heads = 4u; desc.n_kv_heads = 2u; desc.head_dim = 64u;
    desc.attn_kind_bit = KONT_ATTN_KIND_BIT_GQA; desc.kv_dtype = KONT_DTYPE_Q8_0;
    desc.mode = KONT_LINEAR_MODE_FAST_COMMODITY;
    if (ok && p_fast->encode_attn(&desc) != 1) ok = 0;
    if (ok && g_selftest_attn_calls != 1) ok = 0;

    kont_attn_register_external(NULL);
    return ok ? 1 : 0;
}

#if !(defined(KONT_ENABLE_METAL) && defined(__APPLE__))
int32_t kont_linear_mps_register_external(void) { return 0; }
int32_t kont_linear_mps_unregister_external(void) { return kont_linear_register_external(NULL); }
uint64_t kont_linear_mps_dispatch_count(void) { return 0ULL; }
uint64_t kont_linear_mps_fallback_count(void) { return 0ULL; }
void kont_linear_mps_reset_stats(void) {}
int32_t kont_linear_mps_verify_and_bench(uint32_t B, uint32_t hidden_dim,
                                         uint32_t ffn_dim, uint32_t iters,
                                         double *out_mps_ms, double *out_audit_ms,
                                         float *out_max_abs_diff) {
    (void)B; (void)hidden_dim; (void)ffn_dim; (void)iters;
    if (out_mps_ms) *out_mps_ms = 0.0;
    if (out_audit_ms) *out_audit_ms = 0.0;
    if (out_max_abs_diff) *out_max_abs_diff = 0.0f;
    return 0;
}
int32_t kont_linear_mps_bench_real_model(const kont_model_t *m, uint32_t B, uint32_t iters,
                                         double *out_mps_ms, double *out_audit_ms,
                                         float *out_max_abs_diff, uint64_t *out_ext_dispatches) {
    (void)m; (void)B; (void)iters;
    if (out_mps_ms) *out_mps_ms = 0.0;
    if (out_audit_ms) *out_audit_ms = 0.0;
    if (out_max_abs_diff) *out_max_abs_diff = 0.0f;
    if (out_ext_dispatches) *out_ext_dispatches = 0ULL;
    return 0;
}
#endif
