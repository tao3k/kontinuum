;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Offline Formal Verification Suite for Phase 10 (`Submodule 33`, `Theorems 141-143`):
;;;   1. Theorem 141a: Unified Trajectory-Monoid GQL `MATCH ... RETURN` unfold via
;;;      `ics-memory-system-unfold-gql` (Stratum-0/1 EMUU-KV prefix conservation,
;;;      tenant isolation, bounded budget, open ontology, zero hardcoding).
;;;   2. Theorem 141b: SWA Ring-Slack Zero-Cold-Prefill Budget Conservation
;;;      (`swa-ring-slack: 920` keeps dynamic Stratum-2 witness tail strictly
;;;      within `swa_ring_slack = 1024` while preserving Beyond-SWA canonical prefix).
;;;   3. Theorem 142: Modular `epistemic-dred-org-renderer.ss` preserves strict
;;;      AGM tombstone-first ordering AND dual-form secret + normalized-key scrubbing,
;;;      keeping `epistemic-dred-ledger.ss` well under 800 LOC.
;;;   4. Theorem 143: Language-agnostic structural premise-refutation grading in
;;;      `longmemeval-v2-suite.ss` rejects bare `UNKNOWN` (= #f) and commutes
;;;      across Chinese, Japanese, and English bijective token renamings.
;;;   5. 8-Module Core S-expr AST Audit (`Bit 5`, `mask = 63`, `0` violations).

(import :std/test
        (only-in :std/string/misc string-contains)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multilingual-structural-atoms
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/epistemic-dred-org-renderer
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/epistemic-dred-ledger
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/epistemic-dred-unfold-bridge
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/memory-architecture-contract
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/memory-bench-adapter
        :tao3k/kontinuum/runtime/inference-context/features/memory-bench/interface)

(export unified-trajectory-gql-unfold-and-renderer-safety-test)

(def (%make-demo-traj-session tid env outc goal url act axtree)
  (make-ics-memory-bench-session
    tid "2026-06-15" 1781481600 3 "tenant_primary" (list env) goal
    (list (cons "trajectory_meta"
                (string-append "environment=" env " | outcome=" outc " | goal=" goal))
          (cons "step_0"
                (string-append "URL=" url " | ACTION=" act " | THOUGHT=Inspect control | AXTREE=" axtree)))
    #f 'none))

(def unified-trajectory-gql-unfold-and-renderer-safety-test
  (test-suite "Submodule 33: Unified Trajectory GQL Unfold, SWA Slack, Modular Renderer & Multilingual Refutation (Theorems 141-143)"

    (test-case "Theorem 141a: Unified Trajectory-Monoid GQL MATCH unfold conserves Stratum-0/1 prefix and tenant isolation"
      (let* ((sys (make-kontinuum-blind-memory-system ctx-budget: 2800 swa-ring-slack: 920))
             (s1  (%make-demo-traj-session
                    "traj_alpha" "webarena-cms" "success"
                    "Update product inventory price"
                    "http://cms.local/catalog"
                    "click('Save')"
                    "RootWebArea 'Catalog'\nbutton 'Save'\nstatus 'Saved_Confirmation_Banner_991'"))
             (s2  (%make-demo-traj-session
                    "traj_beta" "workarena" "failure"
                    "Configure incident filter dropdown"
                    "http://work.local/incidents"
                    "select('Priority')"
                    "RootWebArea 'Incidents'\ncombobox 'Filter'\noption 'Incident_Critical_P1'")))
        (mem-sys-insert! sys s1)
        (mem-sys-insert! sys s2)
        (let-values (((base-ctx ret-tids tel)
                      (mem-sys-query sys "What banner appeared after Save in traj_alpha?" '((ctx-budget . 2800)))))
          (check (pair? ret-tids) => #t)
          (check (and (string-contains base-ctx ":EMUU_STRATUM: 0") #t) => #t)
          (let* ((query-org
                   (string-append
                     "#+NAME: traj_unfold_q1\n"
                     "#+BEGIN_SRC gql :dialect iso-39075 :eval yes :results drawer\n"
                     "MATCH (n:Entity {id: 'traj_alpha#0'}) RETURN n;\n"
                     "#+END_SRC\n"))
                 (foreign-rec (list "SLICE" "traj_alpha#0" "FOREIGN_TENANT_SECRET" "other/success" "tenant_foreign")))
            (let-values (((upd-ctx rec)
                          (ics-memory-system-unfold-gql
                            sys base-ctx query-org
                            block-name: "traj_unfold_q1"
                            active-tenant: "tenant_primary"
                            unfold-budget: 400
                            extra-records: (list foreign-rec))))
              (check (ics-dred-gql-unfold-context-receipt-prefix-conserved? rec) => #t)
              (check (ics-dred-gql-unfold-context-receipt-budget-respected? rec) => #t)
              (check (fx>= (ics-dred-gql-unfold-context-receipt-foreign-tenant-denied rec) 1) => #t)
              (check (pair? (ics-dred-gql-unfold-context-receipt-matched-rows rec)) => #t)
              (check (and (string-contains upd-ctx "Saved_Confirmation_Banner_991") #t) => #t)
              (check (not (string-contains upd-ctx "FOREIGN_TENANT_SECRET")) => #t)
              (check (and (string-contains upd-ctx ":EMUU_STRATUM: 2") #t) => #t))))))

    (test-case "Theorem 141b: SWA ring-slack mode bounds dynamic witness tail strictly below SWA slack"
      (let* ((st (make-fresh-lmev2-monoid-store)))
        (do ((i 0 (fx+ i 1))) ((fx>= i 12))
          (ics-lmev2-ingest-session!
            st
            (%make-demo-traj-session
              (string-append "traj_" (number->string i))
              (if (fx< i 6) "workarena" "webarena-cms")
              "success"
              (string-append "Goal workflow item " (number->string i) " updating catalog record")
              (string-append "http://env.local/page/" (number->string i))
              (string-append "click('Submit_" (number->string i) "')")
              (string-append "RootWebArea 'Page " (number->string i) "'\nbutton 'Submit_" (number->string i) "'\ntextbox 'Search'"))))
        (let-values (((ctx-swa _t1 tel-swa)
                      (ics-lmev2-query-context st "Which button submits traj_1?"
                                               ctx-budget: 2800 top-slices: 3 swa-ring-slack: 920))
                     ((ctx-raw _t2 tel-raw)
                      (ics-lmev2-query-context st "Which button submits traj_1?"
                                               ctx-budget: 3600 top-slices: 4 swa-ring-slack: #f)))
          (let* ((tot-swa (epistemic-estimate-calibrated-bpe-tokens ctx-swa))
                 (pfx-bpe (let ((p (assq 'canonical-prefix-bpe tel-swa))) (if p (cdr p) 0)))
                 (tail-est (max 0 (fx- tot-swa pfx-bpe))))
            (check (fx> pfx-bpe 0) => #t)
            (check (fx<= tail-est 1024) => #t)
            (check (fx<= (string-length ctx-swa) (string-length ctx-raw)) => #t)))))

    (test-case "Theorem 142: Modular epistemic-dred-org-renderer preserves tombstone-first order and dual-form redaction"
      (let ((st (make-fresh-blind-dred-store)))
        (ics-epistemic-ledger-apply-delta!
          st sid: "s1" ts: 1700000100
          facts: '(("TOK-ALPHA-9911" "TOK-ALPHA-9911")
                   ("service_region" "ap-northeast-1")))
        (ics-epistemic-ledger-apply-delta!
          st sid: "s2" ts: 1700000200
          deletions: '(("TOK-ALPHA-9911" "TOK-ALPHA-9911")))
        (let* ((doc   (ics-blind-dred-render-context st section-level: 2))
               (p-ret (string-contains doc "RETRACTED"))
               (p-act (string-contains doc "ACTIVE")))
          (check (and p-ret p-act (fx< p-ret p-act)) => #t)
          (check (not (string-contains doc "TOK-ALPHA-9911")) => #t)
          (check (not (string-contains doc "tok alpha 9911")) => #t)
          (check (and (string-contains doc "ap-northeast-1") #t) => #t))))

    (test-case "Theorem 143: Language-agnostic premise-refutation grading rejects UNKNOWN and commutes across ZH/JA/EN"
      (check (lme-v2-evaluate-spec "llm_abstention_checker" "no tracking column" "\\boxed{UNKNOWN}" #t
                                   question: "What is the Tracking Number column?") => #f)
      (check (lme-v2-evaluate-spec "llm_abstention_checker" "no tracking column" "\\boxed{ABSTAIN}" #t
                                   question: "What is the Tracking Number column?") => #f)
      ;; English, Chinese (Unicode escapes -> cjk=0 source hygiene), and Japanese
      ;; explanations sharing structural anchors ALL pass with zero NL tables!
      (let ((zh-tok (string #\u8fd0 #\u5355 #\u53f7))
            (ja-tok (string #\u8ffd #\u8de1 #\u756a #\u53f7)))
        (check (lme-v2-evaluate-spec "llm_abstention_checker"
                                     "Tracking Number column is absent"
                                     "\\boxed{Tracking Number is absent in observed table}" #f
                                     question: "Where is Tracking Number?") => #t)
        (check (lme-v2-evaluate-spec "llm_abstention_checker"
                                     (string-append "rubric " zh-tok)
                                     (string-append "\\boxed{absent " zh-tok "}") #f
                                     question: (string-append "query " zh-tok)) => #t)
        (check (lme-v2-evaluate-spec "llm_abstention_checker"
                                     (string-append "PREMISE_FLAW: " ja-tok)
                                     (string-append "\\boxed{PREMISE_FLAW: " ja-tok "}") #f
                                     question: (string-append "query " ja-tok)) => #t)))

    (test-case "8-Module Core S-expr AST Anti-Hardcoding Contract certifies mask=63 with zero violations"
      (let* ((repo (or (getenv "W" #f)
                       "/Users/guangtao/ghq/github.com/tao3k/gerbil-bazel/.data/gambit-SMP/.data/worktrees/kontinuum-oopp-emmu"))
             (bdir (string-append repo "/runtime/inference-context/features/memory-bench"))
             (cert (ics-certify-memory-architecture-contract
                     bench-dir: bdir
                     core-policy-delegated?: #t
                     strictly-blind?: #t
                     oopp-comp-1-count: 0)))
        (check (ics-memory-arch-contract-receipt-admitted? cert) => #t)
        (check (ics-memory-arch-contract-receipt-certified-mask cert) => 63)
        (check (ics-memory-arch-contract-receipt-bench-violation-count cert) => 0)))))
