;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT Suite: Grammar-Driven Hierarchical AST Scope Projection (`:gerbil-parser`),
;;; Pure `:gerbil-ascent` Closed-Scope `WHY_NOT_NONMEMBERSHIP` & `ADJACENT_WHY_NOT`,
;;; Custom Non-ARIA Domain Grammar Equivariance, and Plain Prose Identity.

(import :std/test
        (only-in :std/string/misc string-contains)
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/open-ontology-gql-contract
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/structural-ast-scope-projector
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/ascent-closed-ast-auditor
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-fold-atomic-store
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-fold-kv-unfold-projector)

(export hierarchical-ast-scope-closure-test)

(def hierarchical-ast-scope-closure-test
  (test-suite "hierarchical-ast-scope-closure"
    (test-case "Grammar-projected sibling ordering drives pure Ascent ADJACENT_WHY_NOT"
      (let* ((lines
              '("RootWebArea 'Create Entry', focused"
                "\t[10] main '', visible"
                "\t\t[11] heading 'Create Entry', visible"
                "\t\t\t[14] textbox 'Title', visible"
                "\t\t\t[16] textbox 'Body', visible"
                "\t\t\t[19] textbox 'Forum', visible"
                "\t\t\t[21] button 'Save', visible"))
             (inv  (ics-extract-structural-ast-inventory lines))
             (tbox (cdr (assq 'textbox inv)))
             (doc  (make-ics-org-fold-document "doc_form" "Create Entry" 100 "2026-01-01" "t1" "forum" '("outcome_success") '() 60))
             (sec  (make-ics-org-fold-section "doc_form" 1 "fill" "Create Entry" lines '() '() "form open"))
             (rows (ics-evaluate-ascent-closed-ast-audit (list (list doc sec 1000))
                     "What field is between \"Body\" and \"Forum\"?" '("Body" "Forum"))))
        (check (and (member "[heading:Create Entry]" tbox) #t) => #t)
        (check (and (member "Title" tbox) #t) => #t)
        (check (and (member "Body" tbox) #t) => #t)
        (check (and (member "Forum" tbox) #t) => #t)
        (check (ormap (lambda (r) (and (string=? (car r) "ADJACENT_WHY_NOT")
                                       (string=? (caddr r) "REFUTED_DIRECTLY_ADJACENT")
                                       (and (string-contains (cadddr r) "Body")
                                            (string-contains (cadddr r) "Forum") #t)))
                      rows) => #t)))

    (test-case "Container scoping preserves parent headers and separates sibling containers in OrgTable"
      (let* ((lines
              '("RootWebArea 'Inventory Admin', focused"
                "\t[1] menu 'List Actions'"
                "\t\t[2] menuitem 'View'"
                "\t\t[3] menuitem 'Group By'"
                "\t[4] combobox 'Filters'"
                "\t\t[5] option 'Incident Mobile'"
                "\t\t[6] option 'Incident Portal'"))
             (inv (ics-extract-structural-ast-inventory lines))
             (rendered (ics-render-structural-ast-inventory inv max-bpe: 240 phrases: '("Filters"))))
        (check (and (string-contains rendered "#+NAME: ast_inventory") #t) => #t)
        (check (and (string-contains rendered "[menu:List Actions]") #t) => #t)
        (check (and (string-contains rendered "[combobox:Filters]") #t) => #t)
        (check (and (string-contains rendered "Incident Mobile ; Incident Portal") #t) => #t)))

    (test-case "Custom non-ARIA domain BNF grammar drives exact Ascent WHY_NOT_NONMEMBERSHIP and ACTIVE_ORDINAL"
      (let* ((custom-org
              (string-append
                "#+BEGIN_SRC bnf :gerbil-parser-grammar cluster-cfg\n"
                "<cfg> ::= <region> | <node>\n"
                "<region> ::= \"cluster\"\n"
                "<node> ::= \"replica\"\n"
                "#+END_SRC\n"
                "#+BEGIN_SRC scheme :ast-ontology-projection\n"
                "(ast-projection-rule \"cluster\" subsumes ordered-children: #t)\n"
                "(ast-projection-rule \"replica\" assert parent: \"cluster\" ordered-children: #t)\n"
                "#+END_SRC\n"))
             (grec (quarantine-org-dynamic-grammar custom-org))
             (lines '("cluster 'AsiaProd'"
                      "  replica 'Tokyo-Primary', active=true"
                      "  replica 'Singapore-Standby'"))
             (doc  (make-ics-org-fold-document "cfg1" "Prod Clusters" 100 "2026-01-01" "t1" "ops" '("outcome_success") '() 40))
             (sec  (make-ics-org-fold-section "cfg1" 0 "inspect" "AsiaProd" lines '() '() ""))
             (rows (ics-evaluate-ascent-closed-ast-audit (list (list doc sec 1000))
                     "Is `Frankfurt-Replica` in `AsiaProd`, and which replica is active?"
                     '("AsiaProd" "Frankfurt-Replica")
                     grammar-receipt: grec)))
        (check (dynamic-grammar-quarantine-receipt-admitted? grec) => #t)
        (check (ormap (lambda (r) (and (string=? (car r) "WHY_NOT_NONMEMBERSHIP")
                                       (string=? (caddr r) "REFUTED_FALSE_PREMISE")
                                       (and (string-contains (cadddr r) "Frankfurt-Replica") #t)))
                      rows) => #t)
        (check (ormap (lambda (r) (and (string=? (car r) "ACTIVE_ORDINAL")
                                       (string=? (caddr r) "ACTIVE_POS_1_OF_2")))
                      rows) => #t)))

    (test-case "Closed-world ABSENT_FROM_MEMORY, BM25 sound intersection, and plain multilingual prose identity"
      (let* ((s-wrap (make-ics-org-fold-section "d1" 0 "open" "Orders" '("RootWebArea 'Orders'" "  link 'Hot'" "  link 'New'") '() '() ""))
             (st (make-fresh-unified-org-fold-store)))
        (ics-unified-org-fold-ingest-document! st (make-ics-org-fold-document "d1" "Orders" 100 "2026-01-01" "t1" "cms" '("outcome_success") (list s-wrap) 40))
        (let-values (((ctx _dids _tel) (ics-unified-org-fold-query st "How to select \"Nonexistent Filter\" on Orders?" ctx-budget: 2400)))
          (check (and (string-contains ctx "ABSENT_FROM_MEMORY") #t) => #t)))
      ;; >140 distractor sections sharing one atom MUST NOT falsely refute an observed 2-atom phrase
      (let ((st2 (make-fresh-unified-org-fold-store)))
        (let ((target-sec (make-ics-org-fold-section "dt" 0 "edit" "Customer" '("button 'Delete Customer'") '() '() "")))
          (ics-unified-org-fold-ingest-document! st2 (make-ics-org-fold-document "dt" "Target" 10 "2026-01-01" "t1" "cms" '("outcome_success") (list target-sec) 20)))
        (do ((i 1 (fx+ i 1))) ((fx> i 145))
          (let* ((id (string-append "d" (number->string i)))
                 (s  (make-ics-org-fold-section id 0 "view" "List" '("StaticText 'Customer entry'") '() '() "")))
            (ics-unified-org-fold-ingest-document! st2 (make-ics-org-fold-document id "Distractor" (fx+ 10 i) "2026-01-01" "t1" "cms" '("outcome_success") (list s) 10))))
        (let-values (((ctx _dids _tel) (ics-unified-org-fold-query st2 "What is between \"Delete Customer\" and \"Back\"?" ctx-budget: 2400)))
          (check (and (string-contains ctx "not_observed={delete customer") #t) => #f)))
      ;; Strict plain-prose identity on Chinese + English prose
      (let ((plain (ics-extract-structural-ast-inventory '("用户说：项目代号是星辰计划，预算 50 万元。" "User confirmed the launch date is May 12."))))
        (check plain => '())))))
