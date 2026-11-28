;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Concise higher-order functional kernel for Kontinuum's delimited
;;; continuation & COW KV lifecycle module (Gerbil v0.19 typed MOP, ADR-0005).

(import "./types.ss"
        :kontinuum-substrate/ffi)
(export with-finally
        with-cow-arena
        with-cow-fork
        append-blocks!
        range-list
        fold-range
        percent-saved
        split-prompt-stack
        collect-marks-by-key
        make-linear-oneshot
        invoke-linear-oneshot!
        linear-oneshot-consumed?)

;;; Suspension-transparent cleanup bracket (never fires on continuation yield).
(def (with-finally (cleanup : :procedure) (thunk : :procedure))
  (let ((res (with-catch (lambda (e) (cleanup) (raise e)) thunk)))
    (cleanup)
    res))

;;; Append `count` fresh COW KV blocks to `seq` and return `seq`.
(def (append-blocks! (seq : :foreign) (count : :fixnum))
  => :foreign
  (let loop ((i 0 :- :fixnum))
    (when (fx< i count)
      (c-kont-seq-append-new-block seq)
      (loop (fx+ i 1))))
  seq)

;;; Higher-order bracket: fork a C11 COW handle from `parent`, append `extra-blocks`,
;;; pass child to `proc`, and deterministically release on normal or abnormal exit.
(def (with-cow-fork (parent : :foreign) (extra-blocks : :fixnum) (proc : :procedure))
  (let ((child (c-kont-seq-fork parent)))
    (with-finally
      (lambda () (c-kont-seq-release-all child))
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
  (let* ((arena (c-kont-arena-create max-blocks block-bytes))
         (root (c-kont-seq-create arena 16)))
    (append-blocks! root prefix-blocks)
    (let* ((res (with-finally
                  (lambda () (c-kont-seq-release-all root))
                  (lambda () (proc arena root))))
           (zero-leak? (= (c-kont-arena-live-blocks arena) 0)))
      (c-kont-arena-destroy arena)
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

;;; Pure prompt-stack split at `tag`: returns `(values prefix frame rest)`.
(def (split-prompt-stack (stack : :list) (tag : prompt-tag))
  (let loop ((xs stack :- :list) (prefix '() :- :list))
    (cond
     ((null? xs) (values #f #f #f))
     ((eq? (vector-ref (car xs) 0) tag)
      (values (reverse prefix) (car xs) (cdr xs)))
     (else (loop (cdr xs) (cons (car xs) prefix))))))

;;; Pure projection of continuation marks matching `key` (innermost first).
(def (collect-marks-by-key (marks : :list) (key : :symbol))
  => :list
  (:- (foldr (lambda (entry acc)
               (if (eq? (car entry) key) (cons (cdr entry) acc) acc))
             '()
             marks)
      :list))

;;; Linear one-shot continuation guard preventing illegal side-effect replay.
(def (make-linear-oneshot (k : :procedure))
  => oneshot-guard
  (make-oneshot-guard (box #f) k))

(def (linear-oneshot-consumed? (g : oneshot-guard))
  => :boolean
  (using (og g :- oneshot-guard)
    (:- (unbox og.consumed-box) :boolean)))

(def (invoke-linear-oneshot! (g : oneshot-guard) val)
  (using (og g :- oneshot-guard)
    (when (unbox og.consumed-box)
      (error "Linear one-shot continuation already consumed (side-effect replay forbidden)"))
    (set-box! og.consumed-box #t)
    (og.k val)))
