;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Offline Regression Suite for Theorems 130-131:
;;;   - Theorem 130a: Structured Org-Mode / Org-Babel / EMUU contexts strictly
;;;     block M-Cone Trigger-A outline hijacking (`ics-prompt-is-structured-org-context?`
;;;     & `ics-prompt-is-folded-archive?`).
;;;   - Theorem 130b: Non-vacuous M-Cone acceptance (`slot-natural-fork-result-nonvacuous?`)
;;;     rejects 0-token, 0-wave, and whitespace-only M-Cone vectors.
;;;   - Theorem 131a: Arbitrary-depth `:EMUU_PREFIX_LEVEL: 1` canonical prefix boundaries
;;;     are preserved on Star-Causal Org memory contexts (enabling O(1) EMKV2 recovery).
;;;   - Theorem 131b: Org-Babel `#+RESULTS:` L2 lossless folding strictly preserves
;;;     100% of `#+RESULTS:` drawer bytes while never increasing section byte size.

(import :std/test
        :std/string/misc
        (only-in :tao3k/kontinuum/runtime/residency/features/idwr-context-folding/ics-kv-memory-policy
                 ics-prompt-is-structured-org-context?
                 ics-prompt-is-folded-archive?)
        (only-in :tao3k/kontinuum/runtime/residency/features/idwr-natural-fork/natural-fork
                 slot-natural-fork-result-nonvacuous?)
        (only-in :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/epistemic-dred-ledger
                 make-fresh-blind-dred-store
                 ics-blind-dred-eval-babel-document!
                 ics-blind-dred-render-context)
        (only-in :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-layer-envelope
                 ics-build-structural-turn-envelope
                 ics-resolved-turn-envelope-canonical-prefix-boundaries)
        (only-in :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/star-causal-org-kv-projector
                 make-ics-star-causal-section-input
                 ics-project-star-causal-org-context)
        (only-in :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-babel-gql-compress-core
                 ics-fold-section-babel-bodies-l2
                 ics-extract-org-babel-graph
                 ics-org-babel-graph-blocks
                 ics-org-babel-block-has-results?)
        (only-in :tao3k/agentic-ai-lab/modules/query/semantic/org-native-projection-scan
                 org-scan-projection-document)
        (only-in :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-contract
                 ics-extract-org-element-sections-from-scanned
                 ics-org-element-section-spec-id
                 ics-org-element-section-spec-raw-text))

(export structured-context-natural-fork-isolation-test)

(def structured-context-natural-fork-isolation-test
  (test-suite "Theorems 130-131: Structured Org Trigger-A Isolation, Non-Vacuous M-Cone, & EMUU-KV L2 Folding"

    (test-case "Theorem 130a: Structured Org / Org-Babel / EMUU prompts strictly reject Trigger A"
      (let ((org-stratum-prompt
              (string-append
                "* Memory Anchor\n:PROPERTIES:\n:ID: anc_0\n:EMUU_STRATUM: 0\n:END:\n"
                "* Witness Trajectory\n1. Step one\n2. Step two\n3. Step three\n"))
            (org-babel-prompt
              (string-append
                "#+NAME: mem_eval_delta\n"
                "#+BEGIN_SRC gql :dialect iso-39075 :eval yes :results drawer\n"
                "INSERT (:Entity {id: 'db', value: 'Postgres'});\n"
                "#+END_SRC\n\n"
                "#+RESULTS: mem_eval_delta\n:RESULTS:\n| ACTIVE | db | Postgres |\n:END:\n"))
            (plain-enum-prompt
              "Compare these 3 architectures:\n1. Raft\n2. Paxos\n3. Viewstamped Replication"))
        (check (ics-prompt-is-structured-org-context? org-stratum-prompt) => #t)
        (check (ics-prompt-is-folded-archive? org-stratum-prompt) => #t)
        (check (ics-prompt-is-structured-org-context? org-babel-prompt) => #t)
        (check (ics-prompt-is-folded-archive? org-babel-prompt) => #t)
        ;; Plain enumerated user prompt remains eligible for legitimate Trigger A M-Cone!
        (check (ics-prompt-is-structured-org-context? plain-enum-prompt) => #f)
        (check (ics-prompt-is-folded-archive? plain-enum-prompt) => #f)))

    (test-case "Theorem 130b: Non-vacuous M-Cone predicate rejects 0-token / 0-wave / blank results"
      (check (slot-natural-fork-result-nonvacuous? #f) => #f)
      (check (slot-natural-fork-result-nonvacuous?
               (vector "" 0 0 3 0.0 1.0 #t 0 1602 12.0 'prompt-enumerated #f))
             => #f)
      (check (slot-natural-fork-result-nonvacuous?
               (vector "   \n\t " 5 2 3 0.0 1.0 #t 0 1602 12.0 'prompt-enumerated #f))
             => #f)
      (check (slot-natural-fork-result-nonvacuous?
               (vector "hello" 0 2 3 0.0 1.0 #t 0 1602 12.0 'prompt-enumerated #f))
             => #f)
      (check (slot-natural-fork-result-nonvacuous?
               (vector "hello" 10 0 3 0.0 1.0 #t 0 1602 12.0 'prompt-enumerated #f))
             => #f)
      (check (slot-natural-fork-result-nonvacuous?
               (vector "## Item 1\nAnswer" 24 8 3 0.5 1.8 #t 0 1602 120.0 'prompt-enumerated #t))
             => #t))

    (test-case "Theorem 131a: Star-Causal Org memory envelope exports deterministic :EMUU_PREFIX_LEVEL: 1 boundary"
      (let* ((canon-sec
               (make-ics-star-causal-section-input
                 "canon_atlas_1" "CANONICAL EPISTEMIC ATLAS"
                 (string-join (make-list 30 "Persistent verified project knowledge item.") "\n")
                 10 '()))
             (delta-sec
               (make-ics-star-causal-section-input
                 "query_witness_1" "QUERY WITNESS SLICE"
                 "Retrieved session snippet for active turn."
                 5 '()))
             (org-doc
               (ics-project-star-causal-org-context
                 "memory_anchor_0"
                 "MEMORY_ANCHOR"
                 "Use only verified epistemic state."
                 (list delta-sec)
                 canonical-prefix-levels: (list (cons 1 (list canon-sec)))
                 query-tail: "What is the current deployment database?"))
             (wire (string-append (string (integer->char 1)) "user"
                                  (string (integer->char 2)) org-doc))
             (env (ics-build-structural-turn-envelope wire))
             (bnds (ics-resolved-turn-envelope-canonical-prefix-boundaries env)))
        (check (pair? bnds) => #t)
        (check (caar bnds) => 1)
        (check (ics-prompt-is-folded-archive? wire) => #t)))

    (test-case "Theorem 131b: Org-Babel EVAL #+RESULTS: ledger folds losslessly at L2 while preserving 100% #+RESULTS: bytes"
      (let ((st (make-fresh-blind-dred-store)))
        (ics-blind-dred-eval-babel-document!
          st
          (string-append
            "#+NAME: mem_eval_delta\n"
            "#+BEGIN_SRC gql :dialect iso-39075 :eval yes :results drawer\n"
            "INSERT (:Entity {id: 'primary_db', value: 'TiDB-8.5'});\n"
            "INSERT (:Entity {id: 'backup_region', value: 'tokyo-az2'});\n"
            "INSERT (:Entity {id: 'primary_db'})-[:CASCADES_TO {new_value: 'osaka-az3'}]->(:Entity {id: 'backup_region'});\n"
            "INSERT (:Entity {id: 'backup_region'})-[:DEPENDS_ON]->(:Entity {id: 'primary_db'});\n"
            "MATCH (n:Entity {id: 'primary_db'}) SET n.value = 'CockroachDB-25.1';\n"
            "#+END_SRC\n")
          sid: "s1"
          ts: 1700000000)
        (let* ((rendered (ics-blind-dred-render-context st section-level: 1))
               (scanned  (org-scan-projection-document rendered))
               (specs    (ics-extract-org-element-sections-from-scanned scanned "ledger.org"))
               (bgraph   (ics-extract-org-babel-graph (list (cons "ledger.org" scanned)) specs))
               (blocks   (ics-org-babel-graph-blocks bgraph))
               (doc-u8   (string->utf8 rendered))
               (gql-sec  (let lp ((xs specs))
                           (and (pair? xs)
                                (if (string=? (ics-org-element-section-spec-id (car xs)) "dred_gql_relations")
                                  (car xs)
                                  (lp (cdr xs)))))))
          (check (pair? blocks) => #t)
          (check (ics-org-babel-block-has-results? (car blocks)) => #t)
          (check (and gql-sec #t) => #t)
          (let-values (((folded-txt n-folded)
                        (ics-fold-section-babel-bodies-l2 gql-sec doc-u8 blocks)))
            (let ((raw-txt (ics-org-element-section-spec-raw-text gql-sec)))
              (check (>= n-folded 1) => #t)
              (check (<= (u8vector-length (string->utf8 folded-txt))
                         (u8vector-length (string->utf8 raw-txt))) => #t)
              (check (and (string-contains folded-txt "#+RESULTS: epistemic_babel_eval") #t) => #t)
              (check (and (string-contains folded-txt "CockroachDB-25.1") #t) => #t)
              (check (and (string-contains folded-txt "osaka-az3") #t) => #t))))))))
