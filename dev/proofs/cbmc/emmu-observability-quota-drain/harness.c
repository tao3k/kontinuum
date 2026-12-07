/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors */
/* SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later */

/*
 * Gate-1 CBMC Bounded Model Checking + 10 Red-Team Mutant Harness for ADR-0134:
 *   EMMU Cloud-Native Observability, Per-Tenant Quota Backpressure &
 *   Async-Signal-Safe OS Signal Auto-Drain
 *   (`csrc/include/kont_emmu_observability_quota_drain.h`).
 *
 * CBMC_MUTANTS: MUTANT_DROP_LIVENESS_DURING_DRAIN MUTANT_KEEP_READINESS_ON_SIGTERM MUTANT_KEEP_READINESS_UNLOCKED MUTANT_KEEP_READINESS_BANK_DEGRADED MUTANT_ALLOW_ZERO_TENANT_QUOTA MUTANT_ALLOW_U64_WRAP_QUOTA MUTANT_RETURN_OK_ON_SESSION_BREACH MUTANT_ALLOW_RELEASE_UNDERFLOW MUTANT_CLEAR_STICKY_SIGNAL_LATCH MUTANT_LEAK_NONZERO_POLICY_BITS
 */

#include <assert.h>
#include <stdint.h>

#include "kont_emmu_observability_quota_drain.h"

extern uint32_t nondet_u32(void);
extern uint64_t nondet_u64(void);

static void check_probes(void) {
  kont_oqd_probe_input_t in;
  kont_oqd_probe_decision_t dec;

  in.process_alive        = nondet_u32() % 2u;
  in.signal_state         = nondet_u32() % 3u;
  in.drain_state          = nondet_u32() % 4u;
  in.writer_lock_held     = nondet_u32() % 2u;
  in.bank_conservation_ok = nondet_u32() % 2u;

  kont_oqd_evaluate_probes(&in, &dec);

#ifdef MUTANT_DROP_LIVENESS_DURING_DRAIN
  if (in.process_alive && in.drain_state == KONT_OQD_DRAIN_DRAINING) {
    dec.liveness_ok = 0u;
    dec.liveness_http_status = 503u;
  }
#endif
#ifdef MUTANT_KEEP_READINESS_ON_SIGTERM
  if (in.process_alive && in.signal_state == (uint32_t)KONT_OQD_SIG_SIGTERM) {
    dec.readiness_ok = 1u;
    dec.readiness_http_status = 200u;
  }
#endif
#ifdef MUTANT_KEEP_READINESS_UNLOCKED
  if (in.process_alive && in.writer_lock_held == 0u) {
    dec.readiness_ok = 1u;
    dec.readiness_http_status = 200u;
  }
#endif
#ifdef MUTANT_KEEP_READINESS_BANK_DEGRADED
  if (in.process_alive && in.bank_conservation_ok == 0u) {
    dec.readiness_ok = 1u;
    dec.readiness_http_status = 200u;
  }
#endif
#ifdef MUTANT_LEAK_NONZERO_POLICY_BITS
  dec.policy_bits = 1u;
#endif

  assert(dec.policy_bits == 0u);
  if (in.process_alive == 0u) {
    assert(dec.liveness_ok == 0u);
    assert(dec.liveness_http_status == 503u);
    assert(dec.readiness_ok == 0u);
    assert(dec.readiness_http_status == 503u);
    assert(dec.should_trigger_auto_drain == 0u);
  } else {
    assert(dec.liveness_ok == 1u);
    assert(dec.liveness_http_status == 200u);

    if (in.signal_state != (uint32_t)KONT_OQD_SIG_ARMED) {
      assert(dec.readiness_ok == 0u);
      assert(dec.readiness_http_status == 503u);
      assert(dec.probe_status == (uint32_t)KONT_OQD_PROBE_NOT_READY_SIGNAL);
      assert(dec.should_trigger_auto_drain ==
             ((in.drain_state == KONT_OQD_DRAIN_ACTIVE) ? 1u : 0u));
    } else if (in.drain_state != KONT_OQD_DRAIN_ACTIVE) {
      assert(dec.readiness_ok == 0u);
      assert(dec.readiness_http_status == 503u);
      assert(dec.probe_status == (uint32_t)KONT_OQD_PROBE_NOT_READY_DRAINING);
      assert(dec.should_trigger_auto_drain == 0u);
    } else if (in.writer_lock_held == 0u) {
      assert(dec.readiness_ok == 0u);
      assert(dec.readiness_http_status == 503u);
      assert(dec.probe_status == (uint32_t)KONT_OQD_PROBE_NOT_READY_UNLOCKED);
    } else if (in.bank_conservation_ok == 0u) {
      assert(dec.readiness_ok == 0u);
      assert(dec.readiness_http_status == 503u);
      assert(dec.probe_status == (uint32_t)KONT_OQD_PROBE_NOT_READY_DEGRADED);
    } else {
      assert(dec.readiness_ok == 1u);
      assert(dec.readiness_http_status == 200u);
      assert(dec.probe_status == (uint32_t)KONT_OQD_PROBE_READY);
    }
  }
}

static void check_quota_admit(void) {
  kont_oqd_quota_input_t in;
  kont_oqd_quota_decision_t dec;

  in.tenant_domain    = nondet_u32();
  in.drain_state      = nondet_u32() % 4u;
  in.signal_state     = nondet_u32() % 3u;
  in.writer_lock_held = nondet_u32() % 2u;
  in.cur_sessions     = nondet_u64();
  in.req_sessions     = nondet_u64();
  in.max_sessions     = nondet_u64();
  in.cur_bytes        = nondet_u64();
  in.req_bytes        = nondet_u64();
  in.max_bytes        = nondet_u64();
  in.cur_tokens       = nondet_u64();
  in.req_tokens       = nondet_u64();
  in.max_tokens       = nondet_u64();

  kont_oqd_admit_tenant_quota(&in, &dec);

#ifdef MUTANT_ALLOW_ZERO_TENANT_QUOTA
  if (in.tenant_domain == 0u) {
    dec.admitted = 1u;
    dec.http_status = 200u;
  }
#endif
#ifdef MUTANT_ALLOW_U64_WRAP_QUOTA
  if (in.tenant_domain != 0u && in.max_sessions != 0u && in.max_bytes != 0u &&
      in.max_tokens != 0u && in.req_sessions != 0u &&
      in.signal_state == 0u && in.drain_state == 0u && in.writer_lock_held == 1u &&
      (in.cur_bytes + in.req_bytes) <= in.max_bytes &&
      kont_oqd_u64_add_exceeds(in.cur_bytes, in.req_bytes, in.max_bytes) != 0u) {
    dec.admitted = 1u;
    dec.http_status = 200u;
  }
#endif
#ifdef MUTANT_RETURN_OK_ON_SESSION_BREACH
  if (dec.status == (uint32_t)KONT_OQD_QUOTA_REJECT_SESSIONS) {
    dec.http_status = 200u;
  }
#endif

  assert(dec.policy_bits == 0u);

  if (in.tenant_domain == 0u) {
    assert(dec.admitted == 0u);
    assert(dec.http_status == 403u);
    return;
  }
  if (in.max_sessions == 0u || in.max_bytes == 0u || in.max_tokens == 0u ||
      in.req_sessions == 0u) {
    assert(dec.admitted == 0u);
    assert(dec.http_status == 400u);
    return;
  }
  if (in.signal_state != (uint32_t)KONT_OQD_SIG_ARMED ||
      in.drain_state != KONT_OQD_DRAIN_ACTIVE ||
      in.writer_lock_held == 0u) {
    assert(dec.admitted == 0u);
    assert(dec.http_status == 503u);
    assert(dec.retry_after_secs > 0u);
    return;
  }

  uint32_t ov_s = kont_oqd_u64_add_exceeds(in.cur_sessions, in.req_sessions, in.max_sessions);
  uint32_t ov_b = kont_oqd_u64_add_exceeds(in.cur_bytes, in.req_bytes, in.max_bytes);
  uint32_t ov_t = kont_oqd_u64_add_exceeds(in.cur_tokens, in.req_tokens, in.max_tokens);

  if (ov_s || ov_b || ov_t) {
    assert(dec.admitted == 0u);
    assert(dec.http_status == 429u);
    assert(dec.retry_after_secs >= 1u);
    assert(dec.next_sessions == in.cur_sessions);
    assert(dec.next_bytes == in.cur_bytes);
    assert(dec.next_tokens == in.cur_tokens);
  } else {
    assert(dec.admitted == 1u);
    assert(dec.http_status == 200u);
    assert(dec.next_sessions >= in.cur_sessions);
    assert(dec.next_bytes >= in.cur_bytes);
    assert(dec.next_tokens >= in.cur_tokens);
    assert(dec.next_sessions <= in.max_sessions);
    assert(dec.next_bytes <= in.max_bytes);
    assert(dec.next_tokens <= in.max_tokens);
    assert(dec.next_sessions + dec.remaining_sessions == in.max_sessions);
    assert(dec.next_bytes + dec.remaining_bytes == in.max_bytes);
    assert(dec.next_tokens + dec.remaining_tokens == in.max_tokens);
  }
}

static void check_quota_release_and_signal(void) {
  kont_oqd_release_input_t rin;
  kont_oqd_release_decision_t rdec;

  rin.cur_sessions = nondet_u64();
  rin.rel_sessions = nondet_u64();
  rin.cur_bytes    = nondet_u64();
  rin.rel_bytes    = nondet_u64();
  rin.cur_tokens   = nondet_u64();
  rin.rel_tokens   = nondet_u64();

  kont_oqd_release_tenant_quota(&rin, &rdec);

#ifdef MUTANT_ALLOW_RELEASE_UNDERFLOW
  if (rin.rel_sessions > rin.cur_sessions) {
    rdec.next_sessions = rin.cur_sessions - rin.rel_sessions;
  }
#endif

  assert(rdec.policy_bits == 0u);
  assert(rdec.next_sessions <= rin.cur_sessions);
  assert(rdec.next_bytes <= rin.cur_bytes);
  assert(rdec.next_tokens <= rin.cur_tokens);

  uint32_t cur_sig = nondet_u32() % 3u;
  uint32_t inc_sig = nondet_u32() % 5u;
  kont_oqd_signal_decision_t sdec;
  kont_oqd_classify_signal_latch(cur_sig, inc_sig, &sdec);

#ifdef MUTANT_CLEAR_STICKY_SIGNAL_LATCH
  if (cur_sig != (uint32_t)KONT_OQD_SIG_ARMED && inc_sig == cur_sig) {
    sdec.next_state = (uint32_t)KONT_OQD_SIG_ARMED;
  }
#endif

  assert(sdec.policy_bits == 0u);
  if (cur_sig != (uint32_t)KONT_OQD_SIG_ARMED) {
    assert(sdec.next_state == cur_sig);
    assert(sdec.latched_now == 0u);
  } else if (inc_sig == (uint32_t)KONT_OQD_SIG_SIGTERM ||
             inc_sig == (uint32_t)KONT_OQD_SIG_SIGINT) {
    assert(sdec.next_state == inc_sig);
    assert(sdec.latched_now == 1u);
  } else {
    assert(sdec.next_state == (uint32_t)KONT_OQD_SIG_ARMED);
    assert(sdec.latched_now == 0u);
  }
}

int main(void) {
  assert(kont_oqd_caps() == 31u);
  check_probes();
  check_quota_admit();
  check_quota_release_and_signal();
  return 0;
}
