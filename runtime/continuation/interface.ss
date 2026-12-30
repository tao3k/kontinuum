;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        "objects.ss")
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
      (.o continuation-backend-symbol: continuation-backend-symbol
          reset-thunk: reset-thunk
          shift-proc: shift-proc
          make-inference-prompt-tag: make-inference-prompt-tag
          call-with-prompt-tag: call-with-prompt-tag
          abort-to-prompt-tag: abort-to-prompt-tag
          shift-to-prompt-tag: shift-to-prompt-tag
          call-with-effect-barrier: call-with-effect-barrier
          with-inference-mark: with-inference-mark
          current-inference-marks: current-inference-marks
          make-linear-oneshot: make-linear-oneshot
          invoke-linear-oneshot!: invoke-linear-oneshot!
          promote-linear-oneshot!: promote-linear-oneshot!
          linear-oneshot-state: linear-oneshot-state
          linear-oneshot-consumed?: linear-oneshot-consumed?
          emit-token!: emit-token!
          fork-branches!: fork-branches!
          suspend-for-tool!: suspend-for-tool!
          backtrack!: backtrack!
          run-effect-loop: run-effect-loop
          run-mcts-cow-search: run-mcts-cow-search
          run-semantic-rollback-verification: run-semantic-rollback-verification
          run-nested-prompt-composition: run-nested-prompt-composition))
  features: '(control-sync-governor
              think-trap
              demand-ascent
              effect-handlers
              dual-slot-pipeline
              dag-effects))
