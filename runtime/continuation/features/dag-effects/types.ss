;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(continuation +dag-effects)`
;;; (`runtime/continuation/features/dag-effects/types.ss`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out DagEffectsIface)
  ContinuationDagEffectsFeatureContract)

(interface DagEffectsIface
  (make-branch-verifier verify-fn)
  (make-conjunctive-verifier named-oracles)
  (make-merge-judge score-fn)
  (execute-judged-merge! tl cp target-sid left-sid right-sid req-domain))

(def ContinuationDagEffectsFeatureContract
  (make-feature-scope-contract
    'continuation/dag-effects-feature
    'dag-effects
    'continuation-dag-effects
    'continuation-algebraic-effect-branch-verifier-and-epistemic-merge-judge
    required-export-slot: 'dag-effects-iface))
