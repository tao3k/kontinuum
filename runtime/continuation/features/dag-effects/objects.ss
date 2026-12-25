;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(continuation +dag-effects)`.

(import (only-in :clan/poo/object .o object?)
        "./effects.ss")

(export ContinuationDagEffectsExports
        EnableContinuationDagEffects)

(def ContinuationDagEffectsExports
  (.o (feature := 'continuation-dag-effects)
      (implementation := 'continuation-algebraic-effect-branch-verifier-and-epistemic-merge-judge)
      (library := 'tao3k/kontinuum/runtime/continuation/features/dag-effects/interface)
      (dag-effects-iface := (make-dag-effects-iface))
      (make-branch-verifier-handler := make-branch-verifier-handler)
      (make-conjunctive-oracle-verifier-handler := make-conjunctive-oracle-verifier-handler)
      (make-epistemic-merge-judge-handler := make-epistemic-merge-judge-handler)
      (execute-judged-dag-merge! := execute-judged-dag-merge!)))

(def (EnableContinuationDagEffects (inherited :~ object?))
  (.o (:: self inherited)
      (dag-effects := ContinuationDagEffectsExports)))
