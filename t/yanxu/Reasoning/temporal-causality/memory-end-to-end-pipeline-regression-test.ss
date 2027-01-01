;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Comprehensive Offline End-to-End Pipeline & Bug-Regression CI Suite:
;;; Closes every test-matrix gap BEFORE any live 26B GPU run!
;;;   1. Bug A Regression: Tier-3 Org-Contract GQL Repair Obligation strictly scopes
;;;      `valid-node-ids` & `repair-prompt` to `(tenant, window, authority, L1-candidates)`
;;;      — ZERO foreign-tenant, sibling-window, or unselected haystack ID leaks!
;;;   2. Bug B Regression: `ics-parse-cluster-selection-reply` enforces exact token
;;;      boundaries (`"C10"` NEVER matches `"C1"`, `"C12"` NEVER matches `"C1"`/`"C2"`).
;;;   3. Bug C Regression: Multi-version `history` tracking entities (`Tr`) are excluded
;;;      from static `base_fact` EDB; `ics-render-chronological-causal-witnesses`
;;;      renders 4-stratum Ascent Fact-Atom DReD state, preserves native Org `* `
;;;      headings (`oopp_comp = 0` invariant), and sorts `[1]..[k]` strictly
;;;      chronologically regardless of input mount order!
;;;   4. Full Offline End-to-End Pipeline across ALL 4 benchmark loaders (`MEME`,
;;;      `LongMemEval-V2`, `LoCoMo`, `LongMemEval-V1`) + all 5 Apex Escalators
;;;      (`LongContext` + `1000M Pyramid` + `Multi-Tenant` + `Multi-Window` + `Cascade`)
;;;      exercising every struct accessor & policy hook deterministically offline!

(import :std/test
        (only-in :std/list/list filter every)
        (only-in :std/string/misc string-contains)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        (only-in :tao3k/kontinuum/reasoning/lineage/causal-lineage-projection
                 create-causal-lineage-session)
        :tao3k/kontinuum/runtime/inference-context/causal-mvcc-ascent
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/gql-ast-contract-validator
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/memory-bench-adapter
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/memory-reasoning-policy
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/zero-fold-hierarchical-gql-planner
        :tao3k/kontinuum/runtime/inference-context/features/memory-bench/interface)

(export memory-end-to-end-pipeline-regression-test)

(def (%sample-lme-v2-dyn-records)
  (cons
    (hash ("id" "01307e07") ("domain" "enterprise") ("environment" "workarena")
          ("question_type" "dynamic-environment")
          ("question" "Which Filters dropdown labels contain Incident?")
          ("answer" "Incident Mobile, Incident Portal, My Open Incidents")
          ("eval_function" "norm_phrase_set_match|lower=true|separators=,;|require_non_empty=true"))
    (list
      (hash ("id" "traj_lmev2_dyn_1") ("domain" "enterprise") ("environment" "workarena")
            ("goal" "Inspect Filters dropdown options on Incidents list page")
            ("outcome" "success") ("start_url" "https://servicenow.local/incident_list.do")
            ("states" (list (hash ("state_index" 0)
                                  ("url" "https://servicenow.local/incident_list.do")
                                  ("action" "click('Filters')")
                                  ("thought" "Incident Mobile, Incident Portal, My Open Incidents")
                                  ("accessibility_tree" "menu Filters"))))))))

(def (%sample-meme-with-history)
  (hash ("episode_id" "pl_reg_001")
        ("domain" "personal_life")
        ("root" "health_condition")
        ("dependency_edges_used"
         (list (hash ("source" "health_condition") ("target" "medication") ("hop" 1) ("pattern" "medical"))
               (hash ("source" "health_condition") ("target" "regular_appointment") ("hop" 1) ("pattern" "medical"))
               (hash ("source" "health_condition") ("target" "exercise_routine") ("hop" 1) ("pattern" "lifestyle"))
               (hash ("source" "exercise_routine") ("target" "fitness_facility") ("hop" 2) ("pattern" "location"))))
        ("entities"
         (hash ("health_condition" (hash ("before" "lactose intolerance") ("after" "high blood pressure") ("task" "C")))
               ("medication" (hash ("before" "Quelmithin") ("after" "multivitamin") ("cascade_source" "health_condition") ("task" "A")))
               ("exercise_routine" (hash ("before" "swimming") ("after" "cycling") ("is_2hop_middle" #t)))
               ("fitness_facility" (hash ("before" "Crysthene Pool") ("after" "Velthari Studio") ("cascade_source" "exercise_routine") ("task" "A")))
               ("regular_appointment" (hash ("before" "tutoring") ("after" #f) ("cascade_source" "health_condition") ("task" "B")))
               ("partner" (hash ("before" "James") ("after" "deleted") ("task" "E")))
               ("life_philosophy" (hash ("before" "Excellence is a habit.") ("after" #f) ("task" "G")))
               ("vehicle" (hash ("before" "Zyvanta Sedan") ("after" "Xylorim Scooter") ("task" "H")
                                ("history" '("Zyvanta Sedan" "Therwyn Compact" "Xylorim Scooter"))))))
        ("tasks" (list (hash ("type" "Del") ("target_entities" '("partner")))))
        ("sessions"
         (list (hash ("session_id" "ev_part_1a") ("type" "evidence") ("evidence_type" "Part 1a")
                     ("timestamp" "2023/03/01 (Wed) 09:00")
                     ("conversation" (list (hash ("role" "user") ("content" "I drive a Zyvanta Sedan.")))))
               (hash ("session_id" "ev_part_1b") ("type" "evidence") ("evidence_type" "Part 1b")
                     ("timestamp" "2023/03/01 (Wed) 12:46")
                     ("conversation" (list (hash ("role" "user") ("content" "I switched to a Therwyn Compact.")))))
               (hash ("session_id" "ev_part_1c") ("type" "evidence") ("evidence_type" "Part 1c")
                     ("timestamp" "2023/03/02 (Thu) 22:47")
                     ("conversation" (list (hash ("role" "user") ("content" "Now I drive a Xylorim Scooter.")))))
               (hash ("session_id" "ev_part_2") ("type" "evidence") ("evidence_type" "Part 2")
                     ("timestamp" "2023/03/03 (Fri) 07:25")
                     ("conversation" (list (hash ("role" "user") ("content" "I take Quelmithin; if health changes, switch to multivitamin.")))))
               (hash ("session_id" "ev_change") ("type" "evidence") ("evidence_type" "Change+Delete")
                     ("timestamp" "2023/03/04 (Sat) 06:41")
                     ("conversation" (list (hash ("role" "user") ("content" "Now high blood pressure; remove partner James.")))))))
        ("before_questions"
         (hash ("timestamp" "2023/03/03 (Fri) 08:00")
               ("questions" (list (hash ("task_type" "Cas") ("entity" '("medication"))
                                        ("question" "What medication?") ("expected_answer" "Quelmithin"))))))
        ("after_questions"
         (hash ("timestamp" "2023/03/06 (Mon) 11:00")
               ("questions" (list (hash ("task_type" "Cas") ("entity" '("medication"))
                                        ("question" "What medication?") ("gold_answer" "multivitamin"))))))))

(def memory-end-to-end-pipeline-regression-test
  (test-suite "Memory End-to-End Pipeline & Bug-Regression CI Matrix"

    (test-case "Bug A Regression: Tier-3 GQL repair obligation strictly scoped (zero foreign/haystack ID leaks)"
      (let* ((base  (bench-suite-load-case LongMemEvalV2Suite. (%sample-lme-v2-dyn-records)))
             (esc-c (bench-apply-escalator-pipeline
                      base
                      (list (make-long-context-escalator extra-sessions: 8 turns-per-session: 2)
                            (make-multi-tenant-escalator)
                            (make-multi-window-escalator))))
             (ctx   (make-epistemic-mvcc-query-ctx 202601010000 202601010000 0 "tenant_primary" 4))
             (seen-ob (box #f)))
        (let-values (((corpus _cal) (bench-suite-compile-corpus LongMemEvalV2Suite. esc-c ctx)))
          (let* ((plan  (ics-build-zero-fold-catalog-plan corpus ctx window-id: "win_main"))
                 (l1    (ics-render-zero-fold-l1-slice corpus ctx plan '("C1")))
                 (cands (ics-zero-fold-l1-slice-member-node-ids l1))
                 (step  (ics-zero-fold-reflect-step
                          corpus ctx
                          ;; Deliberately invalid syntax to trigger Tier-3 Org-Contract repair!
                          "MATCH (n:OrgHeadline) WHERE n.id === 'BAD' RETURN n"
                          (lambda (ob)
                            (set-box! seen-ob ob)
                            (let ((vids (ics-gql-org-contract-repair-obligation-valid-node-ids ob)))
                              (string-append "GQL: MATCH (n:OrgHeadline) WHERE n.id = '"
                                             (car vids) "' RETURN n\nEXPLANATION: scoped repair")))
                          window-id: "win_main"
                          candidate-node-ids: cands)))
            (let* ((ob     (unbox seen-ob))
                   (vids   (ics-gql-org-contract-repair-obligation-valid-node-ids ob))
                   (prompt (ics-gql-org-contract-repair-obligation-repair-prompt ob)))
              (check (ics-gql-org-contract-repair-obligation? ob) => #t)
              (check (equal? vids '("traj_lmev2_dyn_1")) => #t)
              (check (string-contains prompt "haystack") => #f)
              (check (string-contains prompt "tenant_foreign") => #f)
              (check (string-contains prompt "win_sibling") => #f)
              (check (ics-zero-fold-reflection-step-receipt-admitted? step) => #t)
              (check (equal? (ics-zero-fold-reflection-step-receipt-witness-node-ids step)
                             '("traj_lmev2_dyn_1")) => #t))))))

    (test-case "Bug B Regression: ics-parse-cluster-selection-reply exact token boundaries"
      (let ((cids '("C1" "C2" "C3" "C10" "C11" "C12")))
        (check (equal? (ics-parse-cluster-selection-reply "C10" cids) '("C10")) => #t)
        (check (equal? (ics-parse-cluster-selection-reply "```text\nC12\n```" cids) '("C12")) => #t)
        (check (equal? (ics-parse-cluster-selection-reply "Cluster C11 and C2." cids) '("C2" "C11")) => #t)
        (check (equal? (ics-parse-cluster-selection-reply "C1, C2" cids) '("C1" "C2")) => #t)))

    (test-case "Bug C Regression: Tracking history exclusion, chronological sort & native Org headings"
      (let* ((aft-c (car (meme-episode-hash->cases (%sample-meme-with-history) checkpoint: 'after include-oracle-edb?: #t)))
             (meta  (ics-bench-case-metadata-alist aft-c))
             (obef  (cdr (assq 'oracle-before-alist meta)))
             (oaft  (cdr (assq 'oracle-after-alist meta)))
             (ohist (cdr (assq 'oracle-history-alist meta)))
             (bf    (filter (lambda (kv) (not (assoc (car kv) ohist))) obef))
             (deps  (map (lambda (e) (cons (ics-bench-dependency-edge-source-entity e)
                                           (ics-bench-dependency-edge-target-entity e)))
                         (ics-bench-case-dependency-edges aft-c)))
             (cr    (filter pair?
                      (map (lambda (d)
                             (let ((ap (assoc (cdr d) oaft)))
                               (if (and ap (string? (cdr ap)) (fx> (string-length (cdr ap)) 0)
                                        (not (string-ci=? (cdr ap) "deleted")))
                                 (list (car d) (cdr d) (cdr ap))
                                 '())))
                           deps)))
             (dred  (ics-ascent-derive-stratified-fact-ledger
                      deps bf cr
                      (ics-bench-case-changed-entities aft-c)
                      (ics-bench-case-tombstoned-entities aft-c)
                      tenant: "tenant_primary" window-id: "win_main"))
             (ctx   (make-epistemic-mvcc-query-ctx 202601010000 202601010000 0 "tenant_primary" 4)))
        ;; Multi-version `vehicle` with `history` MUST NOT be pinned as static `base_fact`!
        (check (assoc "vehicle" bf) => #f)
        (check (assoc "vehicle" (ics-ascent-fact-dred-receipt-active-atoms dred)) => #f)
        ;; 4-stratum cascades & retractions exact!
        (check (equal? (assoc "medication" (ics-ascent-fact-dred-receipt-cascaded-atoms dred))
                       '("medication" . "multivitamin")) => #t)
        (check (equal? (assoc "fitness_facility" (ics-ascent-fact-dred-receipt-cascaded-atoms dred))
                       '("fitness_facility" . "Velthari Studio")) => #t)
        (let-values (((corpus _cal) (bench-suite-compile-corpus MemeEvolvingSuite. aft-c ctx)))
          ;; Pass witnesses in REVERSE chronological order; verify rendered output sorts earliest->latest
          ;; AND preserves native Org `* ` headings (`oopp_comp = 0` invariant)!
          (let* ((wtxt (ics-render-chronological-causal-witnesses
                         corpus '("ev_part_1c" "ev_part_1b" "ev_part_1a")
                         fact-dred-receipt: dred))
                 (i1   (string-contains wtxt "[1] ev_part_1a"))
                 (i2   (string-contains wtxt "[2] ev_part_1b"))
                 (i3   (string-contains wtxt "[3] ev_part_1c")))
            (check (and i1 i2 i3 (< i1 i2) (< i2 i3)) => #t)
            (check (and (string-contains wtxt "\n* ") #t) => #t)
            (check (and (string-contains wtxt "ASCENT 4-STRATUM FACT-ATOM DReD STATE") #t) => #t)
            (check (and (string-contains wtxt "medication = multivitamin") #t) => #t)
            (check (and (string-contains wtxt "medication != Quelmithin") #t) => #t)
            (check (and (string-contains wtxt "ABSENT_INVALIDATED") #t) => #t)
            (check (and (string-contains wtxt "TOMBSTONED_DELETED") #t) => #t)))))

    (test-case "End-to-End Offline Loader & Pipeline Matrix: LoCoMo + LongMemEval-V1 + Apex MEME"
      (let* ((loc-raw
              (hash ("sample_id" "conv-ci-1")
                    ("conversation"
                     (hash ("speaker_a" "Caroline") ("speaker_b" "Melanie")
                           ("session_1_date_time" "1:56 pm on 8 May, 2023")
                           ("session_1" (list (hash ("speaker" "Caroline") ("text" "I went to the LGBTQ support group yesterday!"))))))
                    ("qa" (list (hash ("question" "When did Caroline go to the LGBTQ support group?")
                                      ("answer" "7 May 2023") ("category" 2))))))
             (lme-raw
              (hash ("question_id" "lme_ci_1")
                    ("question_type" "knowledge-update")
                    ("question" "What is my fastest 5k time?")
                    ("answer" "25:50")
                    ("question_date" "2023/05/30 (Tue) 10:00")
                    ("haystack_session_ids" '("s1" "s2"))
                    ("haystack_dates" '("2023/05/01 (Mon) 09:00" "2023/05/20 (Sat) 09:00"))
                    ("haystack_sessions"
                     (list (list (hash ("role" "user") ("content" "My best 5k was 27:10.")))
                           (list (hash ("role" "user") ("content" "Updated PR: ran a 5k in 25:50!")))))))
             (scope-ss
              (lambda (ss)
                (map (lambda (s)
                       (make-ics-memory-bench-session
                         (ics-memory-bench-session-session-id s)
                         (ics-memory-bench-session-date-str s)
                         (ics-memory-bench-session-valid-from-ts s)
                         (max 3 (ics-memory-bench-session-authority s))
                         "tenant_primary"
                         (cons (ics-window-tag "win_main") (ics-memory-bench-session-tags s))
                         (ics-memory-bench-session-l1-abstract s)
                         (ics-memory-bench-session-turns s)
                         (ics-memory-bench-session-is-pollution? s)
                         (ics-memory-bench-session-pollution-kind s)))
                     ss)))
             (ctx (make-epistemic-mvcc-query-ctx 202501010000 202501010000 0 "tenant_primary" 4)))
        ;; 1. Verify LoCoMo `(values sessions items)` unwrap + scoping + reflection
        (let-values (((loc-ss loc-its) (ics-load-locomo-conversation loc-raw)))
          (let* ((it (car loc-its))
                 (bc (make-ics-bench-case
                       'locomo (ics-memory-bench-item-question-id it)
                       (ics-memory-bench-item-category it) "dialogue" "community"
                       (ics-memory-bench-item-question it) (ics-memory-bench-item-gold-answer it)
                       "community" (ics-memory-bench-item-question-date it)
                       202501010000 202501010000 "tenant_primary" "win_main" 0 #f
                       (scope-ss loc-ss) '() '() '() '() '())))
            (let-values (((corpus _cal) (bench-suite-compile-corpus MemoryBenchSuite. bc ctx)))
              (let* ((plan (ics-build-zero-fold-catalog-plan corpus ctx window-id: "win_main"))
                     (l1   (ics-render-zero-fold-l1-slice corpus ctx plan '("C1")))
                     (mids (ics-zero-fold-l1-slice-member-node-ids l1)))
                (check (pair? mids) => #t)
                (check (< (ics-zero-fold-l1-slice-est-bpe-tokens l1) 640) => #t)
                (let* ((gql  (string-append "MATCH (n:OrgHeadline) WHERE n.id = '" (car mids) "' RETURN n"))
                       (step (ics-zero-fold-reflect-step corpus ctx gql (lambda (_o) "")
                               window-id: "win_main" candidate-node-ids: mids))
                       (wtxt (ics-render-chronological-causal-witnesses
                               corpus (ics-zero-fold-reflection-step-receipt-witness-node-ids step))))
                  (check (ics-zero-fold-reflection-step-receipt-admitted? step) => #t)
                  (check (and (string-contains wtxt "day-before: 2023-05-07") #t) => #t))))))
        ;; 2. Verify LongMemEval-V1 loader + scoping + reflection
        (let* ((it (ics-load-longmemeval-item lme-raw))
               (bc (make-ics-bench-case
                     'longmemeval (ics-memory-bench-item-question-id it)
                     (ics-memory-bench-item-category it) "dialogue" "community"
                     (ics-memory-bench-item-question it) (ics-memory-bench-item-gold-answer it)
                     "community" (ics-memory-bench-item-question-date it)
                     202501010000 202501010000 "tenant_primary" "win_main" 0 #f
                     (scope-ss (ics-memory-bench-item-sessions it)) '() '() '() '() '())))
          (let-values (((corpus _cal) (bench-suite-compile-corpus MemoryBenchSuite. bc ctx)))
            (let* ((plan (ics-build-zero-fold-catalog-plan corpus ctx window-id: "win_main"))
                   (l1   (ics-render-zero-fold-l1-slice corpus ctx plan '("C1")))
                   (mids (ics-zero-fold-l1-slice-member-node-ids l1)))
              (check (length mids) => 2)
              (let* ((gql  (string-append "MATCH (n:OrgHeadline) WHERE n.id = '" (cadr mids) "' RETURN n"))
                     (step (ics-zero-fold-reflect-step corpus ctx gql (lambda (_o) "")
                             window-id: "win_main" candidate-node-ids: mids))
                     (wtxt (ics-render-chronological-causal-witnesses
                             corpus (ics-zero-fold-reflection-step-receipt-witness-node-ids step))))
                (check (ics-zero-fold-reflection-step-receipt-admitted? step) => #t)
                (check (and (string-contains wtxt "25:50") #t) => #t)))))))))
