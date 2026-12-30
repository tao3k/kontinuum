;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        "objects.ss")
(export Concurrency
        (import: "types.ss")
        (import: "objects.ss"))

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
      (.o thread-runtime-kind: thread-runtime-kind
          control-runtime-kind: control-runtime-kind
          with-thread-nursery: with-thread-nursery
          spawn-in-nursery: spawn-in-nursery
          cancel-nursery!: cancel-nursery!
          nursery-is-cancelled?: nursery-is-cancelled?
          parallel-range: parallel-range
          parallel-map-list: parallel-map-list
          make-fx-counter: make-fx-counter
          fx-counter-ref: fx-counter-ref
          fx-counter-set!: fx-counter-set!
          fx-counter-cas!: fx-counter-cas!
          fx-counter-add!: fx-counter-add!
          fx-counter-max!: fx-counter-max!
          make-oneshot-cell: make-oneshot-cell
          oneshot-cell-state: oneshot-cell-state
          oneshot-cell-claim!: oneshot-cell-claim!
          oneshot-cell-promote!: oneshot-cell-promote!
          call-with-control-barrier: call-with-control-barrier))
  features: '(actor-coordination
              adaptive-actor-plan
              actor-dispatch-pool
              adaptive-actor-supervisor
              actor-worker-pool
              worker-io-lane
              actor-continuation-lane
              actor-executor
              event-latch
              oneshot-io-ticket
              topic-directory))
