;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed Contracts & Records for General `Reasoning.evolution` Feature
;;; `(evolution +optimizer)` (`reasoning/evolution/features/optimizer/types.ss`).
;;;
;;; Aggregates all three pure `Reasoning` causality pillars (ZERO `runtime/*` imports):
;;;   1. `Reasoning.temporal-causality`: `epistemic-org-graph-index` +
;;;      `EpistemicMemoryBeliefReviser.` DReD receipt + ISO-GQL queries.
;;;   2. `Reasoning.evidence`: Rank-3 SHA-256 `evidence-store` sealing every
;;;      hardware evaluation verdict (`causal-lineage-session-estore`).
;;;   3. `Reasoning.lineage`: `causal-lineage-session` (`:gerbil-ascent` Datalog
;;;      lineage DAG oracle + Seam 3 Immortal 60-bit `noneOf` ban table).
;;;
;;; Consumes Multi-Mode Org+C4+GQL structural context via the narrow-waist
;;; CLOS-MOP `StructuralContextFeedPort.` implemented downward by
;;; `Runtime.InferenceContext` (`features/structural-context-feed/`).

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object force-object)
        (only-in :clan/poo/type define-type Type.)
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (struct-out opt-proposal)
  (struct-out opt-step-record)
  (struct-out causal-frontier-move)
  (struct-out opt-session)
  OptProposalType
  OptStepRecordType
  CausalFrontierMoveType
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

;; Admissible untried, non-banned, non-taboo move projected from all 3 causality pillars.
(defstruct causal-frontier-move
  ((move-id        : :string)     ;; canonical move id ("M1", "M2", ...)
   (overrides      : :list)       ;; non-empty alist ((axis-sym . val) ...)
   (target-config  : :list)       ;; merged full config alist
   (headroom-score : :real)       ;; priority score from factor attribution
   (move-kind      : :symbol))    ;; 'single-factor | 'synergistic-two-factor
  transparent: #t
  final: #t
  id: tao3k/kontinuum#causal-frontier-move)

(defstruct opt-session
  ((spec                 : :t)       ;; POO target spec (e.g. `OperatorVerificationSpec.`)
   (baseline-report      : :t)
   (incumbent-report     : :t)
   (incumbent-config     : :list)
   (history-rev          : :list)    ;; reverse list of `opt-step-record`
   (eval-reports-rev     : :list)
   (tried-configs-ht     : :t)       ;; mirror: canonical config string -> #t
   (taboo-ht             : :t)       ;; mirror: "axis=val" -> reason symbol
   (promotions           : :fixnum)
   (rejections           : :fixnum)
   (iteration            : :fixnum)
   ;; Pillar 1 (`Reasoning.temporal-causality`): Epistemic Org-Graph + DReD
   (causal-index         : :t)       ;; `epistemic-org-graph-index`
   (dred-receipt         : :t)       ;; `memory-revision-receipt`
   (incumbent-node-id    : :string)  ;; active incumbent `:ID:` ("OPT:INCUMBENT:k")
   ;; Pillars 2 & 3 (`Reasoning.evidence` + `Reasoning.lineage`):
   ;; `causal-lineage-session` holds `estore : evidence-store`, `:gerbil-ascent`
   ;; generation DAG, and Seam 3 Immortal 60-bit `noneOf` negative fingerprint bans.
   (lineage-session      : :t)       ;; `causal-lineage-session`
   ;; Structural Context Feed cache (populated via `StructuralContextFeedPort.`):
   (stratum0-anchor-text : :t)       ;; `#f` until turn 0, then frozen immutable Stratum-0 prefix
   (turn-transcript-rev  : :list))   ;; reverse list of `(list iter assistant-text delta-user-text)`
  transparent: #t
  final: #t
  id: tao3k/kontinuum#opt-session)

(define-type (OptProposalType @ Type.)
  identity: 'kontinuum.reasoning.opt-proposal
  .element?: opt-proposal?)

(define-type (OptStepRecordType @ Type.)
  identity: 'kontinuum.reasoning.opt-step-record
  .element?: opt-step-record?)

(define-type (CausalFrontierMoveType @ Type.)
  identity: 'kontinuum.reasoning.causal-frontier-move
  .element?: causal-frontier-move?)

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
                CausalFrontierMoveType
                OptSessionType
                OptimizerFeatureContract))
