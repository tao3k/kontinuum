;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/epistemic-collapse/features/epistemic-annihilation-plane/types
;;; Feature:   EpistemicAnnihilationPlane (`A5`)
;;;
;;; Pure-Scheme `:clan/poo` policy prototype & scope contract mounting the
;;; opt-in Super32 GQA Annihilation, `2*H` Chunked CPS FFN, Continuous-Queue
;;; MIMO Coalescer, Idempotent-First Canonical Quotient Verifier, and Bounded
;;; Epistemic Trace-JIT capabilities onto `DecodeEngine`.

(import (only-in :clan/poo/object .def)
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  EpistemicAnnihilationPolicyBase.
  EpistemicAnnihilationPlaneFeatureContract)

(declare (block) (standard-bindings) (extended-bindings))

;; Strictly opt-in defaults: every acceleration strategy starts disabled so
;; baseline `DecodeEngine` waves remain bit-identical (`0-ULP`) until opted in
;; (Lean 4 Theorem 55).
(.def (EpistemicAnnihilationPolicyBase. self [])
  super32-annihilation-enabled?: #f
  chunked-cps-ffn-enabled?:      #f
  mimo-coalescer-enabled?:       #f
  canonical-quotient-enabled?:   #f
  epistemic-trace-jit-enabled?:  #f
  super32-base-cutoff:           18.0
  super32-value-margin:          6.0
  quotient-kl-limit-milli:       25
  trace-jit-min-k-anon:          3)

(def EpistemicAnnihilationPlaneFeatureContract
  (make-feature-scope-contract
    'decode/epistemic-annihilation-plane-feature
    'epistemic-annihilation-plane
    'epistemic-annihilation-plane
    'opt-in-super32-cps-mimo-quotient-trace-jit-plane
    required-export-slot: 'policy-base))
