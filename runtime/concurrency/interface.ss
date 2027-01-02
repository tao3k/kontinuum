;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        "objects.ss"
        (prefix-in "objects.ss" impl.))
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
      (.o thread-runtime-kind: impl.thread-runtime-kind
          control-runtime-kind: impl.control-runtime-kind
          with-thread-nursery: impl.with-thread-nursery
          spawn-in-nursery: impl.spawn-in-nursery
          cancel-nursery!: impl.cancel-nursery!
          nursery-is-cancelled?: impl.nursery-is-cancelled?
          parallel-range: impl.parallel-range
          parallel-map-list: impl.parallel-map-list
          make-fx-counter: impl.make-fx-counter
          fx-counter-ref: impl.fx-counter-ref
          fx-counter-set!: impl.fx-counter-set!
          fx-counter-cas!: impl.fx-counter-cas!
          fx-counter-add!: impl.fx-counter-add!
          fx-counter-max!: impl.fx-counter-max!
          make-oneshot-cell: impl.make-oneshot-cell
          oneshot-cell-state: impl.oneshot-cell-state
          oneshot-cell-claim!: impl.oneshot-cell-claim!
          oneshot-cell-promote!: impl.oneshot-cell-promote!
          call-with-control-barrier: impl.call-with-control-barrier))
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
