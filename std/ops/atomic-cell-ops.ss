;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Tier-1 lock-free atomic fixnum counters and 3-state one-shot continuation
;;; cells (`live`, `consumed`, `multishot`) backed unconditionally by native
;;; Gerbil `:std/sync/atomic` (Lean 4 Theorem 64).
;;;
;;; Strictly ZERO Kontinuum upward imports, ZERO C/FFI, ZERO raw mutexes.

(import :std/sync/atomic)

(export make-fx-counter
        fx-counter-ref
        fx-counter-set!
        fx-counter-cas!
        fx-counter-add!
        fx-counter-max!
        make-oneshot-cell
        oneshot-cell-state
        oneshot-cell-claim!
        oneshot-cell-promote!)

(declare (block) (standard-bindings) (extended-bindings))

(def +CELL-LIVE+      0)
(def +CELL-CONSUMED+  1)
(def +CELL-MULTISHOT+ 2)

(def (%code->cell-state (code : :fixnum))
  => :symbol
  (cond
   ((fx= code +CELL-LIVE+) 'live)
   ((fx= code +CELL-CONSUMED+) 'consumed)
   (else 'multishot)))

(def (make-fx-counter (init : :fixnum))
  (make-atomic-fxbox init))

(def (fx-counter-ref b)
  => :fixnum
  (atomic-fxbox-ref b (memory-order acquire)))

(def (fx-counter-set! b (v : :fixnum))
  (atomic-fxbox-set! b v (memory-order release)))

(def (fx-counter-cas! b (exp : :fixnum) (des : :fixnum))
  => :fixnum
  (atomic-fxbox-compare-and-swap! b exp des (memory-order acquire-release)))

(def (fx-counter-add! b (delta : :fixnum))
  => :fixnum
  (atomic-fxbox-fetch-add! b delta (memory-order acquire-release)))

(def (fx-counter-max! b (val : :fixnum))
  (let lp ()
    (let ((cur (atomic-fxbox-ref b (memory-order acquire))))
      (when (fx> val cur)
        (unless (fx= (atomic-fxbox-compare-and-swap! b cur val (memory-order acquire-release)) cur)
          (lp))))))

(def (make-oneshot-cell)
  (make-atomic-fxbox +CELL-LIVE+))

(def (oneshot-cell-state cell)
  => :symbol
  (%code->cell-state (atomic-fxbox-ref cell (memory-order acquire))))

(def (oneshot-cell-claim! cell)
  => :boolean
  (let ((prev (atomic-fxbox-compare-and-swap!
                cell +CELL-LIVE+ +CELL-CONSUMED+ (memory-order acquire-release))))
    (or (fx= prev +CELL-LIVE+) (fx= prev +CELL-MULTISHOT+))))

(def (oneshot-cell-promote! cell)
  => :boolean
  (let ((prev (atomic-fxbox-compare-and-swap!
                cell +CELL-LIVE+ +CELL-MULTISHOT+ (memory-order acquire-release))))
    (or (fx= prev +CELL-LIVE+) (fx= prev +CELL-MULTISHOT+))))
