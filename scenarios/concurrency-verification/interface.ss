;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export ConcurrencyVerification)

(.def ConcurrencyVerification
  identity: 'concurrency-verification
  tags: '(kontinuum
          kontinuum.layer.verification
          kontinuum.cap.actor
          kontinuum.cap.control
          kontinuum.cap.atomic)
  core:
  (.o admissions: (.o)
      scope-contract: ConcurrencyVerificationScopeType
      exports:
      (export-impl-slots impl.
        run-actor-nursery-cow-storm
        run-control-atomic-stress
        probe-oneshot-barrier-precheck
        actor-nursery-report-actors-spawned
        actor-nursery-report-sync-rpcs-completed
        actor-nursery-report-async-rpcs-completed
        actor-nursery-report-timed-out-abandoned
        actor-nursery-report-context-preserved?
        actor-nursery-report-zero-orphans?
        actor-nursery-report-zero-leak?
        control-atomic-report-oneshot-winners
        control-atomic-report-oneshot-rejected
        control-atomic-report-consumed-promotion-blocked?
        control-atomic-report-barrier-blocked-capture?
        control-atomic-report-multishot-cow-branches
        control-atomic-report-tail-effects-executed
        control-atomic-report-zero-leak?
        barrier-precheck-report-verdict))
  features: (.o))
