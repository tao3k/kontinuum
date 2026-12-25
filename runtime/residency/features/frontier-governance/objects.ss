;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(residency +frontier-governance)`.

(import (only-in :clan/poo/object .o object?)
        "types.ss"
        "core.ss"
        "depth-exit.ss"
        "coordinator.ss"
        "vsync-guard.ss"
        "stratum-exit.ss")

(export FrontierGovernanceExports
        EnableFrontierGovernance)

(def FrontierGovernanceExports
  (.o (feature := 'epistemic-frontier-governance)
      (implementation := 'nine-engine-still-slab-frontier-vsync-and-depth-exit-governor)
      (library := 'tao3k/kontinuum/runtime/residency/features/frontier-governance/interface)
      (engine := FrontierGovernanceEngine.)
      (vsync-guard := VsyncPreWaveAdmissionGuard.)
      (vsync-stage := VsyncAdmissionStage.)
      (stratum-exit-bridge := MarginCertifiedStratumExitBridge.)
      (stratum-exit-stage := StratumMarginExitStage.)
      (create-coord := frontier-governance-create)
      (make-iface := make-frontier-governance-iface)
      (make-vsync-iface := make-vsync-wave-guard-iface)
      (default-vsync-guard := default-vsync-pre-wave-guard)
      (telemetry-sink := default-epistemic-telemetry-sink)))

(def (EnableFrontierGovernance (inherited :~ object?))
  (.o (:: self inherited)
      (frontier-governance := FrontierGovernanceExports)))
