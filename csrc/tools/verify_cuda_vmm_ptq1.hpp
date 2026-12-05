/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Modular CUDA CI Suite: Pure Float-Pipe Algebraic-Collapse `PTQ1_0` 0-ULP
 * Batch-Invariant Microkernel & Live DAG Predicate Parity
 * (`verify_cuda_ptq1_algebraic_0ulp`, `Kontinuum.Runtime.SmpBatchSamplerAndCudaPtq1`).
 */

#ifndef KONT_VERIFY_CUDA_VMM_PTQ1_HPP
#define KONT_VERIFY_CUDA_VMM_PTQ1_HPP

static int verify_cuda_ptq1_algebraic_0ulp(void) {
    /* 1. Exhaustive 256/256 packed-byte algebraic-collapse telescoping identity. */
    static const uint8_t pow3[5] = { 1u, 3u, 9u, 27u, 81u };
    const float y[5] = { 0.3125f, -0.75f, 1.25f, -0.5f, 0.875f };
    const float sumy = y[0] + y[1] + y[2] + y[3] + y[4];
    const float yl[5] = {
        y[0] - 3.0f * y[1],
        y[1] - 3.0f * y[2],
        y[2] - 3.0f * y[3],
        y[3] - 3.0f * y[4],
        y[4]
    };
    for (uint32_t b = 0u; b < 256u; ++b) {
        float exact = 0.0f;
        for (uint32_t n = 0u; n < 5u; ++n) {
            uint8_t q = (uint8_t)(b * pow3[n]);
            int32_t t = (int32_t)(((uint32_t)q * 3u) >> 8u) - 1;
            exact += (float)t * y[n];
        }
        float u = (float)b * (1.0f / 256.0f);
        float alg = floorf(3.0f * u) * yl[0]
                  + floorf(9.0f * u) * yl[1]
                  + floorf(27.0f * u) * yl[2]
                  + floorf(81.0f * u) * yl[3]
                  + floorf(243.0f * u) * yl[4]
                  - sumy;
        CHECK(std::fabs(exact - alg) < 1e-5f);
    }

    /* 2. Registry resolution confirms PTQ1_0 GEMM binds to algebraic-collapse kernel. */
    static const kont_dtype_t kvs[3] = { KONT_DTYPE_F32, KONT_DTYPE_F16, KONT_DTYPE_Q8_0 };
    for (int ki = 0; ki < 3; ++ki) {
        const char *kn = kont_registry_lookup_name(
            KONT_BACKEND_CUDA, KONT_OP_GEMM, KONT_DTYPE_PTQ1_0, KONT_DTYPE_F32, kvs[ki], 1, 1);
        CHECK(kn && std::strcmp(kn, "kont_cu_gemm_ptq1_alg_0ulp") == 0);
    }

    /* 3. Kernel-level 0-ULP batch invariance (B=1 == B=4 == B=13 memcmp==0) &
     *    numerical parity vs scalar `kont_cu_gemm_tiled_8dt_0ulp` across K in {128, 256, 512}. */
    const uint32_t ks[3] = { 128u, 256u, 512u };
    const uint32_t ns[2] = { 37u, 128u };
    for (int ki = 0; ki < 3; ++ki) {
        const uint32_t K = ks[ki];
        const uint32_t nb = K >> 7u;
        for (int ni = 0; ni < 2; ++ni) {
            const uint32_t N = ns[ni];
            const uint32_t Bmax = 13u;
            std::vector<float> A((size_t)Bmax * K);
            std::vector<uint8_t> W((size_t)N * nb * 28u);
            for (size_t i = 0; i < A.size(); ++i) {
                A[i] = 0.0625f * (float)((int)(i * 17u % 33u) - 16);
            }
            for (uint32_t row = 0u; row < N; ++row) {
                for (uint32_t blk = 0u; blk < nb; ++blk) {
                    uint8_t *bp = W.data() + ((size_t)row * nb + blk) * 28u;
                    for (uint32_t j = 0u; j < 26u; ++j) {
                        bp[j] = (uint8_t)((row * 37u + blk * 73u + j * 19u + 5u) & 0xFFu);
                    }
                    /* FP16 scale = 0.25f (0x3400 LE) or 0.5f (0x3800 LE) */
                    uint16_t d16 = ((row + blk) & 1u) ? 0x3800u : 0x3400u;
                    bp[26] = (uint8_t)(d16 & 0xFFu);
                    bp[27] = (uint8_t)(d16 >> 8u);
                }
            }
            std::vector<float> c_b1(N, 0.0f);
            std::vector<float> c_b4((size_t)4u * N, 0.0f);
            std::vector<float> c_b13((size_t)Bmax * N, 0.0f);
            std::vector<float> c_ref((size_t)Bmax * N, 0.0f);

            cu_launch_gemm_ptq1_alg_0ulp(NULL, A.data(), W.data(), c_b1.data(), 1u, N, K);
            cu_launch_gemm_ptq1_alg_0ulp(NULL, A.data(), W.data(), c_b4.data(), 4u, N, K);
            cu_launch_gemm_ptq1_alg_0ulp(NULL, A.data(), W.data(), c_b13.data(), Bmax, N, K);
            cu_launch_gemm_tiled(NULL, A.data(), W.data(), c_ref.data(), Bmax, N, K,
                                 (uint32_t)KONT_DTYPE_PTQ1_0, 0ULL);

            /* Literal 0-ULP batch invariance: row 0 identical across B=1, B=4, B=13; rows 0..3 across B=4, B=13. */
            CHECK(std::memcmp(c_b1.data(), c_b4.data(), (size_t)N * sizeof(float)) == 0);
            CHECK(std::memcmp(c_b1.data(), c_b13.data(), (size_t)N * sizeof(float)) == 0);
            CHECK(std::memcmp(c_b4.data(), c_b13.data(), (size_t)4u * N * sizeof(float)) == 0);

            /* Numerical parity with scalar PTQ1_0 tiled GEMM across all 13 x N outputs. */
            float max_diff = 0.0f;
            for (size_t i = 0; i < c_b13.size(); ++i) {
                float df = std::fabs(c_b13[i] - c_ref[i]);
                if (df > max_diff) max_diff = df;
            }
            CHECK(max_diff <= 1e-4f);
        }
    }

    /* 4. Declarative Compute DAG predicate check (`KONT_DAG_CUDA_PTQ1_ALG_COLLAPSE`). */
    kont_dag_desc_t d_on, d_off;
    kont_dag_desc_init_default(&d_on, 1u);
    CHECK(kont_dag_desc_validate(&d_on, 1u) == 1);
    CHECK(kont_dag_cuda_ptq1_alg_collapse(&d_on, (uint32_t)KONT_DTYPE_PTQ1_0, 128u) == 1);
    CHECK(kont_dag_cuda_ptq1_alg_collapse(&d_on, (uint32_t)KONT_DTYPE_PTQ1_0, 64u) == 0);
    CHECK(kont_dag_cuda_ptq1_alg_collapse(&d_on, (uint32_t)KONT_DTYPE_F16, 256u) == 0);

    d_off = d_on;
    d_off.flags &= ~KONT_DAG_CUDA_PTQ1_ALG_COLLAPSE;
    d_off.dag_digest_fnv64 = kont_dag_desc_digest_fnv64(&d_off);
    CHECK(kont_dag_desc_validate(&d_off, 1u) == 1);
    CHECK(kont_dag_cuda_ptq1_alg_collapse(&d_off, (uint32_t)KONT_DTYPE_PTQ1_0, 256u) == 0);

    return 0;
}

#endif /* KONT_VERIFY_CUDA_VMM_PTQ1_HPP */
