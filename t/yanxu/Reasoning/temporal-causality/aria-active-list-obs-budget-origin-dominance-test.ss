;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Uncached Unit & Property Regression Suite #10 — Phase 28 (`Theorems 174a-174f`):
;;;   - W3C-ARIA Active-List Container (`ACTIVE_LIST_CONTAINER`) & Subheading Landmarks
;;;   - Interactive `[combobox:...]` Priority Over Empty-Label Mega-Menus & `NONE` Form Witness
;;;   - Dual-Observation (`NOTE:` + `NEXT_OBS:`) Budget Conservation & Trap-First Gotcha Precedence
;;;   - Origin-Dominance Uncapping & Per-Document Distinct-Transition Diversity
;;;   - Trailing `\boxed{...}` Extraction After Verification Lines

(import :std/test
        (only-in :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-fold-atomic-store
                 make-fresh-unified-org-fold-store
                 make-ics-org-fold-document
                 make-ics-org-fold-section
                 ics-unified-org-fold-ingest-document!
                 org-fold-ci-contains?)
        (only-in :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-fold-lineage-router
                 ics-unified-org-fold-route)
        (only-in :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-fold-kv-unfold-projector
                 ics-unified-org-fold-query)
        (only-in :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/abductive-multiwave-gql-controller
                 ics-extract-aria-ast-role-inventory
                 ics-render-aria-ast-role-inventory)
        (only-in :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/counterfactual-gotcha-consolidator
                 ics-consolidate-counterfactual-gotchas
                 ics-render-counterfactual-gotcha-section
                 ics-gotcha-consolidation-receipt-admitted-contrasts)
        (only-in :tao3k/kontinuum/runtime/inference-context/features/memory-bench/suite-protocol
                 bench-extract-boxed-or-trim))

(export aria-active-list-obs-budget-origin-dominance-test)

(def aria-active-list-obs-budget-origin-dominance-test
  (test-suite "Phase 28: ARIA Active-List, Obs Budget, Origin Dominance & Evidence-First Tests (Theorems 174a-174f)"

    (test-case "Theorem 174a: ACTIVE_LIST_CONTAINER, Subheading Landmark, Combobox > MegaMenu & Empty Form NONE"
      (let* ((sidebar-lines
              '("link 'Account Header'"
                "heading 'Catalog Portal'"
                "strong ''"
                "StaticText 'Featured Showcase'"
                "list ''"
                "listitem ''"
                "link 'Account Home'"
                "link 'Order Archive'"
                "strong ''"
                "StaticText 'Order Archive'"
                "link 'Saved Items'"
                "link 'Address Directory'"
                "heading 'Footer'"
                "menu ''"
                "menuitem 'Cat1'" "menuitem 'Cat2'" "menuitem 'Cat3'" "menuitem 'Cat4'"
                "menuitem 'Cat5'" "menuitem 'Cat6'" "menuitem 'Cat7'" "menuitem 'Cat8'"
                "menuitem 'Cat9'" "menuitem 'Cat10'" "menuitem 'Cat11'"
                "combobox 'Order Criteria'"
                "option 'AlphaName'"
                "option 'CostAsc', selected=True"
                "option 'Relevance'"))
             (inv (ics-extract-aria-ast-role-inventory sidebar-lines))
             (rendered (ics-render-aria-ast-role-inventory inv max-bpe: 220)))
        (check (org-fold-ci-contains? rendered "ACTIVE_LIST_CONTAINER") => #t)
        (check (org-fold-ci-contains? rendered "Account Home | Order Archive [active/strong] | Saved Items") => #t)
        (check (org-fold-ci-contains? rendered "HEADINGS") => #t)
        (check (org-fold-ci-contains? rendered "Featured Showcase") => #t)
        (check (org-fold-ci-contains? rendered "[combobox:Order Criteria]") => #t)
        (check (org-fold-ci-contains? rendered "TEXTBOX_AND_FORM_FIELDS (0): NONE") => #t)))

    (test-case "Theorem 174b: Dual-Observation NOTE+NEXT_OBS Survives Tight Leaf Budget & Trap-First Gotcha"
      (let ((st (make-fresh-unified-org-fold-store)))
        (ics-unified-org-fold-ingest-document!
          st
          (make-ics-org-fold-document
            "fail_q_1" "[failure] Search entries by creator prefix" 100 "2025/01/01" "t1" "forum|localhost:9080"
            '("outcome_failure" "environment_gotcha")
            (list
              (make-ics-org-fold-section
                "fail_q_1" 0 "step_0" "Forum Index"
                '("RootWebArea 'Forum Index'" "link 'Topics'") '() '() "")
              (make-ics-org-fold-section
                "fail_q_1" 1 "fill(searchbox 'Query', 'creator:alice99')" "Topic List"
                '("RootWebArea 'Topic List'" "searchbox 'Query', value='creator:alice99'")
                '() '() "Entered creator:alice99 into searchbox.")
              (make-ics-org-fold-section
                "fail_q_1" 2 "keyboard_press('Enter')" "Search Results"
                '("RootWebArea 'Search Results'" "StaticText 'Zero matches for creator:alice99'")
                '("StaticText 'Zero matches for creator:alice99'") '()
                "Observed zero matches returned for creator:alice99 query syntax."))
            120))
        (let-values (((_docs rsecs idf _phs _ancs)
                      (ics-unified-org-fold-route st "Is searching `creator:{handle}` valid on this forum?" top-docs: 2 top-secs: 3)))
          (let* ((grec (ics-consolidate-counterfactual-gotchas
                         st "Is searching `creator:{handle}` valid on this forum?" rsecs idf max-witnesses: 2))
                 (gtxt (ics-render-counterfactual-gotcha-section
                         (ics-gotcha-consolidation-receipt-admitted-contrasts grec) max-bpe: 140)))
            (check (org-fold-ci-contains? gtxt "EMPIRICAL_FAILURE_TRAP VETOED_FAILED_ACTION") => #t)
            (check (org-fold-ci-contains? gtxt "Zero matches") => #t)))
        (let-values (((ctx _rids _tel)
                      (ics-unified-org-fold-query st "Is searching `creator:{handle}` valid on this forum?"
                                                  ctx-budget: 1800 top-docs: 2 top-secs: 3)))
          (check (org-fold-ci-contains? ctx "NEXT_OBS:") => #t)
          (check (org-fold-ci-contains? ctx "Zero matches") => #t))))

    (test-case "Theorem 174c: Origin-Dominance Uncapping & Distinct-Transition Per-Doc Diversity"
      (let ((st (make-fresh-unified-org-fold-store)))
        (for-each
          (lambda (d) (ics-unified-org-fold-ingest-document! st d))
          (list
            (make-ics-org-fold-document
              "dom_a1" "[success] Bulk update attributes and save" 101 "2025/01/01" "t1" "site|localhost:9083"
              '("outcome_success")
              (list
                (make-ics-org-fold-section "dom_a1" 0 "click(button 'Actions')" "Catalog Grid"
                  '("RootWebArea 'Catalog Grid'" "button 'Actions'" "StaticText 'Update Attributes'") '() '() "")
                (make-ics-org-fold-section "dom_a1" 1 "click(button 'Actions')" "Catalog Grid"
                  '("RootWebArea 'Catalog Grid'" "button 'Actions'" "StaticText 'Update Attributes'") '() '() "")
                (make-ics-org-fold-section "dom_a1" 2 "click(button 'Save')" "Catalog Grid"
                  '("RootWebArea 'Catalog Grid'" "button 'Save'" "StaticText 'Queued confirmation ok'")
                  '("StaticText 'Queued confirmation ok'") '() "Saved bulk attributes."))
              90)
            (make-ics-org-fold-document
              "dom_a2" "[success] Update attributes status" 102 "2025/01/01" "t1" "site|localhost:9083"
              '("outcome_success")
              (list
                (make-ics-org-fold-section "dom_a2" 0 "click(button 'Save')" "Attributes Panel"
                  '("RootWebArea 'Attributes Panel'" "StaticText 'Update Attributes'") '() '() ""))
              50)
            (make-ics-org-fold-document
              "dom_b1" "[success] Unrelated forum page" 103 "2025/01/01" "t1" "site|localhost:9080"
              '("outcome_success")
              (list
                (make-ics-org-fold-section "dom_b1" 0 "click(link 'Home')" "Forum Home"
                  '("RootWebArea 'Forum Home'" "link 'Save'") '() '() ""))
              40)))
        (let-values (((_docs rsecs _idf _phs _ancs)
                      (ics-unified-org-fold-route st "Update Attributes Save confirmation" top-docs: 3 top-secs: 4)))
          (let ((keys (map car rsecs)))
            ;; Distinct-transition diversity admits `dom_a1#2` (`Save`) instead of duplicating `dom_a1#0` + `dom_a1#1`!
            (check (and (member "dom_a1#2" keys) #t) => #t)
            (check (not (and (member "dom_a1#0" keys) (member "dom_a1#1" keys) (not (member "dom_a1#2" keys)))) => #t)))))

    (test-case "Theorem 174d: Trailing \\boxed{...} Extraction After Verification Lines"
      (let* ((resp "1. Checked ACTIVE_LIST_CONTAINER: Account Home | Order Archive [active/strong].\n2. Active ordinal is 2; only 1 item is above it.\n\\boxed{two, Order Archive, Account Home}")
             (ext  (bench-extract-boxed-or-trim resp)))
        (check ext => "two, Order Archive, Account Home")))))
