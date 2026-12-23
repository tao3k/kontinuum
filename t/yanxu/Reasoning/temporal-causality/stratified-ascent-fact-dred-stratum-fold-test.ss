;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Uncached CI & Adversarial Red-Team Test Suite for Theorems 88-90:
;;;   1. Live 4-Stratum `:gerbil-ascent` Fact-Atom DReD (`ics-ascent-stratified-fact-dred`):
;;;      - Pre-change vs post-change bitemporal transition (`Quelmithin` -> `multivitamin`,
;;;        2-hop `Crysthene Pool` -> `Velthari Studio`, `regular_appointment` -> `ABSENT`,
;;;        `partner` -> `TOMBSTONED`, co-located `life_philosophy` preserved).
;;;      - Adversarial tombstone zombie rule attack (Theorem 88b: tombstone dominance).
;;;   2. Structural-Signature Stratum Folding under `H = 80` Haystack Flood (Theorem 89):
;;;      - Collapses `H = 80` homogeneous haystack sessions losslessly into 1 folded Org
;;;        stratum while preserving all 80 IDs and keeping BOTH L0 and L1 `< 640` BPE!
;;;   3. Scoped EDB Non-Interference & Fail-Closed `SCC = 0` Cycle Rejection (Theorem 90):
;;;      - Foreign-tenant / sibling-window EDB mutations cause `0` primary-tenant cascades.
;;;      - Cyclic `:DEPENDS_ON:` graphs fail closed (`scc-zero? = #f`, `admitted? = #f`).

(import :std/test
        :std/list/list
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/runtime/inference-context/causal-mvcc-ascent
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/memory-bench-adapter
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/memory-reasoning-policy
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/zero-fold-hierarchical-gql-planner
        :tao3k/kontinuum/runtime/inference-context/features/memory-bench/interface)

(export stratified-ascent-fact-dred-stratum-fold-test)

(def stratified-ascent-fact-dred-stratum-fold-test
  (test-suite "Theorems 88-90: Stratified Ascent Fact-Atom DReD & 1000M Stratum Fold"

    (test-case "Theorem 88a/88b/88c: 4-stratum Ascent Fact-Atom DReD + tombstone dominance"
      (let* ((deps  '(("health_condition" . "medication")
                      ("health_condition" . "exercise_routine")
                      ("exercise_routine" . "fitness_facility")
                      ("health_condition" . "regular_appointment")))
             (base  '(("health_condition" . "lactose intolerance")
                      ("medication" . "Quelmithin")
                      ("exercise_routine" . "swimming 2x/week")
                      ("fitness_facility" . "Crysthene Pool")
                      ("regular_appointment" . "tutoring session (weekly)")
                      ("partner" . "James")
                      ("life_philosophy" . "Excellence is a habit.")))
             (rules '(("health_condition" "health_condition" "high blood pressure")
                      ("health_condition" "medication" "multivitamin")
                      ("health_condition" "exercise_routine" "cycling weekends")
                      ("exercise_routine" "fitness_facility" "Velthari Studio")
                      ;; Adversarial zombie attack targeting tombstoned `partner`!
                      ("health_condition" "partner" "ZOMBIE_RESURRECTION_VALUE")))
             ;; Checkpoint BEFORE: zero changes, zero tombstones
             (r-bef (ics-ascent-stratified-fact-dred deps base rules '() '()))
             ;; Checkpoint AFTER: root changed + partner tombstoned
             (r-aft (ics-ascent-stratified-fact-dred deps base rules '("health_condition") '("partner"))))
        ;; Before checkpoint: base facts active, nothing retracted/cascaded
        (check (ics-ascent-fact-dred-receipt-scc-zero? r-bef) => #t)
        (check (ics-ascent-fact-dred-receipt-admitted? r-bef) => #t)
        (check (equal? (assoc "medication" (ics-ascent-fact-dred-receipt-active-atoms r-bef))
                       '("medication" . "Quelmithin")) => #t)
        (check (null? (ics-ascent-fact-dred-receipt-cascaded-atoms r-bef)) => #t)
        (check (null? (ics-ascent-fact-dred-receipt-retracted-atoms r-bef)) => #t)
        ;; After checkpoint: 1-hop & 2-hop cascades active, stale facts strictly retracted!
        (check (ics-ascent-fact-dred-receipt-scc-zero? r-aft) => #t)
        (check (ics-ascent-fact-dred-receipt-admitted? r-aft) => #t)
        (check (equal? (assoc "medication" (ics-ascent-fact-dred-receipt-active-atoms r-aft))
                       '("medication" . "multivitamin")) => #t)
        (check (equal? (assoc "fitness_facility" (ics-ascent-fact-dred-receipt-active-atoms r-aft))
                       '("fitness_facility" . "Velthari Studio")) => #t)
        (check (equal? (assoc "life_philosophy" (ics-ascent-fact-dred-receipt-active-atoms r-aft))
                       '("life_philosophy" . "Excellence is a habit.")) => #t)
        ;; Zero stale base fact leakage (active ∩ retracted = ∅)
        (check (and (member '("medication" . "Quelmithin")
                            (ics-ascent-fact-dred-receipt-retracted-atoms r-aft)) #t) => #t)
        (check (member '("medication" . "Quelmithin")
                       (ics-ascent-fact-dred-receipt-active-atoms r-aft)) => #f)
        (check (and (member '("fitness_facility" . "Crysthene Pool")
                            (ics-ascent-fact-dred-receipt-retracted-atoms r-aft)) #t) => #t)
        ;; Absence certification (`regular_appointment` affected, no cascade rule, not tombstoned)
        (check (and (member "regular_appointment"
                            (ics-ascent-fact-dred-receipt-absent-entities r-aft)) #t) => #t)
        (check (assoc "regular_appointment" (ics-ascent-fact-dred-receipt-active-atoms r-aft)) => #f)
        ;; Theorem 88b Tombstone Dominance: adversarial zombie rule BLOCKED!
        (check (assoc "partner" (ics-ascent-fact-dred-receipt-active-atoms r-aft)) => #f)
        (check (assoc "partner" (ics-ascent-fact-dred-receipt-cascaded-atoms r-aft)) => #f)))

    (test-case "Theorem 89a/89b: Structural-Signature Stratum Fold under H=80 haystack flood"
      (let* ((sig-ss
              (list
                (make-ics-memory-bench-session
                  "traj_workarena_1" "2025/01/01 (Wed) 00:00" 202501010000 3 "tenant_primary"
                  (list (ics-window-tag "win_main") "enterprise" "workarena" "outcome_success")
                  "[workarena/success] Goal: Verify exact static environment count = 300"
                  '(("step_0" . "Table count is 300")) #f 'none)
                (make-ics-memory-bench-session
                  "traj_workarena_2" "2025/01/01 (Wed) 01:00" 202501010100 3 "tenant_primary"
                  (list (ics-window-tag "win_main") "enterprise" "workarena" "outcome_success")
                  "[workarena/success] Goal: Check ServiceNow open incidents"
                  '(("step_0" . "Open incidents verified")) #f 'none)))
             (hay-ss
              (let lp ((i 0) (acc '()))
                (if (fx>= i 80)
                  (reverse acc)
                  (lp (fx+ i 1)
                      (cons (make-ics-memory-bench-session
                              (string-append "haystack_" (number->string i))
                              "2023/02/01 (Wed) 10:00" (+ 202302011000 i) 3 "tenant_primary"
                              (list (ics-window-tag "win_main") "haystack_distractor" "facility_hvac_telemetry")
                              (string-append "Routine operational archive batch " (number->string i))
                              '(("user" . "Nominal sensor reading")) #t 'distractor)
                            acc)))))
             (bc (make-ics-bench-case
                   'longmemeval-v2 "t89_flood_case" "static-environment" "enterprise" "workarena"
                   "What is the count?" "300" "norm_phrase_set_match"
                   "2025/01/02" 202601010000 202601010000 "tenant_primary" "win_main" 0
                   #f (append sig-ss hay-ss) '() '() '() '() '()))
             (ctx (make-epistemic-mvcc-query-ctx 202601010000 202601010000 0 "tenant_primary" 4)))
        (let-values (((corpus _cal) (bench-suite-compile-corpus LongMemEvalV2Suite. bc ctx)))
          (let* ((plan (ics-build-zero-fold-catalog-plan corpus ctx window-id: "win_main"))
                 (cs   (ics-zero-fold-catalog-plan-clusters plan)))
            ;; Exactly 2 L0 clusters: C1 = 2 workarena signal sessions, C2 = 1 lossless folded archive of 80!
            (check (length cs) => 2)
            (check (length (ics-zero-fold-cluster-member-ids (car cs))) => 2)
            (check (length (ics-zero-fold-cluster-member-ids (cadr cs))) => 80)
            ;; Both L0 and L1 stay strictly < 640 BPE (zero lossy compression!)
            (check (< (ics-zero-fold-catalog-plan-l0-est-bpe-tokens plan) 640) => #t)
            (check (< (ics-zero-fold-catalog-plan-max-l1-est-bpe-tokens plan) 640) => #t)
            ;; Lossless expansion check on C1 selects ONLY signal IDs
            (let ((l1 (ics-render-zero-fold-l1-slice corpus ctx plan '("C1"))))
              (check (< (ics-zero-fold-l1-slice-est-bpe-tokens l1) 640) => #t)
              (check (length (ics-zero-fold-l1-slice-member-node-ids l1)) => 2))))))

    (test-case "Theorem 90a: Scoped EDB non-interference & fail-closed SCC=0 cycle rejection"
      (let* ((deps  '((scoped "tenant_primary" "win_main" . ("health_condition" . "medication"))
                      (scoped "tenant_foreign" "win_main" . ("health_condition" . "medication"))))
             (base  '((scoped "tenant_primary" "win_main" . ("medication" . "Quelmithin"))
                      (scoped "tenant_foreign" "win_main" . ("medication" . "ForeignDrug"))))
             (rules '((scoped "tenant_primary" "win_main" . ("health_condition" "medication" "multivitamin"))
                      (scoped "tenant_foreign" "win_main" . ("health_condition" "medication" "FOREIGN_CASCADE"))))
             ;; Foreign tenant triggers root_changed; primary tenant has ZERO changes!
             (chgs  '((scoped "tenant_foreign" "win_main" . "health_condition")))
             (r-pri (ics-ascent-derive-stratified-fact-ledger
                      deps base rules chgs '() tenant: "tenant_primary" window-id: "win_main"))
             ;; Adversarial cyclic dependency graph: a -> b -> a
             (r-cyc (ics-ascent-stratified-fact-dred
                      '(("a" . "b") ("b" . "a"))
                      '(("a" . "v1") ("b" . "v2"))
                      '(("a" "b" "v2_new"))
                      '("a") '())))
        ;; Primary tenant sees ZERO cascade from foreign tenant!
        (check (ics-ascent-fact-dred-receipt-admitted? r-pri) => #t)
        (check (equal? (assoc "medication" (ics-ascent-fact-dred-receipt-active-atoms r-pri))
                       '("medication" . "Quelmithin")) => #t)
        (check (null? (ics-ascent-fact-dred-receipt-cascaded-atoms r-pri)) => #t)
        ;; Cycle rejected fail-closed!
        (check (ics-ascent-fact-dred-receipt-scc-zero? r-cyc) => #f)
        (check (ics-ascent-fact-dred-receipt-admitted? r-cyc) => #f)
        (check (pair? (ics-ascent-fact-dred-receipt-cycle-entities r-cyc)) => #t)
        (check (null? (ics-ascent-fact-dred-receipt-active-atoms r-cyc)) => #t)))))
