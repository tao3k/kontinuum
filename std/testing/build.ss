;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Std.Testing`.
(import (only-in :clan/poo/object .def .o))

(.def Build
  defbuild-script:
  (.o spec:
      '("scenario-suite-contract"
        "scenario-suite-fixture"
        "scenario-suite-report"
        "scenario-suite-runner"
        "lean-equivalence-oracle"
        "semantic-judge"
        "types"
        "property-bench"
        "operator-bench"
        "conformance-funflow"
        "objects"
        "org-syntax"
        "syntax"
        "macros"
        "interface")))
