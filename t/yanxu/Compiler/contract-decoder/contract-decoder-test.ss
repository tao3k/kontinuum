;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-arena-runtime :std/test
        :clan/poo/object
        :tao3k/kontinuum/csrc/ffi
        :tao3k/kontinuum/init
        :tao3k/kontinuum/compiler/contract-decoder/dfa-compiler
        :tao3k/kontinuum/compiler/contract-decoder/plan-validator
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
        (check (cdr (assq 'zero-leak? res)) => #t)))

    (test-case "Byte-DFA JSON Schema hardening: JSON-safe pattern, required+>6 optional, nullable, additionalProperties, control escapes & bounds"
      ;; 1. RFC 8259 control-char escaping in canonical-json-string
      (check (canonical-json-string (string #\backspace (integer->char 12) (integer->char 1)))
             => "\"\\b\\f\\u0001\"")
      ;; 2. JSON Schema string pattern never admits unescaped quotes, backslashes, or raw newlines
      (let* ((pat-rf (parse-response-format
                       (hash ("type" "json_schema")
                             ("json_schema"
                              (hash ("name" "pat_safe")
                                    ("schema" (hash ("type" "object")
                                                    ("properties" (hash ("code" (hash ("type" "string") ("pattern" "^foo.+$")))))
                                                    ("required" (list "code")))))))))
             (pat-dfa (compile-response-format->c-dfa pat-rf)))
        (try
          (check (byte-dfa-match-utf8 pat-dfa "{\"code\":\"foo-bar\"}") => 1)
          (check (byte-dfa-match-utf8 pat-dfa "{\"code\":\"foo\"bar\"}") => 0)
          (check (byte-dfa-match-utf8 pat-dfa "{\"code\":\"foo\\bar\"}") => 0)
          (check (byte-dfa-match-utf8 pat-dfa "{\"code\":\"foo\nbar\"}") => 0)
          (finally (emmu-dfa-destroy! pat-dfa))))
      ;; 3. Object with 2 required + 8 optional fields enforces ALL required fields in O(m+k) states
      (let* ((props (hash ("req1" (hash ("type" "integer")))
                          ("req2" (hash ("type" "string") ("nullable" #t)))
                          ("opt1" (hash ("type" "boolean")))
                          ("opt2" (hash ("type" "integer")))
                          ("opt3" (hash ("type" "string")))
                          ("opt4" (hash ("type" "boolean")))
                          ("opt5" (hash ("type" "integer")))
                          ("opt6" (hash ("type" "string")))
                          ("opt7" (hash ("type" "boolean")))
                          ("opt8" (hash ("type" "integer")))))
             (obj-rf (parse-response-format
                       (hash ("type" "json_schema")
                             ("json_schema"
                              (hash ("name" "wide_obj")
                                    ("schema" (hash ("type" "object")
                                                    ("properties" props)
                                                    ("required" (list "req1" "req2")))))))))
             (obj-dfa (compile-response-format->c-dfa obj-rf)))
        (try
          (check (byte-dfa-match-utf8 obj-dfa "{}") => 0)
          (check (byte-dfa-match-utf8 obj-dfa "{\"req1\":1}") => 0)
          (check (byte-dfa-match-utf8 obj-dfa "{\"req1\":1,\"req2\":null}") => 1)
          (check (byte-dfa-match-utf8 obj-dfa "{\"req1\":1,\"req2\":\"ok\",\"opt3\":\"hi\",\"opt7\":true}") => 1)
          (check (byte-dfa-match-utf8 obj-dfa "{\"req1\":1,\"req2\":42}") => 0)
          (finally (emmu-dfa-destroy! obj-dfa))))
      ;; 4. Typed additionalProperties map schema (Record<string, integer>)
      (let* ((map-rf (parse-response-format
                       (hash ("type" "json_schema")
                             ("json_schema"
                              (hash ("name" "int_map")
                                    ("schema" (hash ("type" "object")
                                                    ("additionalProperties" (hash ("type" "integer"))))))))))
             (map-dfa (compile-response-format->c-dfa map-rf)))
        (try
          (check (byte-dfa-match-utf8 map-dfa "{}") => 1)
          (check (byte-dfa-match-utf8 map-dfa "{\"a\":1,\"b\":-42}") => 1)
          (check (byte-dfa-match-utf8 map-dfa "{\"a\":\"bad\"}") => 0)
          (finally (emmu-dfa-destroy! map-dfa))))
      ;; 5. Inverted bounds raise errors cleanly
      (check (with-catch (lambda (_e) 'err) (lambda () (parse-regex-string "a{5,2}"))) => 'err)
      (check (with-catch (lambda (_e) 'err)
               (lambda ()
                 (json-schema->regex (hash ("type" "array") ("minItems" 4) ("maxItems" 2)))))
             => 'err)
      (check (with-catch (lambda (_e) 'err)
               (lambda ()
                 (json-schema->regex (hash ("type" "string") ("minLength" 5) ("maxLength" 1)))))
             => 'err))

    (test-case "Phase 3 single-source plan-validator: budget, quote-id, tool allowlist & contextual digit mask"
      (let* ((c (parse-plan-contract
                  (hash ("allowed_tools" (list "book_flight"))
                        ("valid_quote_ids" (list "Q-1001" "Q-1002"))
                        ("max_budget" 150)
                        ("strict_json_lines" #t))))
             (v-ok (validate-plan-text c "{\"tool\":\"book_flight\",\"quote\":\"Q-1001\",\"price\":120}"))
             (v-bad (validate-plan-text c "{\"tool\":\"book_flight\",\"quote\":\"Q-1001\",\"price\":1800}"))
             (v-q (validate-plan-text c "{\"tool\":\"book_flight\",\"quote\":\"Q-9999\",\"price\":80}")))
        (check (car v-ok) => #t)
        (check (car v-bad) => #f)
        (check (cdr (assq 'rule (cdr v-bad))) => "budget_exceeded")
        (check (car v-q) => #f)
        (check (cdr (assq 'rule (cdr v-q))) => "stale_quote_id")
        (let* ((rule (make-contextual-rule (cdr v-bad) c))
               (spec (compute-contextual-banned-digits (list rule) "{\"price\":")))
          (check (car spec) => 'allow)
          (check (not (memv 1 (cdr spec))) => #t))))))
