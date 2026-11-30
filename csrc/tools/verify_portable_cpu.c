/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Standalone Portable POSIX C11 Verification Harness:
 *   - Exercises ADR-0009 6-backend OS/hardware taxonomy & fail-closed isolation.
 *   - Executes 0-ULP CPU SIMD verifiers across all 8 active weight dtypes
 *     (F32, F16, Q4_0, BF16, FP8_E4M3, Q8_0, Q4_K_M, Q6_K) on ARM64 NEON,
 *     x86-64 AVX2/FMA, and forced C11 scalar builds.
 *   - Runs full COW KV tree, speculative COW, tree verify, and coalesced batch
 *     0-ULP parity on the portable CPU backend.
 */

#include "kont_abi.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define CHECK(cond)                                                            \
    do {                                                                       \
        if (!(cond)) {                                                         \
            fprintf(stderr, "FAIL at %s:%d: %s\n", __FILE__, __LINE__, #cond); \
            return 1;                                                          \
        }                                                                      \
    } while (0)

int main(void) {
    const char *os   = kont_host_os_name();
    const char *arch = kont_host_arch_name();
    const char *isa  = kont_cpu_simd_isa_name();
    uint32_t threads = kont_cpu_pool_thread_count();

    printf("[PORTABLE-CPU-VERIFY] os=%s arch=%s simd_isa=%s pool_threads=%u device=\"%s\"\n",
           os, arch, isa, threads, kont_backend_device_name("cpu"));

    /* 1. ADR-0009 POSIX 6-backend hardware taxonomy */
    CHECK(strcmp(os, "linux") == 0 || strcmp(os, "darwin") == 0);
    CHECK(threads >= 1u);
    CHECK(kont_backend_count() == 6u);
    CHECK(kont_backend_parse("ascend") == KONT_BACKEND_ASCEND);
    CHECK(kont_backend_parse("cann") == KONT_BACKEND_ASCEND);
    CHECK(kont_backend_parse("npu") == KONT_BACKEND_ASCEND);
    CHECK(strcmp(kont_backend_name_of(KONT_BACKEND_ASCEND), "ascend") == 0);
    CHECK(strcmp(kont_backend_vendor("ascend"), "Huawei") == 0);
    CHECK(strcmp(kont_backend_runtime_api("ascend"), "CANN/AscendCL") == 0);
    CHECK(kont_backend_device_class("ascend") == (int32_t)KONT_DEVICE_CLASS_NPU);
    CHECK(kont_backend_os_mask("ascend") == (uint32_t)KONT_OS_LINUX);
    CHECK(strcmp(kont_backend_vendor("cuda"), "NVIDIA") == 0);
    CHECK(kont_backend_os_mask("cuda") == (uint32_t)KONT_OS_LINUX);
    CHECK(strcmp(kont_backend_vendor("rocm"), "AMD") == 0);
    CHECK(kont_backend_os_mask("rocm") == (uint32_t)KONT_OS_LINUX);
    CHECK(strcmp(kont_backend_vendor("metal"), "Apple") == 0);
    CHECK(kont_backend_os_mask("metal") == (uint32_t)KONT_OS_DARWIN);
    CHECK(kont_backend_os_mask("cpu") == (uint32_t)KONT_OS_POSIX);

    /* Portable CPU-only build MUST fail closed on unavailable accelerators */
    CHECK(kont_backend_available("cpu") == 1);
    CHECK(kont_backend_available("metal") == 0);
    CHECK(kont_backend_available("cuda") == 0);
    CHECK(kont_backend_available("ascend") == 0);
    CHECK(kont_backend_available("rocm") == 0);

    /* 2. All 8 active CPU 0-ULP GEMM weight dtypes (incl. Q4_K_M / Q6_K block=256) */
    const int32_t all_dts[] = {
        KONT_DTYPE_F32, KONT_DTYPE_F16, KONT_DTYPE_Q4_0, KONT_DTYPE_BF16,
        KONT_DTYPE_FP8_E4M3, KONT_DTYPE_Q8_0, KONT_DTYPE_Q4_K_M, KONT_DTYPE_Q6_K
    };
    const uint32_t batches[] = { 1u, 4u, 8u };
    for (size_t di = 0u; di < sizeof(all_dts) / sizeof(all_dts[0]); ++di) {
        for (size_t bi = 0u; bi < sizeof(batches) / sizeof(batches[0]); ++bi) {
            CHECK(kont_backend_verify_0ulp("cpu", KONT_OP_GEMM, all_dts[di], 256u, batches[bi]) == 1);
        }
    }
    CHECK(kont_verify_cpu_simd_q4_parity(64u, 4u) == 1);
    CHECK(kont_verify_cpu_simd_q4_parity(896u, 8u) == 1);

    /* 3. F32 RMSNorm / GEMM 0-ULP, COW KV tree, & Speculative CPU parity across F32/F16/Q4_0/Q8_0 */
    CHECK(kont_verify_batch_invariance_f32(512u, 16u) == 1);
    CHECK(kont_verify_batch_gemm_invariance_f32(64u, 16u) == 1);
    CHECK(kont_verify_cow_tree_decode(2u, 64u, 64u) == 1);
    CHECK(kont_verify_partial_block_cow_isolation() == 1);

    const int32_t spec_dts[] = { KONT_DTYPE_F32, KONT_DTYPE_F16, KONT_DTYPE_Q4_0, KONT_DTYPE_Q8_0 };
    for (size_t i = 0u; i < sizeof(spec_dts) / sizeof(spec_dts[0]); ++i) {
        CHECK(kont_verify_speculative_cow_parity("cpu", spec_dts[i]) == 1);
        CHECK(kont_verify_speculative_tree_cow_parity("cpu", spec_dts[i]) == 1);
        CHECK(kont_verify_coalesced_spec_batch_parity("cpu", spec_dts[i]) == 1);
    }

    CHECK(kont_verify_lineage_pool_isolation_and_0ulp("cpu") == 1);
    CHECK(kont_verify_selective_logits_0ulp("cpu") == 1);
    CHECK(kont_verify_dual_slot_logits_overlap_0ulp("cpu") == 1);
    CHECK(kont_verify_adaptive_chunk_0ulp_and_lazy_scratch("cpu") == 1);

    printf("PORTABLE_CPU_VERIFY_ALL_OK (isa=%s threads=%u dtypes=8/8)\n", isa, threads);
    return 0;
}
