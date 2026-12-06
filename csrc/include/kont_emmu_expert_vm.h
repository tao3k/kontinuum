/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Production C11 Single-Source-of-Truth Header for EMMU Demand-Paged Zero-Copy
 * mmap Expert VM Governor (`REQ-EMMU-17..18`):
 *   - Enables 32 GiB Unified-Memory serving (and co-residency) of 29.84 GiB
 *     `Qwen4-35B-A3B` and 13.45 GiB `Gemma-4-26B-A4B` without swap thrashing.
 *   - Connects EMMU Plane-B `moe_routing_sketch` (`uint64_t`) directly to
 *     asynchronous `F_RDADVISE` / `MADV_WILLNEED` lookahead prefetch.
 *   - Enforces strict physical RSS budget (`resident_expert_bytes <= max_budget`),
 *     pinned backbone immutability, tri-domain QSBR epoch safety, and strict
 *     inward OS-page alignment for `MADV_DONTNEED` reclamation.
 *   - Directly `#include`d by CBMC (`dev/proofs/cbmc/epistemic-mmu-expert-vm-c11`).
 */

#ifndef KONTINUUM_EMMU_EXPERT_VM_H
#define KONTINUUM_EMMU_EXPERT_VM_H

#include "kont_emmu.h"

#ifdef __cplusplus
extern "C" {
#endif

enum {
    KONT_EMMU_VM_SLOT_COLD    = 0u,
    KONT_EMMU_VM_SLOT_RESIDENT = 1u,
    KONT_EMMU_VM_SLOT_RETIRED = 2u,
    KONT_EMMU_VM_MAX_SHARDS   = 16u
};

typedef struct {
    uint32_t shard_idx;
    uint32_t is_pinned_backbone;
    uint64_t file_off;
    uint64_t byte_len;
    uint32_t layer_id;
    uint32_t expert_id;
    uint32_t state;             /* KONT_EMMU_VM_SLOT_* */
    uint32_t hit_count;
    uint64_t last_use_tick;
    uint64_t retire_epoch;
} kont_emmu_vm_slot_t;

typedef struct {
    uint64_t host_phys_mem_bytes;
    uint64_t os_page_bytes;
    uint64_t proc_phys_footprint_bytes;
    uint64_t max_expert_budget_bytes;
    uint64_t pinned_backbone_bytes;
    uint64_t resident_expert_bytes;
    uint64_t total_mapped_bytes;
    uint64_t prefetched_bytes;
    uint64_t reclaimed_bytes;
    uint32_t n_shards;
    uint32_t n_slots;
    uint32_t n_resident_experts;
    uint32_t prefetch_hits;
    uint32_t evictions;
} kont_emmu_vm_stats_t;

typedef struct kont_emmu_expert_vm kont_emmu_expert_vm_t;

/* --- Single-Source Inline Contract Predicates (Verified by CBMC & Runtime) --- */

static inline uint64_t kont_emmu_vm_inward_lo(uint64_t start_off, uint64_t page_bytes) {
    if (page_bytes == 0u) return start_off;
#ifdef MUTANT_VM_OUTWARD_EVICT_LO
    return (start_off / page_bytes) * page_bytes; /* BUG: rounds down into neighbor! */
#else
    return ((start_off + page_bytes - 1u) / page_bytes) * page_bytes;
#endif
}

static inline uint64_t kont_emmu_vm_inward_hi(uint64_t end_off, uint64_t page_bytes) {
    if (page_bytes == 0u) return end_off;
#ifdef MUTANT_VM_OUTWARD_EVICT_HI
    return ((end_off + page_bytes - 1u) / page_bytes) * page_bytes; /* BUG: overflows into neighbor! */
#else
    return (end_off / page_bytes) * page_bytes;
#endif
}

static inline int kont_emmu_vm_evict_admitted(uint32_t is_pinned_backbone,
                                              uint64_t cpu_safe_epoch,
                                              uint64_t gpu_fence_epoch,
                                              uint64_t retire_epoch,
                                              uint32_t inward_aligned) {
#ifdef MUTANT_VM_EVICT_PINNED
    (void)is_pinned_backbone;
    is_pinned_backbone = 0u;
#endif
#ifdef MUTANT_VM_CPU_RACE
    (void)cpu_safe_epoch;
    cpu_safe_epoch = retire_epoch + 1u;
#endif
#ifdef MUTANT_VM_GPU_RACE
    (void)gpu_fence_epoch;
    gpu_fence_epoch = retire_epoch + 1u;
#endif
#ifdef MUTANT_VM_UNALIGNED_EVICT
    (void)inward_aligned;
    inward_aligned = 1u;
#endif
    return (is_pinned_backbone == 0u &&
            cpu_safe_epoch > retire_epoch &&
            gpu_fence_epoch > retire_epoch &&
            inward_aligned != 0u) ? 1 : 0;
}

static inline int kont_emmu_vm_admit_admitted(uint64_t resident_before,
                                              uint64_t evicted_bytes,
                                              uint64_t new_bytes,
                                              uint64_t max_budget) {
#ifdef MUTANT_VM_OVER_BUDGET
    (void)max_budget;
    return (evicted_bytes <= resident_before) ? 1 : 0;
#elif defined(MUTANT_VM_UNDERFLOW_EVICT)
    (void)evicted_bytes;
    return (max_budget > 0u && new_bytes <= max_budget) ? 1 : 0;
#else
    if (max_budget == 0u || evicted_bytes > resident_before) return 0;
    uint64_t after_evict = resident_before - evicted_bytes;
    if (new_bytes > max_budget || after_evict > max_budget - new_bytes) return 0;
    return 1;
#endif
}

static inline uint64_t kont_emmu_vm_sketch_bit(uint32_t expert_id) {
    return 1ULL << (expert_id & 63u);
}

/* --- Runtime Hardware Introspection & Demand-Paged Expert VM API --- */

uint64_t kont_emmu_host_phys_mem_bytes(void);
uint64_t kont_emmu_os_page_bytes(void);
uint64_t kont_emmu_proc_phys_footprint_bytes(void);

kont_emmu_expert_vm_t *kont_emmu_vm_create(uint32_t max_slots,
                                           uint64_t max_expert_budget_bytes);
void kont_emmu_vm_free(kont_emmu_expert_vm_t *vm);

/* Attach an immutable weight file zero-copy via mmap(PROT_READ, MAP_SHARED) + MADV_RANDOM. */
int32_t kont_emmu_vm_attach_shard(kont_emmu_expert_vm_t *vm, const char *path);

/* Register a pinned shared-backbone or demand-paged expert slab inside a shard. */
int32_t kont_emmu_vm_register_slot(kont_emmu_expert_vm_t *vm,
                                   uint32_t shard_idx,
                                   uint64_t file_off,
                                   uint64_t byte_len,
                                   uint32_t layer_id,
                                   uint32_t expert_id,
                                   uint32_t is_pinned_backbone);

/* Update EMMU Plane-B `moe_routing_sketch` for CST scope slot. */
int32_t kont_emmu_vm_record_routing_hit(kont_emmu_arena_t *arena,
                                        uint32_t emmu_slot_idx,
                                        uint32_t expert_id);

/* Prefetch hot experts predicted by EMMU Plane-B `moe_routing_sketch` via F_RDADVISE + MADV_WILLNEED. */
int32_t kont_emmu_vm_prefetch_by_sketch(kont_emmu_expert_vm_t *vm,
                                        const kont_emmu_arena_t *arena,
                                        uint32_t emmu_slot_idx,
                                        uint32_t target_layer,
                                        uint64_t cpu_safe_epoch,
                                        uint64_t gpu_fence_epoch);

/* Admit a specific expert slot (prefetch/touch if cold, QSBR-evicting coldest victims to obey RSS cap). */
int32_t kont_emmu_vm_admit_slot(kont_emmu_expert_vm_t *vm,
                                uint32_t vm_slot_idx,
                                uint64_t cpu_safe_epoch,
                                uint64_t gpu_fence_epoch,
                                uint32_t fault_in_pages);

/* Advance retire/reclaim sweep under tri-domain QSBR (`MADV_DONTNEED` strictly inward page-aligned). */
uint32_t kont_emmu_vm_reclaim_cold(kont_emmu_expert_vm_t *vm,
                                   uint64_t target_free_bytes,
                                   uint64_t cpu_safe_epoch,
                                   uint64_t gpu_fence_epoch);

/* Dynamically resize the physical expert slab budget and immediately QSBR-reclaim excess
 * cold expert slabs via inward page-aligned `MADV_DONTNEED`. Never touches pinned backbone
 * slabs or in-flight CPU/GPU QSBR epochs (`cpu_safe_epoch <= retire || gpu_fence <= retire`).
 * `new_budget_bytes == 0` collapses all QSBR-safe non-pinned slabs under critical host pressure.
 * Returns number of reclaimed slabs, or -1 if `vm == NULL`. */
int32_t kont_emmu_vm_set_budget(kont_emmu_expert_vm_t *vm,
                                uint64_t new_budget_bytes,
                                uint64_t cpu_safe_epoch,
                                uint64_t gpu_fence_epoch);

/* Query real OS kernel `mincore()` resident byte count for a registered slot. */
uint64_t kont_emmu_vm_slot_mincore_bytes(const kont_emmu_expert_vm_t *vm,
                                         uint32_t vm_slot_idx);

int32_t kont_emmu_vm_get_stats(const kont_emmu_expert_vm_t *vm,
                               kont_emmu_vm_stats_t *out_stats);

#ifdef __cplusplus
}
#endif

#endif /* KONTINUUM_EMMU_EXPERT_VM_H */
