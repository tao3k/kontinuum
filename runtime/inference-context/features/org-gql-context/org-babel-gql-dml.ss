;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-babel-gql-dml
;;;
;;; Pure ISO/IEC 39075:2024 GQL Lexical Statement Splitter & Open-Ontology DML
;;; CST/AST Walker (`INSERT` / `SET` / `DELETE`) factored cleanly from
;;; `org-babel-gql-eval.ss`.

(import (only-in :std/string/misc string-trim)
        (only-in :gerbil-parser/languages/gql/parser parse-gql)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-gql-org-translator
                 gql-str-prefix-ci?)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multilingual-structural-atoms
                 epistemic-normalize-multilingual-key)
        (only-in "./gql-ast-contract-validator.ss"
                 ics-gql-deterministic-auto-repair ics-gql-ast-parse-diagnostics)
        "./open-ontology-gql-contract.ss")

(export
  %norm-id
  ics-org-babel-block-eval-admitted?
  ics-org-babel-split-gql-statements
  ics-org-babel-parse-gql-dml-stmt)

(declare (block) (standard-bindings) (extended-bindings))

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
        (last-mid    #f)
        (last-mval   "")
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
      (when (pair? props)
        (let-values (((eid val _q) (ics-ontology-resolve-node-props ont props)))
          (let* ((canon-from-val (%resolve-val->canonical-key val value->key-ht))
                 (resolved-id (cond ((string? canon-from-val) canon-from-val)
                                    ((string? eid) (%norm-id eid))
                                    ((string? val) (%norm-id val))
                                    (else #f))))
            (when (string? val)
              (set! last-mval (string-trim val))
              (when (string? vname) (hash-put! var->val vname (string-trim val))))
            (when (string? resolved-id)
              (set! last-mid resolved-id)
              (when (string? vname) (hash-put! var->id vname resolved-id)))))))
    (def (record-node-fact! lbl props standalone?)
      (let ((nrole (ics-ontology-resolve-node-role ont lbl)))
        (let-values (((eid val qtxt) (ics-ontology-resolve-node-props ont props)))
          (let ((eff-val (or val (and standalone? (not (eq? nrole 'quote)) "active"))))
            (cond
              ((and (eq? nrole 'quote) (string? eid) (string? (or qtxt val)))
               (let ((t (string-trim (or qtxt val)))
                     (k (%norm-id eid)))
                 (when (and (fx>= (string-length k) 2) (fx>= (string-length t) 4))
                   (set! quotes (cons (list k t ts sid) quotes)))))
              ((and (string? eid) (string? eff-val))
               (let ((k (%norm-id eid)) (v (string-trim eff-val)))
                 (when (and (fx>= (string-length k) 2) (fx>= (string-length v) 1))
                   (set! facts (cons (list k v ts sid) facts))))))))))
    (def (flush-insert-path!)
      (let* ((items (reverse path-items))
             (solo? (and (pair? items) (null? (cdr items)))))
        ;; 1. Standalone node `INSERT (:AnyLabel { ... })`
        (for-each
          (lambda (it)
            (when (eq? (car it) 'node)
              (record-node-fact! (caddr it) (cadddr it) solo?)))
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
                      (let ((eid (or (and (string? set-var) (hash-ref var->id set-var #f)) last-mid)))
                        (when (and (string? eid) (string? set-val)
                                   (fx>= (string-length eid) 2)
                                   (fx>= (string-length (string-trim set-val)) 1))
                          (let ((nv (string-trim set-val)))
                            (set! chgs  (cons (list eid nv "" ts sid) chgs))
                            (set! facts (cons (list eid nv ts sid) facts)))))
                      (set! ctx #f)))
                   ((DeleteItem)
                    (when (eq? ctx 'delete-item)
                      (let ((eid (or (and (string? cur-var) (hash-ref var->id cur-var #f)) last-mid))
                            (dv  (or (and (string? cur-var) (hash-ref var->val cur-var #f)) last-mval)))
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
