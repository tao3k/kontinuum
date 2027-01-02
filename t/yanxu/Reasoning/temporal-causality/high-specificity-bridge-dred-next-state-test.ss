;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT & Unit Tests for High-Specificity Bridges, DReD Citation Consistency & Org Next-State:
;;;   - High-Specificity Causal Bridge Guard (`max_atom_bw >= 250`)
;;;     completely annihilates multi-word boilerplate bundles (`sec_df >= 6`) while
;;;     preserving rare causal bridges (`2 <= sec_df <= 5`).
;;;   - DReD Frontier Citation Consistency suppresses phantom challenger
;;;     banners outside L2 while certifying genuine L2-present challengers across multi-seed roots.
;;;   - Strict Non-Adjacent Sibling Cohesion (`|s1 - s2| >= 2`) skips
;;;     adjacent `k+1` echo turns to recover distant baseline <-> rule pairs, AND
;;;     projects native Org `:outcome_failure:` tags + `:NEXT_STATE:` transitions onto L2 leaves losslessly.

(import :std/test
        (only-in :std/string/misc string-contains)
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/reasoning-lineage-evidence-memory
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/unified-org-fold-memory)

(export high-specificity-bridge-dred-next-state-test)

(def (mk-doc did dom ts tags sec-triples)
  (let ((secs (let lp ((xs sec-triples) (i 0) (acc '()))
                (if (null? xs)
                  (reverse acc)
                  (let ((t (car xs)))
                    (lp (cdr xs) (fx+ i 1)
                        (cons (make-ics-org-fold-section
                                did i (car t) (cadr t) (list (caddr t)) (cadddr t) '() "")
                              acc)))))))
    (make-ics-org-fold-document
      did did ts (string-append "2025-01-" (number->string (+ 10 ts)))
      "tenant_alpha" dom tags secs 128)))

(def high-specificity-bridge-dred-next-state-test
  (test-suite "High-Specificity Bridges, DReD Citation Consistency & Org Next-State (Thm 162a-c)"

    (test-case "Theorem 162a: Boilerplate bundle (sec_df >= 6) cannot forge spurious DReD challenge"
      (let ((st (make-fresh-unified-org-fold-store)))
        (ics-unified-org-fold-ingest-document!
          st (mk-doc "doc_log" "sw" 10 '()
                     '(("u0" "" "VerbatimLog-7712: heap dump complete. Any tips or things to watch out for?" ())
                       ("u1" "" "Note alpha. Any tips or things to watch out for?" ())
                       ("u2" "" "Note beta. Any tips or things to watch out for?" ())
                       ("u3" "" "Note gamma. Any tips or things to watch out for?" ())
                       ("u4" "" "Note delta. Any tips or things to watch out for?" ())
                       ("u5" "" "Note epsilon. Any tips or things to watch out for?" ()))))
        (ics-unified-org-fold-ingest-document!
          st (mk-doc "doc_later" "sw" 20 '()
                     '(("u6" "" "Unrelated later message. Any tips or things to watch out for?" ()))))
        (let-values (((ctx _d _m) (ics-unified-org-fold-query st "Recite VerbatimLog-7712" top-docs: 4 top-secs: 6)))
          (check (and (string-contains ctx "VerbatimLog-7712") #t) => #t)
          (check (not (string-contains ctx "CHALLENGED_BY_LATER_EVENT")) => #t))))

    (test-case "Theorem 162b: Phantom challenger outside L2 is suppressed; L2-present challenger is certified"
      (let* ((dht (let ((h (make-hash-table))) (hash-put! h "doc_a#0" (cons 'superseded "doc_b#0")) h))
             (rec (make-ics-reasoning-lineage-receipt
                    (make-hash-table) '(("doc_a#0" "doc_b#0" "framework" 1000 evolves-to))
                    #t "ev60:1234" '() '() (make-hash-table) '("doc_a#0") dht))
             (rht-miss (let ((h (make-hash-table))) (hash-put! h "doc_a#0" #t) h))
             (rht-hit  (let ((h (make-hash-table))) (hash-put! h "doc_a#0" #t) (hash-put! h "doc_b#0" #t) h)))
        (check (format-l2-dred-status-banner "doc_a#0" rec rendered-sk-ht: rht-miss) => "")
        (check (and (string-contains (format-l2-dred-status-banner "doc_a#0" rec rendered-sk-ht: rht-hit)
                                     "CHALLENGED_BY_LATER_EVENT doc_b#0") #t) => #t)))

    (test-case "Theorem 162c: Non-adjacent sibling skips k+1 echo and L2 projects OUTCOME + NEXT_STATE"
      (let ((st (make-fresh-unified-org-fold-store)))
        (ics-unified-org-fold-ingest-document!
          st (mk-doc "doc_tree" "pl" 10 '()
                     '(("u0" "" "I go to Crysthene Pool for workouts because of my swimming routine." ())
                       ("a1" "" "Nice pool!" ())
                       ("u2" "" "If my exercise routine changes, I will work out at Velthari Studio." ())
                       ("a3" "" "Velthari Studio sounds great for exercise workouts!" ()))))
        (let-values (((ctx _d _m) (ics-unified-org-fold-query st "Where do I work out?" top-docs: 4 top-secs: 6)))
          (check (and (string-contains ctx "Crysthene Pool") #t) => #t)
          (check (and (string-contains ctx "Velthari Studio") #t) => #t)))
      (let ((st2 (make-fresh-unified-org-fold-store)))
        (ics-unified-org-fold-ingest-document!
          st2 (mk-doc "traj_rev" "cms" 10 '("outcome_failure")
                      '(("click('Back')" "Edit Review Page" "On pending review editor clicking Back button." ("button 'Back'"))
                        ("observe" "All Reviews Page" "Navigated to All Reviews instead of Pending Reviews." ("heading 'All Reviews'")))))
        (let-values (((ctx2 _d2 _m2) (ics-unified-org-fold-query st2 "Should I click Back on review editor?" top-docs: 4 top-secs: 6)))
          (check (and (string-contains ctx2 ":outcome_failure:") #t) => #t)
          (check (and (string-contains ctx2 ":NEXT_STATE:") #t) => #t)
          (check (and (string-contains ctx2 "All Reviews") #t) => #t))))))
