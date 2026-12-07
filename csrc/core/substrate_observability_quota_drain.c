/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors */
/* SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later */

/*
 * Minimal POSIX Async-Signal-Safe Signal Leaf for ADR-0134 (slimmed in ADR-0156):
 *   ONLY `sigaction(SIGTERM/SIGINT)` writing `volatile sig_atomic_t` + `raise()`.
 *
 * Zero heap, zero locks, zero stdio, zero env-var reads, zero OpenSSL, zero pure math.
 */

#define _POSIX_C_SOURCE 200809L

#include <signal.h>
#include <stdint.h>
#include <string.h>

#include "kont_emmu_observability_quota_drain.h"

static volatile sig_atomic_t g_oqd_stop_signal = 0;
static volatile sig_atomic_t g_oqd_signal_count = 0;
static int g_oqd_handlers_installed = 0;
static struct sigaction g_oqd_prev_sigterm;
static struct sigaction g_oqd_prev_sigint;

static void kont_oqd_signal_handler(int signo) {
  uint32_t incoming = (uint32_t)KONT_OQD_SIG_ARMED;
  if (signo == SIGTERM) {
    incoming = (uint32_t)KONT_OQD_SIG_SIGTERM;
  } else if (signo == SIGINT) {
    incoming = (uint32_t)KONT_OQD_SIG_SIGINT;
  }
  if (incoming != (uint32_t)KONT_OQD_SIG_ARMED) {
    if (g_oqd_stop_signal == 0) {
      g_oqd_stop_signal = (sig_atomic_t)incoming;
    }
    if (g_oqd_signal_count < 1000000) {
      g_oqd_signal_count = g_oqd_signal_count + 1;
    }
  }
}

int32_t kont_substrate_oqd_install_signal_handlers(void) {
  struct sigaction sa;
  if (g_oqd_handlers_installed != 0) {
    return 0;
  }
  memset(&sa, 0, sizeof(sa));
  sa.sa_handler = kont_oqd_signal_handler;
  sigemptyset(&sa.sa_mask);
  sa.sa_flags = SA_RESTART;

  if (sigaction(SIGTERM, &sa, &g_oqd_prev_sigterm) != 0) {
    return -1;
  }
  if (sigaction(SIGINT, &sa, &g_oqd_prev_sigint) != 0) {
    (void)sigaction(SIGTERM, &g_oqd_prev_sigterm, NULL);
    return -2;
  }
  g_oqd_handlers_installed = 1;
  return 0;
}

int32_t kont_substrate_oqd_restore_signal_handlers(void) {
  if (g_oqd_handlers_installed == 0) {
    return 0;
  }
  (void)sigaction(SIGTERM, &g_oqd_prev_sigterm, NULL);
  (void)sigaction(SIGINT, &g_oqd_prev_sigint, NULL);
  g_oqd_handlers_installed = 0;
  return 0;
}

uint32_t kont_substrate_oqd_poll_signal_state(void) {
  sig_atomic_t s = g_oqd_stop_signal;
  if (s == (sig_atomic_t)KONT_OQD_SIG_SIGTERM) {
    return (uint32_t)KONT_OQD_SIG_SIGTERM;
  }
  if (s == (sig_atomic_t)KONT_OQD_SIG_SIGINT) {
    return (uint32_t)KONT_OQD_SIG_SIGINT;
  }
  return (uint32_t)KONT_OQD_SIG_ARMED;
}

uint32_t kont_substrate_oqd_signal_count(void) {
  sig_atomic_t c = g_oqd_signal_count;
  return (c > 0) ? (uint32_t)c : 0u;
}

void kont_substrate_oqd_reset_signal_latch(void) {
  g_oqd_stop_signal = 0;
  g_oqd_signal_count = 0;
}

int32_t kont_substrate_oqd_raise_self_signal(uint32_t sig_kind) {
  int signo = 0;
  if (sig_kind == (uint32_t)KONT_OQD_SIG_SIGTERM) {
    signo = SIGTERM;
  } else if (sig_kind == (uint32_t)KONT_OQD_SIG_SIGINT) {
    signo = SIGINT;
  } else {
    return -1;
  }
  if (g_oqd_handlers_installed == 0) {
    int32_t rc = kont_substrate_oqd_install_signal_handlers();
    if (rc != 0) {
      return rc;
    }
  }
  if (raise(signo) != 0) {
    return -3;
  }
  return 0;
}
