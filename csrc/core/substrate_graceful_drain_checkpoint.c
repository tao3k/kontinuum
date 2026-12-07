/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Minimal POSIX Kernel Syscall Leaf for ADR-0133 (slimmed in ADR-0156):
 *   ONLY `open` + `flock(LOCK_EX | LOCK_NB)` + `flock(LOCK_UN)` + `close` + `getpid()`.
 *
 * Zero SHA-256, zero FSM math, zero env-var reads, zero OpenSSL.
 */

#include "kont_emmu_graceful_drain_checkpoint.h"

#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <sys/file.h>
#include <unistd.h>

int kont_substrate_gdc_try_acquire_lock(const char *lock_path) {
    if (lock_path == NULL || lock_path[0] == '\0') {
        return -2;
    }
    int fd = open(lock_path, O_CREAT | O_RDWR, 0600);
    if (fd < 0) {
        return -2;
    }
    if (flock(fd, LOCK_EX | LOCK_NB) != 0) {
        int saved = errno;
        close(fd);
        if (saved == EWOULDBLOCK || saved == EAGAIN) {
            return -1;
        }
        return -2;
    }
    if (ftruncate(fd, 0) == 0) {
        char buf[64];
        int n = snprintf(buf, sizeof(buf), "pid=%lu\n", (unsigned long)getpid());
        if (n > 0) {
            ssize_t w = write(fd, buf, (size_t)n);
            (void)w;
        }
    }
    return fd;
}

int kont_substrate_gdc_release_lock(int fd) {
    if (fd < 0) {
        return -1;
    }
    (void)flock(fd, LOCK_UN);
    return (close(fd) == 0) ? 0 : -1;
}

uint32_t kont_substrate_gdc_current_pid(void) {
    pid_t p = getpid();
    return (p > 0) ? (uint32_t)p : 1U;
}
