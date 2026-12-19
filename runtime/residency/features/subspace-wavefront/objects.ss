;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(residency +subspace-wavefront)`.

(import :std/interface
        (only-in :clan/poo/object .o object?)
        "./types.ss"
        "./wavefront.ss")

(export make-subspace-wavefront-iface
        ResidencySubspaceWavefrontExports
        EnableResidencySubspaceWavefront)

(defstruct subspace-wavefront-adapter () final: #t)
(defmethod {evaluate-oracles subspace-wavefront-adapter}
  (lambda (_self named-oracles branch-ht short-circuit?)
    (evaluate-conjunctive-relational-oracles named-oracles branch-ht
                                             short-circuit?: short-circuit?)))
(defmethod {make-narrow-handler subspace-wavefront-adapter}
  (lambda (_self vocab-size scope-ids deny-ids pred-fn)
    (make-subspace-narrow-effect-handler vocab-size
                                         scope-ids: scope-ids
                                         deny-ids: deny-ids
                                         pred-fn: pred-fn)))
(defmethod {make-multishot-fork-handler subspace-wavefront-adapter}
  (lambda (_self named-oracles short-circuit? forked-count-box disposed-count-box)
    (make-multishot-wavefront-fork-handler named-oracles
                                           short-circuit?: short-circuit?
                                           forked-count-box: forked-count-box
                                           disposed-count-box: disposed-count-box)))
(defmethod {make-tail-fork-handler subspace-wavefront-adapter}
  (lambda (_self named-oracles branch-fn short-circuit?)
    (make-tail-wavefront-fork-handler named-oracles
                                      branch-fn: branch-fn
                                      short-circuit?: short-circuit?)))

(def (make-subspace-wavefront-iface)
  (SubspaceWavefrontIface (make-subspace-wavefront-adapter)))

(def ResidencySubspaceWavefrontExports
  (.o (feature := 'residency-subspace-wavefront)
      (implementation := 'residency-subspace-continuation-wavefront-oracle-pruner)
      (library := 'tao3k/kontinuum/runtime/residency/features/subspace-wavefront/interface)
      (subspace-wavefront-iface := (make-subspace-wavefront-iface))
      (evaluate-conjunctive-relational-oracles := evaluate-conjunctive-relational-oracles)
      (make-subspace-narrow-effect-handler := make-subspace-narrow-effect-handler)
      (make-multishot-wavefront-fork-handler := make-multishot-wavefront-fork-handler)
      (make-tail-wavefront-fork-handler := make-tail-wavefront-fork-handler)
      (execute-subspace-continuation-wavefront! := execute-subspace-continuation-wavefront!)))

(def (EnableResidencySubspaceWavefront (inherited :~ object?))
  (.o (:: self inherited)
      (subspace-wavefront := ResidencySubspaceWavefrontExports)))
