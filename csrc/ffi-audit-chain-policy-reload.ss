;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Minimal POSIX Async-Signal-Safe SIGHUP Leaf FFI for ADR-0136 (slimmed in ADR-0156):
;;;   ONLY `sigaction(SIGHUP)` & `raise(SIGHUP)` — ZERO custom C shims, ZERO pure math.

(import :tao3k/kontinuum/csrc/ffi-syntax)

(define-c-ffi "tao3k/kontinuum/csrc/ffi-audit-chain-policy-reload#"
  (headers "kont_emmu_audit_chain_policy_reload.h" "<stdint.h>")
  (fns
    (c-kont-acpr-install-sighup     () int32 "kont_acpr_install_sighup_handler")
    (c-kont-acpr-restore-sighup     () int32 "kont_acpr_restore_sighup_handler")
    (c-kont-acpr-poll-sighup-count  () unsigned-int64 "kont_acpr_poll_sighup_count")
    (c-kont-acpr-reset-sighup-count () void "kont_acpr_reset_sighup_count")
    (c-kont-acpr-raise-sighup-self  () int32 "kont_acpr_raise_sighup_self")))
