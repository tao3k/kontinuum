/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Layer-4 Dynamic Shared-Library Provider Plugin ABI (`kont_provider_plugin.h`).
 *
 * Implements Priority 4 (Stage III — Provider Ecosystem) of
 * `docs/architecture/runtime/composable-continuation-program-and-plan-ir.org`:
 *   - Zero compile-time vendor SDK lock-in (`libcublasLt.so`, CUTLASS,
 *     FlashInfer, cuDNN SDPA) via POSIX `dlopen`/`dlsym` bare-device-pointer
 *     plugin loading.
 *   - Strictly preserves Stop-Loss #2 (zero new naive handwritten CUDA compute
 *     kernels; native CUDA kernel registry remains frozen at 93u).
 *   - Enforces fail-closed `Audit0ULP` custody: dynamically loaded external
 *     plugins NEVER downgrade `Audit0ULP` unless explicitly 0-ULP probe-verified
 *     (and built-in dynamic `cuBLASLt` strictly sets `supports_audit_0ulp = 0`).
 *   - Pure C11 validation helper (`kont_provider_validate_plugin_desc`) is
 *     verified bit-accurately by CBMC Harness #41 (`provider-plugin-abi-c11`).
 */

#ifndef KONT_PROVIDER_PLUGIN_H
#define KONT_PROVIDER_PLUGIN_H

#include "kont_linear_backend.h"

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_PROVIDER_PLUGIN_MAGIC    0x4B505256u /* "KPRV" */
#define KONT_PROVIDER_PLUGIN_ABI_V1   1u
#define KONT_PROVIDER_MAX_PLUGINS     8u

#define KONT_PROVIDER_FLAG_LINEAR     (1u << 0)
#define KONT_PROVIDER_FLAG_ATTN       (1u << 1)
#define KONT_PROVIDER_FLAG_CUDA_BAREPTR (1u << 2)
#define KONT_PROVIDER_FLAG_KNOWN_MASK 0x07u

/* Descriptor filled by a shared-library plugin's exported
 * `int32_t kont_provider_plugin_init_v1(kont_provider_plugin_desc_t *out_desc)`
 * symbol. All pointers must stay valid until `shutdown()` is invoked on unload. */
typedef struct {
    uint32_t                        magic;
    uint32_t                        abi_version;
    uint32_t                        struct_size;
    uint32_t                        flags;
    const char                     *plugin_name;
    const kont_linear_ops_t        *linear_ops;   /* Optional (e.g. cuBLASLt / CUTLASS) */
    const kont_attn_provider_ops_t *attn_ops;     /* Optional (e.g. FlashInfer / cuDNN SDPA) */
    void                          (*shutdown)(void);
} kont_provider_plugin_desc_t;

typedef int32_t (*kont_provider_plugin_init_v1_fn)(kont_provider_plugin_desc_t *out_desc);

/* Pure C11 fail-closed ABI validator (directly verified by CBMC #41):
 *   - Checks `magic`, `abi_version`, `struct_size`, unknown flags, non-empty name,
 *     and at least one valid ops vtable (`linear_ops` or `attn_ops`).
 *   - Rejects any plugin claiming `supports_audit_0ulp != 0` unless
 *     `audit_0ulp_probe_passed != 0` (fail-closed custody).
 *   - Rejects any linear/attention vtable with missing `encode_*` or zero masks.
 * Returns 1 if admissible, 0 otherwise. */
int32_t kont_provider_validate_plugin_desc(const kont_provider_plugin_desc_t *desc,
                                           int32_t audit_0ulp_probe_passed);

/* Dynamically load a Layer-4 external provider shared library (`.so`/`.dylib`)
 * exporting `kont_provider_plugin_init_v1`, validate its descriptor fail-closed,
 * and register its bare-device-pointer linear and/or attention ops.
 * Returns 1 on success, 0 on fail-closed rejection or load failure. */
int32_t kont_provider_load_plugin_so(const char *so_path);

/* Load a colon-separated list of plugin paths (e.g. from `KONTINUUM_PROVIDER_PLUGINS`).
 * Returns count of successfully loaded plugins (>= 0), or -1 if any entry failed
 * when `fail_closed != 0`. */
int32_t kont_provider_load_plugin_list(const char *colon_paths, int32_t fail_closed);

/* Unregister all dynamically loaded plugin vtables, invoke plugin `shutdown()`,
 * and `dlclose()` every loaded library handle cleanly (zero leaks). */
int32_t kont_provider_unload_all_plugins(void);

uint32_t    kont_provider_loaded_plugin_count(void);
const char *kont_provider_loaded_plugin_name(uint32_t idx);

/* Built-in zero-compile-dependency dynamic `libcublasLt.so` bare-`CUdeviceptr`
 * provider bridge (`FastCommodity` only; `supports_audit_0ulp = 0`).
 * Passing NULL/"" probes standard NVIDIA runtime SONAMEs (`libcublasLt.so.12`,
 * `libcublasLt.so.11`, `libcublasLt.so`). Returns 1 if dynamically bound and
 * registered, 0 if unavailable (clean fail-closed fallback to native kernels). */
int32_t  kont_linear_cuda_cublaslt_register_dynamic(const char *cublaslt_so_path);
int32_t  kont_linear_cuda_cublaslt_unregister_dynamic(void);
uint64_t kont_linear_cuda_cublaslt_dispatch_count(void);

/* Portable C11 self-test: checks fail-closed descriptor validation, optional
 * live `dlopen()` of a compiled reference Layer-4 plugin `.so`/`.dylib`,
 * `FastCommodity` bare-pointer dispatch, `Audit0ULP` non-downgrade isolation,
 * and zero-leak unload. */
int32_t kont_provider_plugin_self_test(const char *ref_plugin_so_path);

#ifdef __cplusplus
}
#endif

#endif /* KONT_PROVIDER_PLUGIN_H */
