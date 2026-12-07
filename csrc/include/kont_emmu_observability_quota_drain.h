/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors */
/* SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later */

/*
 * Minimal POSIX Async-Signal-Safe Kernel Leaf Header for ADR-0134
 * (slimmed in ADR-0156):
 *   ONLY `sigaction(SIGTERM/SIGINT)` + `volatile sig_atomic_t` latch + `raise()`.
 *
 * ALL pure control-plane logic (Liveness/Readiness probe split, overflow-safe
 * per-tenant quota admission & saturating release, Prometheus exposition)
 * executes in 100% pure Gerbil-Scheme (`runtime/emmu/observability-quota-drain.ss`).
 */

#ifndef KONT_EMMU_OBSERVABILITY_QUOTA_DRAIN_H
#define KONT_EMMU_OBSERVABILITY_QUOTA_DRAIN_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
  KONT_OQD_SIG_ARMED   = 0u,
  KONT_OQD_SIG_SIGTERM = 1u,
  KONT_OQD_SIG_SIGINT  = 2u
} kont_oqd_signal_state_t;

int32_t  kont_substrate_oqd_install_signal_handlers(void);
int32_t  kont_substrate_oqd_restore_signal_handlers(void);
uint32_t kont_substrate_oqd_poll_signal_state(void);
uint32_t kont_substrate_oqd_signal_count(void);
void     kont_substrate_oqd_reset_signal_latch(void);
int32_t  kont_substrate_oqd_raise_self_signal(uint32_t sig_kind);

#ifdef __cplusplus
}
#endif

#endif /* KONT_EMMU_OBSERVABILITY_QUOTA_DRAIN_H */
