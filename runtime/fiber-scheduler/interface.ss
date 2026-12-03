;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export FiberScheduler)

(.def FiberScheduler
  identity: 'fiber-scheduler
  tags: '(kontinuum
          kontinuum.layer.runtime
          kontinuum.cap.fiber-smp
          kontinuum.cap.actor-nursery
          kontinuum.assurance.zero-leak)
  core:
  (.o admissions: (.o)
      scope-contract: FiberSchedulerScopeType
      exports:
      (export-impl-slots impl.
        fiber-backend-symbol
        run-nursery-cow-cancellation-scenario
        run-fiber-cow-decode-batch
        run-fiber-actor-tool-rpc
        fiber-nursery-report-spawned
        fiber-nursery-report-cancelled
        fiber-nursery-report-live-blocks-after
        fiber-nursery-report-zero-leak?
        fiber-decode-batch-report-branches
        fiber-decode-batch-report-tokens-generated
        fiber-decode-batch-report-mask-compliant?
        fiber-decode-batch-report-cow-saved-blocks
        fiber-decode-batch-report-live-blocks-after
        fiber-actor-rpc-report-calls
        fiber-actor-rpc-report-completed
        fiber-actor-rpc-report-context-preserved?))
  features: (.o))
