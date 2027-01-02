;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-multi-doc-epistemic-corpus
;;;
;;; Multi-Conversation & Multi-Document Orgize AST Epistemic Corpus Compiler
;;; & Structural CausalCut Reflection Adapter (`org-multi-doc-epistemic-corpus.ss`).
;;;
;;; Strictly ZERO keyword/stopword tables and ZERO TF/IDF scoring:
;;;   1. Parses arbitrary collections of `.org` documents / conversation logs
;;;      via native Orgize (`ics-extract-org-epistemic-graph`).
;;;   2. Extracts real cross-document `[[id:TARGET]]` Org links (e.g. `:RELATIONS:`
;;;      and cross-RFC references) as typed `'supports` lateral edges in the
;;;      unified `epistemic-org-graph`.
;;;   3. Compiles ONE unified `epistemic-org-graph-index` (Euler-Tour Folded-Tree
;;;      Monoid + cardinality-ordered structural inverted indices + bidirectional
;;;      CSR adjacency + bitemporal interval array — Theorem 71).
;;;   4. Resolves ISO GQL / Org S-Expr queries through `epistemic-resolve-causal-cut`
;;;      (Worklist DReD + `:clan/poo` `.mix` C4 linearization + `:SUPERSEDES:`
;;;      lossless shadowing — Theorems 72-73), materializing ONLY `O(|CausalCut|)`
;;;      verbatim payloads and splitting append-only EMUU-KV delta mounts that
;;;      preserve 100% of the active conversation's existing KV prefix.

(import (only-in :std/list/list filter)
        (only-in :std/string/misc string-trim)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-query-engine
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-gql-org-translator
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-memory-belief-revision
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-causal-cut
        "./org-elements-sexpr-search.ss")

(export
  (struct-out ics-multi-doc-epistemic-corpus)
  (struct-out ics-multi-doc-reflection-receipt)
  ics-extract-org-id-link-targets
  ics-gql-parse-edge-statement
  ics-corpus-apply-gql-edges
  ics-build-multi-doc-epistemic-corpus
  ics-multi-doc-reflect-causal-cut)

(defstruct ics-multi-doc-epistemic-corpus
  ((doc-count          : :fixnum)
   (node-count         : :fixnum)
   (edge-count         : :fixnum)
   (cross-doc-links    : :fixnum)
   (total-bytes        : :integer)
   (est-total-tokens   : :integer)
   (graph              : epistemic-org-graph)
   (index              : epistemic-org-graph-index)
   (source-by-id       : :t)   ;; hash-table: node-id -> source-path
   (raw-text-by-id     : :t)   ;; hash-table: node-id -> verbatim Org text
   (raw-dig-by-id      : :t))  ;; hash-table: node-id -> FNV-64 content digest
  transparent: #t
  final: #t)

(defstruct ics-multi-doc-reflection-receipt
  ((admitted?                : :boolean)
   (reason                   : :symbol)
   (cut-plan                 : epistemic-causal-cut-plan)
   (mount-order-ids          : :list)
   (delta-mount-ids          : :list)
   (source-docs              : :list)
   (corpus-total-tokens      : :integer)
   (reflected-cut-tokens     : :integer)
   (skipped-logical-pct      : :flonum)
   (quadratic-attn-reduction : :flonum)
   (summary-loss-tokens      : :fixnum)
   (prefix-preserved-count   : :fixnum)
   (rendered-cut-org         : :string))
  transparent: #t
  final: #t)

(def (%est-tokens (b : :integer)) => :integer
  (if (<= b 0) 0 (max 1 (quotient (+ b 3) 4))))

;;; Extracts explicit Org `[[id:TARGET]` cross-document link targets without regex.
(def (ics-extract-org-id-link-targets (text : :string)) => :list
  (let ((n    (string-length text))
        (pat  "[[id:")
        (plen 5)
        (seen (make-hash-table))
        (acc  '()))
    (let lp ((i 0))
      (if (fx> (fx+ i plen) n)
        (reverse acc)
        (if (and (char=? (string-ref text i) #\[)
                 (string=? (substring text i (fx+ i plen)) pat))
          (let find-end ((j (fx+ i plen)))
            (cond
              ((fx>= j n) (reverse acc))
              ((char=? (string-ref text j) #\])
               (let ((tid (string-trim (substring text (fx+ i plen) j))))
                 (when (and (fx> (string-length tid) 0) (not (hash-key? seen tid)))
                   (hash-put! seen tid #t)
                   (set! acc (cons tid acc))))
               (lp (fx+ j 1)))
              (else (find-end (fx+ j 1)))))
          (lp (fx+ i 1)))))))

(def (%has-explicit-id-prop? (nd : epistemic-org-node)) => :boolean
  (let lp ((ps (epistemic-org-node-props-alist nd)))
    (cond
      ((null? ps) #f)
      ((and (pair? (car ps))
            (string? (caar ps))
            (or (string-ci=? (caar ps) "ID") (string-ci=? (caar ps) "CUSTOM_ID")))
       #t)
      (else (lp (cdr ps))))))

(def (%has-explicit-stratum0-prop? (nd : epistemic-org-node)) => :boolean
  (let lp ((ps (epistemic-org-node-props-alist nd)))
    (cond
      ((null? ps) #f)
      ((and (pair? (car ps))
            (string? (caar ps))
            (string? (cdar ps))
            (string-ci=? (caar ps) "EMUU_STRATUM")
            (string=? (string-trim (cdar ps)) "0"))
       #t)
      (else (lp (cdr ps))))))

(def (%rename-node-id (nd : epistemic-org-node) (new-id : :string) (id-map : :t) (multi-doc? : :boolean))
  => epistemic-org-node
  (let* ((pid   (epistemic-org-node-parent-id nd))
         (sid   (epistemic-org-node-subtree-id nd))
         (npid  (and pid (hash-ref id-map pid pid)))
         (nsid  (hash-ref id-map sid sid))
         ;; Multi-doc anti-bleed guard: only explicit `:EMUU_STRATUM: 0` nodes act as
         ;; global corpus anchors; plain doc roots stay at stratum 1 so focused queries
         ;; never pull unrelated documents' root headlines into the CausalCut!
         (eff-st (if (and multi-doc?
                          (fx= (epistemic-org-node-stratum nd) 0)
                          (not (%has-explicit-stratum0-prop? nd)))
                   1
                   (epistemic-org-node-stratum nd))))
    (make-epistemic-org-node
      new-id npid nsid
      (epistemic-org-node-level nd)
      eff-st
      (epistemic-org-node-title nd)
      (epistemic-org-node-tags nd)
      (epistemic-org-node-props-alist nd)
      (epistemic-org-node-meta-alist nd)
      (epistemic-org-node-babel-langs nd)
      (epistemic-org-node-babel-names nd)
      (epistemic-org-node-has-materialized-results? nd)
      (epistemic-org-node-epistemic-mode nd)
      (epistemic-org-node-branch-id nd)
      (epistemic-org-node-valid-start nd)
      (epistemic-org-node-valid-end nd)
      (epistemic-org-node-tx-time nd)
      (epistemic-org-node-authority nd)
      (epistemic-org-node-tenant nd)
      (epistemic-org-node-raw-bytes nd)
      (epistemic-org-node-l2-bytes nd)
      (epistemic-org-node-l1-bytes nd)
      (epistemic-org-node-fact-bindings nd))))

;;; Builds ONE unified multi-document / multi-conversation `epistemic-org-graph`
;;; + compiled Folded-Tree Monoid `epistemic-org-graph-index` from a list of
;;; `(source-path . org-text)` pairs using native Orgize AST extraction.
(def (ics-build-multi-doc-epistemic-corpus (doc-pairs : :list))
  => ics-multi-doc-epistemic-corpus
  (let ((global-node-ht (make-hash-table))
        (source-by-id   (make-hash-table))
        (raw-text-by-id (make-hash-table))
        (raw-dig-by-id  (make-hash-table))
        (nodes-rev      '())
        (edges-rev      '())
        (total-bytes    0)
        (cross-links    0))
    ;; Pass 1: extract every Org document via native Orgize and merge nodes & local edges
    (for-each
      (lambda (dp)
        (let* ((spath (car dp))
               (otext (cdr dp))
               (ex    (ics-extract-org-epistemic-graph otext spath))
               (eg    (ics-org-sexpr-extracted-doc-epistemic-graph ex))
               (rtxt  (ics-org-sexpr-extracted-doc-raw-text-by-id ex))
               (rdig  (ics-org-sexpr-extracted-doc-raw-dig-by-id ex))
               (id-map (make-hash-table)))
          ;; Assign globally unique IDs (keep explicit `:ID:` global when unique,
          ;; namespace fallback IDs by `source-path` so docs never collide!).
          (for-each
            (lambda (nd)
              (let* ((oid (epistemic-org-node-id nd))
                     (gid (if (and (%has-explicit-id-prop? nd)
                                   (not (hash-key? global-node-ht oid)))
                            oid
                            (let ((cand (string-append spath "#" oid)))
                              (if (not (hash-key? global-node-ht cand))
                                cand
                                (string-append cand "@" (number->string (hash-length global-node-ht))))))))
                (hash-put! id-map oid gid)))
            (epistemic-org-graph-nodes eg))
          (for-each
            (lambda (nd)
              (let* ((oid (epistemic-org-node-id nd))
                     (gid (hash-ref id-map oid oid))
                     (nnd (%rename-node-id nd gid id-map (> (length doc-pairs) 1)))
                     (txt (hash-ref rtxt oid ""))
                     (dig (hash-ref rdig oid "")))
                (hash-put! global-node-ht gid nnd)
                (hash-put! source-by-id gid spath)
                (hash-put! raw-text-by-id gid txt)
                (hash-put! raw-dig-by-id gid dig)
                (set! total-bytes (+ total-bytes (epistemic-org-node-raw-bytes nnd)))
                (set! nodes-rev (cons nnd nodes-rev))))
            (epistemic-org-graph-nodes eg))
          (for-each
            (lambda (ed)
              (let ((s (hash-ref id-map (epistemic-lateral-edge-src-id ed) (epistemic-lateral-edge-src-id ed)))
                    (d (hash-ref id-map (epistemic-lateral-edge-dst-id ed) (epistemic-lateral-edge-dst-id ed))))
                (set! edges-rev
                      (cons (make-epistemic-lateral-edge
                              s d
                              (epistemic-lateral-edge-rel ed)
                              (epistemic-lateral-edge-mode ed)
                              (epistemic-lateral-edge-branch-id ed)
                              (epistemic-lateral-edge-valid-start ed)
                              (epistemic-lateral-edge-valid-end ed)
                              (epistemic-lateral-edge-tx-time ed))
                            edges-rev))))
            (epistemic-org-graph-edges eg))))
      doc-pairs)
    ;; Pass 2: connect explicit cross-document Org `[[id:TARGET]]` links as typed `'supports` edges!
    (let ((nodes (reverse nodes-rev)))
      (for-each
        (lambda (nd)
          (let* ((sid  (epistemic-org-node-id nd))
                 (txt  (hash-ref raw-text-by-id sid ""))
                 (tgts (ics-extract-org-id-link-targets txt)))
            (for-each
              (lambda (tid)
                (when (and (not (string=? sid tid))
                           (hash-key? global-node-ht tid))
                  (set! cross-links (fx+ cross-links 1))
                  (set! edges-rev
                        (cons (make-epistemic-lateral-edge
                                sid tid 'supports
                                (epistemic-org-node-epistemic-mode nd)
                                (epistemic-org-node-branch-id nd)
                                (epistemic-org-node-valid-start nd)
                                (epistemic-org-node-valid-end nd)
                                (epistemic-org-node-tx-time nd))
                              edges-rev))))
              tgts)))
        nodes)
      (let* ((edges (reverse edges-rev))
             (g     (make-epistemic-org-graph nodes edges global-node-ht))
             (idx   (epistemic-build-org-graph-index g)))
        (make-ics-multi-doc-epistemic-corpus
          (length doc-pairs)
          (length nodes)
          (length edges)
          cross-links
          total-bytes
          (%est-tokens total-bytes)
          g idx source-by-id raw-text-by-id raw-dig-by-id)))))

;;; Pure deterministic ISO GQL edge statement parser (ZERO regex, ZERO `eval`!):
;;; Parses `INSERT (SRC)-[:REL]->(DST)` or `CREATE (SRC)-[:REL]->(DST)` into
;;; `(list src-id rel-sym dst-id)`. Keeps Org `:PROPERTIES:` free of redundant
;;; graph-edge drawers while establishing relations natively in GQL!
(def (ics-gql-parse-edge-statement (stmt : :string))
  (let* ((s (string-trim stmt))
         (n (string-length s))
         (find-ch (lambda (ch from)
                    (let lp ((i from))
                      (cond ((fx>= i n) #f)
                            ((char=? (string-ref s i) ch) i)
                            (else (lp (fx+ i 1)))))))
         (p1 (find-ch #\( 0))
         (p2 (and p1 (find-ch #\) (fx+ p1 1))))
         (b1 (and p2 (find-ch #\[ (fx+ p2 1))))
         (b2 (and b1 (find-ch #\] (fx+ b1 1))))
         (p3 (and b2 (find-ch #\( (fx+ b2 1))))
         (p4 (and p3 (find-ch #\) (fx+ p3 1)))))
    (if (and p1 p2 b1 b2 p3 p4)
      (let* ((src-raw (string-trim (substring s (fx+ p1 1) p2)))
             (rel-raw (string-trim (substring s (fx+ b1 1) b2)))
             (dst-raw (string-trim (substring s (fx+ p3 1) p4)))
             (rel-clean (if (and (fx> (string-length rel-raw) 0)
                                 (char=? (string-ref rel-raw 0) #\:))
                          (string-trim (substring rel-raw 1 (string-length rel-raw)))
                          rel-raw))
             (extract-node-id
              (lambda (raw)
                (let* ((t  (string-trim raw))
                       (ln (string-length t))
                       (lb (let lp ((i 0))
                             (cond ((fx>= i ln) #f)
                                   ((char=? (string-ref t i) #\{) i)
                                   (else (lp (fx+ i 1))))))
                       (rb (and lb (let lp ((i (fx+ lb 1)))
                                     (cond ((fx>= i ln) #f)
                                           ((char=? (string-ref t i) #\}) i)
                                           (else (lp (fx+ i 1)))))))
                       (val-raw
                        (if (and lb rb)
                          ;; ISO/IEC 39075:2024 node property map: `(a:OrgHeadline {id: 'k1'})`
                          (let* ((inner (string-trim (substring t (fx+ lb 1) rb)))
                                 (col   (let lp ((i 0) (il (string-length inner)))
                                          (cond ((fx>= i il) #f)
                                                ((char=? (string-ref inner i) #\:) i)
                                                (else (lp (fx+ i 1) il))))))
                            (if col
                              (string-trim (substring inner (fx+ col 1) (string-length inner)))
                              inner))
                          t))
                       (lx (string-length val-raw)))
                  (if (and (fx>= lx 2)
                           (or (and (char=? (string-ref val-raw 0) #\') (char=? (string-ref val-raw (fx- lx 1)) #\'))
                               (and (char=? (string-ref val-raw 0) #\") (char=? (string-ref val-raw (fx- lx 1)) #\"))))
                    (substring val-raw 1 (fx- lx 1))
                    val-raw))))
             (src (extract-node-id src-raw))
             (dst (extract-node-id dst-raw)))
        (if (and (fx> (string-length src) 0)
                 (fx> (string-length rel-clean) 0)
                 (fx> (string-length dst) 0))
          (list src (gql-name->rel rel-clean) dst)
          #f))
      #f)))

;;; Applies a list of ISO GQL `INSERT/CREATE (SRC)-[:REL]->(DST)` statements
;;; directly onto the Property Graph layer of `corpus` (zero Org `:PROPERTIES:`
;;; clutter!), returning a new corpus with updated `epistemic-org-graph` & index.
(def (ics-corpus-apply-gql-edges (corpus : ics-multi-doc-epistemic-corpus) (gql-stmts : :list))
  => ics-multi-doc-epistemic-corpus
  (let* ((g0      (ics-multi-doc-epistemic-corpus-graph corpus))
         (nodes   (epistemic-org-graph-nodes g0))
         (nht     (epistemic-org-graph-nodes-by-id g0))
         (edges0  (epistemic-org-graph-edges g0))
         (added   '())
         (cross-n (ics-multi-doc-epistemic-corpus-cross-doc-links corpus))
         (src-ht  (ics-multi-doc-epistemic-corpus-source-by-id corpus)))
    (for-each
      (lambda (st)
        (let ((parsed (ics-gql-parse-edge-statement st)))
          (when parsed
            (let* ((src (car parsed))
                   (rel (cadr parsed))
                   (dst (caddr parsed))
                   (snd (hash-ref nht src #f)))
              (when (and snd (hash-key? nht dst))
                (unless (equal? (hash-ref src-ht src #f) (hash-ref src-ht dst #f))
                  (set! cross-n (fx+ cross-n 1)))
                (set! added
                      (cons (make-epistemic-lateral-edge
                              src dst rel
                              (epistemic-org-node-epistemic-mode snd)
                              (epistemic-org-node-branch-id snd)
                              (epistemic-org-node-valid-start snd)
                              (epistemic-org-node-valid-end snd)
                              (epistemic-org-node-tx-time snd))
                            added)))))))
      gql-stmts)
    (let* ((all-edges (append edges0 (reverse added)))
           (g1        (make-epistemic-org-graph nodes all-edges nht))
           (idx1      (epistemic-build-org-graph-index g1)))
      (make-ics-multi-doc-epistemic-corpus
        (ics-multi-doc-epistemic-corpus-doc-count corpus)
        (ics-multi-doc-epistemic-corpus-node-count corpus)
        (length all-edges)
        cross-n
        (ics-multi-doc-epistemic-corpus-total-bytes corpus)
        (ics-multi-doc-epistemic-corpus-est-total-tokens corpus)
        g1 idx1
        (ics-multi-doc-epistemic-corpus-source-by-id corpus)
        (ics-multi-doc-epistemic-corpus-raw-text-by-id corpus)
        (ics-multi-doc-epistemic-corpus-raw-dig-by-id corpus)))))

;;; Executes Stages 3-5 over a multi-document / multi-conversation Org corpus:
;;;   ISO GQL / Org S-Expr -> Folded-Tree Monoid Pruning -> Worklist DReD ->
;;;   `:clan/poo` C4 CausalCut -> On-Demand Verbatim Materialization +
;;;   Active-Conversation EMUU-KV Prefix Delta Split (Theorems 71-73).
(def (ics-multi-doc-reflect-causal-cut
      (corpus : ics-multi-doc-epistemic-corpus)
      (ctx : epistemic-mvcc-query-ctx)
      raw-query
      max-hops:          (max-hops : :fixnum := 2)
      lateral-rels:      (lateral-rels : :list := +MEMORY-ALL-LATERAL-RELS+)
      active-prefix-ids: (active-prefix-ids : :list := '()))
  => ics-multi-doc-reflection-receipt
  (let* ((idx    (ics-multi-doc-epistemic-corpus-index corpus))
         (src-ht (ics-multi-doc-epistemic-corpus-source-by-id corpus))
         (txt-ht (ics-multi-doc-epistemic-corpus-raw-text-by-id corpus))
         (plan   (epistemic-resolve-causal-cut
                   idx ctx raw-query
                   max-hops: max-hops
                   lateral-rels: lateral-rels))
         (mnt    (epistemic-causal-cut-plan-mount-order-ids plan))
         (pref-ht (let ((h (make-hash-table)))
                    (for-each (lambda (pid) (hash-put! h pid #t)) active-prefix-ids)
                    h))
         (deltas (filter (lambda (id) (not (hash-key? pref-ht id))) mnt))
         (docs   (let ((h (make-hash-table)) (ds '()))
                   (for-each
                     (lambda (id)
                       (let ((s (hash-ref src-ht id #f)))
                         (when (and s (not (hash-key? h s)))
                           (hash-put! h s #t)
                           (set! ds (cons s ds)))))
                     mnt)
                   (reverse ds)))
         (tot-t  (epistemic-causal-cut-plan-logical-est-tokens plan))
         (cut-t  (epistemic-causal-cut-plan-active-cut-est-tokens plan))
         (comp   (if (> cut-t 0)
                   (fl/ (exact->inexact tot-t) (exact->inexact cut-t))
                   1.0))
         (quad   (fl* comp comp))
         (rendered
          (let ((os (open-output-string)))
            (for-each
              (lambda (id)
                (let ((txt (hash-ref txt-ht id "")))
                  (when (fx> (string-length txt) 0)
                    (display txt os)
                    (newline os))))
              mnt)
            (get-output-string os))))
    (make-ics-multi-doc-reflection-receipt
      (epistemic-causal-cut-plan-admitted? plan)
      (epistemic-causal-cut-plan-reason plan)
      plan mnt deltas docs
      tot-t cut-t
      (epistemic-causal-cut-plan-skipped-logical-pct plan)
      quad
      (epistemic-causal-cut-plan-summary-loss-tokens plan)
      (length active-prefix-ids)
      rendered)))
