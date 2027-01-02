;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure branch-complete PBT for Dependent Cross-Clause SQL / JSON+ / TypeScript
;;; Contract Decoder Kernel (`compiler/contract-decoder/funcs.ss`).

(import :std/test
        :tao3k/kontinuum/std/contracts/compiler-exec-capability
        :tao3k/kontinuum/compiler/contract-decoder/funcs)

(export contract-decoder-dependent-funcs-pure-pbt-test)

(defstruct mock-bt (payload) final: #t)
(defstruct mock-pool (live-box) final: #t)
(def *mock-prompts* (make-parameter '()))

(def (with-hermetic-compiler-caps thunk)
  (let ((cont-cap
          (make-compiler-continuation-capability
            'pbt-cont
            (lambda (body)
              (call/cc
                (lambda (k)
                  (parameterize ((*mock-prompts* (cons k (*mock-prompts*))))
                    (body)))))
            (lambda (payload)
              (let ((stk (*mock-prompts*)))
                (if (pair? stk) ((car stk) (make-mock-bt payload)) (make-mock-bt payload))))
            mock-bt?))
        (kv-cap
          (make-compiler-recurrent-kv-capability
            'pbt-kv
            mock-pool?
            (lambda (pool)
              (set-box! (mock-pool-live-box pool) (+ (unbox (mock-pool-live-box pool)) 1))
              (cons pool '()))
            (lambda (st)
              (let ((pool (car st)))
                (set-box! (mock-pool-live-box pool) (+ (unbox (mock-pool-live-box pool)) 1))
                (cons pool (append (cdr st) '()))))
            (lambda (st tok) (cons (car st) (append (cdr st) (list tok))))
            (lambda (st)
              (let ((pool (car st)))
                (set-box! (mock-pool-live-box pool) (- (unbox (mock-pool-live-box pool)) 1))
                (length (cdr st))))
            (lambda (st) (cdr st))
            (lambda (pool) `((live-blocks . ,(unbox (mock-pool-live-box pool))))))))
    (with-compiler-continuation-capability cont-cap
      (lambda ()
        (with-compiler-recurrent-kv-capability kv-cap thunk)))))

(def contract-decoder-dependent-funcs-pure-pbt-test
  (test-suite "Dependent Cross-Clause SQL / JSON+ / TypeScript Contract Decoder Pure PBT"

    (test-case "pure list and string utilities cover empty, single, boundary, and dedup paths"
      (check (list-every number? '()) => #t)
      (check (list-every number? '(1 2 3)) => #t)
      (check (list-every number? '(1 "x" 3)) => #f)
      (check (list-any string? '()) => #f)
      (check (list-any string? '(1 "a" 2)) => #t)
      (check (list-any string? '(1 2 3)) => #f)
      (check (list-last '(42)) => 42)
      (check (list-last '(1 2 3)) => 3)
      (check (list-drop-right '(1 2 3 4) 0) => '(1 2 3 4))
      (check (list-drop-right '(1 2 3 4) 2) => '(1 2))
      (check (list-drop-right '(1 2) 5) => '())
      (check (list-dedup-strings '("a" "b" "a" "c" "b")) => '("a" "b" "c"))
      (check (join-space '()) => "")
      (check (join-space '("only")) => "only")
      (check (join-space '("SELECT" "id" "FROM" "t")) => "SELECT id FROM t"))

    (test-case "SQL, JSON+, and TypeScript dependent validators enforce every cross-clause invariant"
      (let ((cat '(("orders" . ("order_id" "amount_usd")) ("users" . ("user_id" "email")))))
        (check (validate-sql-dependent-contract cat "orders" '("order_id") "amount_usd" 50 100) => '())
        (check (validate-sql-dependent-contract cat "orders" '("order_id") #f 100 100) => '())
        (check (caar (validate-sql-dependent-contract cat "ghost" '("order_id") #f 10 100)) => 'unknown-table)
        (check (caar (validate-sql-dependent-contract cat "orders" '("email") #f 10 100)) => 'unknown-select-column)
        (check (caar (validate-sql-dependent-contract cat "orders" '("order_id") "email" 10 100)) => 'unknown-where-column)
        (check (caar (validate-sql-dependent-contract cat "orders" '("order_id") #f 0 100)) => 'limit-exceeded)
        (check (caar (validate-sql-dependent-contract cat "orders" '("order_id") #f 101 100)) => 'limit-exceeded)
        (check (caar (validate-sql-dependent-contract cat "orders" '("order_id") #f "bad" 100)) => 'limit-exceeded))
      ;; JSON+
      (check (validate-json-plus-dependent-contract '(("a" . 10) ("b" . 20)) 30 100 200) => '())
      (check (caar (validate-json-plus-dependent-contract '(("a" . 10) ("a" . 20)) 30 100 200)) => 'duplicate-sku)
      (check (caar (validate-json-plus-dependent-contract '(("a" . 10) ("b" . 20)) 31 100 200)) => 'total-mismatch)
      (check (caar (validate-json-plus-dependent-contract '(("a" . 10) ("b" . 20)) 30 200 200)) => 'invalid-window)
      ;; TypeScript
      (let ((st '(("id" . string) ("cnt" . number) ("out" . Summary))))
        (check (validate-typescript-dependent-contract st '("id") 'Summary 'assign "cnt" 'number) => '())
        (check (validate-typescript-dependent-contract st '("id") 'Summary 'return "out" 'Summary) => '())
        (check (caar (validate-typescript-dependent-contract st '("id") 'Summary 'assign "ghost" 'number)) => 'undeclared-identifier)
        (check (caar (validate-typescript-dependent-contract st '("id") 'Summary 'assign "id" 'string)) => 'const-reassignment)
        (check (caar (validate-typescript-dependent-contract st '("id") 'Summary 'return "ghost" 'Summary)) => 'undeclared-identifier)
        (check (caar (validate-typescript-dependent-contract st '("id") 'Summary 'return "id" 'string)) => 'return-type-mismatch)))

    (test-case "delimited-continuation clause rollback benchmarks cut waste strictly below CFG baseline with zero KV leaks"
      (with-hermetic-compiler-caps
        (lambda ()
          (let* ((p1  (make-mock-pool (box 0)))
                 (p2  (make-mock-pool (box 0)))
                 (p3  (make-mock-pool (box 0)))
                 (sql (run-dependent-sql-rollback-benchmark p1))
                 (jsn (run-dependent-json-plus-rollback-benchmark p2))
                 (ts  (run-dependent-typescript-rollback-benchmark p3)))
            (check (cdr (assq 'sql-accepted? sql)) => #t)
            (check (cdr (assq 'kontinuum-rollbacks sql)) => 2)
            (check (cdr (assq 'kontinuum-wasted sql)) => 7)
            (check (< (cdr (assq 'kontinuum-wasted sql)) (cdr (assq 'baseline-wasted sql))) => #t)
            (check (>= (cdr (assq 'waste-reduction-pct sql)) 80) => #t)
            (check (cdr (assq 'zero-leak? sql)) => #t)

            (check (cdr (assq 'json-plus-accepted? jsn)) => #t)
            (check (cdr (assq 'kontinuum-rollbacks jsn)) => 2)
            (check (cdr (assq 'kontinuum-wasted jsn)) => 19)
            (check (< (cdr (assq 'kontinuum-wasted jsn)) (cdr (assq 'baseline-wasted jsn))) => #t)
            (check (>= (cdr (assq 'waste-reduction-pct jsn)) 70) => #t)
            (check (cdr (assq 'zero-leak? jsn)) => #t)

            (check (cdr (assq 'ts-accepted? ts)) => #t)
            (check (cdr (assq 'kontinuum-rollbacks ts)) => 2)
            (check (cdr (assq 'kontinuum-wasted ts)) => 10)
            (check (< (cdr (assq 'kontinuum-wasted ts)) (cdr (assq 'baseline-wasted ts))) => #t)
            (check (>= (cdr (assq 'waste-reduction-pct ts)) 85) => #t)
            (check (cdr (assq 'zero-leak? ts)) => #t)))))))
