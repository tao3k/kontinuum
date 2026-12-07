;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Dedicated Minimal Domain FFI for ADR-0148:
;;;   Table-Driven Distributed EMMU Control-Plane Route Manifest Convergence,
;;;   Merkle Prefix-Affinity Topology Rebalance & SLA-Prioritized Multi-Tenant
;;;   Evacuation (isolated per Lever E).

(import :tao3k/kontinuum/csrc/ffi-syntax)

(define-c-ffi "tao3k/kontinuum/csrc/ffi-topology-governor#"
  (headers "kont_emmu_topology_governor.h" "<stdint.h>" "<string.h>")
  (decls
    "static int kont_etg_seal_shim(uint32_t td, uint32_t epoch, uint32_t max_l, uint32_t min_l, uint32_t elig, char *cid, ___SCMOBJ out_u8) { if (!cid || ___U8VECTORSIZE(out_u8) < 65) return -1; return kont_etg_compute_topology_seal(td, epoch, max_l, min_l, elig, cid, ___CAST(char*, ___BODY_AS(out_u8, ___tU8VECTOR)), 65); }"
    "static int kont_etg_verify_shim(uint32_t td, uint32_t epoch, uint32_t max_l, uint32_t min_l, uint32_t elig, char *cid, char *cand) { if (!cid || !cand) return 0; return kont_etg_verify_topology_seal(td, epoch, max_l, min_l, elig, cid, cand); }")
  (fns
    (c-kont-etg-capabilities-mask () unsigned-int32 "kont_etg_capabilities_mask")
    (c-kont-etg-score-prefix-affinity-packed
      (unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32)
      int64
      "kont_etg_score_prefix_affinity_packed")
    (c-kont-etg-admit-sla-evac-packed
      (unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32)
      int64
      "kont_etg_admit_sla_evac_packed")
    (c-kont-etg-eval-rebalance-packed
      (unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int64 unsigned-int64 unsigned-int64 unsigned-int32 unsigned-int32 unsigned-int32)
      int64
      "kont_etg_eval_rebalance_packed")
    (c-kont-etg-compute-topology-seal
      (unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 char-string scheme-object)
      int32
      "kont_etg_seal_shim")
    (c-kont-etg-verify-topology-seal
      (unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 char-string char-string)
      int32
      "kont_etg_verify_shim")))
