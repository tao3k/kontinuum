;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/init
        (only-in :tao3k/kontinuum/compiler/contract-decoder/objects
                 decode-report-accepted?
                 decode-report-syntax-masked-count
                 decode-report-contract-backtracks
                 decode-report-plan-poo))
(export contract-decoder-test)

(def contract-decoder-test
  (test-suite "Compiler.contract-decoder"
    (test-case "Gerbil-Parser LR checkpoint masking + POO ObjectContract backtracking"
      (let* ((state-mod (.get Runtime recurrent-state))
             (decoder-mod (.get Compiler contract-decoder))
             (pool ((.get state-mod create-kv-pool) 64))
             (model-step
              (lambda (prefix _banned)
                (case (length prefix)
                  ((0) '("BOGUS" "plan"))
                  ((1) '("{" ";"))
                  ((2) '("budget"))
                  ((3) '("="))
                  ((4) '("100"))
                  ((5) '(";"))
                  ((6) '("step"))
                  ((7) '("s1"))
                  ((8) '("="))
                  ((9) '("60"))
                  ((10) '(";"))
                  ((11) '("step"))
                  ((12) '("s2"))
                  ((13) '("="))
                  ((14) '("70" "35"))
                  ((15) '(";"))
                  ((16) '("}"))
                  (else '()))))
             (rep ((.get decoder-mod decode-with-structural-contract) pool model-step 40)))
        (check (decode-report-accepted? rep) => #t)
        (check (> (decode-report-syntax-masked-count rep) 0) => #t)
        (check (decode-report-contract-backtracks rep) => 1)
        (check (.@ (decode-report-plan-poo rep) budget) => 100)
        (check ((.get decoder-mod validate-plan-poo) (decode-report-plan-poo rep)) => '())))

    (test-case "Multi-violation adversarial plan (syntax + duplicate step + budget overflow) cuts token waste >70%"
      (let* ((state-mod (.get Runtime recurrent-state))
             (decoder-mod (.get Compiler contract-decoder))
             (kpool ((.get state-mod create-kv-pool) 128))
             (bpool ((.get state-mod create-kv-pool) 128))
             (bench ((.get decoder-mod run-adversarial-contract-benchmark) kpool bpool)))
        (check (cdr (assq 'kontinuum-accepted? bench)) => #t)
        (check (cdr (assq 'kontinuum-backtracks bench)) => 2)
        (check (>= (cdr (assq 'kontinuum-syntax-masks bench)) 3) => #t)
        (check (>= (cdr (assq 'waste-reduction-pct bench)) 70) => #t)))

    (test-case "Dependent SQL cross-clause schema & limit rollback cuts token waste >80% with zero KV leaks"
      (let* ((state-mod (.get Runtime recurrent-state))
             (decoder-mod (.get Compiler contract-decoder))
             (pool ((.get state-mod create-kv-pool) 64))
             (res ((.get decoder-mod run-dependent-sql-rollback-benchmark) pool)))
        (check (cdr (assq 'sql-accepted? res)) => #t)
        (check (cdr (assq 'kontinuum-rollbacks res)) => 2)
        (check (>= (cdr (assq 'waste-reduction-pct res)) 80) => #t)
        (check (cdr (assq 'zero-leak? res)) => #t)))

    (test-case "Dependent JSON Schema+ cross-field arithmetic & unique-SKU rollback cuts token waste >70% with zero KV leaks"
      (let* ((state-mod (.get Runtime recurrent-state))
             (decoder-mod (.get Compiler contract-decoder))
             (pool ((.get state-mod create-kv-pool) 128))
             (res ((.get decoder-mod run-dependent-json-plus-rollback-benchmark) pool)))
        (check (cdr (assq 'json-plus-accepted? res)) => #t)
        (check (cdr (assq 'kontinuum-rollbacks res)) => 2)
        (check (>= (cdr (assq 'waste-reduction-pct res)) 70) => #t)
        (check (cdr (assq 'zero-leak? res)) => #t)))

    (test-case "Dependent TypeScript AST scope, const-immutability & return-type rollback cuts token waste >80% with zero KV leaks"
      (let* ((state-mod (.get Runtime recurrent-state))
             (decoder-mod (.get Compiler contract-decoder))
             (pool ((.get state-mod create-kv-pool) 128))
             (res ((.get decoder-mod run-dependent-typescript-rollback-benchmark) pool)))
        (check (cdr (assq 'ts-accepted? res)) => #t)
        (check (cdr (assq 'kontinuum-rollbacks res)) => 2)
        (check (>= (cdr (assq 'waste-reduction-pct res)) 80) => #t)
        (check (cdr (assq 'zero-leak? res)) => #t)))))
