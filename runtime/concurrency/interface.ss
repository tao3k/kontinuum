;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export Concurrency)

(.def Concurrency
  identity: 'concurrency
  tags: '(kontinuum
          kontinuum.layer.runtime
          kontinuum.cap.threads
          kontinuum.cap.control
          kontinuum.cap.atomic)
  core:
  (.o admissions: (.o)
      scope-contract: ConcurrencyScopeType
      exports:
      (export-impl-slots impl.
        thread-runtime-kind
        control-runtime-kind
        with-thread-nursery
        spawn-in-nursery
        cancel-nursery!
        nursery-is-cancelled?
        parallel-range
        parallel-map-list
        make-fx-counter
        fx-counter-ref
        fx-counter-set!
        fx-counter-cas!
        fx-counter-add!
        fx-counter-max!
        make-oneshot-cell
        oneshot-cell-state
        oneshot-cell-claim!
        oneshot-cell-promote!
        call-with-control-barrier))
  features: '(actor-coordination
              adaptive-actor-plan
              actor-dispatch-pool
              adaptive-actor-supervisor
              actor-worker-pool
              worker-io-lane
              fiber-continuation-lane
              actor-executor
              event-latch
              topic-directory
              spec-egress-broker
              quant-dispatch))
