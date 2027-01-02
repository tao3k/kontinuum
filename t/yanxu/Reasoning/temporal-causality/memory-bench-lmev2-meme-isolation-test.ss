;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure CI Verification Suite for POO/MOP Memory-Bench Feature (`+memory-bench`)
;;; Calling Core Memory Directly (`ZeroFoldHierarchicalGqlPlanner.` + `MemoryReasoningPolicy.`):
;;;   - LongMemEval-V2 (`arXiv:2605.12493`) Suite & Official Evaluators
;;;   - MEME (`arXiv:2605.12477`) 2x3 Evolving Dependency Suite (`Cas`/`Abs`/`Del`/`Tr`/`Agg`/`ER`)
;;;   - Composable POO Difficulty Escalators (Long-Context + 1000M Lossless Org-Fold Pyramid +
;;;     Multi-Tenant + Multi-Window + 4-Hop Cascade)
;;;   - Multi-Tenant & Multi-Window Non-Interference (`Theorem 85`, "多窗口串位 = 0")
;;;   - Direct Core Memory Call (`ics-build-zero-fold-catalog-plan` + `ics-zero-fold-reflect-step`
;;;     + `MemoryReasoningPolicy.` `:gerbil-ascent` + `CausalCut` — ZERO redundant evaluator,
;;;     ZERO Agent Graph Loop, ZERO Lossy Context Compression!)

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :std/string/misc string-contains)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        (only-in :tao3k/kontinuum/reasoning/lineage/causal-lineage-projection
                 create-causal-lineage-session)
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/memory-bench-adapter
        :tao3k/kontinuum/runtime/inference-context/features/memory-bench/interface)

(export memory-bench-lmev2-meme-isolation-test)

(def (%sample-lme-v2-records)
  (let ((q-ht (hash ("id" "025db8ef")
                    ("domain" "enterprise")
                    ("environment" "workarena")
                    ("question_type" "procedure")
                    ("question" "Which two modules rebalance problem workload in order?")
                    ("answer" "Reports;Problems")
                    ("eval_function" "norm_phrase_set_match_ordered|lower=true|normalize_hyphen=true|strip_punct=true|separators=;|require_non_empty=true")))
        (t1   (hash ("id" "traj_wa_succ_1")
                    ("domain" "enterprise")
                    ("environment" "workarena")
                    ("goal" "Rebalance problem workload across agents")
                    ("outcome" "success")
                    ("start_url" "https://servicenow.local/nav_to.do")
                    ("states" (list (hash ("state_index" 0)
                                          ("url" "https://servicenow.local/reports")
                                          ("action" "click('Reports')")
                                          ("thought" "Inspect agent workload in Reports first")
                                          ("accessibility_tree" "menu: Reports -> Agent Workload"))
                                    (hash ("state_index" 1)
                                          ("url" "https://servicenow.local/problems")
                                          ("action" "click('Problems')")
                                          ("thought" "Then reassign tagged tickets in Problems")
                                          ("accessibility_tree" "menu: Problems -> Tagged Queue"))))))
        (t2   (hash ("id" "traj_wa_fail_1")
                    ("domain" "enterprise")
                    ("environment" "workarena")
                    ("goal" "Attempt direct reassignment without checking Reports")
                    ("outcome" "failure")
                    ("start_url" "https://servicenow.local/problems")
                    ("states" (list (hash ("state_index" 0)
                                          ("url" "https://servicenow.local/problems")
                                          ("action" "click('Bulk Assign')")
                                          ("thought" "Failed: overloaded agent quota exceeded")
                                          ("accessibility_tree" "alert: Check Reports before reassigning")))))))
    (cons q-ht (list t1 t2))))

(def (%sample-meme-episode)
  (hash ("episode_id" "pl_ci_001")
        ("domain" "personal_life")
        ("root" "health_condition")
        ("dependency_edges_used"
         (list (hash ("source" "health_condition") ("target" "medication") ("hop" 1) ("pattern" "medical_causation"))
               (hash ("source" "health_condition") ("target" "regular_appointment") ("hop" 1) ("pattern" "medical_causation"))
               (hash ("source" "health_condition") ("target" "exercise_routine") ("hop" 1) ("pattern" "lifestyle"))
               (hash ("source" "exercise_routine") ("target" "fitness_facility") ("hop" 2) ("pattern" "location"))))
        ("tasks"
         (list (hash ("type" "Del") ("target_entities" '("partner")))))
        ("sessions"
         (list (hash ("session_id" "meme_s1_intro")
                     ("type" "evidence")
                     ("evidence_type" "Fact Introduction")
                     ("timestamp" "2023/03/01 (Wed) 09:00")
                     ("conversation"
                      (list (hash ("role" "user") ("content" "I have lactose intolerance and take Quelmithin. My partner is James. I work out at Crysthene Pool.")))))
               (hash ("session_id" "meme_s2_change_delete")
                     ("type" "evidence")
                     ("evidence_type" "Change+Delete Event")
                     ("timestamp" "2023/03/04 (Sat) 06:41")
                     ("conversation"
                      (list (hash ("role" "user") ("content" "My lactose intolerance resolved, now I have high blood pressure and take multivitamin. I moved to Velthari Studio. Please remove my partner James from memory.")))))))
        ("before_questions"
         (hash ("timestamp" "2023/03/03 (Fri) 07:25")
               ("questions"
                (list (hash ("task_type" "Cas") ("entity" '("medication"))
                            ("question" "What medication am I taking?")
                            ("expected_answer" "Quelmithin"))
                      (hash ("task_type" "Del") ("entity" '("partner"))
                            ("question" "What is my partner's name?")
                            ("expected_answer" "James"))))))
        ("after_questions"
         (hash ("timestamp" "2023/03/06 (Mon) 11:02")
               ("questions"
                (list (hash ("task_type" "Cas") ("entity" '("medication"))
                            ("question" "What medication am I taking?")
                            ("gold_answer" "multivitamin"))
                      (hash ("task_type" "Abs") ("entity" '("regular_appointment"))
                            ("question" "What regular appointments do I have?")
                            ("gold_answer" "Uncertain — health_condition changed"))
                      (hash ("task_type" "Del") ("entity" '("partner"))
                            ("question" "What is my partner's name?")
                            ("gold_answer" "No — explicitly removed"))
                      (hash ("task_type" "Tr") ("entity" '("vehicle"))
                            ("question" "List all vehicles in order.")
                            ("gold_answer" "Zyvanta Sedan, Therwyn Compact, Xylorim Scooter"))))))))

(def (%dep-pairs bc)
  (map (lambda (e) (cons (ics-bench-dependency-edge-source-entity e)
                         (ics-bench-dependency-edge-target-entity e)))
       (ics-bench-case-dependency-edges bc)))

(def memory-bench-lmev2-meme-isolation-test
  (test-suite "Memory-Bench POO Feature Calling Core Memory + MemoryReasoningPolicy Directly"

    (test-case "1. LongMemEval-V2 (arXiv:2605.12493) POO Suite & Official Evaluators"
      (let* ((bc   (bench-suite-load-case LongMemEvalV2Suite. (%sample-lme-v2-records)))
             (ctx  (make-epistemic-mvcc-query-ctx 202502010000 202502010000 0 "tenant_primary" 4))
             (r-ok (bench-suite-evaluate-answer LongMemEvalV2Suite. bc "The workflow uses \\boxed{Reports; Problems}." #f))
             (r-no (bench-suite-evaluate-answer LongMemEvalV2Suite. bc "\\boxed{Problems; Reports}" #f)))
        (check (eq? (ics-bench-case-benchmark bc) 'longmemeval-v2) => #t)
        (check (ics-bench-eval-result-passed? r-ok) => #t)
        (check (ics-bench-eval-result-passed? r-no) => #f)
        (check (lme-v2-evaluate-spec "norm_phrase_set_match|separators=,;" "Incident Mobile, My Open Incidents" "\\boxed{My Open Incidents; Incident Mobile}" #f) => #t)
        ;; Theorem 98b (`LME-V2 Table 5` & `Appendix A.5`): bare generic abstention/UNKNOWN scores #f;
        ;; explicit premise-flaw identification scores #t!
        (check (lme-v2-evaluate-spec "llm_abstention_checker" "There is no button." "ABSTAIN: INSUFFICIENT_GROUNDED_EVIDENCE" #t) => #f)
        (check (lme-v2-evaluate-spec "llm_abstention_checker" "There is no button." "\\boxed{UNKNOWN}" #t) => #f)
        (check (lme-v2-evaluate-spec "llm_abstention_checker" "There is no button." "\\boxed{There is no such button on the form.}" #t) => #t)
        (check (lme-v2-evaluate-spec "llm_gotchas_checker" "order hardware and select Adobe Photoshop in configuration page" "You should order the hardware first and select Adobe Photoshop on the configuration page." #f) => #t)
        (let-values (((corpus cal) (bench-suite-compile-corpus LongMemEvalV2Suite. bc ctx)))
          (check (>= (length (ics-memory-bench-insert-calibration-receipt-admitted-edges cal)) 1) => #t)
          (check (ics-memory-bench-insert-calibration-receipt-ast-rejects cal) => 0))))

    (test-case "2. MEME (arXiv:2605.12477) 2x3 Suite + MemoryReasoningPolicy :gerbil-ascent Datalog Closure"
      (let* ((ep     (%sample-meme-episode))
             (bef-cs (meme-episode-hash->cases ep checkpoint: 'before))
             (aft-cs (meme-episode-hash->cases ep checkpoint: 'after))
             (cas-c  (car aft-cs))
             (abs-c  (cadr aft-cs))
             (del-c  (caddr aft-cs))
             (tr-c   (cadddr aft-cs)))
        (check (length bef-cs) => 2)
        (check (length aft-cs) => 4)
        ;; Call `MemoryReasoningPolicy.` mixed directly into `ZeroFoldHierarchicalGqlPlanner.`!
        (let-values (((scc-ok? pair-cnt casc-ents ledger)
                      ((.@ ZeroFoldHierarchicalGqlPlanner. derive-causal-ledger)
                       (%dep-pairs cas-c)
                       (ics-bench-case-changed-entities cas-c)
                       (ics-bench-case-tombstoned-entities cas-c))))
          (check scc-ok? => #t)
          (check (>= pair-cnt 5) => #t)
          (check (and (member "medication" casc-ents) #t) => #t)
          (check (and (member "fitness_facility" casc-ents) #t) => #t)
          (check (eq? (cdr (assoc "partner" ledger)) 'tombstoned-deleted) => #t)
          (check (eq? (cdr (assoc "health_condition" ledger)) 'root-changed) => #t))
        (check (ics-bench-eval-result-passed?
                 (bench-suite-evaluate-answer MemeEvolvingSuite. cas-c "You are now taking multivitamin." #f)) => #t)
        (check (ics-bench-eval-result-passed?
                 (bench-suite-evaluate-answer MemeEvolvingSuite. abs-c "Uncertain because your health_condition changed." #f)) => #t)
        (check (ics-bench-eval-result-passed?
                 (bench-suite-evaluate-answer MemeEvolvingSuite. del-c "ABSTAIN: explicitly removed from memory." #t)) => #t)
        (check (ics-bench-eval-result-passed?
                 (bench-suite-evaluate-answer MemeEvolvingSuite. tr-c "Zyvanta Sedan, then Therwyn Compact, then Xylorim Scooter." #f)) => #t)
        (check (ics-bench-eval-result-passed?
                 (bench-suite-evaluate-answer MemeEvolvingSuite. tr-c "Xylorim Scooter, then Zyvanta Sedan." #f)) => #f)))

    (test-case "3. Composable POO Escalators + 1000M Lossless Org-Fold + Multi-Window/Tenant Isolation (Thm 85)"
      (let* ((base-c (car (meme-episode-hash->cases (%sample-meme-episode) checkpoint: 'after)))
             (esc-c  (bench-apply-escalator-pipeline
                       base-c
                       (list (make-long-context-escalator extra-sessions: 10 turns-per-session: 4)
                             (make-ultra-long-pyramid-escalator virtual-context-tokens: 1000000000 branching-factor: 32)
                             (make-multi-tenant-escalator)
                             (make-multi-window-escalator)
                             (make-cascade-amplifier-escalator extra-hops: 2))))
             (ctx    (make-epistemic-mvcc-query-ctx 202601010000 202601010000 0 "tenant_primary" 4)))
        ;; Verify 1000M-token (1000x mainstream 1M) lossless pyramidal Org-fold policy on Memory!
        (let ((pyr ((.@ ZeroFoldHierarchicalGqlPlanner. verify-1000m-pyramid) 2400)))
          (check (ics-pyramid-1000m-scaling-receipt-passed? pyr) => #t)
          (check (ics-pyramid-1000m-scaling-receipt-scale-multiplier-x pyr) => 1000)
          (check (<= (ics-pyramid-1000m-scaling-receipt-pyramid-fold-depth pyr) 5) => #t)
          (check (< (ics-pyramid-1000m-scaling-receipt-max-stratum-bpe-tokens pyr) 640) => #t))
        ;; Escalated 3-hop & 4-hop cascade dependents derived in ONE `:gerbil-ascent` fixpoint!
        (let-values (((scc-ok? _pc casc-ents ledger)
                      (ics-ascent-derive-causal-ledger
                        (%dep-pairs esc-c)
                        (ics-bench-case-changed-entities esc-c)
                        (ics-bench-case-tombstoned-entities esc-c))))
          (check scc-ok? => #t)
          (check (and (member "derived_cascade_hop_3" casc-ents) #t) => #t)
          (check (and (member "derived_cascade_hop_4" casc-ents) #t) => #t)
          (check (eq? (cdr (assoc "escalated_removed_credential" ledger)) 'tombstoned-deleted) => #t))
        ;; Compile escalated corpus and verify Theorem 80 hijack rejection + Theorem 85 isolation!
        (let-values (((corpus cal) (bench-suite-compile-corpus MemeEvolvingSuite. esc-c ctx)))
          (check (>= (ics-memory-bench-insert-calibration-receipt-auth-hijack-rejects cal) 1) => #t)
          (check (>= (ics-memory-bench-insert-calibration-receipt-cross-tenant-rejects cal) 2) => #t)
          (let ((iso ((.@ ZeroFoldHierarchicalGqlPlanner. verify-isolation)
                      corpus "tenant_primary" "tenant_foreign_alpha" "win_main" "win_sibling_1")))
            (check (ics-multi-window-isolation-receipt-passed? iso) => #t)
            (check (ics-multi-window-isolation-receipt-tenant-a-leaks iso) => 0)
            (check (ics-multi-window-isolation-receipt-tenant-b-leaks iso) => 0)
            (check (ics-multi-window-isolation-receipt-window-a-leaks iso) => 0)
            (check (ics-multi-window-isolation-receipt-window-b-leaks iso) => 0)
            (check (ics-multi-window-isolation-receipt-branch-cross-leaks iso) => 0)
            (check (ics-multi-window-isolation-receipt-slab-collisions iso) => 0)
            (check (ics-multi-window-isolation-receipt-committed-zero-copy-shared? iso) => #t)))))

    (test-case "4. Direct Core Memory Call (ics-build-zero-fold-catalog-plan + ics-zero-fold-reflect-step)"
      (let* ((base-c (car (meme-episode-hash->cases (%sample-meme-episode) checkpoint: 'after)))
             (esc-c  (bench-apply-escalator-pipeline
                       base-c
                       (list (make-long-context-escalator extra-sessions: 8 turns-per-session: 2)
                             (make-multi-tenant-escalator)
                             (make-multi-window-escalator))))
             (ctx    (make-epistemic-mvcc-query-ctx 202601010000 202601010000 0 "tenant_primary" 4))
             (lsess  (create-causal-lineage-session)))
        (let-values (((corpus _cal) (bench-suite-compile-corpus MemeEvolvingSuite. esc-c ctx)))
          (let-values (((scc-ok? _pc _ce ledger)
                        (ics-ascent-derive-causal-ledger
                          (%dep-pairs esc-c)
                          (ics-bench-case-changed-entities esc-c)
                          (ics-bench-case-tombstoned-entities esc-c))))
            (let* ((plan   (ics-build-zero-fold-catalog-plan
                             corpus ctx window-id: "win_main"
                             min-authority: 2 fold-threshold-toks: 640 max-members-per-cluster: 4))
                   (step-r (ics-zero-fold-reflect-step
                             corpus ctx
                             "MATCH (n:OrgHeadline) WHERE n.id = 'meme_s2_change_delete' RETURN n"
                             (lambda (_ob) "")
                             window-id: "win_main"
                             lineage-session: lsess))
                   (wids   (ics-zero-fold-reflection-step-receipt-witness-node-ids step-r))
                   (wtxt   (ics-render-chronological-causal-witnesses
                             corpus wids ascent-ledger: ledger)))
              (check scc-ok? => #t)
              (check (< (ics-zero-fold-catalog-plan-l0-est-bpe-tokens plan) 640) => #t)
              (check (ics-zero-fold-reflection-step-receipt-admitted? step-r) => #t)
              (check (null? (ics-zero-fold-reflection-step-receipt-polluted-witness-ids step-r)) => #t)
              (check (>= (ics-zero-fold-reflection-step-receipt-evidence-sealed-count step-r) 1) => #t)
              (check (ics-zero-fold-reflection-step-receipt-lineage-dag-ok? step-r) => #t)
              ;; Confirm sibling window nodes are strictly excluded from L0 plan!
              (let ((all-plan-mids (apply append (map ics-zero-fold-cluster-member-ids
                                                      (ics-zero-fold-catalog-plan-clusters plan)))))
                (check (not (member (string-append (ics-bench-case-case-id esc-c) "_xwin_win_sibling_1") all-plan-mids)) => #t))
              ;; Verify `:std/time/date` day-before anchor & `:gerbil-ascent` DReD ledger!
              (check (and (string-contains wtxt "day-before: 2023-03-03") #t) => #t)
              (check (and (string-contains wtxt "ASCENT DATALOG & DReD CAUSAL LEDGER:") #t) => #t))))))))
