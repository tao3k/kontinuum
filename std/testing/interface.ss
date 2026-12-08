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
          kontinuum.cap.zero-alloc-microbench)
  core:
  (.o admissions: (.o)
      scope-contract: StdTestingScopeType
      exports:
      (.o prototypes: (.o algorithm-verification-spec: impl.AlgorithmVerificationSpec.)
          types: (.o complexity-class-symbol: impl.ComplexityClassSymbol
                     verification-spec-contract: impl.VerificationSpecContract)
          normalize-complexity-class: impl.normalize-complexity-class
          verify-spec-in-test-suite!: impl.verify-spec-in-test-suite!))
  features: (.o))
