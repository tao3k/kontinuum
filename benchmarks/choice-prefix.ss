;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
(import :std/iter)

;; Input is an ordered list of validated token continuations on one qualified
;; causal row. Retain the original index for stable ties.
(def (token-prefix? a b)
  (or (null? a)
      (and (pair? b) (= (car a) (car b)) (token-prefix? (cdr a) (cdr b)))))

(def (choice-mask candidates metric winner-only? qualified?)
  (let loop ((rest candidates) (kept '()) (bit 1) (mask 0))
    (if (null? rest) mask
        (let* ((ids (car rest))
               (covered? (and qualified? winner-only? (memq metric '(joint mean))
                              (ormap (lambda (earlier)
                                       (if (eq? metric 'joint)
                                           (token-prefix? earlier ids)
                                           (equal? earlier ids)))
                                     kept))))
          (if covered?
            (loop (cdr rest) kept (* bit 2) mask)
            (loop (cdr rest) (cons ids kept) (* bit 2) (+ mask bit)))))))

(def fixtures
  '((family joint "Recipient:" " weather" " weather forecast" " weather radar" " weather today")
    (mixed joint "Recipient:" " weather" " weather forecast" " calendar" " calendar today")
    (issue-names joint ">>>" "all" "get_current_weather")
    (issue-normalized mean ">>>" "all" "get_current_weather")
    (reversed joint "Recipient:" " weather forecast" " weather")
    (normalized mean "Recipient:" " weather" " weather forecast" " weather radar" " weather today")))

(def (selected? mask i) (not (zero? (bitwise-and mask (arithmetic-shift 1 i)))))

;; Each remaining suffix increment is nonpositive. The best completed
;; singleton sets the incumbent. Divide by the final length for a mean.
(def (frontier-mask paths metric mask scores)
  (let* ((active (filter (lambda (i) (selected? mask i)) (iota (length paths))))
         (bounds (map (lambda (i s)
                      (let (n (length (list-ref paths i)))
                        (list i (= n 1) (if (eq? metric 'mean) (/ (exact->inexact s) n) (exact->inexact s)))))
                    active scores))
         (complete (filter cadr bounds)))
    (if (null? complete) mask
      (let (best (foldl (lambda (r best) (if (> (caddr r) (caddr best)) r best))
                        (car complete) (cdr complete)))
        (foldl (lambda (r m)
                 (if (or (> (caddr r) (caddr best))
                         (and (= (caddr r) (caddr best)) (<= (car r) (car best))))
                     (+ m (arithmetic-shift 1 (car r))) m))
               0 bounds)))))

(def (check-planner)
  (let (paths '((1) (1 2) (3) (3 2)))
    (unless (and (= 5 (choice-mask paths 'joint #t #t))
                 (= 15 (choice-mask paths 'mean #t #t))
                 (= 15 (choice-mask paths 'joint #f #t))
                 (= 15 (choice-mask paths 'joint #t #f))
                 (= 3 (choice-mask '((1 2) (1)) 'joint #t #t))
                 (= 1 (choice-mask '((1 2) (1 2)) 'mean #t #t))
                 (= 1 (frontier-mask '((7) (8 9)) 'joint 3 '(-3.0 -4.0)))
                 (= 3 (frontier-mask '((7) (8 9)) 'mean 3 '(-3.0 -4.0)))
                 (= 3 (frontier-mask '((8 9) (7)) 'joint 3 '(-3.0 -3.0)))
                 (= 1 (frontier-mask '((7) (8 9)) 'joint 3 '(-3.0 -3.0)))
                 (= 3 (frontier-mask '((1 2) (2 3)) 'joint 3 '(-4.0 -9.0))))
      (error "choice planner controls failed"))))

(def (send-line io . parts)
  (for-each (lambda (part) (display part io)) parts)
  (newline io))

(def (measure worker model tokenizer)
  (let (io (open-process (list path: worker arguments: [model tokenizer]
                               stdin-redirection: #t stdout-redirection: #t stderr-redirection: #f)))
    (unless (eq? (read io) 'ready) (error "choice worker initialization failed"))
    (for (fixture fixtures)
      (match fixture
        ([name metric prompt . options]
         (let ((expected #f) (n (length options)))
           (for (trial (in-range -1 12))
             (for (slot (in-range 5))
               (let* ((arm (modulo (+ slot trial) 5)) (start (##current-time-point)))
                 (send-line io n " " (if (= arm 4) 2 (modulo arm 2)) " " (if (eq? metric 'mean) 1 0)
                            " " (if (< trial 0) 1 0) " " (if (< arm 2) 0 1))
                 (send-line io prompt)
                 (for-each (lambda (s) (send-line io s)) options)
                 (force-output io)
                 (let* ((paths (and (or (>= arm 2) (< trial 0)) (read io)))
                        (mask (if (< arm 2) (- (expt 2 n) 1)
                                  (choice-mask paths metric #t #t))))
                   (when (>= arm 2)
                     (send-line io mask)
                     (force-output io))
                   (let* ((first (read io))
                          (frontier? (and (pair? first) (eq? (car first) 'frontier)))
                          (final-mask (if frontier? (frontier-mask paths metric mask (cadr first)) mask))
                          (result (if frontier?
                                    (begin (send-line io final-mask) (force-output io) (read io)) first)))
                     (match result
                     ([picked rows submissions]
                      (let (ms (* 1000.0 (- (##current-time-point) start)))
                        (if expected (unless (= expected picked) (error "choice changed" fixture))
                            (set! expected picked))
                        (if (< trial 0)
                          (displayln "audit," name "," arm "," picked "," final-mask "," paths)
                          (displayln "choice," name "," trial "," arm "," picked "," final-mask ","
                                     rows "," submissions "," ms))))
                     (bad (error "missing choice result" bad))))))))))))
    (send-line io 0)
    (force-output io)
    (unless (zero? (process-status io)) (error "choice worker failed"))
    (close-port io)))

(check-planner)
(let (args (member "--measure" (command-line)))
  (when args (apply measure (cdr args))))
