;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export ThreadScheduler)

(.def ThreadScheduler
  identity: 'thread-scheduler
  tags: '(kontinuum
          kontinuum.layer.runtime
          kontinuum.cap.threads
          kontinuum.cap.atomic
          kontinuum.assurance.zero-leak)
  core:
  (.o admissions: (.o)
      scope-contract: ThreadSchedulerScopeType
      exports:
      (.o thread-backend-symbol: impl.thread-backend-symbol
          run-nursery-cow-cancellation-scenario: impl.run-nursery-cow-cancellation-scenario
          run-thread-cow-decode-batch: impl.run-thread-cow-decode-batch
          run-thread-rpc-scenario: impl.run-thread-rpc-scenario
          run-parallel-cow-scoring: impl.run-parallel-cow-scoring
          thread-nursery-report-spawned: impl.thread-nursery-report-spawned
          thread-nursery-report-cancelled: impl.thread-nursery-report-cancelled
          thread-nursery-report-live-blocks-after: impl.thread-nursery-report-live-blocks-after
          thread-nursery-report-zero-leak?: impl.thread-nursery-report-zero-leak?
          thread-decode-batch-report-branches: impl.thread-decode-batch-report-branches
          thread-decode-batch-report-tokens-generated: impl.thread-decode-batch-report-tokens-generated
          thread-decode-batch-report-mask-compliant?: impl.thread-decode-batch-report-mask-compliant?
          thread-decode-batch-report-cow-saved-blocks: impl.thread-decode-batch-report-cow-saved-blocks
          thread-decode-batch-report-live-blocks-after: impl.thread-decode-batch-report-live-blocks-after
          thread-rpc-report-calls: impl.thread-rpc-report-calls
          thread-rpc-report-completed: impl.thread-rpc-report-completed
          thread-rpc-report-context-preserved?: impl.thread-rpc-report-context-preserved?
          thread-rpc-report-unified-thread-model?: impl.thread-rpc-report-unified-thread-model?
          thread-parallel-report-tasks: impl.thread-parallel-report-tasks
          thread-parallel-report-completed: impl.thread-parallel-report-completed
          thread-parallel-report-sum-check: impl.thread-parallel-report-sum-check
          thread-parallel-report-live-blocks-after: impl.thread-parallel-report-live-blocks-after
          thread-parallel-report-zero-leak?: impl.thread-parallel-report-zero-leak?))
  features: (.o))
