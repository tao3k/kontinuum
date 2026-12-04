;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
(include "scoped-report.ss")

;; Each cell fixes the shape, horizon, and allowed physical implementations.
;; Price is a measured integer in a common currency. Bytes count the private
;; layout values. The shared worker and projection rights are qualified separately.
(def (price-layouts samples epoch budget)
  (relational-program
    (relation measurement (cell mode epoch rank bytes)
      (map (lambda (row)
             (let (mode (cadr row))
               (list (car row) mode (caddr row) (+ (* 4 (list-ref row 3)) mode) (list-ref row 4))))
           samples))
    (relation active (epoch budget) (list (list epoch budget)))
    (relation candidate (cell mode rank))
    (lattice best (cell rank) '() min)
    (relation choice (cell mode))
    (rule (candidate ?c ?m ?r)
      (measurement ?c ?m ?e ?r ?b) (active ?e ?limit)
      (compute ?end (+ ?limit 1)) (where (< ?b ?end)))
    (rule (best ?c ?r) (candidate ?c ?m ?r))
    (rule (choice ?c ?m) (candidate ?c ?m ?r) (best ?c ?r))
    (limits 256 65536 262144)))

(let* ((fixture '((1 1 7 120 256) (1 2 7 100 60928) (2 1 7 100 32) (2 3 7 100 0)))
       (session (relational-open-program-session (price-layouts fixture 7 60928))))
  (check-rows (relational-program-session-run session) 'choice '((1 2) (2 1)))
  (relational-program-replace-source! session 'active '((7 256)))
  (check-rows (relational-program-session-run session) 'choice '((1 1) (2 1)))
  (relational-program-replace-source! session 'active '((8 60928)))
  (check-rows (relational-program-session-run session) 'choice '()))

;; Revoke the grant and advance the worker generation independently. A stale
;; idle receipt never licenses a write to the current generation.
(let* ((session (relational-open-program-session (report-program)))
       (views '((1 4 10 42 8 3 0)))
       (updates '((1 4 10 42 8 3 1)))
       (next-view '((1 4 10 42 8 4 0))))
  (relational-program-session-run session)
  (relational-program-replace-source! session 'layout-binding '((8 10 7 2 3)))
  (relational-program-replace-source! session 'layout-edit
    (append views updates next-view '((1 4 10 42 8 4 1) (1 4 10 42 9 3 0)
      (1 4 10 43 8 3 0) (1 4 11 42 8 3 0) (1 4 10 42 8 3 -1))))
  (check-rows (relational-program-session-run session) 'may-advance-layout views)
  (relational-program-replace-source! session 'layout-idle '((8 3)))
  (check-rows (relational-program-session-run session) 'may-advance-layout (append views updates))
  (relational-program-replace-source! session 'layout-binding '((8 10 7 2 4)))
  (check-rows (relational-program-session-run session) 'may-advance-layout next-view)
  (relational-program-replace-source! session 'live '((1 5)))
  (check-rows (relational-program-session-run session) 'may-advance-layout '()))

(let (args (member "--profile" (command-line)))
  (when args
    (let* ((samples (call-with-input-file (cadr args) read))
           (session (relational-open-program-session (price-layouts samples 1 60928)))
           (choices (relational-program-query (relational-program-session-run session) 'choice)))
      (for-each (lambda (row) (display (car row)) (display ",") (displayln (cadr row))) choices))))
