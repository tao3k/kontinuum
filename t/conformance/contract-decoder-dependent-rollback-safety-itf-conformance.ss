;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `compiler/contract-decoder/funcs.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/contracts/compiler-exec-capability
        :tao3k/kontinuum/compiler/contract-decoder/funcs)

(include "conformance-funflow-runner.ss")

(defstruct mock-backtrack (payload) final: #t)
(defstruct mock-kv-pool (live) final: #t)
(def *mock-prompt-stack* (make-parameter '()))

(def (with-mock-funcs-caps thunk)
  (let ((cont-cap
         (make-compiler-continuation-capability
           'mock-cont-funcs
           (lambda (body-thunk)
             (call/cc
               (lambda (k)
                 (parameterize ((*mock-prompt-stack* (cons k (*mock-prompt-stack*))))
                   (body-thunk)))))
           (lambda (payload)
             (let ((stk (*mock-prompt-stack*)))
               (if (pair? stk)
                 ((car stk) (make-mock-backtrack payload))
                 (make-mock-backtrack payload))))
           mock-backtrack?))
        (kv-cap
         (make-compiler-recurrent-kv-capability
           'mock-kv-funcs
           mock-kv-pool?
           (lambda (pool)
             (mock-kv-pool-live-set! pool (fx+ (mock-kv-pool-live pool) 1))
             (cons pool '()))
           (lambda (st)
             (let ((p (car st)))
               (mock-kv-pool-live-set! p (fx+ (mock-kv-pool-live p) 1))
               (cons p (append (cdr st) '()))))
           (lambda (st tok) (cons (car st) (append (cdr st) (list tok))))
           (lambda (st)
             (let ((p (car st)))
               (mock-kv-pool-live-set! p (fx- (mock-kv-pool-live p) 1))
               st))
           (lambda (st) (cdr st))
           (lambda (pool) `((live-blocks . ,(mock-kv-pool-live pool)))))))
    (with-compiler-continuation-capability cont-cap
      (lambda ()
        (with-compiler-recurrent-kv-capability kv-cap thunk)))))

(def +sql-catalog+
  '(("orders" . ("order_id" "customer_id" "amount_usd" "created_at"))
    ("users"  . ("user_id" "email" "tier"))))

(def +ts-symtab+
  '(("orderId" . string) ("amountCents" . number) ("summary" . OrderSummary) ("fee" . number)))

(.def (ContractDecoderFuncsSpec. @ ConformanceFunflowSpec.)
  target-name:          "contract-decoder-dependent-rollback-safety"
  source-path:          "compiler/contract-decoder/funcs.ss"
  boundary-probe-id:    "contract-decoder-dependent-rollback-safety:sql-json-ts-validators-and-rollback-bounds"
  concurrency-probe-id: "contract-decoder-dependent-rollback-safety:concurrent-8thread-dependent-rollback-storm"
  attack-probe-id:      "contract-decoder-dependent-rollback-safety:attack:empty-select-negative-invoice-or-unknown-stmt-bypass"
  worker-threads:       8
  worker-iters:         6

  replay-state!:
  (lambda (st)
    (let ((sc (cf-jint (cf-jref st "selectCols")))
          (ml (cf-jint (cf-jref st "maxLimit")))
          (ql (cf-jint (cf-jref st "queryLimit")))
          (ni (cf-jint (cf-jref st "invoiceItems")))
          (sv (cf-jref st "stmtKindValid"))
          (lb (cf-jint (cf-jref st "liveBlocks"))))
      (cf-assert-true! "trace-cols-pos" (fx>= sc 1))
      (cf-assert-true! "trace-limit-range" (and (fx>= ml 1) (fx>= ql 1) (fx<= ql ml)))
      (cf-assert-true! "trace-items-pos" (fx>= ni 1))
      (cf-assert-true! "trace-stmt-valid" (eq? sv #t))
      (cf-assert-eq! "trace-zero-leak" lb 0)
      (let* ((cols (let lp ((i 0) (src '("order_id" "customer_id" "amount_usd" "created_at")) (acc '()))
                     (if (or (fx>= i sc) (null? src)) (reverse acc) (lp (fx+ i 1) (cdr src) (cons (car src) acc)))))
             (sql-iss (validate-sql-dependent-contract +sql-catalog+ "orders" cols "amount_usd" ql ml))
             (items (let lp ((i 0) (acc '()))
                      (if (fx>= i ni)
                        (reverse acc)
                        (lp (fx+ i 1) (cons (cons (string-append "sku-" (number->string i)) 100) acc)))))
             (json-iss (validate-json-plus-dependent-contract items (fx* ni 100) 10 20))
             (ts-iss (validate-typescript-dependent-contract +ts-symtab+ '("orderId") 'OrderSummary 'return "summary" 'OrderSummary)))
        (cf-assert-eq! "trace-sql-ok" sql-iss '())
        (cf-assert-eq! "trace-json-ok" json-iss '())
        (cf-assert-eq! "trace-ts-ok" ts-iss '()))))

  boundary-check!:
  (lambda ()
    ;; 1. Pure list/string utilities
    (cf-assert-eq! "every-true" (list-every string? '("a" "b")) #t)
    (cf-assert-eq! "every-false" (list-every string? '("a" 1)) #f)
    (cf-assert-eq! "any-true" (list-any number? '("a" 2)) #t)
    (cf-assert-eq! "any-false" (list-any number? '("a" "b")) #f)
    (cf-assert-eq! "last-ok" (list-last '(10 20 30)) 30)
    (cf-assert-eq! "drop-right-2" (list-drop-right '(1 2 3 4) 2) '(1 2))
    (cf-assert-eq! "drop-right-0" (list-drop-right '(1 2) 0) '(1 2))
    (cf-assert-eq! "drop-right-over" (list-drop-right '(1 2) 5) '())
    (cf-assert-eq! "dedup-ok" (list-dedup-strings '("a" "b" "a" "c" "b")) '("a" "b" "c"))
    (cf-assert-eq! "join-empty" (join-space '()) "")
    (cf-assert-eq! "join-multi" (join-space '("SELECT" "*" "FROM" "t")) "SELECT * FROM t")

    ;; 2. SQL dependent validator boundaries & hardening
    (cf-assert-eq! "sql-valid" (validate-sql-dependent-contract +sql-catalog+ "orders" '("order_id") "amount_usd" 100 100) '())
    (cf-assert-eq! "sql-valid-no-where" (validate-sql-dependent-contract +sql-catalog+ "orders" '("order_id") #f 1 100) '())
    (cf-assert-true! "sql-unknown-table" (pair? (validate-sql-dependent-contract +sql-catalog+ "missing" '("order_id") #f 10 100)))
    (cf-assert-true! "sql-empty-table" (pair? (validate-sql-dependent-contract +sql-catalog+ "" '("order_id") #f 10 100)))
    (cf-assert-true! "sql-malformed-cat" (pair? (validate-sql-dependent-contract '(42 ("orders" . 99)) "orders" '("order_id") #f 10 100)))
    (cf-assert-true! "sql-empty-select" (pair? (validate-sql-dependent-contract +sql-catalog+ "orders" '() #f 10 100)))
    (cf-assert-true! "sql-bad-select" (pair? (validate-sql-dependent-contract +sql-catalog+ "orders" '("email") #f 10 100)))
    (cf-assert-true! "sql-bad-where" (pair? (validate-sql-dependent-contract +sql-catalog+ "orders" '("order_id") "email" 10 100)))
    (cf-assert-true! "sql-bad-max" (pair? (validate-sql-dependent-contract +sql-catalog+ "orders" '("order_id") #f 1 0)))
    (cf-assert-true! "sql-limit-zero" (pair? (validate-sql-dependent-contract +sql-catalog+ "orders" '("order_id") #f 0 100)))
    (cf-assert-true! "sql-limit-over" (pair? (validate-sql-dependent-contract +sql-catalog+ "orders" '("order_id") #f 101 100)))
    (cf-assert-true! "sql-limit-nonint" (pair? (validate-sql-dependent-contract +sql-catalog+ "orders" '("order_id") #f "50" 100)))

    ;; 3. JSON+ dependent validator boundaries & hardening
    (cf-assert-eq! "json-valid" (validate-json-plus-dependent-contract '(("a" . 40) ("b" . 60)) 100 10 20) '())
    (cf-assert-true! "json-empty-items" (pair? (validate-json-plus-dependent-contract '() 0 10 20)))
    (cf-assert-true! "json-neg-declared" (pair? (validate-json-plus-dependent-contract '(("a" . 0)) -1 10 20)))
    (cf-assert-true! "json-malformed-item" (pair? (validate-json-plus-dependent-contract '(bad-item) 0 10 20)))
    (cf-assert-true! "json-empty-sku" (pair? (validate-json-plus-dependent-contract '(("" . 10)) 10 10 20)))
    (cf-assert-true! "json-neg-subtotal" (pair? (validate-json-plus-dependent-contract '(("a" . 100) ("b" . -50)) 50 10 20)))
    (cf-assert-true! "json-dup-sku" (pair? (validate-json-plus-dependent-contract '(("a" . 50) ("a" . 50)) 100 10 20)))
    (cf-assert-true! "json-total-mismatch" (pair? (validate-json-plus-dependent-contract '(("a" . 40)) 50 10 20)))
    (cf-assert-true! "json-bad-window-eq" (pair? (validate-json-plus-dependent-contract '(("a" . 40)) 40 20 20)))
    (cf-assert-true! "json-bad-window-gt" (pair? (validate-json-plus-dependent-contract '(("a" . 40)) 40 30 20)))

    ;; 4. TypeScript dependent validator boundaries & hardening
    (cf-assert-eq! "ts-assign-ok" (validate-typescript-dependent-contract +ts-symtab+ '("orderId") 'OrderSummary 'assign "fee" 'number) '())
    (cf-assert-eq! "ts-ret-ok" (validate-typescript-dependent-contract +ts-symtab+ '("orderId") 'OrderSummary 'return "summary" 'OrderSummary) '())
    (cf-assert-true! "ts-empty-ident" (pair? (validate-typescript-dependent-contract +ts-symtab+ '() 'OrderSummary 'assign "" 'number)))
    (cf-assert-true! "ts-undecl-assign" (pair? (validate-typescript-dependent-contract +ts-symtab+ '() 'OrderSummary 'assign "ghost" 'number)))
    (cf-assert-true! "ts-const-reassign" (pair? (validate-typescript-dependent-contract +ts-symtab+ '("orderId") 'OrderSummary 'assign "orderId" 'string)))
    (cf-assert-true! "ts-undecl-ret" (pair? (validate-typescript-dependent-contract +ts-symtab+ '() 'OrderSummary 'return "ghost" 'OrderSummary)))
    (cf-assert-true! "ts-wrong-ret-type" (pair? (validate-typescript-dependent-contract +ts-symtab+ '() 'OrderSummary 'return "orderId" 'string)))
    (cf-assert-true! "ts-unknown-stmt-kind" (pair? (validate-typescript-dependent-contract +ts-symtab+ '() 'OrderSummary 'delete "fee" 'number)))
    (cf-assert-true! "ts-malformed-symtab" (pair? (validate-typescript-dependent-contract '(123) '() 'OrderSummary 'assign "fee" 'number)))

    ;; 5. All 3 delimited-continuation rollback benchmarks under hermetic caps
    (with-mock-funcs-caps
      (lambda ()
        (let* ((p1 (make-mock-kv-pool 0))
               (r1 (run-dependent-sql-rollback-benchmark p1))
               (p2 (make-mock-kv-pool 0))
               (r2 (run-dependent-json-plus-rollback-benchmark p2))
               (p3 (make-mock-kv-pool 0))
               (r3 (run-dependent-typescript-rollback-benchmark p3)))
          (cf-assert-eq! "sql-bench-ok" (cdr (assq 'sql-accepted? r1)) #t)
          (cf-assert-eq! "sql-bench-rollbacks" (cdr (assq 'kontinuum-rollbacks r1)) 2)
          (cf-assert-eq! "sql-bench-zero-leak" (cdr (assq 'zero-leak? r1)) #t)
          (cf-assert-true! "sql-bench-cuts-waste" (fx> (cdr (assq 'waste-reduction-pct r1)) 50))
          (cf-assert-eq! "json-bench-ok" (cdr (assq 'json-plus-accepted? r2)) #t)
          (cf-assert-eq! "json-bench-rollbacks" (cdr (assq 'kontinuum-rollbacks r2)) 2)
          (cf-assert-eq! "json-bench-zero-leak" (cdr (assq 'zero-leak? r2)) #t)
          (cf-assert-true! "json-bench-cuts-waste" (fx> (cdr (assq 'waste-reduction-pct r2)) 50))
          (cf-assert-eq! "ts-bench-ok" (cdr (assq 'ts-accepted? r3)) #t)
          (cf-assert-eq! "ts-bench-rollbacks" (cdr (assq 'kontinuum-rollbacks r3)) 2)
          (cf-assert-eq! "ts-bench-zero-leak" (cdr (assq 'zero-leak? r3)) #t)
          (cf-assert-true! "ts-bench-cuts-waste" (fx> (cdr (assq 'waste-reduction-pct r3)) 50))))))

  properties:
  (list
    (cf-property 'sql-limit-monotonicity
      (gen-fixnum-range 1 150)
      (lambda (_spec lim)
        (let ((iss (validate-sql-dependent-contract +sql-catalog+ "orders" '("order_id") "amount_usd" lim 100)))
          (if (<= lim 100) (null? iss) (pair? iss))))
      trials: 32 seed: 31101)
    (cf-property 'json-conservation-and-window
      (gen-fixnum-range 1 200)
      (lambda (_spec a)
        (let ((b (fx+ a 50)))
          (and (null? (validate-json-plus-dependent-contract `(("x" . ,a) ("y" . ,b)) (+ a b) 10 20))
               (pair? (validate-json-plus-dependent-contract `(("x" . ,a) ("y" . ,b)) (+ a b 1) 10 20)))))
      trials: 32 seed: 31102))

  worker-setup: (lambda () #t)

  worker-step!:
  (lambda (_ctx tid iter)
    (with-mock-funcs-caps
      (lambda ()
        (let* ((lim (fx+ 1 (fxmodulo (fx+ (fx* tid 7) iter) 100)))
               (iss (validate-sql-dependent-contract +sql-catalog+ "orders" '("order_id" "amount_usd") "amount_usd" lim 100))
               (pool (make-mock-kv-pool 0))
               (res (run-dependent-sql-rollback-benchmark pool)))
          (cf-assert-eq! "conc-sql-ok" iss '())
          (cf-assert-eq! "conc-bench-zero-leak" (cdr (assq 'zero-leak? res)) #t)
          (cf-assert-true! "conc-unknown-stmt-rejected"
            (pair? (validate-typescript-dependent-contract +ts-symtab+ '() 'OrderSummary 'eval "fee" 'number)))))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((sc (cf-jint (cf-jref final-st "selectCols")))
          (ql (cf-jint (cf-jref final-st "queryLimit")))
          (ml (cf-jint (cf-jref final-st "maxLimit")))
          (ni (cf-jint (cf-jref final-st "invoiceItems")))
          (sv (cf-jref final-st "stmtKindValid")))
      (and (or (fx<= sc 0) (fx> ql ml) (fx<= ni 0) (not sv))
           (pair? (validate-sql-dependent-contract +sql-catalog+ "orders" '() #f ql ml))
           (pair? (validate-json-plus-dependent-contract '() 0 10 20))
           (pair? (validate-typescript-dependent-contract +ts-symtab+ '() 'OrderSummary 'delete "fee" 'number))))))

(def (main . args)
  (conformance-funflow-main! ContractDecoderFuncsSpec. args))
