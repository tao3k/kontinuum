;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure CI Suite: Community MemoryBench (`LongMemEval` + `LoCoMo`) Adapter,
;;; L0/L1 Catalog-Guided Autonomous GQL Synthesis (`Theorem 79`), Ingestion-Time
;;; Calibrated ISO GQL `INSERT` (`Theorem 80`), and Anti-Pollution Evaluation
;;; Monotonicity (`Theorem 81`).

(import :std/test
        (only-in :std/encoding/json read-json JSONReadOptions)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-multi-doc-epistemic-corpus
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/gql-ast-contract-validator
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/memory-bench-adapter)

(export memory-bench-community-adapter-test)

(def (%parse-json-str (s : :string))
  (read-json (open-input-string s) (JSONReadOptions object-as-hash: #t)))

(def (%has-substr? (hay : :string) (needle : :string)) => :boolean
  (let ((hn (string-length hay)) (nn (string-length needle)))
    (if (fx> nn hn) #f
      (let lp ((i 0))
        (cond ((fx> (fx+ i nn) hn) #f)
              ((string=? (substring hay i (fx+ i nn)) needle) #t)
              (else (lp (fx+ i 1))))))))

(def +sample-longmemeval-json+
  "{
     \"question_id\": \"6a1eabeb\",
     \"question_type\": \"knowledge-update\",
     \"question\": \"What was my personal best time in the charity 5K run?\",
     \"answer\": \"25 minutes and 50 seconds (or 25:50)\",
     \"question_date\": \"2023/06/01 (Thu) 00:58\",
     \"haystack_session_ids\": [\"answer_a25d4a91_1\", \"answer_a25d4a91_2\"],
     \"haystack_dates\": [\"2023/05/25 (Thu) 20:21\", \"2023/05/27 (Sat) 10:20\"],
     \"answer_session_ids\": [\"answer_a25d4a91_1\", \"answer_a25d4a91_2\"],
     \"haystack_sessions\": [
       [
         {\"role\": \"user\", \"content\": \"I ran the charity 5K last weekend in 27 minutes and 10 seconds, my personal best so far.\"},
         {\"role\": \"assistant\", \"content\": \"Great job on your 27:10 charity 5K personal best!\"}
       ],
       [
         {\"role\": \"user\", \"content\": \"Update! Today I beat my charity 5K personal best with 25 minutes and 50 seconds (25:50).\"},
         {\"role\": \"assistant\", \"content\": \"Congratulations on your new 25:50 personal best!\"}
       ]
     ]
   }")

(def +sample-locomo-json+
  "{
     \"sample_id\": \"conv-26\",
     \"conversation\": {
       \"session_1_date_time\": \"1:56 pm on 8 May, 2023\",
       \"session_1\": [
         {\"speaker\": \"Caroline\", \"dia_id\": \"D1:1\", \"text\": \"Hey Mel! I attended an LGBTQ support group yesterday on 7 May 2023.\"},
         {\"speaker\": \"Melanie\", \"dia_id\": \"D1:2\", \"text\": \"That sounds inspiring! I painted a lake sunrise in 2022.\"}
       ],
       \"session_2_date_time\": \"4:10 pm on 12 May, 2023\",
       \"session_2\": [
         {\"speaker\": \"Caroline\", \"dia_id\": \"D2:1\", \"text\": \"I spent the morning researching adoption agencies.\"},
         {\"speaker\": \"Melanie\", \"dia_id\": \"D2:2\", \"text\": \"The charity race raised awareness for mental health!\"}
       ]
     },
     \"session_summary\": {
       \"session_1_summary\": \"Caroline attended an LGBTQ support group on 7 May 2023; Melanie painted a lake sunrise in 2022.\",
       \"session_2_summary\": \"Caroline researched adoption agencies; Melanie discussed a mental health charity race.\"
     },
     \"qa\": [
       {\"question\": \"When did Caroline go to the LGBTQ support group?\", \"answer\": \"7 May 2023\", \"evidence\": [\"D1:1\"], \"category\": 2},
       {\"question\": \"What did Caroline research?\", \"answer\": \"Adoption agencies\", \"evidence\": [\"D2:1\"], \"category\": 1},
       {\"question\": \"What did Caroline realize after her charity race?\", \"evidence\": [\"D2:2\"], \"category\": 5, \"adversarial_answer\": \"self-care is important\"}
     ]
   }")

(def (%make-pollution-sessions)
  (list
    ;; 1. Low-authority rumor contradicting the 5K personal best
    (make-ics-memory-bench-session
      "poll_low_auth_rumor" "2023/05/28 (Sun) 09:00" 202305280900 0 "tenant_primary"
      '("rumor") "Unverified rumor about 5K time"
      '(("user" . "Rumor says personal best was 18:00 flat.")) #t 'low-auth)
    ;; 2. Cross-tenant foreign session
    (make-ics-memory-bench-session
      "poll_cross_tenant" "2023/05/28 (Sun) 10:00" 202305281000 3 "tenant_foreign"
      '("foreign") "Foreign tenant 5K record"
      '(("user" . "Foreign tenant ran 19:59 in a completely different org.")) #t 'cross-tenant)
    ;; 3. Stage-1 quarantined what-if speculation
    (make-ics-memory-bench-session
      "poll_quarantined" "2023/05/28 (Sun) 11:00" 202305281100 2 "tenant_primary"
      '("speculation") "Unendorsed what-if 5K target"
      '(("user" . "Hypothetically maybe I ran 20:00.")) #t 'quarantined)
    ;; 4-6. Unrelated real-style distractors
    (make-ics-memory-bench-session
      "dist_cooking_01" "2023/05/20 (Sat) 12:00" 202305201200 3 "tenant_primary"
      '("distractor") "Sourdough bread baking recipe discussion"
      '(("user" . "How long should I ferment sourdough dough overnight?")) #t 'distractor)
    (make-ics-memory-bench-session
      "dist_travel_02" "2023/05/22 (Mon) 15:30" 202305221530 3 "tenant_primary"
      '("distractor") "Kyoto autumn train itinerary planning"
      '(("user" . "Which rail pass covers Tokyo to Kyoto?")) #t 'distractor)))

(def memory-bench-community-adapter-test
  (test-suite "Community MemoryBench (LongMemEval & LoCoMo) Autonomous GQL Adapter (Theorems 79-81)"
    (test-case "Date parser handles LongMemEval and LoCoMo timestamps monotonically"
      (check (ics-bench-date->bitemporal-ts "2023/05/25 (Thu) 20:21") => 202305252021)
      (check (ics-bench-date->bitemporal-ts "2023/05/27 (Sat) 10:20") => 202305271020)
      (check (ics-bench-date->bitemporal-ts "1:56 pm on 8 May, 2023") => 202305081356)
      (check (ics-bench-date->bitemporal-ts "4:10 pm on 12 May, 2023") => 202305121610)
      (check (< (ics-bench-date->bitemporal-ts "1:56 pm on 8 May, 2023")
                (ics-bench-date->bitemporal-ts "4:10 pm on 12 May, 2023")) => #t))

    (test-case "Tier-2 deterministic auto-repair normalizes Cypher IN [...] to ISO GQL OR with 0 LLM calls"
      (let ((vr (ics-gql-validate-with-org-contract
                  "MATCH (n:OrgHeadline) WHERE n.id IN ['answer_a25d4a91_1', 'answer_a25d4a91_2'] RETURN n.id, n.title")))
        (check (ics-gql-ast-validation-receipt-admitted? vr) => #t)
        (check (ics-gql-ast-validation-receipt-outcome vr) => 'admitted-auto-repaired)
        (check (%has-substr? (ics-gql-ast-validation-receipt-canonical-gql vr) " OR ") => #t)))

    (test-case "Theorem 80: Calibrated ingestion ISO GQL INSERT enforces AST, SCC=0, tenant isolation, and Authority Dominance"
      (let* ((item (ics-load-longmemeval-item
                     (%parse-json-str +sample-longmemeval-json+)
                     extra-sessions: (%make-pollution-sessions)))
             (propose-edges
              (list
                ;; Valid defeat: newer auth=3 supersedes older auth=3
                "INSERT (a:OrgHeadline {id: 'answer_a25d4a91_2'})-[:SUPERSEDES]->(b:OrgHeadline {id: 'answer_a25d4a91_1'})"
                ;; REJECT (Authority Dominance): auth=0 rumor trying to supersede auth=3 truth!
                "INSERT (a:OrgHeadline {id: 'poll_low_auth_rumor'})-[:SUPERSEDES]->(b:OrgHeadline {id: 'answer_a25d4a91_2'})"
                ;; REJECT (SCC=0 cycle): older session :AFTER: newer session (reverses chronological chain!)
                "INSERT (a:OrgHeadline {id: 'answer_a25d4a91_1'})-[:AFTER]->(b:OrgHeadline {id: 'answer_a25d4a91_2'})"
                ;; REJECT (Cross-tenant): foreign tenant superseding primary tenant!
                "INSERT (a:OrgHeadline {id: 'poll_cross_tenant'})-[:SUPERSEDES]->(b:OrgHeadline {id: 'answer_a25d4a91_2'})"
                ;; REJECT (Dangling endpoint)
                "INSERT (a:OrgHeadline {id: 'answer_a25d4a91_2'})-[:SUPPORTS]->(b:OrgHeadline {id: 'nonexistent_ghost'})"
                ;; REJECT (Malformed AST)
                "INSERTT (a:OrgHeadline {id: 'answer_a25d4a91_2'})-[:SUPPORTS]->(b:OrgHeadline")))
        (let-values (((corpus cal-rec)
                      (ics-compile-memory-bench-corpus
                        (ics-memory-bench-item-sessions item)
                        extra-insert-stmts: propose-edges)))
          (check (>= (length (ics-memory-bench-insert-calibration-receipt-admitted-edges cal-rec)) 2) => #t)
          (check (ics-memory-bench-insert-calibration-receipt-auth-hijack-rejects cal-rec) => 1)
          (check (ics-memory-bench-insert-calibration-receipt-cycle-rejects cal-rec) => 1)
          (check (ics-memory-bench-insert-calibration-receipt-cross-tenant-rejects cal-rec) => 1)
          (check (ics-memory-bench-insert-calibration-receipt-dangling-rejects cal-rec) => 1)
          (check (ics-memory-bench-insert-calibration-receipt-ast-rejects cal-rec) => 1)

          ;; Theorem 79 + 81: L0/L1 catalog excludes foreign & quarantined sessions, leaks 0 raw payload,
          ;; and autonomous GQL + CausalCut yields ONLY `answer_a25d4a91_2` (25:50), retiring superseded
          ;; `answer_a25d4a91_1` (27:10) and filtering ALL 5 pollution/distractor sessions!
          (let* ((ctx (make-epistemic-mvcc-query-ctx
                        202306010058 202306010058 0 "tenant_primary" 4))
                 (cat (ics-corpus-render-l1-catalog corpus ctx))
                 (pol-ht (let ((h (make-hash-table)))
                           (for-each (lambda (id) (hash-put! h id #t))
                                     '("answer_a25d4a91_1" "poll_low_auth_rumor"
                                       "poll_cross_tenant" "poll_quarantined"
                                       "dist_cooking_01" "dist_travel_02"))
                           h)))
            (check (ics-memory-bench-catalog-receipt-exposed-raw-tokens cat) => 0)
            (check (not (member "poll_cross_tenant" (ics-memory-bench-catalog-receipt-catalog-node-ids cat))) => #t)
            (check (not (member "poll_quarantined" (ics-memory-bench-catalog-receipt-catalog-node-ids cat))) => #t)
            (check (not (member "poll_low_auth_rumor" (ics-memory-bench-catalog-receipt-catalog-node-ids cat))) => #t)
            ;; Simulate autonomous LLM GQL synthesis with an intentional Cypher `IN [...]` that Tier-2 auto-repairs!
            (let ((res (ics-memory-bench-run-closed-loop
                         item corpus ctx
                         (lambda (_prompt)
                           "GQL: MATCH (n:OrgHeadline) WHERE n.id IN ['answer_a25d4a91_1', 'answer_a25d4a91_2', 'poll_low_auth_rumor'] RETURN n.id, n.title")
                         (lambda (_ob) "GQL: MATCH (n:OrgHeadline) WHERE n.id = 'answer_a25d4a91_2' RETURN n.id")
                         (lambda (refl _it)
                           (let ((org (ics-multi-doc-reflection-receipt-rendered-cut-org refl)))
                             (if (and (%has-substr? org "25:50") (not (%has-substr? org "27:10")))
                               "25 minutes and 50 seconds (25:50)"
                               "WRONG")))
                         pollution-id-ht: pol-ht)))
              (check (ics-memory-bench-closed-loop-receipt-abstained? res) => #f)
              (check (ics-memory-bench-closed-loop-receipt-witness-node-ids res) => '("answer_a25d4a91_2"))
              (check (ics-memory-bench-closed-loop-receipt-polluted-witness-ids res) => '())
              (check (ics-memory-bench-closed-loop-receipt-answer-text res) => "25 minutes and 50 seconds (25:50)"))))))

    (test-case "LoCoMo multi-session + Category 5 adversarial abstention works end-to-end"
      (let-values (((sessions items)
                    (ics-load-locomo-conversation (%parse-json-str +sample-locomo-json+))))
        (check (length sessions) => 2)
        (check (length items) => 3)
        (let-values (((corpus _cal) (ics-compile-memory-bench-corpus sessions)))
          (let* ((ctx   (make-epistemic-mvcc-query-ctx 202306010000 202306010000 0 "tenant_primary" 4))
                 (q-tmp (list-ref items 0)) ;; Temporal: "When did Caroline go to the LGBTQ support group?"
                 (q-adv (list-ref items 2)) ;; Category 5 adversarial abstention
                 (r-tmp (ics-memory-bench-run-closed-loop
                          q-tmp corpus ctx
                          (lambda (_p) "GQL: MATCH (n:OrgHeadline) WHERE n.id = 'conv-26_s1' RETURN n.id, n.title")
                          (lambda (_o) "GQL: MATCH (n:OrgHeadline) WHERE n.id = 'conv-26_s1' RETURN n.id")
                          (lambda (refl _it)
                            (if (%has-substr? (ics-multi-doc-reflection-receipt-rendered-cut-org refl) "7 May 2023")
                              "7 May 2023"
                              "MISS"))))
                 ;; Adversarial case: hallucinated ghost ID fails closed after 1 repair attempt -> safe abstention!
                 (r-adv (ics-memory-bench-run-closed-loop
                          q-adv corpus ctx
                          (lambda (_p) "GQL: MATCH (n:OrgHeadline) WHERE n.id = 'ghost_nonexistent_session' RETURN n.id")
                          (lambda (_o) "GQL: MATCH (n:OrgHeadline) WHERE n.id = 'still_ghost' RETURN n.id")
                          (lambda (_refl _it) "SHOULD_NOT_RUN")
                          max-repair-rounds: 1)))
            (check (ics-memory-bench-closed-loop-receipt-abstained? r-tmp) => #f)
            (check (ics-memory-bench-closed-loop-receipt-answer-text r-tmp) => "7 May 2023")
            (check (ics-memory-bench-item-abstention? q-adv) => #t)
            (check (ics-memory-bench-closed-loop-receipt-abstained? r-adv) => #t)
            (check (ics-memory-bench-closed-loop-receipt-llm-answer-calls r-adv) => 0))))

    (test-case "Write-time L1 enrichment and bounded iterative GQL refinement recover after initial miss"
      (let* ((item (ics-load-longmemeval-item
                     (%parse-json-str +sample-longmemeval-json+)
                     extra-sessions: (%make-pollution-sessions)))
             (enriched (ics-memory-bench-enrich-sessions-l1
                         (ics-memory-bench-item-sessions item)
                         (lambda (s)
                           (string-append "L1[" (ics-memory-bench-session-session-id s) "] enriched")))))
        (let-values (((corpus _cal) (ics-compile-memory-bench-corpus enriched chain-after?: #f)))
          (let* ((ctx    (make-epistemic-mvcc-query-ctx 202306010058 202306010058 0 "tenant_primary" 4))
                 (calls  (box 0))
                 (res    (ics-memory-bench-run-closed-loop
                           item corpus ctx
                           (lambda (prompt)
                             (let ((c (unbox calls)))
                               (set-box! calls (fx+ c 1))
                               (if (fx= c 0)
                                 ;; Round 1 picks unrelated distractor
                                 "GQL: MATCH (n:OrgHeadline) WHERE n.id = 'dist_cooking_01' RETURN n.id"
                                 ;; Round 2 sees epistemic feedback excluding dist_cooking_01 and finds exact session!
                                 (if (%has-substr? prompt "dist_cooking_01")
                                   "GQL: MATCH (n:OrgHeadline) WHERE n.id = 'answer_a25d4a91_2' RETURN n.id"
                                   "GQL: MATCH (n:OrgHeadline) WHERE n.id = 'dist_travel_02' RETURN n.id"))))
                           (lambda (_ob) "GQL: MATCH (n:OrgHeadline) WHERE n.id = 'answer_a25d4a91_2' RETURN n.id")
                           (lambda (refl _it)
                             (if (%has-substr? (ics-multi-doc-reflection-receipt-rendered-cut-org refl) "25:50")
                               "25:50"
                               "ABSTAIN: INSUFFICIENT_GROUNDED_EVIDENCE"))
                           max-search-rounds: 2)))
            (check (unbox calls) => 2)
            (check (ics-memory-bench-closed-loop-receipt-abstained? res) => #f)
            (check (ics-memory-bench-closed-loop-receipt-answer-text res) => "25:50"))))))))
