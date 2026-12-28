;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unit & Property-Based Verification Suite for `ReasoningLineageEvidencePolicy.`
;;; (`Theorems 93, 157a-b, 158`):
;;;   1. Theorem 157a: Exact Bayesian Posterior Causal Link Dominance (`W_Bayes(2)=1000`
;;;      strictly dominates up to `11` boilerplate `df>=12` atoms; antitone; equivariant).
;;;   2. Theorem 157b: Real `:gerbil-ascent` `ascent-verify-lineage-dag` acyclicity
;;;      (`SCC = 0`) + 2-hop chronological causal lineage resolution across timestamps!
;;;   3. Theorem 93 Generalized: Same-domain Outcome-Contrast pairing (`failure <-> success`).
;;;   4. Theorem 158: Byte-Exact Orgize Stratum-2 Append Prefix Conservation across
;;;      0, 1, and 2 trailing newlines + UTF-8 content (`pfx_ok = #t` 100% of the time!).
;;;   5. Non-poisoning `closed_world_premise_audit` (code placeholders with `_` ignored).

(import :std/test
        (only-in :std/string/misc string-trim)
        (prefix-in :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/reasoning-lineage-evidence-memory rle.)
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/unified-org-fold-memory
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/epistemic-dred-unfold-bridge)

(export reasoning-lineage-evidence-memory-test)

(def (%str-contains? (hay : :string) (needle : :string)) => :boolean
  (let ((hn (string-length hay)) (nn (string-length needle)))
    (if (fx= nn 0)
      #t
      (let lp ((i 0))
        (cond ((fx> (fx+ i nn) hn) #f)
              ((string=? (substring hay i (fx+ i nn)) needle) #t)
              (else (lp (fx+ i 1))))))))

(def reasoning-lineage-evidence-memory-test
  (test-suite "Reasoning Lineage Evidence & Byte-Exact Unfold Memory (Theorems 157-158)"

    (test-case "Theorem 157a: Bayesian Posterior Link Weight antitone & rare-bridge dominance"
      (check (rle.bayesian-causal-link-weight 0) => 0)
      (check (rle.bayesian-causal-link-weight 1) => 0)
      (check (rle.bayesian-causal-link-weight 2) => 1000)
      (check (rle.bayesian-causal-link-weight 3) => 500)
      (check (rle.bayesian-causal-link-weight 12) => 90)
      ;; Antitonicity across df in 2..40
      (do ((d 2 (fx+ d 1))) ((fx>= d 40))
        (check (fx>= (rle.bayesian-causal-link-weight d)
                     (rle.bayesian-causal-link-weight (fx+ d 1)))
               => #t))
      ;; Strict Rare-Bridge Dominance: 1 df=2 bridge beats 11 df>=12 boilerplate atoms
      (for-each
        (lambda (d)
          (for-each
            (lambda (k)
              (check (fx< (fx* k (rle.bayesian-causal-link-weight d))
                          (rle.bayesian-causal-link-weight 2))
                     => #t))
            '(1 3 5 8 11)))
        '(12 15 20 50)))

    (test-case "Theorem 157a+b: Bayesian 1-hop beats boilerplate AND 2-hop lineage surfaces indirect update"
      (let ((st (make-fresh-unified-org-fold-store)))
        ;; 12 filler docs containing boilerplate words "tips", "watch", "things"
        (do ((i 0 (fx+ i 1))) ((fx>= i 12))
          (let ((did (string-append "filler_" (number->string i))))
            (ics-unified-org-fold-ingest-document!
              st
              (make-ics-org-fold-document
                did (string-append "General chat " did) (+ 202501010000 i) "2025-01-01"
                "tenant_primary" "chat" '()
                (list (make-ics-org-fold-section
                        did 0 "user" "2025-01-01"
                        '("Here are helpful tips to watch for great things in daily workflow.")
                        '() '() ""))
                32))))
        ;; t=100: Initial fact & rule linking build_tool -> synthari + boilerplate words
        (ics-unified-org-fold-ingest-document!
          st
          (make-ics-org-fold-document
            "doc_init" "Project setup" 202502010000 "2025-02-01"
            "tenant_primary" "chat" '()
            (list (make-ics-org-fold-section
                    "doc_init" 0 "user" "2025-02-01"
                    '("Our build tool is Zelthra Pack when using Synthari framework. Good tips to watch for things.")
                    '() '() ""))
            48))
        ;; t=200: Intermediate architecture link (Synthari -> Quorix, introduces bridge "kestrelcore")
        (ics-unified-org-fold-ingest-document!
          st
          (make-ics-org-fold-document
            "doc_mid" "Framework migration" 202503010000 "2025-03-01"
            "tenant_primary" "chat" '()
            (list
              ;; Section 0: boilerplate distractor (shares 3 boilerplate words!)
              (make-ics-org-fold-section
                "doc_mid" 0 "user" "2025-03-01"
                '("Random package manager tips to watch for things later.")
                '() '() "")
              ;; Section 1: TRUE unique df=2 bridge ("synthari") + 2-hop bridge ("kestrelcore")
              (make-ics-org-fold-section
                "doc_mid" 1 "user" "2025-03-01"
                '("We migrated off Synthari to Quorix Forge using Kestrelcore pipeline.")
                '() '() ""))
            64))
        ;; t=300: 2-hop downstream consequence referencing Kestrelcore!
        (ics-unified-org-fold-ingest-document!
          st
          (make-ics-org-fold-document
            "doc_hop2" "Downstream rollout" 202504010000 "2025-04-01"
            "tenant_primary" "chat" '()
            (list (make-ics-org-fold-section
                    "doc_hop2" 0 "user" "2025-04-01"
                    '("Kestrelcore pipeline switched our deployment to bluegreen-v9.")
                    '() '() ""))
            36))
        ;; Query about build tool -> MUST select `doc_mid#1` (NOT boilerplate `doc_mid#0`!)
        ;; AND surface 2-hop downstream `doc_hop2#0` + certify DAG (`lineage-dag-valid? = #t`)!
        (let-values (((ctx ret-dids tel)
                      (ics-unified-org-fold-query
                        st "What is our build tool?"
                        ctx-budget: 2800 top-docs: 4 top-secs: 6)))
          (check (%str-contains? ctx "Quorix Forge") => #t)
          (check (%str-contains? ctx "doc_mid#1") => #t)
          (check (%str-contains? ctx "bluegreen-v9") => #t)
          (check (%str-contains? ctx "LINEAGE_DAG_CERTIFIED: ascent-scc-0") => #t)
          (check (cdr (assq 'lineage-dag-valid? tel)) => #t)
          (check (pair? (member "doc_mid" ret-dids)) => #t))))

    (test-case "Theorem 93 Generalized: Same-domain Outcome-Contrast pairing (failure <-> success)"
      (let ((st (make-fresh-unified-org-fold-store)))
        (ics-unified-org-fold-ingest-document!
          st
          (make-ics-org-fold-document
            "traj_fail" "[FAILURE] Configure widget alpha" 202505010000 "2025-05-01"
            "tenant_primary" "workspace_a" '("outcome_failure")
            (list (make-ics-org-fold-section
                    "traj_fail" 0 "click_back" "page_editor"
                    '("Clicked Back in zyloxpanel editor and lost unsaved review.")
                    '() '() ""))
            32))
        (ics-unified-org-fold-ingest-document!
          st
          (make-ics-org-fold-document
            "traj_succ" "[SUCCESS] Configure widget alpha" 202505020000 "2025-05-02"
            "tenant_primary" "workspace_a" '("outcome_success")
            (list (make-ics-org-fold-section
                    "traj_succ" 0 "click_save" "page_editor"
                    '("Clicked Save Review in zyloxpanel editor instead of Back to persist.")
                    '() '() ""))
            32))
        (let-values (((ctx ret-dids _tel)
                      (ics-unified-org-fold-query
                        st "What happens if I click Back in zyloxpanel editor?"
                        ctx-budget: 2800 top-docs: 4 top-secs: 6)))
          (check (pair? (member "traj_fail" ret-dids)) => #t)
          (check (pair? (member "traj_succ" ret-dids)) => #t)
          (check (%str-contains? ctx "Save Review") => #t))))

    (test-case "Theorem 158: Byte-exact Orgize Stratum-2 append prefix conservation (0/1/2 newlines & UTF-8)"
      (let ((recs  '(("L2_SECTION" "doc1#0" "heading=note\nFULL_L2_CONTENT:\nVerified cafe-naive-resume payload" "chat" "tenant_primary" "doc1")))
            (qorg  "#+NAME: unfold_step_1\n#+BEGIN_SRC gql :dialect iso-39075 :eval yes :results drawer\nMATCH (n:Entity {id: 'doc1#0'}) RETURN n;\n#+END_SRC\n"))
        (for-each
          (lambda (base)
            (let-values (((upd rec)
                          (ics-eval-gql-match-unfold-records-into-context
                            recs '() '() base qorg
                            block-name: "unfold_step_1"
                            active-tenant: "tenant_primary"
                            unfold-budget: 400
                            query-text: "Verified payload")))
              (check (ics-dred-gql-unfold-context-receipt-prefix-conserved? rec) => #t)
              (check (string=? (substring upd 0 (string-length base)) base) => #t)
              (check (%str-contains? upd "Verified cafe-naive-resume payload") => #t)))
          (list
            "* Anchor\n:PROPERTIES:\n:EMUU_STRATUM: 0\n:END:\nNo trailing newline"
            "* Anchor\n:PROPERTIES:\n:EMUU_STRATUM: 0\n:END:\nOne trailing newline\n"
            "* Anchor\n:PROPERTIES:\n:EMUU_STRATUM: 0\n:END:\nTwo trailing newlines\n\n"
            "* Anchor UTF8 — na\u00efve\n:PROPERTIES:\n:EMUU_STRATUM: 0\n:END:\nUTF-8 line\n\n"))))

    (test-case "Closed-world audit ignores underscore code placeholders (no false premise-refuted)"
      (let ((st (make-fresh-unified-org-fold-store)))
        (ics-unified-org-fold-ingest-document!
          st
          (make-ics-org-fold-document
            "doc_forum" "Forum guide" 202506010000 "2025-06-01"
            "tenant_primary" "forum" '()
            (list (make-ics-org-fold-section
                    "doc_forum" 0 "step_0" "forum"
                    '("Filter submissions by clicking the author link on a post.")
                    '() '() ""))
            24))
        (let-values (((ctx _dids _tel)
                      (ics-unified-org-fold-query
                        st "What happens when searching for 'author_name' on the forum?"
                        ctx-budget: 2800)))
          (check (%str-contains? ctx "VERDICT: premise-refuted") => #f))))))
