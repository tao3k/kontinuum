/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Kontinuum Audited C11 Native Substrate (ADR-0002).
 * Direct Gambit-C <-> C11 ABI with zero mandatory Rust/Tokio middleware:
 *   1. Cache-line-aligned off-heap linear KV/tensor slab arena with C11 atomic refcounts
 *   2. Lock-free C11 acquire/release SPSC Host<->GPU command ring buffer
 *   3. Bit-exact batch-invariant deterministic FP32 RMSNorm kernel + verifier
 */

#ifndef KONTINUUM_SUBSTRATE_H
#define KONTINUUM_SUBSTRATE_H

#include <stdint.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    KONT_TIER_HBM  = 0,
    KONT_TIER_DRAM = 1,
    KONT_TIER_RDMA = 2
} kont_tier_t;

typedef enum {
    KONT_BACKEND_CPU_C11   = 0,
    KONT_BACKEND_METAL     = 1,
    KONT_BACKEND_CUDA_VMM  = 2
} kont_backend_kind_t;

typedef struct kont_arena kont_arena_t;
typedef struct kont_ring  kont_ring_t;

/* Query active compiled backend kind. */
int kont_backend_kind(void);

/* Off-heap linear KV/tensor slab arena (invisible to Scheme GC). */
kont_arena_t *kont_arena_create(uint32_t max_blocks, uint32_t bytes_per_block);
void          kont_arena_destroy(kont_arena_t *arena);
int32_t       kont_slab_alloc(kont_arena_t *arena);
int32_t       kont_slab_retain(kont_arena_t *arena, int32_t block_id);
int32_t       kont_slab_release(kont_arena_t *arena, int32_t block_id);
int32_t       kont_slab_set_tier(kont_arena_t *arena, int32_t block_id, int32_t tier);
int32_t       kont_slab_get_tier(kont_arena_t *arena, int32_t block_id);
uint32_t      kont_arena_live_blocks(kont_arena_t *arena);
uint64_t      kont_arena_bench_cow_ops(uint32_t ops);

/* Lock-free C11 atomic SPSC Host<->GPU command ring buffer (32B descriptors). */
kont_ring_t  *kont_ring_create(uint32_t capacity_pow2);
void          kont_ring_destroy(kont_ring_t *ring);
int32_t       kont_ring_enqueue(kont_ring_t *ring, uint64_t opcode, uint64_t cont_id, uint64_t block_id);
int64_t       kont_ring_dequeue_checksum(kont_ring_t *ring);
uint64_t      kont_ring_fence_epoch(kont_ring_t *ring);
uint64_t      kont_ring_current_epoch(kont_ring_t *ring);
uint64_t      kont_ring_bench_c(uint32_t ops);

/* Batch-invariant deterministic FP32 RMSNorm (pairwise fixed reduction tree).
 * Returns 1 if batch=1 and batch=batch_size produce bit-identical IEEE-754 outputs. */
int32_t       kont_verify_batch_invariance_f32(uint32_t hidden_dim, uint32_t batch_size);

#ifdef __cplusplus
}
#endif

#endif /* KONTINUUM_SUBSTRATE_H */
