;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(residency +ascent-policy-cone)`.

(import :std/interface
        (only-in :clan/poo/object .o object?)
        "./types.ss"
        "./cone.ss"
        (only-in "./workflow-planner.ss"
                 ascent-verify-workflow-schedule
                 ascent-workflow-ready-frontier))

(export make-ascent-policy-cone-iface
        ResidencyAscentPolicyConeExports
        EnableResidencyAscentPolicyCone)

(defstruct ascent-policy-cone-adapter () final: #t)
(defmethod {compute-dirty-cone ascent-policy-cone-adapter}
  (lambda (_self nodes dep-edges seeds node-doms domain-tag delegations)
    (ascent-compute-policy-dirty-cone nodes dep-edges seeds node-doms
                                      domain-tag: domain-tag
                                      delegations: delegations)))
(defmethod {verify-dirty-cone-parity ascent-policy-cone-adapter}
  (lambda (_self nodes dep-edges seeds node-doms domain-tag csr-dirty delegations)
    (ascent-verify-dirty-cone-parity nodes dep-edges seeds node-doms
                                     domain-tag csr-dirty
                                     delegations: delegations)))

(def (make-ascent-policy-cone-iface)
  (AscentPolicyConeIface (make-ascent-policy-cone-adapter)))

(def ResidencyAscentPolicyConeExports
  (.o (feature := 'residency-ascent-policy-cone)
      (implementation := 'residency-gerbil-ascent-stratified-policy-dirty-cone-oracle)
      (library := 'tao3k/kontinuum/runtime/residency/features/ascent-policy-cone/interface)
      (ascent-policy-cone-iface := (make-ascent-policy-cone-iface))
      (ascent-compute-policy-dirty-cone := ascent-compute-policy-dirty-cone)
      (ascent-verify-dirty-cone-parity := ascent-verify-dirty-cone-parity)
      (ascent-verify-workflow-schedule := ascent-verify-workflow-schedule)
      (ascent-workflow-ready-frontier := ascent-workflow-ready-frontier)))

(def (EnableResidencyAscentPolicyCone (inherited :~ object?))
  (.o (:: self inherited)
      (ascent-policy-cone := ResidencyAscentPolicyConeExports)))
