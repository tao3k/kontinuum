;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Types: `runtime/concurrency/features/event-latch/types.ss`
;;;
;;; Zero-Mutex, Zero-Condvar, Zero-`thread-sleep!` native Gerbil-Actor
;;; Completion-Chain `EventLatch` (`REQ-DELC-61`).
;;; Pure-Scheme, ZERO C/FFI, ZERO `Any`.

(import (only-in :tao3k/kontinuum/std/contracts/types
                 make-feature-scope-contract))

(export
  (struct-out event-latch)
  EventLatchFeatureContract)

(declare (block) (standard-bindings) (extended-bindings))

;; Lock-free monotonic epoch + atomic completion-swap latch.
;; Waiters capture `comp-box` BEFORE observing `closed-box` & `epoch-box`,
;; guaranteeing zero lost wakeups across arbitrary fan-out interleavings without
;; a single mutex, condvar, or `(thread-sleep! ...)`.
(defstruct event-latch
  ((name        : :symbol)
   (epoch-box   : :t)     ;; `atomic-fxbox` monotonic signal generation
   (closed-box  : :t)     ;; `atomic-fxbox` 0 = open, 1 = closed
   (comp-box    : :t)     ;; `atomic-box` holding current pending `:std/sync/completion`
   (signals-box : :t)     ;; `atomic-fxbox` total signal count
   (wakeups-box : :t))    ;; `atomic-fxbox` total waiter wakeups
  final: #t)

(def EventLatchFeatureContract
  (make-feature-scope-contract
    'concurrency/event-latch-feature
    'event-latch
    'event-latch
    'zero-sleep-lockfree-completion-event-latch
    required-export-slot: 'coordinator))
