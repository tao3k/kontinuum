/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors */
/* SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later */
/*
 * Stateless C11 Kernel OS Process RSS & Host RAM Probe
 * (`csrc/core/substrate_process_guard.c`, `policy_bits == 0`):
 *   Zero-fork, zero-shell kernel syscall interface powering FunFlow's
 *   memory-bounded formal verification watchdog (`dev/formal-resource-guard.ss`).
 */
#include <stdint.h>
#include <stddef.h>

#if defined(__APPLE__)
#include <libproc.h>
#include <sys/sysctl.h>
#elif defined(__linux__)
#include <fcntl.h>
#include <stdio.h>
#include <unistd.h>
#endif

uint64_t kont_substrate_process_rss_bytes(int32_t pid) {
    if (pid <= 0) return 0ULL;
#if defined(__APPLE__)
    struct proc_taskinfo pti;
    int nb = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &pti, (int)sizeof(pti));
    if (nb == (int)sizeof(pti)) {
        return (uint64_t)pti.pti_resident_size;
    }
    return 0ULL;
#elif defined(__linux__)
    char path[64];
    char buf[128];
    snprintf(path, sizeof(path), "/proc/%d/statm", pid);
    int fd = open(path, O_RDONLY);
    if (fd < 0) return 0ULL;
    ssize_t n = read(fd, buf, sizeof(buf) - 1u);
    close(fd);
    if (n <= 0) return 0ULL;
    buf[n] = '\0';
    unsigned long size_p = 0, rss_p = 0;
    if (sscanf(buf, "%lu %lu", &size_p, &rss_p) == 2) {
        long ps = sysconf(_SC_PAGESIZE);
        return (ps > 0) ? ((uint64_t)rss_p * (uint64_t)ps) : 0ULL;
    }
    return 0ULL;
#else
    return 0ULL;
#endif
}

uint64_t kont_substrate_host_total_ram_bytes(void) {
#if defined(__APPLE__)
    uint64_t mem = 0ULL;
    size_t len = sizeof(mem);
    if (sysctlbyname("hw.memsize", &mem, &len, NULL, 0) == 0) {
        return mem;
    }
    return 0ULL;
#elif defined(__linux__)
    long pages = sysconf(_SC_PHYS_PAGES);
    long psize = sysconf(_SC_PAGE_SIZE);
    if (pages > 0 && psize > 0) {
        return (uint64_t)pages * (uint64_t)psize;
    }
    return 0ULL;
#else
    return 0ULL;
#endif
}
