;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/epistemic-ast-evolution-repair
;;;
;;; Polymorphic POO AST + Epistemic Graph-Loop Evolution Joint-Repair Engine.
;;; Unifies Write-Time ISO GQL DML + Org-Mode AST ingestion and Read-Time ISO GQL
;;; unfold repair under one formal architecture:
;;;   1. `AstRepairDialectProto.`: extensible POO dialect protocol across
;;;      `:gerbil-parser` / `:orgize` grammars.
;;;   2. `ics-lr-diagnostic-probe-gql`: Parse-First, Soundness-Guarded LR(1)
;;;      diagnostic probe strictly driven by `gerbil-parser.diagnostic.v1`
;;;      `(byteOffset, failureKind, tokenKind, tokenLexeme, expectedTerminals)`
;;;      with strict Lyapunov offset progress and PropertyName conservation.
;;;   3. `ics-run-ast-evolution-repair-loop!`: Real `agentic-ai-lab`
;;;      `EpistemicGraphLoop` + `ObligationGraph` Trust-Role Lattice
;;;      (`model-proposal < observed-fact`) + Halting Calculus
;;;      (`obligation-discharged`, `cycle-oscillation-detected`,
;;;      `lyapunov-plateau-verified`, `frontier-quiescent-fixed-point`,
;;;      `safety-fuse-tripped`) + Statement-Level Staged MVCC Transaction +
;;;      Append-Only EMUU-KV Prefix Conservation + Cross-Turn Failure Ledger.
;;;
;;; Strictly ZERO `eval`, ZERO regex, ZERO raw Org concat, ZERO keyword tables.

(import (only-in :clan/poo/object .def .o .ref .slot? object?)
        (only-in :std/list/list filter)
        (only-in :std/string/misc string-trim string-join)
        (only-in :gerbil-parser/languages/gql/parser
                 parse-gql
                 +gql-standard-reference+
                 +gql-standard-edition+
                 +gql-syntax-contract+)
        (prefix-in :tao3k/agentic-ai-lab/modules/graph-engine/interface ge.)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-gql-org-translator
                 gql-strip-code-fences))

(export
  EpistemicAstEvolutionRepair.
  AstRepairDialectProto.
  (struct-out ics-gql-ast-diagnostic)
  (struct-out ics-ast-open-obligation)
  (struct-out ics-ast-dialect-check-result)
  (struct-out ics-ast-evolution-ledger)
  (struct-out ics-ast-evolution-repair-receipt)
  ics-make-ast-evolution-ledger
  ics-ast-evolution-ledger-record!
  ics-ast-evolution-ledger->alist
  ics-gql-ast-parse-diagnostics
  ics-gql-ast-statement-kind
  ics-gql-cst-node-count
  ics-lr-diagnostic-probe-gql
  ics-run-ast-evolution-repair-loop!)

(declare (block) (standard-bindings) (extended-bindings))

(.def EpistemicAstEvolutionRepair.
  feature-name:                'epistemic-ast-evolution-repair
  standard-reference:          +gql-standard-reference+
  standard-edition:            +gql-standard-edition+
  syntax-contract:             +gql-syntax-contract+
  epistemic-graph-loop-backed?: #t
  obligation-trust-lattice?:   #t
  staged-mvcc-transactions?:   #t
  emuu-kv-prefix-conserving?:  #t
  parse-first-lr1-probe?:      #t
  zero-eval?:                  #t
  zero-regex?:                 #t)

(.def AstRepairDialectProto.
  kind:               'kontinuum.ast-repair-dialect.v1
  dialect-id:         'abstract
  parse-and-check:    #f  ;; (dialect payload round) -> ics-ast-dialect-check-result
  det-probe:          #f  ;; (dialect payload open-obs) -> (values next-payload improved? notes)
  format-repair-hole: #f  ;; (dialect base-prompt payload open-obs attempt max-rounds) -> prompt-or-ob
  ingest-llm-reply:   #f) ;; (dialect payload llm-reply open-obs) -> (values next-payload note-opt)

(defstruct ics-gql-ast-diagnostic
  ((code               : :string)
   (reason-kind        : :symbol)
   (failure-kind       : :symbol)
   (message            : :string)
   (byte-offset        : :fixnum)
   (token-kind         : :symbol)
   (token-lexeme       : :string)
   (expected-terminals : :list)
   (caret-snippet      : :string))
  transparent: #t
  final: #t)

(defstruct ics-ast-open-obligation
  ((obligation-id : :string)
   (diag-code     : :string)
   (diagnostic    : ics-gql-ast-diagnostic)
   (snippet       : :string)
   (repairable-det? : :boolean))
  transparent: #t
  final: #t)

(defstruct ics-ast-dialect-check-result
  ((payload           : :t)
   (discharged-units  : :list)
   (open-obligations  : :list)
   (semantic-errors   : :list)
   (error-bytes       : :fixnum)
   (state-signature   : :string))
  transparent: #t
  final: #t)

(defstruct ics-ast-evolution-ledger
  ((direct-admitted    : :fixnum)
   (det-repaired       : :fixnum)
   (llm-converged      : :fixnum)
   (halted-oscillation : :fixnum)
   (halted-plateau     : :fixnum)
   (halted-fuse        : :fixnum)
   (halted-quiescent   : :fixnum)
   (total-det-steps    : :fixnum)
   (total-llm-steps    : :fixnum)
   (diag-code-counts   : :t))
  transparent: #t)

(defstruct ics-ast-evolution-repair-receipt
  ((admitted?         : :boolean)
   (halt-decision     : :symbol)
   (halt-reason       : :symbol)
   (det-steps         : :fixnum)
   (llm-steps         : :fixnum)
   (det-notes         : :list)
   (llm-explanations  : :list)
   (final-payload     : :t)
   (discharged-units  : :list)
   (open-obligations  : :list)
   (semantic-errors   : :list)
   (loop-receipt      : :t))
  transparent: #t
  final: #t)

(def (ics-make-ast-evolution-ledger) => ics-ast-evolution-ledger
  (make-ics-ast-evolution-ledger 0 0 0 0 0 0 0 0 0 (make-hash-table)))

(def (ics-ast-evolution-ledger-record!
       (ledger : :t)
       (receipt : ics-ast-evolution-repair-receipt))
  (when (ics-ast-evolution-ledger? ledger)
    (let ((dec (ics-ast-evolution-repair-receipt-halt-decision receipt))
          (ds  (ics-ast-evolution-repair-receipt-det-steps receipt))
          (ls  (ics-ast-evolution-repair-receipt-llm-steps receipt))
          (cht (ics-ast-evolution-ledger-diag-code-counts ledger)))
      (ics-ast-evolution-ledger-total-det-steps-set!
        ledger (fx+ (ics-ast-evolution-ledger-total-det-steps ledger) ds))
      (ics-ast-evolution-ledger-total-llm-steps-set!
        ledger (fx+ (ics-ast-evolution-ledger-total-llm-steps ledger) ls))
      (cond
        ((and (ics-ast-evolution-repair-receipt-admitted? receipt) (fx= ds 0) (fx= ls 0))
         (ics-ast-evolution-ledger-direct-admitted-set!
           ledger (fx+ 1 (ics-ast-evolution-ledger-direct-admitted ledger))))
        ((and (ics-ast-evolution-repair-receipt-admitted? receipt) (fx= ls 0))
         (ics-ast-evolution-ledger-det-repaired-set!
           ledger (fx+ 1 (ics-ast-evolution-ledger-det-repaired ledger))))
        ((ics-ast-evolution-repair-receipt-admitted? receipt)
         (ics-ast-evolution-ledger-llm-converged-set!
           ledger (fx+ 1 (ics-ast-evolution-ledger-llm-converged ledger))))
        ((eq? dec 'cycle-oscillation-detected)
         (ics-ast-evolution-ledger-halted-oscillation-set!
           ledger (fx+ 1 (ics-ast-evolution-ledger-halted-oscillation ledger))))
        ((eq? dec 'lyapunov-plateau-verified)
         (ics-ast-evolution-ledger-halted-plateau-set!
           ledger (fx+ 1 (ics-ast-evolution-ledger-halted-plateau ledger))))
        ((eq? dec 'safety-fuse-tripped)
         (ics-ast-evolution-ledger-halted-fuse-set!
           ledger (fx+ 1 (ics-ast-evolution-ledger-halted-fuse ledger))))
        (else
         (ics-ast-evolution-ledger-halted-quiescent-set!
           ledger (fx+ 1 (ics-ast-evolution-ledger-halted-quiescent ledger)))))
      (for-each
        (lambda (ob)
          (let ((code (ics-ast-open-obligation-diag-code ob)))
            (hash-put! cht code (fx+ 1 (hash-ref cht code 0)))))
        (ics-ast-evolution-repair-receipt-open-obligations receipt))))
  (void))

(def (ics-ast-evolution-ledger->alist (ledger : ics-ast-evolution-ledger)) => :list
  (list (cons 'direct-admitted    (ics-ast-evolution-ledger-direct-admitted ledger))
        (cons 'det-repaired       (ics-ast-evolution-ledger-det-repaired ledger))
        (cons 'llm-converged      (ics-ast-evolution-ledger-llm-converged ledger))
        (cons 'halted-oscillation (ics-ast-evolution-ledger-halted-oscillation ledger))
        (cons 'halted-plateau     (ics-ast-evolution-ledger-halted-plateau ledger))
        (cons 'halted-fuse        (ics-ast-evolution-ledger-halted-fuse ledger))
        (cons 'halted-quiescent   (ics-ast-evolution-ledger-halted-quiescent ledger))
        (cons 'total-det-steps    (ics-ast-evolution-ledger-total-det-steps ledger))
        (cons 'total-llm-steps    (ics-ast-evolution-ledger-total-llm-steps ledger))))

;; ============================================================================
;; 1. `gerbil-parser.diagnostic.v1` Extractors & CST Structural Counters
;; ============================================================================

(def (%alist-ref (al : :list) (k : :symbol) default)
  (let ((p (assq k al))) (if p (cdr p) default)))

(def (%str-val x) => :string
  (cond ((string? x) x)
        ((symbol? x) (symbol->string x))
        ((not x) "<eof>")
        (else (object->string x))))

(def (%caret-snippet (src : :string) (offset : :fixnum)) => :string
  (let* ((n (string-length src))
         (off (max 0 (min offset n))))
    (string-append src "\n" (make-string off #\space) "^")))

(def (%format-expected-terminals (raw : :list) (limit : :fixnum)) => :list
  (let lp ((xs raw) (k 0) (acc '()))
    (if (or (null? xs) (fx>= k limit))
      (reverse acc)
      (let* ((item (car xs))
             (txt (if (and (pair? item) (fx>= (length item) 3))
                    (%str-val (caddr item))
                    (%str-val item))))
        (lp (cdr xs) (fx+ k 1) (cons txt acc))))))

(def (ics-gql-ast-parse-diagnostics (src : :string) (artifact : :list)) => :list
  (map
    (lambda (d)
      (let* ((off (let ((v (%alist-ref d 'byteOffset 0))) (if (fixnum? v) v 0)))
             (exps (%format-expected-terminals (%alist-ref d 'expectedTerminals '()) 10)))
        (make-ics-gql-ast-diagnostic
          (%str-val (%alist-ref d 'code "GERBIL-PARSER-GQL"))
          (let ((v (%alist-ref d 'reasonKind 'parse-rejected))) (if (symbol? v) v 'parse-rejected))
          (let ((v (%alist-ref d 'failureKind 'lr-no-action))) (if (symbol? v) v 'lr-no-action))
          (%str-val (%alist-ref d 'message "ISO GQL syntax error"))
          off
          (let ((v (%alist-ref d 'tokenKind 'unknown))) (if (symbol? v) v 'unknown))
          (%str-val (%alist-ref d 'tokenLexeme #f))
          exps
          (%caret-snippet src off))))
    (%alist-ref artifact 'diagnostics '())))

(def (ics-gql-cst-node-count (artifact : :list) (node-sym : :symbol)) => :fixnum
  (let lp ((es (%alist-ref artifact 'events '())) (k 0))
    (if (null? es)
      k
      (let ((e (car es)))
        (lp (cdr es)
            (if (and (vector? e) (fx>= (vector-length e) 3)
                     (eq? (vector-ref e 0) 'start-node)
                     (eq? (vector-ref e 2) node-sym))
              (fx+ k 1) k))))))

(def (ics-gql-ast-statement-kind (artifact : :list)) => :symbol
  (if (not (eq? (%alist-ref artifact 'status 'rejected) 'accepted))
    'invalid
    (let ((has-m? (fx> (ics-gql-cst-node-count artifact 'MatchStatement) 0))
          (has-i? (fx> (ics-gql-cst-node-count artifact 'InsertStatement) 0)))
      (cond ((and has-i? (not has-m?)) 'insert)
            (has-m? 'match)
            (else 'other)))))

;; ============================================================================
;; 2. Parse-First, Soundness-Guarded LR(1) Diagnostic Probe (`0` LLM Calls)
;; ============================================================================

(def (%exp-has-literal? (raw-exps : :list) (lit : :string)) => :boolean
  (let lp ((xs raw-exps))
    (and (pair? xs)
         (or (let ((x (car xs)))
               (and (pair? x) (fx>= (length x) 3)
                    (eq? (cadr x) 'literal) (string? (caddr x))
                    (string=? (caddr x) lit)))
             (lp (cdr xs))))))

(def (%after-token-is-colon? (s : :string) (tok-end : :fixnum)) => :boolean
  (let ((n (string-length s)))
    (let lp ((i (max 0 tok-end)))
      (cond ((fx>= i n) #f)
            ((char-whitespace? (string-ref s i)) (lp (fx+ i 1)))
            (else (char=? (string-ref s i) #\:))))))

(def (%find-unescaped-closing-squote-before (s : :string) (off : :fixnum))
  (let ((n (string-length s)))
    (let lp ((i (min (fx- off 1) (fx- n 1))) (hops 0))
      (cond
        ((or (fx< i 1) (fx> hops 4)) #f)
        ((char=? (string-ref s i) #\')
         (let ((prev (string-ref s (fx- i 1))))
           ;; Never double an already-escaped `''`/`\'` or an opening quote after `:`, `=`, `(`, `,`, `[`.
           (if (or (char=? prev #\') (char=? prev #\\))
             #f
             (let bk ((j (fx- i 1)))
               (cond
                 ((fx< j 0) #f)
                 ((char-whitespace? (string-ref s j)) (bk (fx- j 1)))
                 ((memv (string-ref s j) '(#\: #\= #\( #\, #\[)) #f)
                 (else i))))))
        ((or (char-whitespace? (string-ref s i))
             (memv (string-ref s i) '(#\. #\- #\/)))
         (lp (fx- i 1) (fx+ hops 1)))
        (else #f)))))

(def (%rewrite-bracket-prop-at (s : :string) (off : :fixnum))
  (let ((n (string-length s)))
    (and (fx>= off 5) (fx< off n) (char=? (string-ref s off) #\[)
         (or (string-ci=? (substring s (fx- off 5) off) ".prop")
             (string-ci=? (substring s (fx- off 5) off) ".meta"))
         (let find-rb ((k (fx+ off 1)))
           (cond
             ((fx>= k n) #f)
             ((char=? (string-ref s k) #\])
              (let* ((inner (string-trim (substring s (fx+ off 1) k)))
                     (il    (string-length inner))
                     (key   (if (and (fx>= il 2)
                                     (or (and (char=? (string-ref inner 0) #\') (char=? (string-ref inner (fx- il 1)) #\'))
                                         (and (char=? (string-ref inner 0) #\") (char=? (string-ref inner (fx- il 1)) #\"))))
                              (substring inner 1 (fx- il 1))
                              inner)))
                (and (fx> (string-length key) 0)
                     (string-append (substring s 0 off) "." key (substring s (fx+ k 1) n)))))
             (else (find-rb (fx+ k 1))))))))

(def (%rewrite-cypher-hop-at (s : :string) (off : :fixnum))
  (let ((n (string-length s)))
    (and (fx< off n) (char=? (string-ref s off) #\*)
         (let find-rb ((k (fx+ off 1)))
           (cond
             ((fx>= k n) #f)
             ((char=? (string-ref s k) #\])
              (let* ((raw-spec (string-trim (substring s (fx+ off 1) k)))
                     (spec (let ((os (open-output-string)) (sn (string-length raw-spec)))
                             (let lp ((i 0))
                               (cond ((fx>= i sn) (get-output-string os))
                                     ((and (fx<= (fx+ i 2) sn) (string=? (substring raw-spec i (fx+ i 2)) ".."))
                                      (write-char #\, os) (lp (fx+ i 2)))
                                     (else (write-char (string-ref raw-spec i) os) (lp (fx+ i 1)))))))
                     (after (fx+ k 1)))
                (cond
                  ((and (fx<= (fx+ after 2) n) (string=? (substring s after (fx+ after 2)) "->"))
                   (string-append (substring s 0 off) "]->{" spec "}" (substring s (fx+ after 2) n)))
                  ((and (fx< after n) (char=? (string-ref s after) #\-))
                   (string-append (substring s 0 off) "]-{" spec "}" (substring s (fx+ after 1) n)))
                  (else #f))))
             ((or (char-numeric? (string-ref s k)) (char=? (string-ref s k) #\.))
              (find-rb (fx+ k 1)))
             (else #f))))))

(def (%rewrite-in-list-at (s : :string) (off : :fixnum))
  (let ((n (string-length s)))
    (and (fx<= (fx+ off 2) n) (string-ci=? (substring s off (fx+ off 2)) "IN")
         (let skip-sp ((j (fx+ off 2)))
           (cond
             ((and (fx< j n) (char-whitespace? (string-ref s j))) (skip-sp (fx+ j 1)))
             ((and (fx< j n) (char=? (string-ref s j) #\[))
              (let find-rb ((k (fx+ j 1)))
                (cond
                  ((fx>= k n) #f)
                  ((char=? (string-ref s k) #\])
                   (let* ((lhs-end (let bk ((p (fx- off 1)))
                                     (if (and (fx>= p 0) (char-whitespace? (string-ref s p)))
                                       (bk (fx- p 1)) (fx+ p 1))))
                          (lhs-st  (let bk ((p (fx- lhs-end 1)))
                                     (if (and (fx>= p 0)
                                              (let ((c (string-ref s p)))
                                                (or (char-alphabetic? c) (char-numeric? c)
                                                    (char=? c #\.) (char=? c #\_))))
                                       (bk (fx- p 1)) (fx+ p 1))))
                          (lhs     (substring s lhs-st lhs-end))
                          (items   (filter (lambda (x) (fx> (string-length x) 0))
                                           (map string-trim (string-split (substring s (fx+ j 1) k) #\,)))))
                     (and (fx> (string-length lhs) 0) (pair? items)
                          (string-append
                            (substring s 0 lhs-st) "("
                            (string-join (map (lambda (it) (string-append lhs " = " it)) items) " OR ")
                            ")" (substring s (fx+ k 1) n)))))
                  (else (find-rb (fx+ k 1))))))
             (else #f))))))

(def (%artifact-accepted? (art : :list)) => :boolean
  (and (eq? (%alist-ref art 'status 'rejected) 'accepted)
       (null? (%alist-ref art 'diagnostics '()))))

(def (%first-diag-offset (art : :list)) => :fixnum
  (let ((ds (%alist-ref art 'diagnostics '())))
    (if (pair? ds)
      (let ((v (%alist-ref (car ds) 'byteOffset 0))) (if (fixnum? v) v 0))
      0)))

;;; Parse-First, Soundness-Guarded LR(1) Diagnostic Probe (`0` LLM calls):
;;;   1. Strips markdown code fences and trailing `;` (OpenGQL single-stmt).
;;;   2. Calls `parse-gql` FIRST; valid ISO GQL is returned untouched!
;;;   3. On rejection, inspects `gerbil-parser.diagnostic.v1` and tests ONLY
;;;      soundness-guarded LR(1) candidates, admitting a step strictly iff
;;;      `parse-gql` accepts OR strictly advances `byteOffset` (Lyapunov progress!).
;;; Returns `(values final-gql repair-notes parse-artifact)`.
(def (ics-lr-diagnostic-probe-gql (raw : :string) max-steps: (max-s : :fixnum := 12))
  (let* ((s0    (string-trim raw))
         (s1    (string-trim (gql-strip-code-fences s0)))
         (notes (if (not (string=? s0 s1)) '(stripped-code-fences) '()))
         (s2    (let ((l (string-length s1)))
                  (if (and (fx> l 0) (char=? (string-ref s1 (fx- l 1)) #\;))
                    (begin (set! notes (append notes '(stripped-trailing-semicolon)))
                           (string-trim (substring s1 0 (fx- l 1))))
                    s1)))
         (art0  (parse-gql s2)))
    (if (%artifact-accepted? art0)
      (values s2 notes art0)
      (let lp ((cur s2) (art art0) (step 0) (acc-notes (reverse notes)))
        (let ((ds (%alist-ref art 'diagnostics '())))
          (if (or (%artifact-accepted? art) (null? ds) (fx>= step max-s))
            (values cur (reverse acc-notes) art)
            (let* ((d0    (car ds))
                   (fk    (%alist-ref d0 'failureKind 'lr-no-action))
                   (off   (let ((v (%alist-ref d0 'byteOffset 0))) (if (fixnum? v) v 0)))
                   (tk    (%alist-ref d0 'tokenKind 'unknown))
                   (lex   (%str-val (%alist-ref d0 'tokenLexeme #f)))
                   (tend  (let ((v (%alist-ref d0 'tokenEnd off))) (if (fixnum? v) v off)))
                   (exps  (%alist-ref d0 'expectedTerminals '()))
                   (has-c (%exp-has-literal? exps ","))
                   (has-rb (%exp-has-literal? exps "}"))
                   (has-rp (%exp-has-literal? exps ")"))
                   (has-rk (%exp-has-literal? exps "]"))
                   (prop-kv? (and has-c (eq? tk 'identifier) (%after-token-is-colon? cur tend)))
                   (cands
                    (filter
                      (lambda (x) (and (pair? x) (string? (car x))))
                      (list
                        ;; Candidate A: Missing `,` before `PropertyName:` (strictly before Candidate B!)
                        (and prop-kv?
                             (let ((ins-pos (let bk ((p off))
                                              (if (and (fx> p 0) (char-whitespace? (string-ref cur (fx- p 1))))
                                                (bk (fx- p 1)) p))))
                               (cons (string-append (substring cur 0 ins-pos) ", " (substring cur off (string-length cur)))
                                     'lr-inserted-missing-comma)))
                        ;; Candidate B: Soundness-guarded unescaped interior `'` -> `''`
                        (and (eq? fk 'lr-no-action) (not prop-kv?)
                             (let ((qp (%find-unescaped-closing-squote-before cur off)))
                               (and qp
                                    (cons (string-append (substring cur 0 qp) "''" (substring cur (fx+ qp 1) (string-length cur)))
                                          'lr-escaped-interior-single-quote))))
                        ;; Candidate C: LR(1)-expected structural closer (`}` / `)` / `]`)
                        (and (or (eq? tk 'eof) (and (eq? tk 'punctuation) (member lex '(")" "]" "}"))))
                             (cond
                               ((and has-rb (not has-rp))
                                (cons (string-append (substring cur 0 off) "}" (substring cur off (string-length cur)))
                                      'lr-inserted-expected-rbrace))
                               ((and has-rp (not has-rb))
                                (cons (string-append (substring cur 0 off) ")" (substring cur off (string-length cur)))
                                      'lr-inserted-expected-rparen))
                               ((and has-rk (not has-rb) (not has-rp))
                                (cons (string-append (substring cur 0 off) "]" (substring cur off (string-length cur)))
                                      'lr-inserted-expected-rbrack))
                               ((and (eq? tk 'eof) has-rb)
                                (cons (string-append cur "}") 'lr-inserted-expected-rbrace))
                               ((and (eq? tk 'eof) has-rp)
                                (cons (string-append cur ")") 'lr-inserted-expected-rparen))
                               (else #f)))
                        ;; Candidate D: Standard Cypher->ISO 39075 dialect rewrites ONLY at rejection token
                        (and (eq? tk 'punctuation) (string=? lex "[")
                             (let ((r (%rewrite-bracket-prop-at cur off)))
                               (and r (cons r 'normalized-iso-dotted-property))))
                        (and (eq? tk 'punctuation) (string=? lex "*")
                             (let ((r (%rewrite-cypher-hop-at cur off)))
                               (and r (cons r 'normalized-iso-quantified-edge))))
                        (and (eq? tk 'identifier) (string-ci=? lex "IN")
                             (let ((r (%rewrite-in-list-at cur off)))
                               (and r (cons r 'normalized-iso-in-to-or))))))))
              (let try ((cs cands))
                (if (null? cs)
                  (values cur (reverse acc-notes) art)
                  (let* ((cand (caar cs))
                         (note (cdar cs))
                         (art2 (parse-gql cand)))
                    (if (or (%artifact-accepted? art2)
                            (fx> (%first-diag-offset art2) off))
                      (lp cand art2 (fx+ step 1) (cons note acc-notes))
                      (try (cdr cs)))))))))))))

;; ============================================================================
;; 3. Real `EpistemicGraphLoop` + `ObligationGraph` Trust-Lattice Repair Driver
;; ============================================================================

(def (%lyapunov-for-check (chk : ics-ast-dialect-check-result))
  (cons (exact->inexact (length (ics-ast-dialect-check-result-open-obligations chk)))
        (ics-ast-dialect-check-result-error-bytes chk)))

;;; Executes the full Polymorphic AST + Evolution Halting Joint-Repair Loop via
;;; `agentic-ai-lab`'s `ge.run-epistemic-graph-loop!` & `ge.make-obligation-graph`:
;;;   - Clean inputs (`open-obligations == '()`): admitted immediately in 0 steps!
;;;   - Non-clean inputs:
;;;       1. `det-step-fn` executes `dialect.det-probe` (`0` LLM calls) under a
;;;          `DeterministicTaskNode`; ONLY verified `parse-gql` + semantic checks
;;;          mint `observed-fact` (rank 2) `EvidenceFact`s.
;;;       2. `synth-step-fn` invokes `llm-fn` via an Append-Only EMUU-KV Prefix
;;;          `SynthesisHole`, records raw LLM output strictly as `model-proposal`
;;;          (rank 1, CANNOT self-discharge!), re-checks via `dialect.parse-and-check`,
;;;          and marks `(hole-id, premise-digest)` attempted so unchanged proposals
;;;          immediately halt via ASCENT hole exhaustion / cycle detection!
;;;       3. Formal Halting Calculus (`ge.decide-epistemic-halt-lattice`) halts on
;;;          `obligation-discharged`, `cycle-oscillation-detected`,
;;;          `lyapunov-plateau-verified`, `frontier-quiescent-fixed-point`,
;;;          `blocked-on-human`, or `safety-fuse-tripped`.
(def (ics-run-ast-evolution-repair-loop!
       dialect
       initial-payload
       base-prompt: (base-prompt : :t := "")
       llm-fn:      (llm-fn : :t := #f)
       max-rounds:  (max-rounds : :fixnum := 2)
       ledger:      (ledger : :t := #f)
       post-seal-fn: (post-seal-fn : :t := #f)) => ics-ast-evolution-repair-receipt
  (let* ((check-fn  (.ref dialect 'parse-and-check))
         (probe-fn  (.ref dialect 'det-probe))
         (fmt-fn    (.ref dialect 'format-repair-hole))
         (ingest-fn (.ref dialect 'ingest-llm-reply))
         (chk0      (check-fn dialect initial-payload 0)))
    (if (null? (ics-ast-dialect-check-result-open-obligations chk0))
      (let* ((fin-pl (if (procedure? post-seal-fn)
                       (post-seal-fn (ics-ast-dialect-check-result-payload chk0) 'obligation-discharged)
                       (ics-ast-dialect-check-result-payload chk0)))
             (rec    (make-ics-ast-evolution-repair-receipt
                       #t 'obligation-discharged 'all-goal-obligations-verified
                       0 0 '() '() fin-pl
                       (ics-ast-dialect-check-result-discharged-units chk0)
                       '() '() #f)))
        (ics-ast-evolution-ledger-record! ledger rec)
        rec)
      (let* ((has-llm? (and (procedure? llm-fn) (fx> max-rounds 0)))
             (goal-ob  (ge.make-obligation
                         "ob_ast_contract"
                         title: "ISO AST & Semantic Contract Discharge"
                         required-evidence-ids: '("ev_ast_verified")
                         min-trust-role: 'observed-fact))
             (det-task (ge.make-deterministic-task-node
                         "task_lr1_probe" "ob_ast_contract" "ev_ast_verified"
                         'lr1-diagnostic-probe (ics-ast-dialect-check-result-state-signature chk0)
                         premise-ids: '("ev_ast_init")
                         effect-class: 'pure-cas))
             (s-hole   (ge.make-synthesis-hole
                         "hole_ast_repair" "ob_ast_contract"
                         description: "Bounded Append-Only AST Evolution Repair"
                         premise-ids: '("ev_ast_proposal")
                         max-branches: (max 1 max-rounds)))
             (init-ev0 (ge.make-evidence-fact
                         "ev_ast_init"
                         (ics-ast-dialect-check-result-state-signature chk0)
                         origin-tier: 'model-proposal
                         endorsed?: #t))
             (init-ev  (ge.make-evidence-fact
                         "ev_ast_proposal"
                         (ics-ast-dialect-check-result-state-signature chk0)
                         origin-tier: 'model-proposal
                         endorsed?: #t))
             (graph0   (ge.make-obligation-graph
                         (string-append "ast-repair-" (symbol->string (.ref dialect 'dialect-id)))
                         obligations: (list goal-ob)
                         evidence: (list init-ev0 init-ev)
                         det-tasks: (list det-task)
                         synthesis-holes: (if has-llm? (list s-hole) '())))
             (det-notes-box (box '()))
             (expls-box     (box '()))
             (llm-round-box (box 0))
             ;; Loop state payload carries `(vector check-result det-done?)`
             (st0      (ge.make-epistemic-loop-state
                         graph0
                         payload: (vector chk0 #f)
                         lyapunov-measure: (%lyapunov-for-check chk0)
                         max-remaining-headroom: 1.0
                         frontier-remaining-count: (length (ics-ast-dialect-check-result-open-obligations chk0))))
             (policy   (ge.make-epistemic-loop-policy
                         goal-obligation-ids: '("ob_ast_contract")
                         headroom-epsilon: 0.01
                         gain-epsilon: 0.001
                         plateau-window: (max 2 (fx+ max-rounds 1))
                         open-headroom-plateau-window: (max 2 (fx+ max-rounds 1))
                         safety-fuse-cap: (fx+ 1 (max 0 max-rounds))
                         max-det-non-improving: 1
                         max-det-consecutive: 1
                         max-stutter-steps: 1
                         enable-ceiling-halt?: #f
                         infeasibility-mode: 'disabled))
             (digest-fn
              (lambda (st)
                (let* ((pv  (.ref st 'payload))
                       (chk (vector-ref pv 0))
                       (dd? (vector-ref pv 1)))
                  (list 'ast-repair-digest.v1 dd? (ics-ast-dialect-check-result-state-signature chk)))))
             (det-step-fn
              (lambda (st _frontier)
                (let* ((pv   (.ref st 'payload))
                       (chk  (vector-ref pv 0))
                       (g0   (.ref st 'obligation-graph))
                       (obs  (ics-ast-dialect-check-result-open-obligations chk)))
                  (let-values (((p1 _imp? dnotes)
                                (probe-fn dialect (ics-ast-dialect-check-result-payload chk) obs)))
                    (when (pair? dnotes)
                      (set-box! det-notes-box (append (unbox det-notes-box) dnotes)))
                    (let* ((chk1 (check-fn dialect p1 0))
                           (rem1 (ics-ast-dialect-check-result-open-obligations chk1))
                           (pdig (ge.obligation-graph-premise-digest g0 "ob_ast_contract" '("ev_ast_init")))
                           (g1   (ge.obligation-graph-mark-task-completed g0 "task_lr1_probe" pdig))
                           (g2   (if (null? rem1)
                                   (ge.obligation-graph-with-evidence
                                     g1
                                     (ge.make-evidence-fact
                                       "ev_ast_verified"
                                       (ics-ast-dialect-check-result-state-signature chk1)
                                       origin-tier: 'observed-fact endorsed?: #t))
                                   (ge.obligation-graph-with-evidence
                                     g1
                                     (ge.make-evidence-fact
                                       "ev_ast_proposal"
                                       (ics-ast-dialect-check-result-state-signature chk1)
                                       origin-tier: 'model-proposal endorsed?: #t)))))
                      (ge.make-epistemic-loop-state
                        g2
                        payload: (vector chk1 #t)
                        lyapunov-measure: (%lyapunov-for-check chk1)
                        max-remaining-headroom: (if (null? rem1) 0.0 1.0)
                        frontier-remaining-count: (length rem1)))))))
             (synth-step-fn
              (lambda (st _frontier)
                (let* ((pv    (.ref st 'payload))
                       (chk   (vector-ref pv 0))
                       (g0    (.ref st 'obligation-graph))
                       (obs   (ics-ast-dialect-check-result-open-obligations chk))
                       (att   (unbox llm-round-box))
                       (req   (fmt-fn dialect base-prompt (ics-ast-dialect-check-result-payload chk) obs att max-rounds))
                       (reply (llm-fn req)))
                  (set-box! llm-round-box (fx+ att 1))
                  (let-values (((p1 expl) (ingest-fn dialect (ics-ast-dialect-check-result-payload chk)
                                                     (if (string? reply) reply "") obs)))
                    (when (and (string? expl) (fx> (string-length expl) 0))
                      (set-box! expls-box (append (unbox expls-box) (list expl))))
                    ;; Re-run parse-first LR(1) probe on newly proposed LLM snippet before final observed-fact check!
                    (let* ((chk-raw (check-fn dialect p1 (unbox llm-round-box)))
                           (obs-raw (ics-ast-dialect-check-result-open-obligations chk-raw)))
                      (let-values (((p2 _imp2 dnotes2)
                                    (if (pair? obs-raw)
                                      (probe-fn dialect (ics-ast-dialect-check-result-payload chk-raw) obs-raw)
                                      (values (ics-ast-dialect-check-result-payload chk-raw) #f '()))))
                        (when (pair? dnotes2)
                          (set-box! det-notes-box (append (unbox det-notes-box) dnotes2)))
                        (let* ((chk2 (if (pair? obs-raw) (check-fn dialect p2 (unbox llm-round-box)) chk-raw))
                               (rem2 (ics-ast-dialect-check-result-open-obligations chk2))
                               ;; Mark hole attempted at the PRE-proposal premise digest first!
                               (g1   (ge.obligation-graph-mark-hole-attempted g0 s-hole))
                               ;; Proposal enters strictly as `model-proposal`; ONLY `null? rem2` mints `observed-fact`!
                               (g2   (ge.obligation-graph-with-evidence
                                       g1
                                       (ge.make-evidence-fact
                                         "ev_ast_proposal"
                                         (ics-ast-dialect-check-result-state-signature chk2)
                                         origin-tier: 'model-proposal endorsed?: #t)))
                               (g3   (if (null? rem2)
                                       (ge.obligation-graph-with-evidence
                                         g2
                                         (ge.make-evidence-fact
                                           "ev_ast_verified"
                                           (ics-ast-dialect-check-result-state-signature chk2)
                                           origin-tier: 'observed-fact endorsed?: #t))
                                       g2)))
                          (ge.make-epistemic-loop-state
                            g3
                            payload: (vector chk2 #t)
                            lyapunov-measure: (%lyapunov-for-check chk2)
                            max-remaining-headroom: (if (null? rem2) 0.0 1.0)
                            frontier-remaining-count: (length rem2)))))))))
             (lrec     (ge.run-epistemic-graph-loop!
                         st0 policy
                         det-step-fn: det-step-fn
                         synth-step-fn: synth-step-fn
                         state-digest-fn: digest-fn))
             (fin-st   (.ref lrec 'final-state))
             (fin-chk  (vector-ref (.ref fin-st 'payload) 0))
             (dec      (.ref lrec 'halt-decision))
             (rsn      (.ref lrec 'halt-reason))
             (admit?   (and (eq? dec 'obligation-discharged)
                            (null? (ics-ast-dialect-check-result-open-obligations fin-chk))))
             (fin-pl   (if (procedure? post-seal-fn)
                         (post-seal-fn (ics-ast-dialect-check-result-payload fin-chk) dec)
                         (ics-ast-dialect-check-result-payload fin-chk)))
             (receipt  (make-ics-ast-evolution-repair-receipt
                         admit? dec rsn
                         (.ref lrec 'deterministic-steps)
                         (.ref lrec 'oracle-steps)
                         (unbox det-notes-box)
                         (unbox expls-box)
                         fin-pl
                         (ics-ast-dialect-check-result-discharged-units fin-chk)
                         (ics-ast-dialect-check-result-open-obligations fin-chk)
                         (ics-ast-dialect-check-result-semantic-errors fin-chk)
                         lrec)))
        (ics-ast-evolution-ledger-record! ledger receipt)
        receipt))))
