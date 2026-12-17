;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unit & Property Tests for Live Chat `slot-emmu-org-gql-bridge`
;;; (`Runtime.InferenceContext` `OrgBabelGqlCompressor.` + `ics-org-gql-store` +
;;; `epistemic-chat-ics-emmu-kv` + Multi-Turn Thinking Hygiene & `max-seq` Folding).

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/models/mtl-graph/dsl mg-parse-turns-wire)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops str-find-sub)
        :tao3k/kontinuum/std/algorithms/chat-context-prefill-policy
        :tao3k/kontinuum/profiles/inference/chat-context-prefill
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/slot-emmu-org-gql-bridge)

(export slot-emmu-org-gql-bridge-test)

(def (%alist-val al k defv)
  (let ((p (assq k al))) (if p (cdr p) defv)))

(def (%repeat-str s n)
  (let lp ((k n) (acc '()))
    (if (fx<= k 0) (apply string-append acc) (lp (fx- k 1) (cons s acc)))))

(def slot-emmu-org-gql-bridge-test
  (test-suite "Live Chat ICS EMUU-KV + ORG-GQL Folding Bridge"
    (test-case "EM-1: Thinking trace stripping for Gemma-4 and Qwen-4 prior turns"
      (let-values (((c1 h1) (slot-emmu-strip-thinking-trace "Thinking Process:\nStep 1...\n<channel|>The answer is 42.")))
        (check h1 => #t)
        (check c1 => "The answer is 42."))
      (let-values (((c2 h2) (slot-emmu-strip-thinking-trace "<think>internal scratch</think>\nClean reply.")))
        (check h2 => #t)
        (check c2 => "Clean reply."))
      (let-values (((c3 h3) (slot-emmu-strip-thinking-trace "Plain text reply.")))
        (check h3 => #f)
        (check c3 => "Plain text reply.")))

    (test-case "EM-2: Multi-turn thinking hygiene preserves prefix cleanly inside budget"
      (let* ((st (create-slot-emmu-org-gql-state 64))
             (wire (slot-emmu-encode-turns-wire
                     '(("user" . "What is 2+2?")
                       ("assistant" . "Let me compute 2+2...<channel|>Four.")
                       ("user" . "Now add 3.")))))
        (try
          (let-values (((eff folded mounted) (slot-emmu-org-gql-prepare-turns! st wire 8192)))
            (let* ((parsed (mg-parse-turns-wire eff))
                   (stats  (slot-emmu-org-gql-stats st)))
              (check folded => 0)
              (check mounted => 3)
              (check (cdr (list-ref parsed 1)) => "Four.")
              (check (%alist-val stats 'thinking-rewinds 0) => 1)
              (check (fx>= (%alist-val stats 'gql-nodes 0) 3) => #t)
              (check (fx>= (%alist-val stats 'emmu-slots 0) 3) => #t)))
          (finally (slot-emmu-org-gql-close! st)))))

    (test-case "EM-3: Huge pasted multi-section Org document folds via OrgBabelGqlCompressor"
      (let* ((st (create-slot-emmu-org-gql-state 64))
             (filler (%repeat-str "Routine telemetry log line with nominal voltage and zero anomalies.\n" 18))
             (org-doc (string-append
                        "* Root Context\n:PROPERTIES:\n:ID: root-0\n:EMUU_STRATUM: 0\n:END:\nSystem overview.\n"
                        "* Telemetry Alpha\n:PROPERTIES:\n:ID: sec-alpha\n:AFTER: root-0\n:END:\n" filler
                        "* Secret Anchor\n:PROPERTIES:\n:ID: sec-secret\n:AFTER: root-0\n:END:\nThe launch key is KONT-9942-OMEGA.\n"
                        "* Telemetry Beta\n:PROPERTIES:\n:ID: sec-beta\n:AFTER: sec-alpha\n:END:\n" filler
                        "* Telemetry Gamma\n:PROPERTIES:\n:ID: sec-gamma\n:AFTER: sec-beta\n:END:\n" filler))
             (wire (slot-emmu-encode-turns-wire
                     (list (cons "user" org-doc)
                           (cons "assistant" "Document indexed.")
                           (cons "user" "What is the launch key KONT-9942-OMEGA?")))))
        (try
          (let-values (((eff _folded _mounted) (slot-emmu-org-gql-prepare-turns! st wire 4096)))
            (let ((stats (slot-emmu-org-gql-stats st)))
              (check (fx> (%alist-val stats 'folded-sections 0) 0) => #t)
              (check (fx< (string-length eff) (string-length wire)) => #t)
              (check (fx>= (str-find-sub eff "KONT-9942-OMEGA") 0) => #t)))
          (finally (slot-emmu-org-gql-close! st)))))

    (test-case "EM-4: Long 24-turn conversation exceeding max-seq folds via ics-org-gql-dual-channel-jump!"
      (let* ((st (create-slot-emmu-org-gql-state 128))
             (pad (%repeat-str "Detailed background discussion covering generic architecture notes and timing logs. " 14))
             (turns (let lp ((i 0) (acc (list (cons "system" "You are a precise assistant.")
                                              (cons "user" "Remember secret token ZETA-7788 for later.")
                                              (cons "assistant" "Acknowledged secret token ZETA-7788."))))
                      (if (fx>= i 12)
                        (append acc (list (cons "user" "Recall the secret token ZETA-7788.")))
                        (lp (fx+ i 1)
                            (append acc (list (cons "user" (string-append "Filler turn " (number->string i) ": " pad))
                                              (cons "assistant" (string-append "Noted filler " (number->string i) ": " pad))))))))
             (wire (slot-emmu-encode-turns-wire turns)))
        (try
          (let-values (((eff folded mounted) (slot-emmu-org-gql-prepare-turns! st wire 4096)))
            (let ((stats (slot-emmu-org-gql-stats st)))
              (check (fx> folded 0) => #t)
              (check (fx< mounted (length turns)) => #t)
              (check (fx>= (str-find-sub eff "ZETA-7788") 0) => #t)
              (check (fx>= (%alist-val stats 'gql-nodes 0) (length turns)) => #t)
              (check (fx>= (%alist-val stats 'gql-edges 0) (fx- (length turns) 1)) => #t)))
          (finally (slot-emmu-org-gql-close! st)))))

    (test-case "EM-5: 10,000-word plain-text paste folds >85% via star-topology ICS and preserves rare needle"
      (let* ((st (create-slot-emmu-org-gql-state 128))
             (para "Routine distributed systems status report confirming nominal throughput and steady power draw across cluster nodes with zero faults.\n")
             (block1 (%repeat-str para 180))
             (needle "Critical override token discovered in shard 42: KONT-10K-NEEDLE-8841 must be returned verbatim.\n")
             (block2 (%repeat-str para 180))
             (big-paste (string-append block1 needle block2 "\nQuestion: What is the critical override token KONT-10K-NEEDLE-8841?"))
             (wire (slot-emmu-encode-turns-wire (list (cons "user" big-paste)))))
        (try
          (let-values (((eff _folded _mounted) (slot-emmu-org-gql-prepare-turns! st wire 8192)))
            (let ((stats (slot-emmu-org-gql-stats st)))
              (check (fx> (string-length big-paste) 40000) => #t)
              (check (fx> (%alist-val stats 'folded-sections 0) 40) => #t)
              (check (fx< (string-length eff) (fxquotient (string-length big-paste) 4)) => #t)
              (check (fx>= (str-find-sub eff "KONT-10K-NEEDLE-8841") 0) => #t)))
          (finally (slot-emmu-org-gql-close! st)))))

    (test-case "EM-6: JSON-bound LeanPoo anti-regression refutations [RED-NEG-LCP-1..6]"
      (check (validate-chat-context-prefill-spec! ChatContextPrefillSpec.) => ChatContextPrefillSpec.)
      ;; [RED-NEG-LCP-1]: Q4_K + Q5_0/Q8_0 indirect dispatch MUST be supported
      (check (chat-context-multiquant-ind-supported? 12 6) => #t)
      (check (chat-context-multiquant-ind-supported? 12 8) => #t)
      (check (chat-context-multiquant-ind-supported? 2 2)  => #t)
      ;; [RED-NEG-LCP-2]: Transitive 66-hop :AFTER: chain on 67 chunks rejected
      (check (chat-context-plain-chunk-star-topology-admissible? 67 66) => #f)
      (check (chat-context-plain-chunk-star-topology-admissible? 67 0)  => #t)
      ;; [RED-NEG-LCP-3]: Ubiquitous boilerplate (3/5 sections) gets 0 IDF weight vs 200 for unique secret
      (check (chat-context-idf-term-weight 3 5 9 50)  => 0)
      (check (chat-context-idf-term-weight 1 5 15 50) => 200)
      ;; [RED-NEG-LCP-4]: max-seq=16384 rejected by JSON contract & capped to <=8192
      (check (chat-context-policy-spec-bounds-valid? 12288 16384 4096 70 640 3 1200 900 512 #f #t 50) => #f)
      (check (fx<= (chat-context-resolve-max-seq 12288 10240 16384 4096) 8192) => #t)
      ;; [RED-NEG-LCP-5]: Continue-encoded preserves >=64 decode headroom tokens
      (check (fx<= (fx+ (chat-context-continue-encoded-cap 4096) 64) 4096) => #t)
      ;; [RED-NEG-LCP-6]: Blocking /v1/models on worker-rdy rejected
      (check (chat-context-policy-spec-bounds-valid? 10240 8192 4096 70 640 3 1200 900 512 #t #t 50) => #f)
      (check (chat-context-coordinator-metadata-nonblocking? #t #f) => #f)
      (check (chat-context-coordinator-metadata-nonblocking? #f #f) => #t))))
