/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Minimal POSIX Async-Signal-Safe SIGHUP Leaf for ADR-0136 (slimmed in ADR-0156):
 *   ONLY `sigaction(SIGHUP)` touching `volatile sig_atomic_t` + `raise(SIGHUP)`.
 *
 * Zero SHA-256, zero pure math, zero heap, zero locks, zero env-var reads, zero OpenSSL.
 */

#define _POSIX_C_SOURCE 200809L

#include "kont_emmu_audit_chain_policy_reload.h"

#include <signal.h>
#include <string.h>

static volatile sig_atomic_t g_acpr_sighup_count = 0;
static int g_acpr_sighup_installed = 0;
static struct sigaction g_acpr_prev_sighup;

static void kont_acpr_sighup_handler(int signo) {
    if (signo == SIGHUP) {
        if (g_acpr_sighup_count < (sig_atomic_t)0x7fffffff) {
            g_acpr_sighup_count = g_acpr_sighup_count + 1;
        }
    }
}

int kont_acpr_install_sighup_handler(void) {
    struct sigaction sa;
    memset(&sa, 0, sizeof(sa));
    sa.sa_handler = kont_acpr_sighup_handler;
    sigemptyset(&sa.sa_mask);
    sa.sa_flags = 0;

    if (!g_acpr_sighup_installed) {
        if (sigaction(SIGHUP, &sa, &g_acpr_prev_sighup) != 0) {
            return 0;
        }
        g_acpr_sighup_installed = 1;
    } else {
        if (sigaction(SIGHUP, &sa, NULL) != 0) {
            return 0;
        }
    }
    return 1;
}

int kont_acpr_restore_sighup_handler(void) {
    if (!g_acpr_sighup_installed) {
        return 1;
    }
    int rc = sigaction(SIGHUP, &g_acpr_prev_sighup, NULL);
    g_acpr_sighup_installed = 0;
    return (rc == 0) ? 1 : 0;
}

uint64_t kont_acpr_poll_sighup_count(void) {
    sig_atomic_t c = g_acpr_sighup_count;
    return (c > 0) ? (uint64_t)c : 0ULL;
}

void kont_acpr_reset_sighup_count(void) {
    g_acpr_sighup_count = 0;
}

int kont_acpr_raise_sighup_self(void) {
    if (!g_acpr_sighup_installed) {
        if (!kont_acpr_install_sighup_handler()) {
            return 0;
        }
    }
    return (raise(SIGHUP) == 0) ? 1 : 0;
}
