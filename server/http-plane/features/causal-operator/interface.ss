;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Interface: `server/http-plane/features/causal-operator/interface.ss`
;;;
;;; Canonical Yuanxu Feature `(http-plane +causal-operator)`.

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        "objects.ss")

(export Feature
        (import: "types.ss")
        (import: "objects.ss"))

(.def Feature
  identity: '(http-plane +causal-operator)
  parent:   'http-plane
  requires: '()
  implied-modules: '()
  refine:   EnableCausalOperator
  contract: CausalOperatorScopeType
  scope-contract: CausalOperatorScopeType
  exports:  CausalOperatorExports)
