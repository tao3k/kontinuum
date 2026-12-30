;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        "objects.ss"
        (prefix-in "objects.ss" impl.))
(export CompilerEvolution
        (import: "types.ss")
        (import: "objects.ss"))

(.def CompilerEvolution
  identity: 'evolution
  tags: '(kontinuum
          kontinuum.layer.compiler
          kontinuum.cap.compiler-evolution
          kontinuum.cap.ascent-dusa
          kontinuum.cap.bitemporal-bypass
          kontinuum.assurance.batch-invariant)
  core:
  (.o admissions: (.o)
      scope-contract: CompilerEvolutionScopeType
      exports:
      (export-impl-slots impl.
        make-producer-digest
        make-candidate-envelope
        make-kv-root-descriptor
        make-bitemporal-cut
        make-temporal-event
        make-causal-evidence-node
        make-epoch-reply
        producer-digest-equal?
        kv-prefix-reusable?
        causal-cone-dirty?
        may-promote-causal-evidence?
        dusa-solve-evolution-routes
        dusa-solve-marlin-tiers
        evaluate-marlin-query-tier
        make-epoch-store
        epoch-store-current
        epoch-store-healthy?
        epoch-store-trip-fault!
        epoch-store-recreate-worker!
        admit-candidate-envelope!
        actor-epoch-adopt!
        qualification-receipt-selected-route
        qualification-receipt-admissible-routes
        qualification-receipt-published-epoch
        qualification-receipt-status
        marlin-tier-decision-selected-tier
        marlin-tier-decision-admissible-tiers
        marlin-tier-decision-cone-dirty?
        marlin-tier-decision-thinking-tokens
        marlin-tier-decision-tokens-saved
        marlin-tier-decision-bypass-payload
        qualify-metal-rmsnorm-candidate!
        qualify-metal-q4-gemm-candidate!
        reset-metal-eval-worker!
        metal-qualification-result-status
        metal-qualification-result-exact-0ulp?
        metal-qualification-result-weight-intact?
        metal-qualification-result-worker-healthy?
        metal-qualification-result-compile-us
        metal-qualification-result-baseline-us
        metal-qualification-result-candidate-us
        make-context-graph-evidence
        make-evidence-weights
        make-candidate-metrics
        broken-evidence-edges
        calibrate-self-evolution-candidate
        rank-admissible-candidates
        calibration-report-verdict
        calibration-report-admissible-verdicts
        calibration-report-hallucination-caught?
        calibration-report-effective-score
        calibration-report-broken-edges
        calibration-report-dusa-provenance
        bitemporal-cut->lab-axes
        audit-calibration-with-lab-lineage
        admit-quarantined-evidence-promotion
        quarantine-promotion-result-promoted?
        quarantine-promotion-result-reason
        quarantine-promotion-result-memory-tier
        quarantine-promotion-result-recalled-count
        admit-governed-kv-prefix
        reconcile-marlin-epoch-dispatch
        marlin-dispatch-reconciliation-dispatch-admitted?
        marlin-dispatch-reconciliation-abi-vector-len
        marlin-dispatch-reconciliation-reconciled?
        marlin-dispatch-reconciliation-reason
        marlin-dispatch-reconciliation-fencing-epoch))
  features: (.o))
