;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Dedicated Minimal Domain FFI for ADR-0143:
;;;   EMMU Distributed json-proto Cluster Quorum Lease Arbitration,
;;;   Per-Node Circuit Breaker & Idempotent Two-Phase Handoff Orchestration
;;;   (isolated per Lever E).

(import :tao3k/kontinuum/csrc/ffi-syntax)

(define-c-ffi "tao3k/kontinuum/csrc/ffi-cluster-quorum-failover#"
  (headers "kont_emmu_cluster_quorum_failover.h" "<stdint.h>")
  (decls
    "static int kont_cqf_seal_shim(uint64_t td, uint64_t sh, uint64_t src_h, uint64_t dst_h, uint64_t term, uint64_t dhi, uint64_t dlo, uint32_t act, ___SCMOBJ out_u8) { size_t n = (size_t)___U8VECTORSIZE(out_u8); return kont_cqf_compute_tx_seal(td, sh, src_h, dst_h, term, dhi, dlo, act, ___CAST(char*, ___BODY_AS(out_u8, ___tU8VECTOR)), n); }"
    "static int kont_cqf_verify_shim(uint64_t td, uint64_t sh, uint64_t src_h, uint64_t dst_h, uint64_t term, uint64_t dhi, uint64_t dlo, uint32_t act, char *cand) { return kont_cqf_verify_tx_seal(td, sh, src_h, dst_h, term, dhi, dlo, act, cand); }")
  (fns
    (c-kont-cqf-capabilities-mask   () unsigned-int32 "kont_cqf_capabilities_mask")
    (c-kont-cqf-quorum-lease-packed (unsigned-int64 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int64 unsigned-int64 unsigned-int64 unsigned-int64 unsigned-int64) int64 "kont_cqf_quorum_lease_packed")
    (c-kont-cqf-circuit-breaker-packed (unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int64 unsigned-int64 unsigned-int64 unsigned-int32 unsigned-int32) int64 "kont_cqf_circuit_breaker_packed")
    (c-kont-cqf-tx-phase-packed     (unsigned-int64 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int64 unsigned-int64 unsigned-int64 unsigned-int64 unsigned-int64 unsigned-int64) int64 "kont_cqf_tx_phase_packed")
    (c-kont-cqf-compute-tx-seal     (unsigned-int64 unsigned-int64 unsigned-int64 unsigned-int64 unsigned-int64 unsigned-int64 unsigned-int64 unsigned-int32 scheme-object) int32 "kont_cqf_seal_shim")
    (c-kont-cqf-verify-tx-seal      (unsigned-int64 unsigned-int64 unsigned-int64 unsigned-int64 unsigned-int64 unsigned-int64 unsigned-int64 unsigned-int32 char-string) int32 "kont_cqf_verify_shim")))
