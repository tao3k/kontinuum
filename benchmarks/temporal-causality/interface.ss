;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu module declaration for `Benchmarks.temporal-causality`.
;;; Excluded from default top-level production `build.ss` via `.make-spec-without`
;;; and built on demand via `build.ss --benchmarks`.

(import (only-in :clan/poo/object .def .o)
        (prefix-in "types.ss" t.)
        (prefix-in "objects.ss" impl.))

(export TemporalCausalityBenchmarks)

(.def TemporalCausalityBenchmarks
  identity: 'temporal-causality
  tags: '(kontinuum
          kontinuum.layer.benchmarks
          kontinuum.bench.temporal-causality
          kontinuum.bench.declarative-live-suite)
  core:
  (.o admissions: (.o)
      scope-contract: t.TemporalCausalityBenchmarksScopeType
      exports:
      (.o suite: impl.TemporalCausalityScenarioSuite.
          fixture-dir: impl.+temporal-causality-fixture-dir+
          case-ids: (impl.list-temporal-causality-case-ids)))
  features: (.o))
