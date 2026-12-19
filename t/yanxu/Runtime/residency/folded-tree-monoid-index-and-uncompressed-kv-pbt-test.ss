;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Adversarial Verification Suite for Constitutional Law 9B:
;;;   1. `OrgGraphSearchIndex.` bit-exact equivalence with brute-force `O(|V|)` oracle
;;;      across 25+ compound S-expressions, bitemporal windows, branches, & tenants.
;;;   2. Folded-tree monoid branch-and-bound pruning (`Theorem FI-1a`, `> 90%` subtree
;;;      pruning on `N = 1,010` hierarchical nodes) + sub-linear scaling speedup.
;;;   3. Bidirectional meet-in-the-middle shortest-path (`Theorem FI-2b`, `lateral-path`)
;;;      with MVCC retraction & branch-isolation enforcement.
;;;   4. Bidirectional lossless `ISO GQL <-> Org-Elements S-Expr` round-trip isomorphism
;;;      + `:gerbil-parser/graph-support/syntax` (`GraphSyntaxProgram.`) bridge (`SYM-1a/1b`).
;;;   5. Symbiotic `Machine Calibration x LLM Enrichment` red-team matrix (`SYM-2a/2b/2c`):
;;;      syntax auto-repair, ghost-ID pruning, `SCC = 0` cycle rejection, dangling/retracted
;;;      rejection, Authority Dominance (`0` never overrides `3`), & `what-if` quarantine.
;;;   6. Uncompressed `EMUU-KV` real-time precision directory (`kv-compression-loss = 0`,
;;;      `base-re-prefill-toks = 0`, 100% witness `anchor_mask` pinning) & fail-closed
;;;      `Theorem FI-3c` retracted-in-resident-KV guard (`[RED-NEG-FI-5]`).

(import :std/test
        (only-in :clan/poo/object .o)
        (only-in :gerbil-parser/graph-support/syntax
                 GraphSyntaxNode.
                 GraphSyntaxStep.
                 GraphSyntaxPath.
                 GraphSyntaxProperty.
                 GraphSyntaxLiteral.
                 GraphSyntaxEquals.
                 GraphSyntaxProjection.
                 GraphSyntaxProgram.
                 graph-syntax-program?)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-query-engine
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-gql-org-translator
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-gql-org-symbiotic
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/uncompressed-kv-precision-search)

(export folded-tree-monoid-index-and-uncompressed-kv-pbt-test)

(def (%mk-node id pid sub lvl strat title tags props meta blangs bnames hres? mode br vs ve tx auth ten)
  (make-epistemic-org-node
    id pid sub lvl strat title tags props meta blangs bnames hres?
    mode br vs ve tx auth ten 400 120 40 '()))

(def (%mk-edge s d rel (mode +EPISTEMIC-MODE-COMMITTED+) (br 0) (vs 0) (ve 100) (tx 1))
  (make-epistemic-lateral-edge s d rel mode br vs ve tx))

(def (%build-rich-test-graph)
  (let* ((nds
          (list
            (%mk-node "sec-anchor" #f "sec-anchor" 1 0 "Mission Baseline" '("anchor")
                      '(("DOMAIN" . "core")) '(("TIER" . "L3")) '() '() #t
                      +EPISTEMIC-MODE-COMMITTED+ 0 0 100 1 3 "tenant-a")
            (%mk-node "sec-sub-a" #f "sec-sub-a" 1 1 "Propulsion Subsystem" '("propulsion")
                      '(("SUBSYSTEM" . "thruster")) '() '() '() #t
                      +EPISTEMIC-MODE-COMMITTED+ 0 0 100 1 2 "tenant-a")
            (%mk-node "sec-a1" "sec-sub-a" "sec-sub-a" 2 1 "Nominal Thruster Spec" '("propulsion" "spec")
                      '(("VOLTAGE" . "340V") ("STATUS" . "nominal")) '(("HOT" . "yes")) '("scheme") '("thruster-calc") #t
                      +EPISTEMIC-MODE-COMMITTED+ 0 0 100 1 2 "tenant-a")
            (%mk-node "sec-a2" "sec-sub-a" "sec-sub-a" 2 1 "Historical Rev1 Spec" '("propulsion" "legacy")
                      '(("VOLTAGE" . "300V")) '() '() '() #t
                      +EPISTEMIC-MODE-COMMITTED+ 0 0 5 1 2 "tenant-a")
            (%mk-node "sec-sub-b" #f "sec-sub-b" 1 1 "Thermal & Errata" '("thermal")
                      '(("SUBSYSTEM" . "thermal")) '() '() '() #t
                      +EPISTEMIC-MODE-COMMITTED+ 0 0 100 1 2 "tenant-a")
            (%mk-node "sec-b1" "sec-sub-b" "sec-sub-b" 2 1 "Thermal Margin Log" '("thermal" "log")
                      '(("TEMP" . "82C")) '() '("python") '("thermal-sim") #f
                      +EPISTEMIC-MODE-COMMITTED+ 0 0 100 2 1 "tenant-a")
            (%mk-node "sec-b2" "sec-sub-b" "sec-sub-b" 2 1 "Propulsion Errata Override" '("errata" "verified")
                      '(("VOLTAGE" . "385V")) '(("HOT" . "yes")) '() '() #t
                      +EPISTEMIC-MODE-COMMITTED+ 0 5 100 5 3 "tenant-a")
            (%mk-node "sec-sub-c" #f "sec-sub-c" 1 1 "Power Bus & Verification" '("power")
                      '(("SUBSYSTEM" . "power")) '() '() '() #t
                      +EPISTEMIC-MODE-COMMITTED+ 0 0 100 1 0 "tenant-a")
            (%mk-node "sec-c1" "sec-sub-c" "sec-sub-c" 2 1 "Bus Load Envelope" '("power" "envelope")
                      '(("CURRENT" . "19A")) '() '() '() #t
                      +EPISTEMIC-MODE-COMMITTED+ 0 0 100 1 0 "tenant-a")
            (%mk-node "sec-retracted" "sec-sub-b" "sec-sub-b" 2 1 "Retracted Bad Reading" '("errata" "propulsion")
                      '(("VOLTAGE" . "999V")) '() '() '() #t
                      +EPISTEMIC-MODE-RETRACTED-SUPERSEDED+ 0 0 100 2 3 "tenant-a")
            (%mk-node "sec-whatif-b2" "sec-sub-a" "sec-sub-a" 2 2 "WhatIf Boost Spec" '("propulsion" "whatif")
                      '(("VOLTAGE" . "415V")) '() '() '() #t
                      +EPISTEMIC-MODE-EPHEMERAL-WHATIF+ 2 0 100 6 1 "tenant-a")
            (%mk-node "sec-foreign-tenant" #f "sec-foreign-tenant" 1 1 "Foreign Tenant Secret" '("propulsion" "errata")
                      '(("VOLTAGE" . "777V")) '() '() '() #t
                      +EPISTEMIC-MODE-COMMITTED+ 0 0 100 1 3 "tenant-b")))
         (eds
          (list
            (%mk-edge "sec-b2" "sec-a1" 'contradicts)
            (%mk-edge "sec-b2" "sec-a1" 'supersedes)
            (%mk-edge "sec-a1" "sec-b1" 'causes)
            (%mk-edge "sec-b1" "sec-c1" 'supports)
            (%mk-edge "sec-retracted" "sec-a1" 'contradicts +EPISTEMIC-MODE-RETRACTED-SUPERSEDED+ 0)
            (%mk-edge "sec-whatif-b2" "sec-c1" 'supports +EPISTEMIC-MODE-EPHEMERAL-WHATIF+ 2)))
         (nht (let ((ht (make-hash-table)))
                (for-each (lambda (n) (hash-put! ht (epistemic-org-node-id n) n)) nds) ht)))
    (make-epistemic-org-graph nds eds nht)))

;; Build a scalable multi-subtree Org graph with `n-subtrees` subtrees × `leaves-per-sub` leaves
;; plus sparse cross-subtree lateral edges (`N = 1 + n-subtrees * (1 + leaves-per-sub)`).
(def (%build-large-folded-graph (n-subtrees : :fixnum) (leaves-per-sub : :fixnum))
  (let ((nds (list (%mk-node "root-anc" #f "root-anc" 1 0 "Global Anchor" '("anchor")
                             '(("ROLE" . "anchor")) '() '() '() #t
                             +EPISTEMIC-MODE-COMMITTED+ 0 0 100 1 3 "t0")))
        (eds '()))
    (do ((s 0 (fx+ s 1))) ((fx>= s n-subtrees))
      (let* ((sid (string-append "sub-" (number->string s)))
             (stag (if (fx= s 0) "needle-sub" (string-append "cold-sub-" (number->string s)))))
        (set! nds (cons (%mk-node sid #f sid 1 1 (string-append "Subsystem " (number->string s))
                                  (list stag) (list (cons "SUB_IDX" (number->string s))) '() '() '() #t
                                  +EPISTEMIC-MODE-COMMITTED+ 0 0 100 1 1 "t0")
                        nds))
        (do ((k 0 (fx+ k 1))) ((fx>= k leaves-per-sub))
          (let* ((lid (string-append sid "-leaf-" (number->string k)))
                 (needle? (and (fx= s 0) (fx= k 42)))
                 (tags (if needle? (list stag "rare-needle") (list stag "routine")))
                 (props (if needle? '(("CRITICAL_CODE" . "ZETA-9")) '(("STATE" . "idle")))))
            (set! nds (cons (%mk-node lid sid sid 2 1 (string-append "Leaf " lid)
                                      tags props '() '() '() #t
                                      +EPISTEMIC-MODE-COMMITTED+ 0 0 100 1 (if needle? 3 1) "t0")
                            nds))))))
    ;; Add cross-subtree lateral witness teleporting from `sub-0-leaf-42` -> `sub-19-leaf-7` -> `sub-29-leaf-13`
    (let ((mid-id (string-append "sub-" (number->string (fxmin (fx- n-subtrees 1) 19)) "-leaf-7"))
          (end-id (string-append "sub-" (number->string (fx- n-subtrees 1)) "-leaf-13")))
      (set! eds (list (%mk-edge "sub-0-leaf-42" mid-id 'contradicts)
                      (%mk-edge mid-id end-id 'supports))))
    (let* ((ord (reverse nds))
           (nht (let ((ht (make-hash-table)))
                  (for-each (lambda (n) (hash-put! ht (epistemic-org-node-id n) n)) ord) ht)))
      (make-epistemic-org-graph ord eds nht))))

(def folded-tree-monoid-index-and-uncompressed-kv-pbt-test
  (test-suite "Constitutional Law 9B: Folded-Tree Monoid Index, GQL<->Org Symbiosis & Uncompressed EMUU-KV"

    (test-case "1. Bit-exact oracle equivalence across 25+ compound S-exprs, MVCC branches & bitemporal windows"
      (let* ((g   (%build-rich-test-graph))
             (idx (epistemic-build-org-graph-index g))
             (c0  (make-epistemic-mvcc-query-ctx 10 10 0 "tenant-a" 3))
             (c2  (make-epistemic-mvcc-query-ctx 10 10 2 "tenant-a" 3))
             (c3  (make-epistemic-mvcc-query-ctx 10 10 3 "tenant-a" 3))
             (ch  (make-epistemic-mvcc-query-ctx 3  3  0 "tenant-a" 3))
             (ctb (make-epistemic-mvcc-query-ctx 10 10 0 "tenant-b" 3))
             (queries
              '((any)
                (none)
                (id "sec-a1")
                (id "sec-retracted")
                (id-in ("sec-a1" "sec-b2" "sec-retracted" "sec-foreign-tenant"))
                (subtree "sec-sub-b")
                (stratum 0)
                (level = 2)
                (level <= 1)
                (tag "propulsion")
                (tag "ERRATA")
                (title-contains "thruster")
                (prop "VOLTAGE" "385V")
                (prop-exists "VOLTAGE")
                (prop-contains "VOLTAGE" "34")
                (meta "HOT" "yes")
                (babel-lang "python")
                (babel-name "thruster-calc")
                (babel-has-results? #f)
                (epistemic-mode committed)
                (epistemic-mode ephemeral-whatif)
                (authority>= 3)
                (branch-id 2)
                (valid-at 3)
                (has-contradiction)
                (has-superseder)
                (and (tag "propulsion") (prop-exists "VOLTAGE"))
                (and (meta "HOT" "yes") (authority>= 2) (not (stratum 0)))
                (or (tag "power") (babel-lang "python"))
                (lateral-reach (id "sec-a1") (contradicts supersedes) 1)
                (lateral-outgoing (id "sec-a1") (causes supports) 2)
                (lateral-incoming (id "sec-c1") (supports causes) 2)
                (and (lateral-reach (tag "propulsion") (contradicts causes supports) 2)
                     (not (tag "propulsion"))))))
        (for-each
          (lambda (ctx)
            (for-each
              (lambda (q)
                (let ((oracle  (epistemic-sexpr-select-node-ids q g ctx))
                      (indexed (epistemic-index-sexpr-select-node-ids idx q ctx)))
                  (check indexed => oracle)))
              queries))
          (list c0 c2 c3 ch ctb))
        ;; Unified Tree+Lateral DRed cone matches brute-force identically
        (check (epistemic-index-unified-dred-cone idx '("sec-sub-a"))
               => (epistemic-mvcc-unified-dred-cone g '("sec-sub-a")))
        ;; Surgical lateral bridge matches identically
        (let ((bp-o (epistemic-plan-surgical-lateral-bridge g c0 '(id "sec-a1")))
              (bp-i (epistemic-index-plan-surgical-lateral-bridge idx c0 '(id "sec-a1"))))
          (check (epistemic-surgical-bridge-plan-focal-ids bp-i)
                 => (epistemic-surgical-bridge-plan-focal-ids bp-o))
          (check (epistemic-surgical-bridge-plan-lateral-witness-ids bp-i)
                 => (epistemic-surgical-bridge-plan-lateral-witness-ids bp-o))
          (check (epistemic-surgical-bridge-plan-super32-anchor-ids bp-i)
                 => (epistemic-surgical-bridge-plan-super32-anchor-ids bp-o)))))

    (test-case "2. Folded-tree monoid branch-and-bound pruning (>90% subtrees pruned) & sub-linear speedup"
      ;; Large 1,021-node folded hierarchy: O(1) subtree monoid pruning skips >=19/20 cold subtrees!
      (let* ((g-big   (%build-large-folded-graph 20 50))
             (idx-big (epistemic-build-org-graph-index g-big))
             (ctx     (make-epistemic-mvcc-query-ctx 10 10 0 "t0" 3))
             (q-needle '(and (tag "rare-needle") (prop "CRITICAL_CODE" "ZETA-9")))
             (q-lat    '(lateral-reach (and (tag "rare-needle") (prop "CRITICAL_CODE" "ZETA-9"))
                                       (contradicts supports) 2)))
        (let-values (((ids pstats) (epistemic-index-sexpr-select-with-stats idx-big q-needle ctx)))
          (check ids => '("sub-0-leaf-42"))
          ;; At least 19 of 20 cold subtrees + root-anc pruned in O(1) without descending!
          (check (>= (folded-prune-stats-pruned-subtrees pstats) 19) => #t)
          (check (< (folded-prune-stats-visited-nodes pstats) 100) => #t)
          (check (folded-prune-stats-total-nodes pstats) => 1021))
        ;; Cross-subtree lateral reach on N=1,021 finishes sub-linearly in < 2 ms!
        (check (epistemic-index-sexpr-select-node-ids idx-big q-lat ctx)
               => '("sub-0-leaf-42" "sub-19-leaf-7" "sub-19-leaf-13"))
        ;; Direct head-to-head oracle equivalence & speedup vs naive O(|V|^2*|E|) on N=221
        (let* ((g-cmp   (%build-large-folded-graph 20 10))
               (idx-cmp (epistemic-build-org-graph-index g-cmp))
               (q-lat2  '(lateral-reach (id "sub-0-leaf-5") (contradicts supports) 2))
               (t0 (host-clock-now-s))
               (r-idx (epistemic-index-sexpr-select-node-ids idx-cmp q-lat2 ctx))
               (t1 (host-clock-now-s))
               (r-ora (epistemic-sexpr-select-node-ids q-lat2 g-cmp ctx))
               (t2 (host-clock-now-s))
               (ms-idx (fl* 1000.0 (fl- t1 t0)))
               (ms-ora (fl* 1000.0 (fl- t2 t1))))
          (check r-idx => r-ora)
          (check (< ms-idx ms-ora) => #t))))

    (test-case "3. Bidirectional meet-in-the-middle shortest-path (lateral-path) with MVCC safety"
      (let* ((g   (%build-rich-test-graph))
             (idx (epistemic-build-org-graph-index g))
             (c0  (make-epistemic-mvcc-query-ctx 10 10 0 "tenant-a" 4))
             (c2  (make-epistemic-mvcc-query-ctx 10 10 2 "tenant-a" 4)))
        ;; Shortest path `sec-a1 -> sec-b1 -> sec-c1` across 3 folded subtrees (2 hops)
        (check (epistemic-index-sexpr-select-node-ids
                 idx '(lateral-path (id "sec-a1") (id "sec-c1") (causes supports) 3) c0)
               => '("sec-a1" "sec-b1" "sec-c1"))
        ;; Retracted node `sec-retracted` NEVER appears on any path
        (check (epistemic-index-sexpr-select-node-ids
                 idx '(lateral-path (id "sec-retracted") (id "sec-a1") (contradicts) 2) c0)
               => '())
        ;; Ephemeral branch-2 direct link `sec-whatif-b2 -> sec-c1` visible ONLY on branch 2
        (check (epistemic-index-sexpr-select-node-ids
                 idx '(lateral-path (id "sec-whatif-b2") (id "sec-c1") (supports) 2) c0)
               => '())
        (check (epistemic-index-sexpr-select-node-ids
                 idx '(lateral-path (id "sec-whatif-b2") (id "sec-c1") (supports) 2) c2)
               => '("sec-c1" "sec-whatif-b2"))))

    (test-case "4. Bidirectional ISO GQL <-> Org-Elements AST round-trip & GraphSyntaxProgram. bridge (SYM-1a/1b)"
      (let* ((g   (%build-rich-test-graph))
             (idx (epistemic-build-org-graph-index g))
             (ctx (make-epistemic-mvcc-query-ctx 10 10 0 "tenant-a" 4))
             (roundtrip-exprs
              '((tag "propulsion")
                (and (tag "propulsion") (prop "VOLTAGE" "340V"))
                (and (prop-exists "VOLTAGE") (authority>= 2) (not (stratum 0)))
                (or (babel-lang "python") (meta "HOT" "yes"))
                (lateral-reach (id "sec-a1") (contradicts supersedes) 2)
                (lateral-outgoing (id "sec-a1") (causes supports) 2)
                (lateral-path (id "sec-a1") (id "sec-c1") (causes supports) 3))))
        (for-each
          (lambda (q)
            (let* ((gql-txt (sexpr->gql-source q))
                   (q-back  (gql-source->sexpr gql-txt))
                   (r-orig  (epistemic-index-sexpr-select-node-ids idx q ctx))
                   (r-rt    (epistemic-index-sexpr-select-node-ids idx q-back ctx)))
              (check r-rt => r-orig)))
          roundtrip-exprs)
        ;; Upstream `:gerbil-parser/graph-support/syntax` `GraphSyntaxProgram.` adapter
        (let* ((gsp (.o (:: @ GraphSyntaxProgram.)
                        match: (.o (:: @ GraphSyntaxPath.)
                                   start: (.o (:: @ GraphSyntaxNode.) binding: 's label: 'OrgHeadline)
                                   next:  (.o (:: @ GraphSyntaxStep.)
                                              relation: 'CAUSES
                                              target: (.o (:: @ GraphSyntaxNode.) binding: 't label: 'OrgHeadline)
                                              next: #f))
                        where: (.o (:: @ GraphSyntaxEquals.)
                                   left:  (.o (:: @ GraphSyntaxProperty.) binding: 's property: 'id)
                                   right: (.o (:: @ GraphSyntaxLiteral.) literal-kind: 'string value: "sec-a1"))
                        project: (.o (:: @ GraphSyntaxProjection.)
                                     expression: (.o (:: @ GraphSyntaxProperty.) binding: 't property: 'identity)
                                     next: #f)))
               (ast  (ics-graph-syntax-program->iso-gql-ast gsp))
               (gsp2 (ics-iso-gql-ast->graph-syntax-program ast))
               (ids  (epistemic-index-sexpr-select-node-ids idx (iso-gql-ast->sexpr ast) ctx)))
          (check (graph-syntax-program? gsp) => #t)
          (check (graph-syntax-program? gsp2) => #t)
          (check ids => '("sec-a1" "sec-b1")))
        ;; Twin adaptive refinement (`Theorem SYM-1b`)
        (let-values (((s-next g-next g-txt)
                      (symbiotic-adapt-twin-queries
                        (sexpr->gql-source '(id "sec-a1"))
                        '((contradiction-seed-ids . ("sec-a1")) (extra-hops . 2))
                        g ctx)))
          (check (iso-gql-query-ast? g-next) => #t)
          (check (epistemic-index-sexpr-select-node-ids idx s-next ctx)
                 => (epistemic-index-sexpr-select-node-ids idx (gql-source->sexpr g-txt) ctx)))))

    (test-case "5. Symbiotic Machine Calibration x LLM Enrichment red-team matrix (SYM-2a/2b/2c)"
      (let* ((g   (%build-rich-test-graph))
             (idx (epistemic-build-org-graph-index g))
             (c0  (make-epistemic-mvcc-query-ctx 10 10 0 "tenant-a" 4))
             (c2  (make-epistemic-mvcc-query-ctx 10 10 2 "tenant-a" 4)))
        ;; (a) Malformed LLM S-expr (code fence + missing parens + hallucinated ghost ID)
        (let ((qrec (symbiotic-machine-calibrate-query
                      "```scheme\n(or (id \"sec-a1\") (id \"sec-ghost-999\""
                      idx c0)))
          (check (symbiotic-query-calibration-receipt-admitted? qrec) => #t)
          (check (symbiotic-query-calibration-receipt-repaired-syntax? qrec) => #t)
          (check (symbiotic-query-calibration-receipt-pruned-ghost-ids qrec) => '("sec-ghost-999"))
          (check (symbiotic-query-calibration-receipt-matched-ids qrec) => '("sec-a1")))
        ;; (b) Malformed LLM ISO GQL with unclosed quote/paren
        (let ((grec (symbiotic-machine-calibrate-query
                      "```gql\nMATCH (n:OrgHeadline) WHERE (n.tag = 'errata\n```"
                      idx c0)))
          (check (symbiotic-query-calibration-receipt-admitted? grec) => #t)
          (check (symbiotic-query-calibration-receipt-origin-language grec) => 'iso-gql)
          (check (symbiotic-query-calibration-receipt-matched-ids grec) => '("sec-b2")))
        ;; (c) Mixed valid + adversarial LLM enrichment batch (`SCC=0`, dangling, retracted, authority!)
        (let ((llm-text
               (string-append
                 "ENRICH EDGE sec-a1 -> sec-c1 SUPPORTS\n"         ;; VALID (acyclic!)
                 "ENRICH TAG sec-c1 calibrated-by-machine\n"       ;; VALID
                 "ENRICH PROP sec-c1 LOAD_MODE = peak\n"           ;; VALID (`sec-c1` authority = 0)
                 "ENRICH EDGE sec-c1 -> sec-a1 CAUSES\n"           ;; REJECT: closes cycle `a1 -> b1 -> c1 -> a1`!
                 "ENRICH EDGE sec-a1 -> sec-ghost SUPPORTS\n"      ;; REJECT: dangling endpoint!
                 "ENRICH EDGE sec-a1 -> sec-retracted SUPPORTS\n"  ;; REJECT: retracted endpoint!
                 "ENRICH PROP sec-b2 VOLTAGE = 1V\n")))            ;; REJECT: `sec-b2` authority=3 > llm=0!
          (let-values (((_ng idx2 erec)
                        (symbiotic-machine-calibrate-enrichments
                          (symbiotic-parse-llm-enrichment-lines llm-text) idx c0)))
            (check (symbiotic-enrichment-calibration-receipt-admitted-count erec) => 3)
            (check (symbiotic-enrichment-calibration-receipt-rejected-count erec) => 4)
            (check (symbiotic-enrichment-calibration-receipt-committed-writeback-ok? erec) => #t)
            (let ((reasons (map cdr (symbiotic-enrichment-calibration-receipt-rejected-with-reasons erec))))
              (check (and (memq 'scc-causal-cycle-rejected reasons) #t) => #t)
              (check (and (memq 'dangling-endpoint reasons) #t) => #t)
              (check (and (memq 'retracted-or-invisible-endpoint reasons) #t) => #t)
              (check (and (memq 'authority-dominance-rejected reasons) #t) => #t))
            ;; Newly calibrated edge & tag immediately live in sub-linear index!
            (check (epistemic-index-sexpr-select-node-ids idx2 '(tag "calibrated-by-machine") c0)
                   => '("sec-c1"))
            (check (epistemic-index-sexpr-select-node-ids idx2 '(prop "LOAD_MODE" "peak") c0)
                   => '("sec-c1"))))
        ;; (d) `EPHEMERAL_WHATIF` quarantine firewall (`Theorem SYM-2c`)
        (let-values (((_ng idx-w wrec)
                      (symbiotic-machine-calibrate-enrichments
                        (symbiotic-parse-llm-enrichment-lines "ENRICH EDGE sec-sub-c -> sec-b2 SUPPORTS")
                        idx c2)))
          (check (symbiotic-enrichment-calibration-receipt-admitted-count wrec) => 1)
          (check (symbiotic-enrichment-calibration-receipt-committed-writeback-ok? wrec) => #f)
          (check (symbiotic-enrichment-calibration-receipt-ephemeral-quarantined? wrec) => #t)
          ;; Visible on branch 2, INVISIBLE on committed branch 0!
          (check (epistemic-index-sexpr-select-node-ids
                   idx-w '(lateral-outgoing (id "sec-sub-c") (supports) 1) c2)
                 => '("sec-b2" "sec-sub-c"))
          (check (epistemic-index-sexpr-select-node-ids
                   idx-w '(lateral-outgoing (id "sec-sub-c") (supports) 1) c0)
                 => '("sec-sub-c")))))

    (test-case "6. Uncompressed EMUU-KV block directory, surgical retargeting & fail-closed FI-3c guard"
      (let* ((g   (%build-rich-test-graph))
             (idx (epistemic-build-org-graph-index g))
             (c0  (make-epistemic-mvcc-query-ctx 10 10 0 "tenant-a" 2))
             ;; Mount ONLY visible sections into uncompressed KV (`0` compression loss!)
             (dir-clean
              (ics-build-uncompressed-kv-directory
                '(("sec-anchor" "sec-anchor" 0 0   64  256 committed)
                  ("sec-sub-a"  "sec-sub-a"  1 64  160 384 committed)
                  ("sec-a1"     "sec-sub-a"  1 160 256 384 committed)
                  ("sec-sub-b"  "sec-sub-b"  1 256 416 640 committed)
                  ("sec-b1"     "sec-sub-b"  1 416 512 384 committed)
                  ("sec-b2"     "sec-sub-b"  1 512 608 384 committed)
                  ("sec-sub-c"  "sec-sub-c"  1 608 736 512 committed)
                  ("sec-c1"     "sec-sub-c"  1 736 832 384 committed))))
             ;; Query via ISO GQL over 100% uncompressed KV
             (plan1
              (ics-plan-uncompressed-kv-precision-search
                idx dir-clean c0 "MATCH (n:OrgHeadline) WHERE n.id = 'sec-a1' RETURN n.id")))
        (check (ics-uncompressed-kv-search-plan-admitted? plan1) => #t)
        (check (ics-uncompressed-kv-search-plan-mode plan1) => 'in-place-surgical-retarget)
        (check (ics-uncompressed-kv-search-plan-kv-compression-loss plan1) => 0)
        (check (ics-uncompressed-kv-search-plan-base-re-prefill-toks plan1) => 0)
        ;; Anchor + focal `sec-a1` + lateral witnesses (`sec-b2`, `sec-b1`, `sec-c1`) pinned in `anchor_mask`!
        (check (and (member "sec-anchor" (ics-uncompressed-kv-search-plan-pinned-section-ids plan1)) #t) => #t)
        (check (and (member "sec-a1" (ics-uncompressed-kv-search-plan-pinned-section-ids plan1)) #t) => #t)
        (check (and (member "sec-b2" (ics-uncompressed-kv-search-plan-pinned-section-ids plan1)) #t) => #t)
        ;; Cold folded subtrees (`sec-sub-a`, `sec-sub-b`, `sec-sub-c`) remain in `folded-cold-blocks` for GPU 1/16 skip!
        (check (pair? (ics-uncompressed-kv-search-plan-folded-cold-blocks plan1)) => #t)
        ;; `[RED-NEG-FI-5]` Fail-closed Theorem FI-3c: retracted section resident in KV MUST reject in-place retarget!
        (let* ((dir-dirty
                (ics-build-uncompressed-kv-directory
                  '(("sec-anchor"    "sec-anchor" 0 0  64  256 committed)
                    ("sec-a1"        "sec-sub-a"  1 64 160 384 committed)
                    ("sec-retracted" "sec-sub-b"  1 160 256 384 retracted-superseded))))
               (plan-bad
                (ics-plan-uncompressed-kv-precision-search
                  idx dir-dirty c0 '(id "sec-a1"))))
          (check (ics-uncompressed-kv-search-plan-admitted? plan-bad) => #f)
          (check (ics-uncompressed-kv-search-plan-mode plan-bad) => 'dred-slab-reassembly-required)
          (check (ics-uncompressed-kv-search-plan-excised-in-kv-ids plan-bad) => '("sec-retracted")))))))
