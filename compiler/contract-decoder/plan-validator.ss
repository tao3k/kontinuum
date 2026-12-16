;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Source-of-Truth Semantic Tool-Plan Contract Validator & Contextual
;;; Repair Digit-Rule Planner (`compiler/contract-decoder/plan-validator.ss`):
;;;   Pure Gerbil v0.19 typed module shared directly by both the Yuanxu compiler
;;;   domain (`compiler/contract-decoder/`) and the live Actor-Fanout server
;;;   (`server/plan-repair.ss`). Zero HTTP/FFI coupling, zero `Any` types.

(import :std/encoding/json
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops str-trim) :std/sync/atomic)

(export (struct-out plan-contract)
        parse-plan-contract
        clause-boundary-piece?
        extract-quote-ids
        extract-budget-numbers
        extract-tool-names
        validate-plan-text
        make-contextual-rule
        compute-contextual-banned-digits plan-validator-fault-count reset-plan-validator-fault-count!)
(def *plan-validator-fault-count* (make-atomic-fxbox 0)) (def (plan-validator-fault-count) => :fixnum (atomic-fxbox-ref *plan-validator-fault-count* (memory-order acquire))) (def (reset-plan-validator-fault-count!) => :void (atomic-fxbox-set! *plan-validator-fault-count* 0 (memory-order release)) (void)) (def (%plan-validator-record-fault-false! _e) => :boolean (atomic-fxbox-fetch-add! *plan-validator-fault-count* 1 (memory-order acquire-release)) #f)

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

(def %pv-json-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (%pv-json-get obj (key : :string))
  (if (hash-table? obj)
    (let ((v (hash-get obj key)))
      (if (void? v) #f v))
    #f))

(def (%pv-strict-json-object-valid? (text : :string))
  => :boolean
  (with-catch
    %plan-validator-record-fault-false!
    (lambda ()
      (hash-table? (string->json text %pv-json-opts)))))

(def (%pv-str-contains? (haystack : :string) (needle : :string))
  => :boolean
  (let ((hl (string-length haystack))
        (nl (string-length needle)))
    (cond
     ((fx= nl 0) #t)
     ((fx> nl hl) #f)
     (else
      (let ((lim (fx- hl nl)))
        (let lp ((i 0 :- :fixnum))
          => :boolean
          (cond
           ((fx> i lim) #f)
           ((let ck ((k 0 :- :fixnum))
              => :boolean
              (cond
               ((fx>= k nl) #t)
               ((char=? (string-ref haystack (fx+ i k)) (string-ref needle k)) (ck (fx+ k 1)))
               (else #f)))
            #t)
           (else (lp (fx+ i 1))))))))))

(def (%pv-str-prefix? (s : :string) (pre : :string))
  => :boolean
  (string-prefix? pre s))

(def (%pv-str-suffix? (s : :string) (suf : :string))
  => :boolean
  (let ((sl (string-length s))
        (fl (string-length suf)))
    (string-suffix? suf s)))

(def (%pv-ascii-downcase (s : :string)) => :string (string-downcase s))

(def (%pv-ascii-upcase (s : :string)) => :string (string-upcase s))

(def (%pv-string-contains-ci? (hay : :string) (needle : :string))
  => :boolean
  (and (fx> (string-length needle) 0)
       (%pv-str-contains? (%pv-ascii-downcase hay) (%pv-ascii-downcase needle))))

(def (%pv-ensure-string-list x)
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
    (let* ((tools (%pv-ensure-string-list (%pv-json-get obj "allowed_tools")))
           (quotes (%pv-ensure-string-list (%pv-json-get obj "valid_quote_ids")))
           (mb (%pv-json-get obj "max_budget"))
           (max-budget (and (real? mb) (finite? mb) (> mb 0) mb))
           (forb (%pv-ensure-string-list (%pv-json-get obj "forbidden_tokens")))
           (mr-raw (%pv-json-get obj "max_repairs"))
           (max-rep (if (and (fixnum? mr-raw) (fx> mr-raw 0)) (fxmin 6 mr-raw) 2))
           (strict-json? (eq? (%pv-json-get obj "strict_json_lines") #t))
           (watch-facts (%pv-ensure-string-list (%pv-json-get obj "watch_facts")))
           (live-raw (%pv-json-get obj "use_live_facts"))
           (use-live? (if (boolean? live-raw) live-raw #t))
           (cp-raw (%pv-json-get obj "cut_policy"))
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
  (or (%pv-str-contains? piece "\n")
      (%pv-str-contains? piece "}")))

(def (%pv-member-ci? (s : :string) (lst :~ (list-of? string?) :- :list))
  => :boolean
  (let ((sl (%pv-ascii-downcase s)))
    (let lp ((xs lst :- :list))
      => :boolean
      (cond
       ((null? xs) #f)
       ((string=? sl (%pv-ascii-downcase (car xs))) #t)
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
  (let* ((low (%pv-ascii-downcase text))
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
             (let cmp ((k 0 :- :fixnum)) (or (fx>= k kl) (and (char=? (string-ref low (fx+ i k)) (string-ref key k)) (cmp (fx+ k 1))))))))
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
  (let* ((low (%pv-ascii-downcase text))
         (n (string-length low)))
    (def (ident-char? c)
      => :boolean
      (or (char-alphabetic? c) (char-numeric? c) (char=? c #\_) (char=? c #\-)))
    (def (match-at? (i :- :fixnum) (key :- :string))
      => :boolean
      (let ((kl (string-length key)))
        (and (fx<= (fx+ i kl) n)
             (let cmp ((k 0 :- :fixnum)) (or (fx>= k kl) (and (char=? (string-ref low (fx+ i k)) (string-ref key k)) (cmp (fx+ k 1))))))))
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

(def (%pv-capitalize-first (s : :string))
  => :string
  (if (fx= (string-length s) 0) s
    (string-append (string (char-upcase (string-ref s 0)))
                   (%pv-ascii-downcase (substring s 1 (string-length s))))))

(def (%pv-ban-variants (s : :string))
  => :list
  (let* ((lo (%pv-ascii-downcase s))
         (up (%pv-ascii-upcase s))
         (cap (%pv-capitalize-first s))
         (base (list s lo up cap)))
    (let lp ((xs base :- :list) (acc '() :- :list))
      => :list
      (if (null? xs) (reverse acc)
        (lp (cdr xs)
            (if (or (fx= (string-length (car xs)) 0) (member (car xs) acc))
              acc
              (cons (car xs) acc)))))))

(def (%pv-trim-ascii (s : :string)) => :string (str-trim s))

(def (%pv-split-lines (text : :string))
  => :list
  (let ((n (string-length text)))
    (let lp ((i 0 :- :fixnum) (start 0 :- :fixnum) (acc '() :- :list))
      => :list
      (cond
       ((fx>= i n) (reverse (cons (substring text start n) acc)))
       ((char=? (string-ref text i) #\newline)
        (lp (fx+ i 1) (fx+ i 1) (cons (substring text start i) acc)))
       (else (lp (fx+ i 1) start acc))))))

(def (%pv-check-strict-json-lines (text : :string))
  (let lp ((ls (%pv-split-lines text) :- :list))
    (cond
     ((null? ls) #f)
     (else
      (let ((line (%pv-trim-ascii (car ls))))
        (cond
         ((fx= (string-length line) 0) (lp (cdr ls)))
         ((and (pair? (cdr ls)) (not (%pv-strict-json-object-valid? line)))
          (cons #f `((rule . "invalid_json_syntax")
                     (offending . ,line)
                     (bans . ("$" "\\$" "\\")))))
         ((and (%pv-str-contains? line "}") (not (%pv-strict-json-object-valid? line)))
          (cons #f `((rule . "invalid_json_syntax")
                     (offending . ,line)
                     (bans . ("$" "\\$" "\\")))))
         ((and (null? (cdr ls))
               (not (%pv-str-contains? line "}"))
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
       (and c.strict-json-lines? (%pv-check-strict-json-lines text))
       (let lp ((fs c.forbidden-tokens :- :list))
         (cond
          ((null? fs) #f)
          ((%pv-string-contains-ci? text (car fs))
           (cons #f `((rule . "forbidden_token")
                      (offending . ,(car fs))
                      (bans . ,(%pv-ban-variants (car fs))))))
          (else (lp (cdr fs)))))
       (and (pair? c.allowed-tools)
            (let lp ((ts (extract-tool-names text) :- :list))
              (cond
               ((null? ts) #f)
               ((not (%pv-member-ci? (car ts) c.allowed-tools))
                (cons #f `((rule . "disallowed_tool")
                           (offending . ,(car ts))
                           (bans . ,(%pv-ban-variants (car ts))))))
               (else (lp (cdr ts))))))
       (and (pair? c.valid-quote-ids)
            (let lp ((qs (extract-quote-ids text) :- :list))
              (cond
               ((null? qs) #f)
               ((not (%pv-member-ci? (car qs) c.valid-quote-ids))
                (cons #f `((rule . "stale_quote_id")
                           (offending . ,(car qs))
                           (bans . ,(%pv-ban-variants (car qs))))))
               (else (lp (cdr qs))))))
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

(def (make-contextual-rule (violation : :list) (contract : plan-contract))
  => (Maybe :list)
  (using (c contract :- plan-contract)
    (let ((rule-p (assq 'rule violation))
          (off-p (assq 'offending violation))
          (vq-pair (assq 'valid-quotes violation)))
      (if (not (and rule-p (string? (cdr rule-p)) off-p (string? (cdr off-p))))
        #f
        (let ((rule (:- (cdr rule-p) :string))
              (off (:- (cdr off-p) :string)))
          (cond
           ((or (string=? rule "stale_quote_id")
                (string=? rule "live_fact_invalidated")
                (string=? rule "live_fact_budget_exceeded")
                (string=? rule "live_fact_stale_version"))
            (let ((live-qs (and vq-pair (pair? (cdr vq-pair)) (cdr vq-pair))))
              (list 'stale-quote off (or live-qs c.valid-quote-ids))))
           ((string=? rule "budget_exceeded")
            (if (and c.max-budget (finite? c.max-budget) (> c.max-budget 0))
              (list 'budget-exceeded off c.max-budget)
              #f))
           (else #f)))))))

(def (%pv-trailing-quote-digits (tail : :string))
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

(def (%pv-trailing-budget-digits (tail : :string))
  => (Maybe :string)
  (let* ((low (%pv-ascii-downcase tail))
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
                (if (or (%pv-str-suffix? pre "\"price\"")
                        (%pv-str-suffix? pre "\"cost\"")
                        (%pv-str-suffix? pre "\"amount\"")
                        (%pv-str-suffix? pre "price")
                        (%pv-str-suffix? pre "cost")
                        (%pv-str-suffix? pre "amount")
                        (%pv-str-suffix? pre "$"))
                  digits
                  #f)))))))))

(def (%pv-quote-digit-tail (q : :string))
  => :string
  (if (and (fx> (string-length q) 2) (char=? (string-ref q 1) #\-))
    (substring q 2 (string-length q))
    q))

(def (%pv-add-unique-digit (d : :fixnum) (acc : :list))
  => :list
  (if (and (fx>= d 0) (fx<= d 10) (not (memv d acc)))
    (cons d acc)
    acc))

(def (compute-contextual-banned-digits (rules : :list) (tail : :string))
  => :list
  (if (null? rules)
    '()
    (let ((q-cur (%pv-trailing-quote-digits tail))
          (b-cur (%pv-trailing-budget-digits tail))
          (allow-digits '())
          (banned '()))
      (for-each
        (lambda (r)
          (cond
           ((and (pair? r) (eq? (car r) 'stale-quote) q-cur
                 (pair? (cdr r)) (pair? (cddr r))
                 (string? (cadr r)) (list? (caddr r)))
            (let* ((off-d (%pv-quote-digit-tail (cadr r)))
                   (valids (map %pv-quote-digit-tail (caddr r)))
                   (clen (string-length q-cur)))
              (if (pair? valids)
                (let ((allowed '()))
                  (for-each
                    (lambda ((vd :- :string))
                      (when (and (fx> (string-length vd) clen)
                                 (%pv-str-prefix? vd q-cur))
                        (let ((ch (string-ref vd clen)))
                          (when (char-numeric? ch)
                            (set! allowed (%pv-add-unique-digit (fx- (char->integer ch) 48) allowed))))))
                    valids)
                  (if (pair? allowed)
                    (for-each (lambda ((d :- :fixnum))
                                (set! allow-digits (%pv-add-unique-digit d allow-digits)))
                              allowed)
                    (when (member q-cur valids)
                      (let ban-d ((d 0 :- :fixnum))
                        (when (fx< d 10)
                          (set! banned (%pv-add-unique-digit d banned))
                          (ban-d (fx+ d 1)))))))
                (when (and (fx< clen (string-length off-d))
                           (%pv-str-prefix? off-d q-cur))
                  (let ((ch (string-ref off-d clen)))
                    (when (char-numeric? ch)
                      (set! banned (%pv-add-unique-digit (fx- (char->integer ch) 48) banned))))))))
           ((and (pair? r) (eq? (car r) 'budget-exceeded) b-cur
                 (pair? (cdr r)) (pair? (cddr r))
                 (string? (cadr r)) (real? (caddr r))
                 (finite? (caddr r)) (> (caddr r) 0))
            (let* ((off-raw (cadr r))
                   (max-b (caddr r))
                   (max-int (inexact->exact (floor max-b)))
                   (max-str (number->string max-int))
                   (clen (string-length b-cur))
                   (olen (string-length off-raw)))
              (when (and (fx= clen 0) (%pv-str-suffix? tail ":"))
                (set! banned (%pv-add-unique-digit 10 banned)))
              (when (and (fx= clen 0) (fx> olen 0) (char-numeric? (string-ref off-raw 0)))
                (let ((o0 (string-ref off-raw 0))
                      (m0 (string-ref max-str 0)))
                  (when (or (fx> olen (string-length max-str))
                            (and (fx= olen (string-length max-str)) (char>? o0 m0)))
                    (set! banned (%pv-add-unique-digit (fx- (char->integer o0) 48) banned)))))
              (when (and (fx> clen 0) (fx< clen olen) (%pv-str-prefix? off-raw b-cur))
                (let ((ch (string-ref off-raw clen)))
                  (when (char-numeric? ch)
                    (set! banned (%pv-add-unique-digit (fx- (char->integer ch) 48) banned)))))
              (let lp ((d 0 :- :fixnum))
                (when (fx< d 10)
                  (let* ((cand (string-append b-cur (string (integer->char (fx+ 48 d)))))
                         (val (string->number cand)))
                    (when (and val (> val max-b))
                      (set! banned (%pv-add-unique-digit d banned))))
                  (lp (fx+ d 1))))
              (when (and (fx= clen 0) (%pv-str-suffix? tail ":"))
                (let* ((max-d0 (fx- (char->integer (string-ref max-str 0)) 48))
                       (hi-d0 (if (fx< max-int 10) max-d0 9)))
                  (let lp2 ((d 1 :- :fixnum))
                    (when (fx<= d hi-d0)
                      (unless (memv d banned)
                        (set! allow-digits (%pv-add-unique-digit d allow-digits)))
                      (lp2 (fx+ d 1))))))))))
        rules)
      (cond
       ((pair? allow-digits) (cons 'allow allow-digits))
       ((pair? banned) (cons 'ban banned))
       (else '())))))
