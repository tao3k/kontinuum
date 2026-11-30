;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/init)
(export concurrency-test)

(def concurrency-test
  (test-suite "Runtime.concurrency"
    (test-case "Atomic fixnum counter and work-stealing parallel-map preserve exact accounting"
      (let* ((mod (.get Runtime concurrency))
             (box ((.get mod make-fx-counter) 0))
             (out ((.get mod parallel-map-list)
                   (lambda (x)
                     ((.get mod fx-counter-add!) box 1)
                     (* x x))
                   '(1 2 3 4 5 6 7 8))))
        (check (pair? (memq ((.get mod thread-runtime-kind))
                            '(unified-threads portable-threads)))
               => #t)
        (check (pair? (memq ((.get mod control-runtime-kind))
                            '(native-control portable-control)))
               => #t)
        (check out => '(1 4 9 16 25 36 49 64))
        (check ((.get mod fx-counter-ref) box) => 8)
        (check ((.get mod fx-counter-cas!) box 8 42) => 8)
        (check ((.get mod fx-counter-ref) box) => 42)))

    (test-case "Lock-free 3-state one-shot cell enforces absorbing consumed state and multishot promotion"
      (let* ((mod (.get Runtime concurrency))
             (c1 ((.get mod make-oneshot-cell)))
             (c2 ((.get mod make-oneshot-cell))))
        (check ((.get mod oneshot-cell-state) c1) => 'live)
        (check ((.get mod oneshot-cell-claim!) c1) => #t)
        (check ((.get mod oneshot-cell-state) c1) => 'consumed)
        (check ((.get mod oneshot-cell-claim!) c1) => #f)
        (check ((.get mod oneshot-cell-promote!) c1) => #f)
        (check ((.get mod oneshot-cell-state) c1) => 'consumed)
        (check ((.get mod oneshot-cell-promote!) c2) => #t)
        (check ((.get mod oneshot-cell-state) c2) => 'multishot)
        (check ((.get mod oneshot-cell-claim!) c2) => #t)
        (check ((.get mod oneshot-cell-claim!) c2) => #t)))))
