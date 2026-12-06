/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Production C11 Implementation of EMMU Demand-Paged Zero-Copy mmap Expert VM
 * Governor (`REQ-EMMU-17..18`):
 *   - Real multi-shard mmap(PROT_READ, MAP_SHARED) + MADV_RANDOM (zero blind OS read-ahead).
 *   - Real macOS `F_RDADVISE` + `MADV_WILLNEED` predictive prefetch from EMMU Plane-B
 *     `moe_routing_sketch`.
 *   - Real strict inward page-aligned `MADV_DONTNEED` reclamation under tri-domain QSBR.
 *   - Real kernel `mincore()` residency verification and `task_info(TASK_VM_INFO).phys_footprint`.
 */

#include "kont_emmu_expert_vm.h"

#include <fcntl.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

#ifdef __APPLE__
#include <mach/mach.h>
#include <sys/sysctl.h>
#endif

typedef struct {
    int      fd;
    uint8_t *base;
    size_t   len;
} vm_shard_t;

struct kont_emmu_expert_vm {
    vm_shard_t          shards[KONT_EMMU_VM_MAX_SHARDS];
    uint32_t            n_shards;
    kont_emmu_vm_slot_t *slots;
    uint32_t            max_slots;
    uint32_t            n_slots;
    uint64_t            os_page_bytes;
    uint64_t            max_expert_budget_bytes;
    uint64_t            pinned_backbone_bytes;
    uint64_t            resident_expert_bytes;
    uint64_t            total_mapped_bytes;
    uint64_t            prefetched_bytes;
    uint64_t            reclaimed_bytes;
    uint64_t            tick;
    uint32_t            n_resident_experts;
    uint32_t            prefetch_hits;
    uint32_t            evictions;
};

uint64_t kont_emmu_os_page_bytes(void) {
    long p = sysconf(_SC_PAGESIZE);
    return (p > 0) ? (uint64_t)p : 4096ULL;
}

uint64_t kont_emmu_host_phys_mem_bytes(void) {
#ifdef __APPLE__
    uint64_t mem = 0u;
    size_t len = sizeof(mem);
    if (sysctlbyname("hw.memsize", &mem, &len, NULL, 0) == 0 && mem > 0u) {
        return mem;
    }
#endif
    long pages = sysconf(_SC_PHYS_PAGES);
    uint64_t ps = kont_emmu_os_page_bytes();
    return (pages > 0) ? ((uint64_t)pages * ps) : 0u;
}

uint64_t kont_emmu_proc_phys_footprint_bytes(void) {
#ifdef __APPLE__
    task_vm_info_data_t info;
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &count) == KERN_SUCCESS) {
        return (uint64_t)info.phys_footprint;
    }
#endif
    return 0u;
}

kont_emmu_expert_vm_t *kont_emmu_vm_create(uint32_t max_slots,
                                           uint64_t max_expert_budget_bytes) {
    if (max_slots == 0u || max_expert_budget_bytes == 0u) return NULL;
    kont_emmu_expert_vm_t *vm = (kont_emmu_expert_vm_t *)calloc(1u, sizeof(*vm));
    if (!vm) return NULL;
    vm->slots = (kont_emmu_vm_slot_t *)calloc((size_t)max_slots, sizeof(kont_emmu_vm_slot_t));
    if (!vm->slots) {
        free(vm);
        return NULL;
    }
    for (uint32_t i = 0u; i < KONT_EMMU_VM_MAX_SHARDS; ++i) vm->shards[i].fd = -1;
    vm->max_slots = max_slots;
    vm->os_page_bytes = kont_emmu_os_page_bytes();
    vm->max_expert_budget_bytes = max_expert_budget_bytes;
    return vm;
}

void kont_emmu_vm_free(kont_emmu_expert_vm_t *vm) {
    if (!vm) return;
    for (uint32_t i = 0u; i < vm->n_shards; ++i) {
        if (vm->shards[i].base && vm->shards[i].len > 0u) {
            munmap(vm->shards[i].base, vm->shards[i].len);
        }
        if (vm->shards[i].fd >= 0) close(vm->shards[i].fd);
    }
    free(vm->slots);
    free(vm);
}

int32_t kont_emmu_vm_attach_shard(kont_emmu_expert_vm_t *vm, const char *path) {
    if (!vm || !path || path[0] == '\0' || vm->n_shards >= KONT_EMMU_VM_MAX_SHARDS) return -1;
    int fd = open(path, O_RDONLY);
    if (fd < 0) return -1;
    struct stat st;
    if (fstat(fd, &st) != 0 || st.st_size <= 0) {
        close(fd);
        return -1;
    }
    size_t len = (size_t)st.st_size;
    void *base = mmap(NULL, len, PROT_READ, MAP_SHARED, fd, 0);
    if (base == MAP_FAILED) {
        close(fd);
        return -1;
    }
    /* Prevent OS blind read-ahead from pulling 29.84 GiB of cold experts into 32 GiB RAM! */
    (void)madvise(base, len, MADV_RANDOM);

    uint32_t idx = vm->n_shards++;
    vm->shards[idx].fd = fd;
    vm->shards[idx].base = (uint8_t *)base;
    vm->shards[idx].len = len;
    vm->total_mapped_bytes += (uint64_t)len;
    return (int32_t)idx;
}

int32_t kont_emmu_vm_register_slot(kont_emmu_expert_vm_t *vm,
                                   uint32_t shard_idx,
                                   uint64_t file_off,
                                   uint64_t byte_len,
                                   uint32_t layer_id,
                                   uint32_t expert_id,
                                   uint32_t is_pinned_backbone) {
    if (!vm || shard_idx >= vm->n_shards || byte_len == 0u || vm->n_slots >= vm->max_slots) {
        return -1;
    }
    if (file_off + byte_len > (uint64_t)vm->shards[shard_idx].len) return -1;

    uint32_t idx = vm->n_slots++;
    kont_emmu_vm_slot_t *s = &vm->slots[idx];
    s->shard_idx = shard_idx;
    s->is_pinned_backbone = is_pinned_backbone ? 1u : 0u;
    s->file_off = file_off;
    s->byte_len = byte_len;
    s->layer_id = layer_id;
    s->expert_id = expert_id;
    s->hit_count = 0u;
    s->last_use_tick = 0u;
    s->retire_epoch = 0u;
    if (s->is_pinned_backbone) {
        s->state = KONT_EMMU_VM_SLOT_RESIDENT;
        vm->pinned_backbone_bytes += byte_len;
    } else {
        s->state = KONT_EMMU_VM_SLOT_COLD;
    }
    return (int32_t)idx;
}

int32_t kont_emmu_vm_record_routing_hit(kont_emmu_arena_t *arena,
                                        uint32_t emmu_slot_idx,
                                        uint32_t expert_id) {
    if (!arena || emmu_slot_idx >= arena->capacity) return 0;
    uint64_t bit = kont_emmu_vm_sketch_bit(expert_id);
    atomic_fetch_or_explicit((_Atomic uint64_t *)&arena->plane_b[emmu_slot_idx].moe_routing_sketch,
                             bit, memory_order_relaxed);
    return 1;
}

static void vm_issue_prefetch(kont_emmu_expert_vm_t *vm, const kont_emmu_vm_slot_t *s) {
    const vm_shard_t *sh = &vm->shards[s->shard_idx];
    uint64_t ps = vm->os_page_bytes;
    uint64_t lo = (s->file_off / ps) * ps;
    uint64_t hi = ((s->file_off + s->byte_len + ps - 1u) / ps) * ps;
    if (hi > (uint64_t)sh->len) hi = (uint64_t)sh->len;
    if (hi <= lo) return;

#ifdef __APPLE__
    struct radvisory ra;
    ra.ra_offset = (off_t)lo;
    ra.ra_count = (int)(hi - lo);
    (void)fcntl(sh->fd, F_RDADVISE, &ra);
#endif
    (void)madvise(sh->base + lo, (size_t)(hi - lo), MADV_WILLNEED);
    vm->prefetched_bytes += (hi - lo);
}

static uint64_t vm_evict_single_slot(kont_emmu_expert_vm_t *vm,
                                     kont_emmu_vm_slot_t *s,
                                     uint64_t cpu_safe_epoch,
                                     uint64_t gpu_fence_epoch) {
    uint64_t ps = vm->os_page_bytes;
    uint64_t lo = kont_emmu_vm_inward_lo(s->file_off, ps);
    uint64_t hi = kont_emmu_vm_inward_hi(s->file_off + s->byte_len, ps);
    uint32_t inward_ok = (lo >= s->file_off && hi <= s->file_off + s->byte_len &&
                          (lo % ps) == 0u && (hi % ps) == 0u) ? 1u : 0u;

    if (!kont_emmu_vm_evict_admitted(s->is_pinned_backbone, cpu_safe_epoch,
                                     gpu_fence_epoch, s->retire_epoch, inward_ok)) {
        return 0u;
    }

    if (hi > lo) {
        (void)madvise(vm->shards[s->shard_idx].base + lo, (size_t)(hi - lo), MADV_DONTNEED);
        vm->reclaimed_bytes += (hi - lo);
    }
    s->state = KONT_EMMU_VM_SLOT_COLD;
    s->retire_epoch = 0u;
    if (vm->resident_expert_bytes >= s->byte_len) {
        vm->resident_expert_bytes -= s->byte_len;
    } else {
        vm->resident_expert_bytes = 0u;
    }
    if (vm->n_resident_experts > 0u) vm->n_resident_experts--;
    vm->evictions++;
    return s->byte_len;
}

uint32_t kont_emmu_vm_reclaim_cold(kont_emmu_expert_vm_t *vm,
                                   uint64_t target_free_bytes,
                                   uint64_t cpu_safe_epoch,
                                   uint64_t gpu_fence_epoch) {
    if (!vm || target_free_bytes == 0u) return 0u;
    uint64_t freed = 0u;
    uint32_t count = 0u;

    /* Clock-Pro / LFU-LRU victim selection: never touches pinned backbone slabs! */
    while (freed < target_free_bytes) {
        int best = -1;
        uint64_t best_score = UINT64_MAX;
        for (uint32_t i = 0u; i < vm->n_slots; ++i) {
            kont_emmu_vm_slot_t *s = &vm->slots[i];
            if (s->is_pinned_backbone || s->state == KONT_EMMU_VM_SLOT_COLD) continue;
            if (cpu_safe_epoch <= s->retire_epoch || gpu_fence_epoch <= s->retire_epoch) continue;
            uint64_t score = s->last_use_tick + ((uint64_t)s->hit_count << 4);
            if (score < best_score) {
                best_score = score;
                best = (int)i;
            }
        }
        if (best < 0) break;
        uint64_t got = vm_evict_single_slot(vm, &vm->slots[best], cpu_safe_epoch, gpu_fence_epoch);
        if (got == 0u) break;
        freed += got;
        count++;
    }
    return count;
}

int32_t kont_emmu_vm_set_budget(kont_emmu_expert_vm_t *vm,
                                uint64_t new_budget_bytes,
                                uint64_t cpu_safe_epoch,
                                uint64_t gpu_fence_epoch) {
    if (!vm) return -1;
    vm->max_expert_budget_bytes = new_budget_bytes;
    if (vm->resident_expert_bytes > new_budget_bytes) {
        uint64_t excess = vm->resident_expert_bytes - new_budget_bytes;
        return (int32_t)kont_emmu_vm_reclaim_cold(vm, excess, cpu_safe_epoch, gpu_fence_epoch);
    }
    return 0;
}

int32_t kont_emmu_vm_admit_slot(kont_emmu_expert_vm_t *vm,
                                uint32_t vm_slot_idx,
                                uint64_t cpu_safe_epoch,
                                uint64_t gpu_fence_epoch,
                                uint32_t fault_in_pages) {
    if (!vm || vm_slot_idx >= vm->n_slots) return 0;
    kont_emmu_vm_slot_t *s = &vm->slots[vm_slot_idx];
    vm->tick++;
    s->last_use_tick = vm->tick;
    s->hit_count++;

    if (s->is_pinned_backbone || s->state == KONT_EMMU_VM_SLOT_RESIDENT) {
        if (fault_in_pages) {
            volatile uint8_t acc = 0u;
            const uint8_t *p = vm->shards[s->shard_idx].base + s->file_off;
            for (uint64_t off = 0u; off < s->byte_len; off += vm->os_page_bytes) acc ^= p[off];
            (void)acc;
        }
        return 1;
    }

    if (s->byte_len > vm->max_expert_budget_bytes) return 0;

    uint64_t before = vm->resident_expert_bytes;
    uint64_t evicted = 0u;
    if (before + s->byte_len > vm->max_expert_budget_bytes) {
        uint64_t need = (before + s->byte_len) - vm->max_expert_budget_bytes;
        (void)kont_emmu_vm_reclaim_cold(vm, need, cpu_safe_epoch, gpu_fence_epoch);
        evicted = (before >= vm->resident_expert_bytes) ? (before - vm->resident_expert_bytes) : 0u;
    }

    if (!kont_emmu_vm_admit_admitted(before, evicted, s->byte_len, vm->max_expert_budget_bytes)) {
        return 0;
    }

    vm_issue_prefetch(vm, s);
    if (fault_in_pages) {
        volatile uint8_t acc = 0u;
        const uint8_t *p = vm->shards[s->shard_idx].base + s->file_off;
        for (uint64_t off = 0u; off < s->byte_len; off += vm->os_page_bytes) acc ^= p[off];
        (void)acc;
    }

    s->state = KONT_EMMU_VM_SLOT_RESIDENT;
    s->retire_epoch = 0u;
    vm->resident_expert_bytes += s->byte_len;
    vm->n_resident_experts++;
    return 1;
}

int32_t kont_emmu_vm_prefetch_by_sketch(kont_emmu_expert_vm_t *vm,
                                        const kont_emmu_arena_t *arena,
                                        uint32_t emmu_slot_idx,
                                        uint32_t target_layer,
                                        uint64_t cpu_safe_epoch,
                                        uint64_t gpu_fence_epoch) {
    if (!vm || !arena || emmu_slot_idx >= arena->capacity) return 0;
    uint64_t sketch = atomic_load_explicit(
        (_Atomic const uint64_t *)&arena->plane_b[emmu_slot_idx].moe_routing_sketch,
        memory_order_relaxed);
    if (sketch == 0u) return 0;

    int32_t prefetched = 0;
    for (uint32_t i = 0u; i < vm->n_slots; ++i) {
        kont_emmu_vm_slot_t *s = &vm->slots[i];
        if (s->is_pinned_backbone || s->layer_id != target_layer) continue;
        if ((sketch & kont_emmu_vm_sketch_bit(s->expert_id)) == 0u) continue;
        if (kont_emmu_vm_admit_slot(vm, i, cpu_safe_epoch, gpu_fence_epoch, 0u)) {
            vm->prefetch_hits++;
            prefetched++;
        }
    }
    return prefetched;
}

uint64_t kont_emmu_vm_slot_mincore_bytes(const kont_emmu_expert_vm_t *vm,
                                         uint32_t vm_slot_idx) {
    if (!vm || vm_slot_idx >= vm->n_slots) return 0u;
    const kont_emmu_vm_slot_t *s = &vm->slots[vm_slot_idx];
    uint64_t ps = vm->os_page_bytes;
    uint64_t lo = kont_emmu_vm_inward_lo(s->file_off, ps);
    uint64_t hi = kont_emmu_vm_inward_hi(s->file_off + s->byte_len, ps);
    if (hi <= lo) return 0u;
    size_t n_pages = (size_t)((hi - lo) / ps);
    char *vec = (char *)calloc(n_pages, 1u);
    if (!vec) return 0u;
    uint64_t resident = 0u;
    if (mincore(vm->shards[s->shard_idx].base + lo, (size_t)(hi - lo), vec) == 0) {
        for (size_t i = 0u; i < n_pages; ++i) {
            if ((vec[i] & 1) != 0) resident += ps;
        }
    }
    free(vec);
    return resident;
}

int32_t kont_emmu_vm_get_stats(const kont_emmu_expert_vm_t *vm,
                               kont_emmu_vm_stats_t *out_stats) {
    if (!vm || !out_stats) return 0;
    out_stats->host_phys_mem_bytes = kont_emmu_host_phys_mem_bytes();
    out_stats->os_page_bytes = vm->os_page_bytes;
    out_stats->proc_phys_footprint_bytes = kont_emmu_proc_phys_footprint_bytes();
    out_stats->max_expert_budget_bytes = vm->max_expert_budget_bytes;
    out_stats->pinned_backbone_bytes = vm->pinned_backbone_bytes;
    out_stats->resident_expert_bytes = vm->resident_expert_bytes;
    out_stats->total_mapped_bytes = vm->total_mapped_bytes;
    out_stats->prefetched_bytes = vm->prefetched_bytes;
    out_stats->reclaimed_bytes = vm->reclaimed_bytes;
    out_stats->n_shards = vm->n_shards;
    out_stats->n_slots = vm->n_slots;
    out_stats->n_resident_experts = vm->n_resident_experts;
    out_stats->prefetch_hits = vm->prefetch_hits;
    out_stats->evictions = vm->evictions;
    return 1;
}
