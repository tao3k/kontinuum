;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unit & Metamorphic Equivariance Suite for Submodule 34 (`Theorems 144-146`):
;;;   1. Theorem 144a: Bounded 1-hop interactive GQL unfold loop halts in `<= 2`
;;;      turns even if the model attempts a second unfold hop.
;;;   2. Theorem 144b: Residual SWA ring-slack budget clamping keeps
;;;      `turn1-tail-bpe + unfold-tokens <= swa-ring-slack` AND conserves the
;;;      Stratum-0/1 canonical prefix byte-identically (`prefix-conserved? = #t`).
;;;   3. Theorem 145: Externalized `$LAB` `memory-unfold-template.org`
;;;      (`template-kind: 'unfold`) composition & multilingual bijective
;;;      equivariance (ASCII / CJK `\uXXXX` / opaque symbols).
;;;   4. Theorem 146: Exact slice-key (`{id: '...'}`) AND trajectory-scoped
;;;      (`{traj_id: '...'}`) GQL unfold over trajectory monoid stores with
;;;      tenant isolation (`foreign-tenant-denied >= 1`) and unfolded UI detail.
;;;   5. 9-module 6-bit (`mask=63`, `viols=0`) `ics-certify-memory-architecture-contract`.

(import :std/test
        (only-in :std/string/misc string-contains)
        :tao3k/agentic-ai-lab/modules/ai-agentic-context/org-contract/epistemic-memory-templates
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/epistemic-dred-unfold-bridge
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/interactive-gql-unfold-controller
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/memory-architecture-contract
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/memory-bench-adapter
        :tao3k/kontinuum/runtime/inference-context/features/memory-bench/interface)

(export interactive-gql-unfold-loop-and-template-safety-test)

(def (%mk-traj-session tid env outc goal url act ax)
  (make-ics-memory-bench-session
    tid "2026-06-22" 1782086400 2 "tenant_primary" (list env) goal
    (list (cons "trajectory_meta"
                (string-append "environment=" env " | outcome=" outc " | goal=" goal))
          (cons "step_0"
                (string-append "URL=" url " | ACTION=" act " | THOUGHT=Inspect UI | AXTREE=" ax)))
    #f 'none))

(def interactive-gql-unfold-loop-and-template-safety-test
  (test-suite "Submodule 34: Bounded Interactive GQL Unfold Loop & Template Equivariance"

    (test-case "Theorem 145: Externalized $LAB unfold template resolves & composes cleanly"
      (let ((tpl (epistemic-memory-unfold-template-org)))
        (check (string? tpl) => #t)
        (check (and (string-contains tpl "context.epistemic.memory.ingest.v1") #t) => #t)
        (check (and (string-contains tpl "MATCH (n:Entity") #t) => #t)
        (check (and (string-contains tpl "traj_id") #t) => #t))
      (let-values (((pol doc) (make-epistemic-memory-base-layers template-kind: 'unfold)))
        (check (not (not pol)) => #t)
        (check (not (not doc)) => #t))
      (let ((sys-p (ics-interactive-unfold-system-prompt "BASE_SYSTEM_PROMPT")))
        (check (and (string-contains sys-p "BASE_SYSTEM_PROMPT") #t) => #t)
        (check (and (string-contains sys-p "epistemic_unfold_anchor") #t) => #t)))

    (test-case "Theorem 144a: Direct grounded Turn-1 answer halts in 1 turn with 0 hops"
      (let* ((calls 0)
             (unfold-calls 0))
        (let-values (((ans rec)
                      (ics-run-bounded-interactive-gql-unfold-loop
                        "* ACTIVE Base Context\nFact: X=42\n"
                        "What is X?"
                        (lambda (_ctx _q _turn)
                          (set! calls (fx+ calls 1))
                          "\\boxed{42}")
                        (lambda (ctx _gql _bud)
                          (set! unfold-calls (fx+ unfold-calls 1))
                          (values ctx #f))
                        swa-ring-slack: 1024
                        prefix-bpe: 10
                        max-hops: 1)))
          (check ans => "\\boxed{42}")
          (check calls => 1)
          (check unfold-calls => 0)
          (check (ics-interactive-unfold-loop-receipt-hops-used rec) => 0)
          (check (ics-interactive-unfold-loop-receipt-turns-used rec) => 1)
          (check (ics-interactive-unfold-loop-receipt-unfolded? rec) => #f)
          (check (ics-interactive-unfold-loop-receipt-prefix-conserved? rec) => #t)
          (check (ics-interactive-unfold-loop-receipt-swa-slack-preserved? rec) => #t))))

    (test-case "Theorem 144a-b + 146: Trajectory-scoped {traj_id} 1-hop unfold conserves prefix, SWA slack, & tenant isolation"
      (let ((sys (make-kontinuum-blind-memory-system ctx-budget: 2400 swa-ring-slack: 760)))
        (mem-sys-insert! sys
          (%mk-traj-session "traj_alpha_99" "workarena" "success"
            "Verify laptop hardware approval options"
            "http://sn.local/order/99" "click('Approve_Hardware')"
            "RootWebArea 'Order99'\ncombobox 'ApprovalTier'\noption 'TIER_GOLD_8842'\nbutton 'Approve_Hardware'"))
        (mem-sys-insert! sys
          (%mk-traj-session "traj_beta_77" "webarena-cms" "failure"
            "Update storefront footer banner"
            "http://cms.local/footer" "click('Save')"
            "RootWebArea 'Footer'\nstatus 'FOOTER_ERR_502'"))
        (let-values (((base-ctx _tids tel)
                      (mem-sys-query sys "What approval tier option exists?"
                                     '((ctx-budget . 2400) (swa-ring-slack . 760)))))
          (let* ((pfx-bpe (let ((p (assq 'canonical-prefix-bpe tel))) (if p (cdr p) 0)))
                 (foreign-rec (list "SLICE" "traj_alpha_99#0" "FOREIGN_SECRET_CANARY_Z"
                                    "workarena/success" "tenant_foreign" "traj_alpha_99"))
                 (turns '()))
            (let-values (((ans rec)
                          (ics-run-bounded-interactive-gql-unfold-loop
                            base-ctx
                            "What exact approval tier option exists in traj_alpha_99?"
                            (lambda (ctx _q turn-idx)
                              (set! turns (cons turn-idx turns))
                              (if (fx= turn-idx 1)
                                (string-append
                                  "#+NAME: unfold_step_1\n"
                                  "#+BEGIN_SRC gql :dialect iso-39075 :eval yes :results drawer\n"
                                  "MATCH (n:Entity {traj_id: 'traj_alpha_99'}) RETURN n;\n"
                                  "#+END_SRC")
                                ;; Turn 2: verify unfolded UI detail is visible & foreign canary absent
                                (if (and (string-contains ctx "TIER_GOLD_8842")
                                         (not (string-contains ctx "FOREIGN_SECRET_CANARY_Z")))
                                  "\\boxed{TIER_GOLD_8842}"
                                  "\\boxed{MISSING_OR_LEAKED}")))
                            (lambda (ctx gql-org bud)
                              (ics-memory-system-unfold-gql
                                sys ctx gql-org
                                block-name: "unfold_step_1"
                                active-tenant: "tenant_primary"
                                unfold-budget: bud
                                extra-records: (list foreign-rec)))
                            swa-ring-slack: 1024
                            prefix-bpe: pfx-bpe
                            max-hops: 1)))
              (check ans => "\\boxed{TIER_GOLD_8842}")
              (check (reverse turns) => '(1 2))
              (check (ics-interactive-unfold-loop-receipt-hops-used rec) => 1)
              (check (ics-interactive-unfold-loop-receipt-turns-used rec) => 2)
              (check (ics-interactive-unfold-loop-receipt-unfolded? rec) => #t)
              (check (ics-interactive-unfold-loop-receipt-prefix-conserved? rec) => #t)
              (check (ics-interactive-unfold-loop-receipt-swa-slack-preserved? rec) => #t)
              (check (fx>= (ics-interactive-unfold-loop-receipt-foreign-tenant-denied rec) 1) => #t)
              (check (fx<= (ics-interactive-unfold-loop-receipt-unfold-tokens rec)
                           (ics-interactive-unfold-loop-receipt-unfold-budget rec)) => #t)
              (check (pair? (ics-interactive-unfold-loop-receipt-unfolded-entity-ids rec)) => #t))))))

    (test-case "Theorem 146b: Multilingual CJK/opaque bijective renaming equivariance for {traj_id} unfold"
      (let* ((k-zh "\u8f68\u8ff9\u7532")
             (v-zh "\u914d\u7f6e\u9879_991")
             (k-op "sym_omega_7")
             (v-op "val_sigma_7")
             (run-once
               (lambda (tid val)
                 (let ((recs (list (list "SLICE" (string-append tid "#0") val "env/ok" "tenant_primary" tid)))
                       (q    (string-append
                               "#+NAME: u_eq\n"
                               "#+BEGIN_SRC gql :dialect iso-39075 :eval yes :results drawer\n"
                               "MATCH (n:Entity {traj_id: '" tid "'}) RETURN n;\n"
                               "#+END_SRC")))
                   (let-values (((upd rec)
                                 (ics-eval-gql-match-unfold-records-into-context
                                   recs '() '() "* ACTIVE Anchor\n" q
                                   block-name: "u_eq" active-tenant: "tenant_primary" unfold-budget: 256)))
                     (list (ics-dred-gql-unfold-context-receipt-prefix-conserved? rec)
                           (length (ics-dred-gql-unfold-context-receipt-matched-rows rec))
                           (and (string-contains upd val) #t)))))))
        (check (run-once k-zh v-zh) => '(#t 1 #t))
        (check (run-once k-op v-op) => '(#t 1 #t))))

    (test-case "9-Module 6-Bit Memory Architecture Contract (`mask=63`, `viols=0`)"
      (let* ((repo (or (getenv "W" #f) "."))
             (bdir (string-append repo "/runtime/inference-context/features/memory-bench"))
             (cert (ics-certify-memory-architecture-contract
                     bench-dir: bdir
                     core-policy-delegated?: #t
                     strictly-blind?: #t
                     oopp-comp-1-count: 0)))
        (check (ics-memory-arch-contract-receipt-admitted? cert) => #t)
        (check (ics-memory-arch-contract-receipt-certified-mask cert) => 63)
        (check (ics-memory-arch-contract-receipt-bench-violation-count cert) => 0)))))
