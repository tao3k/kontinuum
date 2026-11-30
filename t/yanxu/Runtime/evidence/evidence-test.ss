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

    (test-case "ProducerDigest mismatch, taint, and unauthorized requests fail closed without bypass"
      (let* ((fs (make-live-fact-store))
             (es (make-live-evidence-store))
             (p200 (hash ("weights_id" 100) ("prefix_layer" 200) ("numeric_mode" 1) ("kv_layout" 1)))
             (p201 (hash ("weights_id" 100) ("prefix_layer" 201) ("numeric_mode" 1) ("kv_layout" 1)))
             (decode-calls 0)
             (mock-decode (lambda (_p _m)
                            (set! decode-calls (+ decode-calls 1))
                            (values "Fresh GPU decode." 8))))
        (check (hash-get (evidence-store-seal! es 7777 (hash->producer-digest p200) 10 5 '("F1") #t #t #t 8 "Cached.") "sealed") => #t)
        ;; 1. Mismatched ProducerDigest cannot bypass -> executes fresh decode
        (let ((r-mis (evidence-store-execute-or-bypass!
                       es fs
                       (hash ("query_digest" 7777) ("producer_digest" p201)
                             ("query_cut" (hash ("valid_time" 10) ("knowledge_time" 5)))
                             ("dep_keys" '("F1")) ("policy_authorized" #t) ("taint_clean" #t))
                       "p" 16 mock-decode)))
          (check (hash-get r-mis "selected_tier") => "tier-full-cold")
          (check (hash-get r-mis "gpu_executed") => #t)
          (check decode-calls => 1))
        ;; 2. Tainted request fails closed to tier-decline (0 GPU decode)
        (let ((r-taint (evidence-store-execute-or-bypass!
                         es fs
                         (hash ("query_digest" 7777) ("producer_digest" p201)
                               ("query_cut" (hash ("valid_time" 10) ("knowledge_time" 5)))
                               ("dep_keys" '("F1")) ("policy_authorized" #t) ("taint_clean" #f))
                         "p" 16 mock-decode)))
          (check (hash-get r-taint "selected_tier") => "tier-decline")
          (check (hash-get r-taint "gpu_executed") => #f)
          (check decode-calls => 1))
        ;; 3. Unauthorized request fails closed to tier-decline (0 GPU decode)
        (let ((r-unauth (evidence-store-execute-or-bypass!
                          es fs
                          (hash ("query_digest" 7777) ("producer_digest" p201)
                                ("query_cut" (hash ("valid_time" 10) ("knowledge_time" 5)))
                                ("dep_keys" '("F1")) ("policy_authorized" #f) ("taint_clean" #t))
                          "p" 16 mock-decode)))
          (check (hash-get r-unauth "selected_tier") => "tier-decline")
          (check (hash-get r-unauth "gpu_executed") => #f)
          (check decode-calls => 1))
        ;; 4. Unverified/rejected decode (3rd return value = #f or 0 tokens) NEVER poisons evidence store
        (let* ((es2 (make-live-evidence-store))
               (bad-decode (lambda (_p _m) (values "Rejected partial output" 6 #f)))
               (r-rej (evidence-store-execute-or-bypass!
                        es2 fs
                        (hash ("query_digest" 8888) ("producer_digest" p200)
                              ("query_cut" (hash ("valid_time" 10) ("knowledge_time" 5)))
                              ("dep_keys" '("F1")) ("policy_authorized" #t) ("taint_clean" #t))
                        "p" 16 bad-decode)))
          (check (hash-get r-rej "auto_sealed") => #f)
          (check (hash-get r-rej "seal_blocked_reason") => "decode-unverified-or-rejected")
          (check (evidence-store-count es2) => 0))))

    (test-case "Axis-5 contract_digest isolates distinct response_format/tools contracts on same query_digest"
      (let* ((fs (make-live-fact-store))
             (es (make-live-evidence-store))
             (p200 (hash ("weights_id" 100) ("prefix_layer" 200) ("numeric_mode" 1) ("kv_layout" 1)))
             (decode-calls 0)
             (cc-a (hash ("query_digest" 5555) ("contract_digest" "rf:schema-A") ("producer_digest" p200)
                         ("query_cut" (hash ("valid_time" 10) ("knowledge_time" 5)))
                         ("dep_keys" '("F1")) ("policy_authorized" #t) ("taint_clean" #t)))
             (cc-b (hash ("query_digest" 5555) ("contract_digest" "rf:schema-B") ("producer_digest" p200)
                         ("query_cut" (hash ("valid_time" 10) ("knowledge_time" 5)))
                         ("dep_keys" '("F1")) ("policy_authorized" #t) ("taint_clean" #t))))
        ;; 1. Cold Schema A -> seals under (5555 . "rf:schema-A")
        (let ((ra1 (evidence-store-execute-or-bypass! es fs cc-a "p" 16
                     (lambda (_p _m) (set! decode-calls (+ decode-calls 1)) (values "{\"a\":1}" 5 #t)))))
          (check (hash-get ra1 "selected_tier") => "tier-full-cold")
          (check (hash-get ra1 "auto_sealed") => #t)
          (check decode-calls => 1))
        ;; 2. Repeat Schema A -> Tier-0 Bypass
        (let ((ra2 (evidence-store-execute-or-bypass! es fs cc-a "p" 16
                     (lambda (_p _m) (set! decode-calls (+ decode-calls 1)) (values "unexpected" 1 #t)))))
          (check (hash-get ra2 "selected_tier") => "tier-bypass")
          (check (hash-get ra2 "text") => "{\"a\":1}")
          (check decode-calls => 1))
        ;; 3. Same query_digest (5555) with Schema B MUST NOT bypass with Schema A!
        (let ((rb1 (evidence-store-execute-or-bypass! es fs cc-b "p" 16
                     (lambda (_p _m) (set! decode-calls (+ decode-calls 1)) (values "{\"b\":true}" 6 #t)))))
          (check (hash-get rb1 "selected_tier") => "tier-full-cold")
          (check (hash-get rb1 "gpu_executed") => #t)
          (check (hash-get rb1 "text") => "{\"b\":true}")
          (check decode-calls => 2))
        ;; 4. Both contracts coexist simultaneously in evidence-store (count == 2) and each bypasses cleanly
        (check (evidence-store-count es) => 2)
        (let ((rb2 (evidence-store-execute-or-bypass! es fs cc-b "p" 16
                     (lambda (_p _m) (set! decode-calls (+ decode-calls 1)) (values "unexpected" 1 #t)))))
          (check (hash-get rb2 "selected_tier") => "tier-bypass")
          (check (hash-get rb2 "text") => "{\"b\":true}")
          (check decode-calls => 2))))))
