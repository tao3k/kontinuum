;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure CI Unit & Theorem-Mirror Tests for Org-Elements AST S-Expr Factor
;;; Enrichment, Factor-Induced ISO GQL Information Chains (`:SUPPORTS:` /
;;; `:SUPERSEDES:`), and Zero-Fold (`< 640` BPE tok) Hierarchical L0 -> L1
;;; Autonomous GQL Drill-Down (`Theorems 82-84`).

(import :std/test
        (only-in :std/string/misc string-contains)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-causal-cut
        (only-in :tao3k/kontinuum/reasoning/lineage/causal-lineage-projection
                 create-causal-lineage-session)
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-multi-doc-epistemic-corpus
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/memory-bench-adapter
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-elements-gql-factor-enricher
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/zero-fold-hierarchical-gql-planner)

(export org-elements-gql-factor-enrichment-test)

(def (%has? s sub) (and (string-contains s sub) #t))

(def (%mk-sess id dt ts auth ten l1 turns (pk 'none))
  (make-ics-memory-bench-session id dt ts auth ten '() l1 turns (not (eq? pk 'none)) pk))

(def org-elements-gql-factor-enrichment-test
  (test-suite "Org-Elements AST S-Expr Factor Enrichment & Zero-Fold GQL Chains (Theorems 82-84)"

    (test-case "Theorem 82: Provenance-bound AST factor extraction rejects pollution & translates losslessly"
      (let* ((s1 (%mk-sess "run_s1" "2023/05/01 10:00" 202305011000 3 "tenant_primary"
                           "Charity 5K run time 27:12" '(("user" . "I ran the charity 5K in 27:12."))))
             (s2 (%mk-sess "run_s2" "2023/05/15 10:00" 202305151000 3 "tenant_primary"
                           "Charity 5K new personal best 25:50" '(("user" . "New 5K PB is 25:50!"))))
             (p-low (%mk-sess "run_low" "2023/05/20 10:00" 202305201000 0 "tenant_primary"
                              "Unverified rumor 18:00" '(("user" . "Rumor says 18:00.")) 'low-auth))
             (p-for (%mk-sess "run_for" "2023/05/20 11:00" 202305201100 3 "tenant_foreign"
                              "Foreign tenant 19:00" '(("user" . "Foreign 19:00.")) 'cross-tenant))
             (p-q   (%mk-sess "run_q" "2023/05/20 12:00" 202305201200 2 "tenant_primary"
                              "What-if 20:00" '(("user" . "What if 20:00?")) 'quarantined))
             (f-ht  (make-hash-table))
             (t-ht  (make-hash-table))
             (ctx   (make-epistemic-mvcc-query-ctx 202501010000 202501010000 0 "tenant_primary" 4)))
        (let-values (((_a1 t1 fs1)
                      (ics-parse-structured-factor-lines
                        "ABSTRACT: Charity 5K run 27:12\nTOPIC: fitness\nFACTOR: charity_5k | personal_best | 27:12 | update"
                        "run_s1" 202305011000 3 "tenant_primary"))
                     ((_a2 t2 fs2)
                      (ics-parse-structured-factor-lines
                        "ABSTRACT: Charity 5K PB 25:50\nTOPIC: fitness\nFACTOR: charity_5k | personal_best | 25:50 | update"
                        "run_s2" 202305151000 3 "tenant_primary"))
                     ((_a3 t3 fs3)
                      (ics-parse-structured-factor-lines
                        "TOPIC: fitness\nFACTOR: charity_5k | personal_best | 18:00 | update"
                        "run_low" 202305201000 0 "tenant_primary"))
                     ((_a4 t4 fs4)
                      (ics-parse-structured-factor-lines
                        "TOPIC: fitness\nFACTOR: charity_5k | personal_best | 19:00 | update"
                        "run_for" 202305201100 3 "tenant_foreign"))
                     ((_a5 t5 fs5)
                      (ics-parse-structured-factor-lines
                        "TOPIC: fitness\nFACTOR: charity_5k | personal_best | 20:00 | update"
                        "run_q" 202305201200 2 "tenant_primary")))
          (hash-put! f-ht "run_s1" fs1) (hash-put! t-ht "run_s1" t1)
          (hash-put! f-ht "run_s2" fs2) (hash-put! t-ht "run_s2" t2)
          (hash-put! f-ht "run_low" fs3) (hash-put! t-ht "run_low" t3)
          (hash-put! f-ht "run_for" fs4) (hash-put! t-ht "run_for" t4)
          (hash-put! f-ht "run_q" fs5) (hash-put! t-ht "run_q" t5))
        (let-values (((corpus enr-rec)
                      (ics-compile-factor-enriched-memory-corpus
                        (list s1 s2 p-low p-for p-q) f-ht t-ht ctx
                        extra-insert-stmts:
                        (list "INSERT (a:OrgHeadline {id: 'run_low'})-[:SUPERSEDES]->(b:OrgHeadline {id: 'run_s2'})"
                              "INSERT (a:OrgHeadline {id: 'run_for'})-[:SUPERSEDES]->(b:OrgHeadline {id: 'run_s2'})")
                        min-authority: 2)))
          ;; Only the 2 authorized primary factors are admitted; all 3 polluted factors rejected!
          (check (length (ics-org-factor-enrichment-receipt-admitted-factors enr-rec)) => 2)
          (check (length (ics-org-factor-enrichment-receipt-rejected-factors enr-rec)) => 3)
          ;; Real Org-Elements S-Expr + lossless ISO GQL factor query generated!
          (check (pair? (ics-org-factor-enrichment-receipt-sexpr-factor-queries enr-rec)) => #t)
          (check (pair? (ics-org-factor-enrichment-receipt-gql-factor-queries enr-rec)) => #t)
          ;; Calibrated `:SUPERSEDES:` edge admitted AND both adversarial hijacks rejected!
          (let ((cal (ics-org-factor-enrichment-receipt-calibration-receipt enr-rec)))
            (check (length (ics-memory-bench-insert-calibration-receipt-admitted-edges cal)) => 1)
            (check (%has? (car (ics-memory-bench-insert-calibration-receipt-admitted-edges cal))
                          "SUPERSEDES") => #t)
            (check (ics-memory-bench-insert-calibration-receipt-auth-hijack-rejects cal) => 1)
            (check (ics-memory-bench-insert-calibration-receipt-cross-tenant-rejects cal) => 1))
          ;; Theorem 83b + 3-Pillar Linkage (Temporal Causality x Evidence x Lineage):
          ;; Single-step `ics-zero-fold-reflect-step` (no competing inner loop!) seals
          ;; `run_s2` in `evidence-store`, bans DReD-shadowed `run_s1` in Lineage Seam-3
          ;; Immortal `noneOf` table, and verifies `:gerbil-ascent` Lineage DAG (`SCC=0`)!
          (let* ((lsess (create-causal-lineage-session))
                 (step  (ics-zero-fold-reflect-step
                          corpus ctx
                          "GQL: MATCH (n:OrgHeadline) WHERE n.id = 'run_s1' RETURN n"
                          (lambda (_ob) "GQL: MATCH (n:OrgHeadline) WHERE n.id = 'run_s1' RETURN n")
                          lineage-session: lsess
                          min-authority: 2))
                 (wids  (ics-zero-fold-reflection-step-receipt-witness-node-ids step))
                 (sids  (ics-zero-fold-reflection-step-receipt-shadowed-node-ids step)))
            (check (ics-zero-fold-reflection-step-receipt-admitted? step) => #t)
            (check (and (member "run_s2" wids) #t) => #t)
            (check (not (member "run_s1" wids)) => #t)
            (check (and (member "run_s1" sids) #t) => #t)
            (check (ics-zero-fold-reflection-step-receipt-evidence-sealed-count step) => 1)
            (check (ics-zero-fold-reflection-step-receipt-lineage-dag-ok? step) => #t)
            (check (ics-zero-fold-reflection-step-receipt-noneof-ban-count step) => 1)))))

    (test-case "Theorem 83 & 84: Multi-session :SUPPORTS: episode recall & Zero-Fold (< 640 BPE) L0->L1 drill-down"
      (let* ((f-ht (make-hash-table))
             (t-ht (make-hash-table))
             (ctx  (make-epistemic-mvcc-query-ctx 202501010000 202501010000 0 "tenant_primary" 4))
             ;; 3-session clothing episode (`0a995998`-like) + 15 unrelated distractor sessions = 18 sessions!
             (c1 (%mk-sess "closet_1" "2023/02/01 10:00" 202302011000 3 "tenant_primary"
                           "Closet org: Levi's black jeans to pick up"
                           '(("user" . "Pick up Levi's black jeans from tailor."))))
             (c2 (%mk-sess "closet_2" "2023/02/03 10:00" 202302031000 3 "tenant_primary"
                           "Closet org: navy blue blazer dry cleaner"
                           '(("user" . "Pick up navy blue blazer from dry cleaner."))))
             (c3 (%mk-sess "closet_3" "2023/02/05 10:00" 202302051000 3 "tenant_primary"
                           "Closet org: Zara boots return"
                           '(("user" . "Return Zara boots to store."))))
             (dists
              (let lp ((k 1) (acc '()))
                (if (fx> k 15)
                  (reverse acc)
                  (let ((sid (string-append "dist_" (number->string k))))
                    (lp (fx+ k 1)
                        (cons (%mk-sess sid (string-append "2023/01/" (if (< k 10) "0" "") (number->string k) " 09:00")
                                        (+ 202301000900 (* k 10000)) 3 "tenant_primary"
                                        (string-append "Unrelated topic number " (number->string k) " daily chores and meetings")
                                        (list (cons "user" (string-append "Daily chore " (number->string k)))))
                              acc)))))))
        (for-each
          (lambda (spec)
            (let-values (((_a top fs)
                          (ics-parse-structured-factor-lines (cadr spec) (car spec) (caddr spec) 3 "tenant_primary")))
              (hash-put! f-ht (car spec) fs)
              (hash-put! t-ht (car spec) top)))
          (list (list "closet_1" "TOPIC: closet\nFACTOR: closet_wardrobe | item_action | pickup_jeans | additive" 202302011000)
                (list "closet_2" "TOPIC: closet\nFACTOR: closet_wardrobe | item_action | pickup_blazer | additive" 202302031000)
                (list "closet_3" "TOPIC: closet\nFACTOR: closet_wardrobe | item_action | return_boots | additive" 202302051000)))
        (let-values (((corpus enr-rec)
                      (ics-compile-factor-enriched-memory-corpus
                        (append dists (list c1 c2 c3)) f-ht t-ht ctx min-authority: 2)))
          ;; Factor-induced `:SUPPORTS:` chain built: `closet_1 -> closet_2 -> closet_3` (SCC = 0!)
          (let ((cal (ics-org-factor-enrichment-receipt-calibration-receipt enr-rec)))
            (check (length (ics-memory-bench-insert-calibration-receipt-admitted-edges cal)) => 2)
            (check (ics-memory-bench-insert-calibration-receipt-cycle-rejects cal) => 0))
          ;; Zero-fold catalog plan: 18 sessions MUST engage hierarchy AND keep BOTH L0 and L1 < 640 BPE!
          (let* ((plan (ics-build-zero-fold-catalog-plan corpus ctx min-authority: 2 fold-threshold-toks: 640 max-members-per-cluster: 4))
                 (closet-cluster
                  (let lp ((cs (ics-zero-fold-catalog-plan-clusters plan)))
                    (if (null? cs) #f
                      (if (member "closet_1" (ics-zero-fold-cluster-member-ids (car cs)))
                        (car cs)
                        (lp (cdr cs)))))))
            (check (ics-zero-fold-catalog-plan-needs-hierarchy? plan) => #t)
            (check (< (+ (ics-zero-fold-catalog-plan-l0-est-bpe-tokens plan) 120) 640) => #t)
            (check (< (+ (ics-zero-fold-catalog-plan-max-l1-est-bpe-tokens plan) 140) 640) => #t)
            ;; Cohesive connected-component clustering keeps ALL 3 closet sessions in ONE cluster!
            (check (ics-zero-fold-cluster? closet-cluster) => #t)
            (check (and (member "closet_1" (ics-zero-fold-cluster-member-ids closet-cluster))
                        (member "closet_2" (ics-zero-fold-cluster-member-ids closet-cluster))
                        (member "closet_3" (ics-zero-fold-cluster-member-ids closet-cluster)) #t) => #t)
            ;; Run full zero-fold closed loop selecting ONLY `closet_2` in GQL:
            ;; connected `:SUPPORTS:` episode closure MUST automatically pull ALL 3 sessions!
            (let* ((item (make-ics-memory-bench-item
                           'longmemeval "0a995998_ci" "multi-session"
                           "How many clothing items do I need to pick up or return?"
                           "3" "2023/02/10" '("closet_1" "closet_2" "closet_3") #f #f '()))
                   (res  (ics-zero-fold-run-closed-loop
                           item corpus ctx
                           (lambda (_plan _it _ex-cids)
                             (string-append "CLUSTERS: " (ics-zero-fold-cluster-cluster-id closet-cluster)))
                           (lambda (_slice _it _ex-ids)
                             "GQL: MATCH (n:OrgHeadline) WHERE n.id = 'closet_2' RETURN n")
                           (lambda (_ob) "GQL: MATCH (n:OrgHeadline) WHERE n.id = 'closet_2' RETURN n\nEXPLANATION: ok")
                           (lambda (refl _it)
                             (let ((txt (ics-multi-doc-reflection-receipt-rendered-cut-org refl)))
                               (if (and (%has? txt "black jeans") (%has? txt "navy blue blazer") (%has? txt "Zara boots"))
                                 "3 items: Levi's black jeans, navy blue blazer, and Zara boots."
                                 "ABSTAIN: INSUFFICIENT_GROUNDED_EVIDENCE")))
                           min-authority: 2 fold-threshold-toks: 640 max-members-per-cluster: 4)))
              (check (ics-zero-fold-closed-loop-receipt-abstained? res) => #f)
              (check (< (ics-zero-fold-closed-loop-receipt-l0-prompt-est-bpe res) 640) => #t)
              (check (< (ics-zero-fold-closed-loop-receipt-l1-prompt-est-bpe res) 640) => #t)
              (check (ics-zero-fold-closed-loop-receipt-witness-node-ids res)
                     => '("closet_1" "closet_2" "closet_3"))
              (check (%has? (ics-zero-fold-closed-loop-receipt-answer-text res) "3 items") => #t))))))

    (test-case "Theorem 84: Exhausted cluster is deterministically excluded on Round 2 retry"
      (let* ((f-ht (make-hash-table))
             (t-ht (make-hash-table))
             (ctx  (make-epistemic-mvcc-query-ctx 202501010000 202501010000 0 "tenant_primary" 4))
             (ss   (let lp ((k 1) (acc '()))
                     (if (fx> k 8)
                       (reverse acc)
                       (lp (fx+ k 1)
                           (cons (%mk-sess (string-append "s" (number->string k))
                                           (string-append "2023/05/0" (number->string k) " 10:00")
                                           (+ 202305001000 (* k 10000)) 3 "tenant_primary"
                                           (string-append "Session " (number->string k))
                                           (list (cons "user" (string-append "Fact " (number->string k)))))
                                 acc))))))
        (let-values (((corpus _enr) (ics-compile-factor-enriched-memory-corpus ss f-ht t-ht ctx min-authority: 2)))
          (let* ((item (make-ics-memory-bench-item 'longmemeval "retry_ci" "single-session-user"
                                                   "Fact 5?" "Fact 5" "2023/05/10" '("s5") #f #f '()))
                 (seen-slices (box '()))
                 (res  (ics-zero-fold-run-closed-loop
                         item corpus ctx
                         ;; Intentionally always returns C1 to prove engine advances to C2 deterministically!
                         (lambda (_plan _it _ex-cids) "CLUSTERS: C1")
                         (lambda (slice _it _ex-ids)
                           (set-box! seen-slices (cons (ics-zero-fold-l1-slice-selected-cluster-ids slice) (unbox seen-slices)))
                           (if (member "s5" (ics-zero-fold-l1-slice-member-node-ids slice))
                             "GQL: MATCH (n:OrgHeadline) WHERE n.id = 's5' RETURN n"
                             "GQL: MATCH (n:OrgHeadline) WHERE n.id = 's1' RETURN n"))
                         (lambda (_ob) "GQL: MATCH (n:OrgHeadline) WHERE n.id = 's5' RETURN n\nEXPLANATION: ok")
                         (lambda (refl _it)
                           (if (%has? (ics-multi-doc-reflection-receipt-rendered-cut-org refl) "Fact 5")
                             "Fact 5"
                             "ABSTAIN: INSUFFICIENT_GROUNDED_EVIDENCE"))
                         min-authority: 2 fold-threshold-toks: 640 max-members-per-cluster: 4 max-search-rounds: 2)))
            (check (ics-zero-fold-closed-loop-receipt-abstained? res) => #f)
            (check (ics-zero-fold-closed-loop-receipt-witness-node-ids res) => '("s5"))
            (check (reverse (unbox seen-slices)) => '(("C1") ("C2")))))))))
