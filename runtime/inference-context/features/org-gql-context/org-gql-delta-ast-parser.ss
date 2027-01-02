;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-gql-delta-ast-parser
;;;
;;; Native Org-Elements + ISO/IEC 39075:2024 GQL AST Epistemic Delta Parser:
;;;   - ZERO natural-language phrase hardcoding, ZERO domain dictionaries,
;;;     ZERO raw `display` Org concatenation, ZERO regex, ZERO `eval`!
;;;   - Repairs model-emitted Org fragments via `agentic-ai-lab` `ast-auto-repair`.
;;;   - Scans Org headlines (`ACTIVE`, `UPDATED`, `RETRACTED`, `HYPOTHESIS`,
;;;     `#A..#D`, `:tags:`, `:PROPERTIES:`, `#+BEGIN_SRC gql`) strictly through
;;;     Orgize's native single-pass AST scanner (`org-scan-projection-document`).
;;;   - Parses `#+BEGIN_SRC gql` `INSERT` statements strictly through
;;;     `ics-gql-deterministic-auto-repair` + `:gerbil-parser/languages/gql/parser`
;;;     (`parse-gql`, OpenGQL 1.9.0 ISO/IEC 39075:2024 CST/AST events).
;;;   - Enforces the pure algebraic AGM Conditional Modal Consistency Guard.

(import (only-in :clan/poo/object .def .ref)
        (only-in :std/list/list filter)
        (only-in :std/string/misc string-trim)
        (only-in :std/encoding/json read-json JSONReadOptions)
        (only-in :gerbil-parser/languages/gql/parser parse-gql)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/funs-org-repair
                 agentic-ai-lab-ai-agentic-context-ast-auto-repair)
        (only-in :tao3k/agentic-ai-lab/modules/query/semantic/org-native-projection-scan
                 org-scan-projection-document)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-gql-org-translator
                 gql-strip-code-fences
                 gql-str-prefix-ci?)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multilingual-structural-atoms
                 epistemic-cjk-punct-char?
                 epistemic-normalize-multilingual-key)
        (only-in "./gql-ast-contract-validator.ss"
                 ics-gql-deterministic-auto-repair
                 ics-gql-ast-parse-diagnostics)
        "./org-babel-gql-eval.ss")

(export
  OrgGqlDeltaAstParser.
  ics-org-gql-parse-insert-edges
  ics-org-gql-parse-delta-document
  ics-org-gql-parse-legacy-json
  ics-org-gql-json-violates-schema?)

(declare (block) (standard-bindings) (extended-bindings))

(.def OrgGqlDeltaAstParser.
  feature-name:                'org-elements-and-iso-gql-ast-delta-parser
  uses-orgize-native-events?:  #t
  uses-gerbil-parser-gql-iso?: #t
  uses-org-ast-auto-repair?:   #t
  zero-nl-phrase-hardcoding?:  #t
  zero-display-org-concat?:    #t
  zero-regex?:                 #t
  zero-eval?:                  #t)

;; ============================================================================
;; 1. Pure Structural Key / String / Bare-URL Helpers (ZERO NL Hardcoding!)
;; ============================================================================

(def (%trim-key-punct (s : :string)) => :string
  (let* ((t (string-trim s)) (n (string-length t)))
    (let lp ((a 0) (b n))
      (cond ((fx>= a b) "")
            ((or (memv (string-ref t a) '(#\" #\' #\. #\, #\; #\: #\- #\space))
                 (epistemic-cjk-punct-char? (string-ref t a)))
             (lp (fx+ a 1) b))
            ((or (memv (string-ref t (fx- b 1)) '(#\" #\' #\. #\, #\; #\: #\! #\? #\space))
                 (epistemic-cjk-punct-char? (string-ref t (fx- b 1))))
             (lp a (fx- b 1)))
            (else (substring t a b))))))

(def (%norm-key (s : :string)) => :string
  (epistemic-normalize-multilingual-key s))

(def (%strip-outer-quotes (s : :string)) => :string
  (let* ((t (string-trim s)) (n (string-length t)))
    (if (and (fx>= n 2)
             (or (and (char=? (string-ref t 0) #\") (char=? (string-ref t (fx- n 1)) #\"))
                 (and (char=? (string-ref t 0) #\') (char=? (string-ref t (fx- n 1)) #\'))))
      (substring t 1 (fx- n 1))
      t)))

;;; Strips an accidental structural `ID='...'` or `VALUE='...'` wrapper emitted
;;; on a single-line headline body so bare values are stored cleanly (0 NL hardcoding).
(def (%strip-structural-kv-wrapper (s : :string)) => :string
  (let ((t (string-trim s)))
    (cond
      ((gql-str-prefix-ci? t "ID=")    (%strip-outer-quotes (substring t 3 (string-length t))))
      ((gql-str-prefix-ci? t "VALUE=") (%strip-outer-quotes (substring t 6 (string-length t))))
      ((gql-str-prefix-ci? t "VALUE:") (%strip-outer-quotes (substring t 6 (string-length t))))
      (else t))))

(def (%resolve-vht-key (vht : :t) (raw : :string)) => :string
  (let ((k (%norm-key raw)))
    (if (hash-table? vht) (hash-ref vht k k) k)))

(def (%unquote-gql-literal (raw : :string)) => :string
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

;;; Losslessly protects bare `http(s)://...` URLs from Orgize's bare-URL lexer bug
;;; by wrapping them as `[[url]]`, then unwraps plain `[[url]]` back to `url` on read.
(def (%promote-bare-urls-for-orgize (s : :string)) => :string
  (let ((n (string-length s)) (os (open-output-string)))
    (let lp ((i 0))
      (cond
        ((fx>= i n) (get-output-string os))
        ((and (or (and (fx<= (fx+ i 8) n) (string=? (substring s i (fx+ i 8)) "https://"))
                  (and (fx<= (fx+ i 7) n) (string=? (substring s i (fx+ i 7)) "http://")))
              (not (and (fx> i 0) (char=? (string-ref s (fx- i 1)) #\[))))
         (let scan ((j i))
           (if (and (fx< j n)
                    (let ((c (string-ref s j)))
                      (not (or (char-whitespace? c)
                               (memv c '(#\] #\[ #\) #\( #\" #\' #\< #\>))))))
             (scan (fx+ j 1))
             (begin
               (display "[[" os)
               (display (substring s i j) os)
               (display "]]" os)
               (lp j)))))
        (else
         (write-char (string-ref s i) os)
         (lp (fx+ i 1)))))))

(def (%unwrap-plain-org-links (s : :string)) => :string
  (let ((n (string-length s)) (os (open-output-string)))
    (let lp ((i 0))
      (cond
        ((fx>= i n) (get-output-string os))
        ((and (fx<= (fx+ i 10) n)
              (or (string=? (substring s i (fx+ i 10)) "[[https://")
                  (string=? (substring s i (fx+ i 9)) "[[http://")))
         (let scan ((j (fx+ i 2)))
           (cond
             ((fx>= (fx+ j 1) n)
              (write-char (string-ref s i) os)
              (lp (fx+ i 1)))
             ((and (char=? (string-ref s j) #\]) (char=? (string-ref s (fx+ j 1)) #\[))
              (write-char (string-ref s i) os)
              (lp (fx+ i 1)))
             ((and (char=? (string-ref s j) #\]) (char=? (string-ref s (fx+ j 1)) #\]))
              (display (substring s (fx+ i 2) j) os)
              (lp (fx+ j 2)))
             (else (scan (fx+ j 1))))))
        (else
         (write-char (string-ref s i) os)
         (lp (fx+ i 1)))))))

(def (%find-substr (s : :string) (pat : :string))
  (let ((n (string-length s)) (m (string-length pat)))
    (if (or (fx= m 0) (fx> m n))
      #f
      (let lp ((i 0))
        (cond ((fx> (fx+ i m) n) #f)
              ((string=? (substring s i (fx+ i m)) pat) i)
              (else (lp (fx+ i 1))))))))

;; ============================================================================
;; 2. ISO/IEC 39075:2024 `parse-gql` AST Event Walker for `INSERT` Edges
;; ============================================================================

(def (%prop-alist-lookup (props : :list) (keys : :list))
  (let lp ((ks keys))
    (if (null? ks)
      #f
      (let ((hit (let scan ((ps props))
                   (cond ((null? ps) #f)
                         ((string-ci=? (car (car ps)) (car ks)) (cdr (car ps)))
                         (else (scan (cdr ps)))))))
        (if (and (string? hit) (fx> (string-length hit) 0)) hit (lp (cdr ks)))))))

;;; Walks `parse-gql` CST/AST `events` over `InsertPathPattern` nodes to extract
;;; `(list src-id rel-label new-value-opt dst-id)` tuples directly from the
;;; OpenGQL 1.9.0 ISO/IEC 39075:2024 AST.
(def (%extract-insert-edges-from-gql-events (events : :list)) => :list
  (let ((out '())
        (in-path? #f)
        (elem-kind #f)        ;; 'node | 'edge | #f
        (edge-dir 'right)     ;; 'right | 'left
        (edge-label #f)
        (cur-var #f)
        (cur-props '())
        (in-var? #f)
        (in-label? #f)
        (in-prop-name? #f)
        (in-val-expr? #f)
        (cur-prop-key #f)
        (path-items '()))     ;; chronological list of `(list 'node var props)` / `(list 'edge dir label props)`
    (def (flush-path!)
      (let ((items (reverse path-items)))
        (let lp ((xs items))
          (when (and (pair? xs) (pair? (cdr xs)) (pair? (cddr xs)))
            (let ((a (car xs)) (e (cadr xs)) (b (caddr xs)))
              (when (and (eq? (car a) 'node) (eq? (car e) 'edge) (eq? (car b) 'node))
                (let* ((dir   (cadr e))
                       (lbl   (or (caddr e) "DEPENDS_ON"))
                       (eprop (cadddr e))
                       (snode (if (eq? dir 'left) b a))
                       (dnode (if (eq? dir 'left) a b))
                       (sprop (caddr snode))
                       (dprop (caddr dnode))
                       (sid   (or (%prop-alist-lookup sprop '("id" "entity" "name" "slot"))
                                  (and (pair? sprop) (cdr (car sprop)))
                                  (cadr snode)))
                       (did   (or (%prop-alist-lookup dprop '("id" "entity" "name" "slot"))
                                  (and (pair? dprop) (cdr (car dprop)))
                                  (cadr dnode)))
                       (nval  (%prop-alist-lookup eprop '("on_change" "new_value" "on_change_value" "value" "replacement" "target_value" "then"))))
                  (when (and (string? sid) (string? did))
                    (set! out (cons (list sid lbl nval did) out)))))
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
                   ((InsertPathPattern) (set! in-path? #t) (set! path-items '()))
                   ((InsertNodePattern) (when in-path? (set! elem-kind 'node) (set! cur-var #f) (set! cur-props '())))
                   ((InsertEdgePattern)
                    (when in-path?
                      (set! elem-kind 'edge) (set! edge-dir 'right)
                      (set! edge-label #f) (set! cur-var #f) (set! cur-props '())))
                   ((InsertEdgePointingLeft) (when (eq? elem-kind 'edge) (set! edge-dir 'left)))
                   ((InsertEdgePointingRight) (when (eq? elem-kind 'edge) (set! edge-dir 'right)))
                   ((BindingVariable) (when (eq? elem-kind 'node) (set! in-var? #t)))
                   ((LabelName) (when elem-kind (set! in-label? #t)))
                   ((PropertyName) (when elem-kind (set! in-prop-name? #t) (set! cur-prop-key #f)))
                   ((ValueExpression) (when (and elem-kind cur-prop-key) (set! in-val-expr? #t))))))
              ((eq? op 'finish-node)
               (let ((nm (vector-ref ev 2)))
                 (case nm
                   ((InsertPathPattern) (flush-path!) (set! in-path? #f))
                   ((InsertNodePattern)
                    (when (eq? elem-kind 'node)
                      (set! path-items (cons (list 'node cur-var (reverse cur-props)) path-items))
                      (set! elem-kind #f) (set! cur-var #f) (set! cur-props '())))
                   ((InsertEdgePattern)
                    (when (eq? elem-kind 'edge)
                      (set! path-items (cons (list 'edge edge-dir edge-label (reverse cur-props)) path-items))
                      (set! elem-kind #f) (set! cur-props '())))
                   ((BindingVariable) (set! in-var? #f))
                   ((LabelName) (set! in-label? #f))
                   ((PropertyName) (set! in-prop-name? #f))
                   ((ValueExpression) (set! in-val-expr? #f) (set! cur-prop-key #f)))))
              ((eq? op 'token)
               (when (and elem-kind (fx>= (vector-length ev) 4))
                 (let ((tk  (vector-ref ev 2))
                       (lex (vector-ref ev 3)))
                   (cond
                     ((and in-var? (eq? elem-kind 'node) (not cur-var)
                           (memq tk '(identifier delimited-identifier)))
                      (set! cur-var lex))
                     ((and in-label? (eq? elem-kind 'edge) (not edge-label)
                           (memq tk '(identifier delimited-identifier)))
                      (set! edge-label lex))
                     ((and in-prop-name? (memq tk '(identifier delimited-identifier)))
                      (set! cur-prop-key lex))
                     ((and in-val-expr? cur-prop-key (memq tk '(string identifier number)))
                      (set! cur-props (cons (cons cur-prop-key (%unquote-gql-literal lex)) cur-props))
                      (set! cur-prop-key #f))))))))))
      events)
    (reverse out)))

;;; Validates & extracts ISO GQL `INSERT` edges from a single statement via
;;; `ics-gql-deterministic-auto-repair` + `:gerbil-parser` `parse-gql`.
;;; Automatically supplies the `INSERT ` keyword when a bare path pattern `(...)->(...)`
;;; is emitted inside a `#+BEGIN_SRC gql` relations slot.
;;; Returns `(values edges diagnostics)`.
(def (ics-org-gql-parse-insert-edges (stmt-raw : :string))
  (let ((s0 (string-trim stmt-raw)))
    (if (or (fx= (string-length s0) 0)
            (gql-str-prefix-ci? s0 "--")
            (gql-str-prefix-ci? s0 "//"))
      (values '() '())
      (let ((s1 (if (char=? (string-ref s0 0) #\()
                  (string-append "INSERT " s0)
                  s0)))
        (let-values (((repaired _notes) (ics-gql-deterministic-auto-repair s1)))
          (let* ((art   (parse-gql repaired))
                 (st    (let ((p (assq 'status art))) (and p (cdr p))))
                 (diags (ics-gql-ast-parse-diagnostics repaired art)))
            (if (and (eq? st 'accepted) (null? diags))
              (let ((evts (let ((p (assq 'events art))) (if p (cdr p) '()))))
                (values (%extract-insert-edges-from-gql-events evts) '()))
              (values '() diags))))))))

;; ============================================================================
;; 3. Native Org-Elements + ISO GQL AST Document Delta Extractor
;; ============================================================================

(def (%slice-headline-clean-body (bytes : :u8vector) (start : :fixnum) (end : :fixnum)) => :string
  (let* ((lo    (max 0 (min start (u8vector-length bytes))))
         (hi    (max lo (min end (u8vector-length bytes))))
         (raw   (utf8->string (subu8vector bytes lo hi)))
         (lines (string-split raw #\newline)))
    (if (null? lines)
      ""
      (let lp ((ls (cdr lines)) (in-drawer? #f) (in-src? #f) (acc '()))
        (if (null? ls)
          (string-trim (%unwrap-plain-org-links (string-join (reverse acc) "\n")))
          (let* ((ln  (car ls))
                 (tr  (string-trim ln)))
            (cond
              (in-src?
               (if (gql-str-prefix-ci? tr "#+END_SRC")
                 (lp (cdr ls) in-drawer? #f acc)
                 (lp (cdr ls) in-drawer? #t acc)))
              (in-drawer?
               (if (string-ci=? tr ":END:")
                 (lp (cdr ls) #f in-src? acc)
                 (lp (cdr ls) #t in-src? acc)))
              ((or (fx= (string-length tr) 0)
                   (gql-str-prefix-ci? tr "#+NAME:")
                   (gql-str-prefix-ci? tr "#+CAPTION:")
                   (gql-str-prefix-ci? tr "SCHEDULED:")
                   (gql-str-prefix-ci? tr "DEADLINE:")
                   (gql-str-prefix-ci? tr "CLOSED:"))
               (lp (cdr ls) #f #f acc))
              ((gql-str-prefix-ci? tr "#+BEGIN_SRC")
               (lp (cdr ls) #f #t acc))
              ((and (fx>= (string-length tr) 3)
                    (char=? (string-ref tr 0) #\:)
                    (char=? (string-ref tr (fx- (string-length tr) 1)) #\:))
               (lp (cdr ls) #t #f acc))
              ((char=? (string-ref tr 0) #\*)
               ;; Nested sub-headline is emitted as its own entry in `headlines`.
               (lp '() #f #f acc))
              (else
               (lp (cdr ls) #f #f (cons tr acc))))))))))

(def (%has-tag-ci? (tags : :list) (target : :string)) => :boolean
  (let lp ((ts tags))
    (and (pair? ts)
         (or (string-ci=? (car ts) target) (lp (cdr ts))))))

(def (%prop-ci-ref (props : :list) (key : :string))
  (let lp ((ps props))
    (cond ((null? ps) #f)
          ((string-ci=? (car (car ps)) key) (string-trim (cdr (car ps))))
          (else (lp (cdr ps))))))

;;; Delegates ISO GQL statement splitting to general-purpose `org-babel-gql-eval.ss`.
(def (%split-gql-statements (body : :string)) => :list
  (ics-org-babel-split-gql-statements body))

;;; Pure structural inline headline splitter (`Attribute: Value` with ASCII `:` or
;;; full-width colon U+FF1A, or `Attribute = Value`) used ONLY when a headline's body and `:VALUE:` property
;;; are both empty. Zero natural-language hardcoding!
(def (%split-inline-headline-kv (title : :string))
  (let ((n (string-length title)))
    (let lp ((i 1))
      (if (fx>= i (fx- n 1))
        (values title "")
        (let* ((c  (string-ref title i))
               (cp (char->integer c)))
          (cond
            ((or (fx= cp #xFF1A) ;; full-width CJK colon `：`
                 (and (char=? c #\:)
                      (or (char=? (string-ref title (fx+ i 1)) #\space)
                          (fx>= (char->integer (string-ref title (fx+ i 1))) 128)))
                 (and (char=? c #\=)
                      (char=? (string-ref title (fx- i 1)) #\space)
                      (char=? (string-ref title (fx+ i 1)) #\space)))
             (let ((lhs (string-trim (substring title 0 i)))
                   (rhs (string-trim (substring title (fx+ i 1) n))))
               (if (and (fx>= (string-length lhs) 2) (fx>= (string-length rhs) 1))
                 (values lhs rhs)
                 (lp (fx+ i 1)))))
            (else (lp (fx+ i 1)))))))))

;;; Unwraps an accidental outer `#+BEGIN_SRC org ... #+END_SRC` fence emitted by a model
;;; while preserving inner `#+BEGIN_SRC gql ... #+END_SRC` blocks untouched.
(def (%unwrap-outer-org-src-fence (s : :string)) => :string
  (let ((lines (string-split s #\newline)))
    (if (and (pair? lines)
             (gql-str-prefix-ci? (string-trim (car lines)) "#+BEGIN_SRC org"))
      (let lp ((ls (cdr lines)) (in-inner-src? #f) (acc '()))
        (if (null? ls)
          (string-join (reverse acc) "\n")
          (let* ((ln (car ls)) (tr (string-trim ln)))
            (cond
              ((gql-str-prefix-ci? tr "#+BEGIN_SRC")
               (lp (cdr ls) #t (cons ln acc)))
              ((gql-str-prefix-ci? tr "#+END_SRC")
               (if in-inner-src?
                 (lp (cdr ls) #f (cons ln acc))
                 ;; Skip the matching outer `#+END_SRC` of the `org` fence!
                 (lp (cdr ls) #f acc)))
              (else
               (lp (cdr ls) in-inner-src? (cons ln acc)))))))
      s)))

(def (%apply-agm-modal-guard facts deps rules chgs dels quotes diags)
  (let ((chg-ents (let ((h (make-hash-table)))
                    (for-each (lambda (c) (hash-put! h (car c) #t)) chgs) h))
        (hyp-ht   (make-hash-table))
        (hyp-vals (make-hash-table)))
    (for-each
      (lambda (r)
        (unless (hash-key? chg-ents (car r))
          (let ((vl (string-downcase (caddr r))))
            (hash-put! hyp-ht (cons (cadr r) vl) #t)
            (hash-put! hyp-vals vl #t))))
      rules)
    (let ((clean-facts (filter (lambda (f)
                                 (let ((vl (string-downcase (cadr f))))
                                   (not (or (hash-key? hyp-ht (cons (car f) vl))
                                            (hash-key? hyp-vals vl)))))
                               facts))
          (clean-chgs  (filter (lambda (c)
                                 (let ((vl (string-downcase (cadr c))))
                                   (not (or (hash-key? hyp-ht (cons (car c) vl))
                                            (hash-key? hyp-vals vl)))))
                               chgs)))
      (values clean-facts deps rules clean-chgs dels quotes diags))))

;;; Parses a model-authored Org-Babel `#+BEGIN_SRC gql :eval yes` document
;;; (`Theorems 127-128`) strictly via `ics-org-babel-eval-gql-blocks` (`parse-gql`
;;; ISO/IEC 39075:2024 DML AST + `SCC = 0` DAG + `:eval` header contract).
;;; Natural-language paragraphs outside Babel blocks are pure prose context and
;;; NEVER mutate state (`Theorem 127a`). Legacy explicit Org TODO headlines
;;; (`ACTIVE`/`UPDATED`/`RETRACTED`) remain supported only when no Babel DML
;;; block carries entity mutations.
(def (ics-org-gql-parse-delta-document
       (raw-text : :string)
       (vht : :t)
       (ts : :integer)
       (sid : :string))
  (let* ((stripped (string-trim (%unwrap-outer-org-src-fence (string-trim (gql-strip-code-fences raw-text))))))
    (if (or (fx= (string-length stripped) 0)
            (string-ci=? stripped "NONE")
            (string-ci=? stripped "NONE.")
            (string=? stripped "{}"))
      (values '() '() '() '() '() '() '())
      (let-values (((bf bd br bc bdel bq bdiags n-babel)
                    (ics-org-babel-eval-gql-blocks stripped ts sid)))
        (let ((babel-has-dml? (or (pair? bf) (pair? bc) (pair? bdel) (pair? bq))))
          (if (and (fx> n-babel 0) babel-has-dml?)
            (%apply-agm-modal-guard bf bd br bc bdel bq bdiags)
            (let* ((with-todo (string-append
                                "#+TODO: ACTIVE UPDATED HYPOTHESIS SCHEDULED_FACT | SUPERSEDED RETRACTED UNCERTAIN\n"
                                (%promote-bare-urls-for-orgize stripped)
                                "\n"))
                   (repaired  (with-catch
                                (lambda (_e) with-todo)
                                (lambda ()
                                  (let ((r (agentic-ai-lab-ai-agentic-context-ast-auto-repair with-todo)))
                                    (if (and r (string? (.ref r 'repairedOrg)))
                                      (.ref r 'repairedOrg)
                                      with-todo)))))
                   (doc       (with-catch
                                (lambda (_e) #f)
                                (lambda ()
                                  (org-scan-projection-document
                                    repaired
                                    '("ACTIVE" "UPDATED" "HYPOTHESIS" "SCHEDULED_FACT")
                                    '("SUPERSEDED" "RETRACTED" "UNCERTAIN"))))))
              (if (not doc)
                (%apply-agm-modal-guard bf bd br bc bdel bq bdiags)
                (let* ((bytes     (.ref doc 'bytes))
                       (headlines (.ref doc 'headlines))
                       (seen-fact (make-hash-table))
                       (seen-chg  (make-hash-table))
                       (seen-del  (make-hash-table))
                       (facts (reverse bf)) (deps (reverse bd)) (rules (reverse br))
                       (chgs (reverse bc)) (dels (reverse bdel)) (quotes (reverse bq)) (diags bdiags))
                  (for-each
                    (lambda (hl)
                      (let* ((todo  (.ref hl 'todo-keyword))
                             (title (or (.ref hl 'title) ""))
                             (tags  (or (.ref hl 'tags) '()))
                             (props (or (.ref hl 'properties) '()))
                             (body  (%slice-headline-clean-body bytes (.ref hl 'start) (.ref hl 'end)))
                             (pv    (%prop-ci-ref props "VALUE"))
                             (raw-v (if (and (string? pv) (fx> (string-length pv) 0)) pv body)))
                        ;; Plain natural-language headlines/paragraphs NEVER mutate state (`Theorem 127a`)!
                        (when (or (string? todo) (%has-tag-ci? tags "@sediment") (%has-tag-ci? tags "@tombstone") (%has-tag-ci? tags "verbatim"))
                          (let-values (((eff-title eff-val)
                                        (if (fx= (string-length raw-v) 0)
                                          (%split-inline-headline-kv title)
                                          (values title raw-v))))
                            (let ((ent (%norm-key eff-title))
                                  (val (%strip-structural-kv-wrapper eff-val)))
                              (when (fx>= (string-length ent) 2)
                                (cond
                                  ((or (and (string? todo) (string-ci=? todo "RETRACTED"))
                                       (%has-tag-ci? tags "@tombstone")
                                       (%has-tag-ci? tags "tombstone"))
                                   (unless (hash-key? seen-del ent)
                                     (hash-put! seen-del ent #t)
                                     (set! dels (cons (list ent (%trim-key-punct val) ts sid) dels))))
                                  ((or (and (string? todo) (string-ci=? todo "HYPOTHESIS"))
                                       (%has-tag-ci? tags "hypothesis"))
                                   (for-each
                                     (lambda (stmt)
                                       (when (or (gql-str-prefix-ci? stmt "INSERT ")
                                                 (and (fx> (string-length stmt) 0) (char=? (string-ref stmt 0) #\()))
                                         (let-values (((_lf ld lr _lc _ldel _lq ds)
                                                       (ics-org-babel-parse-gql-dml-stmt stmt ts sid)))
                                           (for-each (lambda (d) (set! deps (cons d deps))) ld)
                                           (for-each (lambda (r) (set! rules (cons r rules))) lr)
                                           (when (pair? ds) (set! diags (append diags ds))))))
                                     (%split-gql-statements body)))
                                  ((or (and (string? todo)
                                            (or (string-ci=? todo "UPDATED") (string-ci=? todo "SUPERSEDED")))
                                       (%has-tag-ci? tags "updated")
                                       (%has-tag-ci? tags "change"))
                                   (unless (hash-key? seen-chg ent)
                                     (let ((arr (%find-substr val " -> ")))
                                       (let-values (((ov nv)
                                                     (if (fixnum? arr)
                                                       (values (%trim-key-punct (substring val 0 arr))
                                                               (%trim-key-punct (substring val (fx+ arr 4) (string-length val))))
                                                       (values (or (%prop-ci-ref props "OLD_VALUE") "")
                                                               (%trim-key-punct val)))))
                                         (when (fx>= (string-length nv) 1)
                                           (hash-put! seen-chg ent #t)
                                           (set! chgs (cons (list ent nv ov ts sid) chgs))
                                           (set! facts (cons (list ent nv ts sid) facts)))))))
                                  ((%has-tag-ci? tags "verbatim")
                                   (let ((q (%strip-outer-quotes val)))
                                     (when (fx>= (string-length q) 8)
                                       (set! quotes (cons (list ent q ts sid) quotes)))))
                                  ((or (and (string? todo)
                                            (or (string-ci=? todo "ACTIVE") (string-ci=? todo "SCHEDULED_FACT")))
                                       (%has-tag-ci? tags "@sediment"))
                                   (when (and (fx>= (string-length val) 1)
                                              (not (hash-key? seen-fact ent)))
                                     (hash-put! seen-fact ent #t)
                                     (set! facts (cons (list ent val ts sid) facts)))))))))))
                    headlines)
                  ;; Recover bare ISO GQL DML statements when no Babel fence or legacy TODO existed
                  (when (and (fx= n-babel 0) (null? facts) (null? deps) (null? rules) (null? chgs) (null? dels))
                    (for-each
                      (lambda (stmt)
                        (when (or (gql-str-prefix-ci? stmt "INSERT ") (gql-str-prefix-ci? stmt "MATCH "))
                          (let-values (((lf ld lr lc ldel lq ds)
                                        (ics-org-babel-parse-gql-dml-stmt stmt ts sid)))
                            (for-each (lambda (x) (set! facts  (cons x facts)))  lf)
                            (for-each (lambda (x) (set! deps   (cons x deps)))   ld)
                            (for-each (lambda (x) (set! rules  (cons x rules)))  lr)
                            (for-each (lambda (x) (set! chgs   (cons x chgs)))   lc)
                            (for-each (lambda (x) (set! dels   (cons x dels)))   ldel)
                            (for-each (lambda (x) (set! quotes (cons x quotes))) lq)
                            (when (pair? ds) (set! diags (append diags ds))))))
                      (%split-gql-statements stripped)))
                  (%apply-agm-modal-guard
                    (reverse facts) (reverse deps) (reverse rules)
                    (reverse chgs) (reverse dels) (reverse quotes) diags))))))))))

;; ============================================================================
;; 4. Backwards-Compatible Legacy JSON Delta Adapter
;; ============================================================================

(def (%str-or-empty x) (if (string? x) x ""))

(def (%extract-json-obj-substr (raw : :string))
  (let ((n (string-length raw)))
    (let lp1 ((i 0))
      (cond ((fx>= i n) #f)
            ((char=? (string-ref raw i) #\{)
             (let lp2 ((j (fx- n 1)))
               (cond ((fx<= j i) #f)
                     ((char=? (string-ref raw j) #\}) (substring raw i (fx+ j 1)))
                     (else (lp2 (fx- j 1))))))
            (else (lp1 (fx+ i 1)))))))

(def (ics-org-gql-json-violates-schema? (raw : :string)) => :boolean
  (let ((js (%extract-json-obj-substr raw)))
    (if (not (string? js))
      #f
      (with-catch
        (lambda (_e) #t)
        (lambda ()
          (let ((ht (read-json (open-input-string js) (JSONReadOptions object-as-hash: #t))))
            (and (hash-table? ht)
                 (fx> (hash-length ht) 0)
                 (not (or (hash-key? ht "facts") (hash-key? ht "dependencies")
                          (hash-key? ht "rules") (hash-key? ht "changes")
                          (hash-key? ht "deletions") (hash-key? ht "verbatim_quotes"))))))))))

(def (ics-org-gql-parse-legacy-json (raw : :string) (vht : :t) (ts : :integer) (sid : :string))
  (let ((js (%extract-json-obj-substr raw)))
    (if (not (string? js))
      (values '() '() '() '() '() '())
      (with-catch
        (lambda (_e) (values '() '() '() '() '() '()))
        (lambda ()
          (let* ((ht    (read-json (open-input-string js) (JSONReadOptions object-as-hash: #t)))
                 (gl    (lambda (k) (let ((v (and (hash-table? ht) (hash-ref ht k '())))) (if (list? v) v '()))))
                 (gf    (lambda (h k) (%trim-key-punct (%str-or-empty (hash-ref h k "")))))
                 (facts '()) (deps '()) (rules '()) (chgs '()) (dels '()) (quotes '()))
            (for-each (lambda (f) (when (hash-table? f)
                        (let ((e (%norm-key (gf f "entity"))) (v (gf f "value")))
                          (when (and (fx>= (string-length e) 2) (fx>= (string-length v) 1))
                            (set! facts (cons (list e v ts sid) facts)))))) (gl "facts"))
            (for-each (lambda (d) (when (hash-table? d)
                        (let ((s (%resolve-vht-key vht (gf d "source"))) (t (%norm-key (gf d "target"))))
                          (when (and (fx>= (string-length s) 2) (fx>= (string-length t) 2) (not (string=? s t)))
                            (set! deps (cons (cons s t) deps)))))) (gl "dependencies"))
            (for-each (lambda (r) (when (hash-table? r)
                        (let ((s (%resolve-vht-key vht (gf r "source")))
                              (t (%norm-key (gf r "target")))
                              (nv (gf r "new_value")))
                          (when (and (fx>= (string-length s) 2) (fx>= (string-length t) 2)
                                     (fx>= (string-length nv) 1) (not (string=? s t)))
                            (set! deps (cons (cons s t) deps))
                            (set! rules (cons (list s t nv) rules)))))) (gl "rules"))
            (for-each (lambda (c) (when (hash-table? c)
                        (let ((e (%norm-key (gf c "entity"))) (ov (gf c "old_value")) (nv (gf c "new_value")))
                          (when (and (fx>= (string-length e) 2) (fx>= (string-length nv) 1))
                            (set! chgs (cons (list e nv ov ts sid) chgs))
                            (set! facts (cons (list e nv ts sid) facts)))))) (gl "changes"))
            (for-each (lambda (d) (when (hash-table? d)
                        (let ((e (%norm-key (gf d "entity"))) (dv (gf d "deleted_value")))
                          (when (fx>= (string-length e) 2)
                            (set! dels (cons (list e dv ts sid) dels)))))) (gl "deletions"))
            (for-each (lambda (q) (when (hash-table? q)
                        (let ((tp (%norm-key (gf q "topic"))) (qt (%str-or-empty (hash-ref q "quote" ""))))
                          (when (fx>= (string-length qt) 8)
                            (set! quotes (cons (list tp qt ts sid) quotes)))))) (gl "verbatim_quotes"))
            (let ((chg-ents (let ((h (make-hash-table)))
                              (for-each (lambda (c) (hash-put! h (car c) #t)) chgs) h))
                  (hyp-ht   (make-hash-table)))
              (for-each
                (lambda (r)
                  (unless (hash-key? chg-ents (car r))
                    (hash-put! hyp-ht (cons (cadr r) (string-downcase (caddr r))) #t)))
                rules)
              (values (reverse (filter (lambda (f) (not (hash-key? hyp-ht (cons (car f) (string-downcase (cadr f)))))) facts))
                      (reverse deps) (reverse rules)
                      (reverse (filter (lambda (c) (not (hash-key? hyp-ht (cons (car c) (string-downcase (cadr c)))))) chgs))
                      (reverse dels) (reverse quotes)))))))))
