;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Closed Option-Set Non-Membership, Transition Minimality & Recovery Continuity PBT Suite:
;;;   1. Typed sibling control tagging (`[link:...]`) preserves sibling toggle while keeping
;;;      closed combobox option cardinality exact (`ONLY_3_OPTIONS`, not 4);
;;;   2. Preceding `StaticText` -> synthetic-ID combobox label binding (`[combobox:Status]`
;;;      with 12 options admitted by `CLOSED_OPTION_SET` max=20);
;;;   3. Local-window closed option-set non-membership (`OPTION_ABSENT_FROM_CLOSED_SET`)
;;;      refutes disjoint rare or OOV queries with ZERO false refutation on valid queries;
;;;   4. OOV prefix-stem matching + rare-anchor base-domain cross-origin recall +
;;;      first-transition minimality in `org-fold-lineage-router`;
;;;   5. Composite destination recovery action in `counterfactual-gotcha-consolidator`
;;;      preserves destination-page matched interactive controls and follow-up action.

(import :std/test
        (only-in :std/string/misc string-contains)
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-fold-atomic-store
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-fold-lineage-router
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/structural-ast-scope-projector
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/ascent-closed-ast-auditor
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/counterfactual-gotcha-consolidator
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-fold-kv-unfold-projector)

(export closed-option-nonmembership-and-transition-continuity-test)

(def closed-option-nonmembership-and-transition-continuity-test
  (test-suite "Closed Option-Set Non-Membership, Transition Minimality & Recovery Continuity"

    (test-case "Sibling link tagged as [link:...] excluded from closed combobox cardinality; StaticText binds opaque combobox ID"
      (let* ((lines '("  StaticText 'Sort By'"
                      "  combobox 'Sort By' value='Price', expanded=False"
                      "    option 'Product Name', selected=False"
                      "    option 'Price', selected=True"
                      "    option 'Relevance', selected=False"
                      "  link 'Set Ascending Direction', clickable, visible"))
             (inv   (ics-extract-structural-ast-inventory lines))
             (opts  (cdr (assq 'options inv))))
        (check (and (member "[combobox:Sort By]" opts) #t) => #t)
        (check (and (member "[link:Set Ascending Direction]" opts) #t) => #t)
        (let* ((lines2 (append lines '("  combobox 'Show' value='12', expanded=False"
                                       "    option '12', selected=True"
                                       "    option '24', selected=False"
                                       "    option '36', selected=False")))
               (sec  (make-ics-org-fold-section "d1" 3 "select_option(combobox 'Sort By', 'Price')" "Search Results" lines2 '() '() ""))
               (doc  (make-ics-org-fold-document "d1" "[failure] Sort items" 10 "2025/01/01" "t" "web|a" '("outcome_failure") (list sec) 80))
               (idf  (let ((h (make-hash-table)))
                       (hash-put! h "sorted" 60)
                       (hash-put! h "sorting" 440)
                       (hash-put! h "highest" 180)
                       (hash-put! h "rating" 46)
                       (hash-put! h "price" 90)
                       (hash-put! h "product" 80)
                       (hash-put! h "name" 80)
                       (hash-put! h "same" 120)
                       (hash-put! h "number" 120)
                       (hash-put! h "shown" 180)
                       (hash-put! h "below" 160)
                       (hash-put! h "switching" 180)
                       (hash-put! h "toggling" 180)
                       (hash-put! h "versus" 0)
                       (hash-put! h "impossible" 0)
                       h))
               ;; Disjoint rare query ("highest rating", medium-IDF rating=46) -> OPTION_ABSENT_FROM_CLOSED_SET
               (r-abs (ics-evaluate-ascent-closed-ast-audit
                        (list (list doc sec 1000))
                        "How many actions to display search results sorted by highest rating first?"
                        '() idf-ht: idf))
               ;; Valid existing options query with deduplicated second occurrence ("sorting ... impossible") -> ONLY_3_OPTIONS
               (r-ok  (ics-evaluate-ascent-closed-ast-audit
                        (list (list doc sec 1000))
                        "Compare search results sorted by highest price first versus sorted by product name alphabetically. C. They need the same number of actions. D. Sorting by product name alphabetically is impossible."
                        '() idf-ht: idf))
               ;; Repeated option word ("price range ... Sort By control to Price") + numeric combobox Show vs "shown" -> ZERO false refutation!
               (r-rep (ics-evaluate-ascent-closed-ast-audit
                        (list (list doc sec 1000))
                        "Find the price range on the search results shown below. Is switching the Sort By control to Price and toggling the sort direction my best option?"
                        '("Sort By" "Price") idf-ht: idf)))
          (check (pair? r-abs) => #t)
          (check (list-ref (car r-abs) 2) => "OPTION_ABSENT_FROM_CLOSED_SET")
          (check (and (string-contains (list-ref (car r-abs) 3) "ONLY 3 options") #t) => #t)
          (check (and (string-contains (list-ref (car r-abs) 3) "rating") #t) => #t)
          (check (pair? r-ok) => #t)
          (check (list-ref (car r-ok) 2) => "ONLY_3_OPTIONS")
          (check (and (string-contains (list-ref (car r-ok) 3) "ONLY 3 options") #t) => #t)
          (check (ormap (lambda (r) (string=? (list-ref r 2) "OPTION_ABSENT_FROM_CLOSED_SET")) r-rep) => #f))))

    (test-case "StaticText binds opaque synthetic-ID combobox, skips empty placeholder option '', and emits full quoted anchor"
      (let* ((lines '("  StaticText 'Status'"
                      "  combobox 'notice-RF1IG0N', visible, expanded=False"
                      "    option '', selected=False"
                      "    option 'Canceled', selected=False"
                      "    option 'Closed', selected=False"
                      "    option 'Complete', selected=False"
                      "    option 'Suspected Fraud', selected=False"
                      "    option 'On Hold', selected=False"
                      "    option 'Payment Review', selected=False"
                      "    option 'PayPal Canceled Reversal', selected=False"
                      "    option 'PayPal Reversed', selected=False"
                      "    option 'Pending', selected=False"
                      "    option 'Pending Payment', selected=False"
                      "    option 'Pending PayPal', selected=False"
                      "    option 'Processing', selected=False"))
             (inv   (ics-extract-structural-ast-inventory lines))
             (opts  (cdr (assq 'options inv))))
        (check (and (member "[combobox:Status]" opts) #t) => #t)
        (let* ((sec (make-ics-org-fold-section "e9" 5 "click(button 'Filters')" "Orders / Admin" lines '() '() ""))
               (doc (make-ics-org-fold-document "e9" "[success] Lookup suspected fraud orders" 10 "2025/01/01" "t" "web|admin" '("outcome_success") (list sec) 80))
               (idf (let ((h (make-hash-table)))
                      (hash-put! h "status" 60)
                      (hash-put! h "fraud" 320)
                      (hash-put! h "suspect" 0)
                      (hash-put! h "resolution" 0)
                      h))
               (rows (ics-evaluate-ascent-closed-ast-audit
                       (list (list doc sec 1000))
                       "Filter orders by their `Fraud Suspect Resolution` status."
                       '("Fraud Suspect Resolution") idf-ht: idf)))
          (check (pair? rows) => #t)
          (check (list-ref (car rows) 2) => "OPTION_ABSENT_FROM_CLOSED_SET")
          (check (and (string-contains (list-ref (car rows) 3) "ONLY 12 options") #t) => #t)
          (check (and (string-contains (list-ref (car rows) 3) "Fraud Suspect Resolution") #t) => #t)
          (check (and (string-contains (list-ref (car rows) 3) "resolution") #t) => #t))))

    (test-case "OOV prefix matching, rare-anchor base-domain cross-origin recall, and first-transition minimality"
      (let* ((st  (make-fresh-unified-org-fold-store))
             ;; Storefront docs on web|store (majority domain, one distractor mentioning non-OOV `suspect`)
             (s-a (make-ics-org-fold-section "store1" 0 "click(link 'Orders')" "Storefront Orders"
                    '("link 'My Orders'" "StaticText 'Filter orders, I suspect shipping delay'") '() '() ""))
             (s-b (make-ics-org-fold-section "store2" 0 "click(link 'Orders')" "Storefront Orders"
                    '("link 'My Orders'" "StaticText 'Order status'") '() '() ""))
             ;; Admin doc on sibling origin web|admin with Suspected Fraud (inflected `suspected` + `fraud`)
             (s-c (make-ics-org-fold-section "adm1" 5 "select_option(combobox 'Status', 'Suspected Fraud')" "Orders / Admin"
                    '("StaticText 'Status'" "combobox 'notice-RF1IG0N'" "option 'Suspected Fraud', selected=True")
                    '("option 'Suspected Fraud', selected=True") '() "Filtered orders by Suspected Fraud."))
             ;; Multi-step doc testing first-transition minimality (#3 vs #8)
             (s-m0 (make-ics-org-fold-section "sort1" 0 "fill(combobox 'Search', 'case')" "Home"
                     '("combobox 'Search'") '() '() ""))
             (s-m3 (make-ics-org-fold-section "sort1" 3 "select_option(combobox 'Sort By', 'Product Name')" "Search Results"
                     '("combobox 'Sort By'" "option 'Product Name', selected=True" "link 'Set Ascending Direction'")
                     '("option 'Product Name', selected=True") '() "Default after selecting Product Name is descending."))
             (s-m8 (make-ics-org-fold-section "sort1" 8 "observation: already sorted by Product Name" "Search Results"
                     '("combobox 'Sort By'" "option 'Product Name', selected=True" "link 'Set Descending Direction'"
                       "StaticText 'Product Name alphabetically sorted list'")
                     '("StaticText 'next page'") '() "Already scrolled.")))
        (ics-unified-org-fold-ingest-document! st (make-ics-org-fold-document "store1" "[success] View orders" 1 "2025/01/01" "t" "web|store" '("outcome_success") (list s-a) 40))
        (ics-unified-org-fold-ingest-document! st (make-ics-org-fold-document "store2" "[success] Check order status" 2 "2025/01/01" "t" "web|store" '("outcome_success") (list s-b) 40))
        (ics-unified-org-fold-ingest-document! st (make-ics-org-fold-document "adm1" "[success] Lookup fraudulent orders" 3 "2025/01/01" "t" "web|admin" '("outcome_success") (list s-c) 60))
        (ics-unified-org-fold-ingest-document! st (make-ics-org-fold-document "sort1" "[failure] Sort by Product Name" 4 "2025/01/01" "t" "web|store" '("outcome_failure") (list s-m0 s-m3 s-m8) 90))
        ;; 1) Cross-origin rare anchor recall finds adm1 despite web|store majority
        (let-values (((rdocs _rsecs _idf _phs _ancs)
                      (ics-unified-org-fold-route st "Filter orders by their `Fraud Suspect Resolution` status" top-docs: 4 top-secs: 5)))
          (check (and (assoc "adm1" rdocs) #t) => #t))
        ;; 2) First-transition minimality prefers sort1#3 (earliest select_option with +DIFF) over sort1#8
        (let-values (((_rd rsecs _idf _phs _ancs)
                      (ics-unified-org-fold-route st "Compare minimum actions sorted by Product Name alphabetically" top-docs: 4 top-secs: 4)))
          (check (and (assoc "sort1#3" rsecs) #t) => #t))))

    (test-case "Composite verified destination recovery preserves destination-page interactive control and follow-up action"
      (let* ((st  (make-fresh-unified-org-fold-store))
             (f0  (make-ics-org-fold-section "fail1" 0 "click(link 'Catalog')" "Catalog"
                    '("link 'Catalog'") '() '() ""))
             (f1  (make-ics-org-fold-section "fail1" 1 "click(button 'Lookup Item')" "Catalog Items"
                    '("button 'Adobe Creative Cloud'" "StaticText 'Catalog Items lookup'")
                    '("button 'Adobe Creative Cloud'") '() "Only Adobe Creative Cloud is listed in Catalog Items."))
             (p0  (make-ics-org-fold-section "pass1" 0 "click(link 'Hardware')" "Hardware"
                    '("link 'Developer Laptop (Mac)'") '() '() ""))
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
            (check (and (string-contains txt "click(button 'Order Now')") #t) => #t)))))

    (test-case "Closed scope link cardinality certifies singleton container link without false-positive on multi-link scopes"
      (let* ((lines '("link 'View Details'"
                      "navigation 'Main Menu'"
                      "  link 'Dashboard'"
                      "  link 'Catalog'"))
             (sec (make-ics-org-fold-section "e9" 22 "click(button 'Save')" "Products / Admin" lines '() '() ""))
             (doc (make-ics-org-fold-document "e9" "[success] Update attributes" 10 "2025/01/01" "t" "web|admin" '("outcome_success") (list sec) 60))
             (rows-one (ics-evaluate-ascent-closed-ast-audit
                         (list (list doc sec 1000))
                         "What is the second link besides `View Details` in the top banner?"
                         '("View Details")))
             (rows-two (ics-evaluate-ascent-closed-ast-audit
                         (list (list doc sec 1000))
                         "What is the second link besides `Dashboard` in the menu?"
                         '("Dashboard"))))
        (check (ormap (lambda (r) (and (string=? (car r) "CLOSED_SCOPE_CARDINALITY")
                                       (string=? (list-ref r 2) "ONLY_1_LINK_IN_SCOPE")
                                       (and (string-contains (list-ref r 3) "View Details") #t)))
                      rows-one) => #t)
        (check (ormap (lambda (r) (string=? (car r) "CLOSED_SCOPE_CARDINALITY")) rows-two) => #f)))

    (test-case "Canonical closed option-set deduplication collapses within-doc [selected=...] repeats while preserving cross-doc corroboration with outcome_success first"
      (let* ((l-sel1 '("  combobox 'Sort By' value='Price', expanded=False"
                       "    option 'Product Name', selected=False"
                       "    option 'Price', selected=True"
                       "    option 'Relevance', selected=False"))
             (l-sel2 '("  combobox 'Sort By' value='Relevance', expanded=False"
                       "    option 'Product Name', selected=False"
                       "    option 'Price', selected=False"
                       "    option 'Relevance', selected=True"))
             (sf1 (make-ics-org-fold-section "fail-doc" 2 "select_option(combobox 'Sort By', 'Price')" "Search Results" l-sel1 '() '() ""))
             (sf2 (make-ics-org-fold-section "fail-doc" 5 "select_option(combobox 'Sort By', 'Relevance')" "Search Results" l-sel2 '() '() ""))
             (sp  (make-ics-org-fold-section "pass-doc" 2 "select_option(combobox 'Sort By', 'Relevance')" "Search Results" l-sel2 '() '() ""))
             (df  (make-ics-org-fold-document "fail-doc" "[failure] Sort items" 10 "2025/01/01" "t" "web|a" '("outcome_failure") (list sf1 sf2) 60))
             (dp  (make-ics-org-fold-document "pass-doc" "[success] Sort items" 11 "2025/01/01" "t" "web|a" '("outcome_success") (list sp) 60))
             (idf (let ((h (make-hash-table)))
                    (hash-put! h "sorted" 60) (hash-put! h "highest" 180) (hash-put! h "rating" 240) h))
             (rows (ics-evaluate-ascent-closed-ast-audit
                     (list (list df sf1 1000) (list df sf2 1000) (list dp sp 1000))
                     "How many actions to display search results sorted by highest rating first?"
                     '() idf-ht: idf))
             (opt-rows (filter (lambda (r) (string=? (car r) "CLOSED_OPTION_SET")) rows)))
        ;; Two frames from fail-doc collapse into 1; independent pass-doc corroboration retained & ranked first!
        (check (length opt-rows) => 2)
        (check (and (string-contains (list-ref (car opt-rows) 1) "pass-doc#2") #t) => #t)
        (check (and (string-contains (list-ref (cadr opt-rows) 1) "fail-doc#") #t) => #t)))

    (test-case "Closed column-set non-membership and multi-phrase page-anchor reserve certify absent table columns"
      (let* ((st (make-fresh-unified-org-fold-store))
             (ship-lines '("button 'Add Tracking Number'"
                           "columnheader 'Carrier'" "columnheader 'Title'" "columnheader 'Number'"
                           "columnheader 'Action'" "columnheader 'Product'"))
             (ord-lines  '("columnheader 'Order #'" "columnheader 'Date'" "columnheader 'Order Total'"
                           "columnheader 'Status'" "columnheader 'Action'"))
             (s-sh1 (make-ics-org-fold-section "ship1" 1 "click(button 'Add Tracking Number')" "New Shipment" ship-lines '("button 'Add Tracking Number'") '() ""))
             (s-sh2 (make-ics-org-fold-section "ship1" 2 "fill(textbox 'Number', '123')" "New Shipment" ship-lines '() '() ""))
             (s-ord (make-ics-org-fold-section "ord1" 2 "click(link 'My Orders')" "My Orders" ord-lines '("columnheader 'Order #'") '() "")))
        (ics-unified-org-fold-ingest-document! st (make-ics-org-fold-document "ship1" "[success] Add tracking number shipment" 1 "2025/01/01" "t" "web|shop" '("outcome_success") (list s-sh1 s-sh2) 80))
        (ics-unified-org-fold-ingest-document! st (make-ics-org-fold-document "ord1" "[success] Check My Orders history" 2 "2025/01/01" "t" "web|shop" '("outcome_success") (list s-ord) 80))
        (let-values (((_rd rsecs idf phs _ancs)
                      (ics-unified-org-fold-route st "In the `My Orders` table, what column appears to the left of `Tracking Number`?" top-docs: 4 top-secs: 4)))
          (check (ormap (lambda (pr) (string=? (car pr) "ord1#2")) rsecs) => #t)
          (let* ((rows (ics-evaluate-ascent-closed-ast-audit
                         (list (list (hash-ref (ics-unified-org-fold-store-doc-by-id st) "ord1") s-ord 1000))
                         "In the `My Orders` table, what column appears to the left of `Tracking Number`?"
                         phs idf-ht: idf)))
            (check (ormap (lambda (r) (and (string=? (car r) "CLOSED_COLUMN_SET")
                                           (string=? (list-ref r 2) "COLUMN_ABSENT_FROM_CLOSED_SET")
                                           (and (string-contains (list-ref r 3) "Tracking Number") #t)))
                          rows) => #t))
          ;; Also verify exact-column match triggers CLOSED_COLUMN_SET when another quoted column is absent,
          ;; even when an unrelated button contains the absent column name as a substring (`All Store Views`),
          ;; while an exact button/link label match (`Reload Data`) is NOT falsely flagged as an absent column.
          (let* ((grid-lines '("columnheader 'Search Term'" "columnheader 'Results'" "columnheader 'Uses'"
                               "button 'All Store Views'" "button 'Reload Data'"
                               "menu 'Filters'" "  menuitem 'Edit personal filters'"))
                 (s-grid (make-ics-org-fold-section "grd1" 1 "click(link 'Dashboard')" "Dashboard / Admin" grid-lines '() '() ""))
                 (d-grid (make-ics-org-fold-document "grd1" "[success] Check grid" 3 "2025/01/01" "t" "web|admin" '("outcome_success") (list s-grid) 60))
                 (g-rows (ics-evaluate-ascent-closed-ast-audit
                           (list (list d-grid s-grid 1000))
                           "What metric column is between `Store` and `Results`?"
                           '("Store" "Results") idf-ht: idf))
                 (g-ctrl (ics-evaluate-ascent-closed-ast-audit
                           (list (list d-grid s-grid 1000))
                           "What happens after clicking `Reload Data` on the `Results` grid?"
                           '("Reload Data" "Results") idf-ht: idf))
                 (g-menu (ics-evaluate-ascent-closed-ast-audit
                           (list (list d-grid s-grid 1000))
                           "In `Filters`, excluding `Edit personal filters`, what items appear?"
                           '("Filters" "Edit personal filters") idf-ht: idf)))
            (check (ormap (lambda (r) (and (string=? (car r) "CLOSED_COLUMN_SET")
                                           (string=? (list-ref r 2) "COLUMN_ABSENT_FROM_CLOSED_SET")
                                           (and (string-contains (list-ref r 3) "Store") #t)))
                          g-rows) => #t)
            (check (ormap (lambda (r) (string=? (car r) "CLOSED_COLUMN_SET")) g-ctrl) => #f)
            (check (ormap (lambda (r) (string=? (car r) "CLOSED_COLUMN_SET")) g-menu) => #f)))))

    (test-case "Prefix-stem intra-doc action heading recall surfaces inflected protocol transitions"
      (let* ((st (make-fresh-unified-org-fold-store))
             (w0 (make-ics-org-fold-section "work1" 0 "step_0" "Private Task" '("StaticText 'Task'") '() '() ""))
             (w1 (make-ics-org-fold-section "work1" 1 "click(link 'Agent Workload Balancing')" "Company Protocols"
                   '("StaticText 'Identify busiest agent using Reports and reassign Problems'")
                   '("heading 'Steps for Agent Workload Balancing'") '() "Protocol specifies Reports and Problems."))
             (w2 (make-ics-org-fold-section "work1" 2 "tab_focus(0)" "Private Task"
                   '("StaticText 'Rebalance workload for problems assigned to agents'")
                   '("StaticText 'Rebalance workload'") '() "To rebalance workload between agents.")))
        (ics-unified-org-fold-ingest-document! st (make-ics-org-fold-document "work1" "[success] Balance workload between agents" 2 "2025/01/01" "t" "portal|sn" '("outcome_success") (list w0 w1 w2) 80))
        (let-values (((_rd rsecs _idf _phs _ancs)
                      (ics-unified-org-fold-route st "How to rebalance workload between agents by reassigning problems?" top-docs: 2 top-secs: 6)))
          (check (ormap (lambda (pr) (string=? (car pr) "work1#1")) rsecs) => #t))))

    (test-case "Exact prefix-measured L2 budget prevents tail guillotine of final chronological leaf"
      (let* ((st (make-fresh-unified-org-fold-store))
             (pad-lines (list "heading 'Catalog Grid'" "columnheader 'ID'" "columnheader 'Name'" "columnheader 'SKU'"
                              "StaticText 'Alpha Beta Gamma Delta Epsilon Zeta Eta Theta Iota Kappa Lambda Mu Nu Xi'"))
             (gold-lines '("StaticText '\\ue62d'"
                           "StaticText 'Message is added to queue'"
                           "StaticText 'Task Update attributes scheduled'")))
        (for-each
          (lambda (k)
            (let* ((did (string-append "doc" (number->string k)))
                   (s0  (make-ics-org-fold-section did 0 "click(button 'Filter')" "Catalog Products" pad-lines '("StaticText 'Filter'") '() "Filtering catalog rows for update.")))
              (ics-unified-org-fold-ingest-document! st (make-ics-org-fold-document did (string-append "[success] Update catalog batch " (number->string k)) k "2025/01/01" "t" "web|admin" '("outcome_success") (list s0) 90))))
          '(1 2 3 4 5))
        (let ((s-last (make-ics-org-fold-section "zlast" 22 "click(button 'Save')" "Products Admin" gold-lines gold-lines '() "")))
          (ics-unified-org-fold-ingest-document! st (make-ics-org-fold-document "zlast" "[success] Save updated attributes queue" 99 "2025/01/01" "t" "web|admin" '("outcome_success") (list s-last) 90)))
        (let-values (((ctx _rd meta)
                      (ics-unified-org-fold-query st "What confirmation banner appears after clicking Save on updated attributes?"
                                                  ctx-budget: 1800 l0-cap-bpe: 120 top-docs: 5 top-secs: 6)))
          (check (and (string-contains ctx "Message is added to queue") #t) => #t)
          (check (<= (cdr (assq 'context-tokens meta)) 1800) => #t))))))
