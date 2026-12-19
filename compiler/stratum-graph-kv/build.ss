;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Compiler.StratumGraphKv`.
;;; Stateless C4 linearization, canonical wire projection, Ascent Datalog
;;; analysis, agent shield, and compiler sync governor. All stateful
;;; Graph-EMMU-KV lifecycle lives exclusively in `runtime/emmu-kv/`.
(import (only-in :clan/poo/object .def .o))

(.def Build
  defbuild-script:
  (.o spec:
      '("features/compiler-sync-governor/types"
        "types"
        "features/compiler-sync-governor/interface"
        "interface"
        "features/compiler-sync-governor/objects"
        "compiler-sync-governor"
        "core"
        "context-algebra-ir"
        "agent-shield"
        "ascent-engine"
        "objects")))
