;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 22 Uncached Verification Suite (`Theorems 166a-166d`):
;;;   1. Upstream `$LAB` `aria-trajectory-ast-contract.org` 4-Gate `:gerbil-parser`
;;;      quarantine + `:ast-ontology-projection` parsing + `Micro-GraphAr` lowering.
;;;   2. W3C-ARIA Sibling-Ordinal AST Inventory Extractor (`HEADINGS`, `BUTTONS`,
;;;      `DROPDOWN_AND_MENU_OPTIONS`, `RADIOS_AND_CHECKBOXES` + adjacent `+$300` price).
;;;   3. Query-Ranked Scope Unfold (`L2_SECTION` ranked ahead of `L1_OUTLINE` + `#0`),
;;;      Lyapunov-bounded `<= 3`-wave Abductive GQL Unfold with byte-identical
;;;      Stratum-0/1 `EMUU-KV` prefix conservation, and `Theorem 122` Premise Verifier.
;;;   4. Counterfactual `FAIL` vs `PASS` `GotchaRule` Consolidator (`Theorem 166c`).

(import :std/test
        (only-in :std/string/misc string-contains)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/features/ontology/objects
                 dynamic-grammar-quarantine-receipt-admitted?
                 ontology-ast-node?
                 ontology-ast-node-label)
        :tao3k/kontinuum/runtime/inference-context/features/parser-plugins/ontology-ast-graphar-lowering
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/open-ontology-gql-contract
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-fold-atomic-store
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-fold-lineage-router
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/counterfactual-gotcha-consolidator
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/abductive-multiwave-gql-controller
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/memory-architecture-contract)

(export abductive-multiwave-gql-gotcha-test)

(def +aria-contract-path+
  "/Users/guangtao/ghq/github.com/tao3k/agentic-ai-lab/modules/ai-agentic-context/org-contract/templates/epistemic-memory/aria-trajectory-ast-contract.org")

(def abductive-multiwave-gql-gotcha-test
  (test-suite "Phase 22: ARIA AST Contract, Abductive Multi-Wave GQL Unfold & Counterfactual Gotcha (Theorems 166a-166d)"

    (test-case "Theorem 166d: Upstream LAB aria-trajectory-ast-contract.org passes 4-Gate quarantine & sibling AST projection"
      (let* ((org-txt (call-with-input-file +aria-contract-path+ (lambda (p) (read-line p #f))))
             (sample  "[10] RootWebArea 'Edit Customer'\n  [11] button 'Back'\n  [12] button 'Reset Password'\n  [13] button 'Delete Customer'\n")
             (qrec    (quarantine-org-dynamic-grammar org-txt sample-text: sample))
             (rules   (ics-parse-org-ast-ontology-projection-rules org-txt))
             (ont     (ics-parse-org-ontology-contract org-txt))
             (proj    (parse-stream-to-ontology-ast qrec "traj_cms_1" sample))
             (betw    (ontology-ast-between-siblings proj "traj_cms_1::n0" "Back" "Delete Customer")))
        (check (dynamic-grammar-quarantine-receipt-admitted? qrec) => #t)
        (check (ics-gql-ontology-contract? ont) => #t)
        (check (fx>= (length rules) 8) => #t)
        (check betw => "Reset Password")))

    (test-case "Theorem 166d: W3C-ARIA AST inventory preserves contiguous siblings and fuses adjacent StaticText price modifiers"
      (let* ((lines '("RootWebArea 'Order Developer Laptop'"
                      "heading 'Product Showcases'"
                      "button 'Back'"
                      "button 'Force Reload'"
                      "button 'Delete Customer'"
                      "combobox 'Filters'"
                      "option 'Edit personal filters'"
                      "option 'Incident Mobile'"
                      "option 'Incident Portal'"
                      "option 'My Open Incidents'"
                      "radio '512 GB SSD',checked=true"
                      "radio '1 TB SSD',checked=false"
                      "StaticText '+$300.00'"))
             (inv   (ics-extract-aria-ast-role-inventory lines))
             (txt   (ics-render-aria-ast-role-inventory inv max-bpe: 240)))
        (check (and (string-contains txt "Product Showcases") #t) => #t)
        (check (and (string-contains txt "Back ; Force Reload ; Delete Customer") #t) => #t)
        (check (and (string-contains txt "Incident Mobile ; Incident Portal ; My Open Incidents") #t) => #t)
        (check (and (string-contains txt "1 TB SSD [checked=false] (+$300.00)") #t) => #t)))

    (test-case "Theorems 166a & 166b: Query-ranked 2-wave abductive GQL unfold beats step_0 starvation & conserves prefix"
      (let* ((base-org "#+EMUU_VERIFY_TRACK: measure-conserving-splice\n* Anchor\n:PROPERTIES:\n:ID: anc0\n:EMUU_STRATUM: 0\n:END:\nBase Stratum-0 Anchor\n")
             (records  (list
                         (list "L1_OUTLINE" "110d48d3" "GQL_HANDLE: id='110d48d3' s0..s2" "workarena" "tenant_primary" "110d48d3")
                         (list "L2_SECTION" "110d48d3#0" "heading=login\nRootWebArea 'ServiceNow Login'\ntextbox 'Username'" "workarena" "tenant_primary" "110d48d3")
                         (list "L2_SECTION" "110d48d3#2" "heading=configure_xps\nRootWebArea 'Dell XPS Developer Laptop'\nradio '256 GB SSD'\nradio '1 TB Largest SSD'\nStaticText '+$300'" "workarena" "tenant_primary" "110d48d3")))
             (turns    0))
        (let-values (((ans mrec)
                      (ics-run-abductive-multiwave-gql-loop
                        base-org
                        "When ordering a 'Dell XPS', what is the extra dollar amount for the largest 'SSD' option?"
                        (lambda (ctx _q _tidx)
                          (set! turns (fx+ turns 1))
                          (cond
                            ((fx= turns 1)
                             "#+NAME: unfold_wave_1\n#+BEGIN_SRC gql\nMATCH (n:Entity {doc_id: '110d48d3'}) RETURN n;\n#+END_SRC")
                            ((and (fx= turns 2) (string-contains ctx "+$300"))
                             "\\boxed{300}")
                            (else "\\boxed{MISS}")))
                        (lambda (ctx gql-blk widx bud)
                          (ics-eval-abductive-gql-unfold-wave
                            records '() '() ctx gql-blk
                            question: "When ordering a 'Dell XPS', what is the extra dollar amount for the largest 'SSD' option?"
                            wave-idx: widx unfold-budget: bud))
                        max-waves: 2
                        unfold-budget: 520)))
          (check ans => "\\boxed{300}")
          (check (ics-abductive-multiwave-receipt-waves-used mrec) => 1)
          (check (ics-abductive-multiwave-receipt-prefix-conserved? mrec) => #t)
          (check (ics-abductive-multiwave-receipt-swa-slack-preserved? mrec) => #t))))

    (test-case "Theorem 166c: Counterfactual Gotcha Consolidator pairs FAIL trap against PASS workaround irreflexively"
      (let ((st (make-fresh-unified-org-fold-store)))
        (ics-unified-org-fold-ingest-document! st
          (make-ics-org-fold-document
            "fail_photoshop" "[failure] Order laptop with Adobe Photoshop from Service Catalog"
            202501010900 "2025/01/01" "tenant_primary" "workarena" '("outcome_failure" "environment_gotcha")
            (list (make-ics-org-fold-section
                    "fail_photoshop" 0 "click(link 'Adobe Creative Cloud')" "RootWebArea 'Service Catalog'"
                    '("link 'Adobe Creative Cloud'") '() '()
                    "I ordered standalone Adobe Creative Cloud instead of selecting Adobe Photoshop inside laptop config.")
                  (make-ics-org-fold-section
                    "fail_photoshop" 1 "submit_wrong_bundle" "RootWebArea 'Wrong Catalog Item'"
                    '("alert 'Bundle mismatch'") '("alert 'Bundle mismatch'") '()
                    "Failed: Adobe Photoshop must be checked on the hardware configuration page."))
            120))
        (ics-unified-org-fold-ingest-document! st
          (make-ics-org-fold-document
            "pass_photoshop" "[success] Order standard laptop and configure Adobe Photoshop option"
            202501020900 "2025/01/02" "tenant_primary" "workarena" '("outcome_success")
            (list (make-ics-org-fold-section
                    "pass_photoshop" 0 "click(checkbox 'Adobe Photoshop')" "RootWebArea 'Standard Laptop Configuration'"
                    '("checkbox 'Adobe Photoshop',checked=true") '("checkbox 'Adobe Photoshop',checked=true") '()
                    "Selected Adobe Photoshop directly on the hardware configuration page."))
            120))
        (let-values (((_docs ranked-secs idf-ht _phs _ancs _lin)
                      (org-fold-route-with-lineage st "Should I order Adobe Creative Cloud for Adobe Photoshop?" top-docs: 4 top-secs: 4)))
          (let* ((grec (ics-consolidate-counterfactual-gotchas st "Should I order Adobe Creative Cloud for Adobe Photoshop?" ranked-secs idf-ht))
                 (gtxt (ics-render-counterfactual-gotcha-section (ics-gotcha-consolidation-receipt-admitted-contrasts grec))))
            (check (fx>= (ics-gotcha-consolidation-receipt-contrasted-pairs grec) 1) => #t)
            (check (and (string-contains gtxt "counterfactual_witnesses") #t) => #t)
            (check (and (string-contains gtxt "CONTRASTS_WITH_VERIFIED_SUCCESS") #t) => #t)
            (check (and (string-contains gtxt "checkbox 'Adobe Photoshop'") #t) => #t)))))))
