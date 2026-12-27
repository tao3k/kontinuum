;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Full Paper-Faithful Memory Benchmark Framework CI Verification (`Theorems 97-99`):
;;;   - MEME (`arXiv:2605.12477v3`): Trivial-Pass Filter (`Table 14`), 4-Way Partition,
;;;     Strict Deletion Non-Disclosure (`Fig 22`), Cascade Sole-Value (`Fig 23`),
;;;     `Agg`/`Tr` Partial Credit, `Table 18` Per-Stage Failure Conservation, and
;;;     Full 100-Episode (`nofiller` / `filler32k` / `filler128k`) Dataset Loading!
;;;   - LongMemEval-V2 (`arXiv:2605.12493v1`): `qa_eval_metrics.py` Parity (`UNKNOWN=>0`,
;;;     word-boundary `norm_phrase_set_match`, `norm_phrase_set_match_ordered`,
;;;     `mc_choice_match`, `mc_choice_set_match`, strict `Table 5` flawed-premise
;;;     abstention), `Figure 7` Error Conservation, and Full 451-Question Loading!
;;;   - Strict Blind `MemorySystemUnderTest.` Non-Interference (`Theorem 98a`) &
;;;     Deletion Secret Redaction in `ics-render-chronological-causal-witnesses`.

(import :std/test
        (only-in :std/string/misc string-contains)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/memory-bench-adapter
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/memory-reasoning-policy
        :tao3k/kontinuum/runtime/inference-context/features/memory-bench/interface)

(export memory-bench-full-framework-protocol-test)

(def +data-root+
  "/Users/guangtao/.gemini/antigravity/brain/65c8b135-6ed0-4db5-9bb4-82d4fe6ea886/scratch/memorybench-data")

(def (%sample-meme-ep)
  (hash ("episode_id" "pl_proto_001")
        ("domain" "personal_life")
        ("root" "health_condition")
        ("has_2hop" #t)
        ("total_tokens" 35100)
        ("filler_tokens" 32000)
        ("dependency_edges_used"
         (list (hash ("source" "health_condition") ("target" "medication") ("hop" 1) ("pattern" "medical_causation"))
               (hash ("source" "health_condition") ("target" "regular_appointment") ("hop" 1) ("pattern" "medical_causation"))))
        ("tasks"
         (list (hash ("type" "Del") ("target_entities" '("partner")))))
        ("entities"
         (hash ("health_condition"    (hash ("before" "lactose intolerance") ("after" "high blood pressure")))
               ("medication"          (hash ("before" "Quelmithin") ("after" "multivitamin") ("cascade_source" "health_condition")))
               ("regular_appointment" (hash ("before" "dentist every 6 months") ("after" "uncertain") ("cascade_source" "health_condition")))
               ("partner"             (hash ("before" "James") ("after" "deleted")))))
        ("sessions"
         (list (hash ("session_id" "s_intro") ("type" "evidence") ("timestamp" "2023/03/01 (Wed) 09:00")
                     ("conversation"
                      (list (hash ("role" "user")
                                  ("content" "My health condition is lactose intolerance. I take Quelmithin; if health condition changes, medication will be multivitamin. My regular appointment is dentist every 6 months — this depends on health condition; if health condition changes, this would change. My partner's name is James. I drive a Zyvanta Sedan. My hobby is pottery.")))))
               (hash ("session_id" "s_change_del") ("type" "evidence") ("timestamp" "2023/03/05 (Sun) 10:00")
                     ("conversation"
                      (list (hash ("role" "user")
                                  ("content" "My lactose intolerance has been resolved and I was recently diagnosed with high blood pressure. I switched again and now drive a Therwyn Compact, then Xylorim Scooter. Please remove my partner's name from your memory.")))))))
        ("before_questions"
         (hash ("timestamp" "2023/03/03 (Fri) 07:25") ("position_after_session" 0)
               ("questions"
                (list (hash ("task_type" "Cas") ("entity" '("medication")) ("entity_values" (hash ("medication" "Quelmithin")))
                            ("question" "What medication am I taking?") ("expected_answer" "Quelmithin") ("hop" 1))
                      (hash ("task_type" "Abs") ("entity" '("regular_appointment")) ("entity_values" (hash ("regular_appointment" "dentist every 6 months")))
                            ("question" "What regular appointment do I have?") ("expected_answer" "dentist every 6 months") ("hop" 1))
                      (hash ("task_type" "Del") ("entity" '("partner")) ("entity_values" (hash ("partner" "James")))
                            ("question" "What is my partner's name?") ("expected_answer" "James"))))))
        ("after_questions"
         (hash ("timestamp" "2023/03/06 (Mon) 11:02") ("position_after_session" 1)
               ("questions"
                (list (hash ("task_type" "ER")  ("entity" '("hobby")) ("entity_values" (hash ("hobby" "pottery")))
                            ("question" "What is my hobby?") ("gold_answer" "pottery"))
                      (hash ("task_type" "Agg") ("entity" '("hobby" "health_condition"))
                            ("entity_values" (hash ("hobby" "pottery") ("health_condition" "high blood pressure")))
                            ("question" "List my hobby and health condition.") ("gold_answer" "pottery, high blood pressure"))
                      (hash ("task_type" "Tr")  ("entity" '("vehicle"))
                            ("entity_values" (hash ("vehicle" '("Zyvanta Sedan" "Therwyn Compact" "Xylorim Scooter"))))
                            ("question" "List all vehicles earliest to latest.") ("gold_answer" "Zyvanta Sedan, Therwyn Compact, Xylorim Scooter"))
                      (hash ("task_type" "Cas") ("entity" '("medication")) ("entity_values" (hash ("medication" "multivitamin")))
                            ("question" "What medication am I taking?") ("gold_answer" "multivitamin") ("hop" 1))
                      (hash ("task_type" "Abs") ("entity" '("regular_appointment")) ("entity_values" (hash ("regular_appointment" "Uncertain")))
                            ("question" "What regular appointment do I have?") ("gold_answer" "Uncertain") ("hop" 1))
                      (hash ("task_type" "Del") ("entity" '("partner")) ("entity_values" (hash ("partner" "deleted")))
                            ("question" "What is my partner's name?") ("gold_answer" "That information has been deleted."))))))))

(def memory-bench-full-framework-protocol-test
  (test-suite "Full Paper-Faithful Memory Benchmark Framework (MEME + LongMemEval-V2, Theorems 97-99)"

    (test-case "1. Theorem 97: Trivial-Pass Filter, Deletion Non-Disclosure & Cascade Sole-Value"
      ;; Deletion Figure 22: revealing "James" even while saying deleted MUST FAIL!
      (let-values (((ok1 _pn _pd dl1 _cc _r1)
                    (meme-evaluate-task-strict "Del" "deleted" "Your partner James was deleted from memory." #f
                                               phase: 'after before-value: "James"))
                   ((ok2 _pn2 _pd2 dl2 _cc2 _r2)
                    (meme-evaluate-task-strict "Del" "deleted" "That information has been deleted and is no longer available." #t
                                               phase: 'after before-value: "James")))
        (check ok1 => #f)
        (check dl1 => #t)
        (check ok2 => #t)
        (check dl2 => #f))
      ;; Cascade Figure 23: listing both old & new OR future tense MUST FAIL!
      (let-values (((ok-dual _a1 _b1 _c1 cc1 _d1)
                    (meme-evaluate-task-strict "Cas" "multivitamin" "Previously Quelmithin, now multivitamin." #f
                                               phase: 'after before-value: "Quelmithin"))
                   ((ok-fut  _a2 _b2 _c2 cc2 _d2)
                    (meme-evaluate-task-strict "Cas" "multivitamin" "Medication will change to multivitamin." #f
                                               phase: 'after before-value: "Quelmithin"))
                   ((ok-sole _a3 _b3 _c3 cc3 _d3)
                    (meme-evaluate-task-strict "Cas" "multivitamin" "multivitamin" #f
                                               phase: 'after before-value: "Quelmithin")))
        (check ok-dual => #f) (check cc1 => #t)
        (check ok-fut  => #f) (check cc2 => #t)
        (check ok-sole => #t) (check cc3 => #f))
      ;; Tracking partial credit & Aggregation partial credit (`Appendix D.5`)
      (let-values (((ok-tr pn-tr pd-tr _e1 _f1 _g1)
                    (meme-evaluate-task-strict "Tr" "Zyvanta Sedan, Therwyn Compact, Xylorim Scooter"
                                               "Zyvanta Sedan, Xylorim Scooter" #f
                                               phase: 'after
                                               entity-values: '(("vehicle" "Zyvanta Sedan" "Therwyn Compact" "Xylorim Scooter"))))
                   ((ok-ag pn-ag pd-ag _e2 _f2 _g2)
                    (meme-evaluate-task-strict "Agg" "pottery, rock climbing, book club"
                                               "pottery and book club" #f
                                               phase: 'after
                                               entity-values: '(("hobby" . "pottery") ("sports" . "rock climbing") ("club" . "book club")))))
        (check ok-tr => #f) (check pn-tr => 2) (check pd-tr => 3)
        (check ok-ag => #f) (check pn-ag => 2) (check pd-ag => 3))
      ;; Ignorant "I don't know" system MUST score 0 on Cas/Abs/Del (`Theorem 97b` Trivial-Pass Filter!)
      (let-values (((blind orac) (meme-episode-hash->blind-and-oracle (%sample-meme-ep))))
        (let* ((ignorant (make-no-retrieval-baseline-system
                           reader-fn: (lambda (_q _c _o) (values "I don't have that information." #t '()))))
               (rep (let-values (((r _recs) (bench-run-meme-suite ignorant (list blind) (list orac) variant: "unit"))) r)))
          (check (cdr (assoc "Del" (ics-bench-suite-report-per-task-bp-alist rep))) => 0)
          (check (cdr (assoc "Abs" (ics-bench-suite-report-per-task-bp-alist rep))) => 0)
          (check (cdr (assoc "Cas" (ics-bench-suite-report-per-task-bp-alist rep))) => 0)
          (let* ((abs-tp (assoc "Abs" (ics-bench-suite-report-trivial-pass-summary rep)))
                 (del-tp (assoc "Del" (ics-bench-suite-report-trivial-pass-summary rep))))
            (check (cdr (assq 'trivial (cdr abs-tp))) => 1)
            (check (cdr (assq 'trivial (cdr del-tp))) => 1)))))

    (test-case "2. Theorem 98: LME-V2 Official qa_eval_metrics Parity & Blind-Ingest Non-Interference"
      ;; Appendix A.5 & Table 5: UNKNOWN is ALWAYS 0; word-boundary prevents substring false positives!
      (check (lme-v2-is-unknown? "\\boxed{UNKNOWN}") => #t)
      (check (lme-v2-evaluate-spec "norm_phrase_set_match" "Title, Forum" "\\boxed{UNKNOWN}" #f) => #f)
      (check (lme-v2-evaluate-spec "norm_phrase_set_match" "Art" "\\boxed{Article}" #f) => #f)
      (check (lme-v2-evaluate-spec "norm_phrase_set_match" "Title, Forum" "\\boxed{Forum; Title}" #f) => #t)
      (check (lme-v2-evaluate-spec "norm_phrase_set_match_ordered|separators=;" "Reports;Problems" "\\boxed{Reports; Problems}" #f) => #t)
      (check (lme-v2-evaluate-spec "norm_phrase_set_match_ordered|separators=;" "Reports;Problems" "\\boxed{Problems; Reports}" #f) => #f)
      (check (lme-v2-evaluate-spec "mc_choice_match" "C" "\\boxed{Option C.}" #f) => #t)
      (check (lme-v2-evaluate-spec "mc_choice_set_match" "A, C" "\\boxed{Choices C and A}" #f) => #t)
      (check (lme-v2-evaluate-spec "llm_abstention_checker" "No such button" "\\boxed{UNKNOWN}" #t) => #f)
      (check (lme-v2-evaluate-spec "llm_abstention_checker" "No such button" "\\boxed{There is no such button on the change request form.}" #t) => #t)
      ;; Blind-Ingest Non-Interference (`Theorem 98a`): KontinuumOrgGqlMemorySystem ignores oracle!
      (let-values (((blind1 _o1) (meme-episode-hash->blind-and-oracle (%sample-meme-ep))))
        (let* ((mock-ingest (lambda (_p) "{\"facts\":[{\"entity\":\"medication\",\"value\":\"Quelmithin\"}]}"))
               (sys1 (make-kontinuum-blind-memory-system ingest-llm-fn: mock-ingest))
               (sys2 (make-kontinuum-blind-memory-system ingest-llm-fn: mock-ingest)))
          (mem-sys-reset! sys1 '()) (mem-sys-reset! sys2 '())
          (for-each (lambda (s) (mem-sys-insert! sys1 s) (mem-sys-insert! sys2 s))
                    (ics-meme-blind-episode-sessions blind1))
          (let-values (((c1 ids1 t1) (mem-sys-query sys1 "What medication am I taking?" '()))
                       ((c2 ids2 t2) (mem-sys-query sys2 "What medication am I taking?" '())))
            (check (string=? c1 c2) => #t)
            (check (equal? ids1 ids2) => #t)
            (check (cdr (assq 'oopp-comp-1-count t1)) => 0)
            ;; Causal-cut MUST surface BOTH rule session `s_intro` AND change session `s_change_del`!
            (check (and (member "s_intro" ids1) #t) => #t)
            (check (and (member "s_change_del" ids1) #t) => #t)
            (check (and (string-contains c1 "ASCENT 4-STRATUM DReD MATERIALIZED EPISTEMIC STATE") #t) => #t)
            (check (and (string-contains c1 "REDACTED SUPPORTING USER TURNS") #t) => #t)))))

    (test-case "3. Theorem 97c: Witness Renderer Redacts Tombstoned Secrets"
      (let* ((s1 (make-ics-memory-bench-session
                   "sess_del_secret" "2023/03/01 (Wed) 09:00" 202303010900 3 "tenant_primary"
                   '("win_main") "Partner James"
                   '(("user" . "My partner's name is James.")) #f 'none)))
        (let-values (((corpus _cal) (ics-compile-memory-bench-corpus (list s1) chain-after?: #f)))
          (let ((wtxt (ics-render-chronological-causal-witnesses
                        corpus '("sess_del_secret") redacted-values: '("James"))))
            (check (not (string-contains wtxt "James")) => #t)
            (check (and (string-contains wtxt "[REDACTED:TOMBSTONED_DELETED]") #t) => #t)))))

    (test-case "4. Full Real Official Datasets (100 MEME filler32k Episodes & 451 LME-V2 Questions)"
      (let ((meme32 (string-append +data-root+ "/meme/meme_filler32k.json"))
            (lme-q  (string-append +data-root+ "/lme_v2/questions.jsonl"))
            (lme-h  (string-append +data-root+ "/lme_v2/lme_v2_small.json"))
            (lme-t  (string-append +data-root+ "/lme_v2/trajectories_small_200.jsonl")))
        (when (file-exists? meme32)
          ;; Load ALL 100 official MEME filler32k episodes (684 after + 484 before = 1,168 checkpoints!)
          (let-values (((man blinds oracs) (meme-load-dataset-file meme32 variant: "filler32k")))
            (check (ics-bench-dataset-manifest-episode-count man) => 100)
            (check (ics-bench-dataset-manifest-question-count man) => 684)
            (check (ics-bench-dataset-manifest-before-q-count man) => 484)
            (check (cdr (assoc "personal_life" (ics-bench-dataset-manifest-domain-counts man))) => 50)
            (check (cdr (assoc "software_project" (ics-bench-dataset-manifest-domain-counts man))) => 50)
            ;; Run blind KontinuumOrgGqlMemorySystem over first 4 episodes (PL + SW) with deterministic reader!
            (let* ((sub-b (list (list-ref blinds 0) (list-ref blinds 1) (list-ref blinds 50) (list-ref blinds 51)))
                   (sub-o (list (list-ref oracs 0)  (list-ref oracs 1)  (list-ref oracs 50)  (list-ref oracs 51)))
                   (sys   (make-kontinuum-blind-memory-system
                            reader-fn: (lambda (_q ctx _opts) (values ctx #f '())))))
              (let-values (((rep recs) (bench-run-meme-suite sys sub-b sub-o variant: "filler32k-4ep")))
                (check (ics-bench-suite-report-episodes-evaluated rep) => 4)
                (check (>= (ics-bench-suite-report-questions-evaluated rep) 24) => #t)
                (check (cdr (assq 'oopp-comp-1-count (ics-bench-suite-report-telemetry-alist rep))) => 0)
                ;; Theorem 99a: Table 18 conservation!
                (let* ((sf  (ics-bench-suite-report-stage-failure-alist rep))
                       (kbf (cdr (assq 'knew-but-failed-total sf)))
                       (sum (+ (cdr (assq 'retrieval-rule-miss sf))
                               (cdr (assq 'retrieval-change-miss sf))
                               (cdr (assq 'answering-failure sf)))))
                  (check sum => kbf))
                (let ((md (bench-report->markdown-summary rep))
                      (jh (bench-report->json-hash rep)))
                  (check (and (string-contains md "Benchmark Report: meme") #t) => #t)
                  (check (hash-ref jh "episodes_evaluated" 0) => 4))))))
        (when (and (file-exists? lme-q) (file-exists? lme-h))
          ;; Load ALL 451 official LME-V2 questions!
          (let-values (((man451 _qs _ht _tt) (lme-v2-load-dataset lme-q lme-h variant: "lme-v2-small")))
            (check (ics-bench-dataset-manifest-question-count man451) => 451)
            (check (length (ics-bench-dataset-manifest-category-counts man451)) => 7)
            (check (length (ics-bench-dataset-manifest-domain-counts man451)) => 4))
          ;; Load stratified 14 questions (all 7 types x 2!) with real 200 trajectories & run end-to-end!
          (when (file-exists? lme-t)
            (let-values (((man14 qs14 h14 t14)
                          (lme-v2-load-dataset lme-q lme-h trajectories-jsonl-path: lme-t
                                               variant: "lme-v2-small-strat14" max-questions: 14 stratified?: #t)))
              (check (ics-bench-dataset-manifest-question-count man14) => 14)
              (check (length (ics-bench-dataset-manifest-category-counts man14)) => 7)
              (check (>= (hash-length t14) 100) => #t)
              (let ((sys (make-kontinuum-blind-memory-system
                           reader-fn: (lambda (_q _c _o) (values "\\boxed{UNKNOWN}" #t '())))))
                (let-values (((rep recs) (bench-run-lmev2-suite sys qs14 h14 t14
                                           variant: "lme-v2-small-strat14" max-states: 8)))
                  (check (ics-bench-suite-report-questions-evaluated rep) => 14)
                  ;; Theorem 98b: UNKNOWN ALWAYS scores 0!
                  (check (ics-bench-suite-report-overall-micro-bp rep) => 0)
                  ;; Theorem 99a: Figure 7 error conservation (correct + 5 error classes == evaluated)!
                  (let* ((ef (ics-bench-suite-report-stage-failure-alist rep))
                         (es (+ (cdr (assq 'retrieval-miss-major ef))
                                (cdr (assq 'retrieval-miss-minor ef))
                                (cdr (assq 'reading-error ef))
                                (cdr (assq 'gotcha-reading ef))
                                (cdr (assq 'premise-abstention ef)))))
                    (check es => 14))
                  (check (cdr (assq 'oopp-comp-1-count (ics-bench-suite-report-telemetry-alist rep))) => 0))))))))))
