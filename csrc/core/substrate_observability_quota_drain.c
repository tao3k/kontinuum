/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors */
/* SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later */

/*
 * Plane-1 Real POSIX Async-Signal-Safe OS Signal Actuator & Pure-C11
 * Observability / Quota Substrate for ADR-0134.
 *
 * Uses strictly POSIX async-signal-safe `volatile sig_atomic_t` inside the
 * `sigaction` handler (zero heap, zero locks, zero stdio, zero env-var reads,
 * zero OpenSSL).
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

/* 100% POSIX async-signal-safe handler: ONLY touches volatile sig_atomic_t */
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

uint32_t kont_substrate_oqd_caps(void) {
  return kont_oqd_caps();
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

uint32_t kont_substrate_oqd_evaluate_probes(
    uint32_t process_alive,
    uint32_t signal_state,
    uint32_t drain_state,
    uint32_t writer_lock_held,
    uint32_t bank_conservation_ok,
    uint32_t *out_liveness_http,
    uint32_t *out_readiness_http,
    uint32_t *out_probe_status,
    uint32_t *out_should_auto_drain) {
  kont_oqd_probe_input_t in;
  kont_oqd_probe_decision_t dec;
  in.process_alive = process_alive;
  in.signal_state = signal_state;
  in.drain_state = drain_state;
  in.writer_lock_held = writer_lock_held;
  in.bank_conservation_ok = bank_conservation_ok;

  kont_oqd_evaluate_probes(&in, &dec);

  if (out_liveness_http) {
    *out_liveness_http = dec.liveness_http_status;
  }
  if (out_readiness_http) {
    *out_readiness_http = dec.readiness_http_status;
  }
  if (out_probe_status) {
    *out_probe_status = dec.probe_status;
  }
  if (out_should_auto_drain) {
    *out_should_auto_drain = dec.should_trigger_auto_drain;
  }
  return dec.readiness_ok;
}

uint32_t kont_substrate_oqd_admit_tenant_quota(
    uint32_t tenant_domain,
    uint32_t drain_state,
    uint32_t signal_state,
    uint32_t writer_lock_held,
    uint64_t cur_sessions,
    uint64_t req_sessions,
    uint64_t max_sessions,
    uint64_t cur_bytes,
    uint64_t req_bytes,
    uint64_t max_bytes,
    uint64_t cur_tokens,
    uint64_t req_tokens,
    uint64_t max_tokens,
    uint32_t *out_status,
    uint32_t *out_http_status,
    uint32_t *out_retry_after_secs,
    uint64_t *out_next_sessions,
    uint64_t *out_next_bytes,
    uint64_t *out_next_tokens) {
  kont_oqd_quota_input_t in;
  kont_oqd_quota_decision_t dec;
  in.tenant_domain = tenant_domain;
  in.drain_state = drain_state;
  in.signal_state = signal_state;
  in.writer_lock_held = writer_lock_held;
  in.cur_sessions = cur_sessions;
  in.req_sessions = req_sessions;
  in.max_sessions = max_sessions;
  in.cur_bytes = cur_bytes;
  in.req_bytes = req_bytes;
  in.max_bytes = max_bytes;
  in.cur_tokens = cur_tokens;
  in.req_tokens = req_tokens;
  in.max_tokens = max_tokens;

  kont_oqd_admit_tenant_quota(&in, &dec);

  if (out_status) {
    *out_status = dec.status;
  }
  if (out_http_status) {
    *out_http_status = dec.http_status;
  }
  if (out_retry_after_secs) {
    *out_retry_after_secs = dec.retry_after_secs;
  }
  if (out_next_sessions) {
    *out_next_sessions = dec.next_sessions;
  }
  if (out_next_bytes) {
    *out_next_bytes = dec.next_bytes;
  }
  if (out_next_tokens) {
    *out_next_tokens = dec.next_tokens;
  }
  return dec.admitted;
}

uint32_t kont_substrate_oqd_release_tenant_quota(
    uint64_t cur_sessions,
    uint64_t rel_sessions,
    uint64_t cur_bytes,
    uint64_t rel_bytes,
    uint64_t cur_tokens,
    uint64_t rel_tokens,
    uint64_t *out_next_sessions,
    uint64_t *out_next_bytes,
    uint64_t *out_next_tokens) {
  kont_oqd_release_input_t in;
  kont_oqd_release_decision_t dec;
  in.cur_sessions = cur_sessions;
  in.rel_sessions = rel_sessions;
  in.cur_bytes = cur_bytes;
  in.rel_bytes = rel_bytes;
  in.cur_tokens = cur_tokens;
  in.rel_tokens = rel_tokens;

  kont_oqd_release_tenant_quota(&in, &dec);

  if (out_next_sessions) {
    *out_next_sessions = dec.next_sessions;
  }
  if (out_next_bytes) {
    *out_next_bytes = dec.next_bytes;
  }
  if (out_next_tokens) {
    *out_next_tokens = dec.next_tokens;
  }
  return dec.underflow_clamped;
}
