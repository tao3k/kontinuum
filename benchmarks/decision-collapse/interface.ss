;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Loader Owner for `Benchmarks.decision-collapse`.
;;; Mounted under `Benchmarks` in root `init.ss`, excluded from default
;;; production builds via `.make-spec-without mounts: '(Proofs Server Benchmarks)`,
;;; and compiled/qualified on demand via `.make-spec-for mounts: '(Benchmarks)`.

(import (only-in :clan/poo/object .def .o)
        (prefix-in "types.ss" t.)
        (prefix-in "objects.ss" impl.))

(export DecisionCollapseBenchmarks)

(.def DecisionCollapseBenchmarks
  identity: 'decision-collapse
  tags: '(kontinuum
          kontinuum.layer.benchmark
          kontinuum.benchmark.llm-task
          kontinuum.cap.decision-collapse-benchmarks)
  core:
  (.o admissions: (.o)
      scope-contract: t.BenchmarkScopeType
      exports:
      (.o BenchmarkCategorySymbol: t.BenchmarkCategorySymbol
          DecisionCollapseScenarioContract: t.DecisionCollapseScenarioContract
          DecisionCollapseReceiptContract: t.DecisionCollapseReceiptContract
          DecisionCollapseSuiteContract: t.DecisionCollapseSuiteContract
          BenchmarkScopeType: t.BenchmarkScopeType
          DecisionCollapseBenchmarkSuite.: impl.DecisionCollapseBenchmarkSuite.
          derive-benchmark-scenario: impl.derive-benchmark-scenario
          list-registered-benchmark-scenarios: impl.list-registered-benchmark-scenarios
          filter-benchmark-scenarios: impl.filter-benchmark-scenarios
          run-synthetic-three-tier-collapse-benchmark: impl.run-synthetic-three-tier-collapse-benchmark))
  features: (.o))
