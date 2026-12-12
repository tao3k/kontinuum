;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu-kv +kv-planner)`.
;;; Exposes the single authoritative EMMU-KV Sink-Tail paging, Def-Use selective
;;; refresh, Tier-2 DRAM slice ownership exclusion, and exact-once transfer close
;;; surface so serving layers invoke EMMU-KV strictly as leaf callers.

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/emmu-kv/tier-dram-bank
        :tao3k/kontinuum/runtime/emmu-kv/delc-zero-trust-ensemble
        :tao3k/kontinuum/runtime/emmu-kv/delc-right-affine-algebra)

(export EmmuKvPlannerExports
        EnableEmmuKvPlanner)

(def EmmuKvPlannerExports
  (.o (feature := 'emmu-kv-single-authority-planner)
      (implementation := 'emmu-kv-sink-tail-defuse-and-dram-slice-planner)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/kv-planner/interface)
      (dram-bank-engine := EmmuKvTierDramBankEngine.)
      (sink-tail-engine := DelcZeroTrustEnsembleEngine.)
      (defuse-engine := DelcRightAffineEngine.)
      (plan-sink-tail-fast := delc-plan-sink-tail-fast)
      (plan-sink-tail-paging := delc-plan-sink-tail-paging)
      (record-sink-tail-transfer! := delc-record-sink-tail-transfer!)
      (sink-tail-transfer-conserved? := delc-sink-tail-transfer-conserved?)
      (sink-tail-transfer-stats := delc-sink-tail-transfer-stats)
      (reset-sink-tail-transfer-stats! := delc-reset-sink-tail-transfer-stats!)
      (bind-fabric-governor! := delc-bind-fabric-governor!)
      (plan-ast-defuse-bridge := delc-plan-ast-defuse-bridge)
      (plan-defuse-cone-refresh := delc-plan-defuse-cone-refresh)
      (record-defuse-cone-refresh! := delc-record-defuse-cone-refresh!)
      (defuse-cone-refresh-stats := delc-defuse-cone-refresh-stats)
      (reset-defuse-cone-refresh-stats! := delc-reset-defuse-cone-refresh-stats!)
      (slice-state-active? := emmu-dram-slice-state-active?)
      (slice-ownership-exclusive? := emmu-dram-slice-ownership-exclusive?)
      (slice-can-begin-offload? := emmu-dram-slice-can-begin-offload?)
      (slice-can-begin-restore? := emmu-dram-slice-can-begin-restore?)
      (slice-cursor-advance := emmu-dram-slice-cursor-advance)
      (transfer-closed? := delc-kv-transfer-closed?)
      (transfer-close! := delc-kv-transfer-close!)
      (transfer-reopen! := delc-kv-transfer-reopen!)
      (record-offload-ms! := delc-record-offload-ms!)
      (offload-ms-total := delc-offload-ms-total)
      (record-restore-ms! := delc-record-restore-ms!)
      (restore-ms-total := delc-restore-ms-total)))

(def (EnableEmmuKvPlanner (inherited :~ object?))
  (.o (:: self inherited)
      (kv-planner := EmmuKvPlannerExports)))
