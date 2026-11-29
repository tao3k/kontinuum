;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Yuanxu qualification test for `Runtime.evidence`.
(import :std/test
        "../../../../runtime/temporal-causality/store.ss"
        "../../../../runtime/evidence/store.ss")
(export evidence-test)

(def evidence-test
  (test-suite "Runtime.evidence causal bypass and anti-hallucination calibration"
    (test-case "0-ULP seal + Tier-0 bypass + late knowledge_time invalidation"
      (let* ((fs (make-live-fact-store))
             (es (make-live-evidence-store))
             (p200 (hash ("weights_id" 100) ("prefix_layer" 200) ("numeric_mode" 1) ("kv_layout" 1)))
             (cc1 (hash ("query_digest" 9001) ("producer_digest" p200)
                        ("query_cut" (hash ("valid_time" 10) ("knowledge_time" 5)))
                        ("dep_keys" '(101 102)) ("policy_authorized" #t) ("taint_clean" #t)))
             (decode-calls 0)
             (mock-decode (lambda (_p _m)
                            (set! decode-calls (+ decode-calls 1))
                            (values "Approved vendor A plan." 12))))
        (let ((bad (evidence-store-seal! es 1 (hash->producer-digest p200) 10 5 '(101) #t #f #t 10 "x")))
          (check (hash-get bad "sealed") => #f))
        (let ((r1 (evidence-store-execute-or-bypass! es fs cc1 "p" 16 mock-decode)))
          (check (hash-get r1 "selected_tier") => "tier-full-cold")
          (check (hash-get r1 "gpu_executed") => #t)
          (check decode-calls => 1))
        (fact-store-upsert! fs "999" #f #f #f 10 6)
        (let* ((cc2 (hash ("query_digest" 9001) ("producer_digest" p200)
                          ("query_cut" (hash ("valid_time" 10) ("knowledge_time" 6)))
                          ("dep_keys" '(101 102)) ("policy_authorized" #t) ("taint_clean" #t)))
               (r2 (evidence-store-execute-or-bypass! es fs cc2 "p" 16 mock-decode)))
          (check (hash-get r2 "selected_tier") => "tier-bypass")
          (check (hash-get r2 "gpu_executed") => #f)
          (check (hash-get r2 "tokens_saved") => 12)
          (check decode-calls => 1))
        (fact-store-upsert! fs "102" #f #f #f 10 7)
        (let* ((cc3 (hash ("query_digest" 9001) ("producer_digest" p200)
                          ("query_cut" (hash ("valid_time" 10) ("knowledge_time" 7)))
                          ("dep_keys" '(101 102)) ("policy_authorized" #t) ("taint_clean" #t)))
               (r3 (evidence-store-execute-or-bypass! es fs cc3 "p" 16 mock-decode)))
          (check (hash-get r3 "selected_tier") => "tier-linear-delta")
          (check (hash-get r3 "cone_dirty") => #t)
          (check (hash-get r3 "gpu_executed") => #t)
          (check decode-calls => 2))))

    (test-case "Context-Graph calibration blocks hallucinated LLM claims with exact broken edges"
      (let* ((p200 (hash ("weights_id" 100) ("prefix_layer" 200) ("numeric_mode" 1) ("kv_layout" 1)))
             (res (calibrate-context-graph-evidence
                    (hash ("llm_claimed_pass" #t)
                          ("evidence" (hash ("expected_sha" "sha-a") ("receipt_sha" "sha-a")
                                            ("expected_producer" p200) ("receipt_producer" p200)
                                            ("cmd_receipt_ok" #t) ("hw_receipt_ok" #f)
                                            ("user_spec_ok" #t) ("bitemporal_clean" #t)
                                            ("taint_clean" #t)))
                          ("weights" (hash ("token_saving" 1) ("latency_gain" 1) ("kv_reuse" 1) ("peer_headroom" 1)))
                          ("metrics" (hash ("token_saving" 1000000) ("latency_gain" 1000000)
                                           ("kv_reuse_bonus" 0) ("peer_headroom" 0)))))))
        (check (hash-get res "verdict") => "calibrated-reject")
        (check (hash-get res "hallucination_caught") => #t)
        (check (hash-get res "effective_score") => 0)
        (check (hash-get res "broken_edges") => '("hw-unverified"))))))
