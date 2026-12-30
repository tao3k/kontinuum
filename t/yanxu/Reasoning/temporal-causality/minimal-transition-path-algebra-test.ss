;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Stage 10 Uncached PBT Suite: Minimal Causal State-Transition Path Algebra,
;;; Closed W3C-ARIA Option-Set Exclusion, and Truthful Landmark Scope Cardinality.

(import :std/test
        (only-in :std/string/misc string-contains)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-minimal-transition-path
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-fold-atomic-store
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/structural-ast-scope-projector
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/ascent-closed-ast-auditor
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
          (check (and (string-contains (cadddr (car rows)) "ONLY has 1 textbox")
                      (string-contains (cadddr (car rows)) "Search query") #t) => #t))))))
