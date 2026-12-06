/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Portable Multi-Arch SIMD Q4_0 Microkernel & Persistent Row-Parallel Pool:
 *   - ARM64 NEON (`__aarch64__` / `_M_ARM64`): vld2q_f32 + 4-row L1 tile unroll
 *   - x86-64 AVX2/FMA (`__AVX2__` && `__FMA__`): 256-bit nibble unpack + FMADD
 *   - Portable C11 scalar fallback (`KONT_CPU_FORCE_SCALAR` or other arches)
 *   - 65,536-entry IEEE-754 FP16 -> FP32 LUT (initialized once via pthread_once)
 *   - Persistent pthread row-parallel pool (zero per-call thread creation)
 *   - 0-ULP bit-exact invariance across 1-row vs 4-row unroll, batch size B,
 *     batch slot index b, and worker thread count W (proved in Lean 4:
 *     `dev/proofs/lean/CpuSimdQ4Invariance.lean`).
 */

#ifndef KONT_CPU_SIMD_Q4_H
#define KONT_CPU_SIMD_Q4_H

#include "kont_cpu_pool_sync.h"
#include "kont_gemm_4b4r_neon.h"
#include "kont_internal.h"

#include <math.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#if !defined(KONT_CPU_FORCE_SCALAR) && (defined(__aarch64__) || defined(_M_ARM64))
#define KONT_CPU_SIMD_NEON 1
#include <arm_neon.h>
#elif !defined(KONT_CPU_FORCE_SCALAR) && defined(__AVX2__) && defined(__FMA__)
#define KONT_CPU_SIMD_AVX2 1
#include <immintrin.h>
#else
#define KONT_CPU_SIMD_SCALAR 1
#endif

/* =========================================================================
 * 1. Architecture Reporting & 65,536-Entry FP16 -> FP32 LUT
 * ========================================================================= */

const char *kont_cpu_simd_isa_name(void) {
#if defined(KONT_CPU_SIMD_NEON)
    return "arm64-neon";
#elif defined(KONT_CPU_SIMD_AVX2)
    return "x86_64-avx2-fma";
#else
    return "c11-scalar";
#endif
}

static inline const char *kont_cpu_device_name(void) {
#if defined(KONT_CPU_SIMD_NEON)
    return "Portable C11 SMP CPU (arm64-neon)";
#elif defined(KONT_CPU_SIMD_AVX2)
    return "Portable C11 SMP CPU (x86_64-avx2-fma)";
#else
    return "Portable C11 SMP CPU (c11-scalar)";
#endif
}

static float          g_kont_f16_lut[65536];
static pthread_once_t g_kont_f16_lut_once = PTHREAD_ONCE_INIT;

static void kont_cpu_f16_lut_init_once(void) {
    for (uint32_t i = 0u; i < 65536u; ++i) {
        g_kont_f16_lut[i] = kont_f16_to_f32((uint16_t)i);
    }
}

static inline void kont_cpu_f16_lut_ensure(void) {
    pthread_once(&g_kont_f16_lut_once, kont_cpu_f16_lut_init_once);
}

static inline float kont_cpu_f16_lut_read(uint16_t h) {
#if !defined(KONT_CPU_FORCE_SCALAR) && !defined(KONT_FORCE_SCALAR_SIMD) && \
    (defined(__ARM_FP16_FORMAT_IEEE) || defined(__ARM_FEATURE_FP16_SCALAR_ARITHMETIC))
    __fp16 f16;
    memcpy(&f16, &h, sizeof(f16));
    return (float)f16;
#else
    return g_kont_f16_lut[h];
#endif
}

/* =========================================================================
 * 2. Persistent Pthread Row-Parallel Pool (Zero Per-Call Thread Spawn)
 * ========================================================================= */

#define KONT_CPU_POOL_MAX_THREADS 16u

typedef void (*kont_cpu_row_fn_t)(void *arg, uint32_t row_lo, uint32_t row_hi);

typedef struct {
    kont_cpu_row_fn_t  fn;
    kont_cpu_task_fn_t task_fn;
    void              *arg;
    uint32_t           total_rows;
    uint32_t           active_threads;
} kont_cpu_job_t;

typedef struct {
    pthread_mutex_t      submit_mu;
    kont_cpu_pool_sync_t sync;
    pthread_t            workers[KONT_CPU_POOL_MAX_THREADS];
    uint32_t             num_threads;      /* Total threads including main (1..MAX) */
    kont_cpu_job_t       job;
    int                  initialized;
} kont_cpu_pool_t;

typedef struct {
    kont_cpu_pool_t *pool;
    uint32_t         worker_idx;      /* 1 .. num_threads-1 */
} kont_cpu_worker_arg_t;

static kont_cpu_pool_t       g_kont_cpu_pool;
static kont_cpu_worker_arg_t g_kont_cpu_worker_args[KONT_CPU_POOL_MAX_THREADS];
static pthread_once_t        g_kont_cpu_pool_once = PTHREAD_ONCE_INIT;

static inline void kont_cpu_compute_slice(uint32_t total_rows, uint32_t active_threads,
                                          uint32_t tid, uint32_t *lo_out, uint32_t *hi_out) {
    uint32_t raw_chunk = (total_rows + active_threads - 1u) / active_threads;
    uint32_t chunk = (raw_chunk + 3u) & ~3u; /* 4-row aligned tiles */
    uint32_t lo = tid * chunk;
    if (lo > total_rows) lo = total_rows;
    uint32_t hi = lo + chunk;
    if (hi > total_rows) hi = total_rows;
    *lo_out = lo;
    *hi_out = hi;
}

static void *kont_cpu_pool_worker_main(void *raw_arg) {
    kont_cpu_worker_arg_t *warg = (kont_cpu_worker_arg_t *)raw_arg;
    kont_cpu_pool_t *pool = warg->pool;
    const uint32_t tid = warg->worker_idx;
    uint64_t seen_gen = 0ULL;

    for (;;) {
        seen_gen = kont_cpu_pool_sync_wait_gen(&pool->sync, seen_gen);
        kont_cpu_job_t job = pool->job;

        if (tid < job.active_threads) {
            if (job.task_fn) {
                uint32_t lo = (uint32_t)(((uint64_t)tid * (uint64_t)job.total_rows) / (uint64_t)job.active_threads);
                uint32_t hi = (uint32_t)(((uint64_t)(tid + 1u) * (uint64_t)job.total_rows) / (uint64_t)job.active_threads);
                if (lo < hi) job.task_fn(job.arg, tid, lo, hi);
            } else {
                uint32_t lo = 0u, hi = 0u;
                kont_cpu_compute_slice(job.total_rows, job.active_threads, tid, &lo, &hi);
                if (lo < hi) job.fn(job.arg, lo, hi);
            }
        }

        kont_cpu_pool_sync_worker_done(&pool->sync);
    }
    return NULL;
}

static uint32_t g_kont_cpu_pool_cfg_threads = 0u;

static inline void kont_cpu_pool_set_max_threads(uint32_t n) {
    if (n > KONT_CPU_POOL_MAX_THREADS) n = KONT_CPU_POOL_MAX_THREADS;
    __atomic_store_n(&g_kont_cpu_pool_cfg_threads, n, __ATOMIC_RELEASE);
}

static void kont_cpu_pool_init_once(void) {
    memset(&g_kont_cpu_pool, 0, sizeof(g_kont_cpu_pool));
    pthread_mutex_init(&g_kont_cpu_pool.submit_mu, NULL);
    kont_cpu_pool_sync_init(&g_kont_cpu_pool.sync);

    uint32_t n_threads = kont_hw_pcore_count();
    if (n_threads < 1u) n_threads = 1u;
    if (n_threads > 8u) n_threads = 8u;
    uint32_t cfg = __atomic_load_n(&g_kont_cpu_pool_cfg_threads, __ATOMIC_ACQUIRE);
    if (cfg >= 1u) {
        n_threads = (cfg > KONT_CPU_POOL_MAX_THREADS) ? KONT_CPU_POOL_MAX_THREADS : cfg;
    }

    uint32_t spawned = 0u;
    for (uint32_t t = 1u; t < n_threads; ++t) {
        g_kont_cpu_worker_args[t].pool = &g_kont_cpu_pool;
        g_kont_cpu_worker_args[t].worker_idx = t;
        if (pthread_create(&g_kont_cpu_pool.workers[t], NULL,
                           kont_cpu_pool_worker_main, &g_kont_cpu_worker_args[t]) == 0) {
            spawned++;
        } else {
            break;
        }
    }
    g_kont_cpu_pool.num_threads = 1u + spawned;
    g_kont_cpu_pool.initialized = 1;
}

static inline uint32_t kont_cpu_pool_threads(void) {
    pthread_once(&g_kont_cpu_pool_once, kont_cpu_pool_init_once);
    return g_kont_cpu_pool.num_threads;
}

uint32_t kont_cpu_pool_thread_count(void) {
    return kont_cpu_pool_threads();
}

static void kont_cpu_pool_parallel_for_ex(kont_cpu_row_fn_t fn, void *arg,
                                          uint32_t total_rows, uint64_t work_ops,
                                          uint32_t max_threads, int force_parallel) {
    if (!fn || total_rows == 0u) return;
    pthread_once(&g_kont_cpu_pool_once, kont_cpu_pool_init_once);

    uint32_t avail = g_kont_cpu_pool.num_threads;
    uint32_t active = (max_threads > 0u && max_threads < avail) ? max_threads : avail;
    if (active > total_rows) active = total_rows;

    if (!force_parallel) {
        /* Skip pthread barrier on tiny projections (e.g. 128x896 wk/wv at B=1, ~4us inline). */
        if (active <= 1u || total_rows < 256u || work_ops < 1048576ULL) {
            fn(arg, 0u, total_rows);
            return;
        }
        uint64_t ideal = work_ops / 524288ULL;
        if (ideal < 2ULL) {
            fn(arg, 0u, total_rows);
            return;
        }
        if (ideal < (uint64_t)active) active = (uint32_t)ideal;
    }
    if (active <= 1u) {
        fn(arg, 0u, total_rows);
        return;
    }

    /* Non-blocking pool claim: concurrent callers fall back to 0-ULP identical inline exec. */
    if (pthread_mutex_trylock(&g_kont_cpu_pool.submit_mu) != 0) {
        fn(arg, 0u, total_rows);
        return;
    }

    g_kont_cpu_pool.job.fn = fn;
    g_kont_cpu_pool.job.task_fn = NULL;
    g_kont_cpu_pool.job.arg = arg;
    g_kont_cpu_pool.job.total_rows = total_rows;
    g_kont_cpu_pool.job.active_threads = active;
    kont_cpu_pool_sync_publish(&g_kont_cpu_pool.sync, g_kont_cpu_pool.num_threads);

    uint32_t lo0 = 0u, hi0 = 0u;
    kont_cpu_compute_slice(total_rows, active, 0u, &lo0, &hi0);
    if (lo0 < hi0) fn(arg, lo0, hi0);

    kont_cpu_pool_sync_wait_done(&g_kont_cpu_pool.sync);
    pthread_mutex_unlock(&g_kont_cpu_pool.submit_mu);
}

/* Task-granular 1-unit balanced parallel_for on the persistent POSIX CPU pool
 * with explicit `worker_id` in [0 .. active - 1] and Scheme-lowered `min_work_ops`
 * (`Kontinuum.Compiler.SchemeDagLowering`, `Kontinuum.HybridSsm.SimdLineageRollback`). */
void kont_cpu_pool_parallel_for_tasks_ex(kont_cpu_task_fn_t fn, void *arg,
                                         uint32_t total_tasks, uint64_t work_ops,
                                         uint64_t min_work_ops,
                                         uint32_t max_threads, int force_parallel) {
    if (!fn || total_tasks == 0u) return;
    pthread_once(&g_kont_cpu_pool_once, kont_cpu_pool_init_once);

    uint32_t avail = g_kont_cpu_pool.num_threads;
    uint32_t active = (max_threads > 0u && max_threads < avail) ? max_threads : avail;
    if (active > total_tasks) active = total_tasks;
    uint64_t thresh = (min_work_ops > 0ULL) ? min_work_ops : 786432ULL;

    if (!force_parallel) {
        /* Skip pthread condvar barrier when inline NEON/AVX2 beats wakeup latency (~50us). */
        if (active <= 1u || total_tasks < 2u || work_ops < thresh) {
            fn(arg, 0u, 0u, total_tasks);
            return;
        }
        uint64_t half_thresh = (thresh >= 2ULL) ? (thresh / 2ULL) : 1ULL;
        uint64_t ideal = work_ops / half_thresh;
        if (ideal < 2ULL) {
            fn(arg, 0u, 0u, total_tasks);
            return;
        }
        if (ideal < (uint64_t)active) active = (uint32_t)ideal;
    }
    if (active <= 1u) {
        fn(arg, 0u, 0u, total_tasks);
        return;
    }

    if (pthread_mutex_trylock(&g_kont_cpu_pool.submit_mu) != 0) {
        fn(arg, 0u, 0u, total_tasks);
        return;
    }

    g_kont_cpu_pool.job.fn = NULL;
    g_kont_cpu_pool.job.task_fn = fn;
    g_kont_cpu_pool.job.arg = arg;
    g_kont_cpu_pool.job.total_rows = total_tasks;
    g_kont_cpu_pool.job.active_threads = active;
    kont_cpu_pool_sync_publish(&g_kont_cpu_pool.sync, g_kont_cpu_pool.num_threads);

    uint32_t hi0 = (uint32_t)((uint64_t)total_tasks / (uint64_t)active);
    if (hi0 > 0u) fn(arg, 0u, 0u, hi0);

    kont_cpu_pool_sync_wait_done(&g_kont_cpu_pool.sync);
    pthread_mutex_unlock(&g_kont_cpu_pool.submit_mu);
}

void kont_cpu_pool_parallel_for_tasks(kont_cpu_task_fn_t fn, void *arg,
                                      uint32_t total_tasks, uint64_t work_ops,
                                      uint32_t max_threads, int force_parallel) {
    kont_cpu_pool_parallel_for_tasks_ex(fn, arg, total_tasks, work_ops,
                                        786432ULL, max_threads, force_parallel);
}

/* =========================================================================
 * 3. Portable Multi-Arch SIMD Q4_0 Microkernels (1-Row & 4-Row L1 Tile)
 *    Bit-exact invariant: 4-row unroll executes identical SIMD lane ops
 *    as 1-row per output row -> 0-ULP memcmp identity.
 * ========================================================================= */

static float dot_f32_q4_row_scalar_ref(const float *a, const uint8_t *w_q4,
                                       size_t qs_off, uint32_t row, uint32_t K) {
    uint32_t nb = K >> 5u;
    const uint32_t *qs = (const uint32_t *)w_q4 + ((size_t)row * nb) * 4u;
    const uint16_t *sc = (const uint16_t *)(w_q4 + qs_off) + (size_t)row * nb;
    float acc = 0.0f;
    for (uint32_t blk = 0u; blk < nb; ++blk) {
        float d = kont_cpu_f16_lut_read(sc[blk]);
        float bsum = 0.0f;
        const float *ap = a + (size_t)blk * 32u;
        for (uint32_t wi = 0u; wi < 4u; ++wi) {
            uint32_t word = qs[(size_t)blk * 4u + wi];
            for (uint32_t ni = 0u; ni < 8u; ++ni) {
                int q = (int)((word >> (ni * 4u)) & 0xFu) - 8;
                bsum += ap[wi * 8u + ni] * (float)q;
            }
        }
        acc += bsum * d;
    }
    return acc;
}

#if defined(KONT_CPU_SIMD_NEON)

#define KONT_NEON_Q4_BLOCK_ACC(vacc, qptr, d, a0, a1, a2, a3, mask0f, v8)          \
    do {                                                                            \
        uint8x16_t raw_ = vld1q_u8(qptr);                                           \
        int8x16_t lo_ = vsubq_s8(vreinterpretq_s8_u8(vandq_u8(raw_, mask0f)), v8);  \
        int8x16_t hi_ = vsubq_s8(vreinterpretq_s8_u8(vshrq_n_u8(raw_, 4)), v8);     \
        int16x8_t lo0_ = vmovl_s8(vget_low_s8(lo_));                                \
        int16x8_t lo1_ = vmovl_high_s8(lo_);                                        \
        int16x8_t hi0_ = vmovl_s8(vget_low_s8(hi_));                                \
        int16x8_t hi1_ = vmovl_high_s8(hi_);                                        \
        float32x4_t s0_ = vmulq_f32((a0).val[0], vcvtq_f32_s32(vmovl_s16(vget_low_s16(lo0_)))); \
        s0_ = vfmaq_f32(s0_, (a0).val[1], vcvtq_f32_s32(vmovl_s16(vget_low_s16(hi0_))));        \
        float32x4_t s1_ = vmulq_f32((a1).val[0], vcvtq_f32_s32(vmovl_high_s16(lo0_)));          \
        s1_ = vfmaq_f32(s1_, (a1).val[1], vcvtq_f32_s32(vmovl_high_s16(hi0_)));                 \
        float32x4_t s2_ = vmulq_f32((a2).val[0], vcvtq_f32_s32(vmovl_s16(vget_low_s16(lo1_)))); \
        s2_ = vfmaq_f32(s2_, (a2).val[1], vcvtq_f32_s32(vmovl_s16(vget_low_s16(hi1_))));        \
        float32x4_t s3_ = vmulq_f32((a3).val[0], vcvtq_f32_s32(vmovl_high_s16(lo1_)));          \
        s3_ = vfmaq_f32(s3_, (a3).val[1], vcvtq_f32_s32(vmovl_high_s16(hi1_)));                 \
        float32x4_t bsum_ = vaddq_f32(vaddq_f32(s0_, s1_), vaddq_f32(s2_, s3_));    \
        (vacc) = vfmaq_f32((vacc), bsum_, vdupq_n_f32(d));                          \
    } while (0)

static inline float kont_neon_hsum_f32x4(float32x4_t v) {
    float32x2_t p = vpadd_f32(vget_low_f32(v), vget_high_f32(v));
    return vget_lane_f32(p, 0) + vget_lane_f32(p, 1);
}

static float dot_f32_q4_1row_simd(const float *a, const uint8_t *w_q4,
                                  size_t qs_off, uint32_t row, uint32_t K) {
    const uint32_t nb = K >> 5u;
    const uint8_t  *qs = w_q4 + (size_t)row * nb * 16u;
    const uint16_t *sc = (const uint16_t *)(w_q4 + qs_off) + (size_t)row * nb;
    const uint8x16_t mask0f = vdupq_n_u8(0x0Fu);
    const int8x16_t  v8     = vdupq_n_s8(8);
    float32x4_t vacc = vdupq_n_f32(0.0f);

    for (uint32_t blk = 0u; blk < nb; ++blk) {
        const float *ap = a + (size_t)blk * 32u;
        float32x4x2_t a0 = vld2q_f32(ap + 0u);
        float32x4x2_t a1 = vld2q_f32(ap + 8u);
        float32x4x2_t a2 = vld2q_f32(ap + 16u);
        float32x4x2_t a3 = vld2q_f32(ap + 24u);
        KONT_NEON_Q4_BLOCK_ACC(vacc, qs + (size_t)blk * 16u,
                               kont_cpu_f16_lut_read(sc[blk]),
                               a0, a1, a2, a3, mask0f, v8);
    }
    return kont_neon_hsum_f32x4(vacc);
}

static void dot_f32_q4_4rows_simd(const float *a, const uint8_t *w_q4,
                                  size_t qs_off, uint32_t row0, uint32_t K,
                                  float *o0, float *o1, float *o2, float *o3) {
    const uint32_t nb = K >> 5u;
    const size_t row_q_stride = (size_t)nb * 16u;
    const uint8_t  *qs0 = w_q4 + (size_t)row0 * row_q_stride;
    const uint8_t  *qs1 = qs0 + row_q_stride;
    const uint8_t  *qs2 = qs1 + row_q_stride;
    const uint8_t  *qs3 = qs2 + row_q_stride;
    const uint16_t *sc0 = (const uint16_t *)(w_q4 + qs_off) + (size_t)row0 * nb;
    const uint16_t *sc1 = sc0 + nb;
    const uint16_t *sc2 = sc1 + nb;
    const uint16_t *sc3 = sc2 + nb;

    const uint8x16_t mask0f = vdupq_n_u8(0x0Fu);
    const int8x16_t  v8     = vdupq_n_s8(8);
    float32x4_t acc0 = vdupq_n_f32(0.0f);
    float32x4_t acc1 = vdupq_n_f32(0.0f);
    float32x4_t acc2 = vdupq_n_f32(0.0f);
    float32x4_t acc3 = vdupq_n_f32(0.0f);

    for (uint32_t blk = 0u; blk < nb; ++blk) {
        const float *ap = a + (size_t)blk * 32u;
        float32x4x2_t a0 = vld2q_f32(ap + 0u);
        float32x4x2_t a1 = vld2q_f32(ap + 8u);
        float32x4x2_t a2 = vld2q_f32(ap + 16u);
        float32x4x2_t a3 = vld2q_f32(ap + 24u);
        const size_t qoff = (size_t)blk * 16u;
        KONT_NEON_Q4_BLOCK_ACC(acc0, qs0 + qoff, kont_cpu_f16_lut_read(sc0[blk]), a0, a1, a2, a3, mask0f, v8);
        KONT_NEON_Q4_BLOCK_ACC(acc1, qs1 + qoff, kont_cpu_f16_lut_read(sc1[blk]), a0, a1, a2, a3, mask0f, v8);
        KONT_NEON_Q4_BLOCK_ACC(acc2, qs2 + qoff, kont_cpu_f16_lut_read(sc2[blk]), a0, a1, a2, a3, mask0f, v8);
        KONT_NEON_Q4_BLOCK_ACC(acc3, qs3 + qoff, kont_cpu_f16_lut_read(sc3[blk]), a0, a1, a2, a3, mask0f, v8);
    }
    *o0 = kont_neon_hsum_f32x4(acc0);
    *o1 = kont_neon_hsum_f32x4(acc1);
    *o2 = kont_neon_hsum_f32x4(acc2);
    *o3 = kont_neon_hsum_f32x4(acc3);
}

#elif defined(KONT_CPU_SIMD_AVX2)

#define KONT_AVX2_Q4_BLOCK_ACC(vacc, qptr, d, a0, a1, a2, a3, mask0f, v8)          \
    do {                                                                            \
        __m128i raw_ = _mm_loadu_si128((const __m128i *)(qptr));                    \
        __m128i lo_  = _mm_and_si128(raw_, (mask0f));                               \
        __m128i hi_  = _mm_and_si128(_mm_srli_epi16(raw_, 4), (mask0f));            \
        __m128i q0_  = _mm_sub_epi8(_mm_unpacklo_epi8(lo_, hi_), (v8));             \
        __m128i q1_  = _mm_sub_epi8(_mm_unpackhi_epi8(lo_, hi_), (v8));             \
        __m256  w0_  = _mm256_cvtepi32_ps(_mm256_cvtepi8_epi32(q0_));               \
        __m256  w1_  = _mm256_cvtepi32_ps(_mm256_cvtepi8_epi32(_mm_srli_si128(q0_, 8))); \
        __m256  w2_  = _mm256_cvtepi32_ps(_mm256_cvtepi8_epi32(q1_));               \
        __m256  w3_  = _mm256_cvtepi32_ps(_mm256_cvtepi8_epi32(_mm_srli_si128(q1_, 8))); \
        __m256  s01_ = _mm256_add_ps(_mm256_mul_ps((a0), w0_), _mm256_mul_ps((a1), w1_)); \
        __m256  s23_ = _mm256_add_ps(_mm256_mul_ps((a2), w2_), _mm256_mul_ps((a3), w3_)); \
        (vacc) = _mm256_fmadd_ps(_mm256_add_ps(s01_, s23_), _mm256_set1_ps(d), (vacc)); \
    } while (0)

static inline float kont_avx2_hsum_f32x8(__m256 v) {
    __m128 lo = _mm256_castps256_ps128(v);
    __m128 hi = _mm256_extractf128_ps(v, 1);
    __m128 s4 = _mm_add_ps(lo, hi);
    __m128 s2 = _mm_add_ps(s4, _mm_movehl_ps(s4, s4));
    __m128 s1 = _mm_add_ss(s2, _mm_shuffle_ps(s2, s2, 1));
    return _mm_cvtss_f32(s1);
}

static float dot_f32_q4_1row_simd(const float *a, const uint8_t *w_q4,
                                  size_t qs_off, uint32_t row, uint32_t K) {
    const uint32_t nb = K >> 5u;
    const uint8_t  *qs = w_q4 + (size_t)row * nb * 16u;
    const uint16_t *sc = (const uint16_t *)(w_q4 + qs_off) + (size_t)row * nb;
    const __m128i mask0f = _mm_set1_epi8(0x0F);
    const __m128i v8     = _mm_set1_epi8(8);
    __m256 vacc = _mm256_setzero_ps();

    for (uint32_t blk = 0u; blk < nb; ++blk) {
        const float *ap = a + (size_t)blk * 32u;
        __m256 a0 = _mm256_loadu_ps(ap + 0u);
        __m256 a1 = _mm256_loadu_ps(ap + 8u);
        __m256 a2 = _mm256_loadu_ps(ap + 16u);
        __m256 a3 = _mm256_loadu_ps(ap + 24u);
        KONT_AVX2_Q4_BLOCK_ACC(vacc, qs + (size_t)blk * 16u,
                               kont_cpu_f16_lut_read(sc[blk]),
                               a0, a1, a2, a3, mask0f, v8);
    }
    return kont_avx2_hsum_f32x8(vacc);
}

static void dot_f32_q4_4rows_simd(const float *a, const uint8_t *w_q4,
                                  size_t qs_off, uint32_t row0, uint32_t K,
                                  float *o0, float *o1, float *o2, float *o3) {
    const uint32_t nb = K >> 5u;
    const size_t row_q_stride = (size_t)nb * 16u;
    const uint8_t  *qs0 = w_q4 + (size_t)row0 * row_q_stride;
    const uint8_t  *qs1 = qs0 + row_q_stride;
    const uint8_t  *qs2 = qs1 + row_q_stride;
    const uint8_t  *qs3 = qs2 + row_q_stride;
    const uint16_t *sc0 = (const uint16_t *)(w_q4 + qs_off) + (size_t)row0 * nb;
    const uint16_t *sc1 = sc0 + nb;
    const uint16_t *sc2 = sc1 + nb;
    const uint16_t *sc3 = sc2 + nb;

    const __m128i mask0f = _mm_set1_epi8(0x0F);
    const __m128i v8     = _mm_set1_epi8(8);
    __m256 acc0 = _mm256_setzero_ps();
    __m256 acc1 = _mm256_setzero_ps();
    __m256 acc2 = _mm256_setzero_ps();
    __m256 acc3 = _mm256_setzero_ps();

    for (uint32_t blk = 0u; blk < nb; ++blk) {
        const float *ap = a + (size_t)blk * 32u;
        __m256 a0 = _mm256_loadu_ps(ap + 0u);
        __m256 a1 = _mm256_loadu_ps(ap + 8u);
        __m256 a2 = _mm256_loadu_ps(ap + 16u);
        __m256 a3 = _mm256_loadu_ps(ap + 24u);
        const size_t qoff = (size_t)blk * 16u;
        KONT_AVX2_Q4_BLOCK_ACC(acc0, qs0 + qoff, kont_cpu_f16_lut_read(sc0[blk]), a0, a1, a2, a3, mask0f, v8);
        KONT_AVX2_Q4_BLOCK_ACC(acc1, qs1 + qoff, kont_cpu_f16_lut_read(sc1[blk]), a0, a1, a2, a3, mask0f, v8);
        KONT_AVX2_Q4_BLOCK_ACC(acc2, qs2 + qoff, kont_cpu_f16_lut_read(sc2[blk]), a0, a1, a2, a3, mask0f, v8);
        KONT_AVX2_Q4_BLOCK_ACC(acc3, qs3 + qoff, kont_cpu_f16_lut_read(sc3[blk]), a0, a1, a2, a3, mask0f, v8);
    }
    *o0 = kont_avx2_hsum_f32x8(acc0);
    *o1 = kont_avx2_hsum_f32x8(acc1);
    *o2 = kont_avx2_hsum_f32x8(acc2);
    *o3 = kont_avx2_hsum_f32x8(acc3);
}

#else /* Portable C11 scalar fallback */

static inline void kont_scalar_q4_block_acc(float acc[4], const uint8_t *qptr,
                                            float d, const float *ap) {
    float s0 = 0.0f, s1 = 0.0f, s2 = 0.0f, s3 = 0.0f;
    for (uint32_t j = 0u; j < 4u; ++j) {
        uint8_t b0 = qptr[j];
        uint8_t b1 = qptr[j + 4u];
        uint8_t b2 = qptr[j + 8u];
        uint8_t b3 = qptr[j + 12u];
        s0 += ap[2u * j]       * (float)((int)(b0 & 0x0Fu) - 8) + ap[2u * j + 1u]  * (float)((int)(b0 >> 4) - 8);
        s1 += ap[8u + 2u * j]  * (float)((int)(b1 & 0x0Fu) - 8) + ap[9u + 2u * j]  * (float)((int)(b1 >> 4) - 8);
        s2 += ap[16u + 2u * j] * (float)((int)(b2 & 0x0Fu) - 8) + ap[17u + 2u * j] * (float)((int)(b2 >> 4) - 8);
        s3 += ap[24u + 2u * j] * (float)((int)(b3 & 0x0Fu) - 8) + ap[25u + 2u * j] * (float)((int)(b3 >> 4) - 8);
    }
    acc[0] += s0 * d;
    acc[1] += s1 * d;
    acc[2] += s2 * d;
    acc[3] += s3 * d;
}

static float dot_f32_q4_1row_simd(const float *a, const uint8_t *w_q4,
                                  size_t qs_off, uint32_t row, uint32_t K) {
    const uint32_t nb = K >> 5u;
    const uint8_t  *qs = w_q4 + (size_t)row * nb * 16u;
    const uint16_t *sc = (const uint16_t *)(w_q4 + qs_off) + (size_t)row * nb;
    float acc[4] = { 0.0f, 0.0f, 0.0f, 0.0f };
    for (uint32_t blk = 0u; blk < nb; ++blk) {
        kont_scalar_q4_block_acc(acc, qs + (size_t)blk * 16u,
                                 kont_cpu_f16_lut_read(sc[blk]), a + (size_t)blk * 32u);
    }
    return (acc[0] + acc[1]) + (acc[2] + acc[3]);
}

static void dot_f32_q4_4rows_simd(const float *a, const uint8_t *w_q4,
                                  size_t qs_off, uint32_t row0, uint32_t K,
                                  float *o0, float *o1, float *o2, float *o3) {
    const uint32_t nb = K >> 5u;
    const size_t row_q_stride = (size_t)nb * 16u;
    const uint8_t  *qs0 = w_q4 + (size_t)row0 * row_q_stride;
    const uint8_t  *qs1 = qs0 + row_q_stride;
    const uint8_t  *qs2 = qs1 + row_q_stride;
    const uint8_t  *qs3 = qs2 + row_q_stride;
    const uint16_t *sc0 = (const uint16_t *)(w_q4 + qs_off) + (size_t)row0 * nb;
    const uint16_t *sc1 = sc0 + nb;
    const uint16_t *sc2 = sc1 + nb;
    const uint16_t *sc3 = sc2 + nb;

    float acc0[4] = { 0.0f, 0.0f, 0.0f, 0.0f };
    float acc1[4] = { 0.0f, 0.0f, 0.0f, 0.0f };
    float acc2[4] = { 0.0f, 0.0f, 0.0f, 0.0f };
    float acc3[4] = { 0.0f, 0.0f, 0.0f, 0.0f };

    for (uint32_t blk = 0u; blk < nb; ++blk) {
        const float *ap = a + (size_t)blk * 32u;
        const size_t qoff = (size_t)blk * 16u;
        kont_scalar_q4_block_acc(acc0, qs0 + qoff, kont_cpu_f16_lut_read(sc0[blk]), ap);
        kont_scalar_q4_block_acc(acc1, qs1 + qoff, kont_cpu_f16_lut_read(sc1[blk]), ap);
        kont_scalar_q4_block_acc(acc2, qs2 + qoff, kont_cpu_f16_lut_read(sc2[blk]), ap);
        kont_scalar_q4_block_acc(acc3, qs3 + qoff, kont_cpu_f16_lut_read(sc3[blk]), ap);
    }
    *o0 = (acc0[0] + acc0[1]) + (acc0[2] + acc0[3]);
    *o1 = (acc1[0] + acc1[1]) + (acc1[2] + acc1[3]);
    *o2 = (acc2[0] + acc2[1]) + (acc2[2] + acc2[3]);
    *o3 = (acc3[0] + acc3[1]) + (acc3[2] + acc3[3]);
}

#endif

/* =========================================================================
 * 4. Parallel Q4_0 Row-Tiled GEMM & Comprehensive 0-ULP Parity Verifier
 * ========================================================================= */

typedef struct {
    float         *y;
    const float   *x;
    const uint8_t *w_q4;
    size_t         qs_off;
    uint32_t       row_off;
    uint32_t       B;
    uint32_t       N;
    uint32_t       K;
} kont_q4_gemm_task_t;

static void kont_q4_gemm_row_slice(void *raw, uint32_t r_lo, uint32_t r_hi) {
    const kont_q4_gemm_task_t *t = (const kont_q4_gemm_task_t *)raw;
    const uint32_t B = t->B;
    const uint32_t N = t->N;
    const uint32_t K = t->K;
    const uint32_t row_off = t->row_off;
    uint32_t r = r_lo;

    /* 32-row panel amortizes 8 KiB even/odd activation tile across 32 Q4_0 rows. */
    for (; r + KONT_GEMM_4B4R_R_PANEL <= r_hi; r += KONT_GEMM_4B4R_R_PANEL) {
        uint32_t b = 0u;
        for (; b + 4u <= B; b += 4u) {
            kont_dot_q4_4b32r_simd(t->x + (size_t)(b + 0u) * K,
                                   t->x + (size_t)(b + 1u) * K,
                                   t->x + (size_t)(b + 2u) * K,
                                   t->x + (size_t)(b + 3u) * K,
                                   t->w_q4, t->qs_off, row_off + r, K,
                                   t->y + (size_t)(b + 0u) * N + r,
                                   t->y + (size_t)(b + 1u) * N + r,
                                   t->y + (size_t)(b + 2u) * N + r,
                                   t->y + (size_t)(b + 3u) * N + r,
                                   g_kont_f16_lut);
        }
        for (; b < B; ++b) {
            const float *xb = t->x + (size_t)b * K;
            float *yb = t->y + (size_t)b * N + r;
            for (uint32_t g = 0u; g < KONT_GEMM_4B4R_R_PANEL; g += 4u) {
                float o0 = 0.0f, o1 = 0.0f, o2 = 0.0f, o3 = 0.0f;
                dot_f32_q4_4rows_simd(xb, t->w_q4, t->qs_off, row_off + r + g, K,
                                      &o0, &o1, &o2, &o3);
                yb[g + 0u] = o0; yb[g + 1u] = o1; yb[g + 2u] = o2; yb[g + 3u] = o3;
            }
        }
    }
    /* 4-row remainder tile with K-tiled 4-batch x 4-row register-shared Q4_0 weights. */
    for (; r + 4u <= r_hi; r += 4u) {
        uint32_t b = 0u;
        for (; b + 4u <= B; b += 4u) {
            float out4[4][4];
            kont_dot_q4_4b4r_simd(t->x + (size_t)(b + 0u) * K,
                                  t->x + (size_t)(b + 1u) * K,
                                  t->x + (size_t)(b + 2u) * K,
                                  t->x + (size_t)(b + 3u) * K,
                                  t->w_q4, t->qs_off, row_off + r, K, out4, g_kont_f16_lut);
            for (uint32_t bi = 0u; bi < 4u; ++bi) {
                float *yb = t->y + (size_t)(b + bi) * N + r;
                yb[0] = out4[bi][0];
                yb[1] = out4[bi][1];
                yb[2] = out4[bi][2];
                yb[3] = out4[bi][3];
            }
        }
        for (; b < B; ++b) {
            float o0 = 0.0f, o1 = 0.0f, o2 = 0.0f, o3 = 0.0f;
            dot_f32_q4_4rows_simd(t->x + (size_t)b * K, t->w_q4, t->qs_off, row_off + r, K,
                                  &o0, &o1, &o2, &o3);
            float *yb = t->y + (size_t)b * N + r;
            yb[0] = o0;
            yb[1] = o1;
            yb[2] = o2;
            yb[3] = o3;
        }
    }
    for (; r < r_hi; ++r) {
        for (uint32_t b = 0u; b < B; ++b) {
            t->y[(size_t)b * N + r] = dot_f32_q4_1row_simd(t->x + (size_t)b * K,
                                                           t->w_q4, t->qs_off, row_off + r, K);
        }
    }
}

static void kont_gemm_nt_q4_slice_simd_ex(float *y, const float *x, const uint8_t *w_q4,
                                          uint32_t total_rows, uint32_t row_off,
                                          uint32_t B, uint32_t N, uint32_t K,
                                          uint32_t max_threads, int force_parallel) {
    kont_cpu_f16_lut_ensure();
    kont_q4_gemm_task_t task = { y, x, w_q4, kont_q4_qs_bytes(total_rows, K), row_off, B, N, K };
    uint64_t work_ops = (uint64_t)B * (uint64_t)N * (uint64_t)K;
    kont_cpu_pool_parallel_for_ex(kont_q4_gemm_row_slice, &task, N, work_ops, max_threads, force_parallel);
}

static void kont_gemm_nt_q4_simd_ex(float *y, const float *x, const uint8_t *w_q4,
                                    uint32_t B, uint32_t N, uint32_t K,
                                    uint32_t max_threads, int force_parallel) {
    kont_gemm_nt_q4_slice_simd_ex(y, x, w_q4, N, 0u, B, N, K, max_threads, force_parallel);
}

int32_t kont_verify_cpu_simd_q4_parity(uint32_t dim, uint32_t batch_size) {
    if (dim == 0u || (dim & 31u) != 0u || batch_size == 0u) return 0;
    kont_cpu_f16_lut_ensure();

    const uint32_t N = dim + 3u; /* Non-multiple of 4 exercises BOTH 4-row & 1-row remainder! */
    const uint32_t K = dim;
    const uint32_t nb = K >> 5u;
    const size_t qs_off = kont_q4_qs_bytes(N, K);
    const size_t w_bytes = kont_q4_matrix_bytes(N, K);

    uint8_t *w_q4 = kont_alloc_aligned_u8(w_bytes);
    float   *x1   = kont_alloc_aligned_f32(K);
    float   *xb   = kont_alloc_aligned_f32((size_t)batch_size * K);
    float   *y_ref  = kont_alloc_aligned_f32(N);
    float   *y_1row = kont_alloc_aligned_f32(N);
    float   *y_b1   = kont_alloc_aligned_f32(N);
    float   *y_t1   = kont_alloc_aligned_f32((size_t)batch_size * N);
    float   *y_tN   = kont_alloc_aligned_f32((size_t)batch_size * N);
    if (!w_q4 || !x1 || !xb || !y_ref || !y_1row || !y_b1 || !y_t1 || !y_tN) {
        free(w_q4); free(x1); free(xb); free(y_ref);
        free(y_1row); free(y_b1); free(y_t1); free(y_tN);
        return 0;
    }

    /* Deterministic Q4_0 weights covering all 16 nibble values (-8..+7) and signed scales. */
    uint16_t *sc_base = (uint16_t *)(w_q4 + qs_off);
    for (uint32_t r = 0u; r < N; ++r) {
        uint8_t *qrow = w_q4 + (size_t)r * nb * 16u;
        for (uint32_t blk = 0u; blk < nb; ++blk) {
            for (uint32_t j = 0u; j < 16u; ++j) {
                uint8_t lo = (uint8_t)((r * 5u + blk * 3u + j * 7u) & 0x0Fu);
                uint8_t hi = (uint8_t)((r * 11u + blk * 13u + j * 3u + 1u) & 0x0Fu);
                qrow[(size_t)blk * 16u + j] = (uint8_t)(lo | (hi << 4));
            }
            float s = 0.015f + 0.025f * sinf((float)(r * 17u + blk * 7u + 1u) * 0.13f);
            sc_base[(size_t)r * nb + blk] = kont_pack_f16(s);
        }
    }
    for (uint32_t k = 0u; k < K; ++k) {
        x1[k] = sinf((float)(k + 1u) * 0.173f) * 1.75f;
    }
    for (uint32_t b = 0u; b < batch_size; ++b) {
        for (uint32_t k = 0u; k < K; ++k) {
            xb[(size_t)b * K + k] = (b == 0u || b == batch_size - 1u)
                ? x1[k] : (x1[k] * (float)(b + 2u) * 0.23f);
        }
    }

    /* 1. Scalar reference vs 1-row SIMD accuracy check */
    float max_err = 0.0f;
    for (uint32_t r = 0u; r < N; ++r) {
        y_ref[r]  = dot_f32_q4_row_scalar_ref(x1, w_q4, qs_off, r, K);
        y_1row[r] = dot_f32_q4_1row_simd(x1, w_q4, qs_off, r, K);
        float err = fabsf(y_ref[r] - y_1row[r]);
        if (err > max_err) max_err = err;
    }
    const float tol = 1e-4f * sqrtf((float)K);
    int ok = (max_err <= tol);

    /* 2. 4-row unroll vs 1-row 0-ULP bit-exact identity */
    kont_gemm_nt_q4_simd_ex(y_b1, x1, w_q4, 1u, N, K, 1u, 0);
    if (memcmp(y_b1, y_1row, (size_t)N * sizeof(float)) != 0) ok = 0;

    /* 3. Batch-size & slot invariance (B=1 == B=batch_size slot 0 & slot last) */
    kont_gemm_nt_q4_simd_ex(y_t1, xb, w_q4, batch_size, N, K, 1u, 0);
    if (memcmp(y_b1, y_t1, (size_t)N * sizeof(float)) != 0) ok = 0;
    if (memcmp(y_b1, y_t1 + (size_t)(batch_size - 1u) * N, (size_t)N * sizeof(float)) != 0) ok = 0;

    /* 4. Multi-thread pool invariance (threads=1 == threads=pool_threads, forced parallel) */
    uint32_t mt = kont_cpu_pool_threads();
    kont_gemm_nt_q4_simd_ex(y_tN, xb, w_q4, batch_size, N, K, mt, 1);
    if (memcmp(y_t1, y_tN, (size_t)batch_size * N * sizeof(float)) != 0) ok = 0;

    free(w_q4); free(x1); free(xb); free(y_ref);
    free(y_1row); free(y_b1); free(y_t1); free(y_tN);
    return ok ? 1 : 0;
}

#endif /* KONT_CPU_SIMD_Q4_H */
