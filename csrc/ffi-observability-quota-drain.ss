;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Minimal POSIX Async-Signal-Safe Leaf FFI for ADR-0134 (slimmed in ADR-0156):
;;;   ONLY `sigaction(SIGTERM/SIGINT)` & `raise()` — ZERO custom C shims, ZERO pure math.

(import :tao3k/kontinuum/csrc/ffi-syntax)

(define-c-ffi "tao3k/kontinuum/csrc/ffi-observability-quota-drain#"
  (headers "kont_emmu_observability_quota_drain.h" "<stdint.h>")
  (fns
    (c-kont-oqd-install-signal-handlers () int32 "kont_substrate_oqd_install_signal_handlers")
    (c-kont-oqd-restore-signal-handlers () int32 "kont_substrate_oqd_restore_signal_handlers")
    (c-kont-oqd-poll-signal-state       () unsigned-int32 "kont_substrate_oqd_poll_signal_state")
    (c-kont-oqd-signal-count            () unsigned-int32 "kont_substrate_oqd_signal_count")
    (c-kont-oqd-reset-signal-latch      () void "kont_substrate_oqd_reset_signal_latch")
    (c-kont-oqd-raise-self-signal       (unsigned-int32) int32 "kont_substrate_oqd_raise_self_signal")))
