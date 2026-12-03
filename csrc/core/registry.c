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
#include <pthread.h>
#include <stdlib.h>
#include <string.h>

/* =========================================================================
 * 1. String Helper & Built-In Plugin Bootstrap / Format / Backend Registries
 *    (Universal 11-dtype traits live in `csrc/core/dtype_traits.c`.)
 * ========================================================================= */

static int str_eq_ci(const char *a, const char *b) {
    if (!a || !b) return 0;
    while (*a && *b) {
        if (tolower((unsigned char)*a) != tolower((unsigned char)*b)) return 0;
        ++a;
        ++b;
    }
    return (*a == '\0' && *b == '\0');
}

#define KONT_MAX_KERNELS 256u

static pthread_once_t           g_registry_once = PTHREAD_ONCE_INIT;
static pthread_mutex_t          g_registry_lock = PTHREAD_MUTEX_INITIALIZER;
static const kont_format_ops_t *g_formats[KONT_FORMAT_COUNT];
static const kont_backend_ops_t *g_backends[KONT_BACKEND_COUNT];
static kont_kernel_entry_t      g_kernels[KONT_MAX_KERNELS];
static uint32_t                 g_kernel_count = 0u;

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

void kont_registry_ensure_init(void) {
    pthread_once(&g_registry_once, registry_init_builtins);
}

static inline void registry_ensure_init(void) {
    kont_registry_ensure_init();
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

const kont_backend_ops_t *kont_registry_resolve_backend_ops(const char *backend_name,
                                                            kont_backend_info_t *info_out) {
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
    const kont_backend_ops_t *ops = kont_registry_resolve_backend_ops(backend_name, &tmp);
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
    const kont_backend_ops_t *ops = kont_registry_resolve_backend_ops(backend_name, NULL);
    if (!ops || !ops->verify_0ulp) return 0;
    return ops->verify_0ulp((kont_op_kind_t)op_kind, (kont_dtype_t)w_dtype, dim, batch_size);
}

uint64_t kont_backend_bench_bitset_152k(const char *backend_name, uint32_t batch_size, uint32_t iters) {
    const kont_backend_ops_t *ops = kont_registry_resolve_backend_ops(backend_name, NULL);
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
