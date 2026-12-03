/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Bare-Device-Pointer Zero-Python Commodity Linear Backend ABI
 * (`csrc/backends/linear/`).
 *
 * Enforces the Leverage-Gated Architecture (`KontinuumLeverageArchitecture`):
 *   - Kontinuum owns its Gerbil Actor distributed/concurrent protocol, Gambit SMP
 *     runtime (SRFI-226/230 + Fiber saturation), C11 COW KV slab arena, proactive
 *     zombie-KV reclaim (Lever B), Byte-DFA/sparse LM-head, and DAG-Attention (Lever A).
 *   - Commodity dense/quantized linear algebra (`kappa -> 1.0`) is decoupled behind
 *     this thin bare-device-pointer C VTable (`MTLBuffer` / `CUdeviceptr` / host ptr),
 *     with zero Python and zero heavy `libtorch` runtime glue.
 *   - Cross-batch 0-ULP bit-exact determinism is an explicit, fail-closed `Audit0ULP`
 *     mode (`KONTINUUM_LINEAR_MODE=audit`), never silently downgraded to a non-0-ULP
 *     provider.
 */

#ifndef KONT_LINEAR_BACKEND_H
#define KONT_LINEAR_BACKEND_H

#include "kont_backend.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    KONT_LINEAR_MODE_FAST_COMMODITY = 0,
    KONT_LINEAR_MODE_AUDIT_0ULP     = 1
} kont_linear_exec_mode_t;

typedef enum {
    KONT_LINEAR_PROV_AUTO           = 0,
    KONT_LINEAR_PROV_METAL_0ULP     = 1,
    KONT_LINEAR_PROV_METAL_MPS      = 2,
    KONT_LINEAR_PROV_CUDA_CUBLASLT  = 3,
    KONT_LINEAR_PROV_CPU_ACCELERATE = 4,
    KONT_LINEAR_PROV_EXTERNAL_C     = 5,
    KONT_LINEAR_PROV_CUDA_CUTLASS   = 6
} kont_linear_provider_id_t;

typedef enum {
    KONT_LINEAR_DTYPE_F32  = KONT_DTYPE_F32,
    KONT_LINEAR_DTYPE_F16  = KONT_DTYPE_F16,
    KONT_LINEAR_DTYPE_Q4_0 = KONT_DTYPE_Q4_0
} kont_linear_dtype_t;

#define KONT_LINEAR_DTYPE_BIT(dt) (1u << (uint32_t)(dt))

/* Bare-device-pointer GEMM descriptor passed directly to commodity or audit
 * linear providers without intermediate tensor wrappers or host copies. */
typedef struct {
    void                   *stream_or_cb;   /* id<MTLCommandBuffer> / CUstream / NULL */
    void                   *aux_state;      /* Optional backend encoder/ctx handle */
    void                   *buf_a;          /* Bare device activation buffer */
    void                   *buf_w;          /* Bare device weight buffer */
    void                   *buf_c;          /* Bare device output buffer */
    uint32_t                B;
    uint32_t                N;
    uint32_t                K;
    uint32_t                weight_dtype;   /* kont_dtype_t */
    kont_linear_exec_mode_t mode;
    int32_t                 prefill;
} kont_linear_gemm_desc_t;

/* Pluggable zero-Python bare-pointer linear provider VTable.
 * External C/C++ libraries (e.g. MPS bare-pointer, cuBLASLt/CUTLASS, ggml, mlx-c)
 * implement this struct and register via `kont_linear_register_external()` at a
 * scheduler wave safe-point. */
typedef struct {
    kont_linear_provider_id_t id;
    const char               *name;
    kont_backend_id_t         device_backend;
    int32_t                   supports_audit_0ulp;
    uint32_t                  dtype_mask;   /* Bitmask of KONT_LINEAR_DTYPE_BIT(*) */
    int32_t                 (*available)(void);
    /* Returns 1 if encoded/executed directly, 0 to fall back (FastCommodity only),
     * or -1 on error. May be NULL for built-in in-engine descriptors. */
    int32_t                 (*encode_gemm)(const kont_linear_gemm_desc_t *desc);
} kont_linear_ops_t;

/* Parse `KONTINUUM_LINEAR_MODE` fail-closed:
 *   - NULL / "" / "fast" / "commodity" -> KONT_LINEAR_MODE_FAST_COMMODITY (returns 1)
 *   - "audit" / "0ulp"                 -> KONT_LINEAR_MODE_AUDIT_0ULP     (returns 1)
 *   - any other value                  -> fail closed                     (returns 0) */
int32_t     kont_linear_parse_mode(const char *mode_str, kont_linear_exec_mode_t *out_mode);
const char *kont_linear_mode_name(kont_linear_exec_mode_t mode);

/* Register or unregister (ops == NULL) an external bare-pointer C/C++ linear
 * provider at a scheduler wave safe-point. Returns 1 on success, 0 on invalid ops. */
int32_t                  kont_linear_register_external(const kont_linear_ops_t *ops);
const kont_linear_ops_t *kont_linear_get_external(void);

/* Select the active linear provider matching `linear_backend_mode_custody.qnt`:
 *   - Under `AUDIT_0ULP`: NEVER returns a provider with `supports_audit_0ulp == 0`
 *     (fail-closed NULL if no verified 0-ULP provider exists for (dev, weight_dtype)).
 *   - Under `FAST_COMMODITY`: prefers a registered matching external C provider,
 *     then vendor commodity (MPS / cuBLASLt / Accelerate), then built-in 0-ULP. */
const kont_linear_ops_t *kont_linear_select(kont_backend_id_t dev,
                                            kont_linear_exec_mode_t mode,
                                            uint32_t weight_dtype,
                                            const char *provider_override);

/* High-level FFI helpers consumed by `kontinuum-serve` (`csrc/ffi-engine.ss`):
 *  - `resolve_det_flag`: returns 1 for audit, 0 for fast, -1 on invalid mode or
 *    unverified audit provider (fail-closed).
 *  - `active_provider_name`: returns resolved provider name or "unavailable".
 *  - `active_is_0ulp`: returns 1 iff the active resolved provider guarantees 0-ULP. */
int32_t     kont_linear_resolve_det_flag(const char *backend_name,
                                         const char *mode_str,
                                         uint32_t weight_dtype);
const char *kont_linear_active_provider_name(const char *backend_name,
                                             const char *mode_str,
                                             uint32_t weight_dtype);
int32_t     kont_linear_active_is_0ulp(const char *backend_name,
                                       const char *mode_str,
                                       uint32_t weight_dtype);

/* Native C11 self-test verifying fail-closed mode parsing, non-downgrade audit
 * integrity, and bare-pointer external C provider registration/dispatch. */
int32_t     kont_linear_backend_self_test(void);

/* Real bare-MTLBuffer external MPSMatrixMultiplication provider. */
int32_t     kont_linear_mps_register_external(void);
int32_t     kont_linear_mps_unregister_external(void);
uint64_t    kont_linear_mps_dispatch_count(void);
uint64_t    kont_linear_mps_fallback_count(void);
void        kont_linear_mps_reset_stats(void);
int32_t     kont_linear_mps_verify_and_bench(uint32_t B, uint32_t hidden_dim,
                                             uint32_t ffn_dim, uint32_t iters,
                                             double *out_mps_ms, double *out_audit_ms,
                                             float *out_max_abs_diff);
int32_t     kont_linear_mps_bench_real_model(const kont_model_t *m, uint32_t B, uint32_t iters,
                                             double *out_mps_ms, double *out_audit_ms,
                                             float *out_max_abs_diff, uint64_t *out_ext_dispatches);

/* =========================================================================
 * Layer-4 Bare-Device-Pointer External Attention Provider ABI
 * (FlashInfer / cuDNN SDPA / External C — Route 2 Stop-Loss #2:
 *  freeze naive handwritten CUDA attention kernel expansion and route
 *  commodity high-throughput CUDA attention directly on bare device pointers,
 *  fail-closed under Audit0ULP).
 * ========================================================================= */

typedef enum {
    KONT_ATTN_PROV_AUTO        = 0,
    KONT_ATTN_PROV_NATIVE_0ULP = 1,
    KONT_ATTN_PROV_FLASHINFER  = 2,
    KONT_ATTN_PROV_CUDNN_SDPA  = 3,
    KONT_ATTN_PROV_EXTERNAL_C  = 4
} kont_attn_provider_id_t;

#define KONT_ATTN_KIND_BIT_GQA     (1u << 0)
#define KONT_ATTN_KIND_BIT_MLA     (1u << 1)
#define KONT_ATTN_KIND_BIT_DSA_MLA (1u << 2)

typedef struct {
    void                   *stream_or_cb;    /* CUstream / id<MTLCommandBuffer> / NULL */
    void                   *q_buf;           /* Bare device Q buffer */
    void                   *kv_slab_buf;     /* Bare device paged COW KV slab arena */
    void                   *page_table_buf;  /* Bare device page table [B, max_blks] */
    void                   *positions_buf;   /* Bare device positions [B] */
    void                   *out_buf;         /* Bare device attention output buffer */
    void                   *aux_w_uk;        /* Optional MLA U_K weight buffer */
    void                   *aux_w_uv;        /* Optional MLA U_V weight buffer */
    uint32_t                B;
    uint32_t                n_heads;
    uint32_t                n_kv_heads;
    uint32_t                head_dim;
    uint32_t                layer_idx;
    uint32_t                tokens_per_block;
    uint32_t                max_blks;
    uint32_t                block_bytes;
    uint32_t                slot_bytes;
    uint32_t                attn_kind_bit;   /* KONT_ATTN_KIND_BIT_* */
    uint32_t                kv_dtype;        /* kont_dtype_t */
    kont_linear_exec_mode_t mode;
} kont_attn_provider_desc_t;

typedef struct {
    kont_attn_provider_id_t id;
    const char             *name;
    kont_backend_id_t       device_backend;
    int32_t                 supports_audit_0ulp;
    uint32_t                attn_kind_mask;  /* Bitmask of KONT_ATTN_KIND_BIT_* */
    uint32_t                kv_dtype_mask;   /* Bitmask of KONT_LINEAR_DTYPE_BIT(*) */
    int32_t               (*available)(void);
    /* Returns 1 if encoded/executed directly, 0 to fall back (FastCommodity only), -1 on error. */
    int32_t               (*encode_attn)(const kont_attn_provider_desc_t *desc);
} kont_attn_provider_ops_t;

int32_t                         kont_attn_register_external(const kont_attn_provider_ops_t *ops);
const kont_attn_provider_ops_t *kont_attn_get_external(void);
const kont_attn_provider_ops_t *kont_attn_select(kont_backend_id_t dev,
                                                 kont_linear_exec_mode_t mode,
                                                 uint32_t attn_kind_bit,
                                                 uint32_t kv_dtype,
                                                 const char *provider_override);
const char                     *kont_attn_active_provider_name(const char *backend_name,
                                                               const char *mode_str,
                                                               uint32_t attn_kind_bit,
                                                               uint32_t kv_dtype);
int32_t                         kont_attn_provider_self_test(void);

#ifdef __cplusplus
}
#endif

#endif /* KONT_LINEAR_BACKEND_H */
