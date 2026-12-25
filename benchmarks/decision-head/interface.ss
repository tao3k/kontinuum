;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu module declaration for hardware-agnostic `Benchmarks.decision-head`.
;;; Hardware backends (Apple Silicon Metal, NVIDIA CUDA, etc.) are composed as
;;; `Profiles.platforms` `HardwareProfileConfigType` profiles via `.mix`.
;;; Excluded from default top-level production `build.ss` via `.make-spec-without`
;;; and built on demand via `build.ss --benchmarks`.

(import (only-in :clan/poo/object .def .o)
        (prefix-in "types.ss" t.)
        (prefix-in "objects.ss" impl.))

(export DecisionHeadBenchmarks)

(.def DecisionHeadBenchmarks
  identity: 'decision-head
  tags: '(kontinuum
          kontinuum.layer.benchmarks
          kontinuum.bench.decision-head
          kontinuum.bench.l1-l2-escalation
          kontinuum.bench.cold-start-packstore)
  core:
  (.o admissions: (.o)
      scope-contract: t.DecisionHeadBenchmarksScopeType
      exports:
      (.o suite: impl.DecisionHeadBenchmarkSuite.
          scenarios: (impl.list-decision-head-scenarios)))
  features: (.o))
