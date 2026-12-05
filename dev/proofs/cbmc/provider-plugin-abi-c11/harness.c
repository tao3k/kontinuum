/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bit-Accurate C11 Verification Harness (#42):
 *   Layer-4 Dynamic Shared-Library Provider Plugin ABI Validator
 *   (`csrc/backends/linear/kontinuum_cuda_providers.c::kont_provider_validate_plugin_desc`)
 *   & Fail-Closed `Audit0ULP` Non-Downgrade Custody.
 *
 *   Directly `#include`s production `kontinuum_cuda_providers.c` (with
 *   `KONT_CBMC_VALIDATE_ONLY` so CBMC verifies the exact validator compiled into
 *   `libkontinuum_substrate` without POSIX `dlopen` syscall stubs):
 *     1. Rejects invalid magic / ABI version / struct_size / unknown flags.
 *     2. Rejects any unprobed dynamic plugin claiming `supports_audit_0ulp != 0`.
 *     3. Rejects any plugin with NULL `encode_gemm` / `encode_attn` callbacks or zero masks.
 *     4. Admits valid FastCommodity bare-device-pointer linear + attention plugins cleanly.
 *
 * CBMC_FLAGS: --bounds-check --pointer-check --signed-overflow-check --div-by-zero-check
 * CBMC_MUTANTS: MUTANT_ALLOW_BAD_PLUGIN_MAGIC MUTANT_ALLOW_UNPROBED_AUDIT_PLUGIN MUTANT_ALLOW_NULL_ENCODE_CB MUTANT_ALLOW_UNKNOWN_PLUGIN_FLAGS
 */

#include <assert.h>
#include <stdint.h>

#define KONT_CBMC_VALIDATE_ONLY 1
#include "kont_provider_plugin.h"
#include "../../../../csrc/backends/linear/kontinuum_cuda_providers.c"

extern uint32_t nondet_uint32(void);
extern int32_t  nondet_int32(void);

static int32_t stub_encode_gemm(const kont_linear_gemm_desc_t *d) { (void)d; return 1; }
static int32_t stub_encode_attn(const kont_attn_provider_desc_t *d) { (void)d; return 1; }

static int32_t check_desc_under_mutant(const kont_provider_plugin_desc_t *desc,
                                       int32_t audit_probe_passed) {
#ifdef MUTANT_ALLOW_BAD_PLUGIN_MAGIC
    if (desc && desc->magic != KONT_PROVIDER_PLUGIN_MAGIC) return 1;
#endif
#ifdef MUTANT_ALLOW_UNPROBED_AUDIT_PLUGIN
    if (desc && audit_probe_passed == 0 &&
        ((desc->linear_ops && desc->linear_ops->supports_audit_0ulp != 0) ||
         (desc->attn_ops && desc->attn_ops->supports_audit_0ulp != 0))) {
        return 1;
    }
#endif
#ifdef MUTANT_ALLOW_NULL_ENCODE_CB
    if (desc && ((desc->linear_ops && desc->linear_ops->encode_gemm == NULL) ||
                 (desc->attn_ops && desc->attn_ops->encode_attn == NULL))) {
        return 1;
    }
#endif
#ifdef MUTANT_ALLOW_UNKNOWN_PLUGIN_FLAGS
    if (desc && (desc->flags & ~KONT_PROVIDER_FLAG_KNOWN_MASK) != 0u) return 1;
#endif
    return kont_provider_validate_plugin_desc(desc, audit_probe_passed);
}

int main(void) {
    uint32_t magic      = nondet_uint32();
    uint32_t abi_ver    = nondet_uint32();
    uint32_t s_size     = nondet_uint32();
    uint32_t flags      = nondet_uint32();
    int32_t  lin_0ulp   = nondet_int32();
    int32_t  attn_0ulp  = nondet_int32();
    uint32_t lin_mask   = nondet_uint32();
    uint32_t attn_k     = nondet_uint32();
    uint32_t attn_dt    = nondet_uint32();
    int32_t  has_lin_cb = nondet_int32();
    int32_t  has_att_cb = nondet_int32();
    int32_t  probe_ok   = nondet_int32();

    kont_linear_ops_t lin = {
        .id                  = KONT_LINEAR_PROV_CUDA_CUTLASS,
        .name                = "cutlass-cbmc",
        .device_backend      = KONT_BACKEND_CUDA,
        .supports_audit_0ulp = (lin_0ulp != 0) ? 1 : 0,
        .dtype_mask          = lin_mask,
        .available           = NULL,
        .encode_gemm         = (has_lin_cb != 0) ? stub_encode_gemm : NULL
    };

    kont_attn_provider_ops_t attn = {
        .id                  = KONT_ATTN_PROV_FLASHINFER,
        .name                = "flashinfer-cbmc",
        .device_backend      = KONT_BACKEND_CUDA,
        .supports_audit_0ulp = (attn_0ulp != 0) ? 1 : 0,
        .attn_kind_mask      = attn_k,
        .kv_dtype_mask       = attn_dt,
        .available           = NULL,
        .encode_attn         = (has_att_cb != 0) ? stub_encode_attn : NULL
    };

    kont_provider_plugin_desc_t desc = {
        .magic       = magic,
        .abi_version = abi_ver,
        .struct_size = s_size,
        .flags       = flags,
        .plugin_name = "cbmc-ref-plugin",
        .linear_ops  = ((flags & KONT_PROVIDER_FLAG_LINEAR) != 0u) ? &lin : NULL,
        .attn_ops    = ((flags & KONT_PROVIDER_FLAG_ATTN) != 0u) ? &attn : NULL,
        .shutdown    = NULL
    };

    int32_t admitted = check_desc_under_mutant(&desc, (probe_ok != 0) ? 1 : 0);

    if (admitted == 1) {
        /* 1. Exact ABI magic, version, struct size, and closed flag domain. */
        assert(desc.magic == KONT_PROVIDER_PLUGIN_MAGIC);
        assert(desc.abi_version == KONT_PROVIDER_PLUGIN_ABI_V1);
        assert(desc.struct_size == (uint32_t)sizeof(kont_provider_plugin_desc_t));
        assert((desc.flags & ~KONT_PROVIDER_FLAG_KNOWN_MASK) == 0u);
        assert(desc.linear_ops != NULL || desc.attn_ops != NULL);

        /* 2. Fail-closed Audit0ULP non-downgrade & non-null callbacks. */
        if (desc.linear_ops != NULL) {
            assert(desc.linear_ops->encode_gemm != NULL);
            assert(desc.linear_ops->dtype_mask != 0u);
            if (probe_ok == 0) assert(desc.linear_ops->supports_audit_0ulp == 0);
        }
        if (desc.attn_ops != NULL) {
            assert(desc.attn_ops->encode_attn != NULL);
            assert(desc.attn_ops->attn_kind_mask != 0u);
            assert(desc.attn_ops->kv_dtype_mask != 0u);
            if (probe_ok == 0) assert(desc.attn_ops->supports_audit_0ulp == 0);
        }
    }

    /* 3. Concrete positive witness: valid FastCommodity CUTLASS + FlashInfer plugin admitted. */
    kont_linear_ops_t good_lin = lin;
    good_lin.supports_audit_0ulp = 0;
    good_lin.dtype_mask = KONT_LINEAR_DTYPE_BIT(KONT_DTYPE_F16);
    good_lin.encode_gemm = stub_encode_gemm;
    kont_attn_provider_ops_t good_attn = attn;
    good_attn.supports_audit_0ulp = 0;
    good_attn.attn_kind_mask = KONT_ATTN_KIND_BIT_GQA;
    good_attn.kv_dtype_mask = KONT_LINEAR_DTYPE_BIT(KONT_DTYPE_F16);
    good_attn.encode_attn = stub_encode_attn;
    kont_provider_plugin_desc_t good = {
        .magic = KONT_PROVIDER_PLUGIN_MAGIC,
        .abi_version = KONT_PROVIDER_PLUGIN_ABI_V1,
        .struct_size = (uint32_t)sizeof(kont_provider_plugin_desc_t),
        .flags = KONT_PROVIDER_FLAG_LINEAR | KONT_PROVIDER_FLAG_ATTN | KONT_PROVIDER_FLAG_CUDA_BAREPTR,
        .plugin_name = "cutlass-flashinfer-v1",
        .linear_ops = &good_lin,
        .attn_ops = &good_attn,
        .shutdown = NULL
    };
    assert(kont_provider_validate_plugin_desc(&good, 0) == 1);
    return 0;
}
