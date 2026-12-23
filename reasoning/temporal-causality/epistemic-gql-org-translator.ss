;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/reasoning/temporal-causality/epistemic-gql-org-translator
;;;
;;; Constitutional Law 9B — Bidirectional Lossless `ISO GQL AST <-> Org-Elements S-Expr`
;;; Translator, Deterministic ISO IEC 39075 Lexer/Parser/Serializer & Twin Adaptive Refinement:
;;;   Lives strictly inside `Reasoning.temporal-causality` (ZERO `runtime/*` imports,
;;;   `GLOBAL_SCC = 0`, ZERO `eval`, ZERO regex, ZERO hardcoded domains).
;;;
;;; Formal Proofs: `FoldedTreeIndexGqlSymbiosisAndUncompressedKvSafety.lean`
;;;   (Theorems `SYM-1a/1b`, `[RED-NEG-FI-3]`) + `IcsFoldedTreeIndexSymbioticKvSpec.lean`.

(import (only-in :clan/poo/object .def)
        (only-in :std/string/misc string-trim)
        "epistemic-mvcc-sexpr-interlock.ss")

(export
  (struct-out iso-gql-hop-spec)
  (struct-out iso-gql-query-ast)
  (struct-out iso-gql-edge-ast)
  IsoGqlOrgTranslator.
  gql-rel->gql-name
  gql-name->rel
  gql-strip-code-fences
  gql-str-prefix-ci?
  epistemic-lateral-edge->iso-gql-edge-ast
  iso-gql-edge-ast->pattern-source
  iso-gql-edge-ast->insert-source
  epistemic-lateral-edge->gql-pattern
  epistemic-lateral-edge->gql-insert
  sexpr->iso-gql-ast
  iso-gql-ast->sexpr
  iso-gql-ast->gql-source
  gql-source->iso-gql-ast
  sexpr->gql-source
  gql-source->sexpr
  symbiotic-adapt-twin-queries)

;; ============================================================================
;; 1. Typed ISO GQL Query AST & Symbiotic Calibration Receipts
;; ============================================================================

(defstruct iso-gql-hop-spec
  ((mode      : :symbol)   ;; 'reach | 'shortest-path
   (direction : :symbol)   ;; 'both | 'outgoing | 'incoming
   (relations : :list)     ;; list of relation symbols
   (max-hops  : :fixnum)
   (seed-ast  : :t)        ;; nested `iso-gql-query-ast` for seed (or src)
   (dst-ast   : :t))       ;; `#f` or destination `iso-gql-query-ast` (for `shortest-path`)
  transparent: #t
  final: #t)

(defstruct iso-gql-query-ast
  ((binding       : :symbol)  ;; e.g. 'n
   (label         : :symbol)  ;; e.g. 'OrgHeadline
   (hop-opt       : :t)       ;; `#f` or `iso-gql-hop-spec`
   (where-expr    : :t)       ;; canonical GQL where AST
   (return-fields : :list))   ;; e.g. '((n . id) (n . title))
  transparent: #t
  final: #t)

;; Typed ISO/IEC 39075:2024 directed property-graph edge AST (for pattern & `INSERT` emission).
(defstruct iso-gql-edge-ast
  ((src-label : :symbol)
   (src-id    : :string)
   (rel       : :symbol)
   (dst-label : :symbol)
   (dst-id    : :string))
  transparent: #t
  final: #t)

;; LLM-proposed graph/Org enrichment (`kind`: 'add-lateral-edge | 'add-tag | 'add-prop | 'add-fact).

;; ============================================================================
;; 2. Relation & Token Helpers (Pure Deterministic Char Ops, ZERO Regex)
;; ============================================================================

(def (gql-rel->gql-name (r : :symbol)) => :string
  (let* ((s (string-upcase (symbol->string r)))
         (n (string-length s))
         (out (make-string n)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n) out)
      (let ((c (string-ref s i)))
        (string-set! out i (if (char=? c #\-) #\_ c))))))

(def (gql-name->rel (raw : :string)) => :symbol
  (let* ((s (string-downcase (string-trim raw)))
         (n (string-length s))
         (out (make-string n)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (let ((c (string-ref s i)))
        (string-set! out i (if (char=? c #\_) #\- c))))
    (let ((sym (string->symbol out)))
      (case sym
        ((contradict contradicts contradicting) 'contradicts)
        ((supersede supersedes superseded-by)   'supersedes)
        ((resolve resolves fixed-by fixes)      'resolves)
        ((rectify rectifies corrects)           'rectifies)
        ((invalidate invalidates)               'invalidates)
        ((mitigate mitigates workaround-for)    'mitigates)
        ((cause causes)                         'causes)
        ((support supports)                     'supports)
        ((depends depends-on depend-on)         'depends-on)
        ((after)                                'after)
        ((babel-var var)                        'babel-var)
        ((babel-noweb noweb)                    'babel-noweb)
        ((babel-call call)                      'babel-call)
        (else sym)))))

(def (%gql-escape-str (s : :string)) => :string
  (let ((os (open-output-string)))
    (write-char #\' os)
    (let ((n (string-length s)))
      (do ((i 0 (fx+ i 1))) ((fx>= i n))
        (let ((c (string-ref s i)))
          (when (char=? c #\') (write-char #\' os))
          (write-char c os))))
    (write-char #\' os)
    (get-output-string os)))

(def (gql-str-prefix-ci? (s : :string) (pfx : :string)) => :boolean
  (let ((sl (string-length s)) (pl (string-length pfx)))
    (and (fx>= sl pl)
         (string-ci=? (substring s 0 pl) pfx))))

(def (gql-strip-code-fences (raw : :string)) => :string
  (let* ((t (string-trim raw))
         (n (string-length t)))
    (if (and (fx>= n 6) (string=? (substring t 0 3) "```"))
      (let ((nl (let lp ((i 3))
                  (cond ((fx>= i n) n)
                        ((char=? (string-ref t i) #\newline) (fx+ i 1))
                        (else (lp (fx+ i 1)))))))
        (let ((body (substring t nl n)))
          (let ((end (let lp ((i (fx- (string-length body) 3)))
                       (cond ((fx< i 0) (string-length body))
                             ((string=? (substring body i (fx+ i 3)) "```") i)
                             (else (lp (fx- i 1)))))))
            (string-trim (substring body 0 end)))))
      t)))

;; ============================================================================
;; 3. Bidirectional Lossless `Org-Elements S-Expr <-> ISO GQL AST` (`SYM-1a/1b`)
;; ============================================================================

(.def IsoGqlOrgTranslator.
  feature-name:        'law9b-bidirectional-iso-gql-org-elements-ast-translator
  implementation-name: 'poo-lossless-isomorphic-gql-sexpr-translator
  zero-eval?:          #t
  zero-hardcoding?:    #t)

(def (%sexpr->where-ast (expr : :t))
  (if (not (pair? expr))
    '(gql-false)
    (let ((h (car expr)) (a (cdr expr)))
      (case h
        ((any)               '(gql-true))
        ((none)              '(gql-false))
        ((id)                (list 'gql-eq 'id (car a)))
        ((id-in)             (list 'gql-in 'id (car a)))
        ((subtree)           (list 'gql-eq 'subtree (car a)))
        ((stratum)           (list 'gql-eq 'stratum (car a)))
        ((level)             (list 'gql-cmp (car a) 'level (cadr a)))
        ((tag)               (list 'gql-eq 'tag (car a)))
        ((title-contains)    (list 'gql-contains 'title (car a)))
        ((prop)              (list 'gql-prop-eq (car a) (cadr a)))
        ((prop-exists)       (list 'gql-prop-exists (car a)))
        ((prop-contains)     (list 'gql-prop-contains (car a) (cadr a)))
        ((meta)              (list 'gql-meta-eq (car a) (cadr a)))
        ((babel-lang)        (list 'gql-eq 'babel_lang (car a)))
        ((babel-name)        (list 'gql-eq 'babel_name (car a)))
        ((babel-has-results?) (list 'gql-eq 'babel_has_results (car a)))
        ((epistemic-mode)    (list 'gql-eq 'mode (symbol->string (car a))))
        ((authority>=)       (list 'gql-cmp '>= 'authority (car a)))
        ((branch-id)         (list 'gql-eq 'branch (car a)))
        ((valid-at)          (list 'gql-eq 'valid_at (car a)))
        ((has-contradiction) '(gql-has-rel contradicts))
        ((has-superseder)    '(gql-has-rel supersedes))
        ((and)               (cons 'gql-and (map %sexpr->where-ast a)))
        ((or)                (cons 'gql-or  (map %sexpr->where-ast a)))
        ((not)               (list 'gql-not (%sexpr->where-ast (car a))))
        ((lateral-reach lateral-outgoing lateral-incoming)
         (let ((dir (case h ((lateral-outgoing) 'outgoing) ((lateral-incoming) 'incoming) (else 'both))))
           (list 'gql-hop 'reach dir (cadr a) (caddr a) (sexpr->iso-gql-ast (car a)) #f)))
        ((lateral-path)
         (list 'gql-hop 'shortest-path 'both (caddr a) (cadddr a)
               (sexpr->iso-gql-ast (car a)) (sexpr->iso-gql-ast (cadr a))))
        (else '(gql-false))))))

(def (%where-ast->sexpr (w : :t))
  (if (not (pair? w))
    '(none)
    (let ((h (car w)) (a (cdr w)))
      (case h
        ((gql-true)          '(any))
        ((gql-false)         '(none))
        ((gql-eq)
         (let ((fld (car a)) (val (cadr a)))
           (case fld
             ((id)                (list 'id val))
             ((subtree)           (list 'subtree val))
             ((stratum)           (list 'stratum val))
             ((tag tags)          (list 'tag val))
             ((babel_lang)        (list 'babel-lang val))
             ((babel_name)        (list 'babel-name val))
             ((babel_has_results) (list 'babel-has-results? val))
             ((mode)              (list 'epistemic-mode (if (symbol? val) val (string->symbol val))))
             ((branch)            (list 'branch-id val))
             ((valid_at)          (list 'valid-at val))
             (else                (list 'prop (symbol->string fld) (if (string? val) val (object->string val)))))))
        ((gql-in)            (list 'id-in (cadr a)))
        ((gql-cmp)
         (let ((op (car a)) (fld (cadr a)) (val (caddr a)))
           (cond
             ((eq? fld 'level) (list 'level op val))
             ((and (eq? fld 'authority) (eq? op '>=)) (list 'authority>= val))
             (else '(none)))))
        ((gql-contains)      (list 'title-contains (cadr a)))
        ((gql-prop-eq)       (list 'prop (car a) (cadr a)))
        ((gql-prop-exists)   (list 'prop-exists (car a)))
        ((gql-prop-contains) (list 'prop-contains (car a) (cadr a)))
        ((gql-meta-eq)       (list 'meta (car a) (cadr a)))
        ((gql-has-rel)
         (case (car a)
           ((contradicts) '(has-contradiction))
           ((supersedes)  '(has-superseder))
           (else          '(none))))
        ((gql-and)           (cons 'and (map %where-ast->sexpr a)))
        ((gql-or)            (cons 'or  (map %where-ast->sexpr a)))
        ((gql-not)           (list 'not (%where-ast->sexpr (car a))))
        ((gql-hop)
         (let ((mode (car a)) (dir (cadr a)) (rels (caddr a)) (hops (cadddr a))
               (sast (list-ref a 4)) (dast (list-ref a 5)))
           (if (eq? mode 'shortest-path)
             (list 'lateral-path (iso-gql-ast->sexpr sast) (iso-gql-ast->sexpr dast) rels hops)
             (list (case dir ((outgoing) 'lateral-outgoing) ((incoming) 'lateral-incoming) (else 'lateral-reach))
                   (iso-gql-ast->sexpr sast) rels hops))))
        (else '(none))))))

;; Forward translation: `Org-Elements S-Expr -> ISO GQL AST` (`Theorem SYM-1a`).
(def (sexpr->iso-gql-ast (expr : :t)) => iso-gql-query-ast
  (cond
    ((and (pair? expr) (memq (car expr) '(lateral-reach lateral-outgoing lateral-incoming))
          (fx>= (length expr) 4))
     (let ((dir (case (car expr) ((lateral-outgoing) 'outgoing) ((lateral-incoming) 'incoming) (else 'both))))
       (make-iso-gql-query-ast
         'n 'OrgHeadline
         (make-iso-gql-hop-spec 'reach dir (caddr expr) (cadddr expr) (sexpr->iso-gql-ast (cadr expr)) #f)
         '(gql-true)
         '((n . id) (n . title)))))
    ((and (pair? expr) (eq? (car expr) 'lateral-path) (fx>= (length expr) 5))
     (make-iso-gql-query-ast
       'n 'OrgHeadline
       (make-iso-gql-hop-spec 'shortest-path 'both (cadddr expr) (list-ref expr 4)
                              (sexpr->iso-gql-ast (cadr expr)) (sexpr->iso-gql-ast (caddr expr)))
       '(gql-true)
       '((n . id) (n . title))))
    (else
     (make-iso-gql-query-ast
       'n 'OrgHeadline #f (%sexpr->where-ast expr) '((n . id) (n . title))))))

;; Reverse translation: `ISO GQL AST -> Org-Elements S-Expr` (`Theorem SYM-1a`).
(def (iso-gql-ast->sexpr (ast : iso-gql-query-ast))
  (using (a ast :- iso-gql-query-ast)
    (let ((base-w (%where-ast->sexpr a.where-expr)))
      (if (not (iso-gql-hop-spec? a.hop-opt))
        base-w
        (using (h a.hop-opt :- iso-gql-hop-spec)
          (let ((hop-e
                 (if (eq? h.mode 'shortest-path)
                   (list 'lateral-path (iso-gql-ast->sexpr h.seed-ast) (iso-gql-ast->sexpr h.dst-ast)
                         h.relations h.max-hops)
                   (list (case h.direction ((outgoing) 'lateral-outgoing) ((incoming) 'lateral-incoming) (else 'lateral-reach))
                         (iso-gql-ast->sexpr h.seed-ast) h.relations h.max-hops))))
            (if (equal? base-w '(any)) hop-e (list 'and hop-e base-w))))))))

;; Serialize `iso-gql-query-ast` into standard ISO IEC 39075 GQL source text!
(def (%where-ast->gql-text (w : :t) (bind : :string)) => :string
  (if (not (pair? w))
    "FALSE"
    (let ((h (car w)) (a (cdr w)))
      (case h
        ((gql-true)  "TRUE")
        ((gql-false) "FALSE")
        ((gql-eq)
         (let ((fld (symbol->string (car a))) (val (cadr a)))
           (string-append bind "." fld " = "
                          (cond ((string? val) (%gql-escape-str val))
                                ((boolean? val) (if val "TRUE" "FALSE"))
                                ((fixnum? val) (number->string val))
                                (else (%gql-escape-str (object->string val)))))))
        ((gql-in)
         (string-append bind "." (symbol->string (car a)) " IN ["
                        (string-join (map %gql-escape-str (cadr a)) ", ") "]"))
        ((gql-cmp)
         (string-append bind "." (symbol->string (cadr a)) " "
                        (symbol->string (car a)) " " (number->string (caddr a))))
        ((gql-contains)
         (string-append bind "." (symbol->string (car a)) " CONTAINS " (%gql-escape-str (cadr a))))
        ((gql-prop-eq)
         (string-append bind ".prop[" (%gql-escape-str (car a)) "] = " (%gql-escape-str (cadr a))))
        ((gql-prop-exists)
         (string-append "EXISTS(" bind ".prop[" (%gql-escape-str (car a)) "])"))
        ((gql-prop-contains)
         (string-append bind ".prop[" (%gql-escape-str (car a)) "] CONTAINS " (%gql-escape-str (cadr a))))
        ((gql-meta-eq)
         (string-append bind ".meta[" (%gql-escape-str (car a)) "] = " (%gql-escape-str (cadr a))))
        ((gql-has-rel)
         (string-append "EXISTS((" bind ")-[:" (gql-rel->gql-name (car a)) "]-())"))
        ((gql-and)
         (if (null? a) "TRUE"
           (string-append "(" (string-join (map (lambda (x) (%where-ast->gql-text x bind)) a) " AND ") ")")))
        ((gql-or)
         (if (null? a) "FALSE"
           (string-append "(" (string-join (map (lambda (x) (%where-ast->gql-text x bind)) a) " OR ") ")")))
        ((gql-not)
         (string-append "NOT (" (%where-ast->gql-text (car a) bind) ")"))
        ((gql-hop)
         (let* ((mode (car a)) (dir (cadr a)) (rels (caddr a)) (hops (cadddr a))
                (sast (list-ref a 4)) (dast (list-ref a 5))
                (rstr (string-join (map gql-rel->gql-name rels) "|")))
           (if (eq? mode 'shortest-path)
             (string-append "SHORTEST_PATH((" (iso-gql-ast->gql-source sast) "), ("
                            (iso-gql-ast->gql-source dast) "), [:" rstr "*1.."
                            (number->string hops) "])")
             (string-append "REACH((" (iso-gql-ast->gql-source sast) "), "
                            (case dir ((outgoing) "->") ((incoming) "<-") (else "-"))
                            "[:" rstr "*1.." (number->string hops) "])"))))
        (else "FALSE")))))

(def (iso-gql-ast->gql-source (ast : iso-gql-query-ast)) => :string
  (using (a ast :- iso-gql-query-ast)
    (let ((bstr (symbol->string a.binding))
          (lstr (symbol->string a.label))
          (rstr (string-join (map (lambda (pr) (string-append (symbol->string (car pr)) "." (symbol->string (cdr pr))))
                                  a.return-fields)
                             ", ")))
      (if (iso-gql-hop-spec? a.hop-opt)
        (using (h a.hop-opt :- iso-gql-hop-spec)
          (let* ((rel-s (string-join (map gql-rel->gql-name h.relations) "|"))
                 (edge-p (string-append
                           (if (eq? h.direction 'incoming) "<-" "-")
                           "[:" rel-s "*1.." (number->string h.max-hops) "]"
                           (if (eq? h.direction 'outgoing) "->" "-")))
                 (s-w   (%where-ast->gql-text (iso-gql-query-ast-where-expr h.seed-ast) "s"))
                 (n-w   (%where-ast->gql-text a.where-expr bstr)))
            (if (eq? h.mode 'shortest-path)
              (let ((d-w (%where-ast->gql-text (iso-gql-query-ast-where-expr h.dst-ast) "t")))
                (string-append "MATCH SHORTEST (s:" lstr ")" edge-p "(t:" lstr ") "
                               "WHERE (" s-w ") AND (" d-w ")"
                               (if (string=? n-w "TRUE") "" (string-append " AND (" n-w ")"))
                               " RETURN " rstr))
              (string-append "MATCH (s:" lstr ")" edge-p "(" bstr ":" lstr ") "
                             "WHERE (" s-w ")"
                             (if (string=? n-w "TRUE") "" (string-append " AND (" n-w ")"))
                             " RETURN " rstr))))
        (let ((wtxt (%where-ast->gql-text a.where-expr bstr)))
          (string-append "MATCH (" bstr ":" lstr ")"
                         (if (string=? wtxt "TRUE") "" (string-append " WHERE " wtxt))
                         " RETURN " rstr))))))

;; ============================================================================
;; 4. Pure Deterministic ISO GQL Lexer & Recursive-Descent Parser (ZERO `eval`)
;; ============================================================================

(def (%gql-tokenize (src : :string)) => :list
  (let ((n (string-length src)) (out '()))
    (let lp ((i 0))
      (cond
        ((fx>= i n) (reverse out))
        ((char-whitespace? (string-ref src i)) (lp (fx+ i 1)))
        ((or (char=? (string-ref src i) #\') (char=? (string-ref src i) #\"))
         (let ((q (string-ref src i)) (os (open-output-string)))
           (let slp ((j (fx+ i 1)))
             (cond
               ((fx>= j n) (set! out (cons (cons 'str (get-output-string os)) out)) (lp j))
               ((char=? (string-ref src j) q)
                (if (and (fx< (fx+ j 1) n) (char=? (string-ref src (fx+ j 1)) q))
                  (begin (write-char q os) (slp (fx+ j 2)))
                  (begin (set! out (cons (cons 'str (get-output-string os)) out)) (lp (fx+ j 1)))))
               (else (write-char (string-ref src j) os) (slp (fx+ j 1)))))))
        ((and (fx< (fx+ i 1) n) (string=? (substring src i (fx+ i 2)) "->"))
         (set! out (cons '(sym . "->") out)) (lp (fx+ i 2)))
        ((and (fx< (fx+ i 1) n) (string=? (substring src i (fx+ i 2)) "<-"))
         (set! out (cons '(sym . "<-") out)) (lp (fx+ i 2)))
        ((and (fx< (fx+ i 1) n) (string=? (substring src i (fx+ i 2)) ".."))
         (set! out (cons '(sym . "..") out)) (lp (fx+ i 2)))
        ((and (fx< (fx+ i 1) n) (member (substring src i (fx+ i 2)) '("<=" ">=")))
         (set! out (cons (cons 'sym (substring src i (fx+ i 2))) out)) (lp (fx+ i 2)))
        ((memv (string-ref src i) '(#\( #\) #\[ #\] #\{ #\} #\: #\| #\. #\, #\* #\= #\< #\> #\-))
         (set! out (cons (cons 'sym (string (string-ref src i))) out)) (lp (fx+ i 1)))
        ((char-numeric? (string-ref src i))
         (let nlp ((j i))
           (if (and (fx< j n) (char-numeric? (string-ref src j)))
             (nlp (fx+ j 1))
             (begin (set! out (cons (cons 'int (string->number (substring src i j))) out)) (lp j)))))
        (else
         (let ilp ((j i))
           (if (and (fx< j n)
                    (let ((c (string-ref src j)))
                      (or (char-alphabetic? c) (char-numeric? c) (char=? c #\_) (char=? c #\-))))
             (ilp (fx+ j 1))
             (if (fx= j i)
               (lp (fx+ i 1))
               (begin (set! out (cons (cons 'id (substring src i j)) out)) (lp j))))))))))

(def (%gql-parse-tokens (toks : :list))
  (let ((cur toks))
    (def (peek) (and (pair? cur) (car cur)))
    (def (next!) (if (pair? cur) (let ((t (car cur))) (set! cur (cdr cur)) t) #f))
    (def (peek-kw? kw) (let ((t (peek))) (and t (eq? (car t) 'id) (string-ci=? (cdr t) kw))))
    (def (peek-sym? s) (let ((t (peek))) (and t (eq? (car t) 'sym) (string=? (cdr t) s))))
    (def (eat-sym! s) (when (peek-sym? s) (next!)))
    (def (eat-kw! kw) (when (peek-kw? kw) (next!)))
    (def (parse-node-pat)
      (eat-sym! "(")
      (let* ((bt (if (and (peek) (eq? (car (peek)) 'id)) (cdr (next!)) "n"))
             (lt (begin (eat-sym! ":") (if (and (peek) (eq? (car (peek)) 'id)) (cdr (next!)) "OrgHeadline"))))
        (eat-sym! ")")
        (cons (string->symbol (string-downcase bt)) (string->symbol lt))))
    (def (parse-edge-pat)
      (let ((in? (peek-sym? "<-")))
        (if in? (next!) (eat-sym! "-"))
        (eat-sym! "[") (eat-sym! ":")
        (let ((rels '()) (hops 1))
          (let rlp ()
            (when (and (peek) (eq? (car (peek)) 'id))
              (set! rels (cons (gql-name->rel (cdr (next!))) rels))
              (when (peek-sym? "|") (next!) (rlp))))
          (when (peek-sym? "*")
            (next!)
            (when (and (peek) (eq? (car (peek)) 'int)) (set! hops (cdr (next!))))
            (when (peek-sym? "..")
              (next!)
              (when (and (peek) (eq? (car (peek)) 'int)) (set! hops (cdr (next!))))))
          (eat-sym! "]")
          (let ((out? (peek-sym? "->")))
            (if out? (next!) (eat-sym! "-"))
            ;; ISO/IEC 39075:2024 quantified edge suffix: `->{1,3}` / `-{1,2}`
            (when (peek-sym? "{")
              (next!)
              (when (and (peek) (eq? (car (peek)) 'int)) (set! hops (cdr (next!))))
              (when (peek-sym? ",")
                (next!)
                (when (and (peek) (eq? (car (peek)) 'int)) (set! hops (cdr (next!)))))
              (eat-sym! "}"))
            (vector (cond ((and out? (not in?)) 'outgoing)
                          ((and in? (not out?)) 'incoming)
                          (else 'both))
                    (reverse rels)
                    (fxmax 1 hops))))))
    (def (parse-lit)
      (let ((t (next!)))
        (cond ((not t) "")
              ((eq? (car t) 'str) (cdr t))
              ((eq? (car t) 'int) (cdr t))
              ((and (eq? (car t) 'id) (string-ci=? (cdr t) "TRUE")) #t)
              ((and (eq? (car t) 'id) (string-ci=? (cdr t) "FALSE")) #f)
              (else (cdr t)))))
    (def (parse-where-or)
      (let ((first (parse-where-and)))
        (let lp ((acc (list first)))
          (if (peek-kw? "OR")
            (begin (next!) (lp (cons (parse-where-and) acc)))
            (if (null? (cdr acc)) (car acc) (cons 'gql-or (reverse acc)))))))
    (def (parse-where-and)
      (let ((first (parse-where-not)))
        (let lp ((acc (list first)))
          (if (peek-kw? "AND")
            (begin (next!) (lp (cons (parse-where-not) acc)))
            (if (null? (cdr acc)) (car acc) (cons 'gql-and (reverse acc)))))))
    (def (parse-where-not)
      (if (peek-kw? "NOT")
        (begin (next!) (list 'gql-not (parse-where-not)))
        (parse-where-atom)))
    (def (parse-where-atom)
      (cond
        ((peek-sym? "(")
         (next!) (let ((e (parse-where-or))) (eat-sym! ")") e))
        ((peek-kw? "TRUE")  (next!) '(gql-true))
        ((peek-kw? "FALSE") (next!) '(gql-false))
        ((peek-kw? "EXISTS")
         (next!) (eat-sym! "(")
         (let ((res
                (if (peek-sym? "(")
                  ;; `EXISTS((n)-[:REL]-())`
                  (let* ((np (parse-node-pat))
                         (ep (parse-edge-pat)))
                    (parse-node-pat)
                    (let ((rs (vector-ref ep 1)))
                      (list 'gql-at (car np) (list 'gql-has-rel (if (pair? rs) (car rs) 'contradicts)))))
                  ;; `EXISTS(n.prop['KEY'])`
                  (let* ((b  (string->symbol (string-downcase (cdr (next!)))))
                         (_d (eat-sym! ".")) (_f (next!))
                         (_lb (eat-sym! "[")) (k (parse-lit)) (_rb (eat-sym! "]")))
                    (list 'gql-at b (list 'gql-prop-exists (if (string? k) k (object->string k))))))))
           (eat-sym! ")") res))
        ((peek-kw? "REACH")
         (next!) (eat-sym! "(") (eat-sym! "(")
         (let ((sub (parse-query)))
           (eat-sym! ")") (eat-sym! ",")
           (let ((ep (parse-edge-pat)))
             (eat-sym! ")")
             (list 'gql-hop 'reach (vector-ref ep 0) (vector-ref ep 1) (vector-ref ep 2) sub #f))))
        ((peek-kw? "SHORTEST_PATH")
         (next!) (eat-sym! "(") (eat-sym! "(")
         (let ((sa (parse-query)))
           (eat-sym! ")") (eat-sym! ",") (eat-sym! "(")
           (let ((da (parse-query)))
             (eat-sym! ")") (eat-sym! ",")
             (let ((ep (parse-edge-pat)))
               (eat-sym! ")")
               (list 'gql-hop 'shortest-path 'both (vector-ref ep 1) (vector-ref ep 2) sa da)))))
        ((and (peek) (eq? (car (peek)) 'id))
         (let* ((bind (string-downcase (cdr (next!))))
                (bsym (string->symbol bind))
                (_dot (eat-sym! "."))
                (fld  (string-downcase (if (and (peek) (eq? (car (peek)) 'id)) (cdr (next!)) "id")))
                (atom
                 (cond
                   ((and (or (string=? fld "prop") (string=? fld "meta")) (peek-sym? "["))
                    (next!)
                    (let ((k (parse-lit)))
                      (eat-sym! "]")
                      (cond
                        ((peek-kw? "CONTAINS")
                         (next!) (list 'gql-prop-contains k (parse-lit)))
                        ((peek-sym? "=")
                         (next!) (list (if (string=? fld "meta") 'gql-meta-eq 'gql-prop-eq) k (parse-lit)))
                        (else (list 'gql-prop-exists k)))))
                   ((and (or (string=? fld "prop") (string=? fld "meta")) (peek-sym? "."))
                    ;; ISO/IEC 39075:2024 dotted property chain: `n.prop.DOMAIN = 'RFC'`
                    (next!)
                    (let ((k (if (and (peek) (eq? (car (peek)) 'id)) (cdr (next!)) "")))
                      (cond
                        ((peek-kw? "CONTAINS")
                         (next!) (list 'gql-prop-contains k (parse-lit)))
                        ((peek-sym? "=")
                         (next!) (list (if (string=? fld "meta") 'gql-meta-eq 'gql-prop-eq) k (parse-lit)))
                        (else (list 'gql-prop-exists k)))))
                   ((peek-kw? "IN")
                    (next!) (eat-sym! "[")
                    (let ((vals '()))
                      (let vlp ()
                        (when (and (peek) (not (peek-sym? "]")))
                          (set! vals (cons (parse-lit) vals))
                          (when (peek-sym? ",") (next!) (vlp))))
                      (eat-sym! "]")
                      (list 'gql-in (string->symbol fld) (reverse vals))))
                   ((peek-kw? "CONTAINS")
                    (next!) (list 'gql-contains (string->symbol fld) (parse-lit)))
                   ((and (peek) (eq? (car (peek)) 'sym) (member (cdr (peek)) '("=" "<" "<=" ">" ">=")))
                    (let ((op (string->symbol (cdr (next!)))) (v (parse-lit)))
                      (if (eq? op '=)
                        (list 'gql-eq (string->symbol fld) v)
                        (list 'gql-cmp op (string->symbol fld) v))))
                   (else (list 'gql-bound-ref bind fld)))))
           (list 'gql-at bsym atom)))
        (else '(gql-true))))
    ;; Strip transient `gql-at` binding tags before emitting canonical GQL AST!
    (def (strip-at w)
      (cond
        ((not (pair? w)) w)
        ((eq? (car w) 'gql-at) (strip-at (caddr w)))
        ((memq (car w) '(gql-and gql-or)) (cons (car w) (map strip-at (cdr w))))
        ((eq? (car w) 'gql-not) (list 'gql-not (strip-at (cadr w))))
        (else w)))
    (def (collect-binds w)
      (cond
        ((not (pair? w)) '())
        ((eq? (car w) 'gql-at) (list (cadr w)))
        ((memq (car w) '(gql-and gql-or)) (let lp ((xs (cdr w)) (acc '()))
                                            (if (null? xs) acc (lp (cdr xs) (append (collect-binds (car xs)) acc)))))
        ((eq? (car w) 'gql-not) (collect-binds (cadr w)))
        (else '())))
    (def (flatten-and w)
      (if (and (pair? w) (eq? (car w) 'gql-and))
        (let lp ((xs (cdr w)) (acc '()))
          (if (null? xs) acc (lp (cdr xs) (append acc (flatten-and (car xs))))))
        (list w)))
    (def (join-and xs)
      (cond ((null? xs) '(gql-true))
            ((null? (cdr xs)) (car xs))
            (else (cons 'gql-and xs))))
    ;; Binding-aware WHERE partitioner (`Theorem 64`): partitions top-level `AND`
    ;; conjuncts strictly by variable binding (`s` vs `t` vs `n`)!
    (def (partition-where-by-bind w target-sym)
      (let ((cs (flatten-and w)) (mine '()) (other '()))
        (for-each
         (lambda (c)
           (let ((bs (collect-binds c)))
             (if (and (pair? bs) (let all? ((xs bs)) (or (null? xs) (and (eq? (car xs) target-sym) (all? (cdr xs))))))
               (set! mine (cons (strip-at c) mine))
               (set! other (cons c other)))))
         cs)
        (if (pair? mine)
          (values (join-and (reverse mine)) (join-and (reverse other)))
          ;; Fallback if query had unbound literals only
          (if (and (pair? w) (eq? (car w) 'gql-and) (fx>= (length (cdr w)) 2))
            (values (strip-at (cadr w))
                    (if (fx= (length (cdr w)) 2) (caddr w) (cons 'gql-and (cddr w))))
            (values (strip-at w) '(gql-true))))))
    (def (parse-query)
      (eat-kw! "MATCH")
      (let* ((short? (and (peek-kw? "SHORTEST") (begin (next!) #t)))
             (n1     (parse-node-pat))
             (has-e? (or (peek-sym? "-") (peek-sym? "<-")))
             (ep     (and has-e? (parse-edge-pat)))
             (n2     (and has-e? (parse-node-pat)))
             (where  (if (peek-kw? "WHERE") (begin (next!) (parse-where-or)) '(gql-true)))
             (rets   (begin
                       (eat-kw! "RETURN")
                       (let rlp ((acc '()))
                         (if (and (peek) (eq? (car (peek)) 'id))
                           (let* ((b (string->symbol (string-downcase (cdr (next!)))))
                                  (_ (eat-sym! "."))
                                  (f (string->symbol (string-downcase (if (and (peek) (eq? (car (peek)) 'id)) (cdr (next!)) "id")))))
                             (when (peek-sym? ",") (next!))
                             (rlp (cons (cons b f) acc)))
                           (if (null? acc) '((n . id) (n . title)) (reverse acc)))))))
        (if (not ep)
          (make-iso-gql-query-ast (car n1) (cdr n1) #f (strip-at where) rets)
          (if short?
            ;; `MATCH SHORTEST (s)-[...]->(t) WHERE (s-w) AND (t-w) [AND (n-w)]`
            (let-values (((sw rest) (partition-where-by-bind where (car n1))))
              (let-values (((dw nw-raw) (partition-where-by-bind rest (car n2))))
                (make-iso-gql-query-ast
                  'n (cdr n1)
                  (make-iso-gql-hop-spec
                    'shortest-path (vector-ref ep 0) (vector-ref ep 1) (vector-ref ep 2)
                    (make-iso-gql-query-ast (car n1) (cdr n1) #f sw '((s . id)))
                    (make-iso-gql-query-ast (car n2) (cdr n2) #f dw '((t . id))))
                  (strip-at nw-raw) rets)))
            (let-values (((sw nw-raw) (partition-where-by-bind where (car n1))))
              (make-iso-gql-query-ast
                (car n2) (cdr n2)
                (make-iso-gql-hop-spec
                  'reach (vector-ref ep 0) (vector-ref ep 1) (vector-ref ep 2)
                  (make-iso-gql-query-ast (car n1) (cdr n1) #f sw '((s . id)))
                  #f)
                (strip-at nw-raw) rets))))))
    (parse-query)))

(def (gql-source->iso-gql-ast (gql-src : :string)) => iso-gql-query-ast
  (%gql-parse-tokens (%gql-tokenize (gql-strip-code-fences gql-src))))

(def (epistemic-lateral-edge->iso-gql-edge-ast
       (e : epistemic-lateral-edge)
       label: (lbl : :symbol := 'OrgHeadline)) => iso-gql-edge-ast
  (using (ed e :- epistemic-lateral-edge)
    (make-iso-gql-edge-ast lbl ed.src-id ed.rel lbl ed.dst-id)))

;; Canonical ISO/IEC 39075:2024 edge pattern serializer (`(a:OrgHeadline {id: '...'})-[:REL]->(b:OrgHeadline {id: '...'})`).
(def (iso-gql-edge-ast->pattern-source (ed : iso-gql-edge-ast)) => :string
  (using (e ed :- iso-gql-edge-ast)
    (string-append "(a:" (symbol->string e.src-label) " {id: " (%gql-escape-str e.src-id) "})"
                   "-[:" (gql-rel->gql-name e.rel) "]->"
                   "(b:" (symbol->string e.dst-label) " {id: " (%gql-escape-str e.dst-id) "})")))

;; Canonical ISO/IEC 39075:2024 `INSERT` statement serializer.
(def (iso-gql-edge-ast->insert-source (ed : iso-gql-edge-ast)) => :string
  (string-append "INSERT " (iso-gql-edge-ast->pattern-source ed)))

(def (epistemic-lateral-edge->gql-pattern (e : epistemic-lateral-edge)) => :string
  (iso-gql-edge-ast->pattern-source (epistemic-lateral-edge->iso-gql-edge-ast e)))

(def (epistemic-lateral-edge->gql-insert (e : epistemic-lateral-edge)) => :string
  (iso-gql-edge-ast->insert-source (epistemic-lateral-edge->iso-gql-edge-ast e)))

(def (sexpr->gql-source (expr : :t)) => :string
  (iso-gql-ast->gql-source (sexpr->iso-gql-ast expr)))

(def (gql-source->sexpr (gql-src : :string))
  (iso-gql-ast->sexpr (gql-source->iso-gql-ast gql-src)))

;; Twin Adaptive Refinement (`Theorem SYM-1b`): refines BOTH Org-Elements S-Expr AND
;; ISO GQL AST simultaneously from causal/retrieval feedback!
(def (symbiotic-adapt-twin-queries
       prev-query
       (feedback-alist : :list)
       (graph : epistemic-org-graph)
       (ctx : epistemic-mvcc-query-ctx)
       searcher: (searcher OrgElementsSexprSearcher.))
  (let* ((base-sexpr
          (cond
            ((iso-gql-query-ast? prev-query) (iso-gql-ast->sexpr prev-query))
            ((string? prev-query) (gql-source->sexpr prev-query))
            (else prev-query)))
         (next-sexpr (sexpr-adapt-from-feedback searcher base-sexpr feedback-alist graph ctx))
         (next-gql   (sexpr->iso-gql-ast next-sexpr)))
    (values next-sexpr next-gql (iso-gql-ast->gql-source next-gql))))

