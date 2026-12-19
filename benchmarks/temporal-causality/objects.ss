;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu `Benchmarks.temporal-causality` Live Declarative Suite Prototype
;;; (`benchmarks/temporal-causality/objects.ss`, Ceiling XXXVI).
;;;
;;; Connects directly to an already-running OpenAI-compatible server via
;;; `Std.Testing` (`scenario-suite-runner.ss`) with ZERO server restarts when
;;; editing `fixtures/openai-temporal-causality/{suite.ss,dynamic-config.json,cases/*}`.

(import (only-in :clan/poo/object .def .mix .@ .call)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/scenario-suite-contract
        :tao3k/kontinuum/std/testing/scenario-suite-runner
        "types.ss"
        "complexity-ladder.ss")

(export
  +temporal-causality-fixture-dir+
  TemporalCausalityScenarioSuite.
  derive-temporal-causality-suite
  list-temporal-causality-case-ids
  (import: "complexity-ladder.ss"))

(def +temporal-causality-fixture-dir+
  "benchmarks/temporal-causality/fixtures/openai-temporal-causality")

(.def (TemporalCausalityScenarioSuite. self [])
  suite-id: 'temporal-causality-live-suite
  zero-ffi?: #t
  zero-restart-required?: #t
  fixture-dir: +temporal-causality-fixture-dir+
  target-model: "openjev-4b"
  protocol: 'openai
  load-manifest:
  (lambda ()
    (load-scenario-fixture-suite (.@ self fixture-dir)))
  run-against!:
  (lambda (target)
    (run-scenario-fixture-suite! target (load-scenario-fixture-suite (.@ self fixture-dir)))))

(def (derive-temporal-causality-suite overlay)
  (let ((derived (.mix overlay TemporalCausalityScenarioSuite.)))
    (unless (element? TemporalCausalitySuiteContract derived)
      (error "derived temporal-causality suite violates TemporalCausalitySuiteContract" derived))
    derived))

(def (list-temporal-causality-case-ids)
  '("Test1" "Test2" "Test3" "Test4" "Test5" "Test6"))
