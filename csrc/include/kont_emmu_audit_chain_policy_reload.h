/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Minimal POSIX Async-Signal-Safe SIGHUP Leaf Header for ADR-0136
 * (slimmed in ADR-0156):
 *   ONLY `sigaction(SIGHUP)` writing `volatile sig_atomic_t` + `raise(SIGHUP)`.
 *
 * ALL SHA-256 hash chaining, chain verification, atomic `.1` log rotation
 * planning, policy hot-reload validation, and SIGHUP delta classification
 * execute in 100% pure Gerbil-Scheme (`runtime/emmu/audit-chain-policy-reload.ss`)
 * using Gerbil stdlib `:std/crypto/digest` and `:std/encoding/hex`.
 */

#ifndef KONT_EMMU_AUDIT_CHAIN_POLICY_RELOAD_H
#define KONT_EMMU_AUDIT_CHAIN_POLICY_RELOAD_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

int      kont_acpr_install_sighup_handler(void);
int      kont_acpr_restore_sighup_handler(void);
uint64_t kont_acpr_poll_sighup_count(void);
void     kont_acpr_reset_sighup_count(void);
int      kont_acpr_raise_sighup_self(void);

#ifdef __cplusplus
}
#endif

#endif /* KONT_EMMU_AUDIT_CHAIN_POLICY_RELOAD_H */
