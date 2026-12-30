;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Stateless Compiler Interface for `Compiler.Abi`.
(import (only-in :clan/poo/object .def .o)
        "types.ss"
        "objects.ss"
        (prefix-in "spec-tables.ss" spec.)
        (prefix-in "c-ast.ss" cast.))
(export CompilerAbi
        (import: "types.ss")
        (import: "objects.ss"))

(.def CompilerAbi
  identity: 'abi
  tags: '(kontinuum
          kontinuum.layer.compiler
          kontinuum.cap.abi-spec-tables)
  core:
  (.o admissions: (.o)
      scope-contract: CompilerAbiScopeType
      exports:
      (.o dag-flag-specs-valid?:         spec.dag-flag-specs-valid?
          model-prop-ffi-specs-valid?:   spec.model-prop-ffi-specs-valid?
          spec-limit-specs-valid?:       spec.spec-limit-specs-valid?
          dtype-capability-specs-valid?: spec.dtype-capability-specs-valid?
          lookup-dag-flag-spec:          spec.lookup-dag-flag-spec
          lookup-spec-limit:             spec.lookup-spec-limit
          lookup-dtype-capability-spec:  spec.lookup-dtype-capability-spec
          c-header->c-tree:              cast.c-header->c-tree
          render-c-ast:                  cast.render-c-ast))
  features: (.o))
