;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT & Unit Suite: Pure `:gerbil-ascent` Closed-Scope Non-Membership Proofs
;;; (`WHY_NOT_NONMEMBERSHIP`, `SINGLETON_SCOPE`, `ADJACENT_WHY_NOT`), Transition
;;; Continuity, Cross-Origin Rare-Anchor Recall, and Composite Verified Recovery.

(import :std/test
        (only-in :std/list/list filter)
        (only-in :std/string/misc string-contains)
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-fold-atomic-store
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/structural-ast-scope-projector
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/ascent-closed-ast-auditor
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-fold-lineage-router
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/counterfactual-gotcha-consolidator)

(export closed-option-nonmembership-and-transition-continuity-test)

(def closed-option-nonmembership-and-transition-continuity-test
  (test-suite "closed-scope-nonmembership-and-transition-continuity"

    (test-case "Pure Ascent WHY_NOT_NONMEMBERSHIP refutes absent queried options without false-firing on present ones"
      (let* ((lines '("  combobox 'Sort By' value='Relevance', expanded=False"
                      "    option 'Product Name', selected=False"
                      "    option 'Price', selected=False"
                      "    option 'Relevance', selected=True"))
             (sec  (make-ics-org-fold-section "d1" 3 "select_option(combobox 'Sort By', 'Price')" "Search Results" lines '() '() ""))
             (doc  (make-ics-org-fold-document "d1" "[failure] Sort items" 10 "2025/01/01" "t" "web|a" '("outcome_failure") (list sec) 80))
             (idf  (let ((h (make-hash-table)))
                     (hash-put! h "sort" 60)
                     (hash-put! h "highest" 0)
                     (hash-put! h "rating" 0)
                     (hash-put! h "price" 90)
                     h))
             (r-abs (ics-evaluate-ascent-closed-ast-audit
                      (list (list doc sec 1000))
                      "How many actions to sort by `highest rating`?"
                      '("highest rating") idf-ht: idf))
             (r-ok  (ics-evaluate-ascent-closed-ast-audit
                      (list (list doc sec 1000))
                      "Sort search results by `Price`?"
                      '("Price") idf-ht: idf)))
        (check (ormap (lambda (r) (and (string=? (car r) "WHY_NOT_NONMEMBERSHIP")
                                       (string=? (caddr r) "REFUTED_FALSE_PREMISE")
                                       (and (string-contains (cadddr r) "highest rating") #t)))
                      r-abs) => #t)
        (check (ormap (lambda (r) (string=? (car r) "WHY_NOT_NONMEMBERSHIP")) r-ok) => #f)))

    (test-case "Pure Ascent SINGLETON_SCOPE certifies cardinality-1 scopes without false-firing on multi-member scopes"
      (let* ((lines '("banner 'Alert'"
                      "  link 'View Details'"
                      "navigation 'Main Menu'"
                      "  link 'Dashboard'"
                      "  link 'Catalog'"))
             (sec (make-ics-org-fold-section "e9" 22 "click(button 'Save')" "Products / Admin" lines '() '() ""))
             (doc (make-ics-org-fold-document "e9" "[success] Update attributes" 10 "2025/01/01" "t" "web|admin" '("outcome_success") (list sec) 60))
             (rows-one (ics-evaluate-ascent-closed-ast-audit
                         (list (list doc sec 1000))
                         "What is the second link besides `View Details` in the Alert banner?"
                         '("View Details")))
             (rows-two (ics-evaluate-ascent-closed-ast-audit
                         (list (list doc sec 1000))
                         "What is the second link besides `Dashboard` in the Main Menu?"
                         '("Dashboard"))))
        (check (ormap (lambda (r) (and (string=? (car r) "SINGLETON_SCOPE")
                                       (string=? (caddr r) "ONLY_1_MEMBER_IN_SCOPE")
                                       (and (string-contains (cadddr r) "View Details") #t)))
                      rows-one) => #t)
        (check (ormap (lambda (r) (string=? (car r) "SINGLETON_SCOPE")) rows-two) => #f)))

    (test-case "Pure Ascent closed column-set non-membership suppresses globally present exact controls"
      (let* ((grid-lines '("columnheader 'Search Term'" "columnheader 'Results'" "columnheader 'Uses'"
                           "button 'All Store Views'" "button 'Reload Data'"))
             (s-grid (make-ics-org-fold-section "grd1" 1 "click(link 'Dashboard')" "Dashboard / Admin" grid-lines '() '() ""))
             (d-grid (make-ics-org-fold-document "grd1" "[success] Check grid" 3 "2025/01/01" "t" "web|admin" '("outcome_success") (list s-grid) 60))
             (g-rows (ics-evaluate-ascent-closed-ast-audit
                       (list (list d-grid s-grid 1000))
                       "What metric column is between `Store` and `Results`?"
                       '("Store" "Results")))
             (g-ctrl (ics-evaluate-ascent-closed-ast-audit
                       (list (list d-grid s-grid 1000))
                       "What happens after clicking `Reload Data` on the `Results` grid?"
                       '("Reload Data" "Results"))))
        (check (ormap (lambda (r) (and (string=? (car r) "WHY_NOT_NONMEMBERSHIP")
                                       (string=? (caddr r) "REFUTED_FALSE_PREMISE")
                                       (and (string-contains (cadddr r) "Store") #t)))
                      g-rows) => #t)
        (check (ormap (lambda (r) (and (string=? (car r) "WHY_NOT_NONMEMBERSHIP")
                                       (and (string-contains (cadddr r) "Reload Data") #t)))
                      g-ctrl) => #f)))

    (test-case "Cross-origin rare anchor recall, first-transition minimality, and composite verified recovery"
      (let* ((st  (make-fresh-unified-org-fold-store))
             (s-a (make-ics-org-fold-section "store1" 0 "click(link 'Orders')" "Storefront Orders"
                    '("link 'My Orders'" "StaticText 'Filter orders, I suspect shipping delay'") '() '() ""))
             (s-b (make-ics-org-fold-section "store2" 0 "click(link 'Orders')" "Storefront Orders"
                    '("link 'My Orders'" "StaticText 'Order status'") '() '() ""))
             (s-c (make-ics-org-fold-section "adm1" 5 "select_option(combobox 'Status', 'Suspected Fraud')" "Orders / Admin"
                    '("combobox 'Status'" "  option 'Suspected Fraud', selected=True")
                    '("option 'Suspected Fraud', selected=True") '() "Filtered orders by Suspected Fraud."))
             (s-m0 (make-ics-org-fold-section "sort1" 0 "fill(combobox 'Search', 'case')" "Home"
                     '("combobox 'Search'") '() '() ""))
             (s-m3 (make-ics-org-fold-section "sort1" 3 "select_option(combobox 'Sort By', 'Product Name')" "Search Results"
                     '("combobox 'Sort By'" "  option 'Product Name', selected=True" "link 'Set Ascending Direction'")
                     '("option 'Product Name', selected=True") '() "Default after selecting Product Name is descending."))
             (s-m8 (make-ics-org-fold-section "sort1" 8 "observation: already sorted by Product Name" "Search Results"
                     '("combobox 'Sort By'" "  option 'Product Name', selected=True"
                       "StaticText 'Product Name alphabetically sorted list'")
                     '() '() "Already scrolled.")))
        (ics-unified-org-fold-ingest-document! st (make-ics-org-fold-document "store1" "[success] View orders" 1 "2025/01/01" "t" "web|store" '("outcome_success") (list s-a) 40))
        (ics-unified-org-fold-ingest-document! st (make-ics-org-fold-document "store2" "[success] Check order status" 2 "2025/01/01" "t" "web|store" '("outcome_success") (list s-b) 40))
        (ics-unified-org-fold-ingest-document! st (make-ics-org-fold-document "adm1" "[success] Lookup fraudulent orders" 3 "2025/01/01" "t" "web|admin" '("outcome_success") (list s-c) 60))
        (ics-unified-org-fold-ingest-document! st (make-ics-org-fold-document "sort1" "[failure] Sort by Product Name" 4 "2025/01/01" "t" "web|store" '("outcome_failure") (list s-m0 s-m3 s-m8) 90))
        (let-values (((rdocs _rsecs _idf _phs _ancs)
                      (ics-unified-org-fold-route st "Filter orders by their `Fraud Suspect Resolution` status" top-docs: 4 top-secs: 5)))
          (check (and (assoc "adm1" rdocs) #t) => #t))
        (let-values (((_rd rsecs _idf _phs _ancs)
                      (ics-unified-org-fold-route st "Compare minimum actions sorted by Product Name alphabetically" top-docs: 4 top-secs: 4)))
          (check (and (assoc "sort1#3" rsecs) #t) => #t)))
      (let* ((st  (make-fresh-unified-org-fold-store))
             (f0  (make-ics-org-fold-section "fail1" 0 "click(link 'Catalog')" "Catalog" '("link 'Catalog'") '() '() ""))
             (f1  (make-ics-org-fold-section "fail1" 1 "click(button 'Lookup Item')" "Catalog Items"
                    '("button 'Adobe Creative Cloud'" "StaticText 'Catalog Items lookup'")
                    '("button 'Adobe Creative Cloud'") '() "Only Adobe Creative Cloud is listed in Catalog Items."))
             (p0  (make-ics-org-fold-section "pass1" 0 "click(link 'Hardware')" "Hardware" '("link 'Developer Laptop (Mac)'") '() '() ""))
             (p1  (make-ics-org-fold-section "pass1" 1 "click(link 'Developer Laptop (Mac)')" "Developer Laptop (Mac)"
                    '("heading 'Developer Laptop (Mac)'" "checkbox 'Adobe Photoshop', checked='false'" "button 'Order Now'")
                    '("checkbox 'Adobe Photoshop', checked='false'") '() "Configuring hardware options."))
             (p2  (make-ics-org-fold-section "pass1" 2 "click(button 'Order Now')" "Order Status"
                    '("StaticText 'Order Placed'") '("StaticText 'Order Placed'") '() "Order completed.")))
        (ics-unified-org-fold-ingest-document! st (make-ics-org-fold-document "fail1" "[failure] Order with Adobe Photoshop" 1 "2025/01/01" "t" "portal|sn" '("outcome_failure") (list f0 f1) 80))
        (ics-unified-org-fold-ingest-document! st (make-ics-org-fold-document "pass1" "[success] Order Developer Laptop with Adobe Photoshop" 2 "2025/01/01" "t" "portal|sn" '("outcome_success") (list p0 p1 p2) 100))
        (let-values (((_rd rsecs idf _phs _ancs)
                      (ics-unified-org-fold-route st "I need to add Adobe Photoshop but in Catalog I only see Adobe Creative Cloud" top-docs: 4 top-secs: 5)))
          (let* ((rec (ics-consolidate-counterfactual-gotchas st "I need to add Adobe Photoshop but in Catalog I only see Adobe Creative Cloud" rsecs idf max-witnesses: 2))
                 (ws  (ics-gotcha-consolidation-receipt-admitted-contrasts rec))
                 (txt (ics-render-counterfactual-gotcha-section ws max-bpe: 320)))
            (check (pair? ws) => #t)
            (check (and (string-contains txt "Developer Laptop (Mac)") #t) => #t)
            (check (and (string-contains txt "checkbox 'Adobe Photoshop'") #t) => #t)
            (check (and (string-contains txt "click(button 'Order Now')") #t) => #t)))))))
