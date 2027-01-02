;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Objects for `(concurrency +event-latch)`.

(import (only-in :clan/poo/object .o object? force-object)
        (only-in :tao3k/kontinuum/std/ops/event-latch-ops
                 EventLatchCoordinator.
                 create-event-latch
                 event-latch-signal!
                 event-latch-close!
                 event-latch-wait-since!
                 event-latch-wait-predicate!
                 event-latch-wait-timeout!))

(export EventLatchExports EnableEventLatch)

(def EventLatchExports
  (.o (feature := 'event-latch)
      (implementation := 'zero-sleep-lockfree-completion-event-latch)
      (coordinator := EventLatchCoordinator.)
      (create-event-latch := create-event-latch)
      (event-latch-signal! := event-latch-signal!)
      (event-latch-close! := event-latch-close!)
      (event-latch-wait-since! := event-latch-wait-since!)
      (event-latch-wait-predicate! := event-latch-wait-predicate!)
      (event-latch-wait-timeout! := event-latch-wait-timeout!)))

(force-object EventLatchCoordinator.)
(force-object EventLatchExports)

(def (EnableEventLatch (inherited :~ object?))
  (let ((obj (.o (:: self inherited)
                 (event-latch := EventLatchExports))))
    (force-object obj)
    obj))
