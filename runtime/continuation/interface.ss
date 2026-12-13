;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export Continuation)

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
      (export-impl-slots impl.
        continuation-backend-symbol
        reset-thunk
        shift-proc
        make-inference-prompt-tag
        call-with-prompt-tag
        abort-to-prompt-tag
        shift-to-prompt-tag
        call-with-effect-barrier
        with-inference-mark
        current-inference-marks
        make-linear-oneshot
        invoke-linear-oneshot!
        promote-linear-oneshot!
        linear-oneshot-state
        linear-oneshot-consumed?
        emit-token!
        fork-branches!
        suspend-for-tool!
        backtrack!
        run-effect-loop
        run-mcts-cow-search
        run-semantic-rollback-verification
        run-nested-prompt-composition))
  features: '(control-sync-governor
              think-trap
              demand-ascent
              effect-handlers
              dual-slot-pipeline
              dag-effects
              certified-orchestrator
              layer-stream-coherency))
