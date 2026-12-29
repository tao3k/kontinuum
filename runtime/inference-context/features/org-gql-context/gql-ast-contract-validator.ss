;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/gql-ast-contract-validator
;;;
;;; Full ISO/IEC 39075:2024 GQL AST Validation & Bounded Org-Contract LLM
;;; Self-Repair Gate (`gql-ast-contract-validator.ss`).
;;;
;;; Backed directly by `:gerbil-parser/languages/gql/parser` (`parse-gql`,
;;; OpenGQL 1.9.0 pinned ANTLR4 grammar, `iso-iec-39075-2024.opengql-1.9.0-syntax.v1`)
;;; and linked to `InferenceContextEmmuKvContractSchema.` (`org-contract.ss`).
;;;
;;; Implements the 3-tier pipeline proven in `GqlAstRepairAndMemoryBenchCalculus.lean`
;;; (Theorem 76) and `gql_ast_repair_and_anti_pollution_memory_bench_spec.qnt`:
;;;   Tier 1: Strict ISO/IEC 39075:2024 `parse-gql` AST validation + Org Contract
;;;           semantic scope check (zero LLM repair calls on valid queries).
;;;   Tier 2: Deterministic basic syntax auto-repair (code-fence stripping,
;;;           `n.prop['KEY']` -> `n.prop.KEY`, `-[:REL*1..k]->` -> `-[:REL]->{1,k}`,
;;;           trailing delimiter/quote balancing) + mandatory `parse-gql` re-parse.
;;;   Tier 3: Structured Org-Contract GQL Repair Obligation emitting exact
;;;           `gerbil-parser.diagnostic.v1` byte offsets, offending tokens,
;;;           expected terminals, visual caret pointer, and schema rules so the
;;;           LLM self-repairs and outputs both corrected ISO GQL and explanation
;;;           within `max-repair-rounds` (fail-closed on exhaustion).
;;;
;;; Strictly ZERO `eval`, ZERO regex, ZERO keyword/stopword tables.

(import (only-in :clan/poo/object .def .ref)
        (only-in :std/list/list filter take)
        (only-in :std/string/misc string-trim)
        (only-in :gerbil-parser/languages/gql/parser
                 parse-gql
                 +gql-standard-reference+
                 +gql-standard-edition+
                 +gql-syntax-contract+)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-gql-org-translator
        "./org-contract.ss"
        "./org-multi-doc-epistemic-corpus.ss")

(export
  IsoGqlAstContractGate.
  (struct-out ics-gql-ast-diagnostic)
  (struct-out ics-gql-org-contract-repair-obligation)
  (struct-out ics-gql-ast-validation-receipt)
  (struct-out ics-gql-self-repair-loop-receipt)
  ics-gql-ast-parse-diagnostics
  ics-gql-ast-statement-kind
  ics-gql-deterministic-auto-repair
  ics-gql-validate-with-org-contract
  ics-gql-extract-llm-repair-reply
  ics-gql-validate-or-llm-repair)

(.def IsoGqlAstContractGate.
  feature-name:        'iso-gql-ast-validation-and-org-contract-llm-repair
  standard-reference:  +gql-standard-reference+
  standard-edition:    +gql-standard-edition+
  syntax-contract:     +gql-syntax-contract+
  org-contract-family: (.ref InferenceContextEmmuKvContractSchema. 'family)
  default-max-rounds:  3
  zero-eval?:          #t
  zero-regex?:         #t)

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

(defstruct ics-gql-org-contract-repair-obligation
  ((contract-family    : :string)
   (syntax-contract    : :string)
   (attempt            : :fixnum)
   (max-rounds         : :fixnum)
   (original-query     : :string)
   (auto-repaired-try  : :string)
   (diagnostics        : :list)
   (semantic-errors    : :list)
   (valid-node-ids     : :list)
   (allowed-relations  : :list)
   (repair-prompt      : :string))
  transparent: #t
  final: #t)

(defstruct ics-gql-ast-validation-receipt
  ((admitted?             : :boolean)
   (outcome               : :symbol) ;; 'admitted-direct | 'admitted-auto-repaired | 'escalate-org-contract-repair | 'rejected-fail-closed
   (ast-valid-raw?        : :boolean)
   (auto-repaired?        : :boolean)
   (repair-notes          : :list)
   (statement-kind        : :symbol) ;; 'match | 'insert | 'other | 'invalid
   (canonical-gql         : :string)
   (parse-artifact        : :t)
   (diagnostics           : :list)
   (semantic-errors       : :list)
   (repair-obligation-opt : :t))
  transparent: #t
  final: #t)

(defstruct ics-gql-self-repair-loop-receipt
  ((admitted?         : :boolean)
   (rounds-used       : :fixnum)
   (llm-calls         : :fixnum)
   (auto-repaired?    : :boolean)
   (final-gql         : :string)
   (final-validation  : ics-gql-ast-validation-receipt)
   (llm-explanations  : :list)
   (history           : :list))
  transparent: #t
  final: #t)

(def (%alist-ref (al : :list) (k : :symbol) default)
  (let ((p (assq k al)))
    (if p (cdr p) default)))

(def (%str-val x) => :string
  (cond ((string? x) x)
        ((symbol? x) (symbol->string x))
        ((not x) "<eof>")
        (else (object->string x))))

(def (%caret-snippet (src : :string) (offset : :fixnum)) => :string
  (let* ((n   (string-length src))
         (off (max 0 (min offset n)))
         (sp  (make-string off #\space)))
    (string-append src "\n" sp "^")))

(def (%format-expected-terminals (raw : :list) (limit : :fixnum)) => :list
  (let lp ((xs raw) (k 0) (acc '()))
    (if (or (null? xs) (fx>= k limit))
      (reverse acc)
      (let* ((item (car xs))
             (txt  (cond
                     ((and (pair? item) (fx>= (length item) 3))
                      (%str-val (caddr item)))
                     (else (%str-val item)))))
        (lp (cdr xs) (fx+ k 1) (cons txt acc))))))

;;; Extracts typed `ics-gql-ast-diagnostic` structs from a `:gerbil-parser`
;;; `gerbil-parser.parse-artifact.v1` alist.
(def (ics-gql-ast-parse-diagnostics (src : :string) (artifact : :list)) => :list
  (let ((raw-diags (%alist-ref artifact 'diagnostics '())))
    (map
      (lambda (d)
        (let* ((off  (let ((v (%alist-ref d 'byteOffset 0))) (if (fixnum? v) v 0)))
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
      raw-diags)))

;;; Walks `gerbil-parser` CST/AST `events` to determine primary ISO GQL statement kind.
(def (ics-gql-ast-statement-kind (artifact : :list)) => :symbol
  (let ((st (%alist-ref artifact 'status 'rejected)))
    (if (not (eq? st 'accepted))
      'invalid
      (let ((evts (%alist-ref artifact 'events '()))
            (has-match? #f)
            (has-insert? #f))
        (for-each
          (lambda (e)
            (when (and (vector? e) (fx>= (vector-length e) 3) (eq? (vector-ref e 0) 'start-node))
              (let ((nm (vector-ref e 2)))
                (cond ((eq? nm 'MatchStatement)  (set! has-match? #t))
                      ((eq? nm 'InsertStatement) (set! has-insert? #t))))))
          evts)
        (cond
          ((and has-insert? (not has-match?)) 'insert)
          (has-match? 'match)
          (else 'other))))))

;;; Helper: pure character-level replacement without regex.
(def (%replace-substr (s : :string) (from : :string) (to : :string)) => :string
  (let ((n (string-length s))
        (fl (string-length from))
        (os (open-output-string)))
    (if (fx= fl 0)
      s
      (let lp ((i 0))
        (cond
          ((fx> (fx+ i fl) n)
           (display (substring s i n) os)
           (get-output-string os))
          ((string=? (substring s i (fx+ i fl)) from)
           (display to os)
           (lp (fx+ i fl)))
          (else
           (write-char (string-ref s i) os)
           (lp (fx+ i 1))))))))

;;; Normalizes `n.prop['KEY']` / `n.meta['KEY']` into ISO/IEC 39075:2024 `n.prop.KEY` / `n.meta.KEY`.
(def (%normalize-bracket-props (s : :string))
  (let ((n (string-length s))
        (os (open-output-string))
        (changed? #f))
    (let lp ((i 0))
      (if (fx>= i n)
        (values (get-output-string os) changed?)
        (let ((rem (fx- n i)))
          (if (and (fx>= rem 8)
                   (or (string-ci=? (substring s i (fx+ i 6)) ".prop[")
                       (string-ci=? (substring s i (fx+ i 6)) ".meta[")))
            (let ((pfx (substring s i (fx+ i 5)))
                  (j   (fx+ i 6)))
              (let find-rb ((k j))
                (cond
                  ((fx>= k n)
                   (write-char (string-ref s i) os)
                   (lp (fx+ i 1)))
                  ((char=? (string-ref s k) #\])
                   (let* ((inner (string-trim (substring s j k)))
                          (il    (string-length inner))
                          (key   (if (and (fx>= il 2)
                                          (or (and (char=? (string-ref inner 0) #\') (char=? (string-ref inner (fx- il 1)) #\'))
                                              (and (char=? (string-ref inner 0) #\") (char=? (string-ref inner (fx- il 1)) #\"))))
                                   (substring inner 1 (fx- il 1))
                                   inner)))
                     (display pfx os)
                     (write-char #\. os)
                     (display key os)
                     (set! changed? #t)
                     (lp (fx+ k 1))))
                  (else (find-rb (fx+ k 1))))))
            (begin
              (write-char (string-ref s i) os)
              (lp (fx+ i 1)))))))))

;;; Normalizes Cypher hop syntax `[:REL*1..3]->` into ISO/IEC 39075:2024 `[:REL]->{1,3}`.
(def (%normalize-cypher-hops (s : :string))
  (let ((n (string-length s))
        (os (open-output-string))
        (changed? #f))
    (let lp ((i 0))
      (if (fx>= i n)
        (values (get-output-string os) changed?)
        (if (char=? (string-ref s i) #\*)
          ;; Check if inside `[...]` followed by `digits..digits]` and optional `->` / `-`
          (let find-rb ((k (fx+ i 1)))
            (cond
              ((fx>= k n) (write-char #\* os) (lp (fx+ i 1)))
              ((char=? (string-ref s k) #\])
               (let* ((spec  (string-trim (substring s (fx+ i 1) k)))
                      (spec2 (%replace-substr spec ".." ","))
                      (after (fx+ k 1)))
                 (cond
                   ((and (fx<= (fx+ after 2) n) (string=? (substring s after (fx+ after 2)) "->"))
                    (display "]->{" os) (display spec2 os) (write-char #\} os)
                    (set! changed? #t)
                    (lp (fx+ after 2)))
                   ((and (fx< after n) (char=? (string-ref s after) #\-))
                    (display "]-{" os) (display spec2 os) (write-char #\} os)
                    (set! changed? #t)
                    (lp (fx+ after 1)))
                   (else
                    (write-char #\* os) (lp (fx+ i 1))))))
              ((or (char-numeric? (string-ref s k)) (char=? (string-ref s k) #\.))
               (find-rb (fx+ k 1)))
              (else (write-char #\* os) (lp (fx+ i 1)))))
          (begin (write-char (string-ref s i) os) (lp (fx+ i 1))))))))

;;; Balances unclosed quotes, braces `{...}`, brackets `[...]`, and parentheses `(...)`
;;; via a context-free pushdown delimiter stack (`{id: 'a', value: 'b');` -> `{id: 'a', value: 'b'});`).
(def (%balance-gql-delimiters (s : :string))
  (let ((n (string-length s)) (os (open-output-string))
        (in-sq? #f) (in-dq? #f) (stk '()) (notes '()))
    (let lp ((i 0))
      (when (fx< i n)
        (let ((c (string-ref s i)))
          (cond
            (in-sq?
             (write-char c os)
             (if (and (char=? c #\') (fx< (fx+ i 1) n) (char=? (string-ref s (fx+ i 1)) #\'))
               (begin (write-char #\' os) (lp (fx+ i 2)))
               (begin (when (char=? c #\') (set! in-sq? #f)) (lp (fx+ i 1)))))
            (in-dq?
             (write-char c os)
             (when (char=? c #\") (set! in-dq? #f))
             (lp (fx+ i 1)))
            ((char=? c #\') (write-char c os) (set! in-sq? #t) (lp (fx+ i 1)))
            ((char=? c #\") (write-char c os) (set! in-dq? #t) (lp (fx+ i 1)))
            ((char=? c #\() (write-char c os) (set! stk (cons #\) stk)) (lp (fx+ i 1)))
            ((char=? c #\[) (write-char c os) (set! stk (cons #\] stk)) (lp (fx+ i 1)))
            ((char=? c #\{) (write-char c os) (set! stk (cons #\} stk)) (lp (fx+ i 1)))
            ((char=? c #\})
             (if (not (memv #\} stk))
               ;; Unmatched closing `}` inside `(...)`: insert missing `{` before `<prop>:`
               (let* ((cur (get-output-string os)) (cn (string-length cur))
                      (lp-pos (let bk ((p (fx- cn 1)) (sq? #f))
                                (cond ((fx< p 0) #f)
                                      ((char=? (string-ref cur p) #\') (bk (fx- p 1) (not sq?)))
                                      ((and (not sq?) (char=? (string-ref cur p) #\()) p)
                                      (else (bk (fx- p 1) sq?)))))
                      (col-pos (and lp-pos
                                    (let fw ((p (fx+ lp-pos 1)))
                                      (cond ((fx>= (fx+ p 1) cn) #f)
                                            ((and (char=? (string-ref cur p) #\:)
                                                  (let ws ((q (fx+ p 1)))
                                                    (and (fx< q cn)
                                                         (if (char-whitespace? (string-ref cur q)) (ws (fx+ q 1))
                                                             (or (char=? (string-ref cur q) #\') (char=? (string-ref cur q) #\"))))))
                                             p)
                                            (else (fw (fx+ p 1))))))))
                 (if col-pos
                   (let* ((id-st (let bk ((p (fx- col-pos 1)))
                                   (if (and (fx> p lp-pos)
                                            (let ((ch (string-ref cur p)))
                                              (or (char-alphabetic? ch) (char-numeric? ch))))
                                     (bk (fx- p 1)) (fx+ p 1))))
                          (rebuilt (string-append (substring cur 0 (fx+ lp-pos 1)) ":Entity {"
                                                  (substring cur id-st cn) "}")))
                     (set! os (open-output-string))
                     (display rebuilt os)
                     (set! notes (cons 'opened-missing-brace notes)))
                   (write-char c os)))
               (begin
                 (let pop-inner ()
                   (when (and (pair? stk) (not (char=? (car stk) #\})) (member #\} (cdr stk)))
                     (write-char (car stk) os) (set! stk (cdr stk)) (pop-inner)))
                 (write-char c os)
                 (when (and (pair? stk) (char=? (car stk) #\})) (set! stk (cdr stk)))))
             (lp (fx+ i 1)))
            ((or (char=? c #\)) (char=? c #\]))
             (let pop-inner ()
               (when (and (pair? stk) (not (char=? (car stk) c)) (member c (cdr stk)))
                 (write-char (car stk) os)
                 (set! notes (cons 'closed-inner-delimiter notes))
                 (set! stk (cdr stk))
                 (pop-inner)))
             (write-char c os)
             (when (and (pair? stk) (char=? (car stk) c))
               (set! stk (cdr stk)))
             (lp (fx+ i 1)))
            (else (write-char c os) (lp (fx+ i 1)))))))
    (when in-sq? (write-char #\' os) (set! notes (cons 'closed-single-quote notes)))
    (when in-dq? (write-char #\" os) (set! notes (cons 'closed-double-quote notes)))
    (let lp ((rem stk))
      (when (pair? rem)
        (write-char (car rem) os)
        (set! notes (cons 'closed-trailing-delimiter notes))
        (lp (cdr rem))))
    (values (get-output-string os) (reverse notes))))

;;; Normalizes Cypher `x.id IN ['a', 'b']` into ISO/IEC 39075:2024 `(x.id = 'a' OR x.id = 'b')`.
(def (%normalize-in-list (s : :string))
  (let ((n (string-length s))
        (os (open-output-string))
        (changed? #f))
    (let lp ((i 0))
      (if (fx>= i n)
        (values (get-output-string os) changed?)
        ;; Detect `<lhs> IN [...]` where `<lhs>` is a dotted identifier ending before ` IN [`
        (let ((rem (fx- n i)))
          (if (and (fx>= rem 5)
                   (string-ci=? (substring s i (fx+ i 4)) " IN "))
            (let skip-sp ((j (fx+ i 4)))
              (cond
                ((and (fx< j n) (char-whitespace? (string-ref s j))) (skip-sp (fx+ j 1)))
                ((and (fx< j n) (char=? (string-ref s j) #\[))
                 (let find-rb ((k (fx+ j 1)))
                   (cond
                     ((fx>= k n) (write-char (string-ref s i) os) (lp (fx+ i 1)))
                     ((char=? (string-ref s k) #\])
                      ;; Extract LHS identifier token already written to `os`
                      (let* ((so-far (get-output-string os))
                             (sn     (string-length so-far))
                             (ls     (let back ((p (fx- sn 1)))
                                       (if (and (fx>= p 0)
                                                (let ((c (string-ref so-far p)))
                                                  (or (char-alphabetic? c) (char-numeric? c)
                                                      (char=? c #\.) (char=? c #\_))))
                                         (back (fx- p 1))
                                         (fx+ p 1))))
                             (lhs    (substring so-far ls sn))
                             (prefix (substring so-far 0 ls))
                             (items  (filter (lambda (x) (fx> (string-length x) 0))
                                             (map string-trim (string-split (substring s (fx+ j 1) k) #\,)))))
                        (if (and (fx> (string-length lhs) 0) (pair? items))
                          (begin
                            (set! os (open-output-string))
                            (display prefix os)
                            (write-char #\( os)
                            (let ilp ((xs items) (first? #t))
                              (when (pair? xs)
                                (unless first? (display " OR " os))
                                (display lhs os)
                                (display " = " os)
                                (display (car xs) os)
                                (ilp (cdr xs) #f)))
                            (write-char #\) os)
                            (set! changed? #t)
                            (lp (fx+ k 1)))
                          (begin
                            (set! os (open-output-string))
                            (display so-far os)
                            (write-char (string-ref s i) os)
                            (lp (fx+ i 1))))))
                     (else (find-rb (fx+ k 1))))))
                (else
                 (write-char (string-ref s i) os)
                 (lp (fx+ i 1)))))
            (begin
              (write-char (string-ref s i) os)
              (lp (fx+ i 1)))))))))

;;; Converts C-style backslash-escaped single quotes `\'` and intra-word
;;; apostrophes (`<alpha>'<alpha>`, e.g. `Zefiro's`, `l'homme`) inside
;;; single-quoted GQL string literals into ISO SQL/GQL doubled `''` without
;;; altering delimiter or closing quotes (ZERO syntax-typo bandage tables!).
(def (%normalize-backslash-single-quotes (s : :string))
  (let ((n (string-length s))
        (os (open-output-string))
        (changed? #f))
    (let lp ((i 0) (in-sq? #f) (in-dq? #f))
      (if (fx>= i n)
        (values (get-output-string os) changed?)
        (let ((c (string-ref s i)))
          (cond
            (in-dq?
             (write-char c os)
             (if (and (char=? c #\\) (fx< (fx+ i 1) n))
               (begin (write-char (string-ref s (fx+ i 1)) os) (lp (fx+ i 2) #f #t))
               (lp (fx+ i 1) #f (not (char=? c #\")))))
            (in-sq?
             (cond
               ((and (char=? c #\\) (fx< (fx+ i 1) n))
                (let ((nxt (string-ref s (fx+ i 1))))
                  (if (char=? nxt #\')
                    (begin (write-char #\' os) (write-char #\' os) (set! changed? #t) (lp (fx+ i 2) #t #f))
                    (begin (write-char c os) (write-char nxt os) (lp (fx+ i 2) #t #f)))))
               ((and (char=? c #\') (fx< (fx+ i 1) n) (char=? (string-ref s (fx+ i 1)) #\'))
                (write-char #\' os) (write-char #\' os)
                (lp (fx+ i 2) #t #f))
               ((and (char=? c #\')
                     (fx> i 0) (fx< (fx+ i 1) n)
                     (char-alphabetic? (string-ref s (fx- i 1)))
                     (char-alphabetic? (string-ref s (fx+ i 1))))
                (write-char #\' os) (write-char #\' os)
                (set! changed? #t)
                (lp (fx+ i 1) #t #f))
               ((char=? c #\')
                (write-char c os)
                (lp (fx+ i 1) #f #f))
               (else
                (write-char c os)
                (lp (fx+ i 1) #t #f))))
            ((char=? c #\')
             (write-char c os) (lp (fx+ i 1) #t #f))
            ((char=? c #\")
             (write-char c os) (lp (fx+ i 1) #f #t))
            (else
             (write-char c os) (lp (fx+ i 1) #f #f))))))))

;;; Tier-2 deterministic standard ISO dialect auto-repair pipeline (never executes
;;; LLM; ZERO reactive string-typo bandage tables — syntax errors escalate cleanly
;;; to Tier-3 `parse-gql` AST Org-Contract Self-Repair!).
(def (ics-gql-deterministic-auto-repair (raw : :string))
  (let* ((s0    (string-trim raw))
         (s1    (string-trim (gql-strip-code-fences s0)))
         (notes (if (not (string=? s0 s1)) '(stripped-code-fences) '()))
         ;; Strip trailing semicolon if present (OpenGQL 1.9.0 single statement)
         (s2    (let ((l (string-length s1)))
                  (if (and (fx> l 0) (char=? (string-ref s1 (fx- l 1)) #\;))
                    (begin (set! notes (append notes '(stripped-trailing-semicolon)))
                           (string-trim (substring s1 0 (fx- l 1))))
                    s1))))
    (let-values (((s2b ch-bsq?) (%normalize-backslash-single-quotes s2)))
      (when ch-bsq? (set! notes (append notes '(normalized-backslash-single-quote))))
      (let-values (((s3 ch-prop?) (%normalize-bracket-props s2b)))
        (when ch-prop? (set! notes (append notes '(normalized-iso-dotted-property))))
        (let-values (((s4 ch-hop?) (%normalize-cypher-hops s3)))
          (when ch-hop? (set! notes (append notes '(normalized-iso-quantified-edge))))
          (let-values (((s4b ch-in?) (%normalize-in-list s4)))
            (when ch-in? (set! notes (append notes '(normalized-iso-in-to-or))))
            (let-values (((s5 bnotes) (%balance-gql-delimiters s4b)))
              (values s5 (append notes bnotes)))))))))

;;; Org-Contract semantic check against optional `epistemic-org-graph-index`:
;;; catches hallucinated/ghost `id` literals that do not exist in the live Org corpus!
(def (%check-org-contract-semantics (gql-src : :string) (stmt-kind : :symbol) (idx-opt : :t)) => :list
  (if (not (epistemic-org-graph-index? idx-opt))
    '()
    (let ((id-ht (epistemic-org-graph-index-id->rank idx-opt))
          (errs  '()))
      (cond
        ((eq? stmt-kind 'insert)
         (let ((parsed (ics-gql-parse-edge-statement gql-src)))
           (if (not parsed)
             (set! errs (cons "Org Contract INSERT requires (src)-[:REL]->(dst) endpoint pattern" errs))
             (let ((src (car parsed)) (dst (caddr parsed)))
               (unless (hash-key? id-ht src)
                 (set! errs (cons (string-append "Unknown Org node ID in INSERT source: " src) errs)))
               (unless (hash-key? id-ht dst)
                 (set! errs (cons (string-append "Unknown Org node ID in INSERT target: " dst) errs)))))))
        ((eq? stmt-kind 'match)
         (let ((sexpr (gql-source->sexpr gql-src)))
           (def (walk e)
             (when (pair? e)
               (case (car e)
                 ((id)
                  (when (and (pair? (cdr e)) (string? (cadr e))
                             (not (hash-key? id-ht (cadr e))))
                    (set! errs (cons (string-append "Unknown Org node ID in MATCH WHERE: " (cadr e)) errs))))
                 ((id-in)
                  (when (and (pair? (cdr e)) (list? (cadr e)))
                    (for-each
                      (lambda (s)
                        (when (and (string? s) (not (hash-key? id-ht s)))
                          (set! errs (cons (string-append "Unknown Org node ID in MATCH IN: " s) errs))))
                      (cadr e))))
                 (else (for-each walk (cdr e))))))
           (if (not (pair? sexpr))
             (set! errs (cons "ISO GQL statement parsed by OpenGQL but unsupported by Org epistemic query subset" errs))
             (walk sexpr)))))
      (reverse errs))))

(def (%sample-valid-ids (idx-opt : :t) (limit : :fixnum)) => :list
  (if (not (epistemic-org-graph-index? idx-opt))
    '()
    (let* ((nds (epistemic-org-graph-nodes (epistemic-org-graph-index-graph idx-opt)))
           (ids (map epistemic-org-node-id nds)))
      (if (fx> (length ids) limit) (take ids limit) ids))))

(def (%build-repair-prompt
       (contract-family : :string)
       (orig : :string)
       (diags : :list)
       (sem-errs : :list)
       (valid-ids : :list)
       (attempt : :fixnum)
       (max-rounds : :fixnum)) => :string
  (let ((os (open-output-string)))
    (display "ORG CONTRACT GQL AST REPAIR OBLIGATION (" os)
    (display contract-family os) (display " / " os) (display +gql-syntax-contract+ os)
    (display ", attempt " os) (display (+ attempt 1) os) (display "/" os) (display max-rounds os)
    (display ")\n" os)
    (display "Your previous GQL statement failed strict ISO/IEC 39075:2024 AST or Org-Contract validation.\n" os)
    (display "Original query:\n" os)
    (display orig os) (newline os)
    (when (pair? diags)
      (display "Parser AST diagnostics:\n" os)
      (for-each
        (lambda (d)
          (using (dg d :- ics-gql-ast-diagnostic)
            (display "- [byte " os) (display dg.byte-offset os)
            (display ", token=" os) (display dg.token-lexeme os)
            (display "] " os) (display dg.message os)
            (when (pair? dg.expected-terminals)
              (display " | expected one of: " os)
              (display (string-join dg.expected-terminals ", ") os))
            (newline os)
            (display dg.caret-snippet os) (newline os)))
        diags))
    (when (pair? sem-errs)
      (display "Org Contract semantic errors:\n" os)
      (for-each (lambda (e) (display "- " os) (display e os) (newline os)) sem-errs))
    (when (pair? valid-ids)
      (display "Valid Org node IDs in scope: " os)
      (display (string-join valid-ids ", ") os) (newline os))
    (display "Valid ISO/IEC 39075:2024 templates:\n" os)
    (display "  MATCH (n:OrgHeadline) WHERE n.id = '<id>' RETURN n\n" os)
    (display "  MATCH (s:OrgHeadline)-[:SUPPORTS|CAUSES|SUPERSEDES]->{1,3}(n:OrgHeadline) WHERE s.id = '<id>' RETURN n\n" os)
    (display "  INSERT (a:OrgHeadline {id: '<src>'})-[:SUPERSEDES]->(b:OrgHeadline {id: '<dst>'})\n" os)
    (display "Reply with EXACTLY two lines:\n" os)
    (display "GQL: <single valid ISO/IEC 39075:2024 statement>\n" os)
    (display "EXPLANATION: <one concise sentence describing what was fixed>\n" os)
    (get-output-string os)))

;;; Full Tier-1 + Tier-2 validation + Tier-3 Org-Contract Repair Obligation synthesis
;;; (Theorem 76: zero malformed execution; zero LLM overhead on valid/auto-repaired queries).
(def (ics-gql-validate-with-org-contract
       (raw-query : :string)
       index-opt:        (idx-opt : :t := #f)
       scoped-valid-ids: (scoped-ids : :t := #f)
       attempt:          (attempt : :fixnum := 0)
       max-rounds:       (max-rounds : :fixnum := 3)) => ics-gql-ast-validation-receipt
  (let* ((q0      (string-trim raw-query))
         (art0    (parse-gql q0))
         (st0     (%alist-ref art0 'status 'rejected))
         (diags0  (ics-gql-ast-parse-diagnostics q0 art0))
         (kind0   (ics-gql-ast-statement-kind art0))
         (ast0?   (and (eq? st0 'accepted) (null? diags0)))
         (sem0    (if ast0? (%check-org-contract-semantics q0 kind0 idx-opt) '())))
    (if (and ast0? (null? sem0))
      (make-ics-gql-ast-validation-receipt
        #t 'admitted-direct #t #f '() kind0 q0 art0 '() '() #f)
      ;; Tier 2: Deterministic basic auto-repair + mandatory `parse-gql` re-parse
      (let-values (((q1 rnotes) (ics-gql-deterministic-auto-repair q0)))
        (let* ((art1   (if (string=? q1 q0) art0 (parse-gql q1)))
               (st1    (%alist-ref art1 'status 'rejected))
               (diags1 (ics-gql-ast-parse-diagnostics q1 art1))
               (kind1  (ics-gql-ast-statement-kind art1))
               (ast1?  (and (eq? st1 'accepted) (null? diags1)))
               (sem1   (if ast1? (%check-org-contract-semantics q1 kind1 idx-opt) '())))
          (if (and ast1? (null? sem1))
            (make-ics-gql-ast-validation-receipt
              #t 'admitted-auto-repaired ast0? #t rnotes kind1 q1 art1 '() '() #f)
            ;; Tier 3: Escalate via Org-Contract repair obligation OR fail closed
            (let* ((can-esc? (and (fx< attempt max-rounds) (or (pair? diags1) (pair? sem1))))
                   (fam      (.ref InferenceContextEmmuKvContractSchema. 'family))
                   ;; Enforce tenant/window/L1 scoping: NEVER leak unscoped foreign-tenant,
                   ;; sibling-window, or unselected archive IDs into the Tier-3 repair prompt!
                   (vids     (if (list? scoped-ids)
                               (take scoped-ids (min (length scoped-ids) 48))
                               (%sample-valid-ids idx-opt 48)))
                   (ob       (and can-esc?
                                  (make-ics-gql-org-contract-repair-obligation
                                    fam +gql-syntax-contract+ attempt max-rounds
                                    q0 q1 diags1 sem1 vids
                                    '("SUPPORTS" "CAUSES" "SUPERSEDES" "CONTRADICTS" "RESOLVES" "RECTIFIES" "DEPENDS_ON" "AFTER")
                                    (%build-repair-prompt fam q0 diags1 sem1 vids attempt max-rounds)))))
              (make-ics-gql-ast-validation-receipt
                #f
                (if can-esc? 'escalate-org-contract-repair 'rejected-fail-closed)
                ast0? #f rnotes (if ast1? kind1 'invalid) q1 art1 diags1 sem1 ob))))))))

;;; Extracts `(values repaired-gql explanation)` from a structured LLM repair response
;;; (`GQL: ...` / `EXPLANATION: ...`, or fallback fenced/plain GQL line).
(def (ics-gql-extract-llm-repair-reply (reply : :string))
  (let ((gql #f) (expl ""))
    (for-each
      (lambda (raw-ln)
        (let ((ln (string-trim raw-ln)))
          (cond
            ((gql-str-prefix-ci? ln "GQL:")
             (set! gql (string-trim (substring ln 4 (string-length ln)))))
            ((gql-str-prefix-ci? ln "EXPLANATION:")
             (set! expl (string-trim (substring ln 12 (string-length ln)))))
            ((and (not gql)
                  (or (gql-str-prefix-ci? ln "MATCH ")
                      (gql-str-prefix-ci? ln "INSERT ")))
             (set! gql ln)))))
      (string-split (gql-strip-code-fences reply) #\newline))
    (values (or gql (string-trim (gql-strip-code-fences reply))) expl)))

;;; Closed-loop Tier 1 -> Tier 2 -> Tier 3 bounded Org-Contract LLM self-repair driver
;;; (`Theorem 76c/76d`: strictly terminates in `<= max-rounds`, fail-closed on exhaustion).
(def (ics-gql-validate-or-llm-repair
       (initial-query : :string)
       (llm-repair-fn : :t)
       index-opt:        (idx-opt : :t := #f)
       scoped-valid-ids: (scoped-ids : :t := #f)
       max-rounds:       (max-rounds : :fixnum := 3)) => ics-gql-self-repair-loop-receipt
  (let lp ((cur-q initial-query) (attempt 0) (llm-calls 0) (expls '()) (hist '()))
    (let* ((vr  (ics-gql-validate-with-org-contract
                  cur-q index-opt: idx-opt scoped-valid-ids: scoped-ids
                  attempt: attempt max-rounds: max-rounds))
           (h2  (cons vr hist)))
      (cond
        ((ics-gql-ast-validation-receipt-admitted? vr)
         (make-ics-gql-self-repair-loop-receipt
           #t attempt llm-calls
           (ics-gql-ast-validation-receipt-auto-repaired? vr)
           (ics-gql-ast-validation-receipt-canonical-gql vr)
           vr (reverse expls) (reverse h2)))
        ((and (eq? (ics-gql-ast-validation-receipt-outcome vr) 'escalate-org-contract-repair)
              (procedure? llm-repair-fn)
              (fx< attempt max-rounds))
         (let* ((ob    (ics-gql-ast-validation-receipt-repair-obligation-opt vr))
                (reply (llm-repair-fn ob)))
           (let-values (((next-q expl) (ics-gql-extract-llm-repair-reply (if (string? reply) reply ""))))
             (lp next-q (fx+ attempt 1) (fx+ llm-calls 1)
                 (if (fx> (string-length expl) 0) (cons expl expls) expls)
                 h2))))
        (else
         (make-ics-gql-self-repair-loop-receipt
           #f attempt llm-calls #f
           (ics-gql-ast-validation-receipt-canonical-gql vr)
           vr (reverse expls) (reverse h2)))))))
