;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/jepa/types
;;; Module:    Runtime.Jepa (Independent Joint-Embedding World & Duplex Framework)
;;;
;;; Single-source typed records and sealed scope contract for Kontinuum's
;;; independent `Runtime.Jepa` organizing framework module (`< 400` LOC).
;;; Strictly depends ONLY downward on `std/*` (`JEPA_SIBLING_RUNTIME_IMPORTS = 0`).

(import (only-in :clan/poo/object .cc object?)
        (only-in :clan/poo/type define-type Type. Record)
        (only-in :tao3k/kontinuum/std/algorithms/si-plasticity-morphism
                 si-plasticity-bank l0-morphism-tlb)
        (only-in :tao3k/kontinuum/std/algorithms/sgpt-page-table sgpt-page-table)
        (only-in :tao3k/kontinuum/std/algorithms/still-ring-slab still-byte-ring))

(export
  (struct-out jepa-world-runtime) (struct-out jepa-continuation-branch)
  (struct-out jepa-staged-branch-spec) (struct-out jepa-quotient-batch-receipt)
  (struct-out jepa-staged-quotient-receipt) (struct-out jepa-step-verdict)
  (struct-out jepa-pareto-cost-vector) (struct-out jepa-pareto-envelope)
  (struct-out jepa-pareto-verdict) (struct-out jepa-turn-graduator)
  (struct-out jepa-turn-graduation-receipt) (struct-out jepa-differential-frame-receipt)
  (struct-out jepa-preemption-receipt) (struct-out jepa-suspended-actuation)
  (struct-out jepa-actuation-receipt) (struct-out jepa-action-step-spec)
  (struct-out jepa-candidate-action-plan) (struct-out jepa-plan-trajectory-score)
  (struct-out jepa-multi-horizon-plan-receipt) (struct-out jepa-duplex-session)
  (struct-out jepa-world-plasticity-receipt) (struct-out jepa-hierarchical-plan-receipt)
  (struct-out jepa-universal-subgoal-capsule) (struct-out jepa-draft-step-probe)
  (struct-out jepa-draft-branch-spec) (struct-out jepa-draft-trajectory-verdict)
  (struct-out jepa-speculative-cascade-receipt)
  JepaProtoObjectType JepaProcedureType JepaScopeType)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct jepa-world-runtime
  ((proto : :t) (plasticity-bank : si-plasticity-bank) (page-table : sgpt-page-table)
   (morphism-tlb : l0-morphism-tlb) (holo-index : :t) (ingress-ring : still-byte-ring)
   (ring-tx-scratch : :u8vector) (ring-rx-scratch : :u8vector)
   (provenance-engine : :t) (dred-retract-hook : :t))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/jepa#jepa-world-runtime)

(defstruct jepa-continuation-branch
  ((branch-id : :symbol) (first-token-id : :fixnum) (latent-fvec : :f32vector)
   (plasticity-cone : :t) (causal-support-mask : :integer)
   (wave-bytes : :fixnum) (compute-thunk : :procedure))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/jepa#jepa-continuation-branch)

(defstruct jepa-staged-branch-spec
  ((branch-id : :symbol) (first-token-id : :fixnum) (plasticity-cone : :t)
   (causal-support-mask : :integer) (probe-layers : :fixnum) (total-layers : :fixnum)
   (bytes-per-layer : :fixnum) (probe-latent-fn : :procedure) (execute-trunk-fn : :procedure))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/jepa#jepa-staged-branch-spec)

(defstruct jepa-quotient-batch-receipt
  ((branch-results : :list) (raw-branches : :fixnum) (quotient-waves : :fixnum)
   (coalesced-followers : :fixnum) (lexically-divergent? : :boolean)
   (kontinuum-dram-bytes : :fixnum) (radix-prefix-dram-bytes : :fixnum) (shannon-gain : :flonum))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/jepa#jepa-quotient-batch-receipt)

(defstruct jepa-staged-quotient-receipt
  ((branch-winners : :list) (raw-branches : :fixnum) (quotient-trunk-waves : :fixnum)
   (coalesced-followers : :fixnum) (probe-layers : :fixnum) (total-layers : :fixnum)
   (actual-layer-executions : :fixnum) (naive-layer-executions : :fixnum)
   (layer-compute-gain : :flonum) (quotient-batch-receipt : jepa-quotient-batch-receipt))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/jepa#jepa-staged-quotient-receipt)

(defstruct jepa-step-verdict
  ((mode : :symbol) (payload : :t) (gpu-wakes : :fixnum) (recomputed-rows : :fixnum)
   (dram-bytes : :fixnum) (graduated-to-l0? : :boolean) (corouting-plan : :t))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/jepa#jepa-step-verdict)

(defstruct jepa-pareto-cost-vector
  ((ordered-spine-0ulp? : :boolean) (tail-wait-us : :fixnum)
   (dram-bytes : :fixnum) (energy-uj : :fixnum) (risk-mnats : :fixnum))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/jepa#jepa-pareto-cost-vector)

(defstruct jepa-pareto-envelope
  ((slo-cap-us : :fixnum) (dram-cap-bytes : :fixnum)
   (energy-cap-uj : :fixnum) (tau-cert-mnats : :fixnum))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/jepa#jepa-pareto-envelope)

(defstruct jepa-pareto-verdict
  ((admitted? : :boolean) (reason : :symbol) (generation : :fixnum) (verified-digest : :string))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/jepa#jepa-pareto-verdict)

(defstruct jepa-turn-graduator
  ((jepa-rt : jepa-world-runtime) (synthesizer-port : :t) (envelope : jepa-pareto-envelope)
   (active-state-box : :t) (c3-graph : :t) (target-class : :string)
   (obl-table : :t) (full-cert-mask : :fixnum) (topology-table : :t))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/jepa#jepa-turn-graduator)

(defstruct jepa-turn-graduation-receipt
  ((turn-mode : :symbol) (emitted-payload : :t) (gpu-wakes : :fixnum)
   (physical-dram-bytes : :fixnum) (stateless-dram-bytes : :fixnum)
   (seen-topology-hits : :fixnum) (grammar-synthesized? : :boolean) (grammar-id : :t)
   (hard-forced? : :boolean) (pareto-committed? : :boolean)
   (graduated-l0? : :boolean) (fail-closed-fallback? : :boolean))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/jepa#jepa-turn-graduation-receipt)

(defstruct jepa-differential-frame-receipt
  ((total-tiles : :fixnum) (dirty-tiles : :fixnum) (skipped-tiles : :fixnum)
   (dense-frame-bytes : :fixnum) (ingested-bytes : :fixnum)
   (ring-movable-heap-bytes : :fixnum) (fused-dirty-items : :list))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/jepa#jepa-differential-frame-receipt)

(defstruct jepa-preemption-receipt
  ((hydration-exact-0ulp? : :boolean) (dst-pinned-eq? : :boolean)
   (quanta-executed : :fixnum) (continuation-yields : :fixnum)
   (interactive-wait-us : :fixnum) (monolithic-wait-us : :fixnum)
   (slo-satisfied? : :boolean) (copied-tensor-bytes : :fixnum)
   (cone-aborted? : :boolean) (retracted-clause-ids : :list))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/jepa#jepa-preemption-receipt)

(defstruct jepa-suspended-actuation
  ((action-sort : :symbol) (driver-provenance : :symbol) (side-effect-rank : :fixnum)
   (clause-id : :fixnum) (cone-id : :fixnum) (risk-mnats : :fixnum)
   (resume-k : :procedure) (resolved? : :boolean))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/jepa#jepa-suspended-actuation)

(defstruct jepa-actuation-receipt
  ((status : :symbol) (discharge-mode : :symbol) (action-sort : :symbol)
   (dram-bytes : :fixnum) (lmhead-sweeps : :fixnum) (admitted-risk : :fixnum)
   (multi-hop-taint? : :boolean) (payload-or-susp : :t))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/jepa#jepa-actuation-receipt)

(defstruct jepa-action-step-spec
  ((action-code : :fixnum) (action-proto : :t) (driver-provenance : :symbol)
   (explicit-user-grant? : :boolean) (clause-id : :fixnum) (step-risk-mnats : :fixnum)
   (logit-margin-milli : :fixnum) (ascent-consistent? : :boolean) (predicted-clause-ids : :list))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/jepa#jepa-action-step-spec)

(defstruct jepa-candidate-action-plan
  ((plan-id : :symbol) (plasticity-cone : :t) (causal-support-mask : :integer) (action-steps : :list))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/jepa#jepa-candidate-action-plan)

(defstruct jepa-plan-trajectory-score
  ((plan-id : :symbol) (admissible? : :boolean) (provenance-blocked? : :boolean)
   (drift-truncated? : :boolean) (requested-horizon : :fixnum) (certified-horizon : :fixnum)
   (final-goal-dist-milli : :fixnum) (total-free-energy-milli : :fixnum)
   (cum-lipschitz-err-milli : :fixnum) (cum-risk-mnats : :fixnum) (terminal-latent : :f32vector))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/jepa#jepa-plan-trajectory-score)

(defstruct jepa-multi-horizon-plan-receipt
  ((winning-plan-id : :t) (winning-score : :t) (trajectory-scores : :list)
   (candidate-count : :fixnum) (max-requested-horizon : :fixnum)
   (winning-certified-horizon : :fixnum) (coalesced-step-evals : :fixnum)
   (executed-step-evals : :fixnum) (surface-lmhead-sweeps : :fixnum)
   (jepa-cem-dram-bytes : :fixnum) (token-tree-dram-bytes : :fixnum)
   (shannon-planning-gain : :flonum) (corouting-plan : :t))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/jepa#jepa-multi-horizon-plan-receipt)

(defstruct jepa-duplex-session
  ((jepa-rt : jepa-world-runtime) (provenance-engine : :t)
   (turn-graduator : jepa-turn-graduator) (pending-approvals : :t) (approval-seq-af : :t))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/jepa#jepa-duplex-session)

(defstruct jepa-world-plasticity-receipt
  ((adapted? : :boolean) (status : :symbol) (cone-id : :fixnum)
   (pre-error-milli : :fixnum) (post-error-milli : :fixnum) (contraction-milli : :fixnum)
   (accumulated-q : :fixnum) (plasticity-epoch : :fixnum) (taint-blocked? : :boolean))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/jepa#jepa-world-plasticity-receipt)

(defstruct jepa-hierarchical-plan-receipt
  ((winning-macro-plan-id : :t) (winning-micro-plan-id : :t)
   (macro-certified-horizon : :fixnum) (micro-certified-horizon : :fixnum)
   (certified-waypoint : :f32vector) (macro-receipt : jepa-multi-horizon-plan-receipt)
   (micro-receipt : jepa-multi-horizon-plan-receipt) (predicted-clause-ids : :list)
   (corouting-plan : :t) (hjepa-dram-bytes : :fixnum) (flat-rollout-dram-bytes : :fixnum)
   (token-tree-dram-bytes : :fixnum) (reanchored-drift-milli : :fixnum)
   (flat-open-drift-milli : :fixnum) (surface-lmhead-sweeps : :fixnum) (shannon-hierarchy-gain : :flonum))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/jepa#jepa-hierarchical-plan-receipt)

(defstruct jepa-universal-subgoal-capsule
  ((capsule-id : :symbol) (source-arch-family : :symbol) (source-hidden-dim : :fixnum)
   (waypoint-fwht-lanes : :vector) (recommended-action-code : :fixnum)
   (macro-certified-horizon : :fixnum) (micro-certified-horizon : :fixnum)
   (premise-clause-id : :fixnum) (plasticity-epoch : :fixnum) (dred-epoch : :fixnum)
   (conformal-risk-mnats : :fixnum) (wire-bytes : :fixnum))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/jepa#jepa-universal-subgoal-capsule)

(defstruct jepa-draft-step-probe
  ((draft-token-id : :fixnum) (transition-code : :fixnum) (draft-latent-fvec : :f32vector)
   (logit-margin-milli : :fixnum) (step-risk-mnats : :fixnum)
   (hard-grammar-forced? : :boolean) (clause-id : :fixnum))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/jepa#jepa-draft-step-probe)

(defstruct jepa-draft-branch-spec
  ((branch-id : :symbol) (anchor-token-id : :fixnum) (anchor-latent-fvec : :f32vector)
   (plasticity-cone : :t) (causal-support-mask : :integer)
   (grammar-tag : :integer) (draft-steps : :list))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/jepa#jepa-draft-branch-spec)

(defstruct jepa-draft-trajectory-verdict
  ((branch-id : :symbol) (raw-draft-len : :fixnum) (surviving-draft-len : :fixnum)
   (pruned-tail-tokens : :fixnum) (status : :symbol) (cliff-exact-verify? : :boolean)
   (taint-or-risk-pruned? : :boolean) (peak-energy-milli : :fixnum)
   (cum-lipschitz-err-milli : :fixnum) (cum-risk-mnats : :fixnum)
   (surviving-tokens : :list) (quotient-anchor-latent : :f32vector))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/jepa#jepa-draft-trajectory-verdict)

(defstruct jepa-speculative-cascade-receipt
  ((branch-outcomes : :list) (trajectory-verdicts : :list) (raw-branches : :fixnum)
   (quotient-leader-waves : :fixnum) (coalesced-followers : :fixnum)
   (blind-verify-rows : :fixnum) (jepa-verify-rows : :fixnum) (pruned-tail-rows : :fixnum)
   (coalesced-saved-rows : :fixnum) (cliff-exact-branches : :fixnum)
   (taint-pruned-branches : :fixnum) (shannon-verify-row-gain : :flonum))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/jepa#jepa-speculative-cascade-receipt)

(define-type (JepaProtoObjectType @ Type.) .element?: object?)
(define-type (JepaProcedureType @ Type.) .element?: procedure?)

(define-type JepaScopeType
  (.cc (Record JepaWorldFrameworkProto.:                   [JepaProtoObjectType]
               JepaTelemetryCollector.:                    [JepaProtoObjectType]
               JepaGrammarSynthesizerPort.:                [JepaProtoObjectType]
               JepaSpeculativeCascadeProto.:               [JepaProtoObjectType]
               JepaSpeculativeTelemetryCollector.:         [JepaProtoObjectType]
               ClickDesktopTargetAction.:                  [JepaProtoObjectType]
               TypeStructuredTextAction.:                  [JepaProtoObjectType]
               EditWorkspaceAstAction.:                    [JepaProtoObjectType]
               ExecutePrivilegedSystemAction.:             [JepaProtoObjectType]
               jepa-framework-metrics:                     [JepaProcedureType]
               reset-jepa-framework-metrics!:              [JepaProcedureType]
               jepa-speculative-metrics:                   [JepaProcedureType]
               reset-jepa-speculative-metrics!:            [JepaProcedureType]
               create-jepa-world-runtime:                  [JepaProcedureType]
               jepa-world-attach-cartridge!:               [JepaProcedureType]
               jepa-world-attach-dred-hook!:               [JepaProcedureType]
               jepa-world-project-latent:                  [JepaProcedureType]
               jepa-world-energy-distance-milli:           [JepaProcedureType]
               jepa-world-compute-fwht-lanes:              [JepaProcedureType]
               jepa-world-coalesce-continuations!:         [JepaProcedureType]
               jepa-world-coalesce-staged-continuations!:  [JepaProcedureType]
               jepa-pareto-vector-admissible?:             [JepaProcedureType]
               jepa-pareto-strictly-better?:               [JepaProcedureType]
               jepa-world-step-or-eliminate!:              [JepaProcedureType]
               create-jepa-turn-graduator:                 [JepaProcedureType]
               jepa-execute-graduating-turn!:              [JepaProcedureType]
               jepa-world-evaluate-pareto-ladder:          [JepaProcedureType]
               create-jepa-ascent-provenance-engine:       [JepaProcedureType]
               jepa-ascent-record-fact!:                   [JepaProcedureType]
               jepa-ascent-record-derivation!:             [JepaProcedureType]
               jepa-ascent-bind-clause-fact!:              [JepaProcedureType]
               jepa-ascent-endorse-clause!:                [JepaProcedureType]
               jepa-ascent-retract-fact!:                  [JepaProcedureType]
               jepa-ascent-clause-unendorsed-tainted?:     [JepaProcedureType]
               jepa-ascent-clause-dred-retracted?:         [JepaProcedureType]
               jepa-duplex-ingest-differential-frame!:     [JepaProcedureType]
               jepa-duplex-ingest-ring-frame!:             [JepaProcedureType]
               jepa-duplex-preempt-and-rollback!:          [JepaProcedureType]
               jepa-duplex-dispatch-action!:               [JepaProcedureType]
               jepa-duplex-resume-approved-action!:        [JepaProcedureType]
               jepa-duplex-reject-suspended-action!:       [JepaProcedureType]
               jepa-world-predict-next-latent:             [JepaProcedureType]
               jepa-plan-multi-horizon-actions!:           [JepaProcedureType]
               create-jepa-duplex-session:                 [JepaProcedureType]
               create-jepa-duplex-session-registry:        [JepaProcedureType]
               reset-jepa-duplex-session-registry!:        [JepaProcedureType]
               resolve-jepa-duplex-session!:               [JepaProcedureType]
               jepa-session-park-or-dispatch-action!:      [JepaProcedureType]
               jepa-session-resume-approval!:              [JepaProcedureType]
               jepa-session-reject-approval!:              [JepaProcedureType]
               jepa-session-has-pending-approval?:         [JepaProcedureType]
               jepa-session-stationary-frame?:             [JepaProcedureType]
               jepa-session-l0-morphism-warm?:             [JepaProcedureType]
               jepa-world-compute-universal-fwht-lanes:    [JepaProcedureType]
               jepa-adapt-world-predictor-cone!:           [JepaProcedureType]
               jepa-consolidate-world-predictor-cone!:     [JepaProcedureType]
               jepa-plan-hierarchical-actions!:            [JepaProcedureType]
               jepa-export-universal-subgoal-capsule:      [JepaProcedureType]
               jepa-import-universal-subgoal-capsule!:     [JepaProcedureType]
               jepa-lookup-universal-subgoal-capsule:      [JepaProcedureType]
               jepa-score-speculative-draft-trajectory:    [JepaProcedureType]
               jepa-coalesce-speculative-draft-branches!:  [JepaProcedureType])
       identity: 'jepa/scope
       sealed: #t))
