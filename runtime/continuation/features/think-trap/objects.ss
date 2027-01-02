;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Objects for `Runtime.continuation` Feature (`+think-trap`).

(import (only-in :clan/poo/object .def .o .mix)
        "governor.ss")

(export
  think-trap-feature
  EnableThinkTrap)

(.def think-trap-feature
  feature: 'think-trap
  implementation: 'delimited-continuation-think-trap-governor
  governor: ThinkTrapRuntimeGovernor.)

(def (EnableThinkTrap scope)
  (.mix (.o think-trap: think-trap-feature)
        scope))
