;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed Contracts & Records for General `Reasoning.evolution` Feature
;;; `(evolution +optimizer)` (`reasoning/evolution/features/optimizer/types.ss`).
;;;
;;; General closed-loop optimization superclass covering arbitrary factor-space
;;; targets (GPU/NPU operators, KV-cache policies, MoE residency budgets,
;;; speculative schedules) extended via `:clan/poo` prototype inheritance.
;;;
;;; Pure Gerbil Scheme: ZERO C/FFI, ZERO `Any`, ZERO `kernel/*`/`runtime/*`
;;; upward coupling, ZERO raw mutexes.

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object force-object)
        (only-in :clan/poo/type define-type Type.)
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (struct-out opt-proposal)
  (struct-out opt-step-record)
  (struct-out opt-session)
  OptProposalType
  OptStepRecordType
  OptSessionType
  OptimizerFeatureContract)

(defstruct opt-proposal
  ((proposer-id      : :symbol)
   (factor-overrides : :list)     ;; alist ((axis-sym . val) ...)
   (hypothesis       : :string)
   (raw-response     : :string)
   (valid-proposal?  : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#opt-proposal)

(defstruct opt-step-record
  ((iteration      : :fixnum)
   (proposer-id    : :symbol)
   (config-alist   : :list)
   (report         : :t)          ;; evaluated target report (`OperatorEvalReport` or domain child)
   (verdict        : :t)          ;; non-regression verdict
   (attributions   : :list)       ;; ranked factor attributions
   (promoted?      : :boolean)
   (tabooed-pairs  : :list)       ;; newly tabooed `(axis . val)` pairs
   (hypothesis     : :string)
   (raw-response   : :string))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#opt-step-record)

(defstruct opt-session
  ((spec             : :t)        ;; POO target spec (e.g. `OperatorVerificationSpec.`)
   (baseline-report  : :t)
   (incumbent-report : :t)
   (incumbent-config : :list)
   (history-rev      : :list)     ;; reverse list of `opt-step-record`
   (eval-reports-rev : :list)
   (tried-configs-ht : :t)        ;; hash-table: canonical config string -> #t
   (taboo-ht         : :t)        ;; hash-table: "(axis . val)" key -> reason symbol
   (promotions       : :fixnum)
   (rejections       : :fixnum)
   (iteration        : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#opt-session)

(define-type (OptProposalType @ Type.)
  identity: 'kontinuum.reasoning.opt-proposal
  .element?: opt-proposal?)

(define-type (OptStepRecordType @ Type.)
  identity: 'kontinuum.reasoning.opt-step-record
  .element?: opt-step-record?)

(define-type (OptSessionType @ Type.)
  identity: 'kontinuum.reasoning.opt-session
  .element?: opt-session?)

(def OptimizerFeatureContract
  (make-feature-scope-contract
    'reasoning/evolution/optimizer-feature
    'optimizer
    'optimizer
    'closed-loop-monotone-factor-optimizer
    required-export-slot: 'optimizer-engine))

(for-each force-object
          (list OptProposalType
                OptStepRecordType
                OptSessionType
                OptimizerFeatureContract))
