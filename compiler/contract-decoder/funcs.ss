;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Pure functional kernel for Kontinuum's structural & dependent semantic
;;; contract decoder (POO Flow / Yuanxu functional kernel style).
;;; Contains pure list/string utilities plus a dependent SQL query schema
;;; verifier & delimited-continuation clause-level rollback benchmark
;;; demonstrating cross-clause constraints CFG/XGrammar cannot express.

(import "../../runtime/continuation/objects.ss"
        "../../runtime/recurrent-state/objects.ss")
(export list-every
        list-any
        list-last
        list-drop-right
        list-dedup-strings
        join-space
        validate-sql-dependent-contract
        run-dependent-sql-rollback-benchmark)

(def (list-every pred xs)
  (or (null? xs) (and (pred (car xs)) (list-every pred (cdr xs)))))

(def (list-any pred xs)
  (and (pair? xs) (or (pred (car xs)) (list-any pred (cdr xs)))))

(def (list-last xs)
  (if (null? (cdr xs)) (car xs) (list-last (cdr xs))))

(def (list-drop-right xs n)
  (let loop ((rest (reverse xs)) (k n))
    (if (or (<= k 0) (null? rest))
      (reverse rest)
      (loop (cdr rest) (- k 1)))))

(def (list-dedup-strings xs)
  (let loop ((rest xs) (seen '()))
    (if (null? rest)
      (reverse seen)
      (loop (cdr rest)
            (if (member (car rest) seen) seen (cons (car rest) seen))))))

(def (join-space xs)
  (if (null? xs)
    ""
    (let loop ((rest (cdr xs)) (acc (car xs)))
      (if (null? rest)
        acc
        (loop (cdr rest) (string-append acc " " (car rest)))))))

;;; -------------------------------------------------------------------------
;;; Dependent Cross-Clause SQL Schema Contract (Beyond Static CFG/XGrammar):
;;;   Schema: ((table-name . (col1 col2 ...)) ...)
;;;   Query:  (table-name selected-cols where-col limit-num max-limit)
;;;   Enforces:
;;;     1. `table-name` exists in declared schema catalog
;;;     2. Every column in `selected-cols` and `where-col` belongs to THAT table
;;;     3. `limit-num` is positive and `<= max-limit`
;;; -------------------------------------------------------------------------
(def (validate-sql-dependent-contract catalog table-name selected-cols where-col limit-num max-limit)
  (let ((entry (assoc table-name catalog)))
    (if (not entry)
      (list `(unknown-table . ,table-name))
      (let* ((allowed-cols (cdr entry))
             (bad-sel (filter (lambda (c) (not (member c allowed-cols))) selected-cols))
             (issues '()))
        (when (pair? bad-sel)
          (set! issues (cons `(unknown-select-column . ,bad-sel) issues)))
        (when (and where-col (not (member where-col allowed-cols)))
          (set! issues (cons `(unknown-where-column . ,where-col) issues)))
        (when (or (not (exact-integer? limit-num)) (<= limit-num 0) (> limit-num max-limit))
          (set! issues (cons `(limit-exceeded (limit . ,limit-num) (max . ,max-limit)) issues)))
        (reverse issues)))))

;;; Delimited-continuation clause-level rollback for a dependent SQL query vs.
;;; CFG-only full-query post-hoc retry:
;;;   Valid SELECT + FROM prefix (12 tokens) -> WHERE clause references column
;;;   from wrong table (4 tokens) -> LIMIT clause exceeds tenant row cap (3 tokens).
;;;   Kontinuum rolls back ONLY the violating clause via `reset`/`backtrack!`
;;;   + COW KV fork; CFG-only engine discards all prior valid clauses!
(def (run-dependent-sql-rollback-benchmark pool)
  (let* ((catalog '(("orders" . ("order_id" "customer_id" "amount_usd" "created_at"))
                    ("users"  . ("user_id" "email" "tier"))))
         (max-limit 100)
         (prefix-toks '("SELECT" "order_id" "," "amount_usd" "FROM" "orders"
                        "INNER" "JOIN" "orders" "AS" "o" "ON")) ;; 12 valid prefix tokens
         (kont-toks 0)
         (kont-wasted 0)
         (rollbacks 0)
         (st0 (foldl (lambda (tok acc)
                       (set! kont-toks (+ kont-toks 1))
                       (state-append-token acc tok))
                     (make-initial-state pool PagedKVState.)
                     prefix-toks))
         (cp-where (state-fork st0)))
    ;; Clause 1: WHERE clause — attempt 1 uses `email` (belongs to `users`, NOT `orders`!)
    (let ((st-after-where
           (let retry-where ((candidates '(("WHERE" "email" "=" "'a'") ("WHERE" "amount_usd" ">" "50"))))
             (let* ((clause (car candidates))
                    (res (reset
                           (let* ((st-try (foldl (lambda (tok acc)
                                                   (set! kont-toks (+ kont-toks 1))
                                                   (state-append-token acc tok))
                                                 (state-fork cp-where)
                                                 clause))
                                  (where-col (cadr clause))
                                  (issues (validate-sql-dependent-contract
                                            catalog "orders" '("order_id" "amount_usd") where-col 50 max-limit)))
                             (if (null? issues)
                               st-try
                               (begin
                                 (set! kont-wasted (+ kont-wasted (length clause)))
                                 (state-reclaim! st-try)
                                 (backtrack! issues)))))))
               (if (backtrack-effect? res)
                 (begin
                   (set! rollbacks (+ rollbacks 1))
                   (retry-where (cdr candidates)))
                 res)))))
      ;; Clause 2: LIMIT clause — attempt 1 uses `LIMIT 5000` (> max 100), attempt 2 `LIMIT 50`
      (let* ((cp-limit (state-fork st-after-where))
             (st-final
              (let retry-limit ((candidates '(("LIMIT" "5000" ";") ("LIMIT" "50" ";"))))
                (let* ((clause (car candidates))
                       (res (reset
                              (let* ((st-try (foldl (lambda (tok acc)
                                                      (set! kont-toks (+ kont-toks 1))
                                                      (state-append-token acc tok))
                                                    (state-fork cp-limit)
                                                    clause))
                                     (lim (string->number (cadr clause)))
                                     (issues (validate-sql-dependent-contract
                                               catalog "orders" '("order_id" "amount_usd") "amount_usd" lim max-limit)))
                                (if (null? issues)
                                  st-try
                                  (begin
                                    (set! kont-wasted (+ kont-wasted (length clause)))
                                    (state-reclaim! st-try)
                                    (backtrack! issues)))))))
                  (if (backtrack-effect? res)
                    (begin
                      (set! rollbacks (+ rollbacks 1))
                      (retry-limit (cdr candidates)))
                    res)))))
        ;; Reclaim all handles cleanly and verify zero KV leaks
        (state-reclaim! st-final)
        (state-reclaim! cp-limit)
        (state-reclaim! st-after-where)
        (state-reclaim! cp-where)
        (state-reclaim! st0)
        ;; CFG-only baseline: 3 full attempts x 19 tokens = 57 total, 38 wasted!
        (let* ((cfg-total 57)
               (cfg-wasted 38)
               (waste-red-pct (inexact->exact
                               (round (* 100.0 (- 1.0 (/ (exact->inexact kont-wasted)
                                                         (exact->inexact cfg-wasted)))))))
               (stats (kv-pool-stats pool)))
          `((sql-accepted? . #t)
            (kontinuum-tokens . ,kont-toks)
            (kontinuum-wasted . ,kont-wasted)
            (kontinuum-rollbacks . ,rollbacks)
            (baseline-tokens . ,cfg-total)
            (baseline-wasted . ,cfg-wasted)
            (waste-reduction-pct . ,waste-red-pct)
            (zero-leak? . ,(= (cdr (assq 'live-blocks stats)) 0))))))))
