;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Dedicated Minimal Domain FFI for ADR-0145:
;;;   EMMU Distributed json-proto Multi-Session Batch Quorum Evacuation,
;;;   Post-Partition Split-Brain Reconciliation & Live SSE Stream Transparent Re-Attach
;;;   (isolated per Lever E).

(import :tao3k/kontinuum/csrc/ffi-syntax)

(define-c-ffi "tao3k/kontinuum/csrc/ffi-federated-quorum-reconciler#"
  (headers "kont_emmu_federated_quorum_reconciler.h" "<stdint.h>" "<string.h>")
  (decls
    "static int kont_fqr_seal_shim(uint32_t td, char *sid, char *dst, uint32_t term, uint32_t epoch, uint32_t ack_seq, ___SCMOBJ out_u8) { if (!sid || !dst || ___U8VECTORSIZE(out_u8) < 65) return 0; return kont_fqr_compute_reattach_seal(td, sid, strlen(sid), dst, strlen(dst), term, epoch, ack_seq, ___CAST(char*, ___BODY_AS(out_u8, ___tU8VECTOR))); }"
    "static int kont_fqr_verify_shim(uint32_t td, char *sid, char *dst, uint32_t term, uint32_t epoch, uint32_t ack_seq, char *cand) { if (!sid || !dst || !cand) return 0; return kont_fqr_verify_reattach_seal(td, sid, strlen(sid), dst, strlen(dst), term, epoch, ack_seq, cand, strlen(cand)); }")
  (fns
    (c-kont-fqr-capabilities-mask () unsigned-int32 "kont_fqr_capabilities_mask")
    (c-kont-fqr-plan-batch-evac-packed (unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32) int64 "kont_fqr_plan_batch_evac_packed")
    (c-kont-fqr-reconcile-split-brain-packed (unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32) int64 "kont_fqr_reconcile_split_brain_packed")
    (c-kont-fqr-validate-stream-reattach-packed (unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32) int64 "kont_fqr_validate_stream_reattach_packed")
    (c-kont-fqr-compute-reattach-seal (unsigned-int32 char-string char-string unsigned-int32 unsigned-int32 unsigned-int32 scheme-object) int32 "kont_fqr_seal_shim")
    (c-kont-fqr-verify-reattach-seal (unsigned-int32 char-string char-string unsigned-int32 unsigned-int32 unsigned-int32 char-string) int32 "kont_fqr_verify_shim")))
