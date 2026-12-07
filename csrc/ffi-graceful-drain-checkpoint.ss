;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Minimal POSIX Kernel Syscall Leaf FFI for ADR-0133 (slimmed in ADR-0156):
;;;   ONLY `open`/`flock`/`close`/`getpid` — ZERO custom C shims, ZERO pure math.

(import :tao3k/kontinuum/csrc/ffi-syntax)

(define-c-ffi "tao3k/kontinuum/csrc/ffi-graceful-drain-checkpoint#"
  (headers "kont_emmu_graceful_drain_checkpoint.h" "<stdint.h>")
  (fns
    (c-kont-gdc-try-acquire-lock (UTF-8-string) int32 "kont_substrate_gdc_try_acquire_lock")
    (c-kont-gdc-release-lock     (int32) int32 "kont_substrate_gdc_release_lock")
    (c-kont-gdc-current-pid      () unsigned-int32 "kont_substrate_gdc_current_pid")))
