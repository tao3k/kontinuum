;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unit tests for `server/route-contract.ss`, strict one-shot
;;; AuthorizedEffectToken mediation in `server/security-gates.ss`, and
;;; multi-provider exchange join in `server/epistemic-consolidation.ss`.

(import :std/test
        :tao3k/kontinuum/runtime/temporal-causality/store
        :tao3k/kontinuum/server/route-contract
        :tao3k/kontinuum/server/http-json
        :tao3k/kontinuum/server/security-gates
        :tao3k/kontinuum/server/epistemic-consolidation)

(export strict-mediation-exchange-test)

(def strict-mediation-exchange-test
  (test-suite "Sealed Route Contract Split, Strict One-Shot Mediation & Provider Exchange Join"
    (test-case "Route contract module enforces closed 5-route surface independently of http-json"
      (check (length +admitted-server-routes+) => 5)
      (check (canonical-client-route? "/v1/chat/completions") => #t)
      (check (admitted-server-route? "/v1/custom") => #f)
      (check (validate-canonical-generate-request (hash ("prompt" "hi"))) => #f))

    (test-case "Strict one-shot AuthorizedEffectToken fences replay, root-fork, stale epoch, and indeterminate observation"
      (reset-security-gates-state!)
      (let* (;; 1. Issue token t1 on channel ch-a at live evolution epoch 1
             (r-iss1
              (evaluate-security-gates!
                (hash ("security_gates"
                       (hash ("action" "issue_effect_token")
                             ("channel_id" "ch-a")
                             ("nonce" "n-1")
                             ("policy_digest" "sha256:pol-1")
                             ("now_tick" 100)
                             ("expiry" 500))))
                1))
             (rc1 (security-gates-res-receipt r-iss1))
             (tid1 (hash-get rc1 "token_id"))
             (root0 (hash-get rc1 "expected_root"))
             ;; 2. Forked expected_root rejected HTTP 409 without mutating state
             (r-fork
              (evaluate-security-gates!
                (hash ("security_gates"
                       (hash ("action" "mediate_effect_token")
                             ("token_id" tid1)
                             ("expected_root" "forged-root")
                             ("now_tick" 120)
                             ("observation" "ok"))))
                1))
             ;; 3. Valid strict consumption commits and advances root0 -> root1
             (r-ok
              (evaluate-security-gates!
                (hash ("security_gates"
                       (hash ("action" "mediate_effect_token")
                             ("token_id" tid1)
                             ("expected_root" root0)
                             ("now_tick" 120)
                             ("observation" "applied-write"))))
                1))
             (root1 (hash-get (security-gates-res-receipt r-ok) "after_root"))
             ;; 4. Replaying same token t1 rejected HTTP 409 (token_reuse)
             (r-replay
              (evaluate-security-gates!
                (hash ("security_gates"
                       (hash ("action" "mediate_effect_token")
                             ("token_id" tid1)
                             ("expected_root" root1)
                             ("now_tick" 125)
                             ("observation" "replay"))))
                1))
             ;; 5. Indeterminate observation (no observation string) still fences nonce n-2
             (r-iss2
              (evaluate-security-gates!
                (hash ("security_gates"
                       (hash ("action" "issue_effect_token")
                             ("channel_id" "ch-a")
                             ("nonce" "n-2")
                             ("now_tick" 130)
                             ("expiry" 500))))
                1))
             (tid2 (hash-get (security-gates-res-receipt r-iss2) "token_id"))
             (r-indet
              (evaluate-security-gates!
                (hash ("security_gates"
                       (hash ("action" "mediate_effect_token")
                             ("token_id" tid2)
                             ("expected_root" root1)
                             ("now_tick" 135))))
                1))
             (r-indet-replay
              (evaluate-security-gates!
                (hash ("security_gates"
                       (hash ("action" "mediate_effect_token")
                             ("token_id" tid2)
                             ("expected_root" root1)
                             ("now_tick" 140)
                             ("observation" "retry"))))
                1))
             ;; 6. Epoch bump 1 -> 2 fences epoch-1 token t3 with stale_revocation_epoch (HTTP 409)
             (r-iss3
              (evaluate-security-gates!
                (hash ("security_gates"
                       (hash ("action" "issue_effect_token")
                             ("channel_id" "ch-a")
                             ("nonce" "n-3")
                             ("now_tick" 150)
                             ("expiry" 500))))
                1))
             (tid3 (hash-get (security-gates-res-receipt r-iss3) "token_id"))
             (r-stale
              (evaluate-security-gates!
                (hash ("security_gates"
                       (hash ("action" "mediate_effect_token")
                             ("token_id" tid3)
                             ("expected_root" root1)
                             ("now_tick" 155)
                             ("observation" "late"))))
                2))
             (m (security-gates-metrics)))
        (check (security-gates-res-admitted? r-iss1) => #t)
        (check (security-gates-res-admitted? r-fork) => #f)
        (check (security-gates-res-http-status r-fork) => 409)
        (check (security-gates-res-error-code r-fork) => "execution_root_fork")
        (check (security-gates-res-admitted? r-ok) => #t)
        (check (hash-get (security-gates-res-receipt r-ok) "outcome") => "committed")
        (check (not (string=? root0 root1)) => #t)
        (check (security-gates-res-admitted? r-replay) => #f)
        (check (security-gates-res-http-status r-replay) => 409)
        (check (security-gates-res-error-code r-replay) => "token_reuse")
        (check (security-gates-res-admitted? r-indet) => #t)
        (check (hash-get (security-gates-res-receipt r-indet) "outcome") => "indeterminate")
        (check (hash-get (security-gates-res-receipt r-indet) "after_root") => root1)
        (check (security-gates-res-admitted? r-indet-replay) => #f)
        (check (security-gates-res-error-code r-indet-replay) => "token_reuse")
        (check (security-gates-res-admitted? r-stale) => #f)
        (check (security-gates-res-http-status r-stale) => 409)
        (check (security-gates-res-error-code r-stale) => "stale_revocation_epoch")
        (check (hash-get m "effect_tokens_issued") => 3)
        (check (hash-get m "strict_effects_committed") => 1)
        (check (hash-get m "strict_effects_indeterminate") => 1)
        (check (hash-get m "strict_effects_rejected") => 4)))

    (test-case "Multi-provider exchange join rejects conflicting retries and missing providers, publishes clean join"
      (reset-epistemic-consolidation-state!)
      (let* ((facts (make-live-fact-store))
             ;; 1. Conflicting same-generation retry rejected HTTP 409
             (r-conf
              (evaluate-epistemic-consolidation!
                (hash ("epistemic_consolidation"
                       (hash ("action" "join_provider_receipts")
                             ("active_generation" 2)
                             ("required_providers" '("cedar" "metal"))
                             ("receipts"
                              (list (hash ("provider" "cedar") ("generation" 2) ("result_digest" "d1") ("complete" #t))
                                    (hash ("provider" "cedar") ("generation" 2) ("result_digest" "d2") ("complete" #t))
                                    (hash ("provider" "metal") ("generation" 2) ("result_digest" "m1") ("complete" #t)))))))
                facts 2))
             ;; 2. Missing required provider at active generation rejected HTTP 409
             (r-miss
              (evaluate-epistemic-consolidation!
                (hash ("epistemic_consolidation"
                       (hash ("action" "join_provider_receipts")
                             ("active_generation" 2)
                             ("required_providers" '("cedar" "metal"))
                             ("receipts"
                              (list (hash ("provider" "cedar") ("generation" 2) ("result_digest" "d1") ("complete" #t))
                                    (hash ("provider" "metal") ("generation" 1) ("result_digest" "m0") ("complete" #t)))))))
                facts 2))
             ;; 3. Clean complete join at generation 2 published while retaining gen-1 history
             (r-ok
              (evaluate-epistemic-consolidation!
                (hash ("epistemic_consolidation"
                       (hash ("action" "join_provider_receipts")
                             ("active_generation" 2)
                             ("required_providers" '("cedar" "metal"))
                             ("receipts"
                              (list (hash ("provider" "metal") ("generation" 1) ("result_digest" "m0") ("complete" #t))
                                    (hash ("provider" "cedar") ("generation" 2) ("result_digest" "d1") ("complete" #t))
                                    (hash ("provider" "metal") ("generation" 2) ("result_digest" "m1") ("complete" #t)))))))
                facts 2))
             (m (epistemic-consolidation-metrics)))
        (check (epistemic-consolidation-res-admitted? r-conf) => #f)
        (check (epistemic-consolidation-res-http-status r-conf) => 409)
        (check (epistemic-consolidation-res-error-code r-conf) => "conflicting_same_generation_provider_retry")
        (check (epistemic-consolidation-res-admitted? r-miss) => #f)
        (check (epistemic-consolidation-res-error-code r-miss) => "missing_or_incomplete_provider_at_active_generation")
        (check (epistemic-consolidation-res-admitted? r-ok) => #t)
        (check (hash-get (epistemic-consolidation-res-receipt r-ok) "published") => #t)
        (check (hash-get (epistemic-consolidation-res-receipt r-ok) "retained_history_count") => 3)
        (check (hash-get m "provider_exchanges_published") => 1)
        (check (hash-get m "provider_exchanges_rejected") => 2)))))
