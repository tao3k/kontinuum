/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC_FLAGS: --mm pso --bounds-check --signed-overflow-check --unsigned-overflow-check --unwind 8 --unwinding-assertions
 * CBMC_MUTANTS: MUTANT_RELAXED_DESC_PUBLISH MUTANT_SKIP_GPU_FENCE_EPOCH MUTANT_SKIP_CPU_SAFEPOINT MUTANT_UINT16_EPOCH_WRAP_ABA MUTANT_RELAXED_GPU_FENCE_SIGNAL
 *
 * Formal Challenge C6 (Atomic Weak-Memory Lowering & Dual-Epoch QSBR Reclamation):
 *   Verifies lock-free 3-domain coordination across:
 *     1. Coordinator / Reclaimer (publishes slot 0 gen=1 payload=0x1111, retires at epoch=1,
 *        reclaims and overwrites with gen=2 payload=0x2222 ONLY after BOTH CPU safepoint
 *        AND GPU command-buffer fence pass epoch=1!).
 *     2. CPU Lane-B Worker (Gambit-SMP ASCENT / PLE lookahead reader under `--mm pso`).
 *     3. GPU Lane-A Stream (in-flight Metal/CUDA wave reader under `--mm pso`).
 *   Also directly checks the C0-discovered `MoeStrataLookaheadSafety.lean` Thm 6 gap:
 *     `MUTANT_UINT16_EPOCH_WRAP_ABA` packs `epoch` into 16 bits (`tier:2|pins:14|epoch:16`
 *     in `uint32_t`), wrapping `65535 -> 0` and triggering an ABA generation collision!
 *     The repaired 64-bit atomic residency word (`tier:2|pins:14|epoch:48`) preserves strict
 *     monotonicity across the `65535 -> 65536` boundary without wrapping.
 */

#include <assert.h>
#include <stdint.h>

/* Physical slot 0 (scalar symbols so CBMC `--mm pso` explores all store-buffer reorderings). */
static uint32_t g_slot_gen     = 0u;
static uint32_t g_slot_payload = 0u;
static uint32_t g_pub_gen      = 0u;

/* Dual-epoch reclamation watermarks: CPU Gambit-SMP safepoint & GPU MTLSharedEvent fence. */
static uint32_t g_cpu_safe_ep  = 0u;
static uint32_t g_gpu_done_tag = 0u;
static uint32_t g_gpu_fence_ep = 0u;
static uint32_t g_reclaimed    = 0u;

static inline void fence_release(void) {
    __CPROVER_fence("WWfence", "RWfence");
}

static inline void fence_acquire(void) {
    __CPROVER_fence("RRfence", "RWfence");
}

/* Pack / unpack atomic residency word (`tier:2 | pins:14 | epoch:*`). */
#ifdef MUTANT_UINT16_EPOCH_WRAP_ABA
/* Legacy 32-bit word from `MoeStrataLookaheadSafety.lean:145` (silent wrap at 65536!). */
static inline uint32_t pack_residency(uint32_t tier, uint32_t pins, uint64_t epoch) {
    return (tier & 3u) | ((pins & 16383u) << 2u) | (((uint32_t)(epoch & 0xFFFFu)) << 16u);
}
static inline uint64_t unpack_epoch(uint32_t w) {
    return (uint64_t)(w >> 16u);
}
#else
/* Repaired C6 64-bit unboxed atomic residency word (`tier:2 | pins:14 | epoch:48`). */
static inline uint64_t pack_residency(uint32_t tier, uint32_t pins, uint64_t epoch) {
    return ((uint64_t)(tier & 3u)) |
           (((uint64_t)(pins & 16383u)) << 2u) |
           ((epoch & 0x0000FFFFFFFFFFFFULL) << 16u);
}
static inline uint64_t unpack_epoch(uint64_t w) {
    return (w >> 16u);
}
#endif

static void cpu_lane_b_reader(void) {
    __CPROVER_assume(g_pub_gen == 1u);
    fence_acquire();

    /* While inside Gambit-SMP read section (before safepoint ep=1), slot 0 MUST hold gen=1. */
    uint32_t g = g_slot_gen;
    uint32_t p = g_slot_payload;
    assert(g == 1u);
    assert(p == 0x1111u);

    /* Exit read section at Gambit safepoint: publish CPU quiescent epoch = 1. */
    fence_release();
    g_cpu_safe_ep = 1u;
}

static void gpu_lane_a_reader(void) {
    __CPROVER_assume(g_pub_gen == 1u);
    fence_acquire();

    /* While GPU command buffer is in flight (before fence ep=1), slot 0 MUST NOT be reused. */
    uint32_t g = g_slot_gen;
    uint32_t p = g_slot_payload;
    assert(g == 1u);
    assert(p == 0x1111u);

    /* Write completion telemetry tag, then signal MTLSharedEvent / CUDA stream fence epoch = 1. */
    g_gpu_done_tag = 0xCAFEu;
#ifndef MUTANT_RELAXED_GPU_FENCE_SIGNAL
    fence_release();
#endif
    g_gpu_fence_ep = 1u;
}

static void check_epoch_word_no_aba_wrap(void) {
    const uint64_t e0 = 0ULL;
    const uint64_t e_hi = 65535ULL;
    const uint64_t e_next = 65536ULL;
#ifdef MUTANT_UINT16_EPOCH_WRAP_ABA
    uint32_t w0 = pack_residency(1u, 3u, e0);
    uint32_t wh = pack_residency(1u, 3u, e_hi);
    uint32_t wn = pack_residency(1u, 3u, e_next);
#else
    uint64_t w0 = pack_residency(1u, 3u, e0);
    uint64_t wh = pack_residency(1u, 3u, e_hi);
    uint64_t wn = pack_residency(1u, 3u, e_next);
#endif
    assert(unpack_epoch(wh) == e_hi);
    assert(unpack_epoch(wn) == e_next);
    assert(unpack_epoch(wn) > unpack_epoch(wh));
    /* No ABA collision with initial epoch 0! */
    assert(wn != w0);
}

int main(void) {
    check_epoch_word_no_aba_wrap();

    __CPROVER_ASYNC_1: cpu_lane_b_reader();
    __CPROVER_ASYNC_2: gpu_lane_a_reader();

    /* Step 1: Populate slot 0 for generation 1 and publish with release semantics. */
    g_slot_gen     = 1u;
    g_slot_payload = 0x1111u;
#ifndef MUTANT_RELAXED_DESC_PUBLISH
    fence_release();
#endif
    g_pub_gen = 1u;

    /* Step 2: Wait for DUAL quiescent boundary (CPU safepoint AND GPU fence >= 1). */
#ifndef MUTANT_SKIP_CPU_SAFEPOINT
    __CPROVER_assume(g_cpu_safe_ep >= 1u);
#endif
#ifndef MUTANT_SKIP_GPU_FENCE_EPOCH
    __CPROVER_assume(g_gpu_fence_ep >= 1u);
#endif
    fence_acquire();
#ifndef MUTANT_SKIP_GPU_FENCE_EPOCH
    /* Under PSO without GPU release fence, `g_gpu_done_tag` write can reorder behind `g_gpu_fence_ep`! */
    assert(g_gpu_done_tag == 0xCAFEu);
#endif

    /* Step 3: Reclaim & overwrite slot 0 with generation 2 (safe only after BOTH barriers). */
    g_slot_gen     = 2u;
    g_slot_payload = 0x2222u;
    fence_release();
    g_reclaimed = 1u;

    assert(g_reclaimed == 1u);
    assert(g_slot_gen == 2u);
    assert(g_slot_payload == 0x2222u);
    return 0;
}
