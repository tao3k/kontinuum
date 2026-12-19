;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(residency +online-cut-policy)`.

(import :std/interface
        (only-in :clan/poo/object .o object?)
        "./types.ss"
        "./policy.ss")

(export make-online-cut-policy-iface
        ResidencyOnlineCutPolicyExports
        EnableResidencyOnlineCutPolicy)

(defstruct online-cut-policy-adapter () final: #t)
(defmethod {init-solver! online-cut-policy-adapter} (lambda (_self st) (init-online-cut-solver! st)))
(defmethod {health-plan online-cut-policy-adapter} (lambda (_self) (online-solver-health-plan)))
(defmethod {metrics online-cut-policy-adapter} (lambda (_self) (online-solver-metrics)))

(def (make-online-cut-policy-iface)
  (OnlineCutPolicyIface (make-online-cut-policy-adapter)))

(def ResidencyOnlineCutPolicyExports
  (.o (feature := 'residency-online-cut-policy)
      (implementation := 'residency-online-clause-cut-and-checkpoint-policy)
      (library := 'tao3k/kontinuum/runtime/residency/features/online-cut-policy/interface)
      (online-cut-policy-iface := (make-online-cut-policy-iface))
      (init-online-cut-solver! := init-online-cut-solver!)
      (solve-clause-cut-policy! := solve-clause-cut-policy!)
      (online-solver-metrics := online-solver-metrics)))

(def (EnableResidencyOnlineCutPolicy (inherited :~ object?))
  (.o (:: self inherited)
      (online-cut-policy := ResidencyOnlineCutPolicyExports)))
