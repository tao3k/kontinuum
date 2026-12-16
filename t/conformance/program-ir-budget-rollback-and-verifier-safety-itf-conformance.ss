;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `compiler/program-ir/core.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/compiler/program-ir/core)

(include "conformance-funflow-runner.ss")

(.def (ProgramIrBudgetRollbackSpec. @ ConformanceFunflowSpec.)
  target-name:          "program-ir-budget-rollback-and-verifier-safety"
  source-path:          "compiler/program-ir/core.ss"
  boundary-probe-id:    "program-ir-budget-rollback-and-verifier-safety:budget-noeval-rollback-cow-and-verifier-bounds"
  concurrency-probe-id: "program-ir-budget-rollback-and-verifier-safety:concurrent-8thread-validate-parse-and-verify-storm"
  attack-probe-id:      "program-ir-budget-rollback-and-verifier-safety:attack:rlvr-eval-injection-neg-budget-or-inf-margin-bypass"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((mt   (cf-jint (cf-jref st "maxTokens")))
           (ut   (cf-jint (cf-jref st "usedTokens")))
           (mb   (cf-jint (cf-jref st "maxBranches")))
           (ur   (cf-jint (cf-jref st "usedRewinds")))
           (mr   (cf-jint (cf-jref st "maxRewinds")))
           (sav  (cf-jint (cf-jref st "savedPrefixBlocks")))
           (bud  (make-program-budget mt mb mr 60000)))
      (cf-assert-true! "trace-params-valid" (program-budget-params-valid? mt mb mr 60000))
      (cf-assert-true! "trace-admit-or-full"
        (if (fx< ut mt)
          (program-budget-admit-step? bud ut ur 120.0)
          (not (program-budget-admit-step? bud ut ur 120.0))))
      (cf-assert-true! "trace-saved-nonneg" (fx>= sav 0))))

  boundary-check!:
  (lambda ()
    ;; 1. Program IR & Verifier validation + parsing (positive & negative corners)
    (let* ((good-bud (hash ("max_tokens" 512) ("max_branches" 4) ("max_rewinds" 2) ("max_wall_ms" 10000)))
           (good-v   (hash ("kind" "json_schema_keys")
                           ("required_keys" '("answer" "score"))
                           ("forbid_substrings" '("SECRET"))
                           ("timeout_ms" 1500)))
           (good-p   (hash ("strategy" "fork_on_uncertainty")
                           ("budget" good-bud)
                           ("branches" 3)
                           ("max_branch_tokens" 128)
                           ("temperature" 0.5)
                           ("top_p" 0.95)
                           ("base_seed" 42)
                           ("turns" 2)
                           ("loop_target_passes" 2)
                           ("margin_threshold" 1.5)
                           ("fork_margin_threshold" 2.5)
                           ("clause_delimiters" '("." "\n"))
                           ("branch_initial_bans" '("TODO"))
                           ("linear_effect_id" "eff-1")
                           ("dfa_regex" "[0-9]+")
                           ("return_token_ids" #t)
                           ("return_logprobs" #f)
                           ("verify_0ulp" #t)
                           ("speculative_w" 4)
                           ("use_lineage_pool" #t)
                           ("verifier" good-v)))
           (spec     (parse-inference-program-spec good-p)))
      (cf-assert-false! "valid-prog-ok" (validate-inference-program-obj good-p))
      (cf-assert-eq! "parsed-strategy" (program-spec-strategy spec) "fork_on_uncertainty")
      (cf-assert-eq! "parsed-branches" (program-spec-branches spec) 3)
      (cf-assert-eq! "parsed-spec-w" (program-spec-speculative-w spec) 4)
      (cf-assert-eq! "parsed-v-kind" (verifier-spec-kind (program-spec-verifier spec)) "json_schema_keys")
      ;; Code injection & schema rejections
      (cf-assert-true! "reject-non-ht-prog" (string? (validate-inference-program-obj 123)))
      (cf-assert-true! "reject-eval-prog"
        (string? (validate-inference-program-obj (hash ("strategy" "race_verified") ("budget" good-bud) ("eval" "1")))))
      (cf-assert-true! "reject-bad-strategy"
        (string? (validate-inference-program-obj (hash ("strategy" "arbitrary") ("budget" good-bud)))))
      (cf-assert-true! "reject-over-cap-tokens"
        (string? (validate-inference-program-obj
                   (hash ("strategy" "race_verified")
                         ("budget" (hash ("max_tokens" 9999) ("max_branches" 2) ("max_rewinds" 0) ("max_wall_ms" 1000)))))))
      (cf-assert-true! "reject-nan-temp"
        (string? (validate-inference-program-obj (hash ("strategy" "race_verified") ("budget" good-bud) ("temperature" +nan.0)))))
      (cf-assert-true! "reject-inf-fork-margin"
        (string? (validate-inference-program-obj (hash ("strategy" "race_verified") ("budget" good-bud) ("fork_margin_threshold" +inf.0)))))
      (cf-assert-true! "reject-parse-invalid-prog"
        (cf-rejects-error? (lambda () (parse-inference-program-spec (hash ("strategy" "bad"))))))
      ;; Verifier validation: sql_readonly / regex_match / python_unittest / shell_cmd
      (cf-assert-true! "reject-verifier-shell" (string? (validate-verifier-obj (hash ("kind" "none") ("shell_cmd" "id")))))
      (cf-assert-true! "reject-regex-missing-pat" (string? (validate-verifier-obj (hash ("kind" "regex_match")))))
      (cf-assert-true! "reject-sql-missing-query" (string? (validate-verifier-obj (hash ("kind" "sql_readonly")))))
      (cf-assert-false! "accept-sql-with-query"
        (validate-verifier-obj (hash ("kind" "sql_readonly") ("sql_assert_query" "SELECT 1"))))
      (cf-assert-true! "reject-py-missing-harness" (string? (validate-verifier-obj (hash ("kind" "python_unittest")))))
      (cf-assert-true! "reject-bad-timeout" (string? (validate-verifier-obj (hash ("kind" "none") ("timeout_ms" 10)))))
      (cf-assert-eq! "parse-verifier-false-default" (verifier-spec-kind (parse-verifier-spec #f)) "none")
      (cf-assert-true! "reject-parse-verifier-non-ht" (cf-rejects-error? (lambda () (parse-verifier-spec 42)))))

    ;; 2. RLVR rollout validation & parsing (including hardened eval-injection block)
    (let* ((good-rl (hash ("group_size" 4) ("base_seed" 7) ("turns" 2)
                          ("max_tokens" 64) ("max_wall_ms" 5000)
                          ("temperature" 0.7) ("top_p" 0.9) ("speculative_w" 2)))
           (rl-spec (parse-rlvr-rollout->program-spec good-rl)))
      (cf-assert-false! "valid-rlvr-ok" (validate-rlvr-rollout-obj good-rl))
      (cf-assert-eq! "rlvr-strategy" (program-spec-strategy rl-spec) "rlvr_group")
      (cf-assert-eq! "rlvr-branches" (program-spec-branches rl-spec) 4)
      (cf-assert-true! "reject-rlvr-eval-injection"
        (string? (validate-rlvr-rollout-obj (hash ("group_size" 2) ("eval" "(exit 1)")))))
      (cf-assert-true! "reject-rlvr-scheme-injection"
        (string? (validate-rlvr-rollout-obj (hash ("group_size" 2) ("scheme" "x")))))
      (cf-assert-true! "reject-rlvr-nan-temp"
        (string? (validate-rlvr-rollout-obj (hash ("group_size" 2) ("temperature" +nan.0)))))
      (cf-assert-true! "reject-parse-rlvr-eval"
        (cf-rejects-error? (lambda () (parse-rlvr-rollout->program-spec (hash ("eval" "bad")))))))

    ;; 3. Formal-invariant algebra: budget, rollback, COW savings, fork, receipt
    (let ((bud (make-program-budget 100 4 2 5000)))
      (cf-assert-true! "budget-step-ok" (program-budget-admit-step? bud 10 1 100.0))
      (cf-assert-false! "budget-step-neg-toks" (program-budget-admit-step? bud -1 0 10.0))
      (cf-assert-false! "budget-step-neg-rewinds" (program-budget-admit-step? bud 10 -1 10.0))
      (cf-assert-false! "budget-step-neg-elapsed" (program-budget-admit-step? bud 10 0 -1.0))
      (cf-assert-false! "budget-step-nan-elapsed" (program-budget-admit-step? bud 10 0 +nan.0))
      (cf-assert-false! "budget-step-at-cap" (program-budget-admit-step? bud 100 0 10.0))
      (cf-assert-false! "budget-step-over-rewinds" (program-budget-admit-step? bud 10 3 10.0))
      (cf-assert-false! "budget-step-over-wall" (program-budget-admit-step? bud 10 0 5000.0))
      (cf-assert-eq! "cow-saved-4x3" (program-cow-prefix-blocks-saved 4 3) 9)
      (cf-assert-eq! "cow-saved-1x3" (program-cow-prefix-blocks-saved 1 3) 0)
      (cf-assert-eq! "trunk-saved-4x10" (program-trunk-tokens-saved 4 10) 30)
      (cf-assert-eq! "trunk-saved-1x10" (program-trunk-tokens-saved 1 10) 0)
      (cf-assert-true! "branch-rb-valid" (branch-rollback-valid? 4 8 1 2))
      (cf-assert-false! "branch-rb-underflow" (branch-rollback-valid? 9 8 1 2))
      (cf-assert-true! "rollback-coherent-ok" (program-branch-rollback-coherent? 8 8 3 5 8 3 5 4 2 2))
      (cf-assert-false! "rollback-coherent-neg" (program-branch-rollback-coherent? -1 -1 -1 -1 -1 -1 -1 -1 -1 -1))
      (cf-assert-false! "rollback-coherent-eff-drift" (program-branch-rollback-coherent? 8 8 3 5 8 3 5 4 2 3))
      (cf-assert-true! "receipt-valid-0ulp" (rollout-receipt-valid? 4 3 9 1 0 0))
      (cf-assert-false! "receipt-audit-drift" (rollout-receipt-valid? 4 3 9 1 1 0))
      (cf-assert-false! "receipt-neg-audit" (rollout-receipt-valid? 4 3 9 -1 0 0))
      (cf-assert-false! "receipt-neg-drift" (rollout-receipt-valid? 4 3 9 0 -1 0))
      (cf-assert-false! "receipt-leaked-slabs" (rollout-receipt-valid? 4 3 9 1 0 1))
      (cf-assert-true! "fork-admit-ok" (program-uncertainty-fork-admit? #f 4 2 0.5 2.0))
      (cf-assert-false! "fork-already-forked" (program-uncertainty-fork-admit? #t 4 2 0.5 2.0))
      (cf-assert-false! "fork-neg-margin" (program-uncertainty-fork-admit? #f 4 2 -0.5 2.0))
      (cf-assert-false! "fork-inf-thresh" (program-uncertainty-fork-admit? #f 4 2 0.5 +inf.0))
      (cf-assert-false! "fork-nan-margin" (program-uncertainty-fork-admit? #f 4 2 +nan.0 2.0)))

    ;; 4. Built-in verifiers & fenced code extraction + fault counter
    (reset-program-ir-core-fault-count!)
    (cf-assert-eq! "extract-fenced" (extract-fenced-code-block "hi\n```json\n{\"a\":1}\n```\n") "{\"a\":1}")
    (let ((v-json (parse-verifier-spec (hash ("kind" "json_schema_keys")
                                             ("required_keys" '("a"))
                                             ("forbid_substrings" '("bad")))))
          (v-cont (parse-verifier-spec (hash ("kind" "contains_all")
                                             ("contains_all" '("OK"))
                                             ("forbid_substrings" '("FAIL")))))
          (v-forb (parse-verifier-spec (hash ("kind" "forbid_substrings")
                                             ("forbid_substrings" '("DROP")))))
          (v-none (parse-verifier-spec #f)))
      (let-values (((ok1 _r1 d1 _h1) (verify-candidate-builtin v-json "prefix {\"a\": 42} suffix")))
        (cf-assert-true! "builtin-json-pass" ok1)
        (cf-assert-eq! "builtin-json-diag" d1 "json_verified"))
      (let-values (((ok2 _r2 d2 _h2) (verify-candidate-builtin v-json "not json at all")))
        (cf-assert-false! "builtin-json-fail" ok2)
        (cf-assert-eq! "builtin-json-fail-diag" d2 "json_parse_failed"))
      (cf-assert-true! "fault-count-incremented" (fx>= (program-ir-core-fault-count) 1))
      (let-values (((ok3 _r3 _d3 _h3) (verify-candidate-builtin v-json "{\"b\": 1}")))
        (cf-assert-false! "builtin-json-missing-key" ok3))
      (let-values (((ok4 _r4 _d4 h4) (verify-candidate-builtin v-json "{\"a\": \"BAD\"}")))
        (cf-assert-false! "builtin-json-forbid" ok4)
        (cf-assert-eq! "builtin-json-forbid-hint" h4 "bad"))
      (let-values (((ok5 _r5 _d5 _h5) (verify-candidate-builtin v-cont "status: ok")))
        (cf-assert-true! "builtin-cont-pass" ok5))
      (let-values (((ok6 _r6 _d6 _h6) (verify-candidate-builtin v-cont "status: ok FAIL")))
        (cf-assert-false! "builtin-cont-forbid" ok6))
      (let-values (((ok7 _r7 _d7 _h7) (verify-candidate-builtin v-forb "SELECT 1")))
        (cf-assert-true! "builtin-forb-pass" ok7))
      (let-values (((ok8 _r8 _d8 _h8) (verify-candidate-builtin v-forb "drop table")))
        (cf-assert-false! "builtin-forb-fail" ok8))
      (let-values (((ok9 _r9 _d9 _h9) (verify-candidate-builtin v-none "anything")))
        (cf-assert-true! "builtin-none-pass" ok9))))

  worker-step!:
  (lambda (_ctx _w _i)
    (let* ((bud (make-program-budget 256 8 4 60000))
           (v   (parse-verifier-spec (hash ("kind" "json_schema_keys") ("required_keys" '("ans")))))
           (p   (hash ("strategy" "race_verified")
                      ("budget" (hash ("max_tokens" 256) ("max_branches" 4) ("max_rewinds" 2) ("max_wall_ms" 5000)))
                      ("verifier" (hash ("kind" "json_object"))))))
      (cf-assert-false! "conc-valid" (validate-inference-program-obj p))
      (cf-assert-true! "conc-admit" (program-budget-admit-step? bud 12 1 50.0))
      (cf-assert-false! "conc-neg-rej" (program-budget-admit-step? bud -1 0 50.0))
      (cf-assert-false! "conc-inf-fork-rej" (program-uncertainty-fork-admit? #f 4 2 0.5 +inf.0))
      (let-values (((ok? _r _d _h) (verify-candidate-builtin v "{\"ans\": 1}")))
        (cf-assert-true! "conc-verify-ok" ok?))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((ut  (cf-jint (cf-jref final-st "usedTokens")))
          (ur  (cf-jint (cf-jref final-st "usedRewinds")))
          (sav (cf-jint (cf-jref final-st "savedPrefixBlocks")))
          (us  (cf-jbool (cf-jref final-st "unsafeObserved"))))
      (when (or us (fx< ut 0) (fx< ur 0) (fx< sav 0))
        (let ((bud (make-program-budget 256 4 2 5000)))
          (cf-assert-true! "attack-rlvr-eval-blocked"
            (string? (validate-rlvr-rollout-obj (hash ("group_size" 4) ("eval" "(system \"id\")")))))
          (cf-assert-false! "attack-neg-tokens-blocked"
            (program-budget-admit-step? bud ut ur -1.0))
          (cf-assert-false! "attack-inf-margin-blocked"
            (program-uncertainty-fork-admit? #f 4 2 1.0 +inf.0))
          (cf-assert-false! "attack-neg-rollback-blocked"
            (program-branch-rollback-coherent? -1 -1 0 0 -1 0 0 -1 0 0)))))))

(def (main . args)
  (conformance-funflow-main! ProgramIrBudgetRollbackSpec. args))
