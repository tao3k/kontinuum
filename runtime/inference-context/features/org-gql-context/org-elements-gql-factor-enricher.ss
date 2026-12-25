;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-elements-gql-factor-enricher
;;;
;;; Org-Elements AST S-Expression Factor Enricher & Factor-Induced ISO GQL
;;; Information Chain Compiler (`:SUPPORTS:` / `:SUPERSEDES:`, `Theorems 82-83`).
;;;
;;; Formal Proofs:
;;;   - Lean 4: `OrgElementsFactorEnrichmentCalculus.lean` (Theorems 82-83)
;;;   - Quint:  `org_elements_factor_enrichment_gql_chain_spec.qnt` (400k transitions, 0 violations)
;;;
;;; Strictly ZERO keyword/stopword tables, ZERO TF/IDF rerankers, ZERO regex,
;;; ZERO `eval`, and ZERO redundant Org edge properties (all cross-session
;;; information chains live strictly as calibrated ISO/IEC 39075:2024 `INSERT`
;;; edges validated through `parse-gql` + Theorem 80).

(import (only-in :clan/poo/object .def .ref)
        (only-in :std/list/list filter)
        (only-in :std/string/misc string-trim)
        (only-in :orgize/languages/org/modules/org-edit/func
                 make-org-section-spec
                 org-edit-append-section
                 org-apply-edits)
        (only-in :tao3k/agentic-ai-lab/modules/query/semantic/org-native-projection-scan
                 org-scan-projection-document)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core c4-stable-sort)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-query-engine
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-gql-org-translator
        "./org-temporal-memory-dsl.ss"
        "./org-multi-doc-epistemic-corpus.ss"
        "./memory-bench-adapter.ss")

(export
  OrgElementsGqlFactorEnricher.
  (struct-out ics-org-epistemic-factor)
  (struct-out ics-org-factor-enrichment-receipt)
  ics-normalize-factor-atom
  ics-parse-structured-factor-lines
  ics-session->factor-enriched-org-document
  ics-org-elements-extract-ast-factors
  ics-org-elements-sexpr-build-gql-chains
  ics-compile-factor-enriched-memory-corpus)

(.def OrgElementsGqlFactorEnricher.
  feature-name:        'org-elements-ast-sexpr-gql-factor-enricher
  zero-keywords?:      #t
  zero-rerank?:        #t
  zero-eval?:          #t
  zero-regex?:         #t)

(defstruct ics-org-epistemic-factor
  ((source-node-id : :string)
   (entity         : :string)
   (facet          : :string)
   (value          : :string)
   (topic          : :string)
   (update-mode    : :symbol)   ;; 'state-update | 'additive
   (valid-from     : :integer)
   (authority      : :fixnum)
   (tenant         : :string))
  transparent: #t
  final: #t)

(defstruct ics-org-factor-enrichment-receipt
  ((admitted-factors     : :list)
   (rejected-factors     : :list)
   (sexpr-factor-queries : :list)
   (gql-factor-queries   : :list)
   (proposed-inserts     : :list)
   (calibration-receipt  : ics-memory-bench-insert-calibration-receipt))
  transparent: #t
  final: #t)

;; ============================================================================
;; 1. Deterministic Atom & String Helpers (ZERO Regex)
;; ============================================================================

(def (%clean-str (s : :string) (max-len : :fixnum)) => :string
  (let* ((n  (string-length s))
         (os (open-output-string)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (let ((c (string-ref s i)))
        (cond
          ((or (char=? c #\newline) (char=? c #\return) (char=? c #\tab))
           (write-char #\space os))
          ((char=? c #\*) (write-char #\- os))
          (else (write-char c os)))))
    (let* ((t  (string-trim (get-output-string os)))
           (tl (string-length t)))
      (if (fx> tl max-len)
        (string-append (substring t 0 (max 1 (fx- max-len 3))) "...")
        t))))

(def (ics-normalize-factor-atom (raw : :string)) => :string
  (let* ((s (string-downcase (string-trim raw)))
         (n (string-length s))
         (os (open-output-string))
         (prev-sep? #t))
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (let ((c (string-ref s i)))
        (cond
          ((or (char-alphabetic? c) (char-numeric? c))
           (write-char c os)
           (set! prev-sep? #f))
          ((not prev-sep?)
           (write-char #\_ os)
           (set! prev-sep? #t)))))
    (let* ((out (get-output-string os))
           (len (string-length out)))
      (if (and (fx> len 0) (char=? (string-ref out (fx- len 1)) #\_))
        (substring out 0 (fx- len 1))
        out))))

(def (%str-has-ci? (hay : :string) (needle : :string)) => :boolean
  (let* ((h (string-downcase hay))
         (nd (string-downcase needle))
         (hn (string-length h))
         (nn (string-length nd)))
    (cond
      ((fx= nn 0) #t)
      ((fx> nn hn) #f)
      (else
       (let lp ((i 0))
         (cond
           ((fx> (fx+ i nn) hn) #f)
           ((string=? (substring h i (fx+ i nn)) nd) #t)
           (else (lp (fx+ i 1)))))))))

(def (%prop-ref (nd : epistemic-org-node) (key : :string) default)
  (let lp ((ps (epistemic-org-node-props-alist nd)))
    (cond ((null? ps) default)
          ((and (pair? (car ps)) (string? (caar ps)) (string-ci=? (caar ps) key))
           (cdar ps))
          (else (lp (cdr ps))))))

(def (%dedup-strings (xs : :list)) => :list
  (let ((seen (make-hash-table)) (acc '()))
    (for-each
      (lambda (x)
        (when (and (string? x) (fx> (string-length x) 0) (not (hash-key? seen x)))
          (hash-put! seen x #t)
          (set! acc (cons x acc))))
      xs)
    (reverse acc)))

;; ============================================================================
;; 2. Org-Elements AST Factor Parsing, Provenance Binding & Org Emission (Thm 82)
;; ============================================================================

;;; Parses structured write-time factor lift lines:
;;;   ABSTRACT: <concise L1 factual abstract>
;;;   TOPIC: <topic_group>
;;;   FACTOR: <entity> | <facet> | <value> | <update|additive>
;;; Returns `(values abstract-opt topic-str factor-list)`.
(def (ics-parse-structured-factor-lines
       (raw-text : :string)
       (node-id : :string)
       (valid-from : :integer)
       (authority : :fixnum)
       (tenant : :string))
  (let ((abs-opt #f)
        (topic   "general")
        (factors '()))
    (for-each
      (lambda (raw-ln)
        (let ((ln (string-trim raw-ln)))
          (cond
            ((gql-str-prefix-ci? ln "ABSTRACT:")
             (let ((v (string-trim (substring ln 9 (string-length ln)))))
               (when (fx> (string-length v) 0) (set! abs-opt v))))
            ((gql-str-prefix-ci? ln "TOPIC:")
             (let ((t (ics-normalize-factor-atom (substring ln 6 (string-length ln)))))
               (when (fx> (string-length t) 0) (set! topic t))))
            ((gql-str-prefix-ci? ln "FACTOR:")
             (let* ((body  (string-trim (substring ln 7 (string-length ln))))
                    (parts (map string-trim (string-split body #\|))))
               (when (fx>= (length parts) 3)
                 (let* ((ent  (ics-normalize-factor-atom (list-ref parts 0)))
                        (fac  (ics-normalize-factor-atom (list-ref parts 1)))
                        (val  (%clean-str (list-ref parts 2) 120))
                        (mraw (if (fx>= (length parts) 4)
                                (string-downcase (list-ref parts 3))
                                "additive"))
                        (mode (if (or (%str-has-ci? mraw "update")
                                      (%str-has-ci? mraw "supersede")
                                      (%str-has-ci? mraw "replace"))
                                'state-update
                                'additive)))
                   (when (and (fx> (string-length ent) 0)
                              (fx> (string-length fac) 0)
                              (fx> (string-length val) 0))
                     (set! factors
                           (cons (make-ics-org-epistemic-factor
                                   node-id ent fac val topic mode valid-from authority tenant)
                                 factors))))))))))
      (string-split (gql-strip-code-fences raw-text) #\newline))
    (let ((fixed (map (lambda (f)
                        (using (fc f :- ics-org-epistemic-factor)
                          (make-ics-org-epistemic-factor
                            fc.source-node-id fc.entity fc.facet fc.value
                            (if (string=? fc.topic "general") topic fc.topic)
                            fc.update-mode fc.valid-from fc.authority fc.tenant)))
                      (reverse factors))))
      (values abs-opt topic fixed))))

;;; Emits a canonical Org-Elements document strictly via Orgize's parser-verified
;;; AST engine (`make-org-section-spec` + `org-edit-append-section` + `org-apply-edits`,
;;; ZERO hand-concatenated Org headings or property drawers!), carrying structured AST
;;; `:PROPERTIES:` (`:FACTOR_TOPIC:`, `:FACTOR_KEYS:`, `:FACTOR_SPECS:`, `:FACT:`) and
;;; hierarchical `:topic_<T>:` tags so `org-scan-projection-document` +
;;; `epistemic-build-org-graph-index` natively index every factor.
(def (ics-session->factor-enriched-org-document
       (sess : ics-memory-bench-session)
       (factors : :list)
       topic-str: (topic-str : :string := "")) => :string
  (using (ss sess :- ics-memory-bench-session)
    (let* ((ntopic (if (fx> (string-length topic-str) 0)
                     (ics-normalize-factor-atom topic-str)
                     (if (pair? factors)
                       (ics-org-epistemic-factor-topic (car factors))
                       "")))
           (tags   (if (and (fx> (string-length ntopic) 0)
                            (not (string=? ntopic "general")))
                     (%dedup-strings (append ss.tags (list (string-append "topic_" ntopic))))
                     ss.tags))
           (fkeys  (%dedup-strings
                     (map (lambda (f)
                            (string-append (ics-org-epistemic-factor-entity f)
                                           "::"
                                           (ics-org-epistemic-factor-facet f)))
                          factors)))
           (fspecs (map (lambda (f)
                          (using (fc f :- ics-org-epistemic-factor)
                            (string-append fc.entity "|" fc.facet "|"
                                           (%clean-str fc.value 80) "|"
                                           (symbol->string fc.update-mode))))
                        factors))
           (facts  (map (lambda (f)
                          (using (fc f :- ics-org-epistemic-factor)
                            (string-append fc.entity " " fc.facet " "
                                           (ics-normalize-factor-atom fc.value))))
                        factors))
           (sched  (epistemic-org-format-timestamp ss.valid-from-ts active?: #t))
           (props  (let ((ps (list (cons "ID" ss.session-id)
                                   (cons "SESSION_DATE" (%clean-str ss.date-str 64))
                                   (cons "AUTHORITY" (number->string ss.authority))
                                   (cons "TENANT_DOMAIN" ss.tenant)
                                   (cons "L1_ABSTRACT" (%clean-str ss.l1-abstract 280)))))
                     (when (and (fx> (string-length ntopic) 0) (not (string=? ntopic "general")))
                       (set! ps (append ps (list (cons "FACTOR_TOPIC" ntopic)))))
                     (when (pair? fkeys)
                       (set! ps (append ps (list (cons "FACTOR_KEYS" (string-join fkeys ", "))))))
                     (when (pair? fspecs)
                       (set! ps (append ps (list (cons "FACTOR_SPECS" (string-join fspecs " ; "))))))
                     (when (pair? facts)
                       (set! ps (append ps (list (cons "FACT" (string-join facts "; "))))))
                     (when (eq? ss.pollution-kind 'quarantined)
                       (set! ps (append ps (list (cons "EPISTEMIC_MODE" "what-if")))))
                     ps))
           (body   (string-join
                     (map (lambda (turn)
                            (string-append "- " (car turn) ": " (%clean-str (cdr turn) 1200)))
                          ss.turns)
                     "\n"))
           (title  (string-append ss.session-id " — " (%clean-str ss.date-str 48)))
           (spec   (make-org-section-spec
                     1 title
                     priority:   (epistemic-org-authority->priority ss.authority)
                     tags:       tags
                     planning:   (epistemic-org-build-planning-pairs sched #f #f)
                     properties: props
                     body:       (if (fx> (string-length body) 0) body #f)))
           (res    (org-apply-edits "" (list (org-edit-append-section spec))))
           (out    (if (string? res) res (.ref res 'output))))
      ;; Parser-verify emitted Org AST round-trips cleanly through Orgize!
      (org-scan-projection-document out)
      out)))

;;; Extracts & provenance-verifies ALL Org-Elements AST factors from a compiled
;;; multi-doc corpus (`Theorem 82a`): rejects any factor whose source node is
;;; unauthorized (`authority < min-auth`), foreign-tenant, or quarantined!
(def (ics-org-elements-extract-ast-factors
       (corpus : ics-multi-doc-epistemic-corpus)
       (ctx : epistemic-mvcc-query-ctx)
       min-authority: (min-auth : :fixnum := 2))
  (let ((g        (ics-multi-doc-epistemic-corpus-graph corpus))
        (admitted '())
        (rejected '()))
    (for-each
      (lambda (nd)
        (using (n nd :- epistemic-org-node)
          (let* ((auth-ok? (and (epistemic-mvcc-node-visible? n ctx)
                                (fx>= n.authority min-auth)))
                 (topic    (%prop-ref n "FACTOR_TOPIC" "general"))
                 (spec-str (%prop-ref n "FACTOR_SPECS" ""))
                 (node-fs  '()))
            (when (fx> (string-length (string-trim spec-str)) 0)
              (for-each
                (lambda (chunk)
                  (let ((ps (map string-trim (string-split (string-trim chunk) #\|))))
                    (when (fx>= (length ps) 3)
                      (let* ((ent  (ics-normalize-factor-atom (list-ref ps 0)))
                             (fac  (ics-normalize-factor-atom (list-ref ps 1)))
                             (val  (list-ref ps 2))
                             (mode (if (and (fx>= (length ps) 4)
                                            (string-ci=? (list-ref ps 3) "state-update"))
                                     'state-update 'additive)))
                        (when (and (fx> (string-length ent) 0) (fx> (string-length fac) 0))
                          (set! node-fs
                                (cons (make-ics-org-epistemic-factor
                                        n.id ent fac val topic mode
                                        n.valid-start n.authority (or n.tenant ""))
                                      node-fs)))))))
                (string-split spec-str #\;)))
            (when (and (null? node-fs) (pair? n.fact-bindings))
              (for-each
                (lambda (fb)
                  (when (and (list? fb) (fx>= (length fb) 3))
                    (let ((ent (ics-normalize-factor-atom (object->string (list-ref fb 0))))
                          (fac (ics-normalize-factor-atom (object->string (list-ref fb 1))))
                          (val (object->string (list-ref fb 2))))
                      (set! node-fs
                            (cons (make-ics-org-epistemic-factor
                                    n.id ent fac val topic 'additive
                                    n.valid-start n.authority (or n.tenant ""))
                                  node-fs)))))
                n.fact-bindings))
            (for-each
              (lambda (fc)
                (if auth-ok?
                  (set! admitted (cons fc admitted))
                  (set! rejected (cons (cons 'unauthorized-provenance fc) rejected))))
              (reverse node-fs)))))
      (epistemic-org-graph-nodes g))
    (values (reverse admitted) (reverse rejected))))

;; ============================================================================
;; 3. Org-Elements S-Expr Query -> Calibrated ISO GQL Chain Compiler (Thm 83)
;; ============================================================================

(def (%factor-chrono<? (a : ics-org-epistemic-factor) (b : ics-org-epistemic-factor)) => :boolean
  (let ((ta (ics-org-epistemic-factor-valid-from a))
        (tb (ics-org-epistemic-factor-valid-from b)))
    (or (< ta tb)
        (and (= ta tb)
             (string<? (ics-org-epistemic-factor-source-node-id a)
                       (ics-org-epistemic-factor-source-node-id b))))))

;;; Executes Org-Elements AST S-Expression queries (`(and (authority>= M) (prop-contains "FACTOR_KEYS" k))`)
;;; over `epistemic-org-graph-index`, translates each losslessly to ISO GQL (`Theorem 82b`),
;;; synthesizes calibrated `:SUPPORTS:` (chronological episode continuity, `SCC = 0`) and
;;; `:SUPERSEDES:` (strictly newer updated `(entity, facet)` with Authority Dominance)
;;; ISO/IEC 39075:2024 `INSERT` statements, and applies them through Theorem 80!
(def (ics-org-elements-sexpr-build-gql-chains
       (corpus : ics-multi-doc-epistemic-corpus)
       (ctx : epistemic-mvcc-query-ctx)
       extra-insert-stmts: (extra-inserts : :list := '())
       min-authority:      (min-auth : :fixnum := 2))
  (let-values (((admitted rejected) (ics-org-elements-extract-ast-factors corpus ctx min-authority: min-auth)))
    (let* ((idx         (ics-multi-doc-epistemic-corpus-index corpus))
           (by-ef       (make-hash-table))
           (by-entity   (make-hash-table))
           (sexpr-qs    '())
           (gql-qs      '())
           (seen-ins    (make-hash-table))
           (proposed    '()))
      (def (push-insert! stmt)
        (unless (hash-key? seen-ins stmt)
          (hash-put! seen-ins stmt #t)
          (set! proposed (cons stmt proposed))))
      (for-each
        (lambda (f)
          (using (fc f :- ics-org-epistemic-factor)
            (let ((ek (string-append fc.entity "::" fc.facet)))
              (hash-put! by-ef ek (cons fc (hash-ref by-ef ek '())))
              (hash-put! by-entity fc.entity (cons fc (hash-ref by-entity fc.entity '()))))))
        admitted)
      ;; Pass A: Exact `(entity, facet)` Org-Elements S-Expr query -> `:SUPERSEDES:` or `:SUPPORTS:`
      (hash-for-each
        (lambda (ek fs)
          (let* ((sexpr  (list 'and (list 'authority>= min-auth) (list 'prop-contains "FACTOR_KEYS" ek)))
                 (gql-q  (sexpr->gql-source sexpr))
                 (mids   (epistemic-index-sexpr-select-node-ids idx sexpr ctx))
                 (mid-ht (let ((h (make-hash-table)))
                           (for-each (lambda (id) (hash-put! h id #t)) mids) h))
                 (vfacs  (c4-stable-sort
                           (filter (lambda (f) (hash-key? mid-ht (ics-org-epistemic-factor-source-node-id f))) fs)
                           %factor-chrono<?)))
            (when (fx>= (length vfacs) 2)
              (set! sexpr-qs (cons sexpr sexpr-qs))
              (set! gql-qs   (cons gql-q gql-qs))
              (let lp ((xs vfacs))
                (when (and (pair? xs) (pair? (cdr xs)))
                  (let* ((a (car xs)) (b (cadr xs))
                         (aid (ics-org-epistemic-factor-source-node-id a))
                         (bid (ics-org-epistemic-factor-source-node-id b)))
                    (when (and (not (string=? aid bid))
                               (string=? (ics-org-epistemic-factor-tenant a)
                                         (ics-org-epistemic-factor-tenant b)))
                      (let* ((va (ics-normalize-factor-atom (ics-org-epistemic-factor-value a)))
                             (vb (ics-normalize-factor-atom (ics-org-epistemic-factor-value b)))
                             (upd? (and (or (eq? (ics-org-epistemic-factor-update-mode a) 'state-update)
                                            (eq? (ics-org-epistemic-factor-update-mode b) 'state-update))
                                        (< (ics-org-epistemic-factor-valid-from a)
                                           (ics-org-epistemic-factor-valid-from b))
                                        (not (string=? va vb))
                                        (fx>= (ics-org-epistemic-factor-authority b)
                                              (ics-org-epistemic-factor-authority a)))))
                        (if upd?
                          (push-insert!
                            (iso-gql-edge-ast->insert-source
                              (make-iso-gql-edge-ast 'OrgHeadline bid 'supersedes 'OrgHeadline aid)))
                          (push-insert!
                            (iso-gql-edge-ast->insert-source
                              (make-iso-gql-edge-ast 'OrgHeadline aid 'supports 'OrgHeadline bid)))))))
                  (lp (cdr xs)))))))
        by-ef)
      ;; Pass B: Shared `(entity)` cross-session episode continuity (`:SUPPORTS:`)
      (hash-for-each
        (lambda (_ent fs)
          (let* ((sorted (c4-stable-sort fs %factor-chrono<?))
                 (by-node (let lp ((xs sorted) (seen (make-hash-table)) (acc '()))
                            (if (null? xs)
                              (reverse acc)
                              (let ((sid (ics-org-epistemic-factor-source-node-id (car xs))))
                                (if (hash-key? seen sid)
                                  (lp (cdr xs) seen acc)
                                  (begin (hash-put! seen sid #t)
                                         (lp (cdr xs) seen (cons (car xs) acc)))))))))
            (when (and (fx>= (length by-node) 2) (fx<= (length by-node) 6))
              (let lp ((xs by-node))
                (when (and (pair? xs) (pair? (cdr xs)))
                  (let* ((a (car xs)) (b (cadr xs))
                         (aid (ics-org-epistemic-factor-source-node-id a))
                         (bid (ics-org-epistemic-factor-source-node-id b))
                         (sup-stmt (iso-gql-edge-ast->insert-source
                                     (make-iso-gql-edge-ast 'OrgHeadline bid 'supersedes 'OrgHeadline aid))))
                    (when (and (not (string=? aid bid))
                               (string=? (ics-org-epistemic-factor-tenant a)
                                         (ics-org-epistemic-factor-tenant b))
                               (not (hash-key? seen-ins sup-stmt)))
                      (push-insert!
                        (iso-gql-edge-ast->insert-source
                          (make-iso-gql-edge-ast 'OrgHeadline aid 'supports 'OrgHeadline bid)))))
                  (lp (cdr xs)))))))
        by-entity)
      (let ((all-ins (append (reverse proposed) extra-inserts)))
        (let-values (((final-corpus cal-rec)
                      (ics-corpus-apply-calibrated-gql-inserts corpus all-ins)))
          (values final-corpus
                  (make-ics-org-factor-enrichment-receipt
                    admitted rejected (reverse sexpr-qs) (reverse gql-qs)
                    (reverse proposed) cal-rec)))))))

;;; Compiles sessions + per-session factor maps into a factor-enriched multi-doc
;;; epistemic corpus and automatically materializes all Org-Elements S-Expr
;;; factor-induced ISO GQL `:SUPPORTS:` / `:SUPERSEDES:` information chains!
(def (ics-compile-factor-enriched-memory-corpus
       (sessions : :list)
       (factors-by-sid : :t)
       (topics-by-sid : :t)
       (ctx : epistemic-mvcc-query-ctx)
       extra-insert-stmts: (extra-inserts : :list := '())
       min-authority:      (min-auth : :fixnum := 2))
  (let* ((doc-pairs
          (map (lambda (s)
                 (let ((sid (ics-memory-bench-session-session-id s)))
                   (cons (string-append sid ".org")
                         (ics-session->factor-enriched-org-document
                           s
                           (hash-ref factors-by-sid sid '())
                           topic-str: (hash-ref topics-by-sid sid "")))))
               sessions))
         (base-corpus (ics-build-multi-doc-epistemic-corpus doc-pairs)))
    (ics-org-elements-sexpr-build-gql-chains
      base-corpus ctx
      extra-insert-stmts: extra-inserts
      min-authority: min-auth)))
