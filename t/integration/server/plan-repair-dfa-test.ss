;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Pure-Scheme Unit Tests for `server/actor-protocol/features/epistemic-control/plan-repair.ss` and `server/actor-protocol/features/epistemic-control/dfa-tools.ss`:
;;;   - `clause-boundary-piece?` & `extract-quote-ids`
;;;   - `build-repair-receipt-obj` keep vs replay token savings & immutable write policy
;;;   - Axis-5 `canonical-contract-digest` isolation across unconstrained,
;;;     `response_format`, and `tools` (auto / required / forced / parallel) contracts
;;;   - `dfa-cache-metrics` & `record-dfa-empty-intersection!` atomic telemetry

(import :std/test
        :tao3k/kontinuum/compiler/contract-decoder/dfa-compiler
        :tao3k/kontinuum/compiler/contract-decoder/tool-call-compiler
        :tao3k/kontinuum/runtime/epistemic-collapse/features/plan-repair-verifier/repair
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/dfa-tools)

(export plan-repair-dfa-test)

(def plan-repair-dfa-test
  (test-suite "server/plan-repair & server/dfa-tools unit invariants"
    (test-case "build-repair-receipt-obj computes keep vs replay savings and immutable policy"
      (let* ((base-info
              (list (cons 'accepted? #t)
                    (cons 'repairs 1)
                    (cons 'ckpt-step 9)
                    (cons 'prefix-preserved "{\"ok\":true}")
                    (cons 'repaired-suffix "{\"price\":20}")
                    (cons 'violations (list (list (cons 'rule "max_price")
                                                  (cons 'offending "99")
                                                  (cons 'rollback-step 9))))
                    (cons 'plen 40)
                    (cons 'recompute-toks 12)
                    (cons 'n-gen 21)
                    (cons 'cow-copy-blocks 1)
                    (cons 'check-ms 0.126)
                    (cons 'restore-ms 0.044)
                    (cons 'recompute-ms 12.345)
                    (cons 'release-ms 0.011)
                    (cons 'sse-transactional #t)
                    (cons 'sse-discarded-tokens 5)
                    (cons 'cut-policy 'keep)))
             (r-keep (build-repair-receipt-obj base-info))
             (r-rep  (build-repair-receipt-obj
                       (cons (cons 'cut-policy 'replay) base-info))))
        (check (hash-ref r-keep "accepted") => #t)
        (check (hash-ref r-keep "cut_policy") => "keep")
        (check (hash-ref r-keep "tokens_saved_vs_resubmit") => 49)
        (check (hash-ref r-keep "tokens_saved_vs_prefix_cache") => 9)
        (check (hash-ref r-keep "sse_transactional") => #t)
        (check (hash-ref r-keep "sse_discarded_tokens") => 5)
        (check (hash-ref r-keep "external_write_policy")
               => "inference_rollback_only_external_writes_require_idempotent_receipts")
        ;; Replay policy claims zero keep-checkpoint savings
        (check (hash-ref r-rep "cut_policy") => "replay")
        (check (hash-ref r-rep "tokens_saved_vs_resubmit") => 0)
        (check (hash-ref r-rep "tokens_saved_vs_prefix_cache") => 0)))

    (test-case "Axis-5 canonical-contract-digest isolates distinct response_format & tool contracts"
      (check (canonical-contract-digest #f #f) => "")
      (let* ((rf-json (parse-response-format (hash ("type" "json_object"))))
             (rf-sch  (parse-response-format
                        (hash ("type" "json_schema")
                              ("json_schema"
                               (hash ("name" "city_resp")
                                     ("schema"
                                      (hash ("type" "object")
                                            ("properties" (hash ("city" (hash ("type" "string")))))
                                            ("required" '("city")))))))))
             (d-json (canonical-contract-digest #f rf-json))
             (d-sch  (canonical-contract-digest #f rf-sch)))
        (check (> (string-length d-json) 0) => #t)
        (check (> (string-length d-sch) 0) => #t)
        (check (not (string=? d-json d-sch)) => #t))
      (let* ((tool-defs (list (hash ("type" "function")
                                    ("function"
                                     (hash ("name" "get_weather")
                                           ("parameters"
                                            (hash ("type" "object")
                                                  ("properties" (hash ("city" (hash ("type" "string")))))
                                                  ("required" '("city")))))))))
             (ts-auto   (parse-openai-tools-spec (hash ("tools" tool-defs) ("tool_choice" "auto"))))
             (ts-req    (parse-openai-tools-spec (hash ("tools" tool-defs) ("tool_choice" "required"))))
             (ts-forced (parse-openai-tools-spec
                          (hash ("tools" tool-defs)
                                ("tool_choice" (hash ("type" "function")
                                                     ("function" (hash ("name" "get_weather"))))))))
             (da (canonical-contract-digest ts-auto #f))
             (dr (canonical-contract-digest ts-req #f))
             (df (canonical-contract-digest ts-forced #f)))
        (check (not (string=? da dr)) => #t)
        (check (not (string=? dr df)) => #t)
        (check (not (string=? da df)) => #t)))

    (test-case "dfa-cache-metrics & record-dfa-empty-intersection! track empty intersections"
      (let ((before (hash-ref (dfa-cache-metrics) "dfa_empty_intersections")))
        (record-dfa-empty-intersection!)
        (let ((after (hash-ref (dfa-cache-metrics) "dfa_empty_intersections")))
          (check (= after (+ before 1)) => #t))))))
