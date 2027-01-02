;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(residency +delta-strata-control)`.

(import :std/interface
        (only-in :clan/poo/object .o .call object?)
        "./types.ss"
        "./control-plane.ss")

(export make-delta-strata-control-iface
        ResidencyDeltaStrataControlExports
        EnableResidencyDeltaStrataControl)

(defstruct delta-strata-control-adapter () final: #t)
(defmethod {make-control-plane delta-strata-control-adapter}
  (lambda (_self ncap-bps require-compression?)
    (make-delta-strata-control-plane ncap-bps require-compression?)))
(defmethod {list-bundles delta-strata-control-adapter}
  (lambda (_self cp)
    (.call cp .list-bundles)))
(defmethod {telemetry-snapshot delta-strata-control-adapter}
  (lambda (_self cp)
    (.call cp .telemetry-snapshot)))
(defmethod {prometheus-text delta-strata-control-adapter}
  (lambda (_self cp)
    (.call cp .prometheus-text)))

(def (make-delta-strata-control-iface)
  (DeltaStrataControlIface (make-delta-strata-control-adapter)))

(def ResidencyDeltaStrataControlExports
  (.o (feature := 'residency-delta-strata-control)
      (implementation := 'residency-multi-tenant-peft-delta-strata-control-plane)
      (library := 'tao3k/kontinuum/runtime/residency/features/delta-strata-control/interface)
      (delta-strata-control-iface := (make-delta-strata-control-iface))
      (DeltaStrataControlPlaneProto. := DeltaStrataControlPlaneProto.)
      (make-delta-strata-control-plane := make-delta-strata-control-plane)))

(def (EnableResidencyDeltaStrataControl (inherited :~ object?))
  (.o (:: self inherited)
      (delta-strata-control := ResidencyDeltaStrataControlExports)))
