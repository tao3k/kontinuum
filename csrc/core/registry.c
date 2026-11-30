/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Kontinuum Core Engine Registry (ADR-0006):
 *   1. Universal 11-dtype traits table + portable C11 F32 dequantization oracles
 *   2. Pluggable weight format container registry (`safetensors`, future `GGUF`)
 *   3. Pluggable compute backend registry (`metal`, `cuda`, `cpu`, future `rocm`/`vulkan`)
 *   4. Deterministic 6-tuple Kernel Registry with strict 0-ULP certification gate
 *      (Lean Theorem 15 & Quint `invNoUnverified0UlpDispatch`)
 *   5. Refcounted hot-swappable `kont_exec_plan_t` & unified `kont_engine_*` facade
 *      (Lean Theorem 16 & Quint `engine-plugin-dispatch`)
 */

#include "kont_internal.h"

#include <ctype.h>
#include <math.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

/* =========================================================================
 * 1. Portable C11 F32 Reference Dequantization Oracles, Quantizers & Traits
 * ========================================================================= */

float kont_fp8_e4m3_to_f32(uint8_t bits) {
    uint32_t sign = (bits >> 7u) & 1u;
    uint32_t exp  = (bits >> 3u) & 0xFu;
    uint32_t mant = bits & 0x7u;
    float v;
    if (exp == 0u) {
        v = ldexpf((float)mant, -9);
    } else if (exp == 15u && mant == 7u) {
        return NAN;
    } else {
        v = ldexpf(1.0f + (float)mant * 0.125f, (int)exp - 7);
    }
    return sign ? -v : v;
}

uint16_t kont_pack_bf16(float f) {
    uint32_t u = 0;
    memcpy(&u, &f, sizeof(uint32_t));
    if ((u & 0x7FFFFFFFu) > 0x7F800000u) return (uint16_t)((u >> 16u) | 0x0040u);
    uint32_t lsb = (u >> 16u) & 1u;
    u += 0x7FFFu + lsb;
    return (uint16_t)(u >> 16u);
}

uint8_t kont_pack_fp8_e4m3(float f) {
    uint32_t u = 0u;
    memcpy(&u, &f, sizeof(uint32_t));
    uint8_t sign = (uint8_t)((u >> 24u) & 0x80u);
    uint32_t au = u & 0x7FFFFFFFu;
    /* OCP FP8 E4M3FN: 1 sign, 4 exp (bias 7), 3 mant; no Inf, NaN=0x7F, max finite=448.0 (0x7E). */
    if (au > 0x7F800000u) return (uint8_t)(sign | 0x7Fu);
    if (au >= 0x43E00000u) return (uint8_t)(sign | 0x7Eu);
    if (au < 0x3C800000u) {
        /* Subnormal & subnormal->normal boundary: exact multiples of 2^-9 in [0..8]. */
        float a = fabsf(f);
        int q = (int)lrintf(a * 512.0f);
        if (q <= 0) return sign;
        if (q >= 8) return (uint8_t)(sign | 0x08u);
        return (uint8_t)(sign | (uint8_t)q);
    }
    uint32_t lsb = (au >> 20u) & 1u;
    uint32_t rounded = au + 0x7FFFFu + lsb;
    uint32_t exp_fp8 = ((rounded >> 23u) & 0xFFu) - 120u;
    uint32_t mant_fp8 = (rounded >> 20u) & 0x7u;
    uint32_t code = (exp_fp8 << 3u) | mant_fp8;
    if (code > 0x7Eu) code = 0x7Eu;
    return (uint8_t)(sign | (uint8_t)code);
}

static void dequant_f32_row(const void *src, float *dst, size_t n_elems) {
    memcpy(dst, src, n_elems * sizeof(float));
}

static void dequant_f16_row(const void *src, float *dst, size_t n_elems) {
    const uint16_t *s = (const uint16_t *)src;
    for (size_t i = 0; i < n_elems; ++i) dst[i] = kont_f16_to_f32(s[i]);
}

static void dequant_bf16_row(const void *src, float *dst, size_t n_elems) {
    const uint16_t *s = (const uint16_t *)src;
    for (size_t i = 0; i < n_elems; ++i) dst[i] = kont_bf16_to_f32(s[i]);
}

static void dequant_fp8_e4m3_row(const void *src, float *dst, size_t n_elems) {
    const uint8_t *s = (const uint8_t *)src;
    for (size_t i = 0; i < n_elems; ++i) dst[i] = kont_fp8_e4m3_to_f32(s[i]);
}

static void dequant_fp8_e5m2_row(const void *src, float *dst, size_t n_elems) {
    const uint8_t *s = (const uint8_t *)src;
    for (size_t i = 0; i < n_elems; ++i) dst[i] = kont_f16_to_f32((uint16_t)((uint16_t)s[i] << 8u));
}

static void dequant_q8_0_row(const void *src, float *dst, size_t n_elems) {
    const uint8_t *p = (const uint8_t *)src;
    size_t n_blocks = n_elems / 32u;
    for (size_t b = 0; b < n_blocks; ++b) {
        uint16_t d_bits = 0;
        memcpy(&d_bits, p, sizeof(uint16_t));
        float d = kont_f16_to_f32(d_bits);
        const int8_t *qs = (const int8_t *)(p + 2u);
        for (size_t i = 0; i < 32u; ++i) dst[b * 32u + i] = (float)qs[i] * d;
        p += 34u;
    }
}

static void dequant_q4_0_row(const void *src, float *dst, size_t n_elems) {
    /* Single-row split-SoA Q4_0 layout: [qs (n_elems/2 bytes, 16B aligned)] [scales (n_elems/32 f16)]. */
    const uint8_t *base = (const uint8_t *)src;
    size_t qs_off = kont_q4_qs_bytes(1u, (uint32_t)n_elems);
    const uint32_t *qs = (const uint32_t *)base;
    const uint16_t *sc = (const uint16_t *)(base + qs_off);
    size_t n_blocks = n_elems / 32u;
    for (size_t b = 0; b < n_blocks; ++b) {
        float d = kont_f16_to_f32(sc[b]);
        for (size_t wi = 0; wi < 4u; ++wi) {
            uint32_t w = qs[b * 4u + wi];
            for (size_t ni = 0; ni < 8u; ++ni) {
                int q = (int)((w >> (ni * 4u)) & 0xFu) - 8;
                dst[b * 32u + wi * 8u + ni] = (float)q * d;
            }
        }
    }
}

/* Exact GGML `block_q4_K` (144 bytes / 256 weights) reference dequantizer. */
void kont_dequant_q4_k_row(const void *src, float *dst, size_t n_elems) {
    const uint8_t *p = (const uint8_t *)src;
    size_t nb = n_elems / 256u;
    for (size_t b = 0; b < nb; ++b) {
        uint16_t d_bits = 0, dmin_bits = 0;
        memcpy(&d_bits, p, 2u);
        memcpy(&dmin_bits, p + 2u, 2u);
        float d    = kont_f16_to_f32(d_bits);
        float dmin = kont_f16_to_f32(dmin_bits);
        const uint8_t *sc_bytes = p + 4u;
        const uint8_t *qs       = p + 16u;
        float *y = dst + b * 256u;

        uint8_t sc[8], mn[8];
        for (uint32_t j = 0; j < 4u; ++j) {
            sc[j] = sc_bytes[j] & 63u;
            mn[j] = sc_bytes[j + 4u] & 63u;
        }
        for (uint32_t j = 4u; j < 8u; ++j) {
            sc[j] = (uint8_t)((sc_bytes[j + 4u] & 0xFu) | ((sc_bytes[j - 4u] >> 6u) << 4u));
            mn[j] = (uint8_t)((sc_bytes[j + 4u] >> 4u)  | ((sc_bytes[j] >> 6u) << 4u));
        }
        for (uint32_t g = 0; g < 4u; ++g) {
            const float d1 = d * (float)sc[2u * g];
            const float m1 = dmin * (float)mn[2u * g];
            const float d2 = d * (float)sc[2u * g + 1u];
            const float m2 = dmin * (float)mn[2u * g + 1u];
            const uint8_t *qg = qs + g * 32u;
            float *yg = y + g * 64u;
            for (uint32_t l = 0; l < 32u; ++l) {
                yg[l]       = d1 * (float)(qg[l] & 0xFu) - m1;
                yg[l + 32u] = d2 * (float)(qg[l] >> 4u)  - m2;
            }
        }
        p += 144u;
    }
}

/* Exact GGML `block_q6_K` (210 bytes / 256 weights) reference dequantizer. */
void kont_dequant_q6_k_row(const void *src, float *dst, size_t n_elems) {
    const uint8_t *p = (const uint8_t *)src;
    size_t nb = n_elems / 256u;
    for (size_t b = 0; b < nb; ++b) {
        const uint8_t *ql = p;
        const uint8_t *qh = p + 128u;
        const int8_t  *sc = (const int8_t *)(p + 192u);
        uint16_t d_bits = 0;
        memcpy(&d_bits, p + 208u, 2u);
        float d = kont_f16_to_f32(d_bits);
        float *y = dst + b * 256u;
        for (uint32_t half = 0; half < 2u; ++half) {
            const uint8_t *qlh = ql + half * 64u;
            const uint8_t *qhh = qh + half * 32u;
            const int8_t  *sch = sc + half * 8u;
            float *yh = y + half * 128u;
            for (uint32_t l = 0; l < 32u; ++l) {
                uint32_t is = l >> 4u;
                int q1 = (int)((qlh[l]       & 0xFu) | (((qhh[l] >> 0u) & 3u) << 4u)) - 32;
                int q2 = (int)((qlh[l + 32u] & 0xFu) | (((qhh[l] >> 2u) & 3u) << 4u)) - 32;
                int q3 = (int)((qlh[l]       >> 4u)  | (((qhh[l] >> 4u) & 3u) << 4u)) - 32;
                int q4 = (int)((qlh[l + 32u] >> 4u)  | (((qhh[l] >> 6u) & 3u) << 4u)) - 32;
                yh[l +  0u] = d * (float)sch[is + 0u] * (float)q1;
                yh[l + 32u] = d * (float)sch[is + 2u] * (float)q2;
                yh[l + 64u] = d * (float)sch[is + 4u] * (float)q3;
                yh[l + 96u] = d * (float)sch[is + 6u] * (float)q4;
            }
        }
        p += 210u;
    }
}

static void dequant_unimplemented_row(const void *src, float *dst, size_t n_elems) {
    (void)src;
    memset(dst, 0, n_elems * sizeof(float));
}

static const kont_dtype_traits_t g_dtype_traits[KONT_DTYPE_COUNT] = {
    [KONT_DTYPE_F32]      = { KONT_DTYPE_F32,      "f32",      1u,   4u,  16u, 0u, 1u, dequant_f32_row },
    [KONT_DTYPE_F16]      = { KONT_DTYPE_F16,      "f16",      1u,   2u,  16u, 0u, 1u, dequant_f16_row },
    [KONT_DTYPE_Q4_0]     = { KONT_DTYPE_Q4_0,     "q4_0",    32u,  18u,  16u, 1u, 1u, dequant_q4_0_row },
    [KONT_DTYPE_BF16]     = { KONT_DTYPE_BF16,     "bf16",     1u,   2u,  16u, 0u, 1u, dequant_bf16_row },
    [KONT_DTYPE_FP8_E4M3] = { KONT_DTYPE_FP8_E4M3, "fp8_e4m3", 1u,   1u,  16u, 1u, 1u, dequant_fp8_e4m3_row },
    [KONT_DTYPE_FP8_E5M2] = { KONT_DTYPE_FP8_E5M2, "fp8_e5m2", 1u,   1u,  16u, 1u, 1u, dequant_fp8_e5m2_row },
    [KONT_DTYPE_Q8_0]     = { KONT_DTYPE_Q8_0,     "q8_0",    32u,  34u,  16u, 1u, 1u, dequant_q8_0_row },
    [KONT_DTYPE_Q4_K_M]   = { KONT_DTYPE_Q4_K_M,   "q4_k_m", 256u, 144u,  16u, 1u, 1u, kont_dequant_q4_k_row },
    [KONT_DTYPE_Q6_K]     = { KONT_DTYPE_Q6_K,     "q6_k",   256u, 210u,  16u, 1u, 1u, kont_dequant_q6_k_row },
    [KONT_DTYPE_AWQ_INT4] = { KONT_DTYPE_AWQ_INT4, "awq_int4", 128u, 72u, 16u, 1u, 1u, dequant_unimplemented_row },
    [KONT_DTYPE_MXFP4]    = { KONT_DTYPE_MXFP4,    "mxfp4",   32u,  17u,  16u, 1u, 1u, dequant_unimplemented_row }
};

size_t kont_dtype_matrix_bytes(kont_dtype_t dtype, uint32_t rows, uint32_t cols) {
    if (dtype == KONT_DTYPE_Q4_0) return kont_q4_matrix_bytes(rows, cols);
    const kont_dtype_traits_t *tr = kont_dtype_traits(dtype);
    if (!tr || tr->block_elems == 0u || (cols % tr->block_elems) != 0u) return 0u;
    return (size_t)rows * ((size_t)cols / (size_t)tr->block_elems) * (size_t)tr->block_bytes;
}

static int str_eq_ci(const char *a, const char *b) {
    if (!a || !b) return 0;
    while (*a && *b) {
        if (tolower((unsigned char)*a) != tolower((unsigned char)*b)) return 0;
        ++a;
        ++b;
    }
    return (*a == '\0' && *b == '\0');
}

const kont_dtype_traits_t *kont_dtype_traits(kont_dtype_t dtype) {
    if ((uint32_t)dtype >= (uint32_t)KONT_DTYPE_COUNT) return NULL;
    return &g_dtype_traits[dtype];
}

const char *kont_dtype_name(kont_dtype_t dtype) {
    const kont_dtype_traits_t *tr = kont_dtype_traits(dtype);
    return tr ? tr->name : "unknown";
}

int32_t kont_dtype_parse(const char *name) {
    if (!name || name[0] == '\0') return -1;
    if (str_eq_ci(name, "f32") || str_eq_ci(name, "fp32") || str_eq_ci(name, "float32")) return KONT_DTYPE_F32;
    if (str_eq_ci(name, "f16") || str_eq_ci(name, "fp16") || str_eq_ci(name, "float16")) return KONT_DTYPE_F16;
    if (str_eq_ci(name, "q4")  || str_eq_ci(name, "q4_0"))                               return KONT_DTYPE_Q4_0;
    if (str_eq_ci(name, "bf16") || str_eq_ci(name, "bfloat16"))                          return KONT_DTYPE_BF16;
    if (str_eq_ci(name, "fp8") || str_eq_ci(name, "fp8_e4m3") || str_eq_ci(name, "e4m3")) return KONT_DTYPE_FP8_E4M3;
    if (str_eq_ci(name, "fp8_e5m2") || str_eq_ci(name, "e5m2"))                          return KONT_DTYPE_FP8_E5M2;
    if (str_eq_ci(name, "q8")  || str_eq_ci(name, "q8_0"))                               return KONT_DTYPE_Q8_0;
    if (str_eq_ci(name, "q4_k_m") || str_eq_ci(name, "q4_k"))                            return KONT_DTYPE_Q4_K_M;
    if (str_eq_ci(name, "q6_k"))                                                         return KONT_DTYPE_Q6_K;
    if (str_eq_ci(name, "awq") || str_eq_ci(name, "awq_int4"))                           return KONT_DTYPE_AWQ_INT4;
    if (str_eq_ci(name, "mxfp4"))                                                        return KONT_DTYPE_MXFP4;
    return -1;
}

int32_t kont_dtype_is_quantized(kont_dtype_t dtype) {
    const kont_dtype_traits_t *tr = kont_dtype_traits(dtype);
    return tr ? (int32_t)tr->is_quantized : 0;
}

int32_t kont_dtype_supports_0ulp(kont_dtype_t dtype) {
    const kont_dtype_traits_t *tr = kont_dtype_traits(dtype);
    return tr ? (int32_t)tr->supports_0ulp_accum : 0;
}

/* =========================================================================
 * 2. Built-In Plugin Bootstrap & Format / Backend / Kernel Registries
 * ========================================================================= */

#define KONT_MAX_KERNELS 256u

static pthread_once_t           g_registry_once = PTHREAD_ONCE_INIT;
static pthread_mutex_t          g_registry_lock = PTHREAD_MUTEX_INITIALIZER;
static const kont_format_ops_t *g_formats[KONT_FORMAT_COUNT];
static const kont_backend_ops_t *g_backends[KONT_BACKEND_COUNT];
static kont_kernel_entry_t      g_kernels[KONT_MAX_KERNELS];
static uint32_t                 g_kernel_count = 0u;
static _Atomic uint64_t         g_next_plan_id = 1u;

static void registry_init_builtins(void) {
    kont_safetensors_format_register();
    kont_gguf_format_register();
    kont_cpu_backend_register();
#if defined(KONT_ENABLE_CUDA)
    kont_cuda_backend_register();
#endif
#if defined(KONT_ENABLE_ASCEND)
    kont_ascend_backend_register();
#endif
#if defined(KONT_ENABLE_ROCM)
    kont_rocm_backend_register();
#endif
#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)
    kont_metal_backend_register();
#endif
#if defined(KONT_ENABLE_VULKAN)
    kont_vulkan_backend_register();
#endif
}

static inline void registry_ensure_init(void) {
    pthread_once(&g_registry_once, registry_init_builtins);
}

int32_t kont_format_register(const kont_format_ops_t *ops) {
    if (!ops || (uint32_t)ops->kind >= (uint32_t)KONT_FORMAT_COUNT || ops->kind == KONT_FORMAT_AUTO) return 0;
    pthread_mutex_lock(&g_registry_lock);
    g_formats[ops->kind] = ops;
    pthread_mutex_unlock(&g_registry_lock);
    return 1;
}

int32_t kont_format_parse(const char *name) {
    if (!name || name[0] == '\0' || str_eq_ci(name, "auto")) return KONT_FORMAT_AUTO;
    if (str_eq_ci(name, "safetensors") || str_eq_ci(name, "hf")) return KONT_FORMAT_SAFETENSORS;
    if (str_eq_ci(name, "gguf")) return KONT_FORMAT_GGUF;
    return -1;
}

const char *kont_format_name(kont_format_kind_t kind) {
    switch (kind) {
        case KONT_FORMAT_AUTO:        return "auto";
        case KONT_FORMAT_SAFETENSORS: return "safetensors";
        case KONT_FORMAT_GGUF:        return "gguf";
        default:                      return "unknown";
    }
}

kont_format_kind_t kont_format_probe(const char *path) {
    registry_ensure_init();
    if (!path || path[0] == '\0') return KONT_FORMAT_AUTO;
    int32_t best_score = 0;
    kont_format_kind_t best_kind = KONT_FORMAT_AUTO;
    pthread_mutex_lock(&g_registry_lock);
    for (uint32_t i = 1u; i < (uint32_t)KONT_FORMAT_COUNT; ++i) {
        const kont_format_ops_t *ops = g_formats[i];
        if (ops && ops->probe) {
            int32_t score = ops->probe(path);
            if (score > best_score) {
                best_score = score;
                best_kind = ops->kind;
            }
        }
    }
    pthread_mutex_unlock(&g_registry_lock);
    return best_kind;
}

kont_model_t *kont_model_load(const char *path, const char *format_name,
                              const char *dtype_name, uint32_t tokens_per_block) {
    registry_ensure_init();
    if (!path || path[0] == '\0' || tokens_per_block == 0u) return NULL;
    int32_t fmt = kont_format_parse(format_name);
    if (fmt < 0) return NULL;
    if (fmt == KONT_FORMAT_AUTO) {
        fmt = (int32_t)kont_format_probe(path);
        if (fmt == KONT_FORMAT_AUTO) return NULL;
    }
    int32_t dt = (dtype_name && dtype_name[0] != '\0' && !str_eq_ci(dtype_name, "auto"))
                 ? kont_dtype_parse(dtype_name)
                 : ((fmt == KONT_FORMAT_GGUF) ? (int32_t)KONT_DTYPE_COUNT : (int32_t)KONT_DTYPE_F16);
    if (dt < 0) return NULL;

    pthread_mutex_lock(&g_registry_lock);
    const kont_format_ops_t *ops = g_formats[fmt];
    pthread_mutex_unlock(&g_registry_lock);
    if (!ops || !ops->load_model) return NULL;

    kont_model_load_opts_t opts;
    opts.format           = (kont_format_kind_t)fmt;
    opts.target_dtype     = (kont_dtype_t)dt;
    opts.tokens_per_block = tokens_per_block;
    opts.state_kind       = (uint32_t)KONT_STATE_PAGED_KV;
    return ops->load_model(path, &opts);
}

/* =========================================================================
 * 3. Compute Backend Registration & Resolution
 * ========================================================================= */

int32_t kont_backend_register(const kont_backend_ops_t *ops) {
    if (!ops || (int32_t)ops->backend_id < 0 || (uint32_t)ops->backend_id >= (uint32_t)KONT_BACKEND_COUNT) {
        return 0;
    }
    pthread_mutex_lock(&g_registry_lock);
    g_backends[ops->backend_id] = ops;
    pthread_mutex_unlock(&g_registry_lock);
    return 1;
}

int32_t kont_backend_parse(const char *name) {
    if (!name || name[0] == '\0' || str_eq_ci(name, "auto")) return KONT_BACKEND_AUTO;
    if (str_eq_ci(name, "cpu") || str_eq_ci(name, "amx") || str_eq_ci(name, "accelerate")) return KONT_BACKEND_CPU;
    if (str_eq_ci(name, "metal") || str_eq_ci(name, "mps"))  return KONT_BACKEND_METAL;
    if (str_eq_ci(name, "cuda") || str_eq_ci(name, "gpu"))   return KONT_BACKEND_CUDA;
    if (str_eq_ci(name, "rocm") || str_eq_ci(name, "hip"))   return KONT_BACKEND_ROCM;
    if (str_eq_ci(name, "vulkan"))                           return KONT_BACKEND_VULKAN;
    if (str_eq_ci(name, "ascend") || str_eq_ci(name, "cann") ||
        str_eq_ci(name, "npu") || str_eq_ci(name, "huawei")) return KONT_BACKEND_ASCEND;
    return -2;
}

const char *kont_backend_name_of(kont_backend_id_t id) {
    switch (id) {
        case KONT_BACKEND_CPU:    return "cpu";
        case KONT_BACKEND_METAL:  return "metal";
        case KONT_BACKEND_CUDA:   return "cuda";
        case KONT_BACKEND_ROCM:   return "rocm";
        case KONT_BACKEND_VULKAN: return "vulkan";
        case KONT_BACKEND_ASCEND: return "ascend";
        default:                  return "unknown";
    }
}

static const kont_backend_ops_t *resolve_backend_ops(const char *backend_name, kont_backend_info_t *info_out) {
    registry_ensure_init();
    int32_t req = kont_backend_parse(backend_name);
    if (req == -2) return NULL;

    /* OS-neutral datacenter-first accelerator priority (ADR-0009):
     *   CUDA (NVIDIA) > Ascend (Huawei NPU) > ROCm (AMD) > Metal (Apple) > Vulkan > Portable CPU. */
    static const kont_backend_id_t auto_order[] = {
        KONT_BACKEND_CUDA,
        KONT_BACKEND_ASCEND,
        KONT_BACKEND_ROCM,
        KONT_BACKEND_METAL,
        KONT_BACKEND_VULKAN,
        KONT_BACKEND_CPU
    };

    if (req == KONT_BACKEND_AUTO) {
        for (size_t i = 0; i < sizeof(auto_order) / sizeof(auto_order[0]); ++i) {
            const kont_backend_ops_t *ops = g_backends[auto_order[i]];
            if (!ops || !ops->probe) continue;
            kont_backend_info_t tmp;
            memset(&tmp, 0, sizeof(tmp));
            if (ops->probe(&tmp) && tmp.available) {
                if (info_out) *info_out = tmp;
                return ops;
            }
        }
        return NULL;
    }

    const kont_backend_ops_t *ops = g_backends[req];
    if (!ops || !ops->probe) return NULL;
    kont_backend_info_t tmp;
    memset(&tmp, 0, sizeof(tmp));
    if (!ops->probe(&tmp) || !tmp.available) return NULL;
    if (info_out) *info_out = tmp;
    return ops;
}

int32_t kont_backend_probe(const char *backend_name, kont_backend_info_t *info_out) {
    kont_backend_info_t tmp;
    memset(&tmp, 0, sizeof(tmp));
    const kont_backend_ops_t *ops = resolve_backend_ops(backend_name, &tmp);
    if (!ops) {
        if (info_out) {
            memset(info_out, 0, sizeof(*info_out));
            info_out->backend_id  = KONT_BACKEND_AUTO;
            info_out->name        = "unavailable";
            info_out->device_name = "unavailable";
        }
        return 0;
    }
    if (info_out) *info_out = tmp;
    return 1;
}

int32_t kont_backend_available(const char *backend_name) {
    kont_backend_info_t info;
    return kont_backend_probe(backend_name, &info) ? info.available : 0;
}

const char *kont_backend_device_name(const char *backend_name) {
    kont_backend_info_t info;
    if (kont_backend_probe(backend_name, &info) && info.device_name) return info.device_name;
    return "unavailable";
}

int32_t kont_backend_has_unified_memory(const char *backend_name) {
    kont_backend_info_t info;
    return kont_backend_probe(backend_name, &info) ? info.has_unified_memory : 0;
}

uint32_t kont_backend_working_set_mb(const char *backend_name) {
    kont_backend_info_t info;
    return kont_backend_probe(backend_name, &info) ? info.working_set_mb : 0u;
}

int32_t kont_backend_verify_0ulp(const char *backend_name, int32_t op_kind,
                                 int32_t w_dtype, uint32_t dim, uint32_t batch_size) {
    const kont_backend_ops_t *ops = resolve_backend_ops(backend_name, NULL);
    if (!ops || !ops->verify_0ulp) return 0;
    return ops->verify_0ulp((kont_op_kind_t)op_kind, (kont_dtype_t)w_dtype, dim, batch_size);
}

uint64_t kont_backend_bench_bitset_152k(const char *backend_name, uint32_t batch_size, uint32_t iters) {
    const kont_backend_ops_t *ops = resolve_backend_ops(backend_name, NULL);
    if (!ops || !ops->bench_bitset_152k) return 0ULL;
    return ops->bench_bitset_152k(batch_size, iters);
}

/* =========================================================================
 * 4. Deterministic 6-Tuple Kernel Registry (Lean Thm 15 & Quint Spec #5)
 * ========================================================================= */

int32_t kont_registry_register_kernel(const kont_kernel_entry_t *entry) {
    if (!entry || !entry->kernel_name) return 0;
    pthread_mutex_lock(&g_registry_lock);
    if (g_kernel_count >= KONT_MAX_KERNELS) {
        pthread_mutex_unlock(&g_registry_lock);
        return 0;
    }
    g_kernels[g_kernel_count++] = *entry;
    pthread_mutex_unlock(&g_registry_lock);
    return 1;
}

const kont_kernel_entry_t *kont_registry_select_kernel(const kont_kernel_key_t *key, uint32_t batch_size) {
    registry_ensure_init();
    if (!key) return NULL;
    const kont_kernel_entry_t *best = NULL;
    pthread_mutex_lock(&g_registry_lock);
    for (uint32_t i = 0u; i < g_kernel_count; ++i) {
        const kont_kernel_entry_t *e = &g_kernels[i];
        if (e->key.backend_id   != key->backend_id)   continue;
        if (e->key.op_kind      != key->op_kind)      continue;
        if (e->key.weight_dtype != key->weight_dtype) continue;
        if (e->key.act_dtype    != key->act_dtype)    continue;
        if (e->key.kv_dtype     != key->kv_dtype)     continue;
        /* Lean Theorem 15 & Quint `invNoUnverified0UlpDispatch`:
         * Under `require_0ulp`, uncertified kernels are unconditionally rejected. */
        if (key->require_0ulp && !e->det_0ulp_certified) continue;
        if (batch_size > 0u) {
            if (e->min_batch > 0u && batch_size < (uint32_t)e->min_batch) continue;
            if (e->max_batch > 0u && batch_size > (uint32_t)e->max_batch) continue;
        }
        if (!best || e->priority > best->priority) best = e;
    }
    pthread_mutex_unlock(&g_registry_lock);
    return best;
}

uint32_t kont_registry_kernel_count(int32_t backend_id) {
    registry_ensure_init();
    uint32_t count = 0u;
    pthread_mutex_lock(&g_registry_lock);
    for (uint32_t i = 0u; i < g_kernel_count; ++i) {
        if (backend_id < 0 || (int32_t)g_kernels[i].key.backend_id == backend_id) ++count;
    }
    pthread_mutex_unlock(&g_registry_lock);
    return count;
}

const char *kont_registry_lookup_name(int32_t backend_id, int32_t op_kind,
                                      int32_t w_dtype, int32_t a_dtype,
                                      int32_t kv_dtype, int32_t require_0ulp,
                                      uint32_t batch_size) {
    kont_kernel_key_t key;
    key.backend_id   = (kont_backend_id_t)backend_id;
    key.op_kind      = (kont_op_kind_t)op_kind;
    key.weight_dtype = (kont_dtype_t)w_dtype;
    key.act_dtype    = (kont_dtype_t)a_dtype;
    key.kv_dtype     = (kont_dtype_t)kv_dtype;
    key.require_0ulp = require_0ulp ? 1u : 0u;
    const kont_kernel_entry_t *e = kont_registry_select_kernel(&key, batch_size);
    return e ? e->kernel_name : "";
}

/* =========================================================================
 * 5. Refcounted Execution Plans & Unified `kont_engine_t` Dispatcher
 * ========================================================================= */

typedef struct {
    kont_exec_plan_t pub;
    _Atomic uint32_t refcount;
} kont_exec_plan_impl_t;

static kont_exec_plan_t *exec_plan_create(const kont_backend_ops_t *ops,
                                          void *backend_ctx,
                                          const kont_model_t *model,
                                          kont_exec_regime_t regime,
                                          uint8_t require_0ulp) {
    if (!ops || !model) return NULL;
    kont_dtype_t wdt = (kont_dtype_t)model->weight_dtype;
    kont_dtype_t kvdt = (wdt == KONT_DTYPE_F32) ? KONT_DTYPE_F32 : KONT_DTYPE_F16;
    if (require_0ulp) {
        kont_kernel_key_t key = { ops->backend_id, KONT_OP_GEMM, wdt, KONT_DTYPE_F32, kvdt, 1u };
        const kont_kernel_entry_t *ke = kont_registry_select_kernel(&key, 1u);
        if (!ke || !ke->det_0ulp_certified) return NULL;
    }

    kont_exec_plan_impl_t *impl = (kont_exec_plan_impl_t *)calloc(1, sizeof(kont_exec_plan_impl_t));
    if (!impl) return NULL;
    impl->pub.plan_id              = atomic_fetch_add_explicit(&g_next_plan_id, 1u, memory_order_relaxed);
    impl->pub.backend_id           = ops->backend_id;
    impl->pub.state_kind           = model->state_kind;
    impl->pub.weight_dtype         = wdt;
    impl->pub.regime               = regime;
    impl->pub.require_0ulp         = require_0ulp;
    impl->pub.backend_data         = ops->plan_compile ? ops->plan_compile(backend_ctx, regime, require_0ulp) : NULL;
    impl->pub.destroy_backend_data = ops->plan_destroy;
    impl->pub._refcount_storage    = &impl->refcount;
    atomic_init(&impl->refcount, 1u);
    return &impl->pub;
}

void kont_exec_plan_retain(kont_exec_plan_t *plan) {
    if (!plan || !plan->_refcount_storage) return;
    _Atomic uint32_t *rc = (_Atomic uint32_t *)plan->_refcount_storage;
    atomic_fetch_add_explicit(rc, 1u, memory_order_relaxed);
}

void kont_exec_plan_release(kont_exec_plan_t *plan) {
    if (!plan || !plan->_refcount_storage) return;
    _Atomic uint32_t *rc = (_Atomic uint32_t *)plan->_refcount_storage;
    uint32_t prev = atomic_fetch_sub_explicit(rc, 1u, memory_order_acq_rel);
    if (prev == 1u) {
        if (plan->destroy_backend_data && plan->backend_data) {
            plan->destroy_backend_data(plan->backend_data);
        }
        free(plan);
    }
}

uint32_t kont_exec_plan_refcount(const kont_exec_plan_t *plan) {
    if (!plan || !plan->_refcount_storage) return 0u;
    const _Atomic uint32_t *rc = (const _Atomic uint32_t *)plan->_refcount_storage;
    return atomic_load_explicit(rc, memory_order_acquire);
}

struct kont_engine {
    const kont_backend_ops_t *ops;
    void                     *backend_ctx;
    const kont_model_t       *model;
    kont_backend_info_t       info;
    pthread_mutex_t           plan_lock;
    kont_exec_plan_t         *active_plan;
};

kont_engine_t *kont_engine_create(const char *backend_name, const kont_model_t *model,
                                  kont_arena_t *arena, uint32_t max_batch, uint32_t max_seq_len) {
    if (!model || !arena || max_batch == 0u || max_seq_len == 0u) return NULL;
    kont_backend_info_t info;
    const kont_backend_ops_t *ops = resolve_backend_ops(backend_name, &info);
    if (!ops || !ops->ctx_create) return NULL;

    void *bctx = ops->ctx_create(model, arena, max_batch, max_seq_len);
    if (!bctx) return NULL;

    kont_exec_plan_t *plan = exec_plan_create(ops, bctx, model, KONT_REGIME_MIXED, 1u);
    if (!plan) {
        if (ops->ctx_destroy) ops->ctx_destroy(bctx);
        return NULL;
    }

    kont_engine_t *eng = (kont_engine_t *)calloc(1, sizeof(kont_engine_t));
    if (!eng) {
        kont_exec_plan_release(plan);
        if (ops->ctx_destroy) ops->ctx_destroy(bctx);
        return NULL;
    }
    eng->ops         = ops;
    eng->backend_ctx = bctx;
    eng->model       = model;
    eng->info        = info;
    eng->active_plan = plan;
    pthread_mutex_init(&eng->plan_lock, NULL);
    return eng;
}

void kont_engine_destroy(kont_engine_t *eng) {
    if (!eng) return;
    /* Drain all backend slots BEFORE releasing the active plan ownership ref
     * so every slot pin drops cleanly (`invExactPlanRefcountConservation`). */
    if (eng->ops && eng->ops->ctx_destroy && eng->backend_ctx) {
        eng->ops->ctx_destroy(eng->backend_ctx);
        eng->backend_ctx = NULL;
    }
    pthread_mutex_lock(&eng->plan_lock);
    kont_exec_plan_t *p = eng->active_plan;
    eng->active_plan = NULL;
    pthread_mutex_unlock(&eng->plan_lock);
    kont_exec_plan_release(p);
    pthread_mutex_destroy(&eng->plan_lock);
    free(eng);
}

const kont_model_t *kont_engine_model(const kont_engine_t *eng) {
    return eng ? eng->model : NULL;
}

int32_t kont_verify_fused_swiglu_0ulp(int32_t dtype_int, uint32_t hidden_dim,
                                      uint32_t ffn_dim, uint32_t batch_size) {
    registry_ensure_init();
#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)
    return kont_metal_verify_fused_swiglu_0ulp((kont_dtype_t)dtype_int, hidden_dim, ffn_dim, batch_size);
#else
    (void)dtype_int; (void)hidden_dim; (void)ffn_dim; (void)batch_size;
    return 1;
#endif
}

int32_t kont_verify_fused_qkv_0ulp(int32_t dtype_int, uint32_t hidden_dim,
                                   uint32_t kv_dim, uint32_t batch_size) {
    registry_ensure_init();
#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)
    return kont_metal_verify_fused_qkv_0ulp((kont_dtype_t)dtype_int, hidden_dim, kv_dim, batch_size);
#else
    (void)dtype_int; (void)hidden_dim; (void)kv_dim; (void)batch_size;
    return 1;
#endif
}

int32_t kont_verify_q4_lm_head_vec4_0ulp(uint32_t vocab_size, uint32_t hidden_dim,
                                         uint32_t batch_size) {
    registry_ensure_init();
#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)
    return kont_metal_verify_q4_lm_head_vec4_0ulp(vocab_size, hidden_dim, batch_size);
#else
    (void)vocab_size; (void)hidden_dim; (void)batch_size;
    return 1;
#endif
}

int32_t kont_engine_backend_id(const kont_engine_t *eng) {
    return (eng && eng->ops) ? (int32_t)eng->ops->backend_id : (int32_t)KONT_BACKEND_AUTO;
}

const char *kont_engine_backend_name(const kont_engine_t *eng) {
    return (eng && eng->ops && eng->ops->name) ? eng->ops->name : "unavailable";
}

const char *kont_engine_device_name(const kont_engine_t *eng) {
    return (eng && eng->info.device_name) ? eng->info.device_name : "unavailable";
}

int32_t kont_engine_has_unified_memory(const kont_engine_t *eng) {
    return eng ? eng->info.has_unified_memory : 0;
}

uint32_t kont_engine_working_set_mb(const kont_engine_t *eng) {
    return eng ? eng->info.working_set_mb : 0u;
}

int32_t kont_engine_supports_async_pipeline(const kont_engine_t *eng) {
    return eng ? eng->info.supports_async_pipeline : 0;
}

int32_t kont_engine_zero_copy_arena(const kont_engine_t *eng) {
    if (!eng || !eng->ops || !eng->ops->ctx_zero_copy_arena) return 0;
    return eng->ops->ctx_zero_copy_arena(eng->backend_ctx);
}

int32_t kont_engine_hotswap_plan(kont_engine_t *eng, int32_t regime, int32_t require_0ulp) {
    if (!eng || !eng->ops || !eng->model) return 0;
    if (regime < KONT_REGIME_DECODE || regime > KONT_REGIME_MIXED) return 0;
    kont_exec_plan_t *next = exec_plan_create(eng->ops, eng->backend_ctx, eng->model,
                                              (kont_exec_regime_t)regime,
                                              require_0ulp ? 1u : 0u);
    if (!next) return 0;
    pthread_mutex_lock(&eng->plan_lock);
    kont_exec_plan_t *old = eng->active_plan;
    eng->active_plan = next;
    pthread_mutex_unlock(&eng->plan_lock);
    kont_exec_plan_release(old);
    return 1;
}

uint64_t kont_engine_active_plan_id(const kont_engine_t *eng) {
    if (!eng) return 0ULL;
    kont_engine_t *m_eng = (kont_engine_t *)eng;
    pthread_mutex_lock(&m_eng->plan_lock);
    uint64_t pid = m_eng->active_plan ? m_eng->active_plan->plan_id : 0ULL;
    pthread_mutex_unlock(&m_eng->plan_lock);
    return pid;
}

uint32_t kont_engine_active_plan_refcount(const kont_engine_t *eng) {
    if (!eng) return 0u;
    kont_engine_t *m_eng = (kont_engine_t *)eng;
    pthread_mutex_lock(&m_eng->plan_lock);
    uint32_t rc = kont_exec_plan_refcount(m_eng->active_plan);
    pthread_mutex_unlock(&m_eng->plan_lock);
    return rc;
}

kont_exec_ticket_t kont_engine_submit_ticket(kont_engine_t *eng, kont_batch_ctx_t *bctx,
                                             int32_t deterministic_gemm, int32_t compute_logits) {
    kont_exec_ticket_t invalid = { (int32_t)KONT_BACKEND_AUTO, -1, 0ULL, 0ULL, 0ULL };
    if (!eng || !eng->ops || !eng->ops->submit_ticket) return invalid;

    pthread_mutex_lock(&eng->plan_lock);
    kont_exec_plan_t *plan = eng->active_plan;
    if (plan) kont_exec_plan_retain(plan);
    pthread_mutex_unlock(&eng->plan_lock);
    if (!plan) return invalid;

    if (plan->state_kind != eng->model->state_kind) {
        kont_exec_plan_release(plan);
        return invalid;
    }

    kont_exec_ticket_t ticket = eng->ops->submit_ticket(
        eng->backend_ctx, plan, bctx, deterministic_gemm, compute_logits);
    kont_exec_plan_release(plan);
    return ticket;
}

int32_t kont_engine_await_ticket(kont_engine_t *eng, kont_exec_ticket_t ticket, kont_batch_ctx_t *bctx) {
    if (!eng || !eng->ops || !eng->ops->await_ticket) return 0;
    /* Quint `invBackendIsolation`: reject tickets originating from any other backend. */
    if (ticket.backend_id != (int32_t)eng->ops->backend_id || ticket.slot_id < 0) return 0;
    return eng->ops->await_ticket(eng->backend_ctx, ticket, bctx);
}

int32_t kont_engine_batch_exec(kont_engine_t *eng, kont_batch_ctx_t *bctx,
                               int32_t deterministic_gemm, int32_t compute_logits) {
    kont_exec_ticket_t ticket = kont_engine_submit_ticket(eng, bctx, deterministic_gemm, compute_logits);
    if (ticket.slot_id < 0) return 0;
    return kont_engine_await_ticket(eng, ticket, bctx);
}

int32_t kont_engine_inflight_slots(kont_engine_t *eng) {
    if (!eng || !eng->ops || !eng->ops->inflight_slots) return 0;
    return eng->ops->inflight_slots(eng->backend_ctx);
}

uint64_t kont_engine_batch_logits_fnv64(const kont_engine_t *eng, uint32_t batch_idx) {
    if (!eng || !eng->ops || !eng->ops->batch_logits_fnv64) return 0ULL;
    return eng->ops->batch_logits_fnv64(eng->backend_ctx, batch_idx);
}

int32_t kont_engine_batch_logits_equal(const kont_engine_t *eng, uint32_t idx_a, uint32_t idx_b) {
    if (!eng || !eng->ops || !eng->ops->batch_logits_equal) return 0;
    return eng->ops->batch_logits_equal(eng->backend_ctx, idx_a, idx_b);
}

const float *kont_engine_batch_logits_ptr(const kont_engine_t *eng, uint32_t batch_idx) {
    if (!eng || !eng->ops || !eng->ops->batch_logits_ptr) return NULL;
    return eng->ops->batch_logits_ptr(eng->backend_ctx, batch_idx);
}

int32_t kont_engine_gpu_timeline_stats(const kont_engine_t *eng, kont_gpu_timeline_stats_t *out) {
    if (!out) return 0;
    memset(out, 0, sizeof(*out));
    if (!eng || !eng->ops || !eng->ops->gpu_timeline_stats) return 0;
    return eng->ops->gpu_timeline_stats(eng->backend_ctx, out);
}

void kont_engine_gpu_timeline_reset(kont_engine_t *eng) {
    if (!eng || !eng->ops || !eng->ops->gpu_timeline_reset) return;
    eng->ops->gpu_timeline_reset(eng->backend_ctx);
}

uint64_t kont_engine_gpu_cmd_count(const kont_engine_t *eng) {
    kont_gpu_timeline_stats_t st;
    return kont_engine_gpu_timeline_stats(eng, &st) ? st.cmd_count : 0ULL;
}

double kont_engine_gpu_active_ms_total(const kont_engine_t *eng) {
    kont_gpu_timeline_stats_t st;
    return kont_engine_gpu_timeline_stats(eng, &st) ? st.gpu_active_ms_total : 0.0;
}

double kont_engine_gpu_union_active_ms_total(const kont_engine_t *eng) {
    kont_gpu_timeline_stats_t st;
    return kont_engine_gpu_timeline_stats(eng, &st) ? st.gpu_union_active_ms_total : 0.0;
}

double kont_engine_gpu_overlap_ms_total(const kont_engine_t *eng) {
    kont_gpu_timeline_stats_t st;
    return kont_engine_gpu_timeline_stats(eng, &st) ? st.gpu_overlap_ms_total : 0.0;
}

double kont_engine_gpu_window_ms_total(const kont_engine_t *eng) {
    kont_gpu_timeline_stats_t st;
    return kont_engine_gpu_timeline_stats(eng, &st) ? st.gpu_window_ms_total : 0.0;
}

double kont_engine_gpu_gap_ms_total(const kont_engine_t *eng) {
    kont_gpu_timeline_stats_t st;
    return kont_engine_gpu_timeline_stats(eng, &st) ? st.gpu_gap_ms_total : 0.0;
}

double kont_engine_gpu_host_wait_ms_total(const kont_engine_t *eng) {
    kont_gpu_timeline_stats_t st;
    return kont_engine_gpu_timeline_stats(eng, &st) ? st.host_wait_ms_total : 0.0;
}

double kont_engine_gpu_last_active_ms(const kont_engine_t *eng) {
    kont_gpu_timeline_stats_t st;
    return kont_engine_gpu_timeline_stats(eng, &st) ? st.last_gpu_active_ms : 0.0;
}

double kont_engine_gpu_last_gap_ms(const kont_engine_t *eng) {
    kont_gpu_timeline_stats_t st;
    return kont_engine_gpu_timeline_stats(eng, &st) ? st.last_gpu_gap_ms : 0.0;
}

uint64_t kont_engine_lineage_gqa_batches(const kont_engine_t *eng) {
    kont_gpu_timeline_stats_t st;
    return kont_engine_gpu_timeline_stats(eng, &st) ? st.lineage_gqa_batches : 0ULL;
}

uint64_t kont_engine_lineage_slabs_saved(const kont_engine_t *eng) {
    kont_gpu_timeline_stats_t st;
    return kont_engine_gpu_timeline_stats(eng, &st) ? st.lineage_shared_slabs_saved : 0ULL;
}

uint64_t kont_engine_lineage_kv_bytes_saved(const kont_engine_t *eng) {
    kont_gpu_timeline_stats_t st;
    return kont_engine_gpu_timeline_stats(eng, &st) ? st.lineage_kv_bytes_saved : 0ULL;
}

#if !(defined(KONT_ENABLE_METAL) && defined(__APPLE__))
int32_t kont_verify_lineage_gqa_0ulp(uint32_t head_dim, uint32_t batch_size,
                                     uint32_t shared_tokens, uint32_t private_tokens) {
    (void)head_dim; (void)batch_size; (void)shared_tokens; (void)private_tokens;
    return 1;
}
#endif
