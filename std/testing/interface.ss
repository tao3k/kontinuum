;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu module declaration for `Std.Testing`.

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))

(export Testing)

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
                          live-testing-suite-engine: impl.LiveTestingSuiteEngine.)
          types: (.o complexity-class-symbol: impl.ComplexityClassSymbol
                     verification-spec-contract: impl.VerificationSpecContract
                     admitted-route-symbol: impl.AdmittedRouteSymbol
                     live-server-target-contract: impl.LiveServerTargetContract
                     live-suite-manifest-contract: impl.LiveSuiteManifestContract
                     live-case-report-contract: impl.LiveCaseReportContract
                     live-suite-report-contract: impl.LiveSuiteReportContract
                     live-testing-suite-engine-contract: impl.LiveTestingSuiteEngineContract)
          normalize-complexity-class: impl.normalize-complexity-class
          verify-spec-in-test-suite!: impl.verify-spec-in-test-suite!
          admitted-route-string?: impl.admitted-route-string?
          load-live-fixture-suite: impl.load-live-fixture-suite
          run-live-fixture-suite!: impl.run-live-fixture-suite!
          format-live-suite-report: impl.format-live-suite-report
          run-live-fixture-suite-in-test-suite!: impl.run-live-fixture-suite-in-test-suite!))
  features: (.o))
