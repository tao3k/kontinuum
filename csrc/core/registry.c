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
                                          uint8_t require_0ulp,
                                          const kont_dag_desc_t *dag,
                                          kont_plan_program_t *owned_bytecode) {
    if (!ops || !model) {
        kont_plan_program_destroy(owned_bytecode);
        return NULL;
    }
    kont_dag_desc_t resolved;
    if (dag) {
        if (!kont_dag_desc_validate(dag, require_0ulp)) {
            kont_plan_program_destroy(owned_bytecode);
            return NULL;
        }
        resolved = *dag;
    } else {
        kont_dag_desc_init_default(&resolved, require_0ulp);
    }
    if (owned_bytecode && !kont_plan_program_validate(owned_bytecode, require_0ulp)) {
        kont_plan_program_destroy(owned_bytecode);
        return NULL;
    }
    kont_dtype_t wdt = (kont_dtype_t)model->weight_dtype;
    kont_dtype_t kvdt = (kont_dtype_t)kont_model_kv_dtype(model);
    if (require_0ulp) {
        kont_kernel_key_t key = { ops->backend_id, KONT_OP_GEMM, wdt, KONT_DTYPE_F32, kvdt, 1u };
        const kont_kernel_entry_t *ke = kont_registry_select_kernel(&key, 1u);
        if (!ke || !ke->det_0ulp_certified) {
            kont_plan_program_destroy(owned_bytecode);
            return NULL;
        }
    }

    kont_exec_plan_impl_t *impl = (kont_exec_plan_impl_t *)calloc(1, sizeof(kont_exec_plan_impl_t));
    if (!impl) {
        kont_plan_program_destroy(owned_bytecode);
        return NULL;
    }
    impl->pub.plan_id              = atomic_fetch_add_explicit(&g_next_plan_id, 1u, memory_order_relaxed);
    impl->pub.backend_id           = ops->backend_id;
    impl->pub.state_kind           = model->state_kind;
    impl->pub.weight_dtype         = wdt;
    impl->pub.regime               = regime;
    impl->pub.require_0ulp         = require_0ulp;
    impl->pub.dag                  = resolved;
    impl->pub.plan_bytecode        = owned_bytecode;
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
        kont_plan_program_destroy(plan->plan_bytecode);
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

    kont_exec_plan_t *plan = exec_plan_create(ops, bctx, model, KONT_REGIME_MIXED, 1u, NULL, NULL);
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

void kont_engine_reclaim_idle_gpu_mem(kont_engine_t *eng) {
    if (!eng || !eng->backend_ctx) return;
#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)
    if (eng->info.backend_id == (int32_t)KONT_BACKEND_METAL) {
        kont_metal_reclaim_idle_gpu_mem(eng->backend_ctx);
    }
#endif
}

uint64_t kont_engine_q2t_mmap_bytes(const kont_engine_t *eng) {
    if (!eng || !eng->backend_ctx) return 0ULL;
#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)
    if (eng->info.backend_id == (int32_t)KONT_BACKEND_METAL) return kont_metal_q2t_mmap_bytes(eng->backend_ctx);
#endif
    return 0ULL;
}

uint64_t kont_engine_mmap_resident_kb(const kont_engine_t *eng) {
    if (!eng) return 0ULL;
#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)
    if (eng->backend_ctx && eng->info.backend_id == (int32_t)KONT_BACKEND_METAL) {
        return kont_metal_mmap_resident_bytes(eng->backend_ctx) / 1024ULL;
    }
#endif
    if (eng->model && eng->model->mmap_base && eng->model->mmap_size > 0u) {
        return kont_mincore_resident_bytes(eng->model->mmap_base, eng->model->mmap_size) / 1024ULL;
    }
    return 0ULL;
}

uint64_t kont_engine_advise_cold_weights(kont_engine_t *eng, int32_t level) {
    if (!eng || level <= 0) return 0ULL;
#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)
    if (eng->backend_ctx && eng->info.backend_id == (int32_t)KONT_BACKEND_METAL) {
        return kont_metal_advise_cold_weights(eng->backend_ctx, level) / 1024ULL;
    }
#endif
    if (level >= 2 && eng->model && eng->model->mmap_base && eng->model->mmap_size > 0u) {
        return kont_madvise_dontneed_range(eng->model->mmap_base, eng->model->mmap_size) / 1024ULL;
    }
    return 0ULL;
}

uint64_t kont_engine_looped_zero_copy_bytes(const kont_engine_t *eng) {
    if (!eng || !eng->backend_ctx) return 0ULL;
#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)
    if (eng->info.backend_id == (int32_t)KONT_BACKEND_METAL) return kont_metal_looped_zero_copy_bytes(eng->backend_ctx);
#endif
    return 0ULL;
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

int32_t kont_verify_ext_quant_tiled_0ulp(void) {
    registry_ensure_init();
#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)
    return kont_metal_verify_ext_quant_tiled_0ulp();
#else
    /* Portable C11 fallback: verify block-alignment fail-closed & 6-dtype extended traits. */
    if (kont_dtype_matrix_bytes(KONT_DTYPE_Q8_0,   64u,  48u) != 0u) return 0;
    if (kont_dtype_matrix_bytes(KONT_DTYPE_Q4_K_M, 64u, 128u) != 0u) return 0;
    if (kont_dtype_matrix_bytes(KONT_DTYPE_Q6_K,   64u, 128u) != 0u) return 0;
    if (kont_dtype_matrix_bytes(KONT_DTYPE_MXFP4,  64u,  16u) != 0u) return 0;
    if (kont_dtype_matrix_bytes(KONT_DTYPE_MXFP4,  64u,  32u) != 64u * 17u) return 0;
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

int32_t kont_engine_install_dag(kont_engine_t *eng, int32_t regime,
                                int32_t require_0ulp,
                                const kont_dag_desc_t *dag) {
    if (!eng || !eng->ops || !eng->model || !dag) return 0;
    if (regime < KONT_REGIME_DECODE || regime > KONT_REGIME_MIXED) return 0;
    const uint8_t req0 = require_0ulp ? 1u : 0u;
    kont_plan_program_t *carried = NULL;
    pthread_mutex_lock(&eng->plan_lock);
    if (eng->active_plan && eng->active_plan->plan_bytecode &&
        kont_plan_program_validate(eng->active_plan->plan_bytecode, req0)) {
        carried = kont_plan_program_clone(eng->active_plan->plan_bytecode);
    }
    pthread_mutex_unlock(&eng->plan_lock);
    kont_exec_plan_t *next = exec_plan_create(eng->ops, eng->backend_ctx, eng->model,
                                              (kont_exec_regime_t)regime, req0, dag, carried);
    if (!next) return 0;
    pthread_mutex_lock(&eng->plan_lock);
    kont_exec_plan_t *old = eng->active_plan;
    eng->active_plan = next;
    pthread_mutex_unlock(&eng->plan_lock);
    kont_exec_plan_release(old);
    return 1;
}

int32_t kont_engine_install_plan_bytecode(kont_engine_t *eng,
                                          int32_t regime,
                                          int32_t require_0ulp,
                                          const uint32_t *words,
                                          uint32_t op_count,
                                          uint32_t n_layers,
                                          uint32_t generation,
                                          uint32_t fused_saved_ops,
                                          uint64_t expected_digest) {
    if (!eng || !eng->ops || !eng->model || !words) return 0;
    if (regime < KONT_REGIME_DECODE || regime > KONT_REGIME_MIXED) return 0;
    if (n_layers != eng->model->n_layers) return 0;
    const uint8_t req0 = require_0ulp ? 1u : 0u;
    kont_plan_program_t *prog = kont_plan_program_create_from_u32(
        words, op_count, n_layers, (uint32_t)regime, generation,
        req0, 1u, fused_saved_ops, expected_digest);
    if (!prog) return 0;

    kont_dag_desc_t dag;
    pthread_mutex_lock(&eng->plan_lock);
    if (eng->active_plan && kont_dag_desc_validate(&eng->active_plan->dag, req0)) {
        dag = eng->active_plan->dag;
    } else {
        kont_dag_desc_init_default(&dag, req0);
    }
    pthread_mutex_unlock(&eng->plan_lock);

    kont_exec_plan_t *next = exec_plan_create(eng->ops, eng->backend_ctx, eng->model,
                                              (kont_exec_regime_t)regime, req0, &dag, prog);
    if (!next) return 0;
    pthread_mutex_lock(&eng->plan_lock);
    kont_exec_plan_t *old = eng->active_plan;
    eng->active_plan = next;
    pthread_mutex_unlock(&eng->plan_lock);
    kont_exec_plan_release(old);
    return 1;
}

int32_t kont_engine_install_scheme_dag(kont_engine_t *eng,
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
                                       uint32_t generation) {
    if ((flags & KONT_DAG_SCHEME_OWNED) == 0u) return 0;
    if (metal_moe_4sg_min_batch > 0xFFFFu || metal_moe_4sg_min_dim > 0xFFFFu ||
        metal_moe_rms_min_batch > 0xFFFFu || metal_fused_swiglu_max_b > 0xFFFFu ||
        metal_multi_proj_max_b > 0xFFFFu || cuda_graph_max_batch > 0xFFFFu) {
        return 0;
    }
    kont_dag_desc_t dag;
    memset(&dag, 0, sizeof(dag));
    dag.dag_digest_fnv64         = dag_digest_fnv64;
    dag.flags                    = flags;
    dag.cpu_gqa_min_ops          = cpu_gqa_min_ops;
    dag.cpu_mla_min_ops          = cpu_mla_min_ops;
    dag.cpu_ssm_min_ops          = cpu_ssm_min_ops;
    dag.metal_moe_4sg_min_batch  = (uint16_t)metal_moe_4sg_min_batch;
    dag.metal_moe_4sg_min_dim    = (uint16_t)metal_moe_4sg_min_dim;
    dag.metal_moe_rms_min_batch  = (uint16_t)metal_moe_rms_min_batch;
    dag.metal_fused_swiglu_max_b = (uint16_t)metal_fused_swiglu_max_b;
    dag.metal_multi_proj_max_b   = (uint16_t)metal_multi_proj_max_b;
    dag.cuda_graph_max_batch     = (uint16_t)cuda_graph_max_batch;
    dag.generation               = generation;
    return kont_engine_install_dag(eng, regime, require_0ulp, &dag);
}

int32_t kont_engine_hotswap_plan(kont_engine_t *eng, int32_t regime, int32_t require_0ulp) {
    if (!eng || !eng->ops || !eng->model) return 0;
    if (regime < KONT_REGIME_DECODE || regime > KONT_REGIME_MIXED) return 0;
    kont_dag_desc_t dag;
    kont_dag_desc_init_default(&dag, require_0ulp ? 1u : 0u);
    return kont_engine_install_dag(eng, regime, require_0ulp, &dag);
}

uint64_t kont_engine_active_dag_digest(const kont_engine_t *eng) {
    if (!eng) return 0ULL;
    kont_engine_t *m_eng = (kont_engine_t *)eng;
    pthread_mutex_lock(&m_eng->plan_lock);
    uint64_t dig = m_eng->active_plan ? m_eng->active_plan->dag.dag_digest_fnv64 : 0ULL;
    pthread_mutex_unlock(&m_eng->plan_lock);
    return dig;
}

uint32_t kont_engine_active_dag_flags(const kont_engine_t *eng) {
    if (!eng) return 0u;
    kont_engine_t *m_eng = (kont_engine_t *)eng;
    pthread_mutex_lock(&m_eng->plan_lock);
    uint32_t fl = m_eng->active_plan ? m_eng->active_plan->dag.flags : 0u;
    pthread_mutex_unlock(&m_eng->plan_lock);
    return fl;
}

uint32_t kont_engine_active_dag_generation(const kont_engine_t *eng) {
    if (!eng) return 0u;
    kont_engine_t *m_eng = (kont_engine_t *)eng;
    pthread_mutex_lock(&m_eng->plan_lock);
    uint32_t gen = m_eng->active_plan ? m_eng->active_plan->dag.generation : 0u;
    pthread_mutex_unlock(&m_eng->plan_lock);
    return gen;
}

int32_t kont_engine_active_dag_copy(const kont_engine_t *eng, kont_dag_desc_t *out) {
    if (!eng || !out) return 0;
    kont_engine_t *m_eng = (kont_engine_t *)eng;
    pthread_mutex_lock(&m_eng->plan_lock);
    int32_t ok = 0;
    if (m_eng->active_plan) {
        *out = m_eng->active_plan->dag;
        ok = 1;
    }
    pthread_mutex_unlock(&m_eng->plan_lock);
    return ok;
}

uint64_t kont_engine_active_plan_digest(const kont_engine_t *eng) {
    if (!eng) return 0ULL;
    kont_engine_t *m_eng = (kont_engine_t *)eng;
    pthread_mutex_lock(&m_eng->plan_lock);
    uint64_t d = (m_eng->active_plan && m_eng->active_plan->plan_bytecode)
                 ? m_eng->active_plan->plan_bytecode->plan_digest_fnv64 : 0ULL;
    pthread_mutex_unlock(&m_eng->plan_lock);
    return d;
}

uint32_t kont_engine_active_plan_op_count(const kont_engine_t *eng) {
    if (!eng) return 0u;
    kont_engine_t *m_eng = (kont_engine_t *)eng;
    pthread_mutex_lock(&m_eng->plan_lock);
    uint32_t n = (m_eng->active_plan && m_eng->active_plan->plan_bytecode)
                 ? m_eng->active_plan->plan_bytecode->op_count : 0u;
    pthread_mutex_unlock(&m_eng->plan_lock);
    return n;
}

uint32_t kont_engine_active_plan_scheme_owned(const kont_engine_t *eng) {
    if (!eng) return 0u;
    kont_engine_t *m_eng = (kont_engine_t *)eng;
    pthread_mutex_lock(&m_eng->plan_lock);
    uint32_t s = (m_eng->active_plan && m_eng->active_plan->plan_bytecode)
                 ? (uint32_t)m_eng->active_plan->plan_bytecode->scheme_owned : 0u;
    pthread_mutex_unlock(&m_eng->plan_lock);
    return s;
}

uint32_t kont_engine_active_plan_ext_provider_ops(const kont_engine_t *eng) {
    if (!eng) return 0u;
    kont_engine_t *m_eng = (kont_engine_t *)eng;
    pthread_mutex_lock(&m_eng->plan_lock);
    uint32_t e = (m_eng->active_plan && m_eng->active_plan->plan_bytecode)
                 ? m_eng->active_plan->plan_bytecode->ext_provider_ops : 0u;
    pthread_mutex_unlock(&m_eng->plan_lock);
    return e;
}

uint32_t kont_engine_active_plan_unrolled_layers(const kont_engine_t *eng) {
    if (!eng) return 0u;
    kont_engine_t *m_eng = (kont_engine_t *)eng;
    pthread_mutex_lock(&m_eng->plan_lock);
    uint32_t u = (m_eng->active_plan && m_eng->active_plan->plan_bytecode)
                 ? (uint32_t)m_eng->active_plan->plan_bytecode->unrolled_layers : 0u;
    pthread_mutex_unlock(&m_eng->plan_lock);
    return u;
}

uint32_t kont_engine_active_plan_fused_saved_ops(const kont_engine_t *eng) {
    if (!eng) return 0u;
    kont_engine_t *m_eng = (kont_engine_t *)eng;
    pthread_mutex_lock(&m_eng->plan_lock);
    uint32_t f = (m_eng->active_plan && m_eng->active_plan->plan_bytecode)
                 ? m_eng->active_plan->plan_bytecode->fused_saved_ops : 0u;
    pthread_mutex_unlock(&m_eng->plan_lock);
    return f;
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

void kont_engine_set_wake_fd(kont_engine_t *eng, int32_t wake_fd) {
    if (!eng || !eng->ops || !eng->ops->set_wake_fd) return;
    eng->ops->set_wake_fd(eng->backend_ctx, wake_fd);
}

int32_t kont_engine_ticket_status(kont_engine_t *eng, kont_exec_ticket_t ticket) {
    if (!eng || !eng->ops) return -1;
    if (ticket.backend_id != (int32_t)eng->ops->backend_id || ticket.slot_id < 0) return -1;
    if (!eng->ops->ticket_status) return 1;
    return eng->ops->ticket_status(eng->backend_ctx, ticket);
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

uint64_t kont_engine_gpu_cmd_count(const kont_engine_t *eng) { kont_gpu_timeline_stats_t st; return kont_engine_gpu_timeline_stats(eng, &st) ? st.cmd_count : 0ULL; }
double kont_engine_gpu_active_ms_total(const kont_engine_t *eng) { kont_gpu_timeline_stats_t st; return kont_engine_gpu_timeline_stats(eng, &st) ? st.gpu_active_ms_total : 0.0; }
double kont_engine_gpu_union_active_ms_total(const kont_engine_t *eng) { kont_gpu_timeline_stats_t st; return kont_engine_gpu_timeline_stats(eng, &st) ? st.gpu_union_active_ms_total : 0.0; }
double kont_engine_gpu_overlap_ms_total(const kont_engine_t *eng) { kont_gpu_timeline_stats_t st; return kont_engine_gpu_timeline_stats(eng, &st) ? st.gpu_overlap_ms_total : 0.0; }
double kont_engine_gpu_window_ms_total(const kont_engine_t *eng) { kont_gpu_timeline_stats_t st; return kont_engine_gpu_timeline_stats(eng, &st) ? st.gpu_window_ms_total : 0.0; }
double kont_engine_gpu_gap_ms_total(const kont_engine_t *eng) { kont_gpu_timeline_stats_t st; return kont_engine_gpu_timeline_stats(eng, &st) ? st.gpu_gap_ms_total : 0.0; }
double kont_engine_gpu_host_wait_ms_total(const kont_engine_t *eng) { kont_gpu_timeline_stats_t st; return kont_engine_gpu_timeline_stats(eng, &st) ? st.host_wait_ms_total : 0.0; }
double kont_engine_gpu_last_active_ms(const kont_engine_t *eng) { kont_gpu_timeline_stats_t st; return kont_engine_gpu_timeline_stats(eng, &st) ? st.last_gpu_active_ms : 0.0; }
double kont_engine_gpu_last_gap_ms(const kont_engine_t *eng) { kont_gpu_timeline_stats_t st; return kont_engine_gpu_timeline_stats(eng, &st) ? st.last_gpu_gap_ms : 0.0; }
uint64_t kont_engine_lineage_gqa_batches(const kont_engine_t *eng) { kont_gpu_timeline_stats_t st; return kont_engine_gpu_timeline_stats(eng, &st) ? st.lineage_gqa_batches : 0ULL; }
uint64_t kont_engine_lineage_slabs_saved(const kont_engine_t *eng) { kont_gpu_timeline_stats_t st; return kont_engine_gpu_timeline_stats(eng, &st) ? st.lineage_shared_slabs_saved : 0ULL; }
uint64_t kont_engine_lineage_kv_bytes_saved(const kont_engine_t *eng) { kont_gpu_timeline_stats_t st; return kont_engine_gpu_timeline_stats(eng, &st) ? st.lineage_kv_bytes_saved : 0ULL; }

#if !(defined(KONT_ENABLE_METAL) && defined(__APPLE__))
int32_t kont_verify_lineage_gqa_0ulp(uint32_t head_dim, uint32_t batch_size,
                                     uint32_t shared_tokens, uint32_t private_tokens) {
    (void)head_dim; (void)batch_size; (void)shared_tokens; (void)private_tokens;
    return 1;
}
#endif
