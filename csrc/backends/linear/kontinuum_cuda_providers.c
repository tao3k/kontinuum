/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Layer-4 Dynamic Shared-Library Provider Loader & Dynamic `cuBLASLt`
 * Bare-Device-Pointer Bridge (`csrc/backends/linear/kontinuum_cuda_providers.c`).
 *
 * Zero compile-time dependency on NVIDIA CUDA/cuBLASLt/CUTLASS/FlashInfer SDKs:
 *   - Uses POSIX `dlopen`/`dlsym`/`dlclose` for dynamic runtime loading.
 *   - Strictly fail-closed under `Audit0ULP` (`supports_audit_0ulp = 0` for
 *     commodity bridges; unverified plugins claiming 0-ULP are rejected).
 *   - Keeps native CUDA compute kernel registry strictly frozen at 93u.
 */

#include "kont_provider_plugin.h"

#include <stdatomic.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#if defined(__unix__) || defined(__APPLE__)
#include <dlfcn.h>
#define KONT_HAS_DLOPEN 1
#else
#define KONT_HAS_DLOPEN 0
#endif

/* =========================================================================
 * Pure C11 Fail-Closed Plugin Descriptor Validator (CBMC #41 Verified)
 * ========================================================================= */

static int32_t validate_linear_ops(const kont_linear_ops_t *ops,
                                   int32_t audit_0ulp_probe_passed) {
    if (!ops || !ops->name || ops->name[0] == '\0') return 0;
    if (ops->dtype_mask == 0u) return 0;
    if (!ops->encode_gemm) return 0;
    if (ops->device_backend >= KONT_BACKEND_COUNT) return 0;
    if (ops->supports_audit_0ulp != 0 && audit_0ulp_probe_passed == 0) {
        return 0; /* Fail-closed: unprobed plugin MUST NOT claim Audit0ULP */
    }
    return 1;
}

static int32_t validate_attn_ops(const kont_attn_provider_ops_t *ops,
                                 int32_t audit_0ulp_probe_passed) {
    if (!ops || !ops->name || ops->name[0] == '\0') return 0;
    if (ops->attn_kind_mask == 0u || ops->kv_dtype_mask == 0u) return 0;
    if (!ops->encode_attn) return 0;
    if (ops->device_backend >= KONT_BACKEND_COUNT) return 0;
    if (ops->supports_audit_0ulp != 0 && audit_0ulp_probe_passed == 0) {
        return 0; /* Fail-closed: unprobed plugin MUST NOT claim Audit0ULP */
    }
    return 1;
}

int32_t kont_provider_validate_plugin_desc(const kont_provider_plugin_desc_t *desc,
                                           int32_t audit_0ulp_probe_passed) {
    if (!desc) return 0;
    if (desc->magic != KONT_PROVIDER_PLUGIN_MAGIC) return 0;
    if (desc->abi_version != KONT_PROVIDER_PLUGIN_ABI_V1) return 0;
    if (desc->struct_size != (uint32_t)sizeof(kont_provider_plugin_desc_t)) return 0;
    if ((desc->flags & ~KONT_PROVIDER_FLAG_KNOWN_MASK) != 0u) return 0;
    if (!desc->plugin_name || desc->plugin_name[0] == '\0') return 0;
    if (!desc->linear_ops && !desc->attn_ops) return 0;
    if (desc->linear_ops) {
        if ((desc->flags & KONT_PROVIDER_FLAG_LINEAR) == 0u) return 0;
        if (!validate_linear_ops(desc->linear_ops, audit_0ulp_probe_passed)) return 0;
    }
    if (desc->attn_ops) {
        if ((desc->flags & KONT_PROVIDER_FLAG_ATTN) == 0u) return 0;
        if (!validate_attn_ops(desc->attn_ops, audit_0ulp_probe_passed)) return 0;
    }
    return 1;
}

#ifndef KONT_CBMC_VALIDATE_ONLY

/* =========================================================================
 * Dynamic Shared-Library Plugin Table (Bounded Capacity, Zero-Leak Unload)
 * ========================================================================= */

typedef struct {
    void                           *dl_handle;
    char                            name[64];
    const kont_linear_ops_t        *linear_ops;
    const kont_attn_provider_ops_t *attn_ops;
    void                          (*shutdown)(void);
} kont_loaded_plugin_t;

static kont_loaded_plugin_t g_loaded_plugins[KONT_PROVIDER_MAX_PLUGINS];
static uint32_t             g_loaded_plugin_count = 0u;

int32_t kont_provider_load_plugin_so(const char *so_path) {
#if !KONT_HAS_DLOPEN
    (void)so_path;
    return 0;
#else
    if (!so_path || so_path[0] == '\0') return 0;
    if (g_loaded_plugin_count >= KONT_PROVIDER_MAX_PLUGINS) return 0;

    void *handle = dlopen(so_path, RTLD_NOW | RTLD_LOCAL);
    if (!handle) return 0;

    void *sym = dlsym(handle, "kont_provider_plugin_init_v1");
    if (!sym) {
        dlclose(handle);
        return 0;
    }

    kont_provider_plugin_init_v1_fn init_fn = NULL;
    memcpy(&init_fn, &sym, sizeof(init_fn));

    kont_provider_plugin_desc_t desc;
    memset(&desc, 0, sizeof(desc));
    if (!init_fn || init_fn(&desc) != 1) {
        dlclose(handle);
        return 0;
    }

    /* Unprobed dynamic plugins are strictly disallowed from claiming Audit0ULP. */
    if (!kont_provider_validate_plugin_desc(&desc, 0)) {
        if (desc.shutdown) desc.shutdown();
        dlclose(handle);
        return 0;
    }

    if (desc.linear_ops && !kont_linear_register_external(desc.linear_ops)) {
        if (desc.shutdown) desc.shutdown();
        dlclose(handle);
        return 0;
    }
    if (desc.attn_ops && !kont_attn_register_external(desc.attn_ops)) {
        if (desc.linear_ops && kont_linear_get_external() == desc.linear_ops) {
            kont_linear_register_external(NULL);
        }
        if (desc.shutdown) desc.shutdown();
        dlclose(handle);
        return 0;
    }

    kont_loaded_plugin_t *slot = &g_loaded_plugins[g_loaded_plugin_count++];
    slot->dl_handle  = handle;
    slot->linear_ops = desc.linear_ops;
    slot->attn_ops   = desc.attn_ops;
    slot->shutdown   = desc.shutdown;
    snprintf(slot->name, sizeof(slot->name), "%s", desc.plugin_name);
    return 1;
#endif
}

int32_t kont_provider_load_plugin_list(const char *colon_paths, int32_t fail_closed) {
    if (!colon_paths || colon_paths[0] == '\0') return 0;
    int32_t loaded = 0;
    const char *p = colon_paths;
    while (*p != '\0') {
        const char *sep = strchr(p, ':');
        size_t len = sep ? (size_t)(sep - p) : strlen(p);
        if (len > 0u) {
            char buf[512];
            if (len >= sizeof(buf)) {
                if (fail_closed) {
                    kont_provider_unload_all_plugins();
                    return -1;
                }
            } else {
                memcpy(buf, p, len);
                buf[len] = '\0';
                if (kont_provider_load_plugin_so(buf)) {
                    loaded++;
                } else if (fail_closed) {
                    kont_provider_unload_all_plugins();
                    return -1;
                }
            }
        }
        if (!sep) break;
        p = sep + 1;
    }
    return loaded;
}

int32_t kont_provider_unload_all_plugins(void) {
    while (g_loaded_plugin_count > 0u) {
        kont_loaded_plugin_t *slot = &g_loaded_plugins[--g_loaded_plugin_count];
        if (slot->linear_ops && kont_linear_get_external() == slot->linear_ops) {
            kont_linear_register_external(NULL);
        }
        if (slot->attn_ops && kont_attn_get_external() == slot->attn_ops) {
            kont_attn_register_external(NULL);
        }
        if (slot->shutdown) slot->shutdown();
#if KONT_HAS_DLOPEN
        if (slot->dl_handle) dlclose(slot->dl_handle);
#endif
        memset(slot, 0, sizeof(*slot));
    }
    return 1;
}

uint32_t kont_provider_loaded_plugin_count(void) {
    return g_loaded_plugin_count;
}

const char *kont_provider_loaded_plugin_name(uint32_t idx) {
    if (idx >= g_loaded_plugin_count) return "";
    return g_loaded_plugins[idx].name;
}

/* =========================================================================
 * Built-In Dynamic `libcublasLt.so` Bare-`CUdeviceptr` Bridge
 * (Zero Compile-Time CUDA Header / Library Dependency; FastCommodity Only)
 * ========================================================================= */

typedef void *kont_cublaslt_handle_t;
typedef void *kont_cublaslt_matmul_desc_t;
typedef void *kont_cublaslt_matrix_layout_t;

/* NVIDIA CUDA library ABI constants (stable across CUDA 11/12/13). */
#define KONT_CUDA_R_16F              2
#define KONT_CUDA_R_32F              0
#define KONT_CUBLAS_COMPUTE_32F      68
#define KONT_CUBLAS_OP_N             0
#define KONT_CUBLAS_OP_T             1
#define KONT_CUBLASLT_MATMUL_TRANSA  3
#define KONT_CUBLASLT_MATMUL_TRANSB  4

typedef int (*fn_cublaslt_create_t)(kont_cublaslt_handle_t *);
typedef int (*fn_cublaslt_destroy_t)(kont_cublaslt_handle_t);
typedef int (*fn_cublaslt_matmul_desc_create_t)(kont_cublaslt_matmul_desc_t *, int, int);
typedef int (*fn_cublaslt_matmul_desc_destroy_t)(kont_cublaslt_matmul_desc_t);
typedef int (*fn_cublaslt_matmul_desc_set_attr_t)(kont_cublaslt_matmul_desc_t, int, const void *, size_t);
typedef int (*fn_cublaslt_layout_create_t)(kont_cublaslt_matrix_layout_t *, int, uint64_t, uint64_t, int64_t);
typedef int (*fn_cublaslt_layout_destroy_t)(kont_cublaslt_matrix_layout_t);
typedef int (*fn_cublaslt_matmul_t)(kont_cublaslt_handle_t, kont_cublaslt_matmul_desc_t,
                                    const void *, const void *, kont_cublaslt_matrix_layout_t,
                                    const void *, kont_cublaslt_matrix_layout_t,
                                    const void *, const void *, kont_cublaslt_matrix_layout_t,
                                    void *, kont_cublaslt_matrix_layout_t,
                                    const void *, void *, size_t, void *);

typedef struct {
    void                              *dl_handle;
    kont_cublaslt_handle_t             lt_handle;
    fn_cublaslt_create_t               create;
    fn_cublaslt_destroy_t              destroy;
    fn_cublaslt_matmul_desc_create_t   desc_create;
    fn_cublaslt_matmul_desc_destroy_t  desc_destroy;
    fn_cublaslt_matmul_desc_set_attr_t desc_set_attr;
    fn_cublaslt_layout_create_t        layout_create;
    fn_cublaslt_layout_destroy_t       layout_destroy;
    fn_cublaslt_matmul_t               matmul;
    int32_t                            ready;
} kont_cublaslt_dyn_t;

static kont_cublaslt_dyn_t g_cublaslt = {0};
static _Atomic uint64_t    g_cublaslt_dispatches = 0ULL;

static int32_t cublaslt_dyn_available(void) {
    return (g_cublaslt.ready && kont_backend_available("cuda")) ? 1 : 0;
}

static int32_t cublaslt_dyn_encode_gemm(const kont_linear_gemm_desc_t *desc) {
    if (!desc || !g_cublaslt.ready || !desc->buf_a || !desc->buf_w || !desc->buf_c) return -1;
    /* Defense-in-depth fail-closed custody: NEVER execute under Audit0ULP! */
    if (desc->mode == KONT_LINEAR_MODE_AUDIT_0ULP) return 0;
    if (desc->B < 8u || desc->N == 0u || desc->K == 0u) return 0;

    int w_type = (desc->weight_dtype == (uint32_t)KONT_DTYPE_F32) ? KONT_CUDA_R_32F
               : (desc->weight_dtype == (uint32_t)KONT_DTYPE_F16) ? KONT_CUDA_R_16F
               : -1;
    if (w_type < 0) return 0;

    /* Row-major C[B,N] = A[B,K] * W[N,K]^T is column-major C^T[N,B] = W^T[N,K] * A^T[K,B]
     * with transA = T on W(K,N) and transB = N on A(K,B). */
    kont_cublaslt_matmul_desc_t op_desc = NULL;
    kont_cublaslt_matrix_layout_t lay_w = NULL, lay_a = NULL, lay_c = NULL;
    int status = g_cublaslt.desc_create(&op_desc, KONT_CUBLAS_COMPUTE_32F, KONT_CUDA_R_32F);
    int op_t = KONT_CUBLAS_OP_T;
    int op_n = KONT_CUBLAS_OP_N;
    if (status == 0) status = g_cublaslt.desc_set_attr(op_desc, KONT_CUBLASLT_MATMUL_TRANSA, &op_t, sizeof(op_t));
    if (status == 0) status = g_cublaslt.desc_set_attr(op_desc, KONT_CUBLASLT_MATMUL_TRANSB, &op_n, sizeof(op_n));
    if (status == 0) status = g_cublaslt.layout_create(&lay_w, w_type, desc->K, desc->N, (int64_t)desc->K);
    if (status == 0) status = g_cublaslt.layout_create(&lay_a, KONT_CUDA_R_32F, desc->K, desc->B, (int64_t)desc->K);
    if (status == 0) status = g_cublaslt.layout_create(&lay_c, KONT_CUDA_R_32F, desc->N, desc->B, (int64_t)desc->N);

    float alpha = 1.0f, beta = 0.0f;
    if (status == 0) {
        status = g_cublaslt.matmul(g_cublaslt.lt_handle, op_desc,
                                   &alpha, desc->buf_w, lay_w, desc->buf_a, lay_a,
                                   &beta, desc->buf_c, lay_c, desc->buf_c, lay_c,
                                   NULL, NULL, 0u, desc->stream_or_cb);
    }
    if (lay_c)   g_cublaslt.layout_destroy(lay_c);
    if (lay_a)   g_cublaslt.layout_destroy(lay_a);
    if (lay_w)   g_cublaslt.layout_destroy(lay_w);
    if (op_desc) g_cublaslt.desc_destroy(op_desc);

    if (status != 0) return 0; /* Fall back cleanly to built-in CUDA kernel */
    atomic_fetch_add_explicit(&g_cublaslt_dispatches, 1ULL, memory_order_relaxed);
    return 1;
}

static const kont_linear_ops_t k_cublaslt_dyn_ops = {
    .id                  = KONT_LINEAR_PROV_CUDA_CUBLASLT,
    .name                = "cuda-cublaslt-dlopen",
    .device_backend      = KONT_BACKEND_CUDA,
    .supports_audit_0ulp = 0,
    .dtype_mask          = KONT_LINEAR_DTYPE_BIT(KONT_DTYPE_F32) |
                           KONT_LINEAR_DTYPE_BIT(KONT_DTYPE_F16),
    .available           = cublaslt_dyn_available,
    .encode_gemm         = cublaslt_dyn_encode_gemm
};

#if KONT_HAS_DLOPEN
static int load_sym(void *handle, const char *name, void *out_fn, size_t sz) {
    void *s = dlsym(handle, name);
    if (!s) return 0;
    memcpy(out_fn, &s, sz);
    return 1;
}
#endif

int32_t kont_linear_cuda_cublaslt_register_dynamic(const char *cublaslt_so_path) {
#if !KONT_HAS_DLOPEN
    (void)cublaslt_so_path;
    return 0;
#else
    if (g_cublaslt.ready) return 1;
    const char *candidates[4] = { NULL, "libcublasLt.so.12", "libcublasLt.so.11", "libcublasLt.so" };
    int start_i = (cublaslt_so_path && cublaslt_so_path[0] != '\0') ? 0 : 1;
    candidates[0] = cublaslt_so_path;

    void *handle = NULL;
    for (int i = start_i; i < 4; ++i) {
        if (!candidates[i]) continue;
        handle = dlopen(candidates[i], RTLD_NOW | RTLD_LOCAL);
        if (handle) break;
    }
    if (!handle) return 0;

    kont_cublaslt_dyn_t tmp;
    memset(&tmp, 0, sizeof(tmp));
    tmp.dl_handle = handle;
    int ok =
        load_sym(handle, "cublasLtCreate", &tmp.create, sizeof(tmp.create)) &&
        load_sym(handle, "cublasLtDestroy", &tmp.destroy, sizeof(tmp.destroy)) &&
        load_sym(handle, "cublasLtMatmulDescCreate", &tmp.desc_create, sizeof(tmp.desc_create)) &&
        load_sym(handle, "cublasLtMatmulDescDestroy", &tmp.desc_destroy, sizeof(tmp.desc_destroy)) &&
        load_sym(handle, "cublasLtMatmulDescSetAttribute", &tmp.desc_set_attr, sizeof(tmp.desc_set_attr)) &&
        load_sym(handle, "cublasLtMatrixLayoutCreate", &tmp.layout_create, sizeof(tmp.layout_create)) &&
        load_sym(handle, "cublasLtMatrixLayoutDestroy", &tmp.layout_destroy, sizeof(tmp.layout_destroy)) &&
        load_sym(handle, "cublasLtMatmul", &tmp.matmul, sizeof(tmp.matmul));
    if (!ok || tmp.create(&tmp.lt_handle) != 0) {
        dlclose(handle);
        return 0;
    }
    tmp.ready = 1;
    g_cublaslt = tmp;
    if (!kont_linear_register_external(&k_cublaslt_dyn_ops)) {
        kont_linear_cuda_cublaslt_unregister_dynamic();
        return 0;
    }
    return 1;
#endif
}

int32_t kont_linear_cuda_cublaslt_unregister_dynamic(void) {
    if (kont_linear_get_external() == &k_cublaslt_dyn_ops) {
        kont_linear_register_external(NULL);
    }
    if (g_cublaslt.ready && g_cublaslt.destroy && g_cublaslt.lt_handle) {
        g_cublaslt.destroy(g_cublaslt.lt_handle);
    }
#if KONT_HAS_DLOPEN
    if (g_cublaslt.dl_handle) dlclose(g_cublaslt.dl_handle);
#endif
    memset(&g_cublaslt, 0, sizeof(g_cublaslt));
    return 1;
}

uint64_t kont_linear_cuda_cublaslt_dispatch_count(void) {
    return atomic_load_explicit(&g_cublaslt_dispatches, memory_order_acquire);
}

/* =========================================================================
 * Portable C11 Self-Test (ABI Negative Controls + Live `dlopen` Plugin Test)
 * ========================================================================= */

static int32_t dummy_encode_gemm(const kont_linear_gemm_desc_t *d) { (void)d; return 1; }

int32_t kont_provider_plugin_self_test(const char *ref_plugin_so_path) {
    /* 1. Fail-closed descriptor validation negative controls. */
    kont_linear_ops_t fake_lin = {
        .id = KONT_LINEAR_PROV_CUDA_CUTLASS,
        .name = "test-cutlass",
        .device_backend = KONT_BACKEND_CUDA,
        .supports_audit_0ulp = 0,
        .dtype_mask = KONT_LINEAR_DTYPE_BIT(KONT_DTYPE_F16),
        .available = NULL,
        .encode_gemm = dummy_encode_gemm
    };
    kont_provider_plugin_desc_t good = {
        .magic = KONT_PROVIDER_PLUGIN_MAGIC,
        .abi_version = KONT_PROVIDER_PLUGIN_ABI_V1,
        .struct_size = (uint32_t)sizeof(kont_provider_plugin_desc_t),
        .flags = KONT_PROVIDER_FLAG_LINEAR | KONT_PROVIDER_FLAG_CUDA_BAREPTR,
        .plugin_name = "test-plugin",
        .linear_ops = &fake_lin,
        .attn_ops = NULL,
        .shutdown = NULL
    };
    if (!kont_provider_validate_plugin_desc(&good, 0)) return 0;

    kont_provider_plugin_desc_t bad_magic = good;
    bad_magic.magic = 0xDEADBEEFu;
    if (kont_provider_validate_plugin_desc(&bad_magic, 0)) return 0;

    kont_provider_plugin_desc_t bad_ver = good;
    bad_ver.abi_version = 99u;
    if (kont_provider_validate_plugin_desc(&bad_ver, 0)) return 0;

    kont_provider_plugin_desc_t bad_sz = good;
    bad_sz.struct_size = 16u;
    if (kont_provider_validate_plugin_desc(&bad_sz, 0)) return 0;

    kont_provider_plugin_desc_t bad_flags = good;
    bad_flags.flags |= (1u << 15);
    if (kont_provider_validate_plugin_desc(&bad_flags, 0)) return 0;

    /* Unprobed plugin claiming Audit0ULP MUST be rejected fail-closed! */
    kont_linear_ops_t fake_audit = fake_lin;
    fake_audit.supports_audit_0ulp = 1;
    kont_provider_plugin_desc_t forged_audit = good;
    forged_audit.linear_ops = &fake_audit;
    if (kont_provider_validate_plugin_desc(&forged_audit, 0)) return 0;
    if (!kont_provider_validate_plugin_desc(&forged_audit, 1)) return 0;

    /* Missing shared library MUST fail closed cleanly. */
    if (kont_provider_load_plugin_so("/nonexistent/kontinuum_missing_plugin.so") != 0) return 0;
    if (kont_provider_load_plugin_list("/nonexistent/kontinuum_missing_plugin.so", 1) != -1) return 0;

    /* 2. If a real compiled reference shared-library plugin was passed, `dlopen` it live! */
    if (ref_plugin_so_path && ref_plugin_so_path[0] != '\0') {
        if (!kont_provider_load_plugin_so(ref_plugin_so_path)) return 0;
        if (kont_provider_loaded_plugin_count() != 1u) {
            kont_provider_unload_all_plugins();
            return 0;
        }
        const kont_linear_ops_t *ext_lin = kont_linear_get_external();
        const kont_attn_provider_ops_t *ext_attn = kont_attn_get_external();
        if (!ext_lin || !ext_attn) {
            kont_provider_unload_all_plugins();
            return 0;
        }
        /* Audit0ULP MUST NEVER select the FastCommodity external plugin! */
        if (ext_lin->supports_audit_0ulp != 0 || ext_attn->supports_audit_0ulp != 0) {
            kont_provider_unload_all_plugins();
            return 0;
        }
        /* Exercise bare-pointer FastCommodity dispatch & Audit0ULP fail-closed refusal! */
        float a_buf[4] = { 1.0f, 2.0f, 3.0f, 4.0f };
        float w_buf[4] = { 1.0f, 0.0f, 0.0f, 1.0f };
        float c_buf[4] = { 0.0f, 0.0f, 0.0f, 0.0f };
        kont_linear_gemm_desc_t gd = {
            .stream_or_cb = NULL, .aux_state = NULL,
            .buf_a = a_buf, .buf_w = w_buf, .buf_c = c_buf,
            .B = 2u, .N = 2u, .K = 2u, .weight_dtype = (uint32_t)KONT_DTYPE_F32,
            .mode = KONT_LINEAR_MODE_FAST_COMMODITY, .prefill = 1
        };
        if (ext_lin->encode_gemm(&gd) != 1) {
            kont_provider_unload_all_plugins();
            return 0;
        }
        gd.mode = KONT_LINEAR_MODE_AUDIT_0ULP;
        if (ext_lin->encode_gemm(&gd) != 0) {
            kont_provider_unload_all_plugins();
            return 0;
        }
        kont_attn_provider_desc_t ad;
        memset(&ad, 0, sizeof(ad));
        ad.q_buf = a_buf; ad.kv_slab_buf = w_buf; ad.out_buf = c_buf;
        ad.B = 2u; ad.n_heads = 4u; ad.n_kv_heads = 2u; ad.head_dim = 64u;
        ad.attn_kind_bit = KONT_ATTN_KIND_BIT_GQA;
        ad.kv_dtype = (uint32_t)KONT_DTYPE_F16;
        ad.mode = KONT_LINEAR_MODE_FAST_COMMODITY;
        if (ext_attn->encode_attn(&ad) != 1) {
            kont_provider_unload_all_plugins();
            return 0;
        }
        ad.mode = KONT_LINEAR_MODE_AUDIT_0ULP;
        if (ext_attn->encode_attn(&ad) != 0) {
            kont_provider_unload_all_plugins();
            return 0;
        }
        kont_provider_unload_all_plugins();
        if (kont_provider_loaded_plugin_count() != 0u ||
            kont_linear_get_external() != NULL ||
            kont_attn_get_external() != NULL) {
            return 0;
        }
    }
    return 1;
}

#endif /* !KONT_CBMC_VALIDATE_ONLY */
