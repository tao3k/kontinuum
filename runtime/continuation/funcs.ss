;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Concise higher-order functional kernel for Kontinuum's delimited
;;; continuation & COW KV lifecycle module (Gerbil v0.19 typed MOP, ADR-0005).
;;; Delegates lock-free 3-state one-shot cells to `Runtime.concurrency`.

(import
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-arena-runtime "./types.ss"
        "../concurrency/objects.ss"
        :tao3k/kontinuum/csrc/ffi)
(export with-finally
        with-cow-arena
        with-cow-fork
        append-blocks!
        range-list
        fold-range
        percent-saved
        make-linear-oneshot
        invoke-linear-oneshot!
        promote-linear-oneshot!
        linear-oneshot-state
        linear-oneshot-consumed?)

;;; Suspension-transparent cleanup bracket (never fires on continuation yield).
(def (with-finally (cleanup : :procedure) (thunk : :procedure))
  (with-cleanup cleanup thunk))

;;; Append `count` fresh COW KV blocks to `seq` and return `seq`.
(def (append-blocks! (seq : :t) (count : :fixnum))
  => :t
  (let loop ((i 0 :- :fixnum))
    (when (fx< i count)
      (emmu-seq-append-new-block! seq)
      (loop (fx+ i 1))))
  seq)

;;; Higher-order bracket: fork a C11 COW handle from `parent`, append `extra-blocks`,
;;; pass child to `proc`, and deterministically release on normal or abnormal exit.
(def (with-cow-fork (parent : :t) (extra-blocks : :fixnum) (proc : :procedure))
  (let ((child (emmu-seq-fork parent)))
    (with-finally
      (lambda () (emmu-seq-release-all! child))
      (lambda ()
        (when (fx> extra-blocks 0)
          (append-blocks! child extra-blocks))
        (proc child)))))

;;; Higher-order bracket: allocate a C11 COW arena + root sequence with
;;; `prefix-blocks`, pass `(arena root)` to `proc`, release root, and return
;;; `(values result zero-leak?)` after destroying the arena.
(def (with-cow-arena (max-blocks : :fixnum)
                     (block-bytes : :fixnum)
                     (prefix-blocks : :fixnum)
                     (proc : :procedure))
  (let* ((arena (emmu-arena-create max-blocks block-bytes))
         (root (emmu-seq-create arena 16)))
    (append-blocks! root prefix-blocks)
    (let* ((res (with-finally
                  (lambda () (emmu-seq-release-all! root))
                  (lambda () (proc arena root))))
           (zero-leak? (= (emmu-arena-live-blocks arena) 0)))
      (emmu-arena-destroy! arena)
      (values res zero-leak?))))

;;; Build `(0 1 ... n-1)` purely.
(def (range-list (n : :fixnum))
  => :list
  (let loop ((i (fx- n 1) :- :fixnum) (acc '() :- :list))
    => :list
    (if (fx< i 0) acc (loop (fx- i 1) (cons i acc)))))

;;; Left fold over integer range `[0, n)` with accumulator `init`.
(def (fold-range (n : :fixnum) init (step : :procedure))
  (let loop ((i 0 :- :fixnum) (acc init))
    (if (fx< i n) (loop (fx+ i 1) (step i acc)) acc)))

;;; Rounded integer percentage reduction from `baseline` to `actual`.
(def (percent-saved (baseline : :integer) (actual : :integer))
  => :integer
  (if (<= baseline 0)
    0
    (:- (inexact->exact
         (round (* 100.0 (/ (exact->inexact (- baseline actual))
                            (exact->inexact baseline)))))
        :integer)))

;;; Lock-free 3-state one-shot continuation guard (`live`, `consumed`, `multishot`).
(def (make-linear-oneshot (k : :procedure))
  => oneshot-guard
  (make-oneshot-guard (make-oneshot-cell) k))

(def (linear-oneshot-state (g : oneshot-guard))
  => :symbol
  (using (og g :- oneshot-guard)
    (oneshot-cell-state og.consumed-box)))

(def (linear-oneshot-consumed? (g : oneshot-guard))
  => :boolean
  (eq? (linear-oneshot-state g) 'consumed))

(def (promote-linear-oneshot! (g : oneshot-guard))
  => :boolean
  (using (og g :- oneshot-guard)
    (if (oneshot-cell-promote! og.consumed-box)
      #t
      (error "Cannot promote consumed one-shot continuation (CONSUMED is absorbing)"))))

(def (invoke-linear-oneshot! (g : oneshot-guard) val)
  (using (og g :- oneshot-guard)
    (if (oneshot-cell-claim! og.consumed-box)
      (og.k val)
      (error "Linear one-shot continuation already consumed (side-effect replay forbidden)"))))
