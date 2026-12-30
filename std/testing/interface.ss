;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu module declaration for `Std.Testing`.

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        "objects.ss"
        (prefix-in "objects.ss" impl.))

(export Testing
        (import: "types.ss")
        (import: "objects.ss"))

(.def Testing
  identity: 'testing
  tags: '(kontinuum
          kontinuum.layer.std
          kontinuum.cap.poo-pbt
          kontinuum.cap.asymptotic-complexity-verifier
          kontinuum.cap.zero-alloc-microbench
          kontinuum.cap.declarative-live-testing-suite)
  core:
  (.o admissions: (.o)
      scope-contract: StdTestingScopeType
      exports:
      (.o prototypes: (.o algorithm-verification-spec: impl.AlgorithmVerificationSpec.
                          live-testing-suite-engine: impl.ScenarioTestingSuiteEngine.)
          types: (.o complexity-class-symbol: impl.ComplexityClassSymbol
                     verification-spec-contract: impl.VerificationSpecContract
                     admitted-route-symbol: impl.AdmittedRouteSymbol
                     scenario-server-target-contract: impl.ScenarioServerTargetContract
                     scenario-suite-manifest-contract: impl.ScenarioSuiteManifestContract
                     scenario-case-report-contract: impl.ScenarioCaseReportContract
                     scenario-suite-report-contract: impl.ScenarioSuiteReportContract
                     live-testing-suite-engine-contract: impl.ScenarioTestingSuiteEngineContract)
          normalize-complexity-class: impl.normalize-complexity-class
          verify-spec-in-test-suite!: impl.verify-spec-in-test-suite!
          admitted-route-string?: impl.admitted-route-string?
          load-scenario-fixture-suite: impl.load-scenario-fixture-suite
          run-scenario-fixture-suite!: impl.run-scenario-fixture-suite!
          format-scenario-suite-report: impl.format-scenario-suite-report
          run-scenario-fixture-suite-in-test-suite!: impl.run-scenario-fixture-suite-in-test-suite!))
  features: (.o))
