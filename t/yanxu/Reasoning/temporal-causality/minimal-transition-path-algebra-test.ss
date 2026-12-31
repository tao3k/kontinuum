;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Stage 10 Uncached PBT Suite: Minimal Causal State-Transition Path Algebra,
;;; Closed W3C-ARIA Option-Set Exclusion, and Truthful Landmark Scope Cardinality.

(import :std/test
        (only-in :std/string/misc string-contains string-join)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-minimal-transition-path
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-fold-atomic-store
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/structural-ast-scope-projector
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/ascent-closed-ast-auditor
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/counterfactual-gotcha-consolidator
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-fold-kv-unfold-projector)

(export minimal-transition-path-algebra-test)

(def minimal-transition-path-algebra-test
  (test-suite "minimal-transition-path-algebra"
    (test-case "Pure monoid quotient collapses zero-diff retries and pre-input focus/keystroke subsumption idempotently"
      (let* ((bio-raw '((0 "step_0" "All forums" #f)
                        (1 "click('62')" "All forums" #t)
                        (2 "click('75')" "UserHome" #t)
                        (3 "click(link 'Edit biography')" "Editing biography" #t)
                        (4 "fill(textbox 'Biography', 'Dev')" "Editing biography" #t)
                        (5 "click(button 'Save')" "Editing biography" #t)
                        (6 "click('25')" "Editing biography" #f)
                        (7 "click('258')" "Editing biography" #f)
                        (8 "send_msg_to_user('Done')" "Editing biography" #f)))
             (edit-raw '((0 "step_0" "All forums" #f)
                         (1 "click('62')" "All forums" #t)
                         (2 "click('75')" "UserHome" #t)
                         (3 "click(link 'Edit')" "Editing submission" #t)
                         (4 "click(textbox 'Body')" "Editing submission" #t)
                         (5 "keyboard_press('new line text here')" "Editing submission" #t)
                         (6 "fill(textbox 'Body', 'new line text here')" "Editing submission" #t)
                         (7 "click(button 'Save')" "Submission View" #t)
                         (8 "click('33')" "Submission View" #f)
                         (9 "send_msg_to_user('Done')" "Submission View" #f)))
             (bio-q  (epistemic-compress-minimal-transition-path bio-raw))
             (edit-q (epistemic-compress-minimal-transition-path edit-raw))
             ;; Idempotence check: re-compressing compressed trace is invariant
             (bio-qq (epistemic-compress-minimal-transition-path
                       (map (lambda (e) (list (car e) (cadr e) (if (caddr e) (string-append "A" (number->string (car e))) "SAME") #t)) bio-q))))
        ;; From UserHome (idx >= 3): both Bio update and Edit submission require exactly 3 effective steps!
        (check (length (filter (lambda (e) (>= (car e) 3)) bio-q)) => 3)
        (check (length (filter (lambda (e) (>= (car e) 3)) edit-q)) => 3)
        ;; Strictly length-monotone and idempotent
        (check (<= (length bio-q) (length bio-raw)) => #t)
        (check (<= (length edit-q) (length edit-raw)) => #t)
        (check (length bio-qq) => (length bio-q))))

    (test-case "Ascent closed-AST auditor emits CLOSED_OPTION_SET for matching combobox controls"
      (let* ((sec (make-ics-org-fold-section "d1" 2 "click(button 'Search')" "Results"
                    '("RootWebArea 'Results'"
                      "  combobox 'Sort By' value='Relevance'"
                      "    option 'Product Name', selected=False"
                      "    option 'Price', selected=False"
                      "    option 'Relevance', selected=True"
                      "  link 'Set Ascending Direction'")
                    '() '() ""))
             (doc (make-ics-org-fold-document "d1" "Search products" 100 "2026-01-01" "t1" "shop" '("outcome_success") (list sec) 40))
             (rows (ics-evaluate-ascent-closed-ast-audit (list (list doc sec 1000))
                     "How many actions to sort search results by highest rating?" '())))
        (check (pair? rows) => #t)
        (check (caar rows) => "CLOSED_OPTION_SET")
        (check (and (string-contains (cadddr (car rows)) "Product Name")
                    (string-contains (cadddr (car rows)) "Price")
                    (string-contains (cadddr (car rows)) "Relevance") #t) => #t)))

    (test-case "Ascent closed-AST auditor emits CLOSED_FIELD_BOUNDARY for 1-field home page transitioning to multi-field form"
      (let* ((st (make-fresh-unified-org-fold-store))
             (s0 (make-ics-org-fold-section "f1" 0 "click(link 'pittsburgh')" "pittsburgh"
                   '("RootWebArea 'pittsburgh'" "  searchbox 'Search query'") '() '() ""))
             (s1 (make-ics-org-fold-section "f1" 1 "click(link 'Submit')" "Create submission"
                   '("RootWebArea 'Create submission'" "  searchbox 'Search query'" "  textbox 'Title'" "  textbox 'Body'" "  textbox 'Forum'") '() '() ""))
             (doc (make-ics-org-fold-document "f1" "Post question" 100 "2026-01-01" "t1" "forum" '("outcome_failure") (list s0 s1) 40)))
        (ics-unified-org-fold-ingest-document! st doc)
        (let ((rows (ics-evaluate-ascent-closed-ast-audit (list (list doc s0 1000))
                      "On the home page of a forum, what is the placeholder of the post textbox?" '()
                      sec-by-key: (ics-unified-org-fold-store-section-by-key st))))
          (check (pair? rows) => #t)
          (check (caar rows) => "CLOSED_FIELD_BOUNDARY")
          (check (caddr (car rows)) => "ONLY_1_FIELD_HERE")
          (check (and (string-contains (cadddr (car rows)) "fields(1)")
                      (string-contains (cadddr (car rows)) "Search query") #t) => #t))))

    (test-case "Stage 10C: zero-arity step_0 with non-empty diff is dropped, multi-scope CLOSED_OPTION_SET ranks anchor match first, and main-icon status outranks plain text"
      ;; 1. step_0 with non-empty initial diff (#t) still drops as non-callable baseline
      (let* ((trace '((0 "step_0" "Orders" #t)
                      (1 "click(link 'View')" "Order #303" #t)
                      (2 "fill(textbox 'Comment', 'Ready')" "Order #303" #t)
                      (3 "click(checkbox 'Notify')" "Order #303" #t)
                      (4 "click(button 'Submit')" "Order #303" #t)))
             (q (epistemic-compress-minimal-transition-path trace)))
        (check (length q) => 4)
        (check (caar q) => 1))
      ;; 2. Multi-scope CLOSED_OPTION_SET ranks Search results ahead of unrelated Category page (cap 2)
      (let* ((s-cat (make-ics-org-fold-section "c1" 4 "select_option('Sort By', 'Price')" "Electronics"
                      '("RootWebArea 'Electronics'"
                        "  combobox 'Sort By' value='Price'"
                        "    option 'Position', selected=False"
                        "    option 'Product Name', selected=False"
                        "    option 'Price', selected=True"
                        "  link 'Set Descending Direction'") '() '() ""))
             (s-srch (make-ics-org-fold-section "s1" 2 "click(button 'Search')" "Search results for: 'earphone'"
                       '("RootWebArea 'Search results'"
                         "  combobox 'Sort By' value='Relevance'"
                         "    option 'Product Name', selected=False"
                         "    option 'Price', selected=False"
                         "    option 'Relevance', selected=True"
                         "  link 'Set Ascending Direction'") '() '() ""))
             (d-cat  (make-ics-org-fold-document "c1" "Buy speaker" 100 "2026-01-01" "t1" "shop" '("outcome_failure") (list s-cat) 40))
             (d-srch (make-ics-org-fold-document "s1" "Search earphone" 101 "2026-01-01" "t1" "shop" '("outcome_failure") (list s-srch) 40))
             (rows   (ics-evaluate-ascent-closed-ast-audit (list (list d-cat s-cat 2000) (list d-srch s-srch 1500))
                       "How many actions to display search results sorted by highest rating?" '("search results"))))
        (check (length rows) => 2)
        (check (and (string-contains (cadr (car rows)) "Search results") #t) => #t))
      ;; 3. Main-scoped standalone Unicode PUA status sorts #1 ahead of phrase-matched plain text
      (let* ((lns '("RootWebArea 'Products'"
                    "  StaticText 'Task \"Update attributes for 16 selected products\": 1 item(s) have been scheduled for update.'"
                    "  main ''"
                    "    StaticText '\\ue610'"
                    "    StaticText 'Message is added to queue'"))
             (inv (ics-extract-structural-ast-inventory lns))
             (rendered (ics-render-structural-ast-inventory inv max-bpe: 180 phrases: '("Update attributes"))))
        (check (and (string-contains rendered "#+NAME: ast_inventory") #t) => #t)
        (check (and (string-contains rendered "| status | 1 | [main:icon=\\ue610] 'Message is added to queue' |") #t) => #t)
        (check (< (string-contains rendered "| status |")
                  (or (string-contains rendered "| text |") 99999)) => #t))
      ;; 4. Closed-AST CLOSED_LIST_ORDINAL certifies active ordinal position & exact before/after bounds
      (let* ((s-lst (make-ics-org-fold-section "o1" 1 "click(link 'View Order')" "Order #101"
                      '("RootWebArea 'Order #101'"
                        "  list ''"
                        "    listitem ''"
                        "      link 'My Account'"
                        "    listitem ''"
                        "      strong ''"
                        "        StaticText 'My Orders'"
                        "    listitem ''"
                        "      link 'My Downloadable Products'"
                        "    listitem ''"
                        "      link 'My Wish List'"
                        "    listitem ''"
                        "      link 'Address Book'")
                      '() '() ""))
             (d-lst (make-ics-org-fold-document "o1" "Check order" 100 "2026-01-01" "t1" "shop" '("outcome_success") (list s-lst) 40))
             (lrows (ics-evaluate-ascent-closed-ast-audit (list (list d-lst s-lst 1000))
                      "What tab is three tabs above the active tab?" '())))
        (check (pair? lrows) => #t)
        (check (caar lrows) => "CLOSED_LIST_ORDINAL")
        (check (caddr (car lrows)) => "ACTIVE_POS_2_OF_5")
        (check (and (string-contains (cadddr (car lrows)) "only 1 before: {1:My Account}") #t) => #t)))

    (test-case "Stage 10F: gotcha consolidator enforces CG-1 retrieved-frontier grounding, CG-2 success-dominance precision, and CG-3 closed-world refutation subsumption"
      (let* ((st (make-fresh-unified-org-fold-store))
             ;; Retrieved success doc #1
             (s-ok (make-ics-org-fold-section "ok1" 1 "click(link 'Submit')" "Create submission"
                     '("RootWebArea 'Create submission'" "  textbox 'Title'" "  textbox 'Body'") '() '() "Submitted post"))
             (d-ok (make-ics-org-fold-document "ok1" "Create forum submission" 100 "2026-01-01" "t1" "forum" '("outcome_success") (list s-ok) 40))
             ;; Out-of-frontier failure doc (not present in ranked-secs)
             (s-oof (make-ics-org-fold-section "f_oof" 1 "fill(combobox 'Search catalog', 'widget')" "Catalog"
                      '("RootWebArea 'Catalog'" "  combobox 'Search catalog'") '("No results") '() "Catalog search empty"))
             (d-oof (make-ics-org-fold-document "f_oof" "Search forum catalog widget" 101 "2026-01-01" "t2" "forum" '("outcome_failure") (list s-oof) 40))
             ;; In-frontier failure doc with non-heading, non-loop step
             (s-in1 (make-ics-org-fold-section "f_in" 1 "click(link 'Forums')" "Forums"
                      '("RootWebArea 'Forums'" "  searchbox 'Search query'") '() '() "Browsed forum submission list"))
             (d-in  (make-ics-org-fold-document "f_in" "Browse forum submission" 102 "2026-01-01" "t3" "forum" '("outcome_failure") (list s-in1) 40))
             ;; In-frontier failure doc with explicit repeated loop trap (hf=2)
             (s-lp1 (make-ics-org-fold-section "f_lp" 1 "click(link 'Next Page')" "Page 1"
                      '("RootWebArea 'Page 1'" "  link 'Next Page'") '() '() "Stayed on Page 1"))
             (s-lp2 (make-ics-org-fold-section "f_lp" 2 "click(link 'Next Page')" "Page 1"
                      '("RootWebArea 'Page 1'" "  link 'Next Page'") '() '() "Still Page 1"))
             (d-lp  (make-ics-org-fold-document "f_lp" "Paginate forum Next Page" 103 "2026-01-01" "t4" "forum" '("outcome_failure") (list s-lp1 s-lp2) 40)))
        (ics-unified-org-fold-ingest-document! st d-ok)
        (ics-unified-org-fold-ingest-document! st d-oof)
        (ics-unified-org-fold-ingest-document! st d-in)
        (ics-unified-org-fold-ingest-document! st d-lp)
        ;; CG-1: out-of-frontier failure doc f_oof is never admitted when ranked-secs only contains ok1
        (let ((idf (let ((h (make-hash-table)))
                     (for-each (lambda (w) (hash-put! h w 120))
                               '("search" "forum" "catalog" "widget" "create" "submission" "paginate" "next" "page")) h)))
          (let ((r1 (ics-consolidate-counterfactual-gotchas st "Search forum catalog widget"
                      '(("ok1#1" . 3000)) idf max-witnesses: 2)))
            (check (null? (ics-gotcha-consolidation-receipt-admitted-contrasts r1)) => #t))
          ;; CG-2a: when #1 is outcome_success, non-heading / non-loop failure f_in is suppressed
          (let ((r2 (ics-consolidate-counterfactual-gotchas st "Create forum submission"
                      '(("ok1#1" . 3000) ("f_in#1" . 1200)) idf max-witnesses: 2)))
            (check (null? (ics-gotcha-consolidation-receipt-admitted-contrasts r2)) => #t))
          ;; CG-2b: when #1 is outcome_success, an in-frontier failure with query-matched loop trap (hf=2) IS admitted
          (let ((r3 (ics-consolidate-counterfactual-gotchas st "Paginate forum Next Page"
                      '(("ok1#1" . 3000) ("f_lp#1" . 1800)) idf max-witnesses: 2)))
            (check (length (ics-gotcha-consolidation-receipt-admitted-contrasts r3)) => 1)
            (check (ics-gotcha-contrast-witness-fail-doc-id (car (ics-gotcha-consolidation-receipt-admitted-contrasts r3))) => "f_lp")))
        ;; CG-3: closed-world REFUTED_ABSENT_ON_CURRENT_PAGE subsumes counterfactual_gotcha_rules in projection
        (let* ((st-cw (make-fresh-unified-org-fold-store))
               (c0 (make-ics-org-fold-section "cw1" 0 "click(link 'pittsburgh')" "pittsburgh"
                     '("RootWebArea 'pittsburgh'" "  searchbox 'Search query'") '() '() ""))
               (c1 (make-ics-org-fold-section "cw1" 1 "click(link 'Submit')" "Create submission"
                     '("RootWebArea 'Create submission'" "  searchbox 'Search query'" "  textbox 'Title'" "  textbox 'Body'" "  textbox 'Forum'") '() '() ""))
               (dcw (make-ics-org-fold-document "cw1" "Post question" 100 "2026-01-01" "t1" "forum" '("outcome_failure") (list c0 c1) 40)))
          (ics-unified-org-fold-ingest-document! st-cw dcw)
          (let-values (((proj _dids _stats)
                        (ics-unified-org-fold-query st-cw
                          "On the home page of a forum, what is the placeholder of the post textbox?")))
            (check (and (string-contains proj "ONLY_1_FIELD_HERE") #t) => #t)
            (check (not (string-contains proj "counterfactual_gotcha_rules")) => #t))
          ;; Non-textbox query must NOT false-fire CLOSED_FIELD_BOUNDARY
          (let ((rows-nf (ics-evaluate-ascent-closed-ast-audit (list (list dcw c0 1000))
                           "Is searching for author:alice a good approach?" '()
                           sec-by-key: (ics-unified-org-fold-store-section-by-key st-cw))))
            (check (null? rows-nf) => #t)))
        ;; Closed-AST ADJACENT_WHY_NOT also certifies ordered W3C-ARIA columnheaders (e.g. Store -> Results)
        (let* ((s-col (make-ics-org-fold-section "g1" 2 "click(link 'Search Terms')" "Search Terms / Magento"
                        '("RootWebArea 'Search Terms'"
                          "  columnheader 'Search Query'"
                          "  columnheader 'Store'"
                          "  columnheader 'Results'"
                          "  columnheader 'Uses'") '() '() ""))
               (d-col (make-ics-org-fold-document "g1" "Top search terms" 100 "2026-01-01" "t1" "cms" '("outcome_failure") (list s-col) 40))
               (crows (ics-evaluate-ascent-closed-ast-audit (list (list d-col s-col 1000))
                        "In the Search Terms Report grid, what column is shown between Store and Results?" '("Store" "Results"))))
          (let ((joined (string-join (map cadddr crows) "\n")))
            (check (pair? crows) => #t)
            (check (caar crows) => "ADJACENT_WHY_NOT")
            (check (and (string-contains joined "'Store' and 'Results' are directly adjacent") #t) => #t)))))))
