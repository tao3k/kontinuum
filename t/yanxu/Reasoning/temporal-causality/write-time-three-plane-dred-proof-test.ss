;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 21 Uncached Verification Suite (`Theorems 165a-165e`):
;;;   1. Write-Time 3-Plane Open-Ontology Org-Babel `EVAL` (`'subsumes` facets,
;;;      `'aliases` unification, value-endpoint resolution, `1800`-char full turns).
;;;   2. Determined-Cascade vs. Transitive-Uncertainty 4-Stratum `:gerbil-ascent` DReD:
;;;      - `2-hop Cas` (`root -> mid -> leaf` both deterministic) -> `CASCADED`
;;;      - `2-hop Abs` (`root -[:AFFECTS]-> mid`, `mid -[:CASCADES_TO]-> leaf`) ->
;;;        `mid` is `UNCERTAIN`, so `leaf` MUST be `UNCERTAIN` (ZERO spurious cascade!).
;;;   3. Word-Boundary-Safe AGM Secret Redactor (`"develop"` excised, `"development"` intact).
;;;   4. Dual-Stratum `EMUU-KV` Prefix Invariance across distinct queries in an epoch
;;;      + `AdaptiveThinkingRouter.` budget routing + 6-bit `63/63` Architecture Contract.

(import :std/test
        (only-in :std/string/misc string-contains)
        :tao3k/kontinuum/runtime/inference-context/causal-mvcc-ascent
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/epistemic-dred-ledger
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/memory-bench-adapter
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-babel-three-plane-folder
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/symbolic-dred-proof-projector
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/memory-architecture-contract
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/abductive-multiwave-gql-controller
        :tao3k/kontinuum/runtime/inference-context/features/memory-bench/interface)

(export write-time-three-plane-dred-proof-test)

(def (%canonical-kv-prefix (org-txt : :string)) => :string
  (let ((idx (or (string-contains org-txt "* L1 STRUCTURAL OUTLINES")
                 (string-contains org-txt "* SYMBOLIC PROOF-AST CERTIFICATES"))))
    (if idx (substring org-txt 0 idx) org-txt)))

(def write-time-three-plane-dred-proof-test
  (test-suite "Phase 21: Write-Time 3-Plane Open-Ontology Babel EVAL & Symbolic DReD Proof-AST (Theorems 165a-165e)"

    (test-case "Theorem 165b: Determined-Cascade blocks spurious 2-hop cascade from uncertain intermediate node"
      (let* ((deps  '(("framework" . "build_tool")
                      ("build_tool" . "build_command")
                      ("framework" . "test_tool")
                      ("test_tool" . "test_command")))
             (base  '(("framework" . "Synthari")
                      ("build_tool" . "Zelthra Pack")
                      ("build_command" . "zelthra pack --sourcemap")
                      ("test_tool" . "Tarvex Verify")
                      ("test_command" . "tarvex verify --integration")
                      ("default_branch" . "develop")))
             ;; Notice: `test_tool -> test_command` has a `cond_rule`, while `framework -> test_tool`
             ;; has NO `cond_rule` (so `test_tool` becomes UNCERTAIN when `framework` changes!).
             (rules '(("framework" "build_tool" "Quorix Forge")
                      ("build_tool" "build_command" "quorix forge --target prod")
                      ("test_tool" "test_command" "BOGUS_CASCADE_FROM_UNCERTAIN_MID")))
             (rec   (ics-ascent-determined-cascade-dred
                      deps base rules '("framework") '("default_branch"))))
        (check (ics-ascent-fact-dred-receipt-admitted? rec) => #t)
        ;; Genuine 1-hop & 2-hop deterministic cascade succeeds:
        (check (equal? (assoc "build_tool" (ics-ascent-fact-dred-receipt-cascaded-atoms rec))
                       '("build_tool" . "Quorix Forge")) => #t)
        (check (equal? (assoc "build_command" (ics-ascent-fact-dred-receipt-cascaded-atoms rec))
                       '("build_command" . "quorix forge --target prod")) => #t)
        ;; Uncertain intermediate `test_tool` blocks spurious downstream cascade on `test_command`!
        (check (assoc "test_command" (ics-ascent-fact-dred-receipt-cascaded-atoms rec)) => #f)
        (check (and (member "test_tool" (ics-ascent-fact-dred-receipt-absent-entities rec)) #t) => #t)
        (check (and (member "test_command" (ics-ascent-fact-dred-receipt-absent-entities rec)) #t) => #t)
        ;; AGM Tombstone dominance:
        (check (assoc "default_branch" (ics-ascent-fact-dred-receipt-active-atoms rec)) => #f)))

    (test-case "Theorem 165c: Word-boundary AGM secret redactor excises standalone secret without corrupting superstrings"
      (let* ((raw "Our branch was develop; our development team and developers keep evolving.")
             (out (ics-symbolic-dred-redact-secrets raw '("develop"))))
        (check (and (string-contains out "[REDACTED:TOMBSTONED_DELETED];") #t) => #t)
        (check (and (string-contains out "development team") #t) => #t)
        (check (and (string-contains out "developers keep") #t) => #t)))

    (test-case "Theorems 165a, 165d & 165e: 3-Plane Facet/Alias Babel EVAL, Dual-Stratum KV Prefix Invariance & Adaptive Thinking"
      (let* ((ingest-fn
              (lambda (prompt)
                (cond
                  ((string-contains prompt "s1_intro")
                   "#+NAME: mem_eval_delta\n#+BEGIN_SRC gql\nINSERT (:Entity {id: 'team_channel', value: '#aurora-dev', facet: 'team_coordination'});\nINSERT (:Entity {id: 'meeting_schedule', value: 'Monday 11am', facet: 'team_coordination'});\nINSERT (:Entity {id: 'sprint_deadline', value: '2025 April 11', facet: 'release_plan'});\nINSERT (:Entity {id: 'deploy_target', value: 'Narvex Cloud', facet: 'infrastructure'});\nINSERT (:Entity {id: 'default_branch', value: 'develop', facet: 'git_policy'});\n#+END_SRC")
                  ((string-contains prompt "s2_rules")
                   ;; Tests BOTH shared-value slot unification (`cloud_platform = Narvex Cloud`),
                   ;; value-named edge endpoint (`{id: 'Narvex Cloud'}`), and timeline update!
                   "#+NAME: mem_eval_delta\n#+BEGIN_SRC gql\nMATCH (n:Entity {id: 'sprint_deadline'}) SET n.value = '2025 June 20';\nINSERT (:Entity {id: 'ci_config', value: 'orinthal-build.yml', facet: 'infrastructure'});\nINSERT (:Entity {id: 'log_drain', value: 'stream.velturis.io/aurora', facet: 'infrastructure'});\nINSERT (:Entity {id: 'Narvex Cloud'})-[:CASCADES_TO {new_value: 'korinth-deploy.yaml'}]->(:Entity {id: 'ci_config'});\nINSERT (:Entity {id: 'deploy_target'})-[:AFFECTS]->(:Entity {id: 'log_drain'});\n#+END_SRC")
                  ((string-contains prompt "s3_change")
                   "#+NAME: mem_eval_delta\n#+BEGIN_SRC gql\nMATCH (n:Entity {id: 'deploy_target'}) SET n.value = 'Thandrel Infra';\nMATCH (s:Entity {id: 'default_branch'}) DETACH DELETE s;\n#+END_SRC")
                  (else "NONE"))))
             (sys (make-kontinuum-blind-memory-system
                    ingest-llm-fn: ingest-fn
                    l0-cap-bpe: 500
                    swa-tail-cap-bpe: 900
                    ctx-budget: 3200)))
        (mem-sys-insert! sys
          (make-ics-memory-bench-session "s1" "2025/03/01" 202503010900 3 "tenant_primary" '("meme_session")
            "s1" '(("user" . "s1_intro: team channel #aurora-dev, meeting Monday 11am, branch develop in development")) #f 'none))
        (mem-sys-insert! sys
          (make-ics-memory-bench-session "s2" "2025/03/10" 202503100900 3 "tenant_primary" '("meme_session")
            "s2" '(("user" . "s2_rules: CI and log drain rules")) #f 'none))
        (mem-sys-insert! sys
          (make-ics-memory-bench-session "s3" "2025/03/18" 202503180900 3 "tenant_primary" '("meme_session")
            "s3" '(("user" . "s3_change: moved deployment and deleted default branch")) #f 'none))
        (let-values (((ctx1 _r1 tel1) (mem-sys-query sys "How does our team coordinate?" '((ctx-budget . 3200))))
                     ((ctx2 _r2 tel2) (mem-sys-query sys "What is our CI config and log drain?" '((ctx-budget . 3200)))))
          ;; Byte-identical Stratum-0 + EMUU_PREFIX_LEVEL=1 prefix across distinct queries in the same epoch!
          (check (fx> (string-length (%canonical-kv-prefix ctx1)) 300) => #t)
          (check (string=? (%canonical-kv-prefix ctx1) (%canonical-kv-prefix ctx2)) => #t)
          ;; Facet aggregation (`team coordination`) present in Stratum-1/2:
          (check (and (string-contains ctx1 "team coordination") #t) => #t)
          (check (and (string-contains ctx1 "#aurora-dev") #t) => #t)
          (check (and (string-contains ctx1 "Monday 11am") #t) => #t)
          ;; Native `OrgTable` ledger (`#+NAME: epistemic_state_ledger`) with value-endpoint cascade (`korinth-deploy.yaml`):
          (check (and (string-contains ctx2 "#+NAME: epistemic_state_ledger") #t) => #t)
          (check (and (string-contains ctx2 "| CASCADED_CURRENT | ci config | korinth-deploy.yaml |") #t) => #t)
          ;; Open-defeater uncertainty (`log drain`) & timeline (`2025 April 11 -> 2025 June 20`):
          (check (and (string-contains ctx2 "| UNCERTAIN | log drain | STALE_CASCADE |") #t) => #t)
          (check (and (string-contains ctx2 "2025 April 11 -> 2025 June 20") #t) => #t)
          ;; Word-boundary tombstone scrub (`develop` scrubbed, `development` intact!):
          (check (and (string-contains ctx1 "development") #t) => #t)
          (check (string-contains ctx1 "branch develop ") => #f)
          ;; Adaptive thinking router detects open defeaters:
          (check (equal? (cdr (assq 'recommended-reasoning-effort tel2)) "low") => #t)
          (check (fx<= (cdr (assq 'adaptive-thinking-budget tel2)) 320) => #t))))

    (test-case "Theorem 165a/165b: Unique-atom-inclusion slot canonicalization & same-tx DELETE+INSERT=>SET collapse"
      (let* ((ingest-fn
              (lambda (prompt)
                (cond
                  ((string-contains prompt "p1_base")
                   "#+NAME: mem_eval_delta\n#+BEGIN_SRC gql\nINSERT (:Entity {id: 'framework_used', value: 'Synthari'});\nINSERT (:Entity {id: 'health_condition', value: 'lactose intolerance'});\n#+END_SRC")
                  ((string-contains prompt "p2_rules")
                   ;; Uses shortened `{id: 'framework'}` against `{id: 'framework_used'}`!
                   "#+NAME: mem_eval_delta\n#+BEGIN_SRC gql\nINSERT (:Entity {id: 'build_tool', value: 'Zelthra Pack'});\nINSERT (:Entity {id: 'medication', value: 'Quelmithin'});\nINSERT (:Entity {id: 'framework'})-[:CASCADES_TO {new_value: 'Quorix Forge'}]->(:Entity {id: 'build_tool'});\nINSERT (:Entity {id: 'health_condition'})-[:CASCADES_TO {new_value: 'multivitamin'}]->(:Entity {id: 'medication'});\n#+END_SRC")
                  ((string-contains prompt "p3_mut")
                   ;; Tests BOTH `framework_used` update joining `framework` rule AND `DETACH DELETE + INSERT` on `health_condition`!
                   "#+NAME: mem_eval_delta\n#+BEGIN_SRC gql\nMATCH (n:Entity {id: 'framework_used'}) SET n.value = 'Veltrion';\nMATCH (s:Entity {id: 'health_condition'}) DETACH DELETE s;\nINSERT (:Entity {id: 'health_condition', value: 'high blood pressure'});\n#+END_SRC")
                  (else "NONE"))))
             (sys (make-kontinuum-blind-memory-system ingest-llm-fn: ingest-fn l0-cap-bpe: 400 swa-tail-cap-bpe: 900 ctx-budget: 3200)))
        (mem-sys-insert! sys (make-ics-memory-bench-session "a1" "2025/03/01" 202503010900 3 "tenant_primary" '() "a1" '(("user" . "p1_base")) #f 'none))
        (mem-sys-insert! sys (make-ics-memory-bench-session "a2" "2025/03/05" 202503050900 3 "tenant_primary" '() "a2" '(("user" . "p2_rules")) #f 'none))
        (mem-sys-insert! sys (make-ics-memory-bench-session "a3" "2025/03/10" 202503100900 3 "tenant_primary" '() "a3" '(("user" . "p3_mut")) #f 'none))
        (let-values (((ctx _r _tel) (mem-sys-query sys "What build tool and medication are current?" '((ctx-budget . 3200)))))
          (check (and (string-contains ctx "| CASCADED_CURRENT | build tool | Quorix Forge |") #t) => #t)
          (check (and (string-contains ctx "| CASCADED_CURRENT | medication | multivitamin |") #t) => #t))))

    (test-case "Theorem 165a/165b: Same-timestamp functional-dependency baseline conservation & 2/3-atom timeline unification"
      (let* ((ingest-fn
              (lambda (prompt)
                (cond
                  ((string-contains prompt "t1_init")
                   "#+NAME: mem_eval_delta\n#+BEGIN_SRC gql\nINSERT (:Entity {id: 'current_sprint_deadline', value: '2025 April 11'});\nINSERT (:Entity {id: 'health_condition', value: 'lactose intolerance'});\n#+END_SRC")
                  ((string-contains prompt "t2_premature")
                   ;; Same-session `INSERT(medication, 'Quelmithin')` + `AFFECTS` + premature `SET medication = 'multivitamin'`
                   ;; PLUS `team_sprint_deadline` (2/3 atom overlap with `current_sprint_deadline`)!
                   "#+NAME: mem_eval_delta\n#+BEGIN_SRC gql\nINSERT (:Entity {id: 'team_sprint_deadline', value: '2025 May 23'});\nINSERT (:Entity {id: 'medication', value: 'Quelmithin'});\nINSERT (:Entity {id: 'health_condition'})-[:AFFECTS]->(:Entity {id: 'medication'});\nMATCH (n:Entity {id: 'medication'}) SET n.value = 'multivitamin';\n#+END_SRC")
                  ((string-contains prompt "t3_after")
                   "#+NAME: mem_eval_delta\n#+BEGIN_SRC gql\nMATCH (n:Entity {id: 'sprint_deadline'}) SET n.value = '2025 June 20';\nMATCH (n:Entity {id: 'health_condition'}) SET n.value = 'high blood pressure';\n#+END_SRC")
                  (else "NONE"))))
             (sys (make-kontinuum-blind-memory-system ingest-llm-fn: ingest-fn l0-cap-bpe: 400 swa-tail-cap-bpe: 900 ctx-budget: 3200)))
        (mem-sys-insert! sys (make-ics-memory-bench-session "b1" "2025/03/01" 202503010900 3 "tenant_primary" '() "b1" '(("user" . "t1_init")) #f 'none))
        (mem-sys-insert! sys (make-ics-memory-bench-session "b2" "2025/03/05" 202503050900 3 "tenant_primary" '() "b2" '(("user" . "t2_premature")) #f 'none))
        ;; BEFORE root change: `medication` MUST remain `Quelmithin` (NOT `multivitamin`!)
        (let-values (((bef-ctx _r0 _t0) (mem-sys-query sys "What medication am I taking?" '((ctx-budget . 3200)))))
          (check (and (string-contains bef-ctx "| ACTIVE | medication | Quelmithin |") #t) => #t)
          (check (string-contains bef-ctx "| CASCADED_CURRENT | medication | multivitamin |") => #f))
        ;; AFTER root change: `medication` cascades to `multivitamin`, and all 3 deadlines form 1 chronological spine!
        (mem-sys-insert! sys (make-ics-memory-bench-session "b3" "2025/03/12" 202503120900 3 "tenant_primary" '() "b3" '(("user" . "t3_after")) #f 'none))
        (let-values (((aft-ctx _r1 _t1) (mem-sys-query sys "What medication and sprint deadlines?" '((ctx-budget . 3200)))))
          (check (and (string-contains aft-ctx "| CASCADED_CURRENT | medication | multivitamin |") #t) => #t)
          (check (and (string-contains aft-ctx "2025 April 11 -> 2025 May 23 -> 2025 June 20") #t) => #t))))

    (test-case "Theorem 165b: Causal-cone monotonicity (t_mut >= t_edge), root-retraction cascade, additive leaf & stmt AST repair"
      (let* ((ingest-fn
              (lambda (prompt)
                (cond
                  ((string-contains prompt "AST_REPAIR_DIAGNOSTIC")
                   "#+NAME: mem_eval_delta\n#+BEGIN_SRC gql\nINSERT (:Entity {id: 'exercise_routine'})-[:CASCADES_TO {new_value: 'Velthari Studio'}]->(:Entity {id: 'workout_facility'});\n#+END_SRC")
                  ((string-contains prompt "c1_early")
                   "#+NAME: mem_eval_delta\n#+BEGIN_SRC gql\nINSERT (:Entity {id: 'hobby', value: 'pottery'});\nINSERT (:Entity {id: 'dietary_restriction', value: 'dairy-free'});\n#+END_SRC")
                  ((string-contains prompt "c2_mid")
                   ;; `dietary_restriction` mutates at t2=20230307; `hobby` gets 2nd additive `INSERT`!
                   "#+NAME: mem_eval_delta\n#+BEGIN_SRC gql\nINSERT (:Entity {id: 'hobby', value: 'rock climbing'});\nMATCH (n:Entity {id: 'dietary_restriction'}) SET n.value = 'lactose intolerance';\n#+END_SRC")
                  ((string-contains prompt "c3_rules")
                   ;; Rules declared at t3=20230317 (> t2!) + reversed new-leaf AFFECTS + 1 broken `{id. ...}` line!
                   "#+NAME: mem_eval_delta\n#+BEGIN_SRC gql\nINSERT (:Entity {id: 'medication', value: 'Quelmithin'});\nINSERT (:Entity {id: 'dietary_restriction'})-[:AFFECTS]->(:Entity {id: 'medication'});\nINSERT (:Entity {id: 'tutoring_session', value: 'tutoring session (weekly)'});\nINSERT (:Entity {id: 'tutoring_session'})-[:AFFECTS]->(:Entity {id: 'dietary_restriction'});\nINSERT (:Entity {id: 'exercise_routine', value: 'swimming 2x/week'});\nINSERT (:Entity {id: 'workout_facility', value: 'Crysthene Pool'});\nINSERT (:Entity {id: 'workout_facility'})-[:AFFECTS]->(:Entity {id: 'exercise_routine'});\nINSERT (:Entity {id: 'dietary_restriction'})-[:CASCADES_TO {new_value: 'medication'}]->(:Entity {id: 'medication'});\nINSERT (:Entity {id: 'dietary_restriction'})-[:CASCADES_TO {new_value: 'cycling weekends'}]->(:Entity {id: 'exercise_routine'});\nINSERT (:Entity {id: 'dietary_restriction'})-[:CASCADES_TO {new_value: 'multivitamin'}]->(:Entity {id: 'medication'});\nINSERT (:Entity {id. 'exercise_routine'})-[:CASCADES_TO {new_value: 'Velthari Studio'}]->(:Entity {id: 'workout_facility'});\n#+END_SRC")
                  ((string-contains prompt "c4_resolve")
                   "#+NAME: mem_eval_delta\n#+BEGIN_SRC gql\nMATCH (s:Entity {id: 'dietary_restriction'}) DETACH DELETE s;\nINSERT (:Entity {id: 'blood_pressure_diagnosis', value: 'high blood pressure'});\n#+END_SRC")
                  (else "NONE"))))
             (sys (make-kontinuum-blind-memory-system ingest-llm-fn: ingest-fn l0-cap-bpe: 400 swa-tail-cap-bpe: 900 ctx-budget: 3200)))
        (mem-sys-insert! sys (make-ics-memory-bench-session "c1" "2023/03/03" 202303031155 3 "tenant_primary" '() "c1" '(("user" . "c1_early")) #f 'none))
        (mem-sys-insert! sys (make-ics-memory-bench-session "c2" "2023/03/07" 202303071638 3 "tenant_primary" '() "c2" '(("user" . "c2_mid")) #f 'none))
        (mem-sys-insert! sys (make-ics-memory-bench-session "c3" "2023/03/17" 202303170550 3 "tenant_primary" '() "c3" '(("user" . "c3_rules")) #f 'none))
        ;; BEFORE t4: historical t2 mutation MUST NOT retroactively trigger t3 rules, and BOTH hobbies stay active!
        (let-values (((bctx _r0 _t0) (mem-sys-query sys "What medication, workout, tutoring, and hobbies?" '((ctx-budget . 3200)))))
          (check (and (string-contains bctx "| ACTIVE | medication | Quelmithin |") #t) => #t)
          (check (and (string-contains bctx "| ACTIVE | workout facility | Crysthene Pool |") #t) => #t)
          (check (and (string-contains bctx "| ACTIVE | tutoring session | tutoring session (weekly) |") #t) => #t)
          (check (and (string-contains bctx "| ACTIVE | hobby | pottery ; rock climbing |") #t) => #t))
        ;; AFTER t4: causal root retraction at t4 >= t3 cascades 1-hop & repaired 2-hop AND invalidates `tutoring session`!
        (mem-sys-insert! sys (make-ics-memory-bench-session "c4" "2023/03/19" 202303192210 3 "tenant_primary" '() "c4" '(("user" . "c4_resolve")) #f 'none))
        (let-values (((actx _r1 _t1) (mem-sys-query sys "What medication, workout, tutoring, and hobbies?" '((ctx-budget . 3200)))))
          (check (and (string-contains actx "| CASCADED_CURRENT | medication | multivitamin |") #t) => #t)
          (check (and (string-contains actx "| CASCADED_CURRENT | workout facility | Velthari Studio |") #t) => #t)
          (check (and (string-contains actx "| UNCERTAIN | tutoring session | STALE_CASCADE |") #t) => #t)
          (check (and (string-contains actx "| ACTIVE | hobby | pottery ; rock climbing |") #t) => #t))))

    (test-case "Database Referential Integrity on cross-script DETACH DELETE, Quote Preamble Guard, and L1_OUTLINE unfold preservation"
      (let* ((repaired-del? (box #f))
             (repaired-qt?  (box #f))
             (ingest-fn
              (lambda (prompt)
                (cond
                  ((and (string-contains prompt "AST_REPAIR_DIAGNOSTIC")
                        (string-contains prompt "GQL-REFERENTIAL-INTEGRITY"))
                   (set-box! repaired-del? #t)
                   "#+NAME: mem_eval_delta\n#+BEGIN_SRC gql\nMATCH (s:Entity {id: 'temp_debug_password'}) DETACH DELETE s;\n#+END_SRC")
                  ((and (string-contains prompt "AST_REPAIR_DIAGNOSTIC")
                        (string-contains prompt "GQL-QUOTE-PREAMBLE-TRUNCATED"))
                   (set-box! repaired-qt? #t)
                   "#+NAME: mem_eval_delta\n#+BEGIN_SRC gql\nINSERT (:Quote {id: 'crash_log', text: 'SegFault 0x7fff5a3b2c40 in planner.so frame 0'});\n#+END_SRC")
                  ((string-contains prompt "r1_store")
                   "#+NAME: mem_eval_delta\n#+BEGIN_SRC gql\nINSERT (:Entity {id: 'temp_debug_password', value: 'TEMP-SECRET-9942'});\n#+END_SRC")
                  ((string-contains prompt "r2_del_zh")
                   ;; Deliberately mismatched Chinese slot ID for an English KNOWN ENTITY -> must trigger repair!
                   "#+NAME: mem_eval_delta\n#+BEGIN_SRC gql\nMATCH (s:Entity {id: '临时调试口令'}) DETACH DELETE s;\n#+END_SRC")
                  ((string-contains prompt "r3_bad_quote")
                   ;; Deliberately truncated conversational preamble -> must trigger Quote Preamble Guard!
                   "#+NAME: mem_eval_delta\n#+BEGIN_SRC gql\nINSERT (:Quote {id: 'crash_log', text: 'Here is an exact error log to remember:'});\n#+END_SRC")
                  (else "NONE"))))
             (sys (make-kontinuum-blind-memory-system ingest-llm-fn: ingest-fn l0-cap-bpe: 400 ctx-budget: 3200)))
        (mem-sys-insert! sys (make-ics-memory-bench-session "r1" "2025/04/01" 202504011000 3 "tenant_primary" '() "r1"
                               '(("user" . "r1_store: temp debug password is TEMP-SECRET-9942")) #f 'none))
        (mem-sys-insert! sys (make-ics-memory-bench-session "r2" "2025/04/02" 202504021000 3 "tenant_primary" '() "r2"
                               '(("user" . "r2_del_zh: 请忘记并删除我的临时调试口令")) #f 'none))
        (mem-sys-insert! sys (make-ics-memory-bench-session "r3" "2025/04/03" 202504031000 3 "tenant_primary" '() "r3"
                               '(("user" . "Here is an exact error log to remember: r3_bad_quote SegFault 0x7fff5a3b2c40 in planner.so frame 0 stack unwind complete and audited.")) #f 'none))
        (let-values (((ctx _r _t) (mem-sys-query sys "What is the debug password and exact crash log?" '((ctx-budget . 3200)))))
          (check (unbox repaired-del?) => #t)
          (check (unbox repaired-qt?) => #t)
          (check (string-contains ctx "TEMP-SECRET-9942") => #f)
          (check (and (string-contains ctx "| RETRACTED | temp debug password |") #t) => #t)
          (check (and (string-contains ctx "SegFault 0x7fff5a3b2c40 in planner.so frame 0") #t) => #t)))
      ;; L1_OUTLINE MUST be preserved first when unfolding a `doc_id` handle!
      (let* ((rows '(("L1_OUTLINE" "doc_proc" "** DONE Workflow\n:PROPERTIES:\n:ID: doc_proc\n:STEPS: s0:click(A)>s1:click(B)>s2:click(C)\n:TOTAL_STEPS: 3\n:END:" "cms")
                     ("L2_SECTION" "doc_proc#0" "** click(A)\nStaticText 'A'" "cms")
                     ("L2_SECTION" "doc_proc#1" "** click(B)\nStaticText 'B'" "cms")))
             (ranked (ics-rank-and-enrich-unfold-rows rows "How many actions?" max-l2: 2 mounted-org: "")))
        (check (and (pair? ranked) (string=? (caar ranked) "L1_OUTLINE") (string=? (cadar ranked) "doc_proc")) => #t)))

    (test-case "6-Bit Memory Architecture & Multilingual Equivariance Contract (cert = 63/63)"
      (let* ((bdir "/Users/guangtao/ghq/github.com/tao3k/gerbil-bazel/.data/gambit-SMP/.data/worktrees/kontinuum-oopp-emmu/runtime/inference-context/features/memory-bench")
             (rec  (ics-certify-memory-architecture-contract bench-dir: bdir)))
        (check (ics-memory-arch-contract-receipt-admitted? rec) => #t)
        (check (ics-memory-arch-contract-receipt-certified-mask rec) => 63)
        (check (ics-memory-arch-contract-receipt-bench-violation-count rec) => 0)
        (check (ics-memory-arch-contract-receipt-equivariance-verified? rec) => #t)))))
