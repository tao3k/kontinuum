;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 26 (`Theorems 171a-171e`):
;;;   1. Syntactic code/API-signature AST separation (`ast-grammar-parser` +
;;;      `epistemic-strip-code-signature-specs`, fail-safe when prose < 4 atoms).
;;;   2. Pure Unicode all-caps initialism matching (`SSD` <-> `Solid State Drive`,
;;;      zero domain hardcoding, zero dictionary).
;;;   3. Document-level rare-atom union coverage lifting multi-step trajectory docs
;;;      over single-section search-results boilerplate.
;;;   4. Bounded lineage edge headers (`<= 28` chars) + non-noop Dusa recovery +
;;;      action-first failure traps + exact `lin-bpe` accounting.
;;;   5. SRFI-226 `(delimited-control +dusa-open-race)` escalation with mid-flight
;;;      `abort-current-continuation` (`0` leaks, `100%` EMUU-KV prefix conserved).

(import :std/test
        (only-in :std/string/misc string-trim)
        :tao3k/agentic-ai-lab/modules/ai-agentic-context/features/ontology/ast-grammar-parser
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multilingual-structural-atoms
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-fold-atomic-store
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-fold-lineage-router
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/epistemic-causal-lineage-frontier
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/counterfactual-gotcha-consolidator
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/abductive-multiwave-gql-controller
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-fold-kv-unfold-projector
        :tao3k/kontinuum/server/scheduler-plane/features/dusa-open-race/objects)

(export dynamic-ast-separation-initialism-doc-coverage-test)

(def (%has-sub? (h : :string) (n : :string)) => :boolean
  (org-fold-ci-contains? h n))

(def dynamic-ast-separation-initialism-doc-coverage-test
  (test-suite "Phase 26 Theorems 171a-171e: Dynamic AST Separation, Initialisms, Doc Rare Union & Dusa Open Race"

    (test-case "Theorem 171a: Syntactic CodeSignatureSpec AST separation is fail-safe and zero-hardcoding"
      (let* ((sig-line "scroll(delta_x: float, delta_y: float), click(bid: str, button='left'), fill(bid: str, value: str, enable_autocomplete_menu: bool = False), select_option(bid: str, options: str)")
             (q-mixed  (string-append "Notify a customer to reorder for a recent pending order on the detail page.\n\nAction Space:\n" sig-line))
             (stripped (epistemic-strip-code-signature-specs q-mixed))
             (atoms    (epistemic-extract-multilingual-atoms stripped))
             (pure-sig (epistemic-strip-code-signature-specs sig-line)))
        (check (ontology-line-is-code-signature-spec? sig-line) => #t)
        (check (ontology-line-is-code-signature-spec? "Order a Development Laptop (PC) for Alice.") => #f)
        (check (%has-sub? stripped "pending order") => #t)
        (check (%has-sub? stripped "enable_autocomplete_menu") => #f)
        (check (not (member "delta_x" atoms)) => #t)
        ;; Fail-safe identity when non-signature prose < 4 atoms
        (check (string=? pure-sig sig-line) => #t)
        ;; Trailing join punctuation stripped cleanly while preserving internal dots
        (let ((a2 (epistemic-extract-multilingual-atoms "Visit portal. Check v1.2. End tag.")))
          (check (and (member "portal" a2) (not (member "portal." a2))
                      (member "v1.2" a2) (not (member "v1.2." a2))
                      (member "tag" a2) (not (member "tag." a2)) #t) => #t))))

    (test-case "Theorem 171b: Pure Unicode all-caps initialism projection separates config page from catalog index"
      (let* ((inits (epistemic-extract-allcaps-initialisms "When ordering Dell XPS laptop, what is the largest SSD upgrade price?"))
             (st    (make-fresh-unified-org-fold-store)))
        (check (and (member "ssd" inits) (member "xps" inits) #t) => #t)
        (check (epistemic-text-matches-initialism? "250 GB or 500GB Solid State Drive" "ssd") => #t)
        (check (epistemic-text-matches-initialism? "Developer Laptop catalog hardware index" "ssd") => #f)
        ;; Populate 25 docs: 24 hardware catalog indexes mentioning Dell XPS + 1 config leaf with Solid State Drive
        (do ((k 0 (fx+ k 1))) ((fx>= k 24))
          (let ((did (string-append "cat_" (number->string k))))
            (ics-unified-org-fold-ingest-document! st
              (make-ics-org-fold-document did "Hardware catalog index for Dell XPS developer laptop"
                100 "2026-01-01" "t1" "workarena" '()
                (list (make-ics-org-fold-section did 0 "Browse Hardware" "Catalog"
                        (list "heading 'Developer Laptop'" "StaticText 'Dell XPS 13 corporate laptop catalog entry'") '() '() ""))
                32))))
        (ics-unified-org-fold-ingest-document! st
          (make-ics-org-fold-document "cfg_3c58" "Order same item as Sandra-Christopher"
            120 "2026-01-02" "t1" "workarena" '()
            (list (make-ics-org-fold-section "cfg_3c58" 0 "Configure Item" "Development Laptop"
                    (list "StaticText 'Dell XPS 13'"
                          "StaticText '250 GB or 500GB Solid State Drive'"
                          "radio '500 GB [add $300.00]'") '() '() ""))
            36))
        (let-values (((rdocs rsecs _idf _ph _anc _lin)
                      (org-fold-route-with-lineage st
                        "When we order a Dell XPS as the developer laptop, what is the extra amount for the largest SSD option?"
                        top-docs: 4 top-secs: 4)))
          (check (string=? (car (car rsecs)) "cfg_3c58#0") => #t)
          (check (and (assoc "cfg_3c58" rdocs) #t) => #t))))

    (test-case "Theorem 171c: Document-level rare-atom union lifts multi-step witness trajectory over boilerplate"
      (let ((st (make-fresh-unified-org-fold-store)))
        ;; 25 filler docs so rare atoms stay under 5% df
        (do ((k 0 (fx+ k 1))) ((fx>= k 25))
          (let ((did (string-append "fill_" (number->string k))))
            (ics-unified-org-fold-ingest-document! st
              (make-ics-org-fold-document did "Routine portal query" 10 "2026-01-01" "t1" "workarena" '()
                (list (make-ics-org-fold-section did 0 "Search" "Portal"
                        (list "portal company problems list view") '() '() ""))
                20))))
        ;; Single giant boilerplate search page matching workload + common words
        (ics-unified-org-fold-ingest-document! st
          (make-ics-org-fold-document "noise_search" "Problem List Cleanup search results" 20 "2026-01-02" "t1" "workarena" '()
            (list (make-ics-org-fold-section "noise_search" 0 "Search" "Knowledge"
                    (list "company portal problems agents workload modules workflow cleanup search") '() '() ""))
            28))
        ;; True multi-step witness doc: rare terms distributed across 3 steps (`rebalance`, `reassigning`, `workload`, `workflow`)
        (ics-unified-org-fold-ingest-document! st
          (make-ics-org-fold-document "witness_1245" "Agent Workload Balancing protocol" 30 "2026-01-03" "t1" "workarena" '()
            (list (make-ics-org-fold-section "witness_1245" 0 "Open Protocol" "Reports"
                    (list "workload protocol reports module") '() '() "Need to rebalance workload across agents")
                  (make-ics-org-fold-section "witness_1245" 1 "Filter Problems" "Problems"
                    (list "problems module workflow") '() '() "Start reassigning problems to least busy agent"))
            48))
        (let-values (((rdocs _rsecs _idf _ph _anc _lin)
                      (org-fold-route-with-lineage st
                        "Rebalance workload between agents by reassigning problems in our company workflow."
                        top-docs: 3 top-secs: 4)))
          (check (string=? (car (car rdocs)) "witness_1245") => #t))))

    (test-case "Theorem 171d: Bounded lineage edge labels (<= 28 chars) & non-noop actionable gotcha proofs"
      (let* ((long-url "empmassimo20.service-now.com/now/nav/ui/search/0f8b85d0c7922010099a308dc7c2606a/params/search-term/reports")
             (rec (make-ics-reasoning-lineage-receipt
                    (make-hash-table)
                    (list (list "docA#1" "docB#2" long-url 1200 'evolves-to 4))
                    #t "ev256:abcd" '() '() (make-hash-table) '() (make-hash-table)))
             (hdr (render-lineage-evidence-header rec))
             (w-noop (make-ics-gotcha-contrast-witness
                       "f1" "f1#3" "Long failing goal description that should come last"
                       "click(link 'BadBundle')" "ErrorPage" "Wrong bundle chosen" "+alert 'Invalid'"
                       "p1" "p1#4" "Pass goal" "noop(2000)" "" 900))
             (w-act  (make-ics-gotcha-contrast-witness
                       "f2" "f2#5" "Another long failing goal"
                       "click(link 'BadBundle')" "ErrorPage" "Must open hardware config" "+alert 'Missing'"
                       "p2" "p2#6" "Pass goal" "click(link 'Developer Laptop')" "checkbox 'Photoshop'" 950))
             (gtxt (ics-render-counterfactual-gotcha-section (list w-noop w-act) max-bpe: 220)))
        (check (%has-sub? hdr "0f8b85d0c7922010099a308dc7c2606a") => #f)
        (check (%has-sub? hdr "empmassimo20.service-now....") => #t)
        (check (%has-sub? gtxt "noop(2000)") => #f)
        (check (%has-sub? gtxt "VETOED_FAILED_ACTION") => #t)
        (check (%has-sub? gtxt "FAILED_ACTION=click(link 'BadBundle')") => #t)
        (check (%has-sub? gtxt "Developer Laptop") => #t)))

    (test-case "Theorem 172a: Complete W3C-ARIA AST retains expanded=True popup options, NAV_LINKS & StaticText"
      (let* ((lns (list "button 'Sort by: Hot', visible, hasPopup='menu', expanded=True"
                        "link 'Hot', clickable" "link 'New', clickable" "link 'Active', clickable"
                        "link 'Top', clickable" "link 'Controversial', clickable" "link 'Most commented', clickable"
                        "StaticText 'Product Showcases'" "StaticText 'Message is added to queue'"))
             (inv (ics-extract-aria-ast-role-inventory lns))
             (idf (let ((h (make-hash-table))) (hash-put! h "sort" 200) (hash-put! h "product" 200) (hash-put! h "message" 200) h))
             (txt (ics-render-aria-ast-role-inventory inv max-bpe: 280 idf-ht: idf phrases: '())))
        (check (%has-sub? txt "[menu:Sort by: Hot]") => #t)
        (check (%has-sub? txt "Most commented") => #t)
        (check (%has-sub? txt "Product Showcases") => #t)
        (check (%has-sub? txt "Message is added to queue") => #t)))

    (test-case "Theorem 171e: SRFI-226 Dusa open race aborts empty branches with 0 leaks and 100% prefix conservation"
      (let* ((pfx  "#+EMUU_VERIFY_TRACK: measure-conserving-splice\n* STRATUM-0 ANCHOR\nShared read-only EMUU prefix.\n")
             (c0   (make-dusa-open-branch-candidate "open_0" "doc_empty" #t 0 10.0 8000 0 300 1400 ""))
             (c1   (make-dusa-open-branch-candidate "open_1" "doc_win"   #t 0 12.0 7800 0 300 2200 ""))
             (rrec (idwr-run-dusa-open-continuation-race
                     pfx (list c0 c1)
                     (lambda (shared-pfx cand abort!)
                       (if (string=? (dusa-open-branch-candidate-world-value cand) "doc_empty")
                         (abort! "empty-l2-unfold-branch" 0)
                         (values "\\boxed{300}" 920 #f #f (string-append shared-pfx "\n* DONE [#A] Unfold :unfold:\n500 GB [add $300.00]\n"))))
                     mimo-free-lanes: 2 swa-branch-cap: 2 prune-thresh-milli: 450)))
        (check (dusa-open-race-receipt-ok? rrec) => #t)
        (check (dusa-open-race-receipt-branches-aborted rrec) => 1)
        (check (dusa-open-race-receipt-leaked-delta-slots rrec) => 0)
        (check (dusa-open-race-receipt-prefix-conserved? rrec) => #t)
        (check (string=? (dusa-open-race-receipt-winner-answer rrec) "\\boxed{300}") => #t)))))
