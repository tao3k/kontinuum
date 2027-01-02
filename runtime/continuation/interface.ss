;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        "objects.ss"
        (prefix-in "objects.ss" impl.))
(export Continuation
        (import: "types.ss")
        (import: "objects.ss"))

(.def Continuation
  identity: 'continuation
  tags: '(kontinuum
          kontinuum.layer.runtime
          kontinuum.cap.continuation
          kontinuum.cap.control
          kontinuum.cap.atomic)
  core:
  (.o admissions: (.o)
      scope-contract: ContinuationScopeType
      exports:
      (.o continuation-backend-symbol: impl.continuation-backend-symbol
          reset-thunk: impl.reset-thunk
          shift-proc: impl.shift-proc
          make-inference-prompt-tag: impl.make-inference-prompt-tag
          call-with-prompt-tag: impl.call-with-prompt-tag
          abort-to-prompt-tag: impl.abort-to-prompt-tag
          shift-to-prompt-tag: impl.shift-to-prompt-tag
          call-with-effect-barrier: impl.call-with-effect-barrier
          with-inference-mark: impl.with-inference-mark
          current-inference-marks: impl.current-inference-marks
          make-linear-oneshot: impl.make-linear-oneshot
          invoke-linear-oneshot!: impl.invoke-linear-oneshot!
          promote-linear-oneshot!: impl.promote-linear-oneshot!
          linear-oneshot-state: impl.linear-oneshot-state
          linear-oneshot-consumed?: impl.linear-oneshot-consumed?
          emit-token!: impl.emit-token!
          fork-branches!: impl.fork-branches!
          suspend-for-tool!: impl.suspend-for-tool!
          backtrack!: impl.backtrack!
          run-effect-loop: impl.run-effect-loop
          run-mcts-cow-search: impl.run-mcts-cow-search
          run-semantic-rollback-verification: impl.run-semantic-rollback-verification
          run-nested-prompt-composition: impl.run-nested-prompt-composition))
  features: '(control-sync-governor
              think-trap
              demand-ascent
              effect-handlers
              dual-slot-pipeline
              dag-effects))
