;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(residency +layer-stream-coherency)`.

(import :std/interface
        (only-in :clan/poo/object .o object?)
        "./types.ss"
        "./coherency.ss"
        (only-in "./layer-slice-continuation.ss"
                 compile-layer-slice-plan
                 execute-live-sliced-wave!
                 run-cooperative-hot-cold-wave!))

(export make-layer-stream-coherency-iface
        ResidencyLayerStreamCoherencyExports
        EnableResidencyLayerStreamCoherency)

(defstruct layer-stream-coherency-adapter () final: #t)
(defmethod {default-coord layer-stream-coherency-adapter} (lambda (_self) (layer-stream-default-coord)))
(defmethod {reset-default-coord! layer-stream-coherency-adapter} (lambda (_self) (layer-stream-reset-default-coord!)))
(defmethod {backend-supported? layer-stream-coherency-adapter} (lambda (_self b) (layer-stream-backend-supported? b)))
(defmethod {active-scheduler layer-stream-coherency-adapter} (lambda (_self) (layer-stream-active-scheduler)))
(defmethod {scheduler-swaps layer-stream-coherency-adapter} (lambda (_self) (layer-stream-scheduler-swaps)))
(defmethod {replaced-schedulers-closed layer-stream-coherency-adapter} (lambda (_self) (layer-stream-replaced-schedulers-closed)))

(def (make-layer-stream-coherency-iface)
  (LayerStreamCoherencyIface (make-layer-stream-coherency-adapter)))

(def ResidencyLayerStreamCoherencyExports
  (.o (feature := 'residency-layer-stream-coherency)
      (implementation := 'continuation-disjoint-layer-stream-coherency-coordinator)
      (library := 'tao3k/kontinuum/runtime/residency/features/layer-stream-coherency/interface)
      (layer-stream-coherency-iface := (make-layer-stream-coherency-iface))
      (layer-stream-default-coord := layer-stream-default-coord)
      (layer-stream-coord-create := layer-stream-coord-create)
      (compile-layer-slice-plan := compile-layer-slice-plan)
      (execute-live-sliced-wave! := execute-live-sliced-wave!)
      (run-cooperative-hot-cold-wave! := run-cooperative-hot-cold-wave!)))

(def (EnableResidencyLayerStreamCoherency (inherited :~ object?))
  (.o (:: self inherited)
      (layer-stream-coherency := ResidencyLayerStreamCoherencyExports)))
