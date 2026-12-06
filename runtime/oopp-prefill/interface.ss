;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Standard Kontinuum Scope Module Facade for `runtime/oopp-prefill/`
;;; (`ADR-0097` Out-of-Order Pyramidal & Phase-Disaggregated Prefill, `REQ-EMMU-48`).

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))

(export OoppPrefill)

(.def OoppPrefill
  identity: 'oopp-prefill
  tags: '(kontinuum
          kontinuum.layer.runtime
          kontinuum.cap.oopp-prefill
          kontinuum.cap.pyramidal-prefill
          kontinuum.cap.hybrid-single-cb)
  core:
  (.o admissions: (.o)
      scope-contract: OoppPrefillScopeType
      exports:
      (.o make-oopp-prefill-scheduler: impl.make-oopp-prefill-scheduler
          oopp-register-layer-kind: impl.oopp-register-layer-kind
          oopp-layer-kind-count: impl.oopp-layer-kind-count
          plan-oopp-chunk: impl.plan-oopp-chunk
          slice-prompt-into-oopp-chunks: impl.slice-prompt-into-oopp-chunks
          plan-oopp-hybrid-schedule: impl.plan-oopp-hybrid-schedule
          verify-oopp-prefill-plan!: impl.verify-oopp-prefill-plan!
          prototypes: (.o boundary-contract: impl.OoppPrefillBoundaryContract.
                          scheduler: impl.OoppPrefillScheduler.)
          contracts: (.o scheduler: impl.OoppPrefillSchedulerContract
                         chunk-plan: impl.OoppChunkPlanType
                         hybrid-schedule: impl.OoppHybridScheduleType)))
  features: (.o))
