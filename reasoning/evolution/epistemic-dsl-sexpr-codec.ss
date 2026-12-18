;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/reasoning/evolution/epistemic-dsl-sexpr-codec
;;;
;;; Constitutional Law 12 — Zero-`eval` Total S-Expression Calibrator &
;;; Lossless Homoiconic `Proto-Ascent-TC` Codec (`epistemic-dsl-sexpr-codec.ss`):
;;;   - Total recursive-descent S-Expression parser (ZERO `eval`, ZERO Gambit `read`,
;;;     ZERO `with-catch`, ZERO C/FFI, bounded depth & token limits).
;;;   - Deterministic unique trailing missing-paren repair (`1..4` parens,
;;;     `Theorems SE-5a..5b`, `[RED-NEG-SE-5]`).
;;;   - Lossless bijection between pure S-Expr `(proto-rule ...)` data and
;;;     `proto-causal-rule` + `(rule-authority, tenant-scope)`.
;;; Synchronized with:
;;;   - `docs/30-39-architecture/31.01-six-layer-pure-scheme-and-poo-mop-foundation.org`
;;;   - `docs/30-39-architecture/31.02-constitutional-four-laws-and-fractal-tile-solver.org`

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .def .@ force-object)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :std/string/misc string-join string-trim)
        :tao3k/kontinuum/reasoning/evidence/proto-ascent-dsl)

(export
  +DSL-MAX-UNIQUE-PAREN-REPAIR+
  +DSL-MAX-SEXPR-DEPTH+
  +DSL-MAX-SEXPR-TOKENS+
  (struct-out dsl-calibration-receipt)
  SymbioticDslCalibrator.
  dsl-calibrate-raw-text   dsl-calibrate-raw-text$clos-generic
  dsl-section-head-allowed?
  dsl-calibration-receipt-valid?
  epistemic-dsl-scan-and-calibrate-sexpr
  epistemic-sexpr->proto-rule-spec
  epistemic-proto-rule-spec->sexpr-string
  EpistemicDslSexprCodecContract.
  epistemic-dsl-sexpr-codec-sealed?)

(def +DSL-MAX-UNIQUE-PAREN-REPAIR+ 4)
(def +DSL-MAX-SEXPR-DEPTH+         16)
(def +DSL-MAX-SEXPR-TOKENS+        512)

(defstruct dsl-calibration-receipt
  ((admitted?      : :boolean)
   (reason         : :symbol)
   (head-kind      : :symbol)    ;; 'proto-rule | 'org-workflow | 'rejected
   (repaired?      : :boolean)
   (added-parens   : :fixnum)
   (parsed-form    : :t)
   (canonical-text : :string))
  transparent: #t
  final: #t)

(.def SymbioticDslCalibrator.
  feature-name:            'law12-zero-eval-symbiotic-dsl-calibrator
  implementation-name:     'total-recursive-descent-sexpr-parser-and-unique-paren-repair
  zero-eval?:              #t
  max-unique-paren-repair: +DSL-MAX-UNIQUE-PAREN-REPAIR+)

(.defgeneric dsl-calibrate-raw-text (calibrator raw-text))

;; ============================================================================
;; 1. Zero-`eval` Total Lexer, Parser & Deterministic Missing-Paren Repair
;; ============================================================================

(def (%find-substring-ci (hay : :string) (needle : :string) (start : :fixnum))
  (let ((n (string-length hay))
        (m (string-length needle)))
    (if (fx= m 0)
      start
      (let lp ((i start))
        (cond
          ((fx> (fx+ i m) n) #f)
          ((let chk ((k 0))
             (or (fx>= k m)
                 (and (char-ci=? (string-ref hay (fx+ i k)) (string-ref needle k))
                      (chk (fx+ k 1)))))
           i)
          (else (lp (fx+ i 1))))))))

(def (%match-ci-at? (hay : :string) (idx : :fixnum) (n : :fixnum) (needle : :string)) => :boolean
  (let ((m (string-length needle)))
    (and (fx<= (fx+ idx m) n)
         (let chk ((k 0))
           (or (fx>= k m)
               (and (char-ci=? (string-ref hay (fx+ idx k)) (string-ref needle k))
                    (chk (fx+ k 1))))))))

;; Single-pass O(N) scan for forbidden eval / reader-eval / OS-exec syntax.
(def (%contains-forbidden-eval-syntax? (s : :string)) => :boolean
  (let ((n (string-length s)))
    (let lp ((i 0))
      (if (fx>= i n)
        #f
        (let ((c (string-ref s i)))
          (cond
            ((char=? c #\#)
             (if (and (fx< (fx+ i 1) n)
                      (let ((nc (string-ref s (fx+ i 1))))
                        (or (char=? nc #\!) (char=? nc #\.))))
               #t
               (lp (fx+ i 1))))
            ((char=? c #\()
             (if (or (%match-ci-at? s i n "(eval")
                     (%match-ci-at? s i n "(system")
                     (%match-ci-at? s i n "(import")
                     (%match-ci-at? s i n "(load"))
               #t
               (lp (fx+ i 1))))
            (else (lp (fx+ i 1)))))))))

;; O(1) hash-eq LUT for strictly allowlisted declarative DSL section heads.
(def +ALLOWED-DSL-SECTION-HEADS-LUT+
  (hash-eq (proto-rule #t) (org-workflow #t) (id #t) (author #t) (authority #t)
           (tenant #t) (when #t) (then #t) (witness #t) (match-proto #t)
           (not-exists #t) (min-rank #t) (guard #t) (emit #t) (name #t)
           (open #t) (closed #t) (>= #t) (<= #t) (> #t) (< #t) (= #t)
           (!= #t) (member? #t)))

(def (dsl-section-head-allowed? sym) => :boolean
  (and (symbol? sym) (hash-key? +ALLOWED-DSL-SECTION-HEADS-LUT+ sym)))

;; Verify top-level declarative DSL structure (strictly allowlisted section heads,
;; ZERO arbitrary procedure-call forms inside `(proto-rule ...)` / `(org-workflow ...)`!).
(def (%dsl-form-strictly-declarative? datum) => :boolean
  (and (pair? datum)
       (or (eq? (car datum) 'proto-rule) (eq? (car datum) 'org-workflow))
       (let lp ((fields (cdr datum))) => :boolean
         (or (null? fields)
             (and (pair? (car fields))
                  (symbol? (caar fields))
                  (hash-key? +ALLOWED-DSL-SECTION-HEADS-LUT+ (caar fields))
                  (lp (cdr fields)))))))

(def (dsl-calibration-receipt-valid? r) => :boolean
  (if (not (dsl-calibration-receipt? r))
    #f
    (let ((adm (dsl-calibration-receipt-admitted? r))
          (hk  (dsl-calibration-receipt-head-kind r))
          (rep (dsl-calibration-receipt-repaired? r))
          (add (dsl-calibration-receipt-added-parens r)))
      (if adm
        (and (or (eq? hk 'proto-rule) (eq? hk 'org-workflow))
             (fx>= add 0)
             (fx<= add +DSL-MAX-UNIQUE-PAREN-REPAIR+)
             (eq? rep (fx> add 0))
             (pair? (dsl-calibration-receipt-parsed-form r))
             (fx> (string-length (dsl-calibration-receipt-canonical-text r)) 0))
        (and (eq? hk 'rejected)
             (not rep)
             (fx= add 0))))))

(def (%find-dsl-candidate-start (raw : :string))
  (let ((p1 (%find-substring-ci raw "(proto-rule" 0))
        (p2 (%find-substring-ci raw "(org-workflow" 0)))
    (cond
      ((and p1 p2) (if (fx< p1 p2) p1 p2))
      (p1 p1)
      (p2 p2)
      (else #f))))

(def (%extract-sexpr-slice (raw : :string) (start-idx : :fixnum))
  (let ((n (string-length raw)))
    (let lp ((i start-idx) (depth 0) (opens 0) (closes 0)
             (in-str? #f) (esc? #f) (in-comment? #f))
      (cond
        ((fx>= i n)
         (if in-str?
           (values #f 'unterminated-string "" opens closes)
           (values #t 'eof (substring raw start-idx n) opens closes)))
        (in-comment?
         (lp (fx+ i 1) depth opens closes #f #f (not (char=? (string-ref raw i) #\newline))))
        (in-str?
         (let ((c (string-ref raw i)))
           (cond
             (esc? (lp (fx+ i 1) depth opens closes #t #f #f))
             ((char=? c #\\) (lp (fx+ i 1) depth opens closes #t #t #f))
             ((char=? c #\") (lp (fx+ i 1) depth opens closes #f #f #f))
             (else (lp (fx+ i 1) depth opens closes #t #f #f)))))
        (else
         (let ((c (string-ref raw i)))
           (cond
             ((char=? c #\;)
              (lp (fx+ i 1) depth opens closes #f #f #t))
             ((char=? c #\")
              (lp (fx+ i 1) depth opens closes #t #f #f))
             ((char=? c #\()
              (let ((nd (fx+ depth 1)))
                (if (fx> nd +DSL-MAX-SEXPR-DEPTH+)
                  (values #f 'sexpr-depth-exceeded "" opens closes)
                  (lp (fx+ i 1) nd (fx+ opens 1) closes #f #f #f))))
             ((char=? c #\))
              (let ((nd (fx- depth 1))
                    (nc (fx+ closes 1)))
                (cond
                  ((fx< nd 0)
                   (values #f 'excess-close-parens "" opens nc))
                  ((fx= nd 0)
                   (let ((j (let skip ((k (fx+ i 1)))
                              (if (and (fx< k n) (or (char=? (string-ref raw k) #\space)
                                                     (char=? (string-ref raw k) #\tab)))
                                (skip (fx+ k 1))
                                k))))
                     (if (and (fx< j n) (char=? (string-ref raw j) #\)))
                       (values #f 'excess-close-parens "" opens (fx+ nc 1))
                       (values #t 'balanced (substring raw start-idx (fx+ i 1)) opens nc))))
                  (else
                   (lp (fx+ i 1) nd opens nc #f #f #f)))))
             (else
              (lp (fx+ i 1) depth opens closes #f #f #f)))))))))

(def (%atom-delim? (c : :char)) => :boolean
  (or (char-whitespace? c) (char=? c #\() (char=? c #\)) (char=? c #\") (char=? c #\;)))

(def (%parse-int-strict (s : :string))
  (let ((n (string-length s)))
    (if (fx= n 0)
      #f
      (let* ((neg? (char=? (string-ref s 0) #\-))
             (pos? (char=? (string-ref s 0) #\+))
             (st   (if (or neg? pos?) 1 0)))
        (if (fx>= st n)
          #f
          (let lp ((i st) (acc 0))
            (if (fx>= i n)
              (if neg? (fx- 0 acc) acc)
              (let* ((c (string-ref s i))
                     (d (fx- (char->integer c) (char->integer #\0))))
                (if (and (fx>= d 0) (fx<= d 9) (fx< acc 100000000))
                  (lp (fx+ i 1) (fx+ (fx* acc 10) d))
                  #f)))))))))

(def (%tokenize-sexpr (src : :string))
  (let ((n (string-length src)))
    (let lp ((i 0) (toks '()) (cnt 0))
      (cond
        ((fx> cnt +DSL-MAX-SEXPR-TOKENS+)
         (values #f 'sexpr-token-limit-exceeded '()))
        ((fx>= i n)
         (values #t 'ok (reverse toks)))
        (else
         (let ((c (string-ref src i)))
           (cond
             ((char-whitespace? c) (lp (fx+ i 1) toks cnt))
             ((char=? c #\;)
              (let sk ((j (fx+ i 1)))
                (if (or (fx>= j n) (char=? (string-ref src j) #\newline))
                  (lp (fx+ j 1) toks cnt)
                  (sk (fx+ j 1)))))
             ((char=? c #\() (lp (fx+ i 1) (cons '(lparen) toks) (fx+ cnt 1)))
             ((char=? c #\)) (lp (fx+ i 1) (cons '(rparen) toks) (fx+ cnt 1)))
             ((char=? c #\")
              (let slp ((j (fx+ i 1)) (chars '()) (esc? #f))
                (cond
                  ((fx>= j n) (values #f 'unterminated-string '()))
                  (esc?
                   (let* ((ec (string-ref src j))
                          (mc (cond ((char=? ec #\n) #\newline)
                                    ((char=? ec #\t) #\tab)
                                    (else ec))))
                     (slp (fx+ j 1) (cons mc chars) #f)))
                  ((char=? (string-ref src j) #\\)
                   (slp (fx+ j 1) chars #t))
                  ((char=? (string-ref src j) #\")
                   (lp (fx+ j 1)
                       (cons (cons 'str (list->string (reverse chars))) toks)
                       (fx+ cnt 1)))
                  (else
                   (slp (fx+ j 1) (cons (string-ref src j) chars) #f)))))
             (else
              (let alp ((j i))
                (if (and (fx< j n) (not (%atom-delim? (string-ref src j))))
                  (alp (fx+ j 1))
                  (let* ((word (substring src i j))
                         (num  (%parse-int-strict word))
                         (tok  (cond
                                 ((string=? word "#t") (cons 'bool #t))
                                 ((string=? word "#f") (cons 'bool #f))
                                 ((fixnum? num)        (cons 'int num))
                                 (else                 (cons 'sym (string->symbol word))))))
                    (lp j (cons tok toks) (fx+ cnt 1)))))))))))))

(def (%parse-sexpr-tokens (toks : :list) (depth : :fixnum))
  (cond
    ((fx> depth +DSL-MAX-SEXPR-DEPTH+)
     (values #f 'sexpr-depth-exceeded #f '()))
    ((null? toks)
     (values #f 'unexpected-eof #f '()))
    (else
     (let ((tk (car toks))
           (rs (cdr toks)))
       (case (car tk)
         ((rparen) (values #f 'unexpected-rparen #f rs))
         ((str bool int sym) (values #t 'ok (cdr tk) rs))
         ((lparen)
          (let lp ((cur rs) (acc '()))
            (cond
              ((null? cur) (values #f 'unclosed-list #f '()))
              ((eq? (caar cur) 'rparen)
               (values #t 'ok (reverse acc) (cdr cur)))
              (else
               (let-values (((ok? rsn val nxt) (%parse-sexpr-tokens cur (fx+ depth 1))))
                 (if (not ok?)
                   (values #f rsn #f '())
                   (lp nxt (cons val acc))))))))
         (else (values #f 'unknown-token #f '())))))))

(def (%sexpr-quote-string (s : :string)) => :string
  (let ((n (string-length s)))
    (let lp ((i 0) (acc (list #\")))
      (if (fx>= i n)
        (list->string (reverse (cons #\" acc)))
        (let ((c (string-ref s i)))
          (cond
            ((or (char=? c #\") (char=? c #\\))
             (lp (fx+ i 1) (cons c (cons #\\ acc))))
            ((char=? c #\newline)
             (lp (fx+ i 1) (cons #\n (cons #\\ acc))))
            (else
             (lp (fx+ i 1) (cons c acc)))))))))

(def (%sexpr-datum->string x) => :string
  (cond
    ((string? x)  (%sexpr-quote-string x))
    ((symbol? x)  (symbol->string x))
    ((fixnum? x)  (number->string x))
    ((boolean? x) (if x "#t" "#f"))
    ((list? x)    (string-append "(" (string-join (map %sexpr-datum->string x) " ") ")"))
    (else         "\"\"")))

(def (%calibrate-raw-sexpr (raw-text : :t)) => dsl-calibration-receipt
  (cond
    ((not (string? raw-text))
     (make-dsl-calibration-receipt #f 'non-string-input 'rejected #f 0 #f ""))
    ((%contains-forbidden-eval-syntax? raw-text)
     (make-dsl-calibration-receipt #f 'forbidden-eval-or-reader-syntax 'rejected #f 0 #f ""))
    (else
     (let ((start (%find-dsl-candidate-start raw-text)))
       (if (not start)
         (make-dsl-calibration-receipt #f 'no-recognized-dsl-head 'rejected #f 0 #f "")
         (let-values (((ok? rsn slice opens closes) (%extract-sexpr-slice raw-text start)))
           (cond
             ((not ok?)
              (make-dsl-calibration-receipt #f rsn 'rejected #f 0 #f ""))
             ((fx= opens 0)
              (make-dsl-calibration-receipt #f 'empty-sexpr 'rejected #f 0 #f ""))
             ((fx> closes opens)
              (make-dsl-calibration-receipt #f 'excess-close-parens 'rejected #f 0 #f ""))
             (else
              (let* ((deficit (fx- opens closes))
                     (repaired? (fx> deficit 0)))
                (if (fx> deficit +DSL-MAX-UNIQUE-PAREN-REPAIR+)
                  (make-dsl-calibration-receipt #f 'unbounded-paren-deficit 'rejected #f 0 #f "")
                  (let ((fixed (if repaired?
                                 (string-append slice (make-string deficit #\)))
                                 slice)))
                    (let-values (((tok-ok? tok-rsn toks) (%tokenize-sexpr fixed)))
                      (if (not tok-ok?)
                        (make-dsl-calibration-receipt #f tok-rsn 'rejected #f 0 #f "")
                        (let-values (((p-ok? p-rsn datum rest) (%parse-sexpr-tokens toks 0)))
                          (cond
                            ((or (not p-ok?) (pair? rest) (not (pair? datum)))
                             (make-dsl-calibration-receipt
                               #f (if p-ok? 'trailing-tokens-or-nonlist p-rsn) 'rejected #f 0 #f ""))
                            ((%dsl-form-strictly-declarative? datum)
                             (make-dsl-calibration-receipt
                               #t
                               (if repaired? 'repaired-unique-missing-parens 'exact-clean-sexpr)
                               (car datum)
                               repaired?
                               deficit
                               datum
                               (%sexpr-datum->string datum)))
                            (else
                             (make-dsl-calibration-receipt
                               #f 'unknown-dsl-head-form 'rejected #f 0 #f "")))))))))))))))))

(def (epistemic-dsl-scan-and-calibrate-sexpr
       (raw-text : :string)
       calibrator: (calibrator SymbioticDslCalibrator.)) => dsl-calibration-receipt
  (dsl-calibrate-raw-text calibrator raw-text))

(without-observation
  (lambda ()
    (.defmethod (dsl-calibrate-raw-text
                  (calibrator (prototype SymbioticDslCalibrator.))
                  raw-text)
      (%calibrate-raw-sexpr raw-text))))

;; ============================================================================
;; 2. Lossless Homoiconic S-Expr <-> `proto-causal-rule` Codec
;; ============================================================================

(def (%sexpr-field (alist-forms : :list) (key : :symbol))
  (let lp ((xs alist-forms))
    (cond
      ((null? xs) #f)
      ((and (pair? (car xs)) (eq? (caar xs) key)) (cdar xs))
      (else (lp (cdr xs))))))

(def (%parse-rule-clause-sexpr cform)
  (if (not (and (pair? cform) (fx>= (length cform) 3)))
    #f
    (let ((kind (car cform))
          (ptag (cadr cform))
          (bnds (caddr cform))
          (rest (cdddr cform)))
      (if (not (and (memq kind '(match-proto not-exists))
                    (symbol? ptag)
                    (list? bnds)))
        #f
        (let ((binds-ok? #t)
              (binds '())
              (guard #f)
              (mrank 0))
          (for-each
            (lambda (b)
              (if (and (pair? b) (fx= (length b) 2) (symbol? (car b)))
                (set! binds (cons (cons (car b) (cadr b)) binds))
                (set! binds-ok? #f)))
            bnds)
          (for-each
            (lambda (opt)
              (when (and (pair? opt) (fx>= (length opt) 2))
                (case (car opt)
                  ((min-rank) (when (fixnum? (cadr opt)) (set! mrank (cadr opt))))
                  ((guard)    (when (and (list? (cadr opt)) (fx= (length (cadr opt)) 3))
                                (set! guard (cadr opt)))))))
            rest)
          (and binds-ok?
               (proto-rule-clause kind ptag (reverse binds) guard mrank)))))))

(def (epistemic-sexpr->proto-rule-spec
       form
       default-proposer: (default-proposer : :string := "llm/self-evolve"))
  (if (not (and (pair? form) (eq? (car form) 'proto-rule)))
    (values #f 'not-a-proto-rule #f 0 #f)
    (let* ((body      (cdr form))
           (id-f      (%sexpr-field body 'id))
           (auth-f    (%sexpr-field body 'author))
           (rauth-f   (%sexpr-field body 'authority))
           (tenant-f  (%sexpr-field body 'tenant))
           (when-f    (%sexpr-field body 'when))
           (then-f    (%sexpr-field body 'then))
           (wit-f     (%sexpr-field body 'witness)))
      (cond
        ((not (and (pair? id-f) (string? (car id-f)) (fx> (string-length (string-trim (car id-f))) 0)))
         (values #f 'missing-rule-id #f 0 #f))
        ((not (and (pair? when-f) (pair? then-f)))
         (values #f 'missing-when-or-then #f 0 #f))
        (else
         (let* ((rid     (string-trim (car id-f)))
                (author  (if (and (pair? auth-f) (string? (car auth-f))
                                  (fx> (string-length (string-trim (car auth-f))) 0))
                           (string-trim (car auth-f))
                           default-proposer))
                (rauth   (if (and (pair? rauth-f) (fixnum? (car rauth-f)))
                           (fxmax 0 (fxmin 3 (car rauth-f)))
                           2))
                (tscope  (if (and (pair? tenant-f) (string? (car tenant-f))
                                  (fx> (string-length (string-trim (car tenant-f))) 0)
                                  (not (string-ci=? (string-trim (car tenant-f)) "global")))
                           (string-trim (car tenant-f))
                           #f))
                (clauses (map %parse-rule-clause-sexpr when-f))
                (emit-f  (car then-f))
                (wit     (if (and (pair? wit-f) (symbol? (car wit-f)))
                           (car wit-f)
                           'stratified-defeater-derivation)))
           (cond
             ((member #f clauses)
              (values #f 'invalid-when-clause #f 0 #f))
             ((not (and (pair? emit-f) (eq? (car emit-f) 'emit) (fx>= (length emit-f) 5)
                        (symbol? (cadr emit-f)) (symbol? (caddr emit-f))
                        (fixnum? (cadddr emit-f)) (string? (car (cddddr emit-f)))))
              (values #f 'invalid-then-emit #f 0 #f))
             (else
              (let ((hd (proto-rule-head
                          (cadr emit-f) (caddr emit-f) (cadddr emit-f) (car (cddddr emit-f)))))
                (values #t 'ok
                        (proto-causal-rule rid author clauses hd wit)
                        rauth tscope))))))))))

(def (epistemic-proto-rule-spec->sexpr-string
       (rule : proto-causal-rule)
       (rule-authority : :fixnum)
       (tenant-scope : :t)) => :string
  (using (r rule :- proto-causal-rule)
    (using (hd r.then-emit :- proto-rule-head)
      (let* ((clause-forms
              (map (lambda (c)
                     (using (cl c :- proto-rule-clause)
                       (let* ((bnds (map (lambda (kv) (list (car kv) (cdr kv))) cl.bindings))
                              (base (list cl.kind cl.proto-tag bnds))
                              (with-g (if cl.guard
                                        (append base (list (list 'guard cl.guard)))
                                        base)))
                         (if (eq? cl.kind 'match-proto)
                           (append with-g (list (list 'min-rank cl.min-rank)))
                           with-g))))
                   r.when-all))
             (form (append
                     (list 'proto-rule
                           (list 'id r.rule-id)
                           (list 'author r.author)
                           (list 'authority rule-authority))
                     (if (string? tenant-scope)
                       (list (list 'tenant tenant-scope))
                       '())
                     (list (cons 'when clause-forms)
                           (list 'then
                                 (list 'emit hd.target-relation hd.target-var
                                       hd.weight-delta hd.reason))
                           (list 'witness r.lyapunov-witness)))))
        (%sexpr-datum->string form)))))

(.def (EpistemicDslSexprCodecContract. self)
  contract-version:        'reasoning-evolution-epistemic-dsl-sexpr-codec-contract
  zero-eval?:              #t
  max-unique-paren-repair: +DSL-MAX-UNIQUE-PAREN-REPAIR+
  max-sexpr-depth:         +DSL-MAX-SEXPR-DEPTH+
  max-sexpr-tokens:        +DSL-MAX-SEXPR-TOKENS+
  allowed-head-count:      24)

(for-each force-object
          (list SymbioticDslCalibrator.
                EpistemicDslSexprCodecContract.))

(def (epistemic-dsl-sexpr-codec-sealed?) => :boolean
  (and (eq? (.@ EpistemicDslSexprCodecContract. contract-version)
            'reasoning-evolution-epistemic-dsl-sexpr-codec-contract)
       (eq? (.@ EpistemicDslSexprCodecContract. zero-eval?) #t)
       (fx= (.@ EpistemicDslSexprCodecContract. max-unique-paren-repair) +DSL-MAX-UNIQUE-PAREN-REPAIR+)
       (fx= (.@ EpistemicDslSexprCodecContract. allowed-head-count)
            (hash-length +ALLOWED-DSL-SECTION-HEADS-LUT+))))
