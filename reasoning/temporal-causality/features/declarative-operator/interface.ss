;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Interface: `reasoning/temporal-causality/features/declarative-operator/interface.ss`
;;;
;;; Canonical Yuanxu Feature `(temporal-causality +declarative-operator)`.

(import (only-in :clan/poo/object .def .o)
        "./types.ss"
        "./objects.ss"
        (prefix-in "./objects.ss" impl.))

(export Feature (import: "./types.ss") (import: "./objects.ss"))

(.def Feature
  identity: '(temporal-causality +declarative-operator)
  parent:   'temporal-causality
  scope-contract: DeclarativeOperatorScopeType
  exports:
  (.o operator:                                DeclarativeCausalOperator.
      derive-declarative-causal-operator:      impl.derive-declarative-causal-operator
      compute-declarative-schema-digest:       impl.compute-declarative-schema-digest
      build-declarative-operator-schema:       impl.build-declarative-operator-schema
      schema-compile-system-prompt:            impl.schema-compile-system-prompt
      schema-compile-lift-stop-predicate:      impl.schema-compile-lift-stop-predicate
      schema-slots-grounded?:                  impl.schema-slots-grounded?
      schema-parse-structured-lift-line:       impl.schema-parse-structured-lift-line
      schema-parse-structured-abduct-line:     impl.schema-parse-structured-abduct-line
      schema-check-universal-rank3-immutability: impl.schema-check-universal-rank3-immutability
      schema-check-universal-abduction-budget: impl.schema-check-universal-abduction-budget
      schema-verify-rendered-text-invariants:  impl.schema-verify-rendered-text-invariants))
