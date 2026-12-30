;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Stage 8 PBT Suite: Indentation-Aware Hierarchical AST Scope Projection,
;;; Sibling LabelText -> InputControl Binding, Container-Disjoint Link Partitioning,
;;; Native `:gerbil-ascent` Closed-AST `adjacent_no_mid` Why-Not Proofs, and
;;; `CURRENT_SCOPE` vs `NEXT_SCOPE_AFTER_ACTION` Separation.

(import :std/test
        (only-in :std/string/misc string-contains)
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/structural-ast-scope-projector
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/ascent-closed-ast-auditor
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-fold-atomic-store
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-fold-kv-unfold-projector)

(export hierarchical-ast-scope-closure-test)

(def hierarchical-ast-scope-closure-test
  (test-suite "hierarchical-ast-scope-closure"
    (test-case "Sibling LabelText binds composite combobox field and Ascent proves adjacent_no_mid"
      (let* ((lines
              '("RootWebArea 'Create Entry', focused"
                "\t[10] main '', visible"
                "\t\t[11] heading 'Create Entry', visible"
                "\t\t[12] Section '', visible"
                "\t\t\t[13] LabelText '', visible"
                "\t\t\t\tStaticText 'Title'"
                "\t\t\t[14] textbox 'Title', visible"
                "\t\t\t[15] LabelText '', visible"
                "\t\t\t\tStaticText 'Body'"
                "\t\t\t[16] textbox 'Body', visible"
                "\t\t\t[17] checkbox 'Formatting help +', checked='false'"
                "\t\t\tStaticText 'Markdown allowed.'"
                "\t\t\t[18] LabelText '', visible"
                "\t\t\t\tStaticText 'Forum'"
                "\t\t\t\tStaticText '*'"
                "\t\t\t[19] combobox 'alpha' value='alpha', visible"
                "\t\t\t\t[20] textbox 'alpha', visible"
                "\t\t\t[21] button 'Save', visible"))
             (inv (ics-extract-structural-ast-inventory lines))
             (flds (cdr (assq 'fields inv)))
             (doc (make-ics-org-fold-document "doc_form" "Create Entry" 100 "2026-01-01" "t1" "forum" '("outcome_success") '() 60))
             (sec (make-ics-org-fold-section "doc_form" 1 "fill" "Create Entry" lines '() '() "form open"))
             (rows (ics-evaluate-ascent-closed-ast-audit (list (list doc sec 1000))
                     "What field is between \"Body\" and \"Forum\"?" '("Body" "Forum"))))
        (check (length flds) => 3)
        (check (list-ref flds 0) => "Title")
        (check (list-ref flds 1) => "Body")
        (check (and (string-contains (list-ref flds 2) "Forum") #t) => #t)
        (check (pair? rows) => #t)
        (check (car (car rows)) => "ADJACENT_WHY_NOT")
        (check (caddr (car rows)) => "REFUTED_DIRECTLY_ADJACENT")
        (check (and (string-contains (cadddr (car rows)) "Body")
                    (string-contains (cadddr (car rows)) "Forum") #t) => #t)))

    (test-case "Landmark container partitioning separates root notification link from banner links"
      (let* ((lines
              '("RootWebArea 'Inventory Admin', focused"
                "\t[1] navigation '', visible"
                "\t\t[2] link 'SYSTEM', visible"
                "\t[3] button 'System Messages: 1', visible"
                "\t[4] link 'View Details', visible"
                "\tStaticText 'Task scheduled for update.'"
                "\t[5] banner '', visible"
                "\t\t[6] heading 'Products', visible"
                "\t\t[7] link 'admin', visible"))
             (inv (ics-extract-structural-ast-inventory lines))
             (rendered (ics-render-structural-ast-inventory inv max-bpe: 220 phrases: '("View Details"))))
        (check (and (string-contains rendered "STRUCTURAL_AST_SUMMARY:") #t) => #t)
        (check (and (string-contains rendered "[scope:root (1)] | View Details") #t) => #t)
        (check (and (string-contains rendered "[scope:banner:Products (1)]") #t) => #t)))

    (test-case "Strictly nested child text guard prevents sibling-row label bleed onto prior checkbox"
      (let* ((lines
              '("RootWebArea 'Item Config', focused"
                "\t[1] checkbox 'Backordered', checked='false'"
                "\tStaticText 'Order Guide'"
                "\t[2] checkbox 'Plugin Suite', checked='false'"
                "\t\tStaticText 'included'"))
             (inv (ics-extract-structural-ast-inventory lines))
             (chs (cdr (assq 'choices inv))))
        (check (and (string-contains (car chs) "Order Guide") #t) => #f)
        (check (and (string-contains (cadr chs) "included") #t) => #t)))

    (test-case "Empty structural wrappers preserve BM25 invariance, popup menu traversal, ABSENT_FROM_MEMORY, and plain prose identity"
      (let* ((base-lines '("RootWebArea 'Forum'" "button 'Sort by: Hot', expanded=True, haspopup='menu'" "link 'Hot'" "link 'New'" "link 'Top'"))
             (wrapped-lines '("RootWebArea 'Forum'" "  navigation ''" "   button 'Sort by: Hot', expanded=True, haspopup='menu'" "    main ''" "     link 'Hot'" "     link 'New'" "     link 'Top'"))
             (inv (ics-extract-structural-ast-inventory wrapped-lines))
             (opts (cdr (assq 'options inv)))
             (doc0 (make-ics-org-fold-document "d0" "Forum" 100 "2026-01-01" "t1" "forum" '("outcome_success") '() 40))
             (s-base (make-ics-org-fold-section "d0" 0 "open" "Forum" base-lines '() '() ""))
             (s-wrap (make-ics-org-fold-section "d0" 0 "open" "Forum" wrapped-lines '() '() "")))
        (check (length opts) => 4)
        (check (car opts) => "[menu:Sort by: Hot]")
        (check (org-fold-group-atomic-blocks wrapped-lines) => (org-fold-group-atomic-blocks base-lines))
        (check (and (string-contains (org-fold-section-searchable-blob doc0 s-wrap) "navigation ''") #t) => #f)
        (let ((st (make-fresh-unified-org-fold-store)))
          (ics-unified-org-fold-ingest-document! st (make-ics-org-fold-document "d1" "Orders" 100 "2026-01-01" "t1" "cms" '("outcome_success") (list s-wrap) 40))
          (let-values (((ctx _dids _tel) (ics-unified-org-fold-query st "How to select \"Nonexistent Filter\" on Forum?" ctx-budget: 2400)))
            (check (and (string-contains ctx "ABSENT_FROM_MEMORY (never observed):") #t) => #t))))
      ;; Sound closed-world intersection: >140 distractor sections sharing one atom MUST NOT falsely refute an observed 2-atom phrase!
      (let ((st2 (make-fresh-unified-org-fold-store)))
        (let ((target-sec (make-ics-org-fold-section "dt" 0 "edit" "Customer" '("button 'Delete Customer'") '() '() "")))
          (ics-unified-org-fold-ingest-document! st2 (make-ics-org-fold-document "dt" "Target" 10 "2026-01-01" "t1" "cms" '("outcome_success") (list target-sec) 20)))
        (do ((i 1 (fx+ i 1))) ((fx> i 145))
          (let* ((id (string-append "d" (number->string i)))
                 (s  (make-ics-org-fold-section id 0 "view" "List" '("StaticText 'Customer entry'") '() '() "")))
            (ics-unified-org-fold-ingest-document! st2 (make-ics-org-fold-document id "Distractor" (fx+ 10 i) "2026-01-01" "t1" "cms" '("outcome_success") (list s) 10))))
        (let-values (((ctx _dids _tel) (ics-unified-org-fold-query st2 "What is between \"Delete Customer\" and \"Back\"?" ctx-budget: 2400)))
          (check (and (string-contains ctx "ABSENT_FROM_MEMORY (never observed): delete customer") #t) => #f)))
      ;; W3C-ARIA options vs menus separation + combobox sibling modifier attachment:
      (let* ((cb-lines '("RootWebArea 'Search'"
                         "  menubar ''"
                         "    menuitem 'Clothing'"
                         "    menuitem 'Sports'"
                         "  combobox 'Sort By' value='Relevance'"
                         "    option 'Product Name', selected=False"
                         "    option 'Price', selected=False"
                         "    option 'Relevance', selected=True"
                         "  link 'Set Ascending Direction'"))
             (inv (ics-extract-structural-ast-inventory cb-lines))
             (opts (cdr (assq 'options inv)))
             (menus (cdr (assq 'menus inv))))
        (check (length opts) => 5)
        (check (and (member "Set Ascending Direction" opts) #t) => #t)
        (check (and (member "Clothing" opts) #t) => #f)
        (check (and (member "Clothing" menus) #t) => #t))
      (let ((plain (ics-extract-structural-ast-inventory '("用户说：项目代号是星辰计划，预算 50 万元。" "User confirmed the launch date is May 12."))))
        (check plain => '())))))
