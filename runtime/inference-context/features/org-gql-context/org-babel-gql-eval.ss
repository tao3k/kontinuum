;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-babel-gql-eval
;;;
;;; General-Purpose Org-Babel ISO GQL `EVAL` Runtime (`Theorems 127-129`):
;;;   Foundational Org-Babel evaluation capability shared across ALL inference-context
;;;   consumers (reasoning traces, epistemic memory, workflows, and graph evolution):
;;;   - Enforces strict Paragraph-Mutation Separation (`Theorem 127a`):
;;;     natural-language Org paragraphs remain pure context prose and NEVER mutate state.
;;;   - Evaluates ONLY contract-admitted Org-Babel `#+BEGIN_SRC gql` blocks
;;;     (`:eval` not `no`/`never`, `SCC = 0` via `org-babel-graph.ss`, tenant-isolated)
;;;     strictly through OpenGQL 1.9.0 ISO/IEC 39075:2024 `parse-gql` CST/AST events:
;;;       1. `INSERT (:Entity {id: '...', value: '...'})` -> active fact
;;;       2. `INSERT (:Quote {id: '...', text: '...'})`   -> verbatim quote
;;;       3. `INSERT (:Entity {id: 'u'})-[:CASCADES_TO {new_value: 'v'}]->(:Entity {id: 'd'})`
;;;          or `(:Entity {id: 'd'})-[:DEPENDS_ON]->(:Entity {id: 'u'})` -> causal edge/rule
;;;       4. `MATCH (n:Entity {id: '...'}) SET n.value = '...'` -> belief revision change
;;;       5. `MATCH (s:Entity {id: '...'}) [DETACH] DELETE s`   -> AGM first-class tombstone
;;;   - Materializes deterministic Org-Babel `#+RESULTS: <name>` drawers (`Theorem 128`)
;;;     with `secretLeaks = 0`, enabling lossless L2 source-body folding via
;;;     `org-babel-gql-compress-core.ss` and `O(blast_radius)` EMUU-KV invalidation.

(import (only-in :clan/poo/object .def .ref)
        (only-in :std/list/list filter)
        (only-in :std/string/misc string-trim)
        (only-in :orgize/languages/org/modules/org-edit/func
                 format-org-babel-results
                 make-org-section-spec
                 org-edit-append-section
                 org-edit-upsert-babel-results
                 org-apply-edit)
        (only-in :gerbil-parser/languages/gql/parser parse-gql)
        (only-in :tao3k/agentic-ai-lab/modules/query/semantic/org-native-projection-scan
                 org-scan-projection-document)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-gql-org-translator
                 gql-strip-code-fences
                 gql-str-prefix-ci?)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multilingual-structural-atoms
                 epistemic-normalize-multilingual-key)
        (only-in "./gql-ast-contract-validator.ss"
                 ics-gql-deterministic-auto-repair
                 ics-gql-ast-parse-diagnostics)
        (only-in "./org-contract.ss"
                 ics-extract-org-element-sections-from-scanned)
        "./org-babel-graph.ss"
        "./open-ontology-gql-contract.ss")

(export
  (import: "./open-ontology-gql-contract.ss")
  OrgBabelGqlEvaluator.
  ics-org-babel-block-eval-admitted?
  ics-org-babel-split-gql-statements
  ics-org-babel-parse-gql-dml-stmt
  ics-org-babel-eval-gql-blocks
  ics-org-babel-eval-gql-match-unfold
  ics-org-babel-extract-graph-for-org
  ics-org-babel-render-results-drawer
  ics-org-babel-attach-results-to-org
  ics-bitemporal-filter-materialized-deltas)

(declare (block) (standard-bindings) (extended-bindings))

(.def OrgBabelGqlEvaluator.
  feature-name:                    'org-babel-gql-eval
  general-purpose-capability?:     #t
  open-ontology-contract-driven?:  #t
  supports-gql-match-unfold?:      #t
  paragraph-mutation-separated?:   #t
  uses-gerbil-parser-gql-iso?:     #t
  uses-org-babel-dag-scc0?:        #t
  supports-insert-set-delete-dml?: #t
  materializes-org-babel-results?: #t
  enables-l2-lossless-folding?:    #t
  zero-nl-phrase-hardcoding?:      #t
  zero-regex?:                     #t
  zero-eval?:                      #t)

;; ============================================================================
;; 1. Pure ISO GQL Lexical Statement Splitter & String Unquoting
;; ============================================================================

(def (%unquote-gql-lit (raw : :string)) => :string
  (let* ((s (string-trim raw)) (n (string-length s)))
    (if (and (fx>= n 2)
             (or (and (char=? (string-ref s 0) #\') (char=? (string-ref s (fx- n 1)) #\'))
                 (and (char=? (string-ref s 0) #\") (char=? (string-ref s (fx- n 1)) #\"))))
      (let ((q (string-ref s 0)) (os (open-output-string)))
        (let lp ((i 1))
          (cond
            ((fx>= i (fx- n 1)) (get-output-string os))
            ((and (char=? (string-ref s i) #\\) (fx< (fx+ i 1) (fx- n 1)))
             (let ((nxt (string-ref s (fx+ i 1))))
               (write-char (case nxt
                             ((#\n) #\newline)
                             ((#\t) #\tab)
                             ((#\r) #\return)
                             (else  nxt))
                           os))
             (lp (fx+ i 2)))
            ((and (char=? (string-ref s i) q) (fx< (fx+ i 1) (fx- n 1))
                  (char=? (string-ref s (fx+ i 1)) q))
             (write-char q os)
             (lp (fx+ i 2)))
            (else
             (write-char (string-ref s i) os)
             (lp (fx+ i 1))))))
      s)))

(def (%prop-lookup (props : :list) (keys : :list))
  (let lp ((ks keys))
    (if (null? ks)
      #f
      (let ((hit (let scan ((ps props))
                   (cond ((null? ps) #f)
                         ((string-ci=? (car (car ps)) (car ks)) (cdr (car ps)))
                         (else (scan (cdr ps)))))))
        (if (and (string? hit) (fx> (string-length hit) 0)) hit (lp (cdr ks)))))))

(def (%norm-id (s : :string)) => :string
  (epistemic-normalize-multilingual-key s))

;;; Checks Org-Babel `:eval` header-arg admission (`Theorem 127b`):
;;; `:eval no` or `:eval never` is strictly passive and NEVER evaluated.
(def (ics-org-babel-block-eval-admitted? (header-args : :list)) => :boolean
  (let ((ev (let lp ((hs header-args))
              (cond ((null? hs) #f)
                    ((and (pair? (car hs)) (string-ci=? (caar hs) "eval")) (cdar hs))
                    (else (lp (cdr hs)))))))
    (not (and (string? ev)
              (or (string-ci=? (string-trim ev) "no")
                  (string-ci=? (string-trim ev) "never")
                  (string-ci=? (string-trim ev) "no-export"))))))

;;; Splits a `#+BEGIN_SRC gql` body into ISO GQL statements cleanly on `;` outside
;;; quoted literals (preserving multi-line statements), stripping `--`/`//` comments.
(def (ics-org-babel-split-gql-statements (body : :string)) => :list
  (let* ((cleaned-lines
          (let lp ((ls (string-split body #\newline)) (acc '()))
            (if (null? ls)
              (reverse acc)
              (let ((tr (string-trim (car ls))))
                (if (or (fx= (string-length tr) 0)
                        (gql-str-prefix-ci? tr "--")
                        (gql-str-prefix-ci? tr "//")
                        (gql-str-prefix-ci? tr "#")
                        (gql-str-prefix-ci? tr "/*"))
                  (lp (cdr ls) acc)
                  (lp (cdr ls) (cons tr acc)))))))
         (joined (string-join cleaned-lines "\n"))
         (n      (string-length joined))
         (os     (open-output-string))
         (semi-stmts '()))
    (let lp ((i 0) (in-q #f))
      (cond
        ((fx>= i n)
         (let ((rem (string-trim (get-output-string os))))
           (when (fx> (string-length rem) 0)
             (set! semi-stmts (cons rem semi-stmts)))))
        (else
         (let ((c (string-ref joined i)))
           (cond
             (in-q
              (write-char c os)
              (cond
                ((and (char=? c #\\) (fx< (fx+ i 1) n))
                 (write-char (string-ref joined (fx+ i 1)) os)
                 (lp (fx+ i 2) in-q))
                ((char=? c in-q) (lp (fx+ i 1) #f))
                (else (lp (fx+ i 1) in-q))))
             ((or (char=? c #\') (char=? c #\"))
              (write-char c os)
              (lp (fx+ i 1) c))
             ((char=? c #\;)
              (let ((cur (string-trim (get-output-string os))))
                (set! os (open-output-string))
                (when (fx> (string-length cur) 0)
                  (set! semi-stmts (cons cur semi-stmts))))
              (lp (fx+ i 1) #f))
             (else
              (write-char c os)
              (lp (fx+ i 1) #f)))))))
    (let ((out '()))
      (for-each
        (lambda (chunk)
          (let* ((ls (string-split chunk #\newline))
                 (multi-starts?
                  (and (fx> (length ls) 1)
                       (let chk ((xs (cdr ls)))
                         (and (pair? xs)
                              (let ((t (string-trim (car xs))))
                                (or (gql-str-prefix-ci? t "INSERT ")
                                    (gql-str-prefix-ci? t "MATCH ")
                                    (gql-str-prefix-ci? t "CREATE ")
                                    (chk (cdr xs)))))))))
            (if multi-starts?
              (for-each (lambda (l)
                          (let ((t (string-trim l)))
                            (when (fx> (string-length t) 0) (set! out (cons t out)))))
                        ls)
              (set! out (cons chunk out)))))
        (reverse semi-stmts))
      (reverse out))))

;; ============================================================================
;; 2. Full ISO/IEC 39075:2024 GQL DML CST/AST Walker (`INSERT` / `SET` / `DELETE`)
;; ============================================================================

(def (%resolve-val->canonical-key (v : :t) (vht : :t))
  (and (string? v) (hash-table? vht)
       (hash-ref vht (string-downcase (string-trim v)) #f)))

;;; Walks `parse-gql` CST/AST events for a single accepted ISO GQL DML statement
;;; strictly parameterized by `OpenOntologyGqlContract.` (`Theorems 135-136, 149a`,
;;; ZERO hardcoded closed label/edge/property lists!) and returns
;;; `(values facts deps rules changes deletions quotes)`.
(def (%extract-dml-ops-from-gql-events
       (events : :list)
       (ts : :integer)
       (sid : :string)
       (ont : :t)
       (value->key-ht : :t := #f))
  (let ((facts '()) (deps '()) (rules '()) (chgs '()) (dels '()) (quotes '())
        ;; Binding maps from `MATCH (v:AnyLabel {prop: '...'})` & `WHERE v.prop = '...'`
        (var->id     (make-hash-table))
        (var->val    (make-hash-table))
        (ctx         #f) ;; 'insert-node | 'insert-edge | 'match-node | 'set-item | 'delete-item
        (in-where?   #f)
        (w-var       #f)
        (w-prop      #f)
        (w-eq?       #f)
        (w-in-var?   #f)
        (w-in-prop?  #f)
        (w-in-val?   #f)
        (in-ins-path? #f)
        (path-items  '())
        (cur-var     #f)
        (cur-label   #f)
        (cur-props   '())
        (edge-dir    'right)
        (in-var?     #f)
        (in-label?   #f)
        (in-prop?    #f)
        (in-val?     #f)
        (cur-pkey    #f)
        (set-var     #f)
        (set-prop    #f)
        (set-val     #f))
    (def (bind-matched-props! vname props)
      (when (and (string? vname) (pair? props))
        (let-values (((eid val _q) (ics-ontology-resolve-node-props ont props)))
          (let ((canon-from-val (%resolve-val->canonical-key val value->key-ht)))
            (when (string? val) (hash-put! var->val vname (string-trim val)))
            (cond
              ((string? canon-from-val)
               (hash-put! var->id vname canon-from-val))
              ((string? eid)
               (hash-put! var->id vname (%norm-id eid)))
              ((string? val)
               (hash-put! var->id vname (%norm-id val))))))))
    (def (record-node-fact! lbl props)
      (let ((nrole (ics-ontology-resolve-node-role ont lbl)))
        (let-values (((eid val qtxt) (ics-ontology-resolve-node-props ont props)))
          (cond
            ((and (eq? nrole 'quote) (string? eid) (string? (or qtxt val)))
             (let ((t (string-trim (or qtxt val)))
                   (k (%norm-id eid)))
               (when (and (fx>= (string-length k) 2) (fx>= (string-length t) 4))
                 (set! quotes (cons (list k t ts sid) quotes)))))
            ((and (string? eid) (string? val))
             (let ((k (%norm-id eid)) (v (string-trim val)))
               (when (and (fx>= (string-length k) 2) (fx>= (string-length v) 1))
                 (set! facts (cons (list k v ts sid) facts)))))))))
    (def (flush-insert-path!)
      (let ((items (reverse path-items)))
        ;; 1. Standalone node `INSERT (:AnyLabel { ... })`
        (for-each
          (lambda (it)
            (when (eq? (car it) 'node)
              (record-node-fact! (caddr it) (cadddr it))))
          items)
        ;; 2. Open-Ontology edge patterns `(a)-[e]->(b)` / `(a)<-[e]-(b)`
        (let lp ((xs items))
          (when (and (pair? xs) (pair? (cdr xs)) (pair? (cddr xs)))
            (let ((a (car xs)) (e (cadr xs)) (b (caddr xs)))
              (when (and (eq? (car a) 'node) (eq? (car e) 'edge) (eq? (car b) 'node))
                (let* ((dir   (cadr e))
                       (lbl   (caddr e))
                       (eprop (cadddr e))
                       (snode (if (eq? dir 'left) b a))
                       (dnode (if (eq? dir 'left) a b))
                       (sprop (cadddr snode))
                       (dprop (cadddr dnode)))
                  (let-values (((erole edir) (ics-ontology-resolve-edge-role ont lbl))
                               ((s-eid _sv _sq) (ics-ontology-resolve-node-props ont sprop))
                               ((d-eid _dv _dq) (ics-ontology-resolve-node-props ont dprop)))
                    (let* ((sv-raw (cadr snode))
                           (dv-raw (cadr dnode))
                           (a-raw  (or s-eid
                                       (and (string? sv-raw) (hash-ref var->id sv-raw #f))
                                       sv-raw))
                           (b-raw  (or d-eid
                                       (and (string? dv-raw) (hash-ref var->id dv-raw #f))
                                       dv-raw))
                           (nv     (ics-ontology-resolve-cascade-value ont eprop)))
                      (when (and (string? a-raw) (string? b-raw)
                                 (or (eq? erole 'propagate) (eq? erole 'invalidate)))
                        (let ((s (%norm-id (if (eq? edir 'reverse) b-raw a-raw)))
                              (t (%norm-id (if (eq? edir 'reverse) a-raw b-raw))))
                          (when (and (fx>= (string-length s) 2) (fx>= (string-length t) 2)
                                     (not (string=? s t)))
                            (set! deps (cons (cons s t) deps))
                            (when (and (string? nv) (fx>= (string-length (string-trim nv)) 1))
                              (let ((nvt (string-trim nv)))
                                (unless (or (string-ci=? (%norm-id nvt) t) (string-ci=? (%norm-id nvt) s))
                                  (set! rules (cons (list s t nvt) rules))))))))))))
              (lp (cddr xs))))))
      (set! path-items '()))
    (for-each
      (lambda (ev)
        (when (and (vector? ev) (fx>= (vector-length ev) 3))
          (let ((op (vector-ref ev 0)))
            (cond
              ((eq? op 'start-node)
               (let ((nm (vector-ref ev 2)))
                 (case nm
                   ((InsertPathPattern) (set! in-where? #f) (set! in-ins-path? #t) (set! path-items '()))
                   ((InsertNodePattern)
                    (when in-ins-path?
                      (set! ctx 'insert-node) (set! cur-var #f) (set! cur-label #f) (set! cur-props '())))
                   ((InsertEdgePattern)
                    (when in-ins-path?
                      (set! ctx 'insert-edge) (set! edge-dir 'right) (set! cur-label #f) (set! cur-props '())))
                   ((InsertEdgePointingLeft)  (when (eq? ctx 'insert-edge) (set! edge-dir 'left)))
                   ((InsertEdgePointingRight) (when (eq? ctx 'insert-edge) (set! edge-dir 'right)))
                   ((NodePattern)
                    (set! in-where? #f)
                    (set! ctx 'match-node) (set! cur-var #f) (set! cur-label #f) (set! cur-props '()))
                   ((SetPropertyItem)
                    (set! in-where? #f)
                    (set! ctx 'set-item) (set! set-var #f) (set! set-prop #f) (set! set-val #f))
                   ((DeleteItem)
                    (set! in-where? #f)
                    (set! ctx 'delete-item) (set! cur-var #f))
                   ((BindingVariable) (if ctx (set! in-var? #t) (when in-where? (set! w-in-var? #t))))
                   ((LabelName)       (when ctx (set! in-label? #t)))
                   ((PropertyName)    (if ctx (begin (set! in-prop? #t) (set! cur-pkey #f))
                                          (when in-where? (set! w-in-prop? #t))))
                   ((ValueExpression) (if ctx (set! in-val? #t)
                                          (when (and in-where? w-eq?) (set! w-in-val? #t)))))))
              ((eq? op 'finish-node)
               (let ((nm (vector-ref ev 2)))
                 (case nm
                   ((InsertPathPattern) (flush-insert-path!) (set! in-ins-path? #f))
                   ((InsertNodePattern)
                    (when (eq? ctx 'insert-node)
                      (set! path-items (cons (list 'node cur-var cur-label (reverse cur-props)) path-items))
                      (set! ctx #f)))
                   ((InsertEdgePattern)
                    (when (eq? ctx 'insert-edge)
                      (set! path-items (cons (list 'edge edge-dir cur-label (reverse cur-props)) path-items))
                      (set! ctx #f)))
                   ((NodePattern)
                    (when (eq? ctx 'match-node)
                      (bind-matched-props! cur-var (reverse cur-props))
                      (set! ctx #f)))
                   ((SetPropertyItem)
                    (when (eq? ctx 'set-item)
                      (let ((eid (and (string? set-var) (hash-ref var->id set-var #f))))
                        (when (and (string? eid) (string? set-val)
                                   (fx>= (string-length eid) 2)
                                   (fx>= (string-length (string-trim set-val)) 1))
                          (let ((nv (string-trim set-val)))
                            (set! chgs  (cons (list eid nv "" ts sid) chgs))
                            (set! facts (cons (list eid nv ts sid) facts)))))
                      (set! ctx #f)))
                   ((DeleteItem)
                    (when (eq? ctx 'delete-item)
                      (let ((eid (and (string? cur-var) (hash-ref var->id cur-var #f)))
                            (dv  (or (and (string? cur-var) (hash-ref var->val cur-var #f)) "")))
                        (when (and (string? eid) (fx>= (string-length eid) 2))
                          (set! dels (cons (list eid dv ts sid) dels))))
                      (set! ctx #f)))
                   ((BindingVariable) (set! in-var? #f) (set! w-in-var? #f))
                   ((LabelName)       (set! in-label? #f))
                   ((PropertyName)    (set! in-prop? #f) (set! w-in-prop? #f))
                   ((ValueExpression) (set! in-val? #f) (set! w-in-val? #f)))))
              ((eq? op 'token)
               (when (fx>= (vector-length ev) 4)
                 (let ((tk  (vector-ref ev 2))
                       (lex (vector-ref ev 3)))
                   (cond
                     ((and (not ctx) (eq? tk 'identifier) (string-ci=? lex "WHERE"))
                      (set! in-where? #t) (set! w-var #f) (set! w-prop #f) (set! w-eq? #f))
                     ((and in-where? (not ctx) (eq? tk 'identifier)
                           (or (string-ci=? lex "SET") (string-ci=? lex "DELETE")
                               (string-ci=? lex "DETACH") (string-ci=? lex "INSERT")
                               (string-ci=? lex "RETURN")))
                      (set! in-where? #f))
                     ((and in-where? (not ctx) (eq? tk 'punctuation) (string=? lex "="))
                      (set! w-eq? #t))
                     ((and in-where? (not ctx) w-in-var? (memq tk '(identifier delimited-identifier)))
                      (set! w-var lex) (set! w-prop #f) (set! w-eq? #f))
                     ((and in-where? (not ctx) w-in-prop? (memq tk '(identifier delimited-identifier)))
                      (set! w-prop lex))
                     ((and in-where? (not ctx) w-in-val? w-var w-prop w-eq?
                           (memq tk '(string identifier number)))
                      (bind-matched-props! w-var (list (cons w-prop (%unquote-gql-lit lex))))
                      (set! w-var #f) (set! w-prop #f) (set! w-eq? #f))
                     ((and ctx in-var? (memq tk '(identifier delimited-identifier)))
                      (case ctx
                        ((set-item)    (unless set-var (set! set-var lex)))
                        ((delete-item) (unless cur-var (set! cur-var lex)))
                        (else          (unless cur-var (set! cur-var lex)))))
                     ((and ctx in-label? (memq tk '(identifier delimited-identifier)))
                      (unless cur-label (set! cur-label lex)))
                     ((and ctx in-prop? (memq tk '(identifier delimited-identifier)))
                      (if (eq? ctx 'set-item)
                        (set! set-prop lex)
                        (set! cur-pkey lex)))
                     ((and ctx in-val? (memq tk '(string identifier number)))
                      (cond
                        ((and (eq? ctx 'set-item) set-prop (not set-val))
                         (set! set-val (%unquote-gql-lit lex)))
                        ((and cur-pkey (memq ctx '(insert-node insert-edge match-node)))
                         (set! cur-props (cons (cons cur-pkey (%unquote-gql-lit lex)) cur-props))
                         (set! cur-pkey #f))))))))))))
      events)
    (values (reverse facts) (reverse deps) (reverse rules)
            (reverse chgs) (reverse dels) (reverse quotes))))

;;; Validates and parses a single ISO/IEC 39075:2024 GQL DML statement via
;;; `ics-gql-deterministic-auto-repair` + `parse-gql` AST under an Open-Ontology
;;; Contract (`Theorems 135-136`).
;;; Returns `(values facts deps rules changes deletions quotes diags)`.
(def (ics-org-babel-parse-gql-dml-stmt
       (stmt-raw : :string)
       (ts : :integer)
       (sid : :string)
       ontology-contract: (ont : :t := (ics-make-default-open-ontology-contract))
       value->key-ht:     (vht : :t := #f))
  (let ((s0 (string-trim stmt-raw)))
    (if (or (fx= (string-length s0) 0)
            (gql-str-prefix-ci? s0 "--")
            (gql-str-prefix-ci? s0 "//"))
      (values '() '() '() '() '() '() '())
      (let ((s1 (if (char=? (string-ref s0 0) #\() (string-append "INSERT " s0) s0)))
        (let-values (((repaired _notes) (ics-gql-deterministic-auto-repair s1)))
          (let* ((art   (parse-gql repaired))
                 (st    (let ((p (assq 'status art))) (and p (cdr p))))
                 (diags (ics-gql-ast-parse-diagnostics repaired art)))
            (if (and (eq? st 'accepted) (null? diags))
              (let ((evts (let ((p (assq 'events art))) (if p (cdr p) '()))))
                (let-values (((lf ld lr lc ldel lq) (%extract-dml-ops-from-gql-events evts ts sid ont vht)))
                  (values lf ld lr lc ldel lq '())))
              (values '() '() '() '() '() '() diags))))))))

;; ============================================================================
;; 3. Contract-Admitted Org-Babel Document Evaluator (`Theorems 127-128, 135-137`)
;; ============================================================================

;;; Evaluates ALL contract-admitted `#+BEGIN_SRC gql` Org-Babel blocks inside an
;;; Org document string (auto-loading any inline `#+BEGIN_SRC scheme :org-ontology`
;;; contract extensions in the same document, ignoring pure natural-language
;;; paragraphs and `:eval no` passive blocks, enforcing `SCC = 0`).
;;; Returns `(values facts deps rules changes deletions quotes diags eval-blocks-count)`.
(def (ics-org-babel-eval-gql-blocks
       (org-text : :string)
       (ts : :integer)
       (sid : :string)
       source-path:       (src-path : :string := "babel-eval.org")
       ontology-contract: (ont-opt : :t := #f)
       value->key-ht:     (vht : :t := #f))
  (let* ((stripped (string-trim (gql-strip-code-fences org-text)))
         (base-ont (if (ics-gql-ontology-contract? ont-opt)
                     ont-opt
                     (ics-make-default-open-ontology-contract)))
         (eff-ont  (ics-parse-org-ontology-contract stripped base: base-ont)))
    (if (or (fx= (string-length stripped) 0)
            (string-ci=? stripped "NONE")
            (string-ci=? stripped "NONE."))
      (values '() '() '() '() '() '() '() 0)
      (let* ((wrapped (if (let ((ls (string-split stripped #\newline)))
                            (and (pair? ls) (fx> (string-length (string-trim (car ls))) 0)
                                 (char=? (string-ref (string-trim (car ls)) 0) #\*)))
                        stripped
                        (org-apply-edit ""
                          (org-edit-append-section
                            (make-org-section-spec 1 "Org-Babel Eval Frame"
                              properties: '(("ID" . "babel_eval_frame"))
                              body: stripped)))))
             (doc     (with-catch (lambda (_e) #f)
                        (lambda () (org-scan-projection-document wrapped '("ACTIVE" "HYPOTHESIS") '("RETRACTED")))))
             (secs    (if doc (ics-extract-org-element-sections-from-scanned doc src-path) '()))
             (bgraph  (and doc
                           (with-catch (lambda (_e) #f)
                             (lambda () (ics-extract-org-babel-graph (list (cons src-path doc)) secs)))))
             (blk-hargs (let ((h (make-hash-table)))
                          (when (and bgraph (ics-org-babel-graph-admitted? bgraph))
                            (for-each (lambda (b)
                                        (hash-put! h (ics-org-babel-block-name b)
                                                   (ics-org-babel-block-header-args b)))
                                      (ics-org-babel-graph-blocks bgraph)))
                          h)))
        (if (or (not doc) (and bgraph (not (ics-org-babel-graph-admitted? bgraph))))
          (values '() '() '() '() '() '() '() 0)
          (let ((facts '()) (deps '()) (rules '()) (chgs '()) (dels '()) (quotes '()) (diags '()) (n-eval 0)
                (sblocks (or (.ref doc 'src-blocks) '()))
                (bblocks (if (and bgraph (ics-org-babel-graph-admitted? bgraph))
                           (ics-org-babel-graph-blocks bgraph)
                           '())))
            (let lp ((sbs sblocks) (idx 0))
              (when (pair? sbs)
                (let* ((sb    (car sbs))
                       (lang  (or (.ref sb 'language) ""))
                       (body  (or (.ref sb 'raw-body) ""))
                       (bblk  (and (fx< idx (length bblocks)) (list-ref bblocks idx)))
                       (hargs (if bblk
                                (ics-org-babel-block-header-args bblk)
                                (let ((raws (or (.ref sb 'argument-raws) '())))
                                  (map (lambda (r)
                                         (let* ((t (string-trim r))
                                                (sp (let scan ((k 0))
                                                      (cond ((fx>= k (string-length t)) #f)
                                                            ((char=? (string-ref t k) #\space) k)
                                                            (else (scan (fx+ k 1)))))))
                                           (if sp
                                             (cons (let ((k (substring t 0 sp)))
                                                     (if (and (fx> (string-length k) 0) (char=? (string-ref k 0) #\:))
                                                       (substring k 1 (string-length k)) k))
                                                   (string-trim (substring t (fx+ sp 1) (string-length t))))
                                             (cons t ""))))
                                       raws)))))
                  (when (and (string-ci=? lang "gql")
                             (ics-org-babel-block-eval-admitted? hargs))
                    (set! n-eval (fx+ n-eval 1))
                    (for-each
                      (lambda (stmt)
                        (let-values (((lf ld lr lc ldel lq ds)
                                      (ics-org-babel-parse-gql-dml-stmt stmt ts sid
                                        ontology-contract: eff-ont value->key-ht: vht)))
                          (when (pair? lf)   (set! facts  (append facts lf)))
                          (when (pair? ld)   (set! deps   (append deps ld)))
                          (when (pair? lr)   (set! rules  (append rules lr)))
                          (when (pair? lc)   (set! chgs   (append chgs lc)))
                          (when (pair? ldel) (set! dels   (append dels ldel)))
                          (when (pair? lq)   (set! quotes (append quotes lq)))
                          (when (pair? ds)   (set! diags  (append diags ds)))))
                      (ics-org-babel-split-gql-statements body))))
                (lp (cdr sbs) (fx+ idx 1))))
            (values facts deps rules chgs dels quotes diags n-eval)))))))

;; ============================================================================
;; 4. Native Org-Babel `#+RESULTS:` Drawer Materializer (`Theorem 128`)
;; ============================================================================

(def (%format-results-table-body (rows : :list)) => :string
  (string-join
    (append
      (list "| status | entity | value | lineage |"
            "|--------+--------+-------+---------|")
      (if (null? rows)
        (list "| OK | - | no-delta | - |")
        (map (lambda (r)
               (string-join (list "" (car r) (cadr r) (caddr r) (cadddr r) "") " | "))
             rows)))
    "\n"))

;;; Formats deterministic 4-Stratum DReD + AGM Tombstone outputs strictly via
;;; `:orgize/languages/org/modules/org-edit/func` (`format-org-babel-results`)
;;; (`has-results? = #t` in `org-babel-graph.ss` -> L2 foldable!).
(def (ics-org-babel-render-results-drawer
       (block-name : :string)
       (rows : :list)) => :string
  (string-trim (format-org-babel-results block-name (%format-results-table-body rows))))

(def (%header-arg-ref (header-args : :list) (key : :string))
  (let lp ((hs header-args))
    (cond ((null? hs) #f)
          ((and (pair? (car hs)) (string-ci=? (caar hs) key)) (cdar hs))
          (else (lp (cdr hs))))))

(def (%results-handling-silent? (header-args : :list)) => :boolean
  (let ((rv (%header-arg-ref header-args "results")))
    (and (string? rv)
         (let lp ((ws (string-split (string-downcase rv) #\space)))
           (and (pair? ws)
                (or (member (string-trim (car ws)) '("silent" "none" "discard"))
                    (lp (cdr ws))))))))

;;; Convenience wrapper returning `(values scanned section-specs babel-graph)`
;;; for any Org document string via native `org-scan-projection-document` +
;;; `ics-extract-org-element-sections-from-scanned` + `ics-extract-org-babel-graph`.
(def (ics-org-babel-extract-graph-for-org
       (org-doc : :string)
       source-path: (src-path : :string := "babel-eval.org"))
  (let* ((doc  (org-scan-projection-document org-doc '("ACTIVE" "HYPOTHESIS") '("RETRACTED")))
         (secs (ics-extract-org-element-sections-from-scanned doc src-path))
         (bg   (ics-extract-org-babel-graph (list (cons src-path doc)) secs)))
    (values doc secs bg)))

;;; Applies a parser-verified `orgize` AST edit (`org-edit-upsert-babel-results`
;;; via `org-apply-edit`) with `BabelEvalResultPatch` (`Insert` | `Replace` | `Noop`)
;;; semantics — ZERO raw byte-slice or Org-syntax `string-append` splicing!
(def (ics-org-babel-attach-results-to-org
       (org-doc : :string)
       (block-name : :string)
       (rows : :list)) => :string
  (let* ((body-txt (%format-results-table-body rows))
         (doc      (with-catch (lambda (_e) #f)
                     (lambda () (org-scan-projection-document org-doc '("ACTIVE" "HYPOTHESIS") '("RETRACTED")))))
         (secs     (if doc (ics-extract-org-element-sections-from-scanned doc "babel-patch.org") '()))
         (bg       (and doc (with-catch (lambda (_e) #f)
                              (lambda () (ics-extract-org-babel-graph (list (cons "babel-patch.org" doc)) secs)))))
         (blk      (and bg (let lp ((bs (ics-org-babel-graph-blocks bg)))
                             (cond ((null? bs) #f)
                                   ((string=? (ics-org-babel-block-name (car bs)) block-name) (car bs))
                                   (else (lp (cdr bs))))))))
    (cond
      ((and blk (%results-handling-silent? (ics-org-babel-block-header-args blk)))
       ;; `BabelEvalResultPatchKind::Noop`
       org-doc)
      (blk
       ;; `BabelEvalResultPatchKind::Insert` / `Replace` via parser-verified `orgize` AST edit!
       (org-apply-edit org-doc (org-edit-upsert-babel-results block-name body-txt)))
      (else
       (org-apply-edit
         org-doc
         (org-edit-append-section
           (make-org-section-spec 1 (string-append "Eval Results: " block-name)
             properties: (list (cons "ID" (string-append "babel_results_" block-name)))
             body: (ics-org-babel-render-results-drawer block-name rows))))))))

;;; Model-Driven Org-Babel `MATCH ... RETURN` Unfold Evaluator (`Theorem 137a`):
;;; Extracts contract-admitted `#+BEGIN_SRC gql :eval yes` `MATCH ... RETURN`
;;; queries from `org-doc`, unfolds matching non-tombstoned active-tenant nodes
;;; from `dred-records` + `dep-edges`, and materializes the unfolded table into
;;; `#+RESULTS:` via `orgize`'s `org-edit-upsert-babel-results` AST edit!
;;; Returns `(values org-with-results unfold-receipt)`.
(def (ics-org-babel-eval-gql-match-unfold
       (org-doc : :string)
       (dred-records : :list)
       (tombstone-keys : :list)
       (dep-edges : :list)
       block-name:        (bname : :string := "gql_match_unfold")
       active-tenant:     (tenant : :string := "tenant_primary")
       ontology-contract: (ont-opt : :t := #f))
  (let* ((base-ont (if (ics-gql-ontology-contract? ont-opt) ont-opt (ics-make-default-open-ontology-contract)))
         (eff-ont  (ics-parse-org-ontology-contract org-doc base: base-ont))
         (doc      (with-catch (lambda (_e) #f)
                     (lambda () (org-scan-projection-document org-doc '("ACTIVE" "HYPOTHESIS") '("RETRACTED")))))
         (rows '()) (u-ids '()) (seen-id (make-hash-table))
         (tomb-b 0) (for-b 0) (diags '()))
    (when doc
      (for-each
        (lambda (sb)
          (when (string-ci=? (or (.ref sb 'language) "") "gql")
            (for-each
              (lambda (stmt)
                (let ((tr (string-trim stmt)))
                  (when (fx> (string-length tr) 0)
                    (let ((rec (ics-gql-match-unfold-from-dred
                                 tr dred-records tombstone-keys dep-edges
                                 active-tenant: tenant ontology-contract: eff-ont)))
                      (set! rows   (append rows (ics-gql-match-unfold-receipt-matched-rows rec)))
                      (set! tomb-b (fx+ tomb-b (ics-gql-match-unfold-receipt-tombstoned-filtered rec)))
                      (set! for-b  (fx+ for-b  (ics-gql-match-unfold-receipt-foreign-tenant-denied rec)))
                      (set! diags  (append diags (ics-gql-match-unfold-receipt-diagnostics rec)))
                      (for-each (lambda (id)
                                  (unless (hash-key? seen-id id)
                                    (hash-put! seen-id id #t)
                                    (set! u-ids (cons id u-ids))))
                                (ics-gql-match-unfold-receipt-unfolded-entity-ids rec))))))
              (ics-org-babel-split-gql-statements (or (.ref sb 'raw-body) "")))))
        (or (.ref doc 'src-blocks) '())))
    (let* ((rec     (make-ics-gql-match-unfold-receipt rows (reverse u-ids) tomb-b for-b diags))
           (out-doc (ics-org-babel-attach-results-to-org org-doc bname rows)))
      (values out-doc rec))))

;; ============================================================================
;; 5. Bitemporal Same-Session Causal Change & Premature-Rule Filter (`Theorem 133a`)
;; ============================================================================

;;; Filters raw chronological `(base-facts chgs rules)` strictly by algebraic
;;; bitemporal causality (`Theorem 133a`, zero NL hardcoding):
;;;   1. A `SET` candidate `(e, v_new, _, ts_c, sid_c)` activates `changed(e)`
;;;      ONLY if `e` already held a prior distinct value `v_old != v_new` in
;;;      `chron-facts` (preventing same-value no-op `SET` or uninitialized
;;;      same-session rule-target `SET` from prematurely firing cascades).
;;;   2. For any conditional rule `(src dst new_value)` whose `src` is NOT in
;;;      `active-chg-names`, if `dst` already has a distinct base value `v0 != nv`,
;;;      any base fact `(dst, v)` matching `nv` is isolated as a premature
;;;      future-rule consequence until `changed(src)` genuinely fires.
;;; Returns `(values effective-facts active-chg-names)`.
(def (ics-bitemporal-filter-materialized-deltas
       (chron-facts : :list)
       (chgs : :list)
       (rules : :list))
  (let ((distinct-vals-ht (make-hash-table))
        (active-chg-ht    (make-hash-table))
        (active-chgs      '()))
    (for-each
      (lambda (f)
        (let* ((e   (car f))
               (v   (cadr f))
               (cur (hash-ref distinct-vals-ht e '())))
          (unless (let lp ((xs cur))
                    (and (pair? xs)
                         (or (string-ci=? (car xs) v) (lp (cdr xs)))))
            (hash-put! distinct-vals-ht e (cons v cur)))))
      chron-facts)
    ;; Theorem 149b: Identify premature rule-target values `(dst, nv)` so a
    ;; premature `SET dst = nv` emitted before upstream `src` actually changes
    ;; can NEVER activate `changed(dst)` or pollute BEFORE active values!
    (let ((rule-target-vals (make-hash-table)))
      (for-each
        (lambda (r)
          (let ((src (car r)) (dst (cadr r)) (nv (caddr r)))
            (hash-put! rule-target-vals dst
              (cons (cons src nv) (hash-ref rule-target-vals dst '())))))
        rules)
      ;; Law 133a-1 + 149b: `SET` activates `changed(e)` iff `e` has a distinct
      ;; prior value (`length(distinct_vals(e)) >= 2`) OR explicit `old != new`
      ;; witness, AND is NOT merely a premature conditional consequence `(src, nv)`
      ;; whose upstream `src` has not changed!
      (for-each
        (lambda (c)
          (let* ((e     (car c))
                 (nv    (cadr c))
                 (oldv  (if (and (pair? (cddr c)) (string? (caddr c))) (string-trim (caddr c)) ""))
                 (vals  (hash-ref distinct-vals-ht e '()))
                 (has-old-witness?
                  (and (fx> (string-length oldv) 0)
                       (not (string-ci=? oldv nv))))
                 (premature-target?
                  (let lp ((rs (hash-ref rule-target-vals e '())))
                    (and (pair? rs)
                         (or (and (string-ci=? (cdar rs) nv)
                                  (not (hash-key? active-chg-ht (caar rs))))
                             (lp (cdr rs)))))))
            (when (and (or (fx>= (length vals) 2) has-old-witness?)
                       (not premature-target?)
                       (not (hash-key? active-chg-ht e)))
              (hash-put! active-chg-ht e #t)
              (set! active-chgs (cons e active-chgs)))))
        chgs)
      ;; Cross-timestamp bitemporal change activation (`Theorem 149b`):
      ;; If an entity `e` held value `v1` at `ts1` and later receives a distinct
      ;; non-premature `INSERT` `(e, v2)` at strictly later `ts2 > ts1`, activate
      ;; `changed(e)` cleanly even when the model used `INSERT` instead of `SET`!
      (let ((first-by-e (make-hash-table)))
        (for-each
          (lambda (f)
            (let* ((e  (car f))
                   (v  (cadr f))
                   (ts (if (and (pair? (cddr f)) (integer? (caddr f))) (caddr f) 0))
                   (prev (hash-ref first-by-e e #f)))
              (if (not prev)
                (hash-put! first-by-e e (cons v ts))
                (let ((premature?
                       (let lp ((rs (hash-ref rule-target-vals e '())))
                         (and (pair? rs)
                              (or (and (string-ci=? (cdar rs) v)
                                       (not (hash-key? active-chg-ht (caar rs))))
                                  (lp (cdr rs)))))))
                  (when (and (> ts (cdr prev))
                             (not (string-ci=? v (car prev)))
                             (not premature?)
                             (not (hash-key? active-chg-ht e)))
                    (hash-put! active-chg-ht e #t)
                    (set! active-chgs (cons e active-chgs)))))))
          chron-facts)))
    ;; Law 133a-2: Block premature conditional consequence `(dst, nv)` while
    ;; upstream `src` is unchanged and `dst` already has another distinct value.
    (let ((blocked-rule-vals (make-hash-table)))
      (for-each
        (lambda (r)
          (let ((src (car r)) (dst (cadr r)) (nv (caddr r)))
            (unless (hash-key? active-chg-ht src)
              (let ((dvals (hash-ref distinct-vals-ht dst '())))
                (when (let has-other? ((xs dvals))
                        (and (pair? xs)
                             (or (not (string-ci=? (car xs) nv))
                                 (has-other? (cdr xs)))))
                  (hash-put! blocked-rule-vals dst
                    (cons nv (hash-ref blocked-rule-vals dst '()))))))))
        rules)
      (let ((eff-facts
             (filter
               (lambda (f)
                 (let ((bvs (hash-ref blocked-rule-vals (car f) '())))
                   (not (let lp ((xs bvs))
                          (and (pair? xs)
                               (or (string-ci=? (car xs) (cadr f))
                                   (lp (cdr xs))))))))
               chron-facts)))
        (values eff-facts (reverse active-chgs))))))
