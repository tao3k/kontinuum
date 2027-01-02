;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Runtime.Continuation`.
(import (only-in :clan/poo/object .def .o))

(.def Build
  defbuild-script:
  (.o spec:
      '("control-sync-governor"
        "features/control-sync-governor/interface"
        "features/control-sync-governor/objects"
        "features/control-sync-governor/types"
        "features/dag-effects/interface"
        "features/dag-effects/objects"
        "features/dag-effects/types"
        "features/demand-ascent/interface"
        "features/demand-ascent/objects"
        "features/demand-ascent/types"
        "features/dual-slot-pipeline/interface"
        "features/dual-slot-pipeline/objects"
        "features/dual-slot-pipeline/types"
        "features/effect-handlers/adapter"
        "features/effect-handlers/telemetry-state"
        "features/effect-handlers/handlers"
        "features/effect-handlers/interface"
        "features/effect-handlers/objects"
        "features/effect-handlers/syntax"
        "features/effect-handlers/types"
        "features/think-trap/governor"
        "features/think-trap/interface"
        "features/think-trap/objects"
        "features/think-trap/types"
        "funcs"
        "interface"
        "objects"
        "types"
        "features/demand-ascent/engine"
        "features/dag-effects/effects"
        "features/dual-slot-pipeline/pipeline")))
