;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Pure-Scheme Unit Tests for `runtime/emmu-kv/features/kv-tiering-projection/kv-scope.ss`:
;;;   - Opaque gateway-supplied 4-tuple KV prefix isolation
;;;     `(domain, principal, restriction_digest, producer_key)`
;;;   - Cross-domain, cross-principal, restriction-mismatch, and producer-drift
;;;     KV cache reuse rejection with atomic `/metrics` accounting.

(import :std/test
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-scope/scope)

(export kv-scope-test)

(def kv-scope-test
  (test-suite "server/kv-scope physical 4-tuple KV prefix isolation"
    (test-case "4-tuple KV prefix isolation blocks cross-domain/principal/restriction/producer reuse"
      (reset-kv-scope-metrics!)
      (let* ((s-a1 (parse-kv-scope
                     (hash ("kv_scope" (hash ("domain" "prod") ("principal" "alice") ("restriction_digest" "r1"))))
                     "1:0:1:16"))
             (s-a1-same (parse-kv-scope
                          (hash ("kv_scope" (hash ("domain" "prod") ("principal" "alice") ("restriction_digest" "r1"))))
                          "1:0:1:16"))
             (s-dom (parse-kv-scope
                      (hash ("kv_scope" (hash ("domain" "staging") ("principal" "alice") ("restriction_digest" "r1"))))
                      "1:0:1:16"))
             (s-prin (parse-kv-scope
                       (hash ("kv_scope" (hash ("domain" "prod") ("principal" "bob") ("restriction_digest" "r1"))))
                       "1:0:1:16"))
             (s-rest (parse-kv-scope
                       (hash ("kv_scope" (hash ("domain" "prod") ("principal" "alice") ("restriction_digest" "r2"))))
                       "1:0:1:16"))
             (s-prod (kv-scope-with-producer s-a1 "2:0:1:16")))
        (check (kv-scope-explicit? s-a1) => #t)
        (check (kv-scope-explicit? (default-kv-scope "1:0:1:16")) => #f)
        (let-values (((ok r) (kv-scope-admit-prefix s-a1 s-a1-same "p1" "p1")))
          (check ok => #t)
          (check r => "isolated-prefix-reusable"))
        (let-values (((ok r) (kv-scope-admit-prefix s-a1 s-dom "p1" "p1")))
          (check ok => #f)
          (check r => "cross-domain-kv-blocked"))
        (let-values (((ok r) (kv-scope-admit-prefix s-a1 s-prin "p1" "p1")))
          (check ok => #f)
          (check r => "cross-principal-kv-blocked"))
        (let-values (((ok r) (kv-scope-admit-prefix s-a1 s-rest "p1" "p1")))
          (check ok => #f)
          (check r => "restriction-mismatch-kv-blocked"))
        (let-values (((ok r) (kv-scope-admit-prefix s-a1 s-prod "p1" "p1")))
          (check ok => #f)
          (check r => "prefix-mismatch"))
        (let ((m (kv-scope-metrics)))
          (check (hash-get m "kv_prefix_admitted") => 1)
          (check (hash-get m "kv_prefix_blocked_domain") => 1)
          (check (hash-get m "kv_prefix_blocked_principal") => 1)
          (check (hash-get m "kv_prefix_blocked_restriction") => 1)
          (check (hash-get m "kv_prefix_blocked_prefix") => 1))))

    (test-case "kv-scope falls back cleanly to context_graph.kv_scope and default scope"
      (let* ((s-cg (parse-kv-scope
                     (hash ("context_graph" (hash ("root_id" "r")
                                                  ("kv_scope" (hash ("domain" "tenant-a")
                                                                    ("principal" "svc-1")
                                                                    ("restriction_digest" "sha256:abc"))))))
                     "1:0:1:16"))
             (s-def (parse-kv-scope (hash ("prompt" "hello")) "1:0:1:16"))
             (h (kv-scope->hash s-cg "isolated-prefix-reusable")))
        (check (kv-scope-explicit? s-cg) => #t)
        (check (kv-scope-domain s-cg) => "tenant-a")
        (check (kv-scope-explicit? s-def) => #f)
        (check (kv-scope-domain s-def) => default-kv-domain)
        (check (hash-get h "domain") => "tenant-a")
        (check (hash-get (hash-get h "kv_prefix_decision") "reuse_admitted") => #t)))))
