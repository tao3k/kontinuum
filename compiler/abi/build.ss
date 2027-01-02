;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Compiler.Abi`.
(import (only-in :clan/poo/object .def .o))

(.def Build
  defbuild-script:
  (.o spec:
      '("c-ast-core"
        "c-ast"
        "c/npu-audit"
        "c/audit-resources"
        "c/audit"
        "c/grammar"
        "c/tree"
        "c/parser"
        "gpu-dsl"
        "gvm-c-inline"
        "interface-macro"
        "spec-tables"
        "types"
        "objects"
        "interface"
        "c/parser-test")))
