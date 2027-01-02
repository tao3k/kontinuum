;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Yuanxu Public Scope Interface for `Dev.paper` (`dev/paper/interface.ss`).
;;; Pure research-paper catalog scope (formal proofs live natively in Lean/FFI/`profiles/`).
(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))

(export Paper)

(.def Paper
  identity: 'paper
  tags: '(kontinuum kontinuum.layer.dev)
  core: (.o admissions: (.o)
            scope-contract: PaperScopeType
            exports: (.o monographs:       impl.monographs
                         lookup-monograph: impl.lookup-monograph
                         monograph-count:  impl.monograph-count
                         report:           impl.paper-report))
  features: (.o))
