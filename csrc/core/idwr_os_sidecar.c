/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Feature Namespace: Capability-Oriented Atomic OS / Darwin / Metal Sidecar
 * (`csrc/core/idwr_os_sidecar.c`, `REQ-IDWR-107..108`).
 *
 * Architecture: Gerbil/Gambit Scheme is the sole Tier-0 runtime foundation
 * (native Actors + SRFI-226 delimited continuations + POO contracts + LFU/Lookahead).
 * C/Objective-C exists ONLY as a capability-oriented native OS/hardware sidecar:
 *   1. Darwin Mach/sysctl VM pressure & task_info footprint
 *   2. POSIX zero-copy VM spans (mmap, F_RDADVISE, madvise, mincore, munmap, off-heap slab)
 *   3. Objective-C Metal bytesNoCopy pair wrap & device allocation query
 * ZERO per-component C engines, ZERO scheduling loops, ZERO pthreads, ZERO cache policies!
 */

#include "kont_idwr_scheme_abi.h"

#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/mman.h>
#include <unistd.h>
#if defined(__APPLE__)
#include <mach/mach.h>
#include <sys/sysctl.h>
#endif

static volatile sig_atomic_t g_kont_idwr_stop_sig = 0;
static volatile sig_atomic_t g_kont_idwr_reload_sig = 0;

static void kont_idwr_stop_sig_handler(int sig) {
    g_kont_idwr_stop_sig = (sig_atomic_t)sig;
}

static void kont_idwr_reload_sig_handler(int sig) {
    (void)sig;
    g_kont_idwr_reload_sig = 1;
}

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

/* Native Darwin Mach/sysctl kernel VM pressure probe (relocated here in REQ-IDWR-108
 * when the legacy 593L per-component `idwr_sliding_window_moe.c` executor was excised). */
int32_t kont_idwr_darwin_vm_pressure_probe(uint32_t min_desktop_headroom_mb, uint32_t out_u32_5[5]) {
    if (!out_u32_5) return 0;
    uint32_t total_mb = 32768u, avail_mb = 16384u, plevel = 1u;
    uint32_t proc_rss_mb = (uint32_t)(kont_idwr_process_phys_footprint_kb() / 1024ULL);
#if defined(__APPLE__)
    uint64_t memsize = 0ULL;
    size_t sz_m = sizeof(memsize);
    if (sysctlbyname("hw.memsize", &memsize, &sz_m, NULL, 0) == 0 && memsize > 0ULL) {
        total_mb = (uint32_t)(memsize / (1024ULL * 1024ULL));
    }
    int kpl = 1;
    size_t sz_p = sizeof(kpl);
    if (sysctlbyname("kern.memorystatus_vm_pressure_level", &kpl, &sz_p, NULL, 0) == 0) {
        plevel = (kpl == 2 || kpl == 4) ? (uint32_t)kpl : 1u;
    }
    vm_statistics64_data_t vm;
    mach_msg_type_number_t cnt = HOST_VM_INFO64_COUNT;
    vm_size_t page_sz = 16384u;
    (void)host_page_size(mach_host_self(), &page_sz);
    if (host_statistics64(mach_host_self(), HOST_VM_INFO64, (host_info64_t)&vm, &cnt) == KERN_SUCCESS) {
        uint64_t reclaim_pages = (uint64_t)vm.free_count + (uint64_t)vm.inactive_count +
                                 (uint64_t)vm.speculative_count + (uint64_t)vm.purgeable_count;
        uint64_t am = (reclaim_pages * (uint64_t)page_sz) / (1024ULL * 1024ULL);
        avail_mb = (am <= (uint64_t)total_mb) ? (uint32_t)am : total_mb;
    }
#endif
    uint32_t throttle = (plevel >= 2u || avail_mb < min_desktop_headroom_mb) ? 1u : 0u;
    out_u32_5[0] = total_mb;
    out_u32_5[1] = avail_mb;
    out_u32_5[2] = plevel;
    out_u32_5[3] = proc_rss_mb;
    out_u32_5[4] = throttle;
    return 1;
}

int32_t kont_idwr_sidecar_cap_query(uint32_t domain,
                                    uint32_t op,
                                    uint64_t arg0,
                                    uint64_t out_u64_8[KONT_IDWR_SIDECAR_CAP_OUT_U64_WORDS]) {
    if (!out_u64_8) return 0;
    memset(out_u64_8, 0, sizeof(uint64_t) * KONT_IDWR_SIDECAR_CAP_OUT_U64_WORDS);
    if (domain == KONT_IDWR_SIDECAR_DOMAIN_DARWIN_MACH_VM && op == KONT_IDWR_CAP_OP_DARWIN_VM_PROBE) {
        uint32_t u5[5] = {0u, 0u, 0u, 0u, 0u};
        if (!kont_idwr_darwin_vm_pressure_probe((uint32_t)arg0, u5)) return 0;
        for (uint32_t i = 0u; i < 5u; ++i) out_u64_8[i] = (uint64_t)u5[i];
        return 1;
    }
    if (domain == KONT_IDWR_SIDECAR_DOMAIN_DARWIN_MACH_VM && op == KONT_IDWR_CAP_OP_PHYS_FOOTPRINT_KB) {
        uint64_t phys_kb = 0ULL, res_kb = 0ULL, internal_kb = 0ULL, external_kb = 0ULL;
#if defined(__APPLE__)
        task_vm_info_data_t vm;
        mach_msg_type_number_t cnt = TASK_VM_INFO_COUNT;
        if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&vm, &cnt) == KERN_SUCCESS) {
            phys_kb     = (uint64_t)vm.phys_footprint / 1024ULL;
            res_kb      = (uint64_t)vm.resident_size  / 1024ULL;
            internal_kb = (uint64_t)vm.internal       / 1024ULL;
            external_kb = (uint64_t)vm.external       / 1024ULL;
        }
#else
        phys_kb = kont_idwr_process_phys_footprint_kb();
        res_kb  = phys_kb;
#endif
        out_u64_8[0] = phys_kb;
        out_u64_8[1] = phys_kb / 1024ULL;
        out_u64_8[2] = res_kb / 1024ULL;
        out_u64_8[3] = internal_kb / 1024ULL;
        out_u64_8[4] = external_kb / 1024ULL;
        return 1;
    }
    if (domain == KONT_IDWR_SIDECAR_DOMAIN_DARWIN_MACH_VM && op == KONT_IDWR_CAP_OP_SIGNAL_INSTALL_STOP) {
        g_kont_idwr_stop_sig = 0;
        struct sigaction sa;
        memset(&sa, 0, sizeof(sa));
        sa.sa_handler = kont_idwr_stop_sig_handler;
        sigemptyset(&sa.sa_mask);
        sa.sa_flags = 0;
        int r1 = sigaction(SIGTERM, &sa, NULL);
        int r2 = sigaction(SIGINT, &sa, NULL);
        out_u64_8[0] = (r1 == 0 && r2 == 0) ? 1ULL : 0ULL;
        return (r1 == 0 && r2 == 0) ? 1 : 0;
    }
    if (domain == KONT_IDWR_SIDECAR_DOMAIN_DARWIN_MACH_VM && op == KONT_IDWR_CAP_OP_SIGNAL_STOP_REQUESTED) {
        out_u64_8[0] = (uint64_t)(int64_t)g_kont_idwr_stop_sig;
        return 1;
    }
    if (domain == KONT_IDWR_SIDECAR_DOMAIN_DARWIN_MACH_VM && op == KONT_IDWR_CAP_OP_SIGNAL_RESET) {
        g_kont_idwr_stop_sig = 0;
        out_u64_8[0] = 1ULL;
        return 1;
    }
    if (domain == KONT_IDWR_SIDECAR_DOMAIN_DARWIN_MACH_VM && op == KONT_IDWR_CAP_OP_SIGNAL_RAISE_SELF) {
        int ok = (kill(getpid(), (int)arg0) == 0) ? 1 : 0;
        out_u64_8[0] = (uint64_t)ok;
        return ok;
    }
    if (domain == KONT_IDWR_SIDECAR_DOMAIN_DARWIN_MACH_VM && op == KONT_IDWR_CAP_OP_SIGNAL_INSTALL_RELOAD) {
        g_kont_idwr_reload_sig = 0;
        struct sigaction sa;
        memset(&sa, 0, sizeof(sa));
        sa.sa_handler = kont_idwr_reload_sig_handler;
        sigemptyset(&sa.sa_mask);
        sa.sa_flags = 0;
        int ok = (sigaction(SIGHUP, &sa, NULL) == 0) ? 1 : 0;
        out_u64_8[0] = (uint64_t)ok;
        return ok;
    }
    if (domain == KONT_IDWR_SIDECAR_DOMAIN_DARWIN_MACH_VM && op == KONT_IDWR_CAP_OP_SIGNAL_RELOAD_CONSUME) {
        uint64_t hit = 0ULL;
        if (g_kont_idwr_reload_sig) {
            g_kont_idwr_reload_sig = 0;
            hit = 1ULL;
        }
        out_u64_8[0] = hit;
        return 1;
    }
    if (domain == KONT_IDWR_SIDECAR_DOMAIN_POSIX_ZEROCOPY_IO && op == KONT_IDWR_CAP_OP_PAGE_SIZE) {
        long ps = sysconf(_SC_PAGESIZE);
        out_u64_8[0] = (ps > 0) ? (uint64_t)ps : 16384ULL;
        return 1;
    }
    if (domain == KONT_IDWR_SIDECAR_DOMAIN_POSIX_ZEROCOPY_IO && op == KONT_IDWR_CAP_OP_PACK_LOCK_RELEASE) {
        int fd = (int)(int64_t)arg0;
        if (fd >= 0) {
            (void)flock(fd, LOCK_UN);
            (void)close(fd);
        }
        out_u64_8[0] = 1ULL;
        return 1;
    }
    if (domain == KONT_IDWR_SIDECAR_DOMAIN_METAL_OBJC_GPU && op == KONT_IDWR_CAP_OP_METAL_ALLOC_BYTES) {
        void *dev = kont_metal_default_device();
        uint64_t ab = dev ? kont_metal_device_allocated_bytes(dev) : 0ULL;
        out_u64_8[0] = ab;
        out_u64_8[1] = ab / (1024ULL * 1024ULL);
        out_u64_8[2] = dev ? 1ULL : 0ULL;
        return 1;
    }
    return 0;
}

int32_t kont_idwr_os_flock_acquire(const char *path) {
    if (!path || !path[0]) return -1;
    int fd = open(path, O_CREAT | O_RDWR, 0644);
    if (fd < 0) return -1;
    if (flock(fd, LOCK_EX | LOCK_NB) != 0) {
        (void)close(fd);
        return -1;
    }
    (void)ftruncate(fd, 0);
    char buf[64];
    int n = snprintf(buf, sizeof(buf), "{\"pid\":%ld}\n", (long)getpid());
    if (n > 0) {
        ssize_t w = write(fd, buf, (size_t)n);
        (void)w;
    }
    return (int32_t)fd;
}
