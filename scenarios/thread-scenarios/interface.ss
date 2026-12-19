;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu module declaration for `Scenarios.thread-scenarios`
;;; (`scenarios/thread-scenarios/interface.ss`).

(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        (prefix-in "objects.ss" impl.))

(export ThreadScenarios)

(.def ThreadScenarios
  identity: 'thread-scenarios
  tags: '(kontinuum
          kontinuum.layer.scenario
          kontinuum.cap.thread-scenarios)
  core:
  (.o admissions: (.o)
      scope-contract: ThreadSchedulerScopeType
      exports:
      (export-impl-slots impl.
        thread-backend-symbol
        run-nursery-cow-cancellation-scenario
        run-thread-cow-decode-batch
        run-thread-rpc-scenario
        run-parallel-cow-scoring
        thread-nursery-report-spawned
        thread-nursery-report-cancelled
        thread-nursery-report-live-blocks-after
        thread-nursery-report-zero-leak?
        thread-decode-batch-report-branches
        thread-decode-batch-report-tokens-generated
        thread-decode-batch-report-mask-compliant?
        thread-decode-batch-report-cow-saved-blocks
        thread-decode-batch-report-live-blocks-after
        thread-rpc-report-calls
        thread-rpc-report-completed
        thread-rpc-report-context-preserved?
        thread-rpc-report-unified-thread-model?
        thread-parallel-report-tasks
        thread-parallel-report-completed
        thread-parallel-report-sum-check
        thread-parallel-report-live-blocks-after
        thread-parallel-report-zero-leak?))
  features: (.o))
