/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors */
/* SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later */

/*
 * Plane-1 Single-Source Pure-C11 Contract for ADR-0134:
 *   EMMU Cloud-Native Observability, Per-Tenant Quota Backpressure &
 *   Async-Signal-Safe OS Signal Auto-Drain (`Runtime.emmu +observability-quota-drain`).
 *
 * Extreme Separation of Gerbil-Scheme and C Frameworks:
 *   - Pure C11 deterministic contract (policy_bits == 0).
 *   - Zero heap allocation, zero env-var reads, zero OpenSSL, zero threads.
 *   - Composes cleanly with `kont_emmu_graceful_drain_checkpoint.h` (ADR-0133).
 */

#ifndef KONT_EMMU_OBSERVABILITY_QUOTA_DRAIN_H
#define KONT_EMMU_OBSERVABILITY_QUOTA_DRAIN_H

#include <stdint.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Capability bitmask (5 orthogonal levers => KONT_OQD_CAPS_ALL = 31) */
#define KONT_OQD_CAP_SIGNAL_LATCH          (1u << 0)
#define KONT_OQD_CAP_PROBE_SPLIT           (1u << 1)
#define KONT_OQD_CAP_TENANT_QUOTA          (1u << 2)
#define KONT_OQD_CAP_PROMETHEUS_EXPOSITION (1u << 3)
#define KONT_OQD_CAP_AUTO_DRAIN_BRIDGE     (1u << 4)
#define KONT_OQD_CAPS_ALL                  (31u)

/* Drain lifecycle states matching ADR-0133 (0=ACTIVE, 1=DRAINING, 2=SEALED, 3=STOPPED) */
#define KONT_OQD_DRAIN_ACTIVE   (0u)
#define KONT_OQD_DRAIN_DRAINING (1u)
#define KONT_OQD_DRAIN_SEALED   (2u)
#define KONT_OQD_DRAIN_STOPPED  (3u)

/* Async-signal-safe OS stop-signal latch state */
typedef enum {
  KONT_OQD_SIG_ARMED   = 0u,
  KONT_OQD_SIG_SIGTERM = 1u,
  KONT_OQD_SIG_SIGINT  = 2u
} kont_oqd_signal_state_t;

/* Separated Liveness vs Readiness probe status */
typedef enum {
  KONT_OQD_PROBE_READY              = 0u,
  KONT_OQD_PROBE_NOT_READY_SIGNAL   = 1u,
  KONT_OQD_PROBE_NOT_READY_DRAINING = 2u,
  KONT_OQD_PROBE_NOT_READY_UNLOCKED = 3u,
  KONT_OQD_PROBE_NOT_READY_DEGRADED = 4u
} kont_oqd_probe_status_t;

/* Per-tenant quota & backpressure admission status */
typedef enum {
  KONT_OQD_QUOTA_ADMIT           = 0u,
  KONT_OQD_QUOTA_REJECT_TENANT   = 1u,
  KONT_OQD_QUOTA_REJECT_DRAINING = 2u,
  KONT_OQD_QUOTA_REJECT_SESSIONS = 3u,
  KONT_OQD_QUOTA_REJECT_BYTES    = 4u,
  KONT_OQD_QUOTA_REJECT_TOKENS   = 5u,
  KONT_OQD_QUOTA_REJECT_INVALID  = 6u
} kont_oqd_quota_status_t;

/* Probe evaluation input */
typedef struct {
  uint32_t process_alive;
  uint32_t signal_state;
  uint32_t drain_state;
  uint32_t writer_lock_held;
  uint32_t bank_conservation_ok;
} kont_oqd_probe_input_t;

/* Probe evaluation decision */
typedef struct {
  uint32_t liveness_ok;
  uint32_t liveness_http_status;
  uint32_t readiness_ok;
  uint32_t readiness_http_status;
  uint32_t probe_status;
  uint32_t should_trigger_auto_drain;
  uint32_t policy_bits;
} kont_oqd_probe_decision_t;

/* Per-tenant quota admission input */
typedef struct {
  uint32_t tenant_domain;
  uint32_t drain_state;
  uint32_t signal_state;
  uint32_t writer_lock_held;
  uint64_t cur_sessions;
  uint64_t req_sessions;
  uint64_t max_sessions;
  uint64_t cur_bytes;
  uint64_t req_bytes;
  uint64_t max_bytes;
  uint64_t cur_tokens;
  uint64_t req_tokens;
  uint64_t max_tokens;
} kont_oqd_quota_input_t;

/* Per-tenant quota admission decision */
typedef struct {
  uint32_t admitted;
  uint32_t status;
  uint32_t http_status;
  uint32_t retry_after_secs;
  uint64_t next_sessions;
  uint64_t next_bytes;
  uint64_t next_tokens;
  uint64_t remaining_sessions;
  uint64_t remaining_bytes;
  uint64_t remaining_tokens;
  uint32_t policy_bits;
} kont_oqd_quota_decision_t;

/* Per-tenant saturating quota release input */
typedef struct {
  uint64_t cur_sessions;
  uint64_t rel_sessions;
  uint64_t cur_bytes;
  uint64_t rel_bytes;
  uint64_t cur_tokens;
  uint64_t rel_tokens;
} kont_oqd_release_input_t;

/* Per-tenant saturating quota release decision */
typedef struct {
  uint64_t next_sessions;
  uint64_t next_bytes;
  uint64_t next_tokens;
  uint32_t underflow_clamped;
  uint32_t policy_bits;
} kont_oqd_release_decision_t;

/* Signal latch transition decision */
typedef struct {
  uint32_t next_state;
  uint32_t latched_now;
  uint32_t policy_bits;
} kont_oqd_signal_decision_t;

static inline uint32_t kont_oqd_caps(void) {
  return KONT_OQD_CAPS_ALL;
}

/* Overflow-safe check: returns 1 iff (cur + req > max), including u64 overflow */
static inline uint32_t kont_oqd_u64_add_exceeds(uint64_t cur, uint64_t req, uint64_t max_val) {
  if (req > max_val) {
    return 1u;
  }
  if (cur > (max_val - req)) {
    return 1u;
  }
  return 0u;
}

/*
 * 1. Separated Liveness vs Readiness Probe Contract:
 *    - Liveness (/v1/emmu/healthz): 200 OK whenever process_alive != 0,
 *      even during SIGTERM / DRAINING / SEALED so orchestrators never SIGKILL
 *      mid-checkpoint-drain.
 *    - Readiness (/v1/emmu/readyz): 200 OK iff process_alive != 0 AND
 *      signal_state == ARMED AND drain_state == ACTIVE AND
 *      writer_lock_held != 0 AND bank_conservation_ok != 0; otherwise 503.
 *    - should_trigger_auto_drain: 1 iff signal_state != ARMED AND
 *      drain_state == ACTIVE AND process_alive != 0.
 */
static inline void kont_oqd_evaluate_probes(
    const kont_oqd_probe_input_t *in,
    kont_oqd_probe_decision_t *out) {
  if (!out) {
    return;
  }
  out->liveness_ok = 0u;
  out->liveness_http_status = 503u;
  out->readiness_ok = 0u;
  out->readiness_http_status = 503u;
  out->probe_status = (uint32_t)KONT_OQD_PROBE_NOT_READY_DEGRADED;
  out->should_trigger_auto_drain = 0u;
  out->policy_bits = 0u;

  if (!in) {
    return;
  }

  if (in->process_alive != 0u) {
    out->liveness_ok = 1u;
    out->liveness_http_status = 200u;
  } else {
    out->liveness_ok = 0u;
    out->liveness_http_status = 503u;
    out->readiness_ok = 0u;
    out->readiness_http_status = 503u;
    out->probe_status = (uint32_t)KONT_OQD_PROBE_NOT_READY_DEGRADED;
    out->should_trigger_auto_drain = 0u;
    return;
  }

  if (in->signal_state != (uint32_t)KONT_OQD_SIG_ARMED) {
    out->readiness_ok = 0u;
    out->readiness_http_status = 503u;
    out->probe_status = (uint32_t)KONT_OQD_PROBE_NOT_READY_SIGNAL;
    out->should_trigger_auto_drain =
        (in->drain_state == KONT_OQD_DRAIN_ACTIVE) ? 1u : 0u;
    return;
  }

  if (in->drain_state != KONT_OQD_DRAIN_ACTIVE) {
    out->readiness_ok = 0u;
    out->readiness_http_status = 503u;
    out->probe_status = (uint32_t)KONT_OQD_PROBE_NOT_READY_DRAINING;
    return;
  }

  if (in->writer_lock_held == 0u) {
    out->readiness_ok = 0u;
    out->readiness_http_status = 503u;
    out->probe_status = (uint32_t)KONT_OQD_PROBE_NOT_READY_UNLOCKED;
    return;
  }

  if (in->bank_conservation_ok == 0u) {
    out->readiness_ok = 0u;
    out->readiness_http_status = 503u;
    out->probe_status = (uint32_t)KONT_OQD_PROBE_NOT_READY_DEGRADED;
    return;
  }

  out->readiness_ok = 1u;
  out->readiness_http_status = 200u;
  out->probe_status = (uint32_t)KONT_OQD_PROBE_READY;
  out->should_trigger_auto_drain = 0u;
}

/*
 * 2. Per-Tenant Silicon Quota & Backpressure Contract:
 *    - Fail-closed 403 on tenant_domain == 0.
 *    - Fail-closed 400 on zero ceilings or zero requested sessions.
 *    - Fail-closed 503 (Retry-After: 5) if draining, signal-stopped, or unlocked.
 *    - Fail-closed 429 (Retry-After >= 1) on overflow-safe session / byte / token breach,
 *      preserving current tenant usage unchanged.
 *    - 200 OK with exact updated usage and remaining headroom when within all limits.
 */
static inline void kont_oqd_admit_tenant_quota(
    const kont_oqd_quota_input_t *in,
    kont_oqd_quota_decision_t *out) {
  if (!out) {
    return;
  }
  out->admitted = 0u;
  out->status = (uint32_t)KONT_OQD_QUOTA_REJECT_INVALID;
  out->http_status = 400u;
  out->retry_after_secs = 0u;
  out->next_sessions = 0u;
  out->next_bytes = 0u;
  out->next_tokens = 0u;
  out->remaining_sessions = 0u;
  out->remaining_bytes = 0u;
  out->remaining_tokens = 0u;
  out->policy_bits = 0u;

  if (!in) {
    return;
  }

  out->next_sessions = in->cur_sessions;
  out->next_bytes = in->cur_bytes;
  out->next_tokens = in->cur_tokens;
  out->remaining_sessions = (in->cur_sessions <= in->max_sessions)
      ? (in->max_sessions - in->cur_sessions) : 0u;
  out->remaining_bytes = (in->cur_bytes <= in->max_bytes)
      ? (in->max_bytes - in->cur_bytes) : 0u;
  out->remaining_tokens = (in->cur_tokens <= in->max_tokens)
      ? (in->max_tokens - in->cur_tokens) : 0u;

  if (in->tenant_domain == 0u) {
    out->status = (uint32_t)KONT_OQD_QUOTA_REJECT_TENANT;
    out->http_status = 403u;
    return;
  }

  if (in->max_sessions == 0u || in->max_bytes == 0u || in->max_tokens == 0u ||
      in->req_sessions == 0u) {
    out->status = (uint32_t)KONT_OQD_QUOTA_REJECT_INVALID;
    out->http_status = 400u;
    return;
  }

  if (in->signal_state != (uint32_t)KONT_OQD_SIG_ARMED ||
      in->drain_state != KONT_OQD_DRAIN_ACTIVE ||
      in->writer_lock_held == 0u) {
    out->status = (uint32_t)KONT_OQD_QUOTA_REJECT_DRAINING;
    out->http_status = 503u;
    out->retry_after_secs = 5u;
    return;
  }

  if (kont_oqd_u64_add_exceeds(in->cur_sessions, in->req_sessions, in->max_sessions) != 0u) {
    out->status = (uint32_t)KONT_OQD_QUOTA_REJECT_SESSIONS;
    out->http_status = 429u;
    out->retry_after_secs = 2u;
    return;
  }

  if (kont_oqd_u64_add_exceeds(in->cur_bytes, in->req_bytes, in->max_bytes) != 0u) {
    out->status = (uint32_t)KONT_OQD_QUOTA_REJECT_BYTES;
    out->http_status = 429u;
    out->retry_after_secs = 3u;
    return;
  }

  if (kont_oqd_u64_add_exceeds(in->cur_tokens, in->req_tokens, in->max_tokens) != 0u) {
    out->status = (uint32_t)KONT_OQD_QUOTA_REJECT_TOKENS;
    out->http_status = 429u;
    out->retry_after_secs = 1u;
    return;
  }

  out->admitted = 1u;
  out->status = (uint32_t)KONT_OQD_QUOTA_ADMIT;
  out->http_status = 200u;
  out->retry_after_secs = 0u;
  out->next_sessions = in->cur_sessions + in->req_sessions;
  out->next_bytes = in->cur_bytes + in->req_bytes;
  out->next_tokens = in->cur_tokens + in->req_tokens;
  out->remaining_sessions = in->max_sessions - out->next_sessions;
  out->remaining_bytes = in->max_bytes - out->next_bytes;
  out->remaining_tokens = in->max_tokens - out->next_tokens;
}

/*
 * 3. Saturating Non-Underflowing Quota Release Contract:
 *    Guarantees next_sessions <= cur_sessions, next_bytes <= cur_bytes,
 *    next_tokens <= cur_tokens, and zero uint64_t wrap-around.
 */
static inline void kont_oqd_release_tenant_quota(
    const kont_oqd_release_input_t *in,
    kont_oqd_release_decision_t *out) {
  uint32_t clamped = 0u;
  if (!out) {
    return;
  }
  out->next_sessions = 0u;
  out->next_bytes = 0u;
  out->next_tokens = 0u;
  out->underflow_clamped = 0u;
  out->policy_bits = 0u;
  if (!in) {
    return;
  }

  if (in->rel_sessions > in->cur_sessions) {
    out->next_sessions = 0u;
    clamped = 1u;
  } else {
    out->next_sessions = in->cur_sessions - in->rel_sessions;
  }

  if (in->rel_bytes > in->cur_bytes) {
    out->next_bytes = 0u;
    clamped = 1u;
  } else {
    out->next_bytes = in->cur_bytes - in->rel_bytes;
  }

  if (in->rel_tokens > in->cur_tokens) {
    out->next_tokens = 0u;
    clamped = 1u;
  } else {
    out->next_tokens = in->cur_tokens - in->rel_tokens;
  }

  out->underflow_clamped = clamped;
}

/*
 * 4. Monotone Sticky OS Signal Stop-Latch Contract:
 *    - Once latched (SIGTERM or SIGINT), never reverts to ARMED via another signal.
 *    - Unknown signals (0 or > SIGINT) never spuriously latch.
 */
static inline void kont_oqd_classify_signal_latch(
    uint32_t current_state,
    uint32_t incoming_signal,
    kont_oqd_signal_decision_t *out) {
  if (!out) {
    return;
  }
  out->next_state = current_state;
  out->latched_now = 0u;
  out->policy_bits = 0u;

  if (current_state != (uint32_t)KONT_OQD_SIG_ARMED) {
    out->next_state = current_state;
    out->latched_now = 0u;
    return;
  }

  if (incoming_signal == (uint32_t)KONT_OQD_SIG_SIGTERM ||
      incoming_signal == (uint32_t)KONT_OQD_SIG_SIGINT) {
    out->next_state = incoming_signal;
    out->latched_now = 1u;
    return;
  }

  out->next_state = (uint32_t)KONT_OQD_SIG_ARMED;
  out->latched_now = 0u;
}

/* Substrate C ABI exports (implemented in substrate_observability_quota_drain.c) */
uint32_t kont_substrate_oqd_caps(void);
int32_t  kont_substrate_oqd_install_signal_handlers(void);
int32_t  kont_substrate_oqd_restore_signal_handlers(void);
uint32_t kont_substrate_oqd_poll_signal_state(void);
uint32_t kont_substrate_oqd_signal_count(void);
void     kont_substrate_oqd_reset_signal_latch(void);
int32_t  kont_substrate_oqd_raise_self_signal(uint32_t sig_kind);

uint32_t kont_substrate_oqd_evaluate_probes(
    uint32_t process_alive,
    uint32_t signal_state,
    uint32_t drain_state,
    uint32_t writer_lock_held,
    uint32_t bank_conservation_ok,
    uint32_t *out_liveness_http,
    uint32_t *out_readiness_http,
    uint32_t *out_probe_status,
    uint32_t *out_should_auto_drain);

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
    uint64_t *out_next_tokens);

uint32_t kont_substrate_oqd_release_tenant_quota(
    uint64_t cur_sessions,
    uint64_t rel_sessions,
    uint64_t cur_bytes,
    uint64_t rel_bytes,
    uint64_t cur_tokens,
    uint64_t rel_tokens,
    uint64_t *out_next_sessions,
    uint64_t *out_next_bytes,
    uint64_t *out_next_tokens);

#ifdef __cplusplus
}
#endif

#endif /* KONT_EMMU_OBSERVABILITY_QUOTA_DRAIN_H */
