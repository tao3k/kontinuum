;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export Continuation)

(.def Continuation
  identity: 'continuation
  tags: '(kontinuum
          kontinuum.layer.runtime
          kontinuum.cap.continuation)
  core:
  (.o admissions: (.o)
      scope-contract: ContinuationScopeType
      exports:
      (.o reset-thunk: impl.reset-thunk
          shift-proc: impl.shift-proc
          emit-token!: impl.emit-token!
          fork-branches!: impl.fork-branches!
          suspend-for-tool!: impl.suspend-for-tool!
          backtrack!: impl.backtrack!
          run-effect-loop: impl.run-effect-loop))
  features: (.o))
