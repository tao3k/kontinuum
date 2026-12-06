/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Production C11 Single-Source-of-Truth Header for EMMU OS-Page-Aligned
 * Interleaved Expert-Bundle Sidecar (`KEXB1`, `REQ-EMMU-19`) & Lock-Free
 * Async Cross-Layer Lookahead Prefetch Pipeline (`REQ-EMMU-20`).
 *
 * Key Architectural Guarantees:
 *   1. Coalesces disjoint multi-GB GGUF expert tensors (`gate`, `up`, `down`,
 *      plus optional scale) into ONE contiguous OS-page-aligned bundle
 *      (`3 seeks -> 1 single DMA burst` for Qwen4, `2 -> 1` for Gemma-4).
 *   2. Strict cross-expert OS page disjointness: `MADV_DONTNEED` reclaims
 *      100.0% of bundle pages with zero boundary-page leakage.
 *   3. Every bundle base pointer & aligned length satisfies exact Apple Silicon
 *      Metal `newBufferWithBytesNoCopy` page alignment (`ptr % page == 0`).
 *   4. Wait-free bounded SPSC ring feeds a dedicated E-core (`QOS_CLASS_UTILITY`)
 *      prefetch worker overlapping Layer `L+1..L+depth` DMA with Layer `L` GPU compute.
 *   5. Directly `#include`d by CBMC (`dev/proofs/cbmc/epistemic-mmu-expert-bundle-c11`).
 */

#ifndef KONTINUUM_EMMU_EXPERT_BUNDLE_H
#define KONTINUUM_EMMU_EXPERT_BUNDLE_H

#include "kont_emmu_expert_vm.h"

#ifdef __cplusplus
extern "C" {
#endif

enum {
    KONT_EMMU_BUNDLE_VERSION       = 1u,
    KONT_EMMU_BUNDLE_TIER_NATIVE   = 0u,
    KONT_EMMU_BUNDLE_TIER_COMPACT  = 1u
};

#define KONT_EMMU_BUNDLE_MAGIC UINT64_C(0x314258454B4E4F4B) /* "KONEXB1\0" LE */

typedef struct {
    uint64_t magic;
    uint32_t version;
    uint32_t os_page_bytes;
    uint32_t n_layers;
    uint32_t n_experts_per_layer;
    uint32_t total_slots;
    uint32_t flags;
    uint64_t dir_off;
    uint64_t data_off;
    uint64_t file_bytes;
    uint64_t header_crc64;
} kont_emmu_bundle_header_t;

typedef struct {
    uint64_t aligned_off;
    uint64_t aligned_len;
    uint64_t payload_len;
    uint32_t gate_off;
    uint32_t gate_bytes;
    uint32_t up_off;
    uint32_t up_bytes;
    uint32_t down_off;
    uint32_t down_bytes;
    uint32_t aux_off;
    uint32_t aux_bytes;
    uint32_t quant_tier;
    uint32_t quant_dtype;
    uint64_t payload_crc64;
} kont_emmu_bundle_entry_t;

typedef struct {
    const uint8_t *base_ptr;
    const uint8_t *gate_ptr;
    const uint8_t *up_ptr;
    const uint8_t *down_ptr;
    const uint8_t *aux_ptr;
    uint64_t aligned_off;
    uint64_t aligned_len;
    uint64_t payload_len;
    uint32_t gate_bytes;
    uint32_t up_bytes;
    uint32_t down_bytes;
    uint32_t aux_bytes;
    uint32_t quant_tier;
    uint32_t quant_dtype;
    uint32_t metal_nocopy_aligned;
    uint64_t payload_crc64;
} kont_emmu_bundle_view_t;

typedef struct {
    uint64_t file_bytes;
    uint64_t os_page_bytes;
    uint64_t total_payload_bytes;
    uint64_t total_aligned_bytes;
    uint64_t prefetched_bytes;
    uint64_t reclaimed_bytes;
    uint32_t n_layers;
    uint32_t n_experts_per_layer;
    uint32_t populated_slots;
    uint32_t ring_capacity;
    uint32_t async_worker_active;
    uint64_t bursts_enqueued;
    uint64_t bursts_completed;
    uint64_t dropped_hints;
    uint64_t exact_reclaims;
} kont_emmu_bundle_stats_t;

typedef struct kont_emmu_bundle_writer kont_emmu_bundle_writer_t;
typedef struct kont_emmu_bundle kont_emmu_bundle_t;

/* --- Single-Source Inline Contract Predicates (Verified by CBMC & Runtime) --- */

static inline uint64_t kont_emmu_bundle_align_up(uint64_t n, uint64_t page_bytes) {
    if (page_bytes == 0u) return n;
#ifdef MUTANT_BUNDLE_ALIGN_DOWN
    return (n / page_bytes) * page_bytes; /* BUG: under-allocates payload! */
#elif defined(MUTANT_BUNDLE_ALIGN_UNALIGNED)
    return n; /* BUG: breaks OS-page alignment! */
#else
    if (n > UINT64_MAX - (page_bytes - 1u)) return n;
    return ((n + page_bytes - 1u) / page_bytes) * page_bytes;
#endif
}

static inline int kont_emmu_bundle_is_metal_nocopy_aligned(uint64_t addr,
                                                           uint64_t len,
                                                           uint64_t page_bytes) {
    if (page_bytes == 0u || len == 0u) return 0;
#ifdef MUTANT_BUNDLE_SKIP_ADDR_ALIGN
    (void)addr;
    return (len % page_bytes) == 0u ? 1 : 0;
#elif defined(MUTANT_BUNDLE_SKIP_LEN_ALIGN)
    (void)len;
    return (addr % page_bytes) == 0u ? 1 : 0;
#else
    return ((addr % page_bytes) == 0u && (len % page_bytes) == 0u) ? 1 : 0;
#endif
}

static inline int kont_emmu_bundle_disjoint(uint64_t off_a, uint64_t len_a,
                                            uint64_t off_b, uint64_t len_b) {
    if (len_a == 0u || len_b == 0u) return 1;
#ifdef MUTANT_BUNDLE_ALLOW_OVERLAP
    (void)off_a; (void)len_a; (void)off_b; (void)len_b;
    return 1; /* BUG: admits overlapping OS pages across experts! */
#else
    if (off_a > UINT64_MAX - len_a || off_b > UINT64_MAX - len_b) return 0;
    return ((off_a + len_a <= off_b) || (off_b + len_b <= off_a)) ? 1 : 0;
#endif
}

static inline int kont_emmu_spsc_can_push(uint64_t head, uint64_t tail, uint32_t cap) {
#ifdef MUTANT_SPSC_ZERO_CAP_ALLOW
    if (cap == 0u) return 1; /* BUG: division/mask by zero! */
#endif
    if (cap == 0u) return 0;
    if (head < tail) return 0;
#ifdef MUTANT_SPSC_OVERFLOW_ALLOW
    return (head - tail <= (uint64_t)cap) ? 1 : 0; /* BUG: allows cap+1 overwrite! */
#else
    return (head - tail < (uint64_t)cap) ? 1 : 0;
#endif
}

static inline int kont_emmu_bundle_unmap_admitted(uint32_t worker_running) {
#ifdef MUTANT_BUNDLE_UNMAP_WHILE_RUNNING
    (void)worker_running;
    return 1; /* BUG: permits munmap UAF while E-core worker still holds pointers! */
#else
    return worker_running == 0u ? 1 : 0;
#endif
}

/* --- Runtime Lifecycle, Builder, Zero-Copy View & Async Prefetch API --- */

uint64_t kont_emmu_bundle_crc64(const void *data, size_t len);

int kont_emmu_bundle_writer_create(const char *path,
                                   uint32_t n_layers,
                                   uint32_t n_experts_per_layer,
                                   kont_emmu_bundle_writer_t **out_writer);

int kont_emmu_bundle_writer_add_expert(kont_emmu_bundle_writer_t *writer,
                                       uint32_t layer_id,
                                       uint32_t expert_id,
                                       const void *gate_ptr, uint32_t gate_bytes,
                                       const void *up_ptr,   uint32_t up_bytes,
                                       const void *down_ptr, uint32_t down_bytes,
                                       const void *aux_ptr,  uint32_t aux_bytes,
                                       uint32_t quant_tier,
                                       uint32_t quant_dtype);

int kont_emmu_bundle_writer_finalize(kont_emmu_bundle_writer_t *writer);

int kont_emmu_bundle_open(const char *path,
                          uint32_t ring_capacity,
                          uint32_t start_async_worker,
                          kont_emmu_bundle_t **out_bundle);

void kont_emmu_bundle_close(kont_emmu_bundle_t *bundle);

int kont_emmu_bundle_view_expert(const kont_emmu_bundle_t *bundle,
                                 uint32_t layer_id,
                                 uint32_t expert_id,
                                 uint32_t verify_crc,
                                 kont_emmu_bundle_view_t *out_view);

int kont_emmu_bundle_prefetch_sync(kont_emmu_bundle_t *bundle,
                                   uint32_t layer_id,
                                   uint32_t expert_id);

int kont_emmu_bundle_enqueue_prefetch(kont_emmu_bundle_t *bundle,
                                      uint32_t layer_id,
                                      uint32_t expert_id);

uint32_t kont_emmu_bundle_prefetch_sketch_lookahead(kont_emmu_bundle_t *bundle,
                                                    uint32_t next_layer_id,
                                                    uint64_t moe_routing_sketch,
                                                    uint32_t max_experts);

int kont_emmu_bundle_drain_async(kont_emmu_bundle_t *bundle);

int kont_emmu_bundle_reclaim_expert(kont_emmu_bundle_t *bundle,
                                    uint32_t layer_id,
                                    uint32_t expert_id);

int kont_emmu_bundle_bind_vm(const kont_emmu_bundle_t *bundle,
                             const char *bundle_path,
                             kont_emmu_expert_vm_t *vm,
                             uint32_t *out_shard_idx);

int kont_emmu_bundle_get_stats(const kont_emmu_bundle_t *bundle,
                               kont_emmu_bundle_stats_t *out_stats);

#ifdef __cplusplus
}
#endif

#endif /* KONTINUUM_EMMU_EXPERT_BUNDLE_H */
