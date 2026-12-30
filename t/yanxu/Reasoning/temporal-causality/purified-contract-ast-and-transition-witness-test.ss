;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Uncached Certification Suite: Anti-Prompt-Injection & Zero-Hardcoding Purity,
;;; Real Multilingual Chat Lossless Preservation, Custom Model-Authored AST Projection
;;; Contracts, Canonical Content Slicing, L1 Flow-Precedence, and Pure State-Transition
;;; Counterfactual Witness Invariance.

(import :std/test
        (only-in :std/string/misc string-contains)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/org-contract/epistemic-memory-templates
                 epistemic-memory-reader-template-org
                 epistemic-memory-unfold-template-org)
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/open-ontology-gql-contract
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-fold-atomic-store
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-fold-lineage-router
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-fold-kv-unfold-projector
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/abductive-multiwave-gql-controller
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/counterfactual-gotcha-consolidator
        (only-in :tao3k/kontinuum/runtime/inference-context/features/memory-bench/longmemeval-v2-suite
                 lme-v2-reader-system-prompt
                 lme-v2-reader-user-prompt))

(export purified-contract-ast-and-transition-witness-test)

(def (%read-text-file (p : :string)) => :string
  (call-with-input-file p
    (lambda (port)
      (let ((os (open-output-string)))
        (let lp ((ch (read-char port)))
          (if (eof-object? ch) (get-output-string os)
            (begin (write-char ch os) (lp (read-char port)))))))))

(def purified-contract-ast-and-transition-witness-test
  (test-suite "Purified Anti-Injection Contracts, Multilingual Chat Fidelity, Custom AST & Transition Invariance"

    (test-case "Anti-Injection Audit: Production $LAB contracts contain ZERO benchmark wrappers or UI micro-hints"
      (let ((reader (epistemic-memory-reader-template-org))
            (unfold (epistemic-memory-unfold-template-org))
            (forbidden-prod '("\\boxed{" "ACTIVE_LIST_CONTAINER" "RADIOS_AND_CHECKBOXES"
                              "TEXTBOX_AND_FORM_FIELDS" "DROPDOWN_AND_MENU_OPTIONS"
                              "COMPLETE_PAGE_AST_CONTROLS" "closed_options=" "embedded_links="
                              "items_above=" "tab_focus" "send_msg_to_user" "storefront"
                              "forum home" "sort direction")))
        (for-each
          (lambda (tok)
            (check (org-fold-ci-contains? reader tok) => #f)
            (check (org-fold-ci-contains? unfold tok) => #f))
          forbidden-prod))
      ;; Benchmark prompts keep ONLY \boxed{...} format wrapper — ZERO internal AST schema leakage!
      (let ((sys (lme-v2-reader-system-prompt "any"))
            (usr (lme-v2-reader-user-prompt "ctx" "q?" interactive-unfold?: #t))
            (forbidden-bench '("ACTIVE_LIST_CONTAINER" "RADIOS_AND_CHECKBOXES"
                               "TEXTBOX_AND_FORM_FIELDS" "COMPLETE_PAGE_AST_CONTROLS"
                               "closed_options=" "embedded_links=" "option price" "confirmation banner")))
        (check (org-fold-ci-contains? sys "\\boxed{") => #t)
        (for-each
          (lambda (tok)
            (check (org-fold-ci-contains? sys tok) => #f)
            (check (org-fold-ci-contains? usr tok) => #f))
          forbidden-bench)))

    (test-case "Anti-Hardcoding Audit: Core org-gql-context source has ZERO BrowserGym verbs, WebArena tags, or \\boxed{}"
      (let ((files '("runtime/inference-context/features/org-gql-context/counterfactual-gotcha-consolidator.ss"
                     "runtime/inference-context/features/org-gql-context/abductive-multiwave-gql-controller.ss"
                     "runtime/inference-context/features/org-gql-context/org-fold-kv-unfold-projector.ss"
                     "runtime/inference-context/features/org-gql-context/org-fold-lineage-router.ss"
                     "runtime/inference-context/features/org-gql-context/epistemic-dred-unfold.ss"))
            (banned '("send_msg_to_user" "tab_focus" "go_back" "go_forward" "new_tab" "tab_close"
                      "ACTIVE_LIST_CONTAINER" "RADIOS_AND_CHECKBOXES" "TEXTBOX_AND_FORM_FIELDS"
                      "COMPLETE_PAGE_AST_CONTROLS" "items_above=" "closed_options=" "embedded_links="
                      "\\\\boxed{")))
        (for-each
          (lambda (p)
            (when (file-exists? p)
              (let ((src (%read-text-file p)))
                (for-each (lambda (b) (check (string-contains src b) => #f)) banned))))
          files)))

    (test-case "Real Multilingual Chinese/English Chat Memory: ZERO AST wrapper noise, ZERO \\boxed{}, 100% verbatim L2"
      (let* ((st (make-fresh-unified-org-fold-store))
             (d1 (make-ics-org-fold-document
                   "chat-2026-01" "架构决策：数据库选型与迁移计划" 100 "2026-01-10" "t1" "personal-chat" '()
                   (list (make-ics-org-fold-section
                           "chat-2026-01" 0 "初版决定使用 PostgreSQL 16" "architecture-notes"
                           '("用户：我们核心账本服务决定采用 PostgreSQL 16，主备延迟控制在 50ms 以内。"
                             "助手：已记录，核心账本使用 PostgreSQL 16，SLA 50ms。")
                           '() '() "初版选型")) 80))
             (d2 (make-ics-org-fold-document
                   "chat-2026-02" "架构更新：改为 TiDB Serverless 应对分片" 200 "2026-02-15" "t1" "personal-chat" '()
                   (list (make-ics-org-fold-section
                           "chat-2026-02" 0 "更新决定改为 TiDB Serverless" "architecture-notes"
                           '("用户：因为多区域分片需求，核心账本数据库从 PostgreSQL 16 更新为 TiDB Serverless，RPO=0。"
                             "助手：明白，已将核心账本数据库更新为 TiDB Serverless（RPO=0）。")
                           '() '() "架构变更")) 90)))
        (ics-unified-org-fold-ingest-document! st d1)
        (ics-unified-org-fold-ingest-document! st d2)
        ;; Plain chat produces empty structural AST inventory (zero wrapper overhead).
        (check (ics-extract-structural-ast-inventory
                 '("用户：我们核心账本服务决定采用 PostgreSQL 16。" "助手：已记录。")) => '())
        (let-values (((ctx _dids _meta)
                      (ics-unified-org-fold-query st "我们核心账本数据库现在用的是什么？" ctx-budget: 2600)))
          (check (string-contains ctx "STRUCTURAL_AST_SUMMARY") => #f)
          (check (string-contains ctx "\\boxed{") => #f)
          (check (and (string-contains ctx "TiDB Serverless") #t) => #t)
          (check (and (string-contains ctx "PostgreSQL 16") #t) => #t))))

    (test-case "Custom Model-Authored :ast-ontology-projection Org Contract extends AST extraction dynamically"
      (let* ((custom-org
              (string-append
                "* Custom Service API AST Contract\n"
                "#+BEGIN_SRC scheme :ast-ontology-projection\n"
                "(ast-projection-rule \"service\" subsumes ordered-children: #t)\n"
                "(ast-projection-rule \"endpoint\" assert parent: \"service\" ordered-children: #t)\n"
                "#+END_SRC\n"))
             (rules (ics-parse-org-ast-ontology-projection-rules custom-org))
             (lines '("[1] service 'BillingAPI'"
                      "[2] endpoint 'POST /v2/invoices', value='idempotent'"
                      "[3] endpoint 'GET /v2/ledger'"))
             (inv   (ics-extract-structural-ast-inventory lines projection-rules: rules))
             (txt   (ics-render-structural-ast-inventory inv max-bpe: 180 projection-rules: rules)))
        (check (and (string-contains txt "STRUCTURAL_AST_SUMMARY:") #t) => #t)
        (check (and (string-contains txt "[service:BillingAPI]") #t) => #t)
        (check (and (string-contains txt "POST /v2/invoices [value='idempotent']") #t) => #t)
        (check (and (string-contains txt "GET /v2/ledger") #t) => #t)))

    (test-case "Canonical FULL_L2_CONTENT: slice erases prior deltas and preserves exact document order"
      (let* ((unfold-lines
              '("heading=inspect anchor=Report"
                "APPEARED:"
                "columnheader 'Query'"
                "columnheader 'Action'"
                "NEXT_STEP_APPEARED:"
                "columnheader '↓ Uses'"
                "FULL_L2_CONTENT:"
                "columnheader 'Query'"
                "columnheader 'Store'"
                "columnheader 'Results'"
                "columnheader 'Uses'"
                "columnheader 'Action'"))
             (inv (ics-extract-structural-ast-inventory unfold-lines))
             (txt (ics-render-structural-ast-inventory inv max-bpe: 220)))
        (check (and (string-contains txt "Query | Store | Results | Uses | Action") #t) => #t)
        (check (string-contains txt "↓ Uses") => #f)))

    (test-case "Pure State-Transition Invariance blocks zero-delta steps and recovers non-looping empirical pivot"
      (let* ((st (make-fresh-unified-org-fold-store))
             (d-fail (make-ics-org-fold-document "fail-loop" "Sort items by price range" 10 "2026-12-30" "t1" "catalog|prod" '("outcome_failure")
                       (list (make-ics-org-fold-section "fail-loop" 0 "baseline_view" "Results" '("Sort controls") '() '() "")
                             (make-ics-org-fold-section "fail-loop" 1 "toggle_sort_order('desc')" "Results" '("Sort controls" "wireless earphone") '() '() "Loop 1")
                             (make-ics-org-fold-section "fail-loop" 2 "toggle_sort_order('desc')" "Results" '("Sort controls" "wireless earphone") '() '() "Loop 2")) 80))
             ;; Zero-delta pass doc (same anchor, empty appeared, single section): rejected purely by state-transition invariance!
             (d-nodelta (make-ics-org-fold-document "pass-nodelta" "Reply summary" 20 "2026-12-30" "t1" "catalog|prod" '("outcome_success")
                          (list (make-ics-org-fold-section "pass-nodelta" 0 "emit_reply('Done')" "Results" '("Sort controls" "wireless earphone") '() '() "Done")) 40))
             ;; Substantive pivot doc: transitions state to narrowed department!
             (d-piv (make-ics-org-fold-document "piv-narrow" "Filter category by price" 30 "2026-12-30" "t1" "catalog|prod" '("outcome_failure")
                      (list (make-ics-org-fold-section "piv-narrow" 0 "toggle_sort_order('desc')" "Results" '("Sort controls") '() '() "Narrow category first")
                            (make-ics-org-fold-section "piv-narrow" 1 "select_category('Audio Accessories')" "Audio Accessories" '("Audio Accessories") '("heading 'Audio Accessories'") '() "Category narrowed")) 60)))
        (ics-unified-org-fold-ingest-document! st d-fail)
        (ics-unified-org-fold-ingest-document! st d-nodelta)
        (ics-unified-org-fold-ingest-document! st d-piv)
        (let-values (((_rd rsecs idf _phs _ancs _lin)
                      (org-fold-route-with-lineage st "wireless earphone Sort controls toggle_sort_order" top-docs: 3 top-secs: 6)))
          (let* ((rec (ics-consolidate-counterfactual-gotchas st "wireless earphone Sort controls toggle_sort_order" rsecs idf max-witnesses: 2))
                 (txt (ics-render-counterfactual-gotcha-section (ics-gotcha-consolidation-receipt-admitted-contrasts rec) max-bpe: 300)))
            (check (string-contains txt "emit_reply") => #f)
            (check (and (string-contains txt "EMPIRICAL_PIVOT_RECOVERY") #t) => #t)
            (check (and (string-contains txt "Audio Accessories") #t) => #t)))))

    (test-case "L1 outline places FLOW before STEPS and preserves endpoint arguments without verb hardcoding"
      (let* ((st (make-fresh-unified-org-fold-store))
             (secs
               (list
                 (make-ics-org-fold-section "wf1" 0 "init" "Orders" '("Orders") '() '() "")
                 (make-ics-org-fold-section "wf1" 1 "apply_filter('Pending')" "Orders" '("Filter") '() '() "")
                 (make-ics-org-fold-section "wf1" 2 "sort_column('Total', 'Price')" "Orders" '("Sort") '() '() "")
                 (make-ics-org-fold-section "wf1" 3 "open_record('#000000303')" "#000000303" '("Detail") '() '() "Opened")
                 (make-ics-org-fold-section "wf1" 4 "commit_update('Notify')" "Confirmed" '("Saved") '("Saved") '() "Saved"))))
        (ics-unified-org-fold-ingest-document!
          st (make-ics-org-fold-document "wf1" "Notify pending order and sort by price" 100 "2026-01-01" "t1" "ops" '("outcome_success") secs 90))
        (let-values (((org _ids _m) (ics-unified-org-fold-query st "How to notify pending order?" ctx-budget: 2400 top-docs: 2 top-secs: 3)))
          (let ((f-pos (string-contains org "FLOW:"))
                (s-pos (string-contains org "STEPS:")))
            (check (and f-pos s-pos (< f-pos s-pos)) => #t)
            (check (and (string-contains org "#000000303") #t) => #t)
            (check (and (string-contains org "'Price')") #t) => #t)
            (check (and (string-contains org "s4:commit_update('Notify')") #t) => #t)))))))
