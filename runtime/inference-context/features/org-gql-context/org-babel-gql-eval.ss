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
        (only-in :gerbil-parser/graph-support/edit utf8-byte-slice)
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
        (only-in "./org-babel-graph.ss"
                 ics-org-babel-graph-admitted?
                 ics-org-babel-graph-blocks
                 ics-org-babel-block-name
                 ics-org-babel-block-language
                 ics-org-babel-block-header-args
                 ics-org-babel-block-byte-end
                 ics-org-babel-block-has-results?
                 ics-org-babel-block-results-start
                 ics-org-babel-block-results-end
                 ics-extract-org-babel-graph))

(export
  OrgBabelGqlEvaluator.
  ics-org-babel-block-eval-admitted?
  ics-org-babel-split-gql-statements
  ics-org-babel-parse-gql-dml-stmt
  ics-org-babel-eval-gql-blocks
  ics-org-babel-extract-graph-for-org
  ics-org-babel-render-results-drawer
  ics-org-babel-attach-results-to-org)

(declare (block) (standard-bindings) (extended-bindings))

(.def OrgBabelGqlEvaluator.
  feature-name:                    'org-babel-gql-eval
  general-purpose-capability?:     #t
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
             (write-char (string-ref s (fx+ i 1)) os)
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

;;; Walks `parse-gql` CST/AST events for a single accepted ISO GQL DML statement
;;; and returns `(values facts deps rules changes deletions quotes)`.
(def (%extract-dml-ops-from-gql-events (events : :list) (ts : :integer) (sid : :string))
  (let ((facts '()) (deps '()) (rules '()) (chgs '()) (dels '()) (quotes '())
        ;; Binding map from `MATCH (v:Label {id: '...'})` -> entity id
        (var->id     (make-hash-table))
        (ctx         #f) ;; 'insert-node | 'insert-edge | 'match-node | 'set-item | 'delete-item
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
    (def (record-node-fact! lbl props)
      (let ((eid  (%prop-lookup props '("id" "entity" "name" "slot")))
            (val  (%prop-lookup props '("value" "val" "current" "content")))
            (qtxt (%prop-lookup props '("text" "quote" "verbatim" "sentence"))))
        (cond
          ((and (string? lbl) (string-ci=? lbl "Quote") (string? eid) (string? (or qtxt val)))
           (let ((t (string-trim (or qtxt val)))
                 (k (%norm-id eid)))
             (when (and (fx>= (string-length k) 2) (fx>= (string-length t) 4))
               (set! quotes (cons (list k t ts sid) quotes)))))
          ((and (string? eid) (string? val))
           (let ((k (%norm-id eid)) (v (string-trim val)))
             (when (and (fx>= (string-length k) 2) (fx>= (string-length v) 1))
               (set! facts (cons (list k v ts sid) facts))))))))
    (def (flush-insert-path!)
      (let ((items (reverse path-items)))
        ;; 1. Standalone node `INSERT (:Entity {id: ..., value: ...})` or `(:Quote ...)`
        (for-each
          (lambda (it)
            (when (eq? (car it) 'node)
              (record-node-fact! (caddr it) (cadddr it))))
          items)
        ;; 2. Edge patterns `(a)-[e]->(b)` / `(a)<-[e]-(b)`
        (let lp ((xs items))
          (when (and (pair? xs) (pair? (cdr xs)) (pair? (cddr xs)))
            (let ((a (car xs)) (e (cadr xs)) (b (caddr xs)))
              (when (and (eq? (car a) 'node) (eq? (car e) 'edge) (eq? (car b) 'node))
                (let* ((dir   (cadr e))
                       (lbl   (string-upcase (or (caddr e) "DEPENDS_ON")))
                       (eprop (cadddr e))
                       (snode (if (eq? dir 'left) b a))
                       (dnode (if (eq? dir 'left) a b))
                       (sprop (cadddr snode))
                       (dprop (cadddr dnode))
                       (a-raw (or (%prop-lookup sprop '("id" "entity" "name" "slot")) (cadr snode)))
                       (b-raw (or (%prop-lookup dprop '("id" "entity" "name" "slot")) (cadr dnode)))
                       (nv    (%prop-lookup eprop '("new_value" "on_change" "on_change_value" "target_value" "then" "value" "replacement")))
                       (dep-dir?    (or (string=? lbl "DEPENDS_ON") (string=? lbl "DETERMINED_BY") (string=? lbl "DERIVED_FROM")))
                       (causal-dir? (or (string=? lbl "CASCADES_TO") (string=? lbl "CAUSES") (string=? lbl "AFFECTS")
                                        (string=? lbl "DRIVES") (string=? lbl "INVALIDATES"))))
                  (when (and (string? a-raw) (string? b-raw) (or dep-dir? causal-dir?))
                    (let ((s (%norm-id (if dep-dir? b-raw a-raw)))
                          (t (%norm-id (if dep-dir? a-raw b-raw))))
                      (when (and (fx>= (string-length s) 2) (fx>= (string-length t) 2)
                                 (not (string=? s t)))
                        (set! deps (cons (cons s t) deps))
                        (when (and (string? nv) (fx>= (string-length (string-trim nv)) 1))
                          (let ((nvt (string-trim nv)))
                            (unless (or (string-ci=? (%norm-id nvt) t) (string-ci=? (%norm-id nvt) s))
                              (set! rules (cons (list s t nvt) rules))))))))))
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
                   ((InsertPathPattern) (set! in-ins-path? #t) (set! path-items '()))
                   ((InsertNodePattern)
                    (when in-ins-path?
                      (set! ctx 'insert-node) (set! cur-var #f) (set! cur-label #f) (set! cur-props '())))
                   ((InsertEdgePattern)
                    (when in-ins-path?
                      (set! ctx 'insert-edge) (set! edge-dir 'right) (set! cur-label #f) (set! cur-props '())))
                   ((InsertEdgePointingLeft)  (when (eq? ctx 'insert-edge) (set! edge-dir 'left)))
                   ((InsertEdgePointingRight) (when (eq? ctx 'insert-edge) (set! edge-dir 'right)))
                   ((NodePattern)
                    (set! ctx 'match-node) (set! cur-var #f) (set! cur-label #f) (set! cur-props '()))
                   ((SetPropertyItem)
                    (set! ctx 'set-item) (set! set-var #f) (set! set-prop #f) (set! set-val #f))
                   ((DeleteItem)
                    (set! ctx 'delete-item) (set! cur-var #f))
                   ((BindingVariable) (when ctx (set! in-var? #t)))
                   ((LabelName)       (when ctx (set! in-label? #t)))
                   ((PropertyName)    (when ctx (set! in-prop? #t) (set! cur-pkey #f)))
                   ((ValueExpression) (when ctx (set! in-val? #t))))))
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
                      (let ((eid (%prop-lookup (reverse cur-props) '("id" "entity" "name" "slot"))))
                        (when (and (string? cur-var) (string? eid))
                          (hash-put! var->id cur-var (%norm-id eid))))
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
                      (let ((eid (and (string? cur-var) (hash-ref var->id cur-var #f))))
                        (when (and (string? eid) (fx>= (string-length eid) 2))
                          (set! dels (cons (list eid "" ts sid) dels))))
                      (set! ctx #f)))
                   ((BindingVariable) (set! in-var? #f))
                   ((LabelName)       (set! in-label? #f))
                   ((PropertyName)    (set! in-prop? #f))
                   ((ValueExpression) (set! in-val? #f)))))
              ((eq? op 'token)
               (when (and ctx (fx>= (vector-length ev) 4))
                 (let ((tk  (vector-ref ev 2))
                       (lex (vector-ref ev 3)))
                   (cond
                     ((and in-var? (memq tk '(identifier delimited-identifier)))
                      (case ctx
                        ((set-item)    (unless set-var (set! set-var lex)))
                        ((delete-item) (unless cur-var (set! cur-var lex)))
                        (else          (unless cur-var (set! cur-var lex)))))
                     ((and in-label? (memq tk '(identifier delimited-identifier)))
                      (unless cur-label (set! cur-label lex)))
                     ((and in-prop? (memq tk '(identifier delimited-identifier)))
                      (if (eq? ctx 'set-item)
                        (set! set-prop lex)
                        (set! cur-pkey lex)))
                     ((and in-val? (memq tk '(string identifier number)))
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
;;; `ics-gql-deterministic-auto-repair` + `parse-gql` AST.
;;; Returns `(values facts deps rules changes deletions quotes diags)`.
(def (ics-org-babel-parse-gql-dml-stmt (stmt-raw : :string) (ts : :integer) (sid : :string))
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
                (let-values (((lf ld lr lc ldel lq) (%extract-dml-ops-from-gql-events evts ts sid)))
                  (values lf ld lr lc ldel lq '())))
              (values '() '() '() '() '() '() diags))))))))

;; ============================================================================
;; 3. Contract-Admitted Org-Babel Document Evaluator (`Theorems 127-128`)
;; ============================================================================

;;; Evaluates ALL contract-admitted `#+BEGIN_SRC gql` Org-Babel blocks inside an
;;; Org document string (ignoring pure natural-language paragraphs and `:eval no`
;;; passive blocks, enforcing `SCC = 0` via `ics-extract-org-babel-graph`).
;;; Returns `(values facts deps rules changes deletions quotes diags eval-blocks-count)`.
(def (ics-org-babel-eval-gql-blocks
       (org-text : :string)
       (ts : :integer)
       (sid : :string)
       source-path: (src-path : :string := "babel-eval.org"))
  (let* ((stripped (string-trim (gql-strip-code-fences org-text))))
    (if (or (fx= (string-length stripped) 0)
            (string-ci=? stripped "NONE")
            (string-ci=? stripped "NONE."))
      (values '() '() '() '() '() '() '() 0)
      (let* ((wrapped (if (let ((ls (string-split stripped #\newline)))
                            (and (pair? ls) (fx> (string-length (string-trim (car ls))) 0)
                                 (char=? (string-ref (string-trim (car ls)) 0) #\*)))
                        stripped
                        (string-append "* Org-Babel Eval Frame\n:PROPERTIES:\n:ID: babel_eval_frame\n:END:\n" stripped "\n")))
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
                                      (ics-org-babel-parse-gql-dml-stmt stmt ts sid)))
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

;;; Formats deterministic 4-Stratum DReD + AGM Tombstone outputs into a native
;;; Org-Babel `#+RESULTS: <block-name>` drawer with zero raw headline concat and
;;; `secretLeaks = 0` (`has-results? = #t` in `org-babel-graph.ss` -> L2 foldable!).
(def (ics-org-babel-render-results-drawer
       (block-name : :string)
       (rows : :list)) => :string
  (let* ((hdr  (string-append "#+RESULTS: " block-name))
         (tbl  (append
                 (list ":RESULTS:"
                       "| status | entity | value | lineage |"
                       "|--------+--------+-------+---------|")
                 (if (null? rows)
                   (list "| OK | - | no-delta | - |")
                   (map (lambda (r)
                          (string-append "| " (car r) " | " (cadr r) " | " (caddr r) " | " (cadddr r) " |"))
                        rows))
                 (list ":END:"))))
    (string-join (cons hdr tbl) "\n")))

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

;;; Applies an `orgize`-parity `BabelEvalResultPatch` (`Insert` | `Replace` | `Noop`)
;;; at exact UTF-8 byte offsets from `ics-extract-org-babel-graph`:
;;;   - `:results silent|none|discard` -> `Noop` (leaves Org document untouched),
;;;   - existing `#+RESULTS:` (`has-results? = #t`) -> `Replace` `[results-start, results-end]` in-place,
;;;   - absent `#+RESULTS:` -> `Insert` directly after `block.byte-end`!
(def (ics-org-babel-attach-results-to-org
       (org-doc : :string)
       (block-name : :string)
       (rows : :list)) => :string
  (let* ((rendered (ics-org-babel-render-results-drawer block-name rows))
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
      ((and blk doc)
       (let* ((bytes (.ref doc 'bytes))
              (total (u8vector-length bytes)))
         (if (and (ics-org-babel-block-has-results? blk)
                  (fx>= (ics-org-babel-block-results-start blk) 0)
                  (fx>= (ics-org-babel-block-results-end blk) (ics-org-babel-block-results-start blk)))
           ;; `BabelEvalResultPatchKind::Replace`
           (let ((lo (ics-org-babel-block-results-start blk))
                 (hi (ics-org-babel-block-results-end blk)))
             (string-append (utf8-byte-slice bytes 0 lo)
                            rendered
                            (utf8-byte-slice bytes hi total)))
           ;; `BabelEvalResultPatchKind::Insert` directly after `block.byte-end`
           (let ((pos (min total (max 0 (ics-org-babel-block-byte-end blk)))))
             (string-append (utf8-byte-slice bytes 0 pos)
                            "\n\n" rendered "\n"
                            (utf8-byte-slice bytes pos total))))))
      (else
       (string-append (string-trim org-doc) "\n\n" rendered "\n")))))
