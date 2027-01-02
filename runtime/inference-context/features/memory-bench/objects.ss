;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Authority POO Objects for `Runtime.InferenceContext` Feature (`+memory-bench`).
;;; Complete paper-faithful benchmark framework (`MEME arXiv:2605.12477v3` &
;;; `LongMemEval-V2 arXiv:2605.12493v1`) + strictly blind `MemorySystemUnderTest.`
;;; adapters + composable POO Difficulty Escalators, delegating ALL Reasoning
;;; Policies directly to Memory (`ZeroFoldHierarchicalGqlPlanner.` + `MemoryReasoningPolicy.`)!

(import (only-in :clan/poo/object .def .o .mix)
        "../org-gql-context/zero-fold-hierarchical-gql-planner.ss"
        "../org-gql-context/pyramidal-monoid-directory-router.ss"
        "../org-gql-context/epistemic-dred-ledger.ss"
        "./types.ss"
        "./suite-protocol.ss"
        "./lmev2-trajectory-monoid-index.ss"
        "./longmemeval-v2-suite.ss"
        "./meme-suite.ss"
        "./difficulty-escalators.ss"
        "./kontinuum-memory-system.ss"
        "./benchmark-runner.ss")

(export
  (import: "../org-gql-context/zero-fold-hierarchical-gql-planner.ss")
  (import: "../org-gql-context/pyramidal-monoid-directory-router.ss")
  (import: "../org-gql-context/epistemic-dred-ledger.ss")
  (import: "./types.ss")
  (import: "./suite-protocol.ss")
  (import: "./lmev2-trajectory-monoid-index.ss")
  (import: "./longmemeval-v2-suite.ss")
  (import: "./meme-suite.ss")
  (import: "./difficulty-escalators.ss")
  (import: "./kontinuum-memory-system.ss")
  (import: "./benchmark-runner.ss")
  MemoryBenchFeature.
  memory-bench-feature
  EnableMemoryBench)

(.def MemoryBenchFeature.
  feature-id:                'memory-bench
  longmemeval-v2-suite:      LongMemEvalV2Suite.
  meme-suite:                MemeEvolvingSuite.
  apex-escalators:           KontinuumApexDifficultyBundle.
  kontinuum-blind-system:    KontinuumOrgGqlMemorySystem.
  in-context-baseline:       InContextBaselineMemorySystem.
  no-retrieval-baseline:     NoRetrievalBaselineMemorySystem.
  memory-planner:            ZeroFoldHierarchicalGqlPlanner.
  reasoning-policy:          MemoryReasoningPolicy.)

(.def memory-bench-feature
  feature:        'memory-bench
  implementation: 'poo-extensible-full-paper-faithful-lmev2-meme-bench-framework
  memory-bench:   MemoryBenchFeature.)

(def (EnableMemoryBench scope)
  (.mix (.o memory-bench: memory-bench-feature)
        scope))
