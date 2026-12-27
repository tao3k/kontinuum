;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/policy-types
;;; Module:    Runtime.Edvm (Beyond-Transformer Epistemic Dynamical Virtual Machine)
;;;
;;; Core Typed Records & Element Descriptors for Conformal WY-Fold, Condensed
;;; Lemma Capsules, and Adaptive Depth Exit (< 400 LOC, zero C/FFI, zero mutexes).

(import (only-in :clan/poo/object object?)
        (only-in :clan/poo/type define-type Type.))

(export
  +bt-max-lemma-capsule-bytes+ +bt-hard-budget-grace+ +bt-spin-boundary-grace+
  (struct-out beyond-transformer-policy) (struct-out beyond-transformer-lemma-capsule)
  (struct-out beyond-transformer-session) (struct-out beyond-transformer-verdict)
  BeyondTransformerPolicyType BeyondTransformerLemmaCapsuleType
  BeyondTransformerSessionType BeyondTransformerVerdictType
  BeyondTransformerProcedureType EdvmProtoObjectType)

(declare (block) (standard-bindings) (extended-bindings))

(def +bt-max-lemma-capsule-bytes+ 2048)
(def +bt-hard-budget-grace+       128)
(def +bt-spin-boundary-grace+     2)

(defstruct beyond-transformer-policy
  ((mode : :symbol) (min-think-tokens : :fixnum) (max-think-budget : :fixnum)
   (spin-stall-threshold : :fixnum) (calm-entropy-mbits : :fixnum)
   (min-margin-milli : :fixnum) (tau-cert-milli : :fixnum)
   (depth-exit-enabled? : :boolean) (json-strict-bypass? : :boolean))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/edvm#policy)

(defstruct beyond-transformer-lemma-capsule
  ((cut-pos : :fixnum) (raw-think-tokens : :fixnum) (risk-milli : :fixnum)
   (reason : :symbol) (digest-u64 : :integer) (capsule-bytes : :fixnum))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/edvm#lemma-capsule)

(defstruct beyond-transformer-session
  ((policy : beyond-transformer-policy) (json-constrained? : :boolean) (in-think? : :boolean)
   (think-tokens : :fixnum) (waves-evaluated : :fixnum)
   (consec-calm-waves : :fixnum) (consec-spin-waves : :fixnum)
   (last-entropy-mbits : :fixnum) (last-margin-milli : :fixnum) (last-risk-milli : :fixnum)
   (folded-closed? : :boolean) (last-fold-cut-pos : :fixnum)
   (think-tokens-saved : :fixnum) (depth-exits-cert : :fixnum) (lemma-capsules : :list)
   (pieces-observed : :fixnum) (in-code-fence? : :boolean)
   (backtick-run : :fixnum) (at-clause-boundary? : :boolean))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/edvm#session)

(defstruct beyond-transformer-verdict
  ((action : :symbol) (reason : :symbol) (should-close? : :boolean)
   (risk-milli : :fixnum) (folded-span-toks : :fixnum) (lemma-opt : :t))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/edvm#verdict)

(define-type (BeyondTransformerPolicyType @ Type.) .element?: beyond-transformer-policy?)
(define-type (BeyondTransformerLemmaCapsuleType @ Type.) .element?: beyond-transformer-lemma-capsule?)
(define-type (BeyondTransformerSessionType @ Type.) .element?: beyond-transformer-session?)
(define-type (BeyondTransformerVerdictType @ Type.) .element?: beyond-transformer-verdict?)
(define-type (BeyondTransformerProcedureType @ Type.) .element?: procedure?)
(define-type (EdvmProtoObjectType @ Type.) .element?: object?)
