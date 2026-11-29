;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export LiveEvolution)

(.def LiveEvolution
  identity: 'live-evolution
  tags: '(kontinuum
          kontinuum.layer.compiler
          kontinuum.cap.live-evolution
          kontinuum.cap.ascent-dusa
          kontinuum.cap.bitemporal-bypass
          kontinuum.assurance.batch-invariant)
  core:
  (.o admissions: (.o)
      scope-contract: LiveEvolutionScopeType
      exports:
      (.o make-producer-digest: impl.make-producer-digest
          make-candidate-envelope: impl.make-candidate-envelope
          make-kv-root-descriptor: impl.make-kv-root-descriptor
          make-bitemporal-cut: impl.make-bitemporal-cut
          make-temporal-event: impl.make-temporal-event
          make-causal-evidence-node: impl.make-causal-evidence-node
          make-epoch-reply: impl.make-epoch-reply
          producer-digest-equal?: impl.producer-digest-equal?
          kv-prefix-reusable?: impl.kv-prefix-reusable?
          causal-cone-dirty?: impl.causal-cone-dirty?
          may-promote-causal-evidence?: impl.may-promote-causal-evidence?
          dusa-solve-evolution-routes: impl.dusa-solve-evolution-routes
          dusa-solve-marlin-tiers: impl.dusa-solve-marlin-tiers
          evaluate-marlin-query-tier: impl.evaluate-marlin-query-tier
          make-epoch-store: impl.make-epoch-store
          epoch-store-current: impl.epoch-store-current
          epoch-store-healthy?: impl.epoch-store-healthy?
          epoch-store-trip-fault!: impl.epoch-store-trip-fault!
          epoch-store-recreate-worker!: impl.epoch-store-recreate-worker!
          admit-candidate-envelope!: impl.admit-candidate-envelope!
          actor-epoch-adopt!: impl.actor-epoch-adopt!
          qualification-receipt-selected-route: impl.qualification-receipt-selected-route
          qualification-receipt-admissible-routes: impl.qualification-receipt-admissible-routes
          qualification-receipt-published-epoch: impl.qualification-receipt-published-epoch
          qualification-receipt-status: impl.qualification-receipt-status
          marlin-tier-decision-selected-tier: impl.marlin-tier-decision-selected-tier
          marlin-tier-decision-admissible-tiers: impl.marlin-tier-decision-admissible-tiers
          marlin-tier-decision-cone-dirty?: impl.marlin-tier-decision-cone-dirty?
          marlin-tier-decision-thinking-tokens: impl.marlin-tier-decision-thinking-tokens
          marlin-tier-decision-tokens-saved: impl.marlin-tier-decision-tokens-saved
          marlin-tier-decision-bypass-payload: impl.marlin-tier-decision-bypass-payload
          qualify-metal-rmsnorm-candidate!: impl.qualify-metal-rmsnorm-candidate!
          qualify-metal-q4-gemm-candidate!: impl.qualify-metal-q4-gemm-candidate!
          reset-metal-eval-worker!: impl.reset-metal-eval-worker!
          metal-qualification-result-status: impl.metal-qualification-result-status
          metal-qualification-result-exact-0ulp?: impl.metal-qualification-result-exact-0ulp?
          metal-qualification-result-weight-intact?: impl.metal-qualification-result-weight-intact?
          metal-qualification-result-worker-healthy?: impl.metal-qualification-result-worker-healthy?
          metal-qualification-result-compile-us: impl.metal-qualification-result-compile-us
          metal-qualification-result-baseline-us: impl.metal-qualification-result-baseline-us
          metal-qualification-result-candidate-us: impl.metal-qualification-result-candidate-us
          make-context-graph-evidence: impl.make-context-graph-evidence
          make-evidence-weights: impl.make-evidence-weights
          make-candidate-metrics: impl.make-candidate-metrics
          broken-evidence-edges: impl.broken-evidence-edges
          calibrate-self-evolution-candidate: impl.calibrate-self-evolution-candidate
          rank-admissible-candidates: impl.rank-admissible-candidates
          calibration-report-verdict: impl.calibration-report-verdict
          calibration-report-admissible-verdicts: impl.calibration-report-admissible-verdicts
          calibration-report-hallucination-caught?: impl.calibration-report-hallucination-caught?
          calibration-report-effective-score: impl.calibration-report-effective-score
          calibration-report-broken-edges: impl.calibration-report-broken-edges
          calibration-report-dusa-provenance: impl.calibration-report-dusa-provenance
          bitemporal-cut->lab-axes: impl.bitemporal-cut->lab-axes
          audit-calibration-with-lab-lineage: impl.audit-calibration-with-lab-lineage
          admit-quarantined-evidence-promotion: impl.admit-quarantined-evidence-promotion
          quarantine-promotion-result-promoted?: impl.quarantine-promotion-result-promoted?
          quarantine-promotion-result-reason: impl.quarantine-promotion-result-reason
          quarantine-promotion-result-memory-tier: impl.quarantine-promotion-result-memory-tier
          quarantine-promotion-result-recalled-count: impl.quarantine-promotion-result-recalled-count
          admit-governed-kv-prefix: impl.admit-governed-kv-prefix
          reconcile-marlin-epoch-dispatch: impl.reconcile-marlin-epoch-dispatch
          marlin-dispatch-reconciliation-dispatch-admitted?: impl.marlin-dispatch-reconciliation-dispatch-admitted?
          marlin-dispatch-reconciliation-abi-vector-len: impl.marlin-dispatch-reconciliation-abi-vector-len
          marlin-dispatch-reconciliation-reconciled?: impl.marlin-dispatch-reconciliation-reconciled?
          marlin-dispatch-reconciliation-reason: impl.marlin-dispatch-reconciliation-reason
          marlin-dispatch-reconciliation-fencing-epoch: impl.marlin-dispatch-reconciliation-fencing-epoch))
  features: (.o))
