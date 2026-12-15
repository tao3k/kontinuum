;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Compiler.StratumGraphKv`.
(import (only-in :clan/poo/object .def .o))

(.def Build
  defbuild-script:
  (.o spec:
      '("features/compiler-sync-governor/types"
        "types"
        "features/compiler-sync-governor/interface"
        "interface"
        "features/compiler-sync-governor/objects"
        "objects"
        "compiler-sync-governor"
        "core"
        "context-algebra-ir"
        "agent-shield"
        "ascent-engine"
        "relations")))
