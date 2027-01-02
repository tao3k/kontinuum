;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 25 Verification Suite (`Theorems 170a-170c`):
;;;   1. Theorem 170a: W3C-ARIA container-scoped windowing (`[menu:Filters]`) isolates
;;;      child options from preceding sibling menu noise under tight BPE budget.
;;;   2. Theorem 170b: Distinct-document 1-hop causal post-action successor (`doc#k -> doc#(k+1)`)
;;;      strictly dominates associative siblings even when top-1 doc has multiple raw hits.
;;;   3. Theorem 170c: Rare-atom coordinated counterfactual gotcha recall prioritizes exact
;;;      rare multi-word phrase failures over common background-atom noise failures.

(import :std/test
        (only-in :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-fold-atomic-store
                 make-fresh-unified-org-fold-store
                 make-ics-org-fold-document
                 make-ics-org-fold-section
                 ics-unified-org-fold-ingest-document!
                 org-fold-ci-contains?)
        (only-in :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-fold-lineage-router
                 ics-unified-org-fold-route)
        (only-in :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/abductive-multiwave-gql-controller
                 ics-extract-aria-ast-role-inventory
                 ics-render-aria-ast-role-inventory)
        (only-in :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/counterfactual-gotcha-consolidator
                 ics-consolidate-counterfactual-gotchas
                 ics-gotcha-consolidation-receipt-admitted-contrasts
                 ics-gotcha-contrast-witness-fail-doc-id
                 ics-gotcha-contrast-witness-pass-doc-id))

(export container-scoped-aria-causal-gotcha-test)

(def (%mk-doc did title ts dom tags secs)
  (make-ics-org-fold-document
    did title ts "2026-01-01" "tenant_primary" dom tags
    (map (lambda (s)
           (make-ics-org-fold-section did (car s) (cadr s) (caddr s) (cadddr s) (car (cddddr s)) '() ""))
         secs)
    64))

(def container-scoped-aria-causal-gotcha-test
  (test-suite "Phase 25: Container-Scoped ARIA, Causal Successor Dominance & Rare-Atom Gotcha (Theorems 170a-170c)"

    (test-case "Theorem 170a: W3C-ARIA [menu:Filters] container isolation eliminates sibling BPE starvation"
      (let* ((lines '("menuitem 'View'"
                      "menuitem 'Filters'"
                      "menuitem 'Group By'"
                      "menuitem 'Show'"
                      "menuitem 'Refresh List'"
                      "menuitem 'Create Favorite'"
                      "menuitem 'Import'"
                      "menuitem 'Export'"
                      "menu 'Filters'"
                      "menuitem 'Edit personal filters'"
                      "menuitem '-- None --'"
                      "menuitem 'Active'"
                      "menuitem 'Active - Unassigned'"
                      "menuitem 'Incident Mobile'"
                      "menuitem 'Incident Portal'"
                      "menuitem 'My Open Incidents'"))
             (inv   (ics-extract-aria-ast-role-inventory lines))
             (idf   (let ((h (make-hash-table)))
                      (hash-put! h "filters" 900)
                      (hash-put! h "incident" 400)
                      h))
             (out   (ics-render-aria-ast-role-inventory inv max-bpe: 76 idf-ht: idf phrases: '("Filters"))))
        (check (org-fold-ci-contains? out "[menu:Filters]") => #t)
        (check (org-fold-ci-contains? out "Incident Mobile") => #t)
        (check (org-fold-ci-contains? out "Incident Portal") => #t)
        (check (org-fold-ci-contains? out "My Open Incidents") => #t)
        (check (org-fold-ci-contains? out "Create Favorite") => #f)))

    (test-case "Theorem 170b: Distinct-doc 1-hop causal post-action successor grounds on Turn 1"
      (let ((st (make-fresh-unified-org-fold-store)))
        (ics-unified-org-fold-ingest-document!
          st (%mk-doc "doc-alpha" "Hardware Catalog Overview" 100 "enterprise-portal" '("outcome_success")
               '((1 "Development Laptop catalog overview" "step1" ("Development Laptop catalog overview") ())
                 (2 "Development Laptop comparison sheet" "step2" ("Development Laptop comparison sheet") ())
                 (3 "Development Laptop warranty guide"   "step3" ("Development Laptop warranty guide")   ()))))
        (ics-unified-org-fold-ingest-document!
          st (%mk-doc "doc-beta" "Order Development Laptop" 200 "enterprise-portal" '("outcome_success")
               '((1 "click 'Open record: Development Laptop'" "click-laptop"
                    ("link 'Open record: Development Laptop'") ())
                 (2 "Configure storage options" "config-ssd"
                    ("radiogroup 'What size solid state drive do you want?'" "radio '250 GB'" "radio '500 GB [add $300.00]'")
                    ("radiogroup 'What size solid state drive do you want?'" "radio '250 GB'" "radio '500 GB [add $300.00]'")))))
        (let-values (((_docs rsecs _idf _phs _ancs)
                      (ics-unified-org-fold-route
                        st "When ordering a 'Development Laptop', what options appear for solid state drive?"
                        top-docs: 4 top-secs: 5 expand-1hop?: #t)))
          (let ((keys (map car rsecs)))
            (check (and (member "doc-beta#2" keys) #t) => #t)))))

    (test-case "Theorem 170c: Rare-atom coordinated global gotcha recall suppresses background-atom noise"
      (let ((st (make-fresh-unified-org-fold-store)))
        (do ((i 0 (fx+ i 1))) ((fx>= i 16))
          (ics-unified-org-fold-ingest-document!
            st (%mk-doc (string-append "bg-" (number->string i))
                 "Submit portal request for someone else" (fx+ 10 i) "enterprise-portal" '("outcome_success")
                 '((1 "portal form for someone else request" "portal" ("Submit portal request for someone else") ())))))
        (ics-unified-org-fold-ingest-document!
          st (%mk-doc "fail-noise" "Impersonate someone else on portal request" 100 "enterprise-portal" '("outcome_failure")
               '((1 "click 'Impersonate someone else'" "fail-step" ("Submit portal request for someone else failed") ()))))
        (ics-unified-org-fold-ingest-document!
          st (%mk-doc "fail-photoshop" "Order Adobe Photoshop license for someone else" 200 "enterprise-portal" '("outcome_failure")
               '((1 "click 'Order Now' on Adobe Photoshop" "trap-step" ("Error: Adobe Photoshop requires hardware workstation config") ()))))
        (ics-unified-org-fold-ingest-document!
          st (%mk-doc "pass-photoshop" "Provision Adobe Photoshop correctly" 300 "enterprise-portal" '("outcome_success")
               '((1 "select workstation then click 'Submit Adobe Photoshop'" "good-step" ("Adobe Photoshop provisioned for someone else") ()))))
        (let* ((q "When requesting \"Adobe Photoshop\" for someone else on the portal, what trap occurred?")
               (idf (let-values (((_d _s idf-ht _p _a) (ics-unified-org-fold-route st q top-docs: 3 top-secs: 4))) idf-ht))
               (rec (ics-consolidate-counterfactual-gotchas st q '() idf max-witnesses: 2))
               (ws  (ics-gotcha-consolidation-receipt-admitted-contrasts rec)))
          (check (pair? ws) => #t)
          (check (ics-gotcha-contrast-witness-fail-doc-id (car ws)) => "fail-photoshop")
          (check (ics-gotcha-contrast-witness-pass-doc-id (car ws)) => "pass-photoshop"))))

    (test-case "Theorems 170d-170e: Linear Shannon-IDF + Joint Quoted-Phrase Self-Information beats hapax boilerplate"
      (let ((st (make-fresh-unified-org-fold-store)))
        ;; Background docs where "view" and "order" are individually > 50% df (so naive df <= N/4 would drop "View Order"!)
        (do ((i 0 (fx+ i 1))) ((fx>= i 16))
          (ics-unified-org-fold-ingest-document!
            st (%mk-doc (string-append "shop-" (number->string i))
                 "Catalog view and order summary" (fx+ 10 i) "web" '("outcome_success")
                 '((1 "browse" "view catalog items and order status" ("view catalog items and order status") ())))))
        ;; False-positive hapax doc matching ONLY boilerplate "English" (df = 1)
        (ics-unified-org-fold-ingest-document!
          st (%mk-doc "forum-lang" "User language settings" 100 "web" '("outcome_success")
               '((1 "lang" "combobox 'Language' English Deutsch" ("combobox 'Language' English Deutsch") ()))))
        ;; Target doc containing compound quoted phrase "View Order" (joint df = 1)
        (ics-unified-org-fold-ingest-document!
          st (%mk-doc "acct-orders" "My Account Order History" 200 "web" '("outcome_success")
               '((1 "orders" "click link 'View Order' on My Account" ("link 'View Order' tab 'My Orders'") ()))))
        (let-values (((rdocs _rsecs _idf _phs _ancs)
                      (ics-unified-org-fold-route
                        st "On the \"My Account\" page, if I click \"View Order\", reply in English."
                        top-docs: 3 top-secs: 4 expand-1hop?: #t)))
          (check (pair? rdocs) => #t)
          (check (caar rdocs) => "acct-orders"))))

    (test-case "Theorem 170g: Unquoted proper-entity & adjacent bigram dominance beats boilerplate hapax"
      (let ((st (make-fresh-unified-org-fold-store)))
        (do ((i 0 (fx+ i 1))) ((fx>= i 16))
          (ics-unified-org-fold-ingest-document!
            st (%mk-doc (string-append "cat-" (number->string i))
                 "Standard catalog portal view" (fx+ 10 i) "workarena" '("outcome_success")
                 '((1 "cat" "catalog portal standard hardware list" ("catalog portal standard hardware list") ())))))
        ;; False positive matching output boilerplate word "integer" (df = 1)
        (ics-unified-org-fold-ingest-document!
          st (%mk-doc "noise-int" "Report integer metric" 100 "workarena" '("outcome_success")
               '((1 "int" "answer must be a single integer" ("answer must be a single integer") ()))))
        ;; Target doc containing unquoted proper-entity "Dell XPS"
        (ics-unified-org-fold-ingest-document!
          st (%mk-doc "target-xps" "Order corporate hardware" 200 "workarena" '("outcome_success")
               '((1 "xps" "Dell XPS 13 corporate developer laptop" ("Dell XPS 13 corporate developer laptop") ()))))
        (let-values (((rdocs _rsecs _idf _phs _ancs)
                      (ics-unified-org-fold-route
                        st "When we order a Dell XPS laptop, what is the extra cost? Reply with a single integer."
                        top-docs: 3 top-secs: 4 expand-1hop?: #t)))
          (check (pair? rdocs) => #t)
          (check (caar rdocs) => "target-xps"))))))
