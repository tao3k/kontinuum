;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Concise higher-order functional kernel for Kontinuum's delimited
;;; continuation & COW KV lifecycle module (following POO Flow / Yuanxu
;;; functional kernel style). Pure helpers and composable resource brackets
;;; live here so objects.ss stays focused and lean.

(import "./types.ss"
        :kontinuum-native/kontinuum-ffi)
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
(def (with-finally cleanup thunk)
  (let ((res (with-catch (lambda (e) (cleanup) (raise e)) thunk)))
    (cleanup)
    res))

;;; Append `count` fresh COW KV blocks to `seq` and return `seq`.
(def (append-blocks! seq count)
  (let loop ((i 0))
    (when (< i count)
      (c-kont-seq-append-new-block seq)
      (loop (+ i 1))))
  seq)

;;; Higher-order bracket: fork a C11 COW handle from `parent`, append `extra-blocks`,
;;; pass child to `proc`, and deterministically release on normal or abnormal exit.
(def (with-cow-fork parent extra-blocks proc)
  (let ((child (c-kont-seq-fork parent)))
    (with-finally
      (lambda () (c-kont-seq-release-all child))
      (lambda ()
        (when (> extra-blocks 0)
          (append-blocks! child extra-blocks))
        (proc child)))))

;;; Higher-order bracket: allocate a C11 COW arena + root sequence with
;;; `prefix-blocks`, pass `(arena root)` to `proc`, release root, and return
;;; `(values result zero-leak?)` after destroying the arena.
(def (with-cow-arena max-blocks block-bytes prefix-blocks proc)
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
(def (range-list n)
  (let loop ((i (- n 1)) (acc '()))
    (if (< i 0) acc (loop (- i 1) (cons i acc)))))

;;; Left fold over integer range `[0, n)` with accumulator `init`.
(def (fold-range n init step)
  (let loop ((i 0) (acc init))
    (if (< i n) (loop (+ i 1) (step i acc)) acc)))

;;; Rounded integer percentage reduction from `baseline` to `actual`.
(def (percent-saved baseline actual)
  (if (<= baseline 0)
    0
    (inexact->exact
     (round (* 100.0 (/ (exact->inexact (- baseline actual))
                        (exact->inexact baseline)))))))

;;; Pure prompt-stack split at `tag`: returns `(values prefix frame rest)`.
(def (split-prompt-stack stack tag)
  (let loop ((xs stack) (prefix '()))
    (cond
     ((null? xs) (values #f #f #f))
     ((eq? (vector-ref (car xs) 0) tag)
      (values (reverse prefix) (car xs) (cdr xs)))
     (else (loop (cdr xs) (cons (car xs) prefix))))))

;;; Pure projection of continuation marks matching `key` (innermost first).
(def (collect-marks-by-key marks key)
  (foldr (lambda (entry acc)
           (if (eq? (car entry) key) (cons (cdr entry) acc) acc))
         '()
         marks))

;;; Linear one-shot continuation guard preventing illegal side-effect replay.
(def (make-linear-oneshot k)
  (make-oneshot-guard (box #f) k))

(def (linear-oneshot-consumed? g)
  (unbox (oneshot-guard-consumed-box g)))

(def (invoke-linear-oneshot! g val)
  (let ((b (oneshot-guard-consumed-box g)))
    (when (unbox b)
      (error "Linear one-shot continuation already consumed (side-effect replay forbidden)"))
    (set-box! b #t)
    ((oneshot-guard-k g) val)))
