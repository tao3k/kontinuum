;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Cycle-Safe Incremental DRed / Adaptive Batch-LFP Retraction Closure
;;; (`runtime/concurrency/continuation-registry-dred.ss`).
;;;
;;; Extracted from `continuation-registry.ss` per Vyzo `26.02` modular style
;;; while preserving 100% export and `.o1` struct ABI parity in the facade.

(declare (block) (standard-bindings) (extended-bindings))

(import "./continuation-core.ss")

(export dred-compute-retraction-closure)

(def (%ht-keys ht) => :list
  (let ((acc '()))
    (hash-for-each (lambda (k _v) (set! acc (cons k acc))) ht)
    acc))

(def (%batch-lfp-reach (seeds : :list) (adj :~ hash-table?))
  (let ((live (make-hash-table))
        (wl   '()))
    (for-each
      (lambda (s)
        (unless (hash-get live s)
          (hash-put! live s #t)
          (set! wl (cons s wl))))
      seeds)
    (let lp ((q wl :- :list))
      (unless (null? q)
        (let* ((u (car q))
               (rest (cdr q))
               (nxts (or (hash-get adj u) '())))
          (let add-lp ((ns nxts :- :list) (nq rest :- :list))
            (if (null? ns)
              (lp nq)
              (let ((v (car ns)))
                (if (hash-get live v)
                  (add-lp (cdr ns) nq)
                  (begin
                    (hash-put! live v #t)
                    (add-lp (cdr ns) (cons v nq))))))))))
    live))

;; Cycle-safe DRed retraction closure with adaptive C9b crossover (`2*|A| + c < |E|`):
;; drops self-supporting ghost cycles like `0 -> 1 -> 2 -> 0` when seed `0` is retracted.
;; Returns `(values lost-facts new-live-facts mode-sym)` (`'dred` or `'batch-lfp`).
(def (dred-compute-retraction-closure (retracted-roots : :list)
                                      (remaining-base-seeds : :list)
                                      (deriv-edges : :list)
                                      (prev-live : :list := '())
                                      (track-overhead : :fixnum := 0))
  (if (null? deriv-edges)
    (values retracted-roots remaining-base-seeds 'dred)
    (let ((adj (make-hash-table))
          (rev (make-hash-table))
          (total-edges (length deriv-edges)))
      (for-each
        (lambda (ed)
          (let ((u (car ed)) (v (cdr ed)))
            (hash-put! adj u (cons v (or (hash-get adj u) '())))
            (hash-put! rev v (cons u (or (hash-get rev v) '())))))
        deriv-edges)
      ;; Stage 1 (Over-delete reachability from `retracted-roots`) to size `|A|`.
      (let ((over-del (make-hash-table))
            (aff-edges 0))
        (let seed-lp ((rs retracted-roots :- :list) (wl '() :- :list))
          (if (null? rs)
            (let bfs ((q wl :- :list))
              (unless (null? q)
                (let* ((u (car q))
                       (ns (or (hash-get adj u) '())))
                  (set! aff-edges (fx+ aff-edges (length ns)))
                  (let push ((xs ns :- :list) (nq (cdr q) :- :list))
                    (if (null? xs)
                      (bfs nq)
                      (let ((v (car xs)))
                        (if (hash-get over-del v)
                          (push (cdr xs) nq)
                          (begin
                            (hash-put! over-del v #t)
                            (push (cdr xs) (cons v nq))))))))))
            (let ((r (car rs)))
              (if (hash-get over-del r)
                (seed-lp (cdr rs) wl)
                (begin
                  (hash-put! over-del r #t)
                  (seed-lp (cdr rs) (cons r wl)))))))
        (if (and (pair? prev-live)
                 (dred-should-use-incremental? aff-edges total-edges track-overhead))
          ;; True Incremental DRed: survivor = prev-live \ over-del, then re-derive inside over-del!
          (let ((live (make-hash-table))
                (re-wl '()))
            (for-each
              (lambda (x)
                (unless (hash-get over-del x)
                  (hash-put! live x #t)))
              prev-live)
            (for-each
              (lambda (s)
                (unless (hash-get live s)
                  (hash-put! live s #t)
                  (when (hash-get over-del s)
                    (set! re-wl (cons s re-wl)))))
              remaining-base-seeds)
            ;; Direct external support from surviving nodes outside `over-del`.
            (hash-for-each
              (lambda (cand _v)
                (unless (hash-get live cand)
                  (let chk ((ps (or (hash-get rev cand) '()) :- :list))
                    (when (pair? ps)
                      (if (hash-get live (car ps))
                        (begin
                          (hash-put! live cand #t)
                          (set! re-wl (cons cand re-wl)))
                        (chk (cdr ps)))))))
              over-del)
            ;; Monotone re-derivation restricted strictly to `over-del`.
            (let rbfs ((q re-wl :- :list))
              (unless (null? q)
                (let* ((u (car q))
                       (ns (or (hash-get adj u) '())))
                  (let rpush ((xs ns :- :list) (nq (cdr q) :- :list))
                    (if (null? xs)
                      (rbfs nq)
                      (let ((v (car xs)))
                        (if (and (hash-get over-del v) (not (hash-get live v)))
                          (begin
                            (hash-put! live v #t)
                            (rpush (cdr xs) (cons v nq)))
                          (rpush (cdr xs) nq))))))))
            (let ((lost '()))
              (hash-for-each
                (lambda (cand _v)
                  (unless (hash-get live cand)
                    (set! lost (cons cand lost))))
                over-del)
              (values lost (%ht-keys live) 'dred)))
          ;; Adaptive C9b Batch LFP fallback (`2*|A| + c >= |E|` or no `prev-live` cache).
          (let ((live (%batch-lfp-reach remaining-base-seeds adj))
                (lost '()))
            (hash-for-each
              (lambda (cand _v)
                (unless (hash-get live cand)
                  (set! lost (cons cand lost))))
              over-del)
            (values lost (%ht-keys live) 'batch-lfp)))))))
