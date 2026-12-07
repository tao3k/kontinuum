;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Dedicated Minimal Domain FFI for ADR-0133:
;;;   Single-Writer Kernel-Locked Graceful Drain & Live Checkpoint Handoff
;;;   Engine (`csrc/ffi-graceful-drain-checkpoint.ss`, isolated per Lever E).

(import :tao3k/kontinuum/csrc/ffi-syntax)

(define-c-ffi "tao3k/kontinuum/csrc/ffi-graceful-drain-checkpoint#"
  (headers "kont_emmu_graceful_drain_checkpoint.h" "<stdint.h>")
  (decls
    "static int kont_gdc_seal_ticket_shim(uint32_t spid, uint32_t sstate, uint64_t sepoch, uint64_t tmin, uint32_t sealed_n, uint32_t quar_n, uint32_t rem_slots, uint32_t rem_handles, uint32_t rem_inflight, uint64_t dir_dig, uint64_t mroot, ___SCMOBJ out8) { if ((size_t)___U8VECTORSIZE(out8) < 65u) return -1; return kont_substrate_gdc_seal_handoff_ticket(spid, sstate, sepoch, tmin, sealed_n, quar_n, rem_slots, rem_handles, rem_inflight, dir_dig, mroot, ___CAST(char*, ___BODY_AS(out8, ___tU8VECTOR))); }")
  (fns
    (c-kont-gdc-caps                 () unsigned-int32 "kont_substrate_gdc_caps")
    (c-kont-gdc-try-acquire-lock     (UTF-8-string) int32 "kont_substrate_gdc_try_acquire_lock")
    (c-kont-gdc-release-lock         (int32) int32 "kont_substrate_gdc_release_lock")
    (c-kont-gdc-current-pid          () unsigned-int32 "kont_substrate_gdc_current_pid")
    (c-kont-gdc-directory-digest     (UTF-8-string) unsigned-int64 "kont_substrate_gdc_directory_digest")
    (c-kont-gdc-seal-ticket          (unsigned-int32 unsigned-int32 unsigned-int64 unsigned-int64 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int64 unsigned-int64 scheme-object) int32 "kont_gdc_seal_ticket_shim")
    (c-kont-gdc-verify-ticket        (unsigned-int32 unsigned-int32 unsigned-int64 unsigned-int64 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int64 unsigned-int64 UTF-8-string unsigned-int32 unsigned-int64 unsigned-int64 unsigned-int32) unsigned-int32 "kont_substrate_gdc_verify_handoff_ticket")
    (c-kont-gdc-admit-request        (unsigned-int32 unsigned-int32 unsigned-int64 unsigned-int32 unsigned-int64) unsigned-int32 "kont_substrate_gdc_admit_request")
    (c-kont-gdc-step-drain-fsm       (unsigned-int32 unsigned-int32 unsigned-int64 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32) unsigned-int32 "kont_substrate_gdc_step_drain_fsm")
    (c-kont-gdc-allow-fenced-write   (unsigned-int32 unsigned-int64 unsigned-int64) unsigned-int32 "kont_substrate_gdc_allow_fenced_write")))
