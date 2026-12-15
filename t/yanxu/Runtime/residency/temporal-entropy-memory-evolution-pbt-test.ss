;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hermetic PBT for Constitutional Law 11:
;;;   Built-In Org-Mode Agenda Standards (`SCHEDULED`/`DEADLINE`/`CLOSED`,
;;;   `[#A/#B/#C/#D]` Priority, Hierarchical `:tags:`, `TODO | DONE`) +
;;;   Open Narrow-Waist Convergent DSL Extensions (`EpistemicDslConvergenceInterface.`:
;;;   Dynamic Vertical `#+TODO:` Workflows + `Proto-Ascent-TC` 4-Gate Meta-Compiler) +
;;;   Well-Founded `DRed` Self-Healing & Closed-Loop Self-Evolution Organism.

(import :std/test
        (only-in :clan/poo/object .call .mix .o .@)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-query-engine
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-memory-belief-revision
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-causal-cut
        :tao3k/kontinuum/reasoning/evidence/proto-ascent-dsl
        :tao3k/kontinuum/reasoning/evolution/overclock-pareto
        :tao3k/kontinuum/reasoning/evolution/self-evolution-loop
        :tao3k/kontinuum/reasoning/evolution/epistemic-memory-evolution
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-temporal-memory-dsl
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-elements-sexpr-search
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-symbiotic-enrich-persistence)

(export temporal-entropy-memory-evolution-pbt-test)

;; Domain 1: Dynamic vertical workflow compiled via `(org-workflow ...)` S-Expr DSL
;; (ZERO hardcoded domain status words in the runtime kernel!).
(def (%build-vertical-parser-ops-ssot)
  (let* ((wf-policy
          (epistemic-dsl-compile-workflow-policy
            '(org-workflow
               (name parser-ops)
               (open "TODO" "ACTIVE" "ANOMALY" "MITIGATION")
               (closed "DONE" "CANCELLED" "RETIRED"))))
         (base
          (string-append
            (epistemic-dsl-workflow-todo-header wf-policy)
            "* Production Parser Kernel :tenant_prod:scope_parser:\n"
            "SCHEDULED: <2026-12-01 Tue>\n"
            ":PROPERTIES:\n"
            ":ID: mem-anchor\n"
            ":EMUU_STRATUM: 0\n"
            ":END:\n"
            "Invariant parser kernel anchor for bitemporal memory.\n"))
         ;; `[#D]` tentative LLM guess (`auth = 0`)
         (d-err
          (epistemic-memory-make-descriptor
            "err-llm-guess" "Initial LLM Reasoning Guess" 'error-observation
            "Wrong hypothesis: set plasma_pressure to 999 bar."
            todo-keyword: "TODO" authority: 0 scheduled: "<2026-12-02 Wed>"
            facts: '("plasma pressure 999")))
         ;; `[#B]` User rectification (`auth = 2`, native `ACTIVE` status)
         (d-rect
          (epistemic-memory-make-descriptor
            "rect-user-fix" "User Evidence Rectification" 'user-rectification
            "User-verified rectification: plasma_pressure MUST be 4.1 bar."
            todo-keyword: "ACTIVE" authority: 2 scheduled: "<2026-12-05 Sat>"
            witness-digest: "sha256:user-rect-001"
            rectifies-ids: '("err-llm-guess")
            facts: '("plasma pressure 4.1")))
         ;; `[#D]` rank-0 rumor trying to defeat `[#B]` user rectification (`[RED-NEG-MEM-1]`)
         (d-rumor-rect
          (epistemic-memory-make-descriptor
            "rumor-low-auth" "Low Authority Rumor Attack" 'error-observation
            "Unverified rank-0 rumor trying to defeat user rectification."
            todo-keyword: "TODO" authority: 0 scheduled: "<2026-12-06 Sun>"
            rectifies-ids: '("rect-user-fix")))
         ;; Vertical `ANOMALY [#C]` (`auth = 1`, `SCHEDULED: <2026-12-01>`)
         (d-bug-bom
          (epistemic-memory-make-descriptor
            "bug-bom-42" "Upstream UTF-8 BOM Parser Anomaly" 'bug-report
            "BUG-42: UTF-8 BOM crashes lexer in build 1.0."
            todo-keyword: "ANOMALY" authority: 1 scheduled: "<2026-12-01 Tue>"
            witness-digest: "sha256:repro-bug-42"))
         ;; Vertical `ANOMALY [#B]` still open (`auth = 2`)
         (d-bug-crlf
          (epistemic-memory-make-descriptor
            "bug-crlf-99" "Upstream CRLF Line Ending Anomaly" 'bug-report
            "BUG-99: CRLF causes token boundary drift in build 1.0."
            todo-keyword: "ANOMALY" authority: 2 scheduled: "<2026-12-01 Tue>"
            witness-digest: "sha256:repro-bug-99"))
         ;; Vertical `MITIGATION [#C]` mitigating ONLY `bug-bom-42`
         (d-work-sole
          (epistemic-memory-make-descriptor
            "work-strip-bom" "Temporary BOM Strip Mitigation" 'workaround
            "WORKAROUND: Strip first 3 bytes and force ASCII until BUG-42 is fixed."
            todo-keyword: "MITIGATION" authority: 1
            scheduled: "<2026-12-02 Wed>" deadline: "<2026-12-30 Wed>"
            mitigates-ids: '("bug-bom-42")))
         ;; Transitive derived `TODO [#C]` tactic depending on `work-strip-bom`
         (d-tactic
          (epistemic-memory-make-descriptor
            "tactic-ascii-only" "Derived ASCII-Only Post-Step" 'derived-tactic
            "TACTIC: Disable Unicode identifiers because work-strip-bom forces ASCII."
            todo-keyword: "TODO" authority: 1 scheduled: "<2026-12-03 Thu>"
            depends-on-ids: '("work-strip-bom")))
         ;; Shared `MITIGATION [#C]` mitigating BOTH `bug-bom-42` AND open `bug-crlf-99`
         (d-work-shared
          (epistemic-memory-make-descriptor
            "work-normalize-io" "Shared BOM and CRLF Input Normalizer" 'workaround
            "SHARED WORKAROUND: Normalize stream headers while BUG-42 or BUG-99 remains open."
            todo-keyword: "MITIGATION" authority: 1 scheduled: "<2026-12-02 Wed>"
            mitigates-ids: '("bug-bom-42" "bug-crlf-99")))
         ;; Short-term `MITIGATION [#C]` with native Org `DEADLINE: <2026-12-18 Fri>` auto-expiry (`[RED-NEG-MEM-6]`)
         (d-temp-deadline
          (epistemic-memory-make-descriptor
            "temp-cache-pin" "Temporary Sprint Cache Pin" 'workaround
            "TEMP: Pin cache stride to 64 until sprint cutover on 2026-12-18."
            todo-keyword: "MITIGATION" authority: 1
            scheduled: "<2026-12-02 Wed>" deadline: "<2026-12-18 Fri>"))
         ;; Downstream tactic depending solely on `temp-cache-pin` (must auto-retire on 2026-12-18!)
         (d-temp-dep
          (epistemic-memory-make-descriptor
            "tactic-temp-stride" "Derived Stride Tactic" 'derived-tactic
            "TACTIC: Use stride-64 alignment while temp-cache-pin is active."
            todo-keyword: "TODO" authority: 1 scheduled: "<2026-12-03 Thu>"
            depends-on-ids: '("temp-cache-pin")))
         ;; Unwitnessed `[#C]` fix rumor (`[RED-NEG-MEM-2]`)
         (d-rumor-fix
          (epistemic-memory-make-descriptor
            "rumor-unwitnessed-fix" "Unwitnessed Fix Rumor" 'upstream-fix
            "Maybe BUG-42 was fixed? No CI test witness."
            todo-keyword: "ACTIVE" authority: 1 scheduled: "<2026-12-08 Tue>"
            resolves-ids: '("bug-bom-42")))
         ;; Mutually circular stale zombies (`Theorem ME-2c`)
         (d-zombie-a
          (epistemic-memory-make-descriptor
            "zombie-cycle-a" "Cyclic Phantom Zombie A" 'derived-tactic
            "Circular note A depending only on B."
            todo-keyword: "TODO" authority: 1 scheduled: "<2026-12-02 Wed>"
            depends-on-ids: '("zombie-cycle-b")))
         (d-zombie-b
          (epistemic-memory-make-descriptor
            "zombie-cycle-b" "Cyclic Phantom Zombie B" 'derived-tactic
            "Circular note B depending only on A."
            todo-keyword: "TODO" authority: 1 scheduled: "<2026-12-02 Wed>"
            depends-on-ids: '("zombie-cycle-a")))
         ;; Verified `ACTIVE [#A]` upstream fix (`auth = 3`, `SCHEDULED: <2026-12-15 14:30>`)
         (d-verified-fix
          (epistemic-memory-make-descriptor
            "fix-bom-upstream" "Verified Upstream Fix for BUG-42" 'upstream-fix
            "FIXED UPSTREAM in build 1.1: Native UTF-8 BOM supported; DO NOT strip 3 bytes."
            todo-keyword: "ACTIVE" authority: 3 scheduled: "<2026-12-15 Tue 14:30>"
            witness-digest: "sha256:ci-pass-fix-bom-42"
            evidence-id: "ev-ci-bom-42"
            resolves-ids: '("bug-bom-42"))))
    (let lp ((ds (list d-err d-rect d-rumor-rect d-bug-bom d-bug-crlf
                       d-work-sole d-tactic d-work-shared
                       d-temp-deadline d-temp-dep d-rumor-fix
                       d-zombie-a d-zombie-b d-verified-fix))
             (txt base))
      (if (null? ds)
        txt
        (lp (cdr ds) (ics-org-append-memory-entry txt (car ds) level: 2))))))

(def temporal-entropy-memory-evolution-pbt-test
  (test-suite "Law 11 Built-In Org Agenda + Convergent DSL Interface + DRed Self-Healing x Self-Evolution"

    (test-case "Native Org Priority/Status/Planning/Tags, DRed healing, Deadline expiry & Time-Travel"
      (let* ((org-ssot (%build-vertical-parser-ops-ssot))
             (ext      (ics-extract-org-epistemic-graph org-ssot "test/law11-native-org.org"))
             (idx      (epistemic-build-org-graph-index
                         (ics-org-sexpr-extracted-doc-epistemic-graph ext)))
             (vt-pre   202612100000)   ;; 2026-12-10: BEFORE fix (Dec 15) & BEFORE deadline (Dec 18)
             (vt-fix   202612160000)   ;; 2026-12-16: AFTER fix (Dec 15), BEFORE deadline (Dec 18)
             (vt-exp   202612200000)   ;; 2026-12-20: AFTER deadline expiry (Dec 18)!
             (ctx-pre  (make-epistemic-mvcc-query-ctx vt-pre vt-pre 0 "prod" 4))
             (ctx-fix  (make-epistemic-mvcc-query-ctx vt-fix vt-fix 0 "prod" 4))
             (ctx-exp  (make-epistemic-mvcc-query-ctx vt-exp vt-exp 0 "prod" 4))
             (ctx-other-tenant (make-epistemic-mvcc-query-ctx vt-fix vt-fix 0 "staging" 4))
             (rev-pre  (epistemic-memory-compute-dred-revision idx ctx-pre))
             (rev-fix  (epistemic-memory-compute-dred-revision idx ctx-fix))
             (rev-exp  (epistemic-memory-compute-dred-revision idx ctx-exp)))
        ;; 0. [Theorem ME-5c] Native Org Hierarchical Tag Inheritance (`:tenant_prod:scope_parser:`):
        (let-values (((scoped-ids _st) (epistemic-index-sexpr-select-with-stats idx '(tag "scope_parser") ctx-fix)))
          (check (and (member "fix-bom-upstream" scoped-ids) #t) => #t)
          (check (and (member "work-normalize-io" scoped-ids) #t) => #t))
        ;; Cross-tenant (`"staging"`) is isolated cleanly via inherited `:tenant_prod:`!
        (let-values (((other-ids _st2) (epistemic-index-sexpr-select-with-stats idx '(id "fix-bom-upstream") ctx-other-tenant)))
          (check other-ids => '()))

        ;; 1. [Theorem ME-5a, RED-NEG-MEM-1] `[#D]` rank-0 rumor cannot defeat `[#B]` user rectification!
        (check (fx>= (memory-revision-receipt-rejected-low-auth-count rev-pre) 1) => #t)
        (check (and (member "rect-user-fix" (memory-revision-receipt-grounded-visible-ids rev-pre)) #t) => #t)
        (check (and (member "err-llm-guess" (memory-revision-receipt-direct-defeated-ids rev-pre)) #t) => #t)

        ;; 2. [Theorem ME-1b, RED-NEG-MEM-2] Unwitnessed `[#C]` fix rumor REJECTED fail-closed on Dec 10!
        (check (fx>= (memory-revision-receipt-rejected-unwitnessed-fix-cnt rev-pre) 1) => #t)
        (check (and (member "bug-bom-42" (memory-revision-receipt-grounded-visible-ids rev-pre)) #t) => #t)
        (check (and (member "work-strip-bom" (memory-revision-receipt-grounded-visible-ids rev-pre)) #t) => #t)
        (check (and (member "tactic-ascii-only" (memory-revision-receipt-grounded-visible-ids rev-pre)) #t) => #t)

        ;; 3. [Theorem ME-2c] Cyclic phantom zombies NEVER grounded!
        (check (member "zombie-cycle-a" (memory-revision-receipt-grounded-visible-ids rev-pre)) => #f)
        (check (member "zombie-cycle-a" (memory-revision-receipt-grounded-visible-ids rev-fix)) => #f)

        ;; 4. [Theorem ME-2a, RED-NEG-MEM-3] On Dec 16 (`vt-fix`): verified `[#A]` upstream fix retires
        ;;    `bug-bom-42` AND transitively retires `work-strip-bom` + `tactic-ascii-only`!
        (check (and (member "bug-bom-42" (memory-revision-receipt-direct-defeated-ids rev-fix)) #t) => #t)
        (check (and (member "work-strip-bom" (memory-revision-receipt-transitive-stale-ids rev-fix)) #t) => #t)
        (check (and (member "tactic-ascii-only" (memory-revision-receipt-transitive-stale-ids rev-fix)) #t) => #t)
        (check (and (member "temp-cache-pin" (memory-revision-receipt-grounded-visible-ids rev-fix)) #t) => #t)
        (check (and (member "tactic-temp-stride" (memory-revision-receipt-grounded-visible-ids rev-fix)) #t) => #t)

        ;; 5. [Theorem ME-2b, RED-NEG-MEM-4] Shared mitigation STILL backed by open `bug-crlf-99`
        ;;    is RE-DERIVED & PRESERVED (`0` false eviction!)
        (check (and (member "work-normalize-io" (memory-revision-receipt-rederived-preserved-ids rev-fix)) #t) => #t)
        (check (and (member "work-normalize-io" (memory-revision-receipt-grounded-visible-ids rev-fix)) #t) => #t)

        ;; 6. [Theorem ME-5b, RED-NEG-MEM-6] On Dec 20 (`vt-exp`): native Org `DEADLINE: <2026-12-18 Fri>`
        ;;    AUTOMATICALLY expires `temp-cache-pin` AND `DRed` cascades retirement to `tactic-temp-stride`!
        (check (member "temp-cache-pin" (memory-revision-receipt-grounded-visible-ids rev-exp)) => #f)
        (check (member "tactic-temp-stride" (memory-revision-receipt-grounded-visible-ids rev-exp)) => #f)
        (let ((plan-exp (epistemic-resolve-causal-cut idx ctx-exp '(id "tactic-temp-stride"))))
          (check (member "temp-cache-pin" (epistemic-causal-cut-plan-mount-order-ids plan-exp)) => #f)
          (check (member "tactic-temp-stride" (epistemic-causal-cut-plan-mount-order-ids plan-exp)) => #f))

        ;; 7. [Theorem ME-5b] Native Org dynamic `RETIRED` (declared in `#+TODO:`, ZERO hardcoded!) +
        ;;    `CLOSED: [2026-12-19 Sat 10:00]` transition via `orgize` on `bug-crlf-99`:
        ;;    visible verbatim on Dec 16 (time-travel!), retired on Dec 20 cascading `DRed` to `work-normalize-io`!
        (let* ((closed-ssot (ics-org-close-headline-with-timestamp
                              org-ssot "bug-crlf-99" "[2026-12-19 Sat 10:00]" done-keyword: "RETIRED"))
               (ext-c (ics-extract-org-epistemic-graph closed-ssot "test/law11-closed.org"))
               (idx-c (epistemic-build-org-graph-index
                        (ics-org-sexpr-extracted-doc-epistemic-graph ext-c)))
               (rev-before-close (epistemic-memory-compute-dred-revision idx-c ctx-fix))
               (rev-after-close  (epistemic-memory-compute-dred-revision idx-c ctx-exp)))
          (check (and (member "bug-crlf-99" (memory-revision-receipt-grounded-visible-ids rev-before-close)) #t) => #t)
          (check (and (member "work-normalize-io" (memory-revision-receipt-grounded-visible-ids rev-before-close)) #t) => #t)
          (check (member "bug-crlf-99" (memory-revision-receipt-grounded-visible-ids rev-after-close)) => #f)
          (check (member "work-normalize-io" (memory-revision-receipt-grounded-visible-ids rev-after-close)) => #f))

        ;; 8. Epistemic Causal Cut (`Theorems ME-3a & ME-3b`):
        (let ((plan-fix (epistemic-resolve-causal-cut idx ctx-fix '(id "tactic-ascii-only"))))
          (check (epistemic-causal-cut-plan-admitted? plan-fix) => #t)
          (check (and (member "fix-bom-upstream" (epistemic-causal-cut-plan-mount-order-ids plan-fix)) #t) => #t)
          (check (member "bug-bom-42" (epistemic-causal-cut-plan-mount-order-ids plan-fix)) => #f)
          (check (member "work-strip-bom" (epistemic-causal-cut-plan-mount-order-ids plan-fix)) => #f)
          (check (member "tactic-ascii-only" (epistemic-causal-cut-plan-mount-order-ids plan-fix)) => #f))
        (let* ((plan-pre (epistemic-resolve-causal-cut idx ctx-pre '(id "tactic-ascii-only")))
               (mnt-pre  (epistemic-causal-cut-plan-mount-order-ids plan-pre)))
          (check (epistemic-causal-cut-plan-admitted? plan-pre) => #t)
          (check (and (member "bug-bom-42" mnt-pre) #t) => #t)
          (check (and (member "work-strip-bom" mnt-pre) #t) => #t)
          (check (and (member "tactic-ascii-only" mnt-pre) #t) => #t)
          (check (member "fix-bom-upstream" mnt-pre) => #f))))

    (test-case "Vertical DSL Agnosticism (Custom Clinical Workflow + 4-Gate Proto-Ascent-TC Admission) & Self-Evolution"
      ;; Domain 2: Completely unrelated custom vertical workflow (`HYPOTHESIS CONTINGENT | CONFIRMED REFUTED`)
      ;; works out-of-the-box via `EpistemicDslConvergenceInterface.` with ZERO kernel changes!
      (let* ((clinical-wf
              ((.@ EpistemicDslConvergenceInterface. compile-org-workflow)
                '(org-workflow
                   (name clinical-protocol)
                   (open "HYPOTHESIS" "CONTINGENT")
                   (closed "CONFIRMED" "REFUTED"))))
             (c-doc0
              (string-append
                ((.@ EpistemicDslConvergenceInterface. render-todo-header) clinical-wf)
                "* Clinical Cohort :tenant_med:scope_trial:\n"
                "SCHEDULED: <2026-12-01 Tue>\n"
                ":PROPERTIES:\n"
                ":ID: med-root\n"
                ":EMUU_STRATUM: 0\n"
                ":END:\n"
                "Cohort study root.\n"))
             (c-doc1
              (ics-org-append-memory-entry
                c-doc0
                (epistemic-memory-make-descriptor
                  "hyp-dose-low" "Low Dose Hypothesis" 'error-observation
                  "Tentative cohort hypothesis."
                  todo-keyword: "HYPOTHESIS" authority: 1 scheduled: "<2026-12-01 Tue>")
                level: 2))
             (c-doc2
              (ics-org-append-memory-entry
                c-doc1
                (epistemic-memory-make-descriptor
                  "cont-guard" "Contingent Dosage Guard" 'workaround
                  "Apply contingent dosage guard while hyp-dose-low is open."
                  todo-keyword: "CONTINGENT" authority: 1 scheduled: "<2026-12-02 Wed>"
                  mitigates-ids: '("hyp-dose-low"))
                level: 2))
             ;; Close `hyp-dose-low` with vertical keyword `REFUTED` + `CLOSED: [2026-12-12 Sat]`!
             (c-doc3 (ics-org-close-headline-with-timestamp
                       c-doc2 "hyp-dose-low" "[2026-12-12 Sat]" done-keyword: "REFUTED"))
             (c-idx  (epistemic-build-org-graph-index
                       (ics-org-sexpr-extracted-doc-epistemic-graph
                         (ics-extract-org-epistemic-graph c-doc3 "test/clinical.org"))))
             (rev-c-pre  (epistemic-memory-compute-dred-revision
                           c-idx (make-epistemic-mvcc-query-ctx 202612100000 202612100000 0 "med" 4)))
             (rev-c-post (epistemic-memory-compute-dred-revision
                           c-idx (make-epistemic-mvcc-query-ctx 202612140000 202612140000 0 "med" 4)))
             ;; Admit an LLM-authored `Proto-Ascent-TC` rule via 4-Gate Meta-Compiler (`0` eval!)
             (ascent-reg ((.@ EpistemicDslConvergenceInterface. create-ascent-registry)))
             (safe-rule  (make-proto-causal-rule
                           "r-clinical-retire" "llm-dsl-emitter"
                           (list (make-proto-rule-clause
                                   'match-proto 'clinical/hypothesis
                                   '((id . ?id) (status . "REFUTED")) #f 2))
                           (make-proto-rule-head
                             'derived/open-defeater '?id 0
                             "Retire contingent guard when hypothesis is refuted")
                           'stratified-defeater-derivation))
             (bad-sensor-rule
              (make-proto-causal-rule
                "r-evil-sensor-spoof" "llm-dsl-emitter"
                (list (make-proto-rule-clause
                        'match-proto 'clinical/hypothesis
                        '((id . ?id)) #f 1))
                (make-proto-rule-head
                  'sensor/telemetry '?id 250
                  "Illegal attempt to write sensor/* head")
                'bounded-weight-adjustment))
             (v-ok  (epistemic-dsl-admit-ascent-rule! ascent-reg safe-rule))
             (v-bad (epistemic-dsl-admit-ascent-rule! ascent-reg bad-sensor-rule)))
        ;; Clinical vertical workflow DRed & dynamic `REFUTED` closure:
        (check (and (member "cont-guard" (memory-revision-receipt-grounded-visible-ids rev-c-pre)) #t) => #t)
        (check (member "hyp-dose-low" (memory-revision-receipt-grounded-visible-ids rev-c-post)) => #f)
        (check (member "cont-guard" (memory-revision-receipt-grounded-visible-ids rev-c-post)) => #f)
        ;; 4-Gate Static Meta-Compiler admits safe policy rule & rejects `sensor/*` write spoof!
        (check (proto-rule-admission-verdict-admitted? v-ok) => #t)
        (check (proto-rule-admission-verdict-admitted? v-bad) => #f)

        ;; Closed-Loop Self-Evolution Anti-Entropy Monotonicity (`Theorems ME-4a..4b`):
        (let* ((org-ssot (%build-vertical-parser-ops-ssot))
               (ext      (ics-extract-org-epistemic-graph org-ssot "test/law11-evo.org"))
               (idx      (epistemic-build-org-graph-index
                           (ics-org-sexpr-extracted-doc-epistemic-graph ext)))
               (base-st  (.mix (.o name: 'incumbent-baseline
                                   lane-weights: '((amx-pretrans . 40) (kv-prefetch . 30) (host-slack . 30))
                                   cooldown-epochs: 4
                                   host-reserve-bytes: 4000000000
                                   predicted-tok-s: 50
                                   predicted-host-avail-bytes: 8000000000
                                   ulp0-clean?: #t)
                               OverclockStrategyCandidate.))
               (evo-ctrl (new-self-evolution-controller base-st 2000000000 2))
               (mem-evo  (make-epistemic-memory-evolution-controller evo-ctrl-opt: evo-ctrl))
               (rev-pre  (epistemic-memory-compute-dred-revision
                           idx (make-epistemic-mvcc-query-ctx 202612100000 202612100000 0 "prod" 4)))
               (rev-fix  (epistemic-memory-compute-dred-revision
                           idx (make-epistemic-mvcc-query-ctx 202612160000 202612160000 0 "prod" 4)))
               (rev-exp  (epistemic-memory-compute-dred-revision
                           idx (make-epistemic-mvcc-query-ctx 202612200000 202612200000 0 "prod" 4))))
          (let-values (((obs1 _s1)
                        (epistemic-memory-evolution-record-revision!
                          mem-evo idx rev-pre event-kind: 'bug-registered
                          active-cut-ids: (memory-revision-receipt-grounded-visible-ids rev-pre))))
            (let-values (((obs2 _s2)
                          (epistemic-memory-evolution-record-revision!
                            mem-evo idx rev-fix event-kind: 'upstream-fix-heal
                            active-cut-ids: (memory-revision-receipt-grounded-visible-ids rev-fix))))
              (let-values (((obs3 snap3)
                            (epistemic-memory-evolution-record-revision!
                              mem-evo idx rev-exp event-kind: 'upstream-fix-heal
                              active-cut-ids: (memory-revision-receipt-grounded-visible-ids rev-exp))))
                (check (fx< (memory-evolution-observation-active-entropy-burden obs2)
                            (memory-evolution-observation-active-entropy-burden obs1)) => #t)
                (check (fx< (memory-evolution-observation-active-entropy-burden obs3)
                            (memory-evolution-observation-active-entropy-burden obs2)) => #t)
                (check (fx> (memory-evolution-snapshot-anti-entropy-reduction snap3) 0) => #t)
                (check (memory-evolution-snapshot-stale-leak-in-gpu-kv snap3) => 0)
                (check (memory-evolution-snapshot-attached-evo-ctrl? snap3) => #t)
                (let ((win (make-overclock-telemetry-window 60 10 0 0 0 0 8000000000 0 #t))
                      (m-clean (let ((h (make-hash-table)))
                                 (hash-put! h 'stale-leak-in-gpu-kv 0)
                                 (hash-put! h 'unverified-fix-accepted 0)
                                 h))
                      (m-leak  (let ((h (make-hash-table)))
                                 (hash-put! h 'stale-leak-in-gpu-kv 1)
                                 (hash-put! h 'unverified-fix-accepted 0)
                                 h))
                      (m-unwit (let ((h (make-hash-table)))
                                 (hash-put! h 'stale-leak-in-gpu-kv 0)
                                 (hash-put! h 'unverified-fix-accepted 1)
                                 h)))
                  (check (.call EpistemicMemoryPurityGuard. .allow? win 50 m-clean) => #t)
                  (check (.call EpistemicMemoryPurityGuard. .allow? win 50 m-leak) => #f)
                  (check (.call EpistemicMemoryPurityGuard. .allow? win 50 m-unwit) => #f))))))))))
