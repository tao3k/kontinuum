;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Branch-Complete Pure PBT Suite for Constitutional Law 9B:
;;;   `reasoning/temporal-causality/epistemic-gql-org-symbiotic.ss`

(import :std/test
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-gql-org-translator
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-gql-org-symbiotic)

(export epistemic-gql-org-symbiotic-pure-pbt-test)

(def (%mk-sym-node id pid sub lv title tags mode branch auth)
  (make-epistemic-org-node
    id pid sub lv 1 title tags '() '() '() '() #t
    mode branch 1 1000 1 auth "tenant-s" 200 100 50 '()))

(def (%build-sym-index)
  (let* ((nodes
          (list
            (%mk-sym-node "n-root" #f "sub-a" 1 "Root" '("root") +EPISTEMIC-MODE-COMMITTED+ 0 2)
            (%mk-sym-node "n-mid" "n-root" "sub-a" 2 "Mid" '("mid") +EPISTEMIC-MODE-COMMITTED+ 0 0)
            (%mk-sym-node "n-leaf" "n-mid" "sub-a" 3 "Leaf" '("leaf") +EPISTEMIC-MODE-COMMITTED+ 0 0)
            (%mk-sym-node "n-ret" "n-root" "sub-a" 2 "Retracted" '("old") +EPISTEMIC-MODE-RETRACTED-SUPERSEDED+ 0 0)))
         (edges
          (list
            (make-epistemic-lateral-edge "n-root" "n-mid" 'causes +EPISTEMIC-MODE-COMMITTED+ 0 1 1000 1)
            (make-epistemic-lateral-edge "n-mid" "n-leaf" 'supports +EPISTEMIC-MODE-COMMITTED+ 0 1 1000 1)))
         (ht (make-hash-table)))
    (for-each (lambda (n) (hash-put! ht (epistemic-org-node-id n) n)) nodes)
    (epistemic-build-org-graph-index (make-epistemic-org-graph nodes edges ht))))

(def epistemic-gql-org-symbiotic-pure-pbt-test
  (test-suite "epistemic-gql-org-symbiotic-pure-pbt-test"
    (test-case "symbiotic query calibration repairs delimiters, parses sexpr/GQL, and prunes ghosts"
      (let* ((idx (%build-sym-index))
             (ctx (make-epistemic-mvcc-query-ctx 10 10 0 "tenant-s" 4))
             ;; Unbalanced parens + quotes + comment + ghost ID
             (r-rep (symbiotic-machine-calibrate-query
                      "; comment\n(or (id \"n-root\") (id \"ghost-99" idx ctx))
             ;; Single-quote and bracket delimiter repair + id-in + subtree + lateral-reach + lateral-path
             (r-gql (symbiotic-machine-calibrate-query
                      "MATCH (n:OrgNode) WHERE n.id = 'n-root" idx ctx))
             (r-ast (symbiotic-machine-calibrate-query
                      (sexpr->iso-gql-ast '(and (id-in ("n-root" "ghost-x")) (subtree "sub-a"))) idx ctx))
             (r-bad (symbiotic-machine-calibrate-query ")" idx ctx))
             (r-all-ghost (symbiotic-machine-calibrate-query
                            '(and (id-in ("ghost-a")) (subtree "ghost-sub")) idx ctx))
             (r-lat (symbiotic-machine-calibrate-query
                      '(or (lateral-reach (id "n-root") ("CAUSES") 2)
                           (lateral-path (id "n-root") (id "n-leaf") ("CAUSES" "SUPPORTS") 3))
                      idx ctx))
             (r-short-lat (symbiotic-machine-calibrate-query
                            '(or (lateral-reach (id "n-root"))
                                 (lateral-path (id "n-root") (id "n-leaf"))
                                 (id-in "not-a-list")
                                 (not (id "ghost-z")))
                            idx ctx))
             ;; S-expr parser tokens: escaped char inside string (kills L194), #t/#f/fixnum,
             ;; comment inside list (kills L167), and unbalanced GQL paren (kills L110)
             (r-tok (symbiotic-machine-calibrate-query
                      "(and ; inline comment\n (id \"n-r\\oot\") (tag \"root\"))" idx ctx))
             (r-unbal-gql (symbiotic-machine-calibrate-query
                            "MATCH (n:OrgNode WHERE n.id = 'n-root'" idx ctx))
             (r-brk (symbiotic-machine-calibrate-query
                      "MATCH (n)-[r:CAUSES" idx ctx))
             (r-nonpair (symbiotic-machine-calibrate-query 42 idx ctx)))
        (check (symbiotic-query-calibration-receipt-admitted? r-rep) => #t)
        (check (symbiotic-query-calibration-receipt-repaired-syntax? r-rep) => #t)
        (check (member "ghost-99" (symbiotic-query-calibration-receipt-pruned-ghost-ids r-rep)) => '("ghost-99"))
        (check (member "n-root" (symbiotic-query-calibration-receipt-matched-ids r-rep)) => '("n-root"))
        (check (symbiotic-query-calibration-receipt-origin-language r-gql) => 'iso-gql)
        (check (symbiotic-query-calibration-receipt-admitted? r-gql) => #t)
        (check (symbiotic-query-calibration-receipt-origin-language r-ast) => 'iso-gql)
        (check (symbiotic-query-calibration-receipt-admitted? r-ast) => #t)
        (check (symbiotic-query-calibration-receipt-admitted? r-bad) => #f)
        (check (symbiotic-query-calibration-receipt-reason r-bad) => 'malformed-llm-query-rejected)
        (check (symbiotic-query-calibration-receipt-admitted? r-all-ghost) => #t)
        (check (null? (symbiotic-query-calibration-receipt-matched-ids r-all-ghost)) => #t)
        (check (symbiotic-query-calibration-receipt-admitted? r-lat) => #t)
        (check (symbiotic-query-calibration-receipt-admitted? r-short-lat) => #t)
        (check (symbiotic-query-calibration-receipt-admitted? r-tok) => #t)
        (check (member "n-root" (symbiotic-query-calibration-receipt-matched-ids r-tok)) => '("n-root"))
        (check (symbiotic-query-calibration-receipt-admitted? r-unbal-gql) => #t)
        (check (member "n-root" (symbiotic-query-calibration-receipt-matched-ids r-unbal-gql)) => '("n-root"))
        (check (symbiotic-query-calibration-receipt-admitted? r-nonpair) => #f)
        (check (symbiotic-query-calibration-receipt-repaired-syntax? r-brk) => #t)))

    (test-case "symbiotic enrichment parsing and constitutional gate calibration"
      (let* ((idx (%build-sym-index))
             (ctx-comm (make-epistemic-mvcc-query-ctx 10 10 0 "tenant-s" 4))
             (ctx-wif  (make-epistemic-mvcc-query-ctx 10 10 2 "tenant-s" 4))
             (parsed (symbiotic-parse-llm-enrichment-lines
                       (string-append
                         "IGNORE short\n"
                         "ENRICH EDGE n-root -> n-leaf CAUSES\n"
                         "ENRICH TAG n-mid verified\n"
                         "ENRICH PROP n-mid summary = multi word value\n")))
             (extra
              (list
                ;; Rejections: dangling src, invisible src, dangling dst, invisible dst, self-loop, SCC cycle
                (make-llm-enrichment-proposal 'add-tag "no-src" #f "t" #f 0 "llm")
                (make-llm-enrichment-proposal 'add-tag "n-ret" #f "t" #f 0 "llm")
                (make-llm-enrichment-proposal 'add-lateral-edge "n-root" "no-dst" 'causes #f 0 "llm")
                (make-llm-enrichment-proposal 'add-lateral-edge "n-root" "n-ret" 'causes #f 0 "llm")
                (make-llm-enrichment-proposal 'add-lateral-edge "n-root" "n-root" 'causes #f 0 "llm")
                (make-llm-enrichment-proposal 'add-lateral-edge "n-leaf" "n-root" 'causes #f 0 "llm")
                ;; Empty tag / empty prop / authority dominance on prop & fact / valid fact / dup tag / unknown kind
                (make-llm-enrichment-proposal 'add-tag "n-mid" #f "   " #f 0 "llm")
                (make-llm-enrichment-proposal 'add-prop "n-mid" #f "" "v" 0 "llm")
                (make-llm-enrichment-proposal 'add-prop "n-root" #f "k" "v" 0 "llm")
                (make-llm-enrichment-proposal 'add-fact "n-root" #f 'subj (cons 'pred "v") 0 "llm")
                (make-llm-enrichment-proposal 'add-fact "n-mid" #f 'subj (cons 'pred "v") 0 "llm")
                (make-llm-enrichment-proposal 'add-tag "n-mid" #f "mid" #f 0 "llm")
                (make-llm-enrichment-proposal 'bogus-kind "n-mid" #f "x" #f 0 "llm"))))
        (check (length parsed) => 3)
        (let-values (((_g1 _idx1 rc1)
                      (symbiotic-machine-calibrate-enrichments (append parsed extra) idx ctx-comm)))
          (check (symbiotic-enrichment-calibration-receipt-admitted-count rc1) => 5)
          (check (symbiotic-enrichment-calibration-receipt-rejected-count rc1) => 11)
          (check (symbiotic-enrichment-calibration-receipt-committed-writeback-ok? rc1) => #t)
          (check (symbiotic-enrichment-calibration-receipt-ephemeral-quarantined? rc1) => #f)
          (let ((reasons (map cdr (symbiotic-enrichment-calibration-receipt-rejected-with-reasons rc1))))
            (check (and (memq 'dangling-endpoint reasons) #t) => #t)
            (check (and (memq 'retracted-or-invisible-endpoint reasons) #t) => #t)
            (check (and (memq 'scc-causal-cycle-rejected reasons) #t) => #t)
            (check (and (memq 'empty-tag-rejected reasons) #t) => #t)
            (check (and (memq 'empty-prop-rejected reasons) #t) => #t)
            (check (and (memq 'authority-dominance-rejected reasons) #t) => #t)
            (check (and (memq 'unknown-enrichment-kind reasons) #t) => #t)))
        ;; What-if branch quarantines enrichments
        (let-values (((_g2 _idx2 rc2)
                      (symbiotic-machine-calibrate-enrichments parsed idx ctx-wif)))
          (check (symbiotic-enrichment-calibration-receipt-admitted-count rc2) => 3)
          (check (symbiotic-enrichment-calibration-receipt-ephemeral-quarantined? rc2) => #t)
          (check (symbiotic-enrichment-calibration-receipt-committed-writeback-ok? rc2) => #f))))))
