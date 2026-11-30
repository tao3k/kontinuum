;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Modular Verified Tool-Plan Semantic Validator, Contextual Per-Step 152k
;;; BPE GPU Repair Bitset Compiler, and Structured Repair Receipt Builder
;;; for `kontinuum-serve` using Gerbil v0.19 typed structs & contracts (ADR-0005).
;;;
;;; Enforces multi-step tool-plan invariants during continuous-batching decode:
;;;   - `allowed_tools`: allowlist for emitted tool names (`"tool": "..."` / `tool=...`)
;;;   - `valid_quote_ids`: referential integrity for `Q-NNNN` quote references
;;;   - `max_budget`: per-step and cumulative numeric budget cap (`price`/`cost`/`amount`/`$N`)
;;;   - `forbidden_tokens`: policy / safety substring bans (case-insensitive)

(import :tao3k/kontinuum/csrc/ffi
        "./http-json.ss")

(export (struct-out plan-contract)
        parse-plan-contract
        clause-boundary-piece?
        extract-quote-ids
        validate-plan-text
        apply-repair-bans!
        build-digit-token-table
        make-contextual-rule
        compute-contextual-banned-digits
        apply-contextual-digit-mask!
        build-repair-receipt-obj)

(defstruct plan-contract
  ((allowed-tools      :~ (list-of? string?) :- :list)
   (valid-quote-ids    :~ (list-of? string?) :- :list)
   (max-budget         :? :real)
   (forbidden-tokens   :~ (list-of? string?) :- :list)
   (max-repairs        :  :fixnum)
   (strict-json-lines? :  :boolean)
   (watch-facts        :~ (list-of? string?) :- :list)
   (use-live-facts?    :  :boolean)
   (cut-policy-mode    :? :string))
  final: #t)

(def (ascii-downcase (s : :string))
  => :string
  (let* ((n (string-length s))
         (out (make-string n)))
    (let lp ((i 0 :- :fixnum))
      (when (fx< i n)
        (string-set! out i (char-downcase (string-ref s i)))
        (lp (fx+ i 1))))
    out))

(def (ascii-upcase (s : :string))
  => :string
  (let* ((n (string-length s))
         (out (make-string n)))
    (let lp ((i 0 :- :fixnum))
      (when (fx< i n)
        (string-set! out i (char-upcase (string-ref s i)))
        (lp (fx+ i 1))))
    out))

(def (string-contains-ci? (hay : :string) (needle : :string))
  => :boolean
  (let ((nl (string-length needle)))
    (and (fx> nl 0)
         (string-contains? (ascii-downcase hay) (ascii-downcase needle)))))

(def (ensure-string-list x)
  => :list
  (if (list? x)
    (let lp ((xs x :- :list) (acc '() :- :list))
      => :list
      (if (null? xs) (reverse acc)
        (lp (cdr xs) (if (string? (car xs)) (cons (car xs) acc) acc))))
    '()))

(def (parse-plan-contract obj)
  => (Maybe plan-contract)
  (if (not (hash-table? obj)) #f
    (let* ((tools (ensure-string-list (json-get obj "allowed_tools")))
           (quotes (ensure-string-list (json-get obj "valid_quote_ids")))
           (mb (json-get obj "max_budget"))
           (max-budget (and (real? mb) (> mb 0) mb))
           (forb (ensure-string-list (json-get obj "forbidden_tokens")))
           (mr-raw (json-get obj "max_repairs"))
           (max-rep (if (and (fixnum? mr-raw) (fx> mr-raw 0)) (fxmin 6 mr-raw) 2))
           (strict-json? (eq? (json-get obj "strict_json_lines") #t))
           (watch-facts (ensure-string-list (json-get obj "watch_facts")))
           (live-raw (json-get obj "use_live_facts"))
           (use-live? (if (boolean? live-raw) live-raw #t))
           (cp-raw (json-get obj "cut_policy"))
           (cut-mode (and (string? cp-raw)
                          (cond
                           ((string=? cp-raw "auto") "auto")
                           ((string=? cp-raw "always-keep") "always-keep")
                           ((string=? cp-raw "always-replay") "always-replay")
                           (else #f)))))
      (if (and (null? tools) (null? quotes) (not max-budget) (null? forb)
               (not strict-json?) (null? watch-facts))
        #f
        (make-plan-contract tools quotes max-budget forb max-rep
                            strict-json? watch-facts use-live? cut-mode)))))

(def (clause-boundary-piece? (piece : :string))
  => :boolean
  (or (string-contains? piece "\n")
      (string-contains? piece "}")))

(def (member-ci? (s : :string) (lst :~ (list-of? string?) :- :list))
  => :boolean
  (let ((sl (ascii-downcase s)))
    (let lp ((xs lst :- :list))
      => :boolean
      (cond
       ((null? xs) #f)
       ((string=? sl (ascii-downcase (car xs))) #t)
       (else (lp (cdr xs)))))))

;;; Extract all `Q-<digits>` tokens from text (e.g., `Q-1001`, `Q-7842`).
(def (extract-quote-ids (text : :string))
  => :list
  (let ((n (string-length text)))
    (let lp ((i 0 :- :fixnum) (acc '() :- :list))
      => :list
      (if (fx>= (fx+ i 2) n)
        (reverse acc)
        (if (and (or (char=? (string-ref text i) #\Q)
                     (char=? (string-ref text i) #\q))
                 (char=? (string-ref text (fx+ i 1)) #\-)
                 (char-numeric? (string-ref text (fx+ i 2))))
          (let scan ((j (fx+ i 2) :- :fixnum))
            => :list
            (if (and (fx< j n) (char-numeric? (string-ref text j)))
              (scan (fx+ j 1))
              (lp j (cons (substring text i j) acc))))
          (lp (fx+ i 1) acc))))))

;;; Extract numeric values following `"price":`, `"cost":`, `"amount":`, `price=`, or `$`.
(def (extract-budget-numbers (text : :string))
  => :list
  (let* ((low (ascii-downcase text))
         (n (string-length low)))
    (def (read-num-at (idx :- :fixnum))
      (let skip ((k idx :- :fixnum))
        (if (and (fx< k n)
                 (let ((c (string-ref low k)))
                   (or (char=? c #\space) (char=? c #\tab) (char=? c #\:)
                       (char=? c #\=) (char=? c #\") (char=? c #\$))))
          (skip (fx+ k 1))
          (if (and (fx< k n) (char-numeric? (string-ref low k)))
            (let scan ((j k :- :fixnum))
              (if (and (fx< j n)
                       (let ((c (string-ref low j)))
                         (or (char-numeric? c) (char=? c #\.))))
                (scan (fx+ j 1))
                (let* ((raw (substring text k j))
                       (val (string->number raw)))
                  (values val raw j))))
            (values #f #f k)))))
    (def (match-key-at? (i :- :fixnum) (key :- :string))
      => :boolean
      (let ((kl (string-length key)))
        (and (fx<= (fx+ i kl) n)
             (string=? (substring low i (fx+ i kl)) key))))
    (let lp ((i 0 :- :fixnum) (acc '() :- :list))
      => :list
      (if (fx>= i n)
        (reverse acc)
        (let ((adv (cond
                    ((match-key-at? i "\"price\"") 7)
                    ((match-key-at? i "\"cost\"") 6)
                    ((match-key-at? i "\"amount\"") 8)
                    ((match-key-at? i "price=") 6)
                    ((match-key-at? i "cost=") 5)
                    ((match-key-at? i "amount=") 7)
                    ((char=? (string-ref low i) #\$) 1)
                    (else 0))))
          (if (fx> adv 0)
            (let-values (((val raw next-i) (read-num-at (fx+ i adv))))
              (if val
                (lp next-i (cons (cons val raw) acc))
                (lp (fx+ i adv) acc)))
            (lp (fx+ i 1) acc)))))))

;;; Extract tool names following `"tool": "..."` or `tool=<ident>`.
(def (extract-tool-names (text : :string))
  => :list
  (let* ((low (ascii-downcase text))
         (n (string-length low)))
    (def (ident-char? c)
      => :boolean
      (or (char-alphabetic? c) (char-numeric? c) (char=? c #\_) (char=? c #\-)))
    (def (match-at? (i :- :fixnum) (key :- :string))
      => :boolean
      (let ((kl (string-length key)))
        (and (fx<= (fx+ i kl) n)
             (string=? (substring low i (fx+ i kl)) key))))
    (let lp ((i 0 :- :fixnum) (acc '() :- :list))
      => :list
      (if (fx>= i n)
        (reverse acc)
        (let ((adv (cond
                    ((match-at? i "\"tool\"") 6)
                    ((match-at? i "tool=") 5)
                    (else 0))))
          (if (fx> adv 0)
            (let skip ((k (fx+ i adv) :- :fixnum))
              => :list
              (if (and (fx< k n)
                       (let ((c (string-ref text k)))
                         (or (char=? c #\space) (char=? c #\tab) (char=? c #\:)
                             (char=? c #\=) (char=? c #\"))))
                (skip (fx+ k 1))
                (if (and (fx< k n) (ident-char? (string-ref text k)))
                  (let scan ((j k :- :fixnum))
                    => :list
                    (if (and (fx< j n) (ident-char? (string-ref text j)))
                      (scan (fx+ j 1))
                      (lp j (cons (substring text k j) acc))))
                  (lp k acc))))
            (lp (fx+ i 1) acc)))))))

(def (string-capitalize-first (s : :string))
  => :string
  (if (fx= (string-length s) 0) s
    (string-append (string (char-upcase (string-ref s 0)))
                   (ascii-downcase (substring s 1 (string-length s))))))

(def (ban-variants (s : :string))
  => :list
  (let* ((lo (ascii-downcase s))
         (up (ascii-upcase s))
         (cap (string-capitalize-first s))
         (base (list s lo up cap)))
    (let lp ((xs base :- :list) (acc '() :- :list))
      => :list
      (if (null? xs) (reverse acc)
        (lp (cdr xs)
            (if (or (fx= (string-length (car xs)) 0) (member (car xs) acc))
              acc
              (cons (car xs) acc)))))))

(def (trim-ascii (s : :string))
  => :string
  (let* ((n (string-length s))
         (ws? (lambda (c)
                (or (char=? c #\space) (char=? c #\tab)
                    (char=? c #\return) (char=? c #\newline)))))
    (let skip-l ((i 0 :- :fixnum))
      => :string
      (if (and (fx< i n) (ws? (string-ref s i)))
        (skip-l (fx+ i 1))
        (let skip-r ((j n :- :fixnum))
          => :string
          (if (and (fx> j i) (ws? (string-ref s (fx- j 1))))
            (skip-r (fx- j 1))
            (substring s i j)))))))

(def (split-lines (text : :string))
  => :list
  (let ((n (string-length text)))
    (let lp ((i 0 :- :fixnum) (start 0 :- :fixnum) (acc '() :- :list))
      => :list
      (cond
       ((fx>= i n)
        (reverse (cons (substring text start n) acc)))
       ((char=? (string-ref text i) #\newline)
        (lp (fx+ i 1) (fx+ i 1) (cons (substring text start i) acc)))
       (else
        (lp (fx+ i 1) start acc))))))

(def (check-strict-json-lines (text : :string))
  (let lp ((ls (split-lines text) :- :list))
    (cond
     ((null? ls) #f)
     (else
      (let ((line (trim-ascii (car ls))))
        (cond
         ((fx= (string-length line) 0) (lp (cdr ls)))
         ((and (string-contains? line "}") (not (strict-json-object-valid? line)))
          (cons #f `((rule . "invalid_json_syntax")
                     (offending . ,line)
                     (bans . ("$" "\\$" "\\")))))
         ((and (null? (cdr ls))
               (not (string-contains? line "}"))
               (fx> (string-length line) 0)
               (not (char=? (string-ref line 0) #\{)))
          (cons #f `((rule . "invalid_json_syntax")
                     (offending . ,line)
                     (bans . ,(list line)))))
         (else (lp (cdr ls)))))))))

;;; Validate emitted plan text against `plan-contract`.
;;; Returns `(cons #t #f)` if valid, or `(cons #f violation-alist)`.
(def (validate-plan-text (contract :? plan-contract) (text : :string))
  => :pair
  (if (not contract)
    (cons #t #f)
    (using (c contract :- plan-contract)
      (or
       ;; 0. Optional strict RFC-8259 JSON-line syntax verification
       (and c.strict-json-lines?
            (check-strict-json-lines text))
       ;; 1. Forbidden policy substrings
       (let lp ((fs c.forbidden-tokens :- :list))
         (cond
          ((null? fs) #f)
          ((string-contains-ci? text (car fs))
           (cons #f `((rule . "forbidden_token")
                      (offending . ,(car fs))
                      (bans . ,(ban-variants (car fs))))))
          (else (lp (cdr fs)))))
       ;; 2. Tool allowlist check
       (and (pair? c.allowed-tools)
            (let lp ((ts (extract-tool-names text) :- :list))
              (cond
               ((null? ts) #f)
               ((not (member-ci? (car ts) c.allowed-tools))
                (cons #f `((rule . "disallowed_tool")
                           (offending . ,(car ts))
                           (bans . ,(ban-variants (car ts))))))
               (else (lp (cdr ts))))))
       ;; 3. Referential integrity for quote IDs
       (and (pair? c.valid-quote-ids)
            (let lp ((qs (extract-quote-ids text) :- :list))
              (cond
               ((null? qs) #f)
               ((not (member-ci? (car qs) c.valid-quote-ids))
                (cons #f `((rule . "stale_quote_id")
                           (offending . ,(car qs))
                           (bans . ,(ban-variants (car qs))))))
               (else (lp (cdr qs))))))
       ;; 4. Per-step and cumulative budget cap
       (and c.max-budget
            (let ((max-b c.max-budget))
              (let lp ((nums (extract-budget-numbers text) :- :list) (running 0.0))
                (cond
                 ((null? nums) #f)
                 (else
                  (let* ((val (caar nums))
                         (raw (cdar nums))
                         (next-sum (+ running val)))
                    (if (or (> val max-b) (> next-sum max-b))
                      (cons #f `((rule . "budget_exceeded")
                                 (offending . ,raw)
                                 (bans . ,(list raw (string-append "$" raw)))))
                      (lp (cdr nums) next-sum))))))))
       (cons #t #f)))))

(def (apply-repair-bans! (tok : :foreign) (bs : :foreign) (ban-strings :~ (list-of? string?) :- :list))
  => :fixnum
  (let ((total 0))
    (for-each
      (lambda ((s :- :string))
        (when (fx> (string-length s) 0)
          (set! total (fx+ total (c-kont-tok-filter-bitset-ban-substr tok bs s)))))
      ban-strings)
    total))

;;; One-time boot index:
;;;   - Slots 0..9   -> all vocab token IDs whose decoded piece begins with ASCII digit 0..9
;;;                     (optionally after a single space), for negative digit bans.
;;;   - Slot 10      -> non-numeric currency/escape/quote prefixes (`$`, `\`, `"`).
;;;   - Slots 11..20 -> exact single-character ASCII digit tokens `"0".."9"` (`11 + d`),
;;;                     for sound positive allowlist masks (`c-kont-bitset-clear-all` + allow).
(def (build-digit-token-table (tok : :foreign) (vocab-size : :fixnum))
  => :vector
  (let ((tbl (make-vector 21 '())))
    (let lp ((id 0 :- :fixnum))
      (when (fx< id vocab-size)
        (let* ((piece (c-kont-tok-decode-piece tok id))
               (len (string-length piece)))
          (when (fx> len 0)
            (let* ((c0 (string-ref piece 0))
                   (ch (cond
                        ((or (char-numeric? c0) (char=? c0 #\$) (char=? c0 #\\) (char=? c0 #\")) c0)
                        ((and (char=? c0 #\space) (fx> len 1)
                              (let ((c1 (string-ref piece 1)))
                                (or (char-numeric? c1) (char=? c1 #\$) (char=? c1 #\\) (char=? c1 #\"))))
                         (string-ref piece 1))
                        (else #f))))
              (when ch
                (let ((slot (if (char-numeric? ch) (fx- (char->integer ch) 48) 10)))
                  (vector-set! tbl slot (cons id (vector-ref tbl slot)))))
              (when (and (fx= len 1) (char-numeric? c0))
                (let ((exact-slot (fx+ 11 (fx- (char->integer c0) 48))))
                  (vector-set! tbl exact-slot (cons id (vector-ref tbl exact-slot))))))))
        (lp (fx+ id 1))))
    tbl))

(def (make-contextual-rule (violation : :list) (contract : plan-contract))
  => (Maybe :list)
  (using (c contract :- plan-contract)
    (let ((rule (cdr (assq 'rule violation)))
          (off (cdr (assq 'offending violation)))
          (vq-pair (assq 'valid-quotes violation)))
      (cond
       ((or (string=? rule "stale_quote_id")
            (string=? rule "live_fact_invalidated")
            (string=? rule "live_fact_budget_exceeded")
            (string=? rule "live_fact_stale_version"))
        (let ((live-qs (and vq-pair (pair? (cdr vq-pair)) (cdr vq-pair))))
          (list 'stale-quote off (or live-qs c.valid-quote-ids))))
       ((string=? rule "budget_exceeded")
        (list 'budget-exceeded off c.max-budget))
       (else #f)))))

(def (trailing-quote-digits (tail : :string))
  => (Maybe :string)
  (let ((n (string-length tail)))
    (let scan ((i n :- :fixnum))
      => (Maybe :string)
      (if (and (fx> i 0) (char-numeric? (string-ref tail (fx- i 1))))
        (scan (fx- i 1))
        (if (and (fx>= i 2)
                 (char=? (string-ref tail (fx- i 1)) #\-)
                 (let ((q (string-ref tail (fx- i 2))))
                   (or (char=? q #\Q) (char=? q #\q))))
          (substring tail i n)
          #f)))))

(def (trailing-budget-digits (tail : :string))
  => (Maybe :string)
  (let* ((low (ascii-downcase tail))
         (n (string-length low)))
    (let scan-d ((i n :- :fixnum))
      => (Maybe :string)
      (if (and (fx> i 0) (char-numeric? (string-ref low (fx- i 1))))
        (scan-d (fx- i 1))
        (let ((digits (substring tail i n)))
          (let skip-sep ((j i :- :fixnum))
            => (Maybe :string)
            (if (and (fx> j 0)
                     (let ((c (string-ref low (fx- j 1))))
                       (or (char=? c #\space) (char=? c #\tab) (char=? c #\:)
                           (char=? c #\=) (char=? c #\"))))
              (skip-sep (fx- j 1))
              (let ((pre (substring low 0 j)))
                (if (or (string-suffix? pre "\"price\"")
                        (string-suffix? pre "\"cost\"")
                        (string-suffix? pre "\"amount\"")
                        (string-suffix? pre "price")
                        (string-suffix? pre "cost")
                        (string-suffix? pre "amount")
                        (string-suffix? pre "$"))
                  digits
                  #f)))))))))

(def (quote-digit-tail (q : :string))
  => :string
  (if (and (fx> (string-length q) 2) (char=? (string-ref q 1) #\-))
    (substring q 2 (string-length q))
    q))

(def (add-unique-digit (d : :fixnum) (acc : :list))
  => :list
  (if (and (fx>= d 0) (fx<= d 10) (not (memv d acc)))
    (cons d acc)
    acc))

;;; Compute sound positive allowlist `(cons 'allow digits)` or negative ban list
;;; `(cons 'ban slots)` at the current decode step given active contextual repair
;;; rules and the decoded tail text. Positive allowlists prevent LLMs from evading
;;; negative digit bans via early quote-close (`"Q-","1001"`) or currency escapes (`\$`).
(def (compute-contextual-banned-digits (rules : :list) (tail : :string))
  => :list
  (if (null? rules)
    '()
    (let ((q-cur (trailing-quote-digits tail))
          (b-cur (trailing-budget-digits tail))
          (allow-digits '())
          (banned '()))
      (for-each
        (lambda (r)
          (cond
           ((and (eq? (car r) 'stale-quote) q-cur)
            (let* ((off-d (quote-digit-tail (cadr r)))
                   (valids (map quote-digit-tail (caddr r)))
                   (clen (string-length q-cur)))
              (if (pair? valids)
                (let ((allowed '()))
                  (for-each
                    (lambda ((vd :- :string))
                      (when (and (fx> (string-length vd) clen)
                                 (string-prefix? vd q-cur))
                        (let ((ch (string-ref vd clen)))
                          (when (char-numeric? ch)
                            (set! allowed (add-unique-digit (fx- (char->integer ch) 48) allowed))))))
                    valids)
                  (if (pair? allowed)
                    (for-each
                      (lambda ((d :- :fixnum))
                        (set! allow-digits (add-unique-digit d allow-digits)))
                      allowed)
                    ;; Complete valid quote ID reached with no longer valid extension:
                    ;; ban all digits 0..9 so the LLM cannot append stray digits (`Q-10010`).
                    (when (member q-cur valids)
                      (let ban-d ((d 0 :- :fixnum))
                        (when (fx< d 10)
                          (set! banned (add-unique-digit d banned))
                          (ban-d (fx+ d 1)))))))
                (when (and (fx< clen (string-length off-d))
                           (string-prefix? off-d q-cur))
                  (let ((ch (string-ref off-d clen)))
                    (when (char-numeric? ch)
                      (set! banned (add-unique-digit (fx- (char->integer ch) 48) banned))))))))
           ((and (eq? (car r) 'budget-exceeded) b-cur)
            (let* ((off-raw (cadr r))
                   (max-b (caddr r))
                   (max-int (inexact->exact (floor max-b)))
                   (max-str (number->string max-int))
                   (clen (string-length b-cur))
                   (olen (string-length off-raw)))
              ;; Keep JSON numeric fields (`"price":`) valid by disallowing `$` right after `:`
              (when (and (fx= clen 0) (string-suffix? tail ":"))
                (set! banned (add-unique-digit 10 banned)))
              ;; Block offending leading digit when it caused an over-budget number
              (when (and (fx= clen 0) (fx> olen 0) (char-numeric? (string-ref off-raw 0)))
                (let ((o0 (string-ref off-raw 0))
                      (m0 (string-ref max-str 0)))
                  (when (or (fx> olen (string-length max-str))
                            (and (fx= olen (string-length max-str)) (char>? o0 m0)))
                    (set! banned (add-unique-digit (fx- (char->integer o0) 48) banned)))))
              ;; Block exact continuation of previously caught offending number
              (when (and (fx> clen 0) (fx< clen olen) (string-prefix? off-raw b-cur))
                (let ((ch (string-ref off-raw clen)))
                  (when (char-numeric? ch)
                    (set! banned (add-unique-digit (fx- (char->integer ch) 48) banned)))))
              ;; Block any next digit that immediately pushes the partial number over max_budget
              (let lp ((d 0 :- :fixnum))
                (when (fx< d 10)
                  (let* ((cand (string-append b-cur (string (integer->char (fx+ 48 d)))))
                         (val (string->number cand)))
                    (when (and val (> val max-b))
                      (set! banned (add-unique-digit d banned))))
                  (lp (fx+ d 1))))
              ;; Right after `"price":` (`clen == 0`), enforce a positive legal leading-digit allowlist
              ;; so JSON numeric values remain strictly RFC-8259 valid and <= max_budget.
              ;; Note: for multi-digit budgets (`max_int >= 10`, e.g. 150), all digits `1..9` are valid
              ;; leading digits (e.g. `95 <= 150`); subsequent digits are capped by the loop above.
              (when (and (fx= clen 0) (string-suffix? tail ":"))
                (let* ((max-d0 (fx- (char->integer (string-ref max-str 0)) 48))
                       (hi-d0 (if (fx< max-int 10) max-d0 9)))
                  (let lp2 ((d 1 :- :fixnum))
                    (when (fx<= d hi-d0)
                      (unless (memv d banned)
                        (set! allow-digits (add-unique-digit d allow-digits)))
                      (lp2 (fx+ d 1))))))))))
        rules)
      (cond
       ((pair? allow-digits) (cons 'allow allow-digits))
       ((pair? banned) (cons 'ban banned))
       (else '())))))

(def (apply-contextual-digit-mask! (step-bs : :foreign)
                                   (base-bs :? :foreign)
                                   (digit-table : :vector)
                                   (mask-spec : :list))
  => :foreign
  (if (and (pair? mask-spec) (eq? (car mask-spec) 'allow))
    (begin
      (c-kont-bitset-clear-all step-bs)
      (for-each
        (lambda ((d :- :fixnum))
          (for-each
            (lambda ((id :- :fixnum)) (c-kont-bitset-allow step-bs id))
            (vector-ref digit-table (fx+ 11 d))))
        (cdr mask-spec))
      ;; Honor static `base-bs` bans (`ban_substr` / forbidden tokens) in positive allowlist mode too.
      (when base-bs
        (c-kont-bitset-intersect step-bs step-bs base-bs)))
    (let ((banned-digits (if (and (pair? mask-spec) (eq? (car mask-spec) 'ban))
                           (cdr mask-spec)
                           mask-spec)))
      (c-kont-bitset-set-all step-bs)
      (when base-bs
        (c-kont-bitset-intersect step-bs step-bs base-bs))
      (for-each
        (lambda ((d :- :fixnum))
          (for-each
            (lambda ((id :- :fixnum)) (c-kont-bitset-ban step-bs id))
            (vector-ref digit-table d)))
        banned-digits)))
  step-bs)

(def (round2 (x : :real))
  => :flonum
  (/ (round (* (exact->inexact x) 100.0)) 100.0))

(def (build-repair-receipt-obj (info : :list))
  (let* ((accepted? (cdr (assq 'accepted? info)))
         (repairs (cdr (assq 'repairs info)))
         (ckpt-step (cdr (assq 'ckpt-step info)))
         (prefix-str (cdr (assq 'prefix-preserved info)))
         (suffix-str (cdr (assq 'repaired-suffix info)))
         (violations (cdr (assq 'violations info)))
         (plen (cdr (assq 'plen info)))
         (rec-toks (cdr (assq 'recompute-toks info)))
         (n-gen (cdr (assq 'n-gen info)))
         (cow-copy (cdr (assq 'cow-copy-blocks info)))
         (check-ms (cdr (assq 'check-ms info)))
         (restore-ms (cdr (assq 'restore-ms info)))
         (recompute-ms (cdr (assq 'recompute-ms info)))
         (release-ms (cdr (assq 'release-ms info)))
         (sse-tx-pair (assq 'sse-transactional info))
         (sse-tx? (and sse-tx-pair (cdr sse-tx-pair) #t))
         (sse-disc-pair (assq 'sse-discarded-tokens info))
         (sse-disc (if sse-disc-pair (cdr sse-disc-pair) 0))
         (finv-pair (assq 'fact-invalidations info))
         (finv-cnt (if finv-pair (cdr finv-pair) 0))
         (extw-pair (assq 'external-writes-preserved info))
         (extw-cnt (if extw-pair (cdr extw-pair) 0))
         (cut-pair (assq 'cut-policy info))
         (cut-pol (if (and cut-pair (symbol? (cdr cut-pair))) (symbol->string (cdr cut-pair)) "keep"))
         (keep-pol? (string=? cut-pol "keep"))
         (saved-resubmit (if (and keep-pol? (fx> repairs 0)) (fxmax 0 (fx+ plen ckpt-step)) 0))
         (saved-prefix (if (and keep-pol? (fx> repairs 0)) ckpt-step 0))
         (v-objs (map (lambda (v)
                        (hash ("rule" (cdr (assq 'rule v)))
                              ("offending" (cdr (assq 'offending v)))
                              ("rollback_to_step" (cdr (assq 'rollback-step v)))))
                      violations)))
    (hash ("accepted" accepted?)
          ("repairs_executed" repairs)
          ("cut_policy" cut-pol)
          ("checkpoint_step" ckpt-step)
          ("validated_prefix_preserved" prefix-str)
          ("repaired_suffix" suffix-str)
          ("violations_caught" v-objs)
          ("prompt_tokens" plen)
          ("completion_tokens" n-gen)
          ("tokens_recomputed" rec-toks)
          ("tokens_saved_vs_resubmit" saved-resubmit)
          ("tokens_saved_vs_prefix_cache" saved-prefix)
          ("cow_copy_blocks" cow-copy)
          ("sse_transactional" sse-tx?)
          ("sse_discarded_tokens" sse-disc)
          ("fact_invalidations" finv-cnt)
          ("external_writes_preserved" extw-cnt)
          ("cost_ms" (hash ("check" (round2 check-ms))
                           ("restore" (round2 restore-ms))
                           ("recompute" (round2 recompute-ms))
                           ("release" (round2 release-ms))))
          ("external_write_policy"
           "inference_rollback_only_external_writes_require_idempotent_receipts"))))
