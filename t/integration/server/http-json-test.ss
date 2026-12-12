;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Pure-Scheme Unit Tests for `server/http-plane/http-json.ss`:
;;;   - Sealed 5-route canonical OpenAI entrypoint guard (`canonical-client-route?`,
;;;     `admitted-server-route?`, `assert-admitted-server-route!`)
;;;   - Stop-sequence parsing (max 4, empty filtering), earliest-match indexing & trimming
;;;   - Strict RFC-8259 JSON object validation (`strict-json-object-valid?`)
;;;   - ProducerDigest-salted FNV-1a token vector hashing (`hash-bytes-fnv1a-salted`)
;;;   - Canonical OpenAI + ADR-0014 bi-temporal request envelope validation

(import :std/test
        :tao3k/kontinuum/server/http-plane/http-json)

(export http-json-test)

(def http-json-test
  (test-suite "server/http-json sealed 5-route & wire contract invariants"
    (test-case "Sealed 5-route entrypoint guard blocks ad-hoc route drift fail-closed"
      (check (canonical-client-route? "/v1/chat/completions") => #t)
      (check (canonical-client-route? "/v1/completions") => #t)
      (check (canonical-client-route? "/health") => #f)
      (for-each
        (lambda (r)
          (check (admitted-server-route? r) => #t)
          (check (assert-admitted-server-route! r) => r))
        '("/health" "/v1/models" "/metrics" "/v1/chat/completions" "/v1/completions"))
      (for-each
        (lambda (bad)
          (check (admitted-server-route? bad) => #f)
          (check (with-catch (lambda (_e) 'rejected)
                             (lambda () (assert-admitted-server-route! bad)))
                 => 'rejected))
        '("/v1/marlin/run" "/v1/evolution/propose" "/v1/engine/reset" "/admin")))

    (test-case "Stop-sequence parsing (<=4), earliest-match search & trimming"
      (check (parse-stop-sequences (hash)) => '())
      (check (parse-stop-sequences (hash ("stop" "END"))) => '("END"))
      (check (parse-stop-sequences (hash ("stop" '("" "A" "B" "C" "D" "E"))))
             => '("A" "B" "C" "D"))
      (check (find-earliest-stop-index "hello world STOP later END" '("END" "STOP")) => 12)
      (check (find-earliest-stop-index "no stop here" '("END" "STOP")) => #f)
      (check (trim-at-stop-sequences "alpha;beta;gamma" '(";" "gamma")) => "alpha")
      (check (trim-at-stop-sequences "untouched" '()) => "untouched"))

    (test-case "strict-json-object-valid? enforces RFC-8259 JSON objects"
      (check (strict-json-object-valid? "{\"city\":\"Paris\",\"ok\":true}") => #t)
      (check (strict-json-object-valid? "[1,2,3]") => #f)
      (check (strict-json-object-valid? "\"scalar\"") => #f)
      (check (strict-json-object-valid? "{\"unclosed\":1") => #f)
      (check (strict-json-object-valid? "{\"bad\":\"\\$\"}") => #f))

    (test-case "ProducerDigest-salted FNV-1a isolates identical token vectors across producers"
      (let* ((v '#(101 202 303 404))
             (u1 (hash-bytes-fnv1a v))
             (s1 (hash-bytes-fnv1a-salted v "weights1:0:q4:fp16"))
             (s2 (hash-bytes-fnv1a-salted v "weights2:0:q4:fp16")))
        (check (= u1 (hash-bytes-fnv1a '#(101 202 303 404))) => #t)
        (check (= s1 (hash-bytes-fnv1a-salted v "weights1:0:q4:fp16")) => #t)
        (check (not (= s1 s2)) => #t)
        (check (not (= u1 s1)) => #t)))

    (test-case "validate-canonical-generate-request validates OpenAI & ADR-0014 extensions fail-closed"
      ;; Valid minimal & valid ADR-0014 bi-temporal request
      (check (validate-canonical-generate-request (hash ("model" "qwen") ("prompt" "hi"))) => #f)
      (check (validate-canonical-generate-request
               (hash ("stop" '("A" "B"))
                     ("stream_options" (hash ("include_usage" #t)))
                     ("fact_updates"
                      (list (hash ("id" "fact-1")
                                  ("valid" #t)
                                  ("valid_time" 10)
                                  ("knowledge_time" 20)
                                  ("valid_time_domain" "wall")
                                  ("derivations"
                                   (list (hash ("conclusion" "c1")
                                               ("premises" '("fact-1"))))))))
                     ("context_graph"
                      (hash ("root_id" "root-1")
                            ("wire_format" "compact-canonical")
                            ("producer_digest" (hash ("weights_id" 1) ("kv_layout" 2)))))
                     ("kv_scope"
                      (hash ("domain" "prod")
                            ("principal" "svc-a")
                            ("restriction_digest" "sha256:r1")))
                     ("causal_context"
                      (hash ("query_digest" 999)
                            ("query_cut" (hash ("valid_time" 10) ("knowledge_time" 20)
                                               ("valid_time_domain" "wall")))
                            ("dep_keys" '("fact-1"))
                            ("quarantine" #t)
                            ("open_defeaters" '("d1"))))))
             => #f)
      ;; Fail-closed rejections
      (check (string? (validate-canonical-generate-request "not-an-object")) => #t)
      (check (string? (validate-canonical-generate-request
                        (hash ("stop" '("1" "2" "3" "4" "5"))))) => #t)
      (check (string? (validate-canonical-generate-request
                        (hash ("stream_options" (hash ("include_usage" "yes")))))) => #t)
      (check (string? (validate-canonical-generate-request
                        (hash ("context_graph" (hash ("root_id" "r") ("wire_format" "xml")))))) => #t)
      (check (string? (validate-canonical-generate-request
                        (hash ("causal_context"
                               (hash ("query_digest" 1)
                                     ("query_cut" (hash ("valid_time" 1.5) ("knowledge_time" 2)))))))) => #t)
      (check (string? (validate-canonical-generate-request
                        (hash ("kv_scope" (hash ("domain" "")))))) => #t)
      (check (string? (validate-canonical-generate-request
                        (hash ("fact_updates"
                               (list (hash ("id" "f1")
                                           ("derivations" (list (hash ("conclusion" "") ("premises" '())))))))))) => #t))))
