;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 24 Uncached Verification Suite (`Theorems 169a-169d`):
;;;   1. Theorem 169a: Dusa single-model (`|models| <= 1`) zero-fork conservation.
;;;   2. Theorem 169b: Sealed `LexicographicLCBParetoPolicy.` tier dominance
;;;      (`tier = 1 > tier = 0`) + `VoI(w) = max(0, J_UCB(w) - J_LCB(w*)) - C_probe > 0`
;;;      bounded COW fan-out (`K <= min(3, mimo-lanes, swa-cap)`).
;;;   3. Theorem 169c: Single `delimited-control` SRFI-226 mid-flight
;;;      `abort-current-continuation` pruning on Dusa empty-offer `()` / Closed-AST
;;;      `Why-Not` / low-confidence with `0` leaked delta slots, byte-identical
;;;      Stratum-0/1 EMUU-KV prefix conservation, and `#+RESULTS: dusa_open_race` `OrgTable`.
;;;   4. Theorem 169d: Global `outcome_failure` inverted-anchor Dusa veto (off-top-K),
;;;      native L0 `#+NAME: l0_corpus_directory` `OrgTable`, and W3C-ARIA parent
;;;      container scoping (`[menu:List Actions]` vs `[combobox:Filters]`).

(import :std/test
        (only-in :clan/poo/object .@ .ref)
        (only-in :std/string/misc string-contains)
        (only-in :tao3k/agentic-ai-lab/modules/query/semantic/org-native-projection-scan
                 org-scan-projection-document)
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/open-ontology-gql-contract
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-fold-atomic-store
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-fold-lineage-router
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/counterfactual-gotcha-consolidator
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-fold-kv-unfold-projector
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/abductive-multiwave-gql-controller
        :tao3k/kontinuum/server/scheduler-plane/features/dusa-open-race/interface)

(export dusa-open-continuation-voi-race-test)

(def dusa-open-continuation-voi-race-test
  (test-suite "Phase 24: Dusa Open Continuation VoI Race, Global Failure Table & ARIA Container Scoping (Theorems 169a-169d)"

    (test-case "Theorem 169a: Dusa single-model forced deduction executes with ZERO continuation forks"
      (check (.@ FeatureExports feature) => 'dusa-open-race)
      (let* ((spec (make-base-ascent-ontology-spec))
             (crec (solve-ascent-ontology-finite-choice
                     spec
                     source-facts:
                     '((traj_succeeded_action 2 (("hw_cfg" "click_Creative_Cloud")
                                                 ("hw_cfg" "click_Photoshop_Checkbox")))
                       (traj_failed_action    2 (("hw_cfg" "click_Creative_Cloud"))))
                     state-budget: 32))
             (pfx  "* Anchor\n:PROPERTIES:\n:ID: anc0\n:EMUU_STRATUM: 0\n:END:\nShared Stratum-0/1 Spine\n")
             (c1   (make-dusa-open-branch-candidate "b_forced" "click_Photoshop_Checkbox" #t 0 10.0 9000 0 100 500 ""))
             (c2   (make-dusa-open-branch-candidate "b_unused" "click_Other" #t 0 10.0 8000 0 100 4000 ""))
             (rec  (idwr-run-dusa-open-continuation-race
                     pfx (list c1 c2)
                     (lambda (shared-pfx cand _abort!)
                       (values (string-append "\\boxed{" (dusa-open-branch-candidate-world-value cand) "}")
                               920 #f #f (string-append shared-pfx "\n* DONE [#A] single :unfold:\n")))
                     choice-receipt: crec
                     mimo-free-lanes: 3
                     swa-branch-cap: 3)))
        (check (ascent-ontology-choice-receipt-model-count crec) => 1)
        (check (dusa-open-race-receipt-ok? rec) => #t)
        (check (dusa-open-race-receipt-planned-forks rec) => 0)
        (check (dusa-open-race-receipt-branches-executed rec) => 1)
        (check (dusa-open-race-receipt-winner-world-value rec) => "click_Photoshop_Checkbox")
        (check (dusa-open-race-receipt-prefix-conserved? rec) => #t)))

    (test-case "Theorems 169b & 169c: Lexicographic-LCB tier dominance, VoI bounded fan-out & SRFI-226 mid-flight abort"
      (let* ((pfx  "* Anchor\n:PROPERTIES:\n:ID: anc_race\n:EMUU_STRATUM: 0\n:END:\nShared Spine\n")
             ;; `b_defeated` has high raw credence but `defeaters = 1` (`tier = 0`);
             ;; `b_anchor` has `tier = 1` (`recallable? = #t`, `defeaters = 0`) -> MUST anchor first!
             (b-defeated (make-dusa-open-branch-candidate "b_defeated" "world_stale" #t 1 5.0 9900 500 0 4000 ""))
             (b-anchor   (make-dusa-open-branch-candidate "b_anchor" "world_list_actions" #t 0 20.0 7200 0 200 600 ""))
             (b-high-voi (make-dusa-open-branch-candidate "b_high_voi" "world_filters_combo" #t 0 22.0 6800 0 400 3500 ""))
             (b-low-voi  (make-dusa-open-branch-candidate "b_low_voi" "world_noise" #t 0 25.0 6000 0 100 100 ""))
             (post-abort-ran? #f))
        (let-values (((anc adm _all)
                      (dusa-open-race-admit-candidates
                        (list b-defeated b-anchor b-high-voi b-low-voi)
                        probe-cost: 8.0 mimo-free-lanes: 2 swa-branch-cap: 3)))
          (check (dusa-open-branch-candidate-branch-id (car anc)) => "b_anchor")
          (check (cadr anc) => 1)
          (check (length adm) => 1)
          (check (dusa-open-branch-candidate-branch-id (cadr (car adm))) => "b_high_voi"))
        ;; Run SRFI-226 continuation race: anchor hits mid-flight Dusa empty-offer abort,
        ;; VoI-admitted challenger `b_high_voi` wins with 0 leaked slots & byte-identical prefix!
        (let ((rec (idwr-run-dusa-open-continuation-race
                     pfx (list b-defeated b-anchor b-high-voi b-low-voi)
                     (lambda (shared-pfx cand abort!)
                       (let ((bid (dusa-open-branch-candidate-branch-id cand)))
                         (cond
                           ((string=? bid "b_anchor")
                            (abort! "dusa-empty-offer-veto" 120)
                            (set! post-abort-ran? #t)
                            (values "\\boxed{NEVER_REACHED}" 120 #f #f shared-pfx))
                           (else
                            (values "\\boxed{Incident Mobile, Incident Portal}" 940 #f #f
                                    (string-append shared-pfx "\n* DONE [#A] branch_filters :unfold:\n"))))))
                     probe-cost: 8.0
                     mimo-free-lanes: 2
                     swa-branch-cap: 3
                     prune-thresh-milli: 450)))
          (check post-abort-ran? => #f)
          (check (dusa-open-race-receipt-ok? rec) => #t)
          (check (dusa-open-race-receipt-planned-forks rec) => 1)
          (check (dusa-open-race-receipt-branches-executed rec) => 2)
          (check (dusa-open-race-receipt-branches-aborted rec) => 1)
          (check (dusa-open-race-receipt-winner-branch-id rec) => "b_high_voi")
          (check (dusa-open-race-receipt-winner-answer rec) => "\\boxed{Incident Mobile, Incident Portal}")
          (check (dusa-open-race-receipt-leaked-delta-slots rec) => 0)
          (check (dusa-open-race-receipt-prefix-conserved? rec) => #t)
          (check (and (string-contains (dusa-open-race-receipt-org-table-proof rec) "#+RESULTS: dusa_open_race") #t) => #t)
          (check (and (string-contains (dusa-open-race-receipt-org-table-proof rec) "SRFI-226 abort: dusa-empty-offer-veto") #t) => #t))))

    (test-case "Theorem 169d: Global off-top-K failure-anchor Dusa veto, L0 OrgTable & ARIA parent container scoping"
      (let ((st (make-fresh-unified-org-fold-store)))
        (do ((i 1 (fx+ i 1))) ((fx> i 12))
          (ics-unified-org-fold-ingest-document! st
            (make-ics-org-fold-document
              (string-append "filler_" (number->string i))
              (string-append "Routine hardware order #" (number->string i))
              (+ 202501010000 i) "2025/01/01" "tenant_primary" "workarena" '("outcome_success")
              (list (make-ics-org-fold-section
                      (string-append "filler_" (number->string i)) 0 "click(button 'Order Now')" "Catalog"
                      '("button 'Order Now'") '() '() "Standard order completed."))
              40)))
        (ics-unified-org-fold-ingest-document! st
          (make-ics-org-fold-document
            "fail_off_topk" "Order developer laptop with Adobe Photoshop bundle"
            202501020900 "2025/01/02" "tenant_primary" "workarena" '("outcome_failure" "environment_gotcha")
            (list (make-ics-org-fold-section
                    "fail_off_topk" 0 "click(link 'Adobe Creative Cloud')" "Service Catalog"
                    '("link 'Adobe Creative Cloud'") '() '()
                    "Failure: Adobe Creative Cloud standalone bundle is wrong; Adobe Photoshop must be checked inside laptop config."))
            60))
        (ics-unified-org-fold-ingest-document! st
          (make-ics-org-fold-document
            "pass_photoshop_cfg" "Order developer laptop and select Adobe Photoshop checkbox"
            202501030900 "2025/01/03" "tenant_primary" "workarena" '("outcome_success")
            (list (make-ics-org-fold-section
                    "pass_photoshop_cfg" 0 "click(checkbox 'Adobe Photoshop')" "Standard Laptop Config"
                    '("checkbox 'Adobe Photoshop',checked=true") '() '()
                    "Checked Adobe Photoshop directly on laptop configuration page."))
            60))
        ;; Pass EMPTY `ranked-secs` to prove global `fail-inv-by-atom` fires off-top-K!
        (let* ((idf-ht (let ((h (make-hash-table)))
                         (for-each (lambda (w) (hash-put! h w 25)) '("adobe" "photoshop" "creative" "cloud" "laptop"))
                         h))
               (grec (ics-consolidate-counterfactual-gotchas
                       st "Should I order 'Adobe Creative Cloud' for 'Adobe Photoshop'?" '() idf-ht))
               (gtxt (ics-render-counterfactual-gotcha-section
                       (ics-gotcha-consolidation-receipt-admitted-contrasts grec))))
          (check (fx>= (ics-gotcha-consolidation-receipt-contrasted-pairs grec) 1) => #t)
          (check (and (string-contains gtxt "#+RESULTS: dusa_gotcha_choice") #t) => #t)
          (check (and (string-contains gtxt "DUSA_FORCED_DEDUCTION") #t) => #t)
          (check (and (string-contains gtxt "click(checkbox 'Adobe Photoshop')") #t) => #t))
        ;; Verify L0 corpus directory renders as a parseable native `OrgTable` (`#+NAME: l0_corpus_directory`)!
        (let-values (((ctx _dids _tel) (ics-unified-org-fold-query st "Adobe Photoshop laptop" ctx-budget: 2050)))
          (let ((scanned (org-scan-projection-document ctx '("TODO" "ACTIVE" "HYPOTHESIS") '("DONE" "SUPERSEDED" "RETRACTED" "UNCERTAIN"))))
            (check (and (string-contains ctx "#+NAME: l0_corpus_directory") #t) => #t)
            (check (fx>= (length (.ref scanned 'tables)) 1) => #t)))
        ;; Verify W3C-ARIA parent container scoping keeps `[menu:List Actions]` separate from `[combobox:Filters]`!
        (let* ((aria-lines '("menu 'List Actions'"
                             "menuitem 'View'"
                             "menuitem 'Group By'"
                             "menuitem 'Show'"
                             "combobox 'Filters'"
                             "option 'Edit personal filters'"
                             "option 'Incident Mobile'"
                             "option 'Incident Portal'"))
               (inv (ics-extract-aria-ast-role-inventory aria-lines))
               (txt (ics-render-aria-ast-role-inventory inv max-bpe: 220 phrases: '("Filters"))))
          (check (and (string-contains txt "[menu:List Actions]") #t) => #t)
          (check (and (string-contains txt "[combobox:Filters]") #t) => #t)
          (check (and (string-contains txt "Incident Mobile ; Incident Portal") #t) => #t))))))
