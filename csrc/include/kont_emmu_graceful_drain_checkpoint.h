/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Minimal POSIX Kernel Syscall Leaf Header for ADR-0133 (slimmed in ADR-0156):
 *   Single-Writer Kernel `flock(LOCK_EX | LOCK_NB)` & `getpid()` Actuator.
 *
 * ALL pure control-plane logic (Drain Lifecycle FSM, Request Admission,
 * Zombie Write Guard, Directory Digest, 72-Byte Handoff Ticket SHA-256
 * Sealing & Verification) executes in 100% pure Gerbil-Scheme
 * (`runtime/emmu/graceful-drain-checkpoint.ss`) via `:std/crypto/digest`
 * and `:std/encoding/hex`.
 *
 * Strictly zero policy bits, zero `getenv()`, zero OpenSSL, zero pure math.
 */

#ifndef KONT_EMMU_GRACEFUL_DRAIN_CHECKPOINT_H
#define KONT_EMMU_GRACEFUL_DRAIN_CHECKPOINT_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Acquire non-blocking exclusive POSIX kernel lock (`flock(LOCK_EX | LOCK_NB)`).
 * Returns fd >= 0 on success, -1 if contended (`EWOULDBLOCK`/`EAGAIN`), -2 on error. */
int kont_substrate_gdc_try_acquire_lock(const char *lock_path);

/* Release POSIX kernel lock (`flock(LOCK_UN)`) and close fd. Returns 0 on success, -1 on error. */
int kont_substrate_gdc_release_lock(int fd);

/* Return current OS process ID via `getpid()`. */
uint32_t kont_substrate_gdc_current_pid(void);

#ifdef __cplusplus
}
#endif

#endif /* KONT_EMMU_GRACEFUL_DRAIN_CHECKPOINT_H */
