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

    (test-case "Pure Ascent closed-AST auditor emits WHY_NOT_NONMEMBERSHIP & ACTIVE_ORDINAL over grammar-projected closed option scopes"
      (let* ((sec (make-ics-org-fold-section "d1" 2 "click(button 'Search')" "Results"
                    '("RootWebArea 'Results'"
                      "  combobox 'Sort By' value='Relevance'"
                      "    option 'Product Name', selected=False"
                      "    option 'Price', selected=False"
                      "    option 'Relevance', selected=True"
                      "  link 'Set Ascending Direction'")
                    '() '() ""))
             (doc (make-ics-org-fold-document "d1" "Search products" 100 "2026-01-01" "t1" "shop" '("outcome_success") (list sec) 40))
             (idf (let ((h (make-hash-table))) (hash-put! h "sort" 60) (hash-put! h "highest" 0) (hash-put! h "rating" 0) h))
             (rows (ics-evaluate-ascent-closed-ast-audit (list (list doc sec 1000))
                     "How many actions to sort search results by highest rating?" '("highest rating") idf-ht: idf)))
        (check (pair? rows) => #t)
        (check (ormap (lambda (r) (and (string=? (car r) "WHY_NOT_NONMEMBERSHIP")
                                       (string=? (caddr r) "REFUTED_FALSE_PREMISE")
                                       (and (string-contains (cadddr r) "Product Name")
                                            (string-contains (cadddr r) "Price")
                                            (string-contains (cadddr r) "Relevance") #t)))
                      rows) => #t)))

    (test-case "Pure Ascent closed-AST auditor emits SUCCESSOR_BOUNDARY when successor scope introduces absent member kinds"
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
          (check (ormap (lambda (r) (and (string=? (car r) "SUCCESSOR_BOUNDARY")
                                         (string=? (caddr r) "ABSENT_BEFORE_SUCCESSOR")))
                        rows) => #t))))

    (test-case "Minimal transition path, grammar-driven AST inventory, and pure Ascent ACTIVE_ORDINAL closure"
      ;; 1. step_0 with non-empty initial diff (#t) still drops as baseline
      (let* ((trace '((0 "step_0" "Orders" #t)
                      (1 "click(link 'View')" "Order #303" #t)
                      (2 "fill(textbox 'Comment', 'Ready')" "Order #303" #t)
                      (3 "click(checkbox 'Notify')" "Order #303" #t)
                      (4 "click(button 'Submit')" "Order #303" #t)))
             (q (epistemic-compress-minimal-transition-path trace)))
        (check (length q) => 4)
        (check (caar q) => 1))
      ;; 2. Grammar-projected AST inventory renders native OrgTable (`#+NAME: ast_inventory`)
      (let* ((lns '("RootWebArea 'Products'"
                    "  status 'Message is added to queue'"
                    "  StaticText 'Task scheduled for update.'"))
             (inv (ics-extract-structural-ast-inventory lns))
             (rendered (ics-render-structural-ast-inventory inv max-bpe: 180 phrases: '("Message"))))
        (check (and (string-contains rendered "#+NAME: ast_inventory") #t) => #t)
        (check (and (string-contains rendered "Message is added to queue") #t) => #t))
      ;; 3. Pure Ascent `ACTIVE_ORDINAL` certifies exact 1-based ordinal in any closed grammar scope
      (let* ((s-lst (make-ics-org-fold-section "o1" 1 "click(link 'View Order')" "Order #101"
                      '("RootWebArea 'Order #101'"
                        "  tablist 'Account'"
                        "    tab 'My Account'"
                        "    tab 'My Orders', selected=True"
                        "    tab 'My Downloadable Products'"
                        "    tab 'My Wish List'"
                        "    tab 'Address Book'")
                      '() '() ""))
             (d-lst (make-ics-org-fold-document "o1" "Check order" 100 "2026-01-01" "t1" "shop" '("outcome_success") (list s-lst) 40))
             (lrows (ics-evaluate-ascent-closed-ast-audit (list (list d-lst s-lst 1000))
                      "What tab is three tabs above the active tab My Orders?" '("My Orders"))))
        (check (pair? lrows) => #t)
        (check (ormap (lambda (r) (and (string=? (car r) "ACTIVE_ORDINAL")
                                       (string=? (caddr r) "ACTIVE_POS_2_OF_5")))
                      lrows) => #t)))

    (test-case "Gotcha consolidator enforces CG-1 retrieved-frontier grounding, CG-2 success-dominance precision, and CG-3 closed-world refutation subsumption"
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
            (check (and (string-contains proj "ABSENT_BEFORE_SUCCESSOR") #t) => #t)
            (check (not (string-contains proj "counterfactual_gotcha_rules")) => #t))
          ;; Non-textbox query must NOT false-fire SUCCESSOR_BOUNDARY
          (let ((rows-nf (ics-evaluate-ascent-closed-ast-audit (list (list dcw c0 1000))
                           "Is searching for author:alice a good approach?" '()
                           sec-by-key: (ics-unified-org-fold-store-section-by-key st-cw))))
            (check (null? rows-nf) => #t)))
        ;; Closed-AST ADJACENT_WHY_NOT also certifies ordered columnheaders (e.g. Store -> Results)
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
            (check (ormap (lambda (r) (string=? (car r) "ADJACENT_WHY_NOT")) crows) => #t)
            (check (and (string-contains joined "0 elements between Store and Results") #t) => #t)))))))
