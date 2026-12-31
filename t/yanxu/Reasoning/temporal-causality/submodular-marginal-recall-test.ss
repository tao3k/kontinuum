;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Stage 9 PBT Suite:
;;;   1. Greedy Submodular Marginal-Gain Multi-Facet Recall (comparative entities),
;;;   2. Intra-Doc Action-Heading & Post-Transition Recall (`click(Save)` & `idx+1` initialism),
;;;   3. Multi-Section `doc.title` Protocol Recall + Query-Centered L1 Title Excerpt,
;;;   4. Unicode General Category `Co` (PUA) Icon-Adjacent `status` Capture,
;;;   5. BM25-Normalized Unfold Ranking (shorter dense action section beats bloated table).

(import :std/test
        (only-in :std/string/misc string-contains)
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-fold-atomic-store
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-fold-lineage-router
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-fold-kv-unfold-projector
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/structural-ast-scope-projector
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/abductive-multiwave-gql-controller)

(export submodular-marginal-recall-test)

(def submodular-marginal-recall-test
  (test-suite "submodular-marginal-recall"
    (test-case "Submodular marginal-gain pulls uncovered comparative entity facet alongside dominant facet"
      (let ((st (make-fresh-unified-org-fold-store)))
        (do ((i 1 (fx+ i 1))) ((fx> i 4))
          (let* ((id (string-append "chg" (number->string i)))
                 (s0 (make-ics-org-fold-section id 0 "open" "Create Alpha Request"
                       '("RootWebArea 'Create Alpha Request'" "button 'Create favorite'" "button 'Manage Attachments'") '() '() "")))
            (ics-unified-org-fold-ingest-document! st
              (make-ics-org-fold-document id "Create Alpha Request form workflow" (fx+ 100 i) "2026-01-01" "t1" "portal" '("outcome_success") (list s0) 40))))
        (let ((s-inc (make-ics-org-fold-section "beta1" 0 "open" "Create Beta Ticket"
                       '("RootWebArea 'Create Beta Ticket'" "button 'Create favorite'" "button 'Manage Attachments'") '() '() "")))
          (ics-unified-org-fold-ingest-document! st
            (make-ics-org-fold-document "beta1" "Create Beta Ticket form" 200 "2026-01-01" "t1" "portal" '("outcome_success") (list s-inc) 40)))
        (let-values (((_docs secs _idf _phs _ancs _lin)
                      (org-fold-route-with-lineage st "Compare Create Alpha Request vs Beta. What button differs on the form?" top-docs: 4 top-secs: 6)))
          (check (and (assoc "beta1#0" secs) #t) => #t))))

    (test-case "Intra-doc action-heading transition pulls post-Save section and PUA icon captures status"
      (let* ((st (make-fresh-unified-org-fold-store))
             (s0 (make-ics-org-fold-section "docA" 0 "click(button 'Actions')" "Products"
                   '("RootWebArea 'Products'" "button 'Actions'" "StaticText 'Update Attributes'") '() '() "opening actions"))
             (s1 (make-ics-org-fold-section "docA" 1 "click(button 'Save')" "Products"
                   '("RootWebArea 'Products'" "  StaticText '\\ue61a'" "  StaticText 'Task scheduled for update'" "  main ''" "    button 'Add Product', visible" "    link '\\ue614 Set Ascending Direction'" "      StaticText '\\ue614'" "      StaticText 'Set Ascending Direction'" "    button 'Add product of type', clickable" "    StaticText '\\ue62d'" "    StaticText 'Message is added to queue'" "    button 'Add Product'")
                   '("StaticText 'Message is added to queue'") '() "saved attributes"))
             (doc (make-ics-org-fold-document "docA" "Bulk update product attributes" 100 "2026-01-01" "t1" "cms" '("outcome_success") (list s0 s1) 60)))
        (ics-unified-org-fold-ingest-document! st doc)
        (let-values (((_docs secs _idf _phs _ancs _lin)
                      (org-fold-route-with-lineage st "After Update Attributes in Actions dropdown, what banner appears when I click Save?" top-docs: 4 top-secs: 6)))
          (check (and (assoc "docA#1" secs) #t) => #t))
        (let* ((inv (ics-extract-structural-ast-inventory (ics-org-fold-section-lines s1)))
               (sts (assq 'status inv)))
          (check (and (pair? sts) (pair? (cdr sts)) (string=? (cadr sts) "[main:icon=\\ue62d] 'Message is added to queue'")) => #t)
          (check (and (pair? sts) (not (member "Set Ascending Direction" (cdr sts))) (not (member "Task scheduled for update" (cdr sts)))) => #t))))

    (test-case "Multi-section doc.title protocol seeds sec-0 and preserves query-centered L1 excerpt"
      (let* ((st (make-fresh-unified-org-fold-store))
             (s0 (make-ics-org-fold-section "prot1" 0 "step_0" "Portal" '("RootWebArea 'Portal'" "button 'All'") '() '() ""))
             (s1 (make-ics-org-fold-section "prot1" 1 "click(link 'Schedule')" "Schedule" '("RootWebArea 'Schedule'" "button 'Update'") '() '() ""))
             (doc (make-ics-org-fold-document "prot1"
                    "Re-scheduling Change Requests: keep changes non-overlapping; durations are determined strictly by the risk level: High=3d, Moderate=2d, Low=1d."
                    100 "2026-01-01" "t1" "portal" '("outcome_success") (list s0 s1) 50)))
        (ics-unified-org-fold-ingest-document! st doc)
        (let-values (((ctx dids _tel)
                      (ics-unified-org-fold-query st "When scheduling non-overlapping changes, what besides `risk level` decides duration?" ctx-budget: 2400)))
          (check (and (member "prot1" dids) #t) => #t)
          (check (and (string-contains ctx "risk level") #t) => #t)
          (check (and (string-contains ctx "not_observed={risk level") #t) => #f))))

    (test-case "BM25 unfold ranking ranks concise matching action section above bloated table section"
      (let* ((bloat-lines (let lp ((i 0) (acc '()))
                            (if (fx>= i 120) (string-join acc "\n")
                              (lp (fx+ i 1) (cons (string-append "StaticText 'Row filler item " (number->string i) " table entry'") acc)))))
             (row-bloat (list "L2_SECTION" "d1#14" (string-append "heading=scroll()\nFULL_L2_CONTENT:\nStaticText 'Solid State Drive'\n" bloat-lines) "portal" "t1" "d1"))
             (row-dense (list "L2_SECTION" "d1#35" "heading=click(button 'Try It')\nFULL_L2_CONTENT:\nheading 'What size solid state drive do you want?'\nradio '500 GB [add $300.00]'" "portal" "t1" "d1"))
             (ranked (ics-rank-and-enrich-unfold-rows (list row-bloat row-dense) "What is the extra amount for the largest SSD option?" max-l2: 1 mounted-org: "[id='d1#34']")))
        (check (length ranked) => 1)
        (check (cadr (car ranked)) => "d1#35")))))
