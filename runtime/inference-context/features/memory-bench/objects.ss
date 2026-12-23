;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Authority POO Objects for `Runtime.InferenceContext` Feature (`+memory-bench`).
;;; Thin benchmark & escalator suite layer delegating execution directly to
;;; Memory (`ZeroFoldHierarchicalGqlPlanner.` + `MemoryReasoningPolicy.`)!

(import (only-in :clan/poo/object .def .o .mix)
        "../org-gql-context/zero-fold-hierarchical-gql-planner.ss"
        "./types.ss"
        "./suite-protocol.ss"
        "./longmemeval-v2-suite.ss"
        "./meme-suite.ss"
        "./difficulty-escalators.ss")

(export
  (import: "../org-gql-context/zero-fold-hierarchical-gql-planner.ss")
  (import: "./types.ss")
  (import: "./suite-protocol.ss")
  (import: "./longmemeval-v2-suite.ss")
  (import: "./meme-suite.ss")
  (import: "./difficulty-escalators.ss")
  MemoryBenchFeature.
  memory-bench-feature
  EnableMemoryBench)

(.def MemoryBenchFeature.
  feature-id:            'memory-bench
  longmemeval-v2-suite:  LongMemEvalV2Suite.
  meme-suite:            MemeEvolvingSuite.
  apex-escalators:       KontinuumApexDifficultyBundle.
  memory-planner:        ZeroFoldHierarchicalGqlPlanner.
  reasoning-policy:      MemoryReasoningPolicy.)

(.def memory-bench-feature
  feature:        'memory-bench
  implementation: 'poo-extensible-lmev2-meme-difficulty-escalated-bench
  memory-bench:   MemoryBenchFeature.)

(def (EnableMemoryBench scope)
  (.mix (.o memory-bench: memory-bench-feature)
        scope))
