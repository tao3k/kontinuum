/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Feature Namespace: Razor-Thin Atomic OS / Metal Sidecar Actuator
 * (`csrc/core/idwr_os_sidecar.c`, `REQ-IDWR-107`).
 *
 * Architecture: Gerbil/Gambit Scheme is the primary Tier-0 runtime foundation
 * (native Actors + SRFI-226 delimited continuations + LFU/Lookahead policy).
 * This file provides ONLY stateless, single-operation POSIX/Darwin/Metal syscalls
 * (mmap, F_RDADVISE, MADV_WILLNEED, mincore, MADV_FREE/MADV_DONTNEED, munmap,
 * MTLBuffer bytesNoCopy pair wrap, and single-expert F_NOCACHE pread/memcpy).
 * ZERO scheduling loops, ZERO pthreads, ZERO cache eviction policies!
 */

#include "kont_idwr_scheme_abi.h"

#include <fcntl.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

struct kont_idwr_os_nocopy_pair {
    uint8_t *slot_mem[2];
    void    *slot_mtl[2];
    uint64_t slot_gpu_addr[2];
    size_t   slot_bytes;
    size_t   page_size;
    uint8_t *l1_slab;
    size_t   l1_slab_bytes;
};

static uint64_t os_sidecar_fnv64_4k(const uint8_t *p, size_t n) {
    uint64_t h = 14695981039346656037ULL;
    for (size_t i = 0u; i < n; i += 4096u) {
        h = (h ^ (uint64_t)p[i]) * 1099511628211ULL;
    }
    return h;
}

int32_t kont_idwr_os_span_mmap(kont_idwr_sparse_pager_t *pager,
                               uint32_t layer_idx,
                               uint32_t eid,
                               uint64_t out_u64_7[7]) {
    if (!pager || !out_u64_7) return 0;
    int fd = -1;
    size_t fbytes = 0u, ps = 16384u;
    if (!kont_idwr_sparse_pager_file_info(pager, &fd, &fbytes, &ps) || fd < 0) return 0;
    if (ps == 0u) ps = 16384u;
    kont_idwr_expert_file_loc_t loc;
    if (!kont_idwr_sparse_pager_locate_expert_tensors(pager, layer_idx, eid, &loc)) return 0;
    uint64_t moff = (loc.gate_file_off / (uint64_t)ps) * (uint64_t)ps;
    uint64_t mend = ((loc.gate_file_off + (uint64_t)loc.gate_bytes + (uint64_t)ps - 1ULL)
                     / (uint64_t)ps) * (uint64_t)ps;
    if (mend > (uint64_t)fbytes) {
        mend = ((uint64_t)fbytes + (uint64_t)ps - 1ULL) & ~((uint64_t)ps - 1ULL);
    }
    size_t mlen = (size_t)(mend - moff);
    if (mlen == 0u) return 0;
    void *ptr = mmap(NULL, mlen, PROT_READ, MAP_SHARED, fd, (off_t)moff);
    if (ptr == MAP_FAILED || !ptr) return 0;
    out_u64_7[0] = (uint64_t)(uintptr_t)ptr;
    out_u64_7[1] = (uint64_t)mlen;
    out_u64_7[2] = loc.gate_file_off;
    out_u64_7[3] = (uint64_t)loc.gate_bytes;
    out_u64_7[4] = (uint64_t)(mlen / ps);
    out_u64_7[5] = (uint64_t)(uint32_t)fd;
    out_u64_7[6] = (uint64_t)ps;
    return 1;
}

uint64_t kont_idwr_os_span_op(int32_t fd,
                              uint64_t map_ptr_u64,
                              uint64_t map_len,
                              uint64_t file_off,
                              uint64_t byte_len,
                              uint64_t page_size,
                              uint32_t op) {
    void *ptr = (void *)(uintptr_t)map_ptr_u64;
    if (!ptr || map_len == 0ULL) return 0ULL;
    size_t ps = (page_size > 0ULL) ? (size_t)page_size : 16384u;
    if (op == KONT_IDWR_OS_SPAN_OP_PREFETCH) {
#if defined(__APPLE__) && defined(F_RDADVISE)
        if (fd >= 0) {
            struct radvisory ra;
            ra.ra_offset = (off_t)file_off;
            ra.ra_count  = (int)byte_len;
            (void)fcntl(fd, F_RDADVISE, &ra);
        }
#else
        (void)fd; (void)file_off; (void)byte_len;
#endif
        (void)madvise(ptr, (size_t)map_len, MADV_WILLNEED);
        const volatile uint8_t *p = (const volatile uint8_t *)ptr;
        uint64_t acc = 0ULL;
        for (size_t off = 0u; off < (size_t)map_len; off += ps) acc += (uint64_t)p[off];
        return 1ULL | (acc & 0ULL);
    }
    if (op == KONT_IDWR_OS_SPAN_OP_MINCORE) {
        size_t np = (size_t)map_len / ps;
        if (np == 0u) return 0ULL;
        char *vec = (char *)malloc(np);
        if (!vec) return 0ULL;
        uint64_t incore = 0ULL;
        if (mincore(ptr, (size_t)map_len, vec) == 0) {
            for (size_t i = 0u; i < np; ++i) {
                if (vec[i] & MINCORE_INCORE) ++incore;
            }
        }
        free(vec);
        return incore;
    }
    if (op == KONT_IDWR_OS_SPAN_OP_TOUCH) {
        const volatile uint8_t *p = (const volatile uint8_t *)ptr;
        uint64_t acc = 0ULL;
        for (size_t off = 0u; off < (size_t)map_len; off += ps) acc += (uint64_t)p[off];
        return 1ULL | (acc & 0ULL);
    }
    if (op == KONT_IDWR_OS_SPAN_OP_EVICT) {
#if defined(MADV_FREE)
        (void)madvise(ptr, (size_t)map_len, MADV_FREE);
#endif
        (void)madvise(ptr, (size_t)map_len, MADV_DONTNEED);
        return 1ULL;
    }
    if (op == KONT_IDWR_OS_SPAN_OP_UNMAP) {
        (void)munmap(ptr, (size_t)map_len);
        return 1ULL;
    }
    return 0ULL;
}

kont_idwr_os_nocopy_pair_t *kont_idwr_os_nocopy_pair_open(uint32_t slot_bytes,
                                                          uint32_t l1_slab_bytes,
                                                          uint64_t out_u64_4[4]) {
    if (slot_bytes < 4096u || !out_u64_4) return NULL;
    kont_idwr_os_nocopy_pair_t *p = (kont_idwr_os_nocopy_pair_t *)calloc(1u, sizeof(*p));
    if (!p) return NULL;
    long ps = sysconf(_SC_PAGESIZE);
    p->page_size = (ps > 0) ? (size_t)ps : 16384u;
    p->slot_bytes = (size_t)slot_bytes;
    if (l1_slab_bytes > 0u) {
        void *sb = mmap(NULL, (size_t)l1_slab_bytes, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
        if (sb == MAP_FAILED || !sb) { kont_idwr_os_nocopy_pair_close(p); return NULL; }
        p->l1_slab = (uint8_t *)sb;
        p->l1_slab_bytes = (size_t)l1_slab_bytes;
    }
    for (int s = 0; s < 2; ++s) {
        void *mem = NULL;
        if (posix_memalign(&mem, p->page_size, p->slot_bytes) != 0 || !mem) {
            kont_idwr_os_nocopy_pair_close(p); return NULL;
        }
        p->slot_mem[s] = (uint8_t *)mem;
        p->slot_mtl[s] = kont_metal_wrap_bytes_nocopy(mem, p->slot_bytes);
        if (!p->slot_mtl[s]) { kont_idwr_os_nocopy_pair_close(p); return NULL; }
        p->slot_gpu_addr[s] = kont_metal_nocopy_gpu_addr(p->slot_mtl[s]);
    }
    out_u64_4[0] = p->slot_gpu_addr[0];
    out_u64_4[1] = p->slot_gpu_addr[1];
    out_u64_4[2] = (uint64_t)p->slot_bytes;
    out_u64_4[3] = (uint64_t)p->page_size;
    return p;
}

void kont_idwr_os_nocopy_pair_close(kont_idwr_os_nocopy_pair_t *p) {
    if (!p) return;
    if (p->l1_slab && p->l1_slab_bytes > 0u) {
        (void)munmap(p->l1_slab, p->l1_slab_bytes);
    }
    for (int s = 0; s < 2; ++s) {
        if (p->slot_mtl[s]) kont_metal_release_nocopy(p->slot_mtl[s]);
        free(p->slot_mem[s]);
    }
    free(p);
}

int32_t kont_idwr_os_nocopy_load_expert(kont_idwr_sparse_pager_t *pager,
                                        uint32_t layer_idx,
                                        uint32_t eid,
                                        kont_idwr_os_nocopy_pair_t *pair,
                                        uint32_t slot_idx,
                                        uint32_t dst_off,
                                        uint64_t out_u64_2[2]) {
    if (!pager || !pair || slot_idx > 1u || (size_t)dst_off >= pair->slot_bytes || !out_u64_2) return 0;
    size_t got = 0u;
    uint8_t *dst = pair->slot_mem[slot_idx] + (size_t)dst_off;
    if (!kont_idwr_sparse_pager_copy_expert_nocache(
            pager, layer_idx, eid, dst, pair->slot_bytes - (size_t)dst_off, &got)) {
        return 0;
    }
    out_u64_2[0] = (uint64_t)got;
    out_u64_2[1] = os_sidecar_fnv64_4k(dst, got);
    return 1;
}

int32_t kont_idwr_os_nocopy_slot_xfer(kont_idwr_os_nocopy_pair_t *pair,
                                      uint32_t slot_idx,
                                      uint32_t dst_off,
                                      uint32_t slab_off,
                                      uint32_t n_bytes,
                                      uint32_t to_slot) {
    if (!pair || !pair->l1_slab || slot_idx > 1u || n_bytes == 0u ||
        (size_t)dst_off + (size_t)n_bytes > pair->slot_bytes ||
        (size_t)slab_off + (size_t)n_bytes > pair->l1_slab_bytes) return 0;
    if (to_slot) memcpy(pair->slot_mem[slot_idx] + (size_t)dst_off, pair->l1_slab + (size_t)slab_off, (size_t)n_bytes);
    else         memcpy(pair->l1_slab + (size_t)slab_off, pair->slot_mem[slot_idx] + (size_t)dst_off, (size_t)n_bytes);
    return 1;
}
