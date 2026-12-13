;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(residency +crucible-cadence)`.

(import :std/interface
        (only-in :clan/poo/object .o object?)
        "./types.ss"
        "./stage.ss"
        "./gossip.ss")

(export make-crucible-cadence-iface
        ResidencyCrucibleCadenceExports
        EnableResidencyCrucibleCadence)

(defstruct crucible-cadence-adapter () final: #t)
(defmethod {classify-regime crucible-cadence-adapter}
  (lambda (_self n) (classify-wave-crucible-regime n)))
(defmethod {federated-backends crucible-cadence-adapter}
  (lambda (_self) +federated-tile-catalog-backends+))
(defmethod {current-coordinator crucible-cadence-adapter}
  (lambda (_self) (current-server-quiescent-crucible-coordinator)))

(def (make-crucible-cadence-iface)
  (CrucibleCadenceIface (make-crucible-cadence-adapter)))

(def ResidencyCrucibleCadenceExports
  (.o (feature := 'residency-crucible-cadence)
      (implementation := 'residency-crucible-cadence-stage-and-federated-gossip)
      (library := 'tao3k/kontinuum/runtime/residency/features/crucible-cadence/interface)
      (crucible-cadence-iface := (make-crucible-cadence-iface))
      (classify-wave-crucible-regime := classify-wave-crucible-regime)
      (make-crucible-roofline-cadence-stage := make-crucible-roofline-cadence-stage)
      (make-crucible-federated-gossip-stage := make-crucible-federated-gossip-stage)))

(def (EnableResidencyCrucibleCadence (inherited :~ object?))
  (.o (:: self inherited)
      (crucible-cadence := ResidencyCrucibleCadenceExports)))
