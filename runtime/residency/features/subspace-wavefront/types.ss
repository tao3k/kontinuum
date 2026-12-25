;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(residency +subspace-wavefront)`.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out SubspaceWavefrontIface)
  ResidencySubspaceWavefrontFeatureContract)

(interface SubspaceWavefrontIface
  (evaluate-oracles named-oracles branch-ht short-circuit?)
  (make-narrow-handler vocab-size scope-ids deny-ids pred-fn)
  (make-multishot-fork-handler named-oracles short-circuit? forked-count-box disposed-count-box)
  (make-tail-fork-handler named-oracles branch-fn short-circuit?))

(def ResidencySubspaceWavefrontFeatureContract
  (make-feature-scope-contract
    'residency/subspace-wavefront-feature
    'subspace-wavefront
    'residency-subspace-wavefront
    'residency-subspace-continuation-wavefront-oracle-pruner))
