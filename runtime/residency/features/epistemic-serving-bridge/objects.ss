;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(residency +epistemic-serving-bridge)`.

(import :std/interface
        (only-in :clan/poo/object .o object?)
        "./types.ss"
        "./bridge.ss"
        "./pipeline.ss")

(export make-epistemic-serving-bridge-iface
        ResidencyEpistemicServingBridgeExports
        EnableResidencyEpistemicServingBridge)

(defstruct epistemic-serving-bridge-adapter () final: #t)
(defmethod {online? epistemic-serving-bridge-adapter} (lambda (_self br) (epistemic-serving-online? br)))
(defmethod {still-slabs-audit epistemic-serving-bridge-adapter} (lambda (_self br) (live-bridge-still-slabs-audit br)))
(defmethod {telemetry-snapshot epistemic-serving-bridge-adapter} (lambda (_self) (live-pipeline-telemetry-snapshot)))
(defmethod {semantic-cone-affected? epistemic-serving-bridge-adapter} (lambda (_self keys) (live-config-semantic-cone-affected? keys)))

(def (make-epistemic-serving-bridge-iface)
  (EpistemicServingBridgeIface (make-epistemic-serving-bridge-adapter)))

(def ResidencyEpistemicServingBridgeExports
  (.o (feature := 'residency-epistemic-serving-bridge)
      (implementation := 'residency-live-epistemic-serving-bridge-and-pipeline)
      (library := 'tao3k/kontinuum/runtime/residency/features/epistemic-serving-bridge/interface)
      (epistemic-serving-bridge-iface := (make-epistemic-serving-bridge-iface))
      (epistemic-boot-serving-plane! := epistemic-boot-serving-plane!)
      (epistemic-serving-online? := epistemic-serving-online?)
      (run-epistemic-pipeline! := run-epistemic-pipeline!)))

(def (EnableResidencyEpistemicServingBridge (inherited :~ object?))
  (.o (:: self inherited)
      (epistemic-serving-bridge := ResidencyEpistemicServingBridgeExports)))
