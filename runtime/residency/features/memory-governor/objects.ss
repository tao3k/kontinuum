;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(residency +memory-governor)`.

(import :std/interface
        (only-in :clan/poo/object .o object?)
        "./types.ss"
        "./governor.ss")

(export make-memory-governor-iface
        ResidencyMemoryGovernorExports
        EnableResidencyMemoryGovernor)

(defstruct memory-governor-adapter () final: #t)
(defmethod {budget-mb memory-governor-adapter} (lambda (_self) (memory-governor-budget-mb)))
(defmethod {hard-headroom-mb memory-governor-adapter} (lambda (_self) (memory-governor-hard-headroom-mb)))
(defmethod {pressure-code memory-governor-adapter} (lambda (_self) (memory-governor-pressure-code)))
(defmethod {pressure-level memory-governor-adapter} (lambda (_self) (memory-governor-pressure-level)))
(defmethod {preempt-on-hard? memory-governor-adapter} (lambda (_self) (memory-governor-preempt-on-hard?)))
(defmethod {admit-allowed? memory-governor-adapter} (lambda (_self) (memory-governor-admit-allowed?)))
(defmethod {rolling-cold-layers memory-governor-adapter} (lambda (_self) (memory-governor-rolling-cold-layers)))
(defmethod {reclaimable-cold-mb memory-governor-adapter} (lambda (_self) (memory-governor-reclaimable-cold-mb)))
(defmethod {closed? memory-governor-adapter} (lambda (_self) (memory-governor-closed?)))
(defmethod {policy-epoch memory-governor-adapter} (lambda (_self) (memory-governor-policy-epoch)))
(defmethod {policy-summary memory-governor-adapter} (lambda (_self) (memory-governor-policy-summary)))
(defmethod {metrics memory-governor-adapter} (lambda (_self st) (memory-governor-metrics st)))
(defmethod {reset! memory-governor-adapter} (lambda (_self) (reset-memory-governor!)))

(def (make-memory-governor-iface)
  (MemoryGovernorIface (make-memory-governor-adapter)))

(def ResidencyMemoryGovernorExports
  (.o (feature := 'residency-memory-governor)
      (implementation := 'residency-three-tier-unified-memory-stability-governor)
      (library := 'tao3k/kontinuum/runtime/residency/features/memory-governor/interface)
      (memory-governor-iface := (make-memory-governor-iface))
      (engine := MemoryGovernorEngine.)
      (telemetry-collector := MemoryGovernorTelemetryCollector.)
      (configure-memory-governor! := configure-memory-governor!)
      (memory-governor-admit-allowed? := memory-governor-admit-allowed?)
      (memory-governor-tick! := memory-governor-tick!)
      (memory-governor-metrics := memory-governor-metrics)
      (reset-memory-governor! := reset-memory-governor!)))

(def (EnableResidencyMemoryGovernor (inherited :~ object?))
  (.o (:: self inherited)
      (memory-governor := ResidencyMemoryGovernorExports)))
