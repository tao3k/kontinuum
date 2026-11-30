;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Byte-Level Regular Expression & JSON Schema -> C11 `kont_dfa_t` Compiler
;;; for `compiler/contract-decoder` and `kontinuum-serve` (Foundation A, RFC 0002).
;;;
;;; Compiles standard OpenAI `response_format` contracts:
;;;   - `{"type": "text"}`         -> unconstrained (#f)
;;;   - `{"type": "json_object"}`  -> RFC 8259 bounded-depth JSON Object Byte DFA
;;;   - `{"type": "json_schema", "json_schema": {"name": ..., "schema": ...}}`
;;;                                -> exact JSON Schema Byte DFA
;;;   - `{"type": "regex", "pattern": "..."}`
;;;                                -> exact Byte-Level Regex DFA
;;;
;;; Pipeline:
;;;   Schema/Regex -> Byte-Range Regex AST -> Thompson NFA ->
;;;   Byte Equivalence Classes -> Subset Construction -> Reverse-BFS Liveness
;;;   Pruning (dead-state free) -> C11 `kont_dfa_t*` with lazy per-state 152k
;;;   BPE vocabulary bitset masks.

(import :tao3k/kontinuum/csrc/ffi)

(export (struct-out response-format-spec)
        canonical-json-string
        make-json-lines-rf-spec
        parse-response-format
        parse-regex-string
        json-schema->regex
        compile-regex->c-dfa
        compile-response-format->c-dfa)

(def %max-dfa-states 4096)

;;; Immutable parsed OpenAI `response_format` specification.
(defstruct response-format-spec
  ((kind    : :symbol)   ; 'json-object | 'json-schema | 'regex
   (key     : :string)   ; canonical deterministic key (MergeKey & DFA cache)
   (payload : :t))       ; schema hash-table, regex string, or #f
  final: #t)

;;; -------------------------------------------------------------------------
;;; Small Zero-Dependency Utilities (UTF-8 Bytes, Sorting, Canonical JSON)
;;; -------------------------------------------------------------------------

(def (string->utf8-bytes (s : :string))
  => :list
  (let ((n (string-length s)))
    (let lp ((i 0 :- :fixnum) (acc '() :- :list))
      => :list
      (if (fx>= i n)
        (reverse acc)
        (let ((cp (char->integer (string-ref s i))))
          (cond
           ((fx< cp #x80)
            (lp (fx+ i 1) (cons cp acc)))
           ((fx< cp #x800)
            (lp (fx+ i 1)
                (cons (fxior #x80 (fxand cp #x3F))
                      (cons (fxior #xC0 (fxarithmetic-shift-right cp 6)) acc))))
           ((fx< cp #x10000)
            (lp (fx+ i 1)
                (cons (fxior #x80 (fxand cp #x3F))
                      (cons (fxior #x80 (fxand (fxarithmetic-shift-right cp 6) #x3F))
                            (cons (fxior #xE0 (fxarithmetic-shift-right cp 12)) acc)))))
           (else
            (lp (fx+ i 1)
                (cons (fxior #x80 (fxand cp #x3F))
                      (cons (fxior #x80 (fxand (fxarithmetic-shift-right cp 6) #x3F))
                            (cons (fxior #x80 (fxand (fxarithmetic-shift-right cp 12) #x3F))
                                  (cons (fxior #xF0 (fxarithmetic-shift-right cp 18)) acc))))))))))))

(def (sort-list (xs : :list) (less? : :procedure))
  => :list
  (def (merge a b)
    (cond
     ((null? a) b)
     ((null? b) a)
     ((less? (car b) (car a)) (cons (car b) (merge a (cdr b))))
     (else (cons (car a) (merge (cdr a) b)))))
  (def (msort lst len)
    (if (fx<= len 1)
      lst
      (let* ((mid (fxarithmetic-shift-right len 1))
             (left (let take ((k mid) (l lst) (acc '()))
                     (if (fx<= k 0) (reverse acc) (take (fx- k 1) (cdr l) (cons (car l) acc)))))
             (right (let drop ((k mid) (l lst))
                      (if (fx<= k 0) l (drop (fx- k 1) (cdr l))))))
        (merge (msort left mid) (msort right (fx- len mid))))))
  (msort xs (length xs)))

(def (dedup-sorted-fixnums (xs : :list))
  => :list
  (let lp ((cur xs) (prev -1) (acc '()))
    (if (null? cur)
      (reverse acc)
      (let ((v (car cur)))
        (if (fx= v prev)
          (lp (cdr cur) prev acc)
          (lp (cdr cur) v (cons v acc)))))))

(def %hex-digits "0123456789abcdef")

(def (json-escape-string (s : :string))
  => :string
  (let ((n (string-length s))
        (out (open-output-string)))
    (write-char #\" out)
    (let lp ((i 0 :- :fixnum))
      (when (fx< i n)
        (let* ((c (string-ref s i))
               (cp (char->integer c)))
          (cond
           ((char=? c #\") (display "\\\"" out))
           ((char=? c #\\) (display "\\\\" out))
           ((char=? c #\backspace) (display "\\b" out))
           ((fx= cp 12) (display "\\f" out))
           ((char=? c #\newline) (display "\\n" out))
           ((char=? c #\return) (display "\\r" out))
           ((char=? c #\tab) (display "\\t" out))
           ((fx< cp 32)
            (display "\\u00" out)
            (write-char (string-ref %hex-digits (fxarithmetic-shift-right cp 4)) out)
            (write-char (string-ref %hex-digits (fxand cp 15)) out))
           (else (write-char c out))))
        (lp (fx+ i 1))))
    (write-char #\" out)
    (get-output-string out)))

(def (%any->string x)
  => :string
  (cond
   ((string? x) x)
   ((symbol? x) (symbol->string x))
   ((number? x) (number->string x))
   (else (object->string x))))

(def (canonical-json-string obj)
  => :string
  (cond
   ((eq? obj #t) "true")
   ((eq? obj #f) "false")
   ((void? obj) "null")
   ((string? obj) (json-escape-string obj))
   ((number? obj) (number->string obj))
   ((list? obj)
    (let ((out (open-output-string)))
      (write-char #\[ out)
      (let lp ((xs obj) (first? #t))
        (when (pair? xs)
          (unless first? (write-char #\, out))
          (display (canonical-json-string (car xs)) out)
          (lp (cdr xs) #f)))
      (write-char #\] out)
      (get-output-string out)))
   ((hash-table? obj)
    (let* ((keys (sort-list (hash-keys obj)
                            (lambda (a b) (string<? (%any->string a) (%any->string b)))))
           (out (open-output-string)))
      (write-char #\{ out)
      (let lp ((ks keys) (first? #t))
        (when (pair? ks)
          (unless first? (write-char #\, out))
          (display (json-escape-string (%any->string (car ks))) out)
          (write-char #\: out)
          (display (canonical-json-string (hash-ref obj (car ks))) out)
          (lp (cdr ks) #f)))
      (write-char #\} out)
      (get-output-string out)))
   (else (json-escape-string (%any->string obj)))))

(def (%hget obj (k : :string))
  (if (hash-table? obj)
    (let ((v (hash-get obj k)))
      (if (void? v) #f v))
    #f))

;;; -------------------------------------------------------------------------
;;; Byte-Range Algebra & Regex AST Constructors
;;; -------------------------------------------------------------------------

(def (normalize-ranges (rs : :list))
  => :list
  (let* ((clamped
          (let lp ((xs rs) (acc '()))
            (if (null? xs) acc
              (let* ((p (car xs))
                     (lo (fxmax 0 (fxmin 255 (car p))))
                     (hi (fxmax 0 (fxmin 255 (cdr p)))))
                (lp (cdr xs) (if (fx<= lo hi) (cons (cons lo hi) acc) acc))))))
         (sorted (sort-list clamped (lambda (a b)
                                      (or (fx< (car a) (car b))
                                          (and (fx= (car a) (car b)) (fx< (cdr a) (cdr b))))))))
    (if (null? sorted)
      '()
      (let lp ((cur (cdr sorted)) (lo (caar sorted)) (hi (cdar sorted)) (acc '()))
        (if (null? cur)
          (reverse (cons (cons lo hi) acc))
          (let ((nlo (caar cur)) (nhi (cdar cur)))
            (if (fx<= nlo (fx+ hi 1))
              (lp (cdr cur) lo (fxmax hi nhi) acc)
              (lp (cdr cur) nlo nhi (cons (cons lo hi) acc)))))))))

(def (invert-ranges (rs : :list))
  => :list
  (let ((norm (normalize-ranges rs)))
    (let lp ((cur norm) (pos 0) (acc '()))
      (if (null? cur)
        (reverse (if (fx<= pos 255) (cons (cons pos 255) acc) acc))
        (let ((lo (caar cur)) (hi (cdar cur)))
          (lp (cdr cur) (fx+ hi 1)
              (if (fx< pos lo) (cons (cons pos (fx- lo 1)) acc) acc)))))))

(def (intersect-ranges (a : :list) (b : :list))
  => :list
  (let lp ((xs (normalize-ranges a)) (ys (normalize-ranges b)) (acc '()))
    (if (or (null? xs) (null? ys))
      (reverse acc)
      (let* ((alo (caar xs)) (ahi (cdar xs))
             (blo (caar ys)) (bhi (cdar ys))
             (lo (fxmax alo blo))
             (hi (fxmin ahi bhi))
             (acc2 (if (fx<= lo hi) (cons (cons lo hi) acc) acc)))
        (if (fx< ahi bhi)
          (lp (cdr xs) ys acc2)
          (lp xs (cdr ys) acc2))))))

(def (re-empty) '(empty))
(def (re-ranges rs) (list 'ranges (normalize-ranges rs)))
(def (re-byte (b : :fixnum)) (list 'ranges (list (cons b b))))

(def (re-seq . items)
  (let ((flat
         (let lp ((xs items) (acc '()))
           (if (null? xs) (reverse acc)
             (let ((x (car xs)))
               (cond
                ((eq? (car x) 'empty) (lp (cdr xs) acc))
                ((eq? (car x) 'seq) (lp (append (cdr x) (cdr xs)) acc))
                (else (lp (cdr xs) (cons x acc)))))))))
    (cond
     ((null? flat) (re-empty))
     ((null? (cdr flat)) (car flat))
     (else (cons 'seq flat)))))

(def (re-alt . items)
  (let ((flat
         (let lp ((xs items) (acc '()))
           (if (null? xs) (reverse acc)
             (let ((x (car xs)))
               (if (eq? (car x) 'alt)
                 (lp (append (cdr x) (cdr xs)) acc)
                 (lp (cdr xs) (cons x acc))))))))
    (cond
     ((null? flat) (re-empty))
     ((null? (cdr flat)) (car flat))
     (else (cons 'alt flat)))))

(def (re-star e) (if (eq? (car e) 'empty) e (list 'star e)))
(def (re-plus e) (if (eq? (car e) 'empty) e (list 'plus e)))
(def (re-opt e)  (if (eq? (car e) 'empty) e (list 'opt e)))

(def (re-repeat e (min-n : :fixnum) (max-n :? :fixnum))
  (when (and max-n (fx< max-n min-n))
    (error "invalid repeat bounds: max < min" min-n max-n))
  (let* ((req (let lp ((k min-n) (acc '()))
                (if (fx<= k 0) acc (lp (fx- k 1) (cons e acc)))))
         (tail (cond
                ((not max-n) (list (re-star e)))
                ((fx<= max-n min-n) '())
                (else
                 (let lp ((k (fx- max-n min-n)) (acc '()))
                   (if (fx<= k 0) acc (lp (fx- k 1) (cons (re-opt e) acc))))))))
    (apply re-seq (append req tail))))

(def (re-literal (s : :string))
  (let ((bs (string->utf8-bytes s)))
    (if (null? bs)
      (re-empty)
      (apply re-seq (map re-byte bs)))))

;;; -------------------------------------------------------------------------
;;; Standard Regex String Parser (Byte-Level UTF-8)
;;; -------------------------------------------------------------------------

(def %digit-ranges '((48 . 57)))
(def %word-ranges  '((48 . 57) (65 . 90) (95 . 95) (97 . 122)))
(def %space-ranges '((9 . 13) (32 . 32)))
(def %dot-ranges   '((0 . 9) (11 . 12) (14 . 255)))
;; Printable ASCII safe inside an unescaped RFC 8259 JSON string (excludes " and \).
(def %json-safe-dot-ranges '((32 . 33) (35 . 91) (93 . 126)))

(def (parse-regex-string (pattern : :string) (json-str-safe? : :boolean := #f))
  (let* ((bytes (list->vector (string->utf8-bytes pattern)))
         (n (vector-length bytes))
         (start (if (and (fx> n 0) (fx= (vector-ref bytes 0) 94)) 1 0))
         (end   (if (and (fx> n start) (fx= (vector-ref bytes (fx- n 1)) 36)
                         (not (and (fx>= (fx- n 2) start) (fx= (vector-ref bytes (fx- n 2)) 92))))
                  (fx- n 1)
                  n))
         (pos start))
    (def (clamp-json rs)
      (if json-str-safe? (intersect-ranges rs %json-safe-dot-ranges) rs))
    (def (peek) (if (fx< pos end) (vector-ref bytes pos) -1))
    (def (next!)
      (if (fx< pos end)
        (let ((b (vector-ref bytes pos)))
          (set! pos (fx+ pos 1))
          b)
        -1))
    (def (parse-escape-ranges)
      (let ((c (next!)))
        (when (fx< c 0) (error "dangling backslash in regex"))
        (cond
         ((fx= c 100) %digit-ranges)                              ; \d
         ((fx= c 68)  (clamp-json (invert-ranges %digit-ranges))) ; \D
         ((fx= c 119) %word-ranges)                               ; \w
         ((fx= c 87)  (clamp-json (invert-ranges %word-ranges)))  ; \W
         ((fx= c 115) (clamp-json %space-ranges))                 ; \s
         ((fx= c 83)  (clamp-json (invert-ranges %space-ranges))) ; \S
         ((fx= c 110) '((10 . 10)))                               ; \n
         ((fx= c 114) '((13 . 13)))                               ; \r
         ((fx= c 116) '((9 . 9)))                                 ; \t
         (else (list (cons c c))))))
    (def (parse-char-class)
      (let ((neg? (if (fx= (peek) 94) (begin (next!) #t) #f)))
        (let lp ((first? #t) (acc '()))
          (let ((b (peek)))
            (cond
             ((fx< b 0) (error "unterminated character class in regex"))
             ((and (not first?) (fx= b 93))
              (next!)
              (re-ranges (if neg? (clamp-json (invert-ranges acc)) acc)))
             (else
              (let ((item-rs
                     (if (fx= b 92)
                       (begin (next!) (parse-escape-ranges))
                       (begin (next!) (list (cons b b))))))
                (if (and (fx= (length item-rs) 1)
                         (fx= (caar item-rs) (cdar item-rs))
                         (fx= (peek) 45) ; '-'
                         (fx< (fx+ pos 1) end)
                         (not (fx= (vector-ref bytes (fx+ pos 1)) 93)))
                  (begin
                    (next!) ; consume '-'
                    (let* ((lo (caar item-rs))
                           (hi-b (let ((nb (next!)))
                                   (if (fx= nb 92)
                                     (let ((er (parse-escape-ranges))) (caar er))
                                     nb))))
                      (when (fx< hi-b lo) (error "invalid char range in regex"))
                      (lp #f (cons (cons lo hi-b) acc))))
                  (lp #f (append item-rs acc))))))))))
    (def (parse-int)
      (let lp ((acc 0) (seen? #f))
        (let ((b (peek)))
          (if (and (fx>= b 48) (fx<= b 57))
            (begin (next!) (lp (fx+ (fx* acc 10) (fx- b 48)) #t))
            (if seen? acc #f)))))
    (def (parse-atom)
      (let ((b (peek)))
        (cond
         ((fx< b 0) #f)
         ((or (fx= b 124) (fx= b 41)) #f) ; '|' or ')'
         ((fx= b 40) ; '('
          (next!)
          ;; Support non-capturing `(?:...)`
          (when (and (fx= (peek) 63) (fx< (fx+ pos 1) end) (fx= (vector-ref bytes (fx+ pos 1)) 58))
            (next!) (next!))
          (let ((inner (parse-alt)))
            (unless (fx= (next!) 41) (error "unmatched '(' in regex"))
            inner))
         ((fx= b 91) ; '['
          (next!)
          (parse-char-class))
         ((fx= b 46) ; '.'
          (next!)
          (re-ranges (if json-str-safe? %json-safe-dot-ranges %dot-ranges)))
         ((fx= b 92) ; '\'
          (next!)
          (re-ranges (parse-escape-ranges)))
         (else
          (next!)
          (re-byte b)))))
    (def (parse-factor)
      (let ((atom (parse-atom)))
        (if (not atom)
          #f
          (let lp ((cur atom))
            (let ((b (peek)))
              (cond
               ((fx= b 42) (next!) (lp (re-star cur))) ; '*'
               ((fx= b 43) (next!) (lp (re-plus cur))) ; '+'
               ((fx= b 63) (next!) (lp (re-opt cur)))  ; '?'
               ((fx= b 123) ; '{m,n}'
                (let ((saved pos))
                  (next!)
                  (let ((m (parse-int)))
                    (cond
                     ((and m (fx= (peek) 125))
                      (next!)
                      (when (fx> m 64) (error "regex quantifier exceeds cap (64)"))
                      (lp (re-repeat cur m m)))
                     ((and m (fx= (peek) 44))
                      (next!)
                      (let ((mx (parse-int)))
                        (if (fx= (peek) 125)
                          (begin
                            (next!)
                            (when (and mx (fx< mx m))
                              (error "invalid regex quantifier bounds: max < min" m mx))
                            (when (or (fx> m 64) (and mx (fx> mx 64)))
                              (error "regex quantifier exceeds cap (64)"))
                            (lp (re-repeat cur m mx)))
                          (begin (set! pos saved) cur))))
                     (else (set! pos saved) cur)))))
               (else cur)))))))
    (def (parse-seq)
      (let lp ((acc '()))
        (let ((f (parse-factor)))
          (if f
            (lp (cons f acc))
            (apply re-seq (reverse acc))))))
    (def (parse-alt)
      (let ((first (parse-seq)))
        (let lp ((acc (list first)))
          (if (fx= (peek) 124) ; '|'
            (begin (next!) (lp (cons (parse-seq) acc)))
            (apply re-alt (reverse acc))))))
    (let ((ast (parse-alt)))
      (when (fx< pos end)
        (error "unexpected trailing token in regex" pos))
      ast)))

;;; -------------------------------------------------------------------------
;;; JSON Schema -> Byte-Range Regex AST Compiler (RFC 8259 Compliant)
;;; -------------------------------------------------------------------------

(def %re-ws (re-star (re-ranges '((9 . 10) (13 . 13) (32 . 32)))))

;; RFC 8259 JSON string character: printable ASCII (except " and \), valid escape,
;; or valid multi-byte UTF-8 sequence (2-, 3-, or 4-byte).
(def %re-utf8-cont (re-ranges '((#x80 . #xBF))))
(def %re-hex-digit (re-ranges '((48 . 57) (65 . 70) (97 . 102))))
(def %re-json-escape
  (re-seq (re-byte 92)
          (re-alt (re-ranges '((34 . 34) (47 . 47) (92 . 92) (98 . 98)
                               (102 . 102) (110 . 110) (114 . 114) (116 . 116)))
                  (re-seq (re-byte 117) %re-hex-digit %re-hex-digit %re-hex-digit %re-hex-digit))))

(def %re-json-str-char
  (re-alt (re-ranges '((32 . 33) (35 . 91) (93 . 126)))
          %re-json-escape
          (re-seq (re-ranges '((#xC2 . #xDF))) %re-utf8-cont)
          (re-seq (re-ranges '((#xE0 . #xEF))) %re-utf8-cont %re-utf8-cont)
          (re-seq (re-ranges '((#xF0 . #xF4))) %re-utf8-cont %re-utf8-cont %re-utf8-cont)))

(def %re-json-string
  (re-seq (re-byte 34) (re-star %re-json-str-char) (re-byte 34)))

(def (re-json-integer)
  (let ((d09 (re-ranges '((48 . 57))))
        (d19 (re-ranges '((49 . 57)))))
    (re-seq (re-opt (re-byte 45))
            (re-alt (re-byte 48) (re-seq d19 (re-star d09))))))

(def (re-json-number)
  (let ((d09 (re-ranges '((48 . 57)))))
    (re-seq (re-json-integer)
            (re-opt (re-seq (re-byte 46) (re-plus d09)))
            (re-opt (re-seq (re-ranges '((69 . 69) (101 . 101)))
                            (re-opt (re-ranges '((43 . 43) (45 . 45))))
                            (re-plus d09))))))

(def (re-json-boolean)
  (re-alt (re-literal "true") (re-literal "false")))

(def (re-json-null)
  (re-literal "null"))

(def (re-json-primitive)
  (re-alt %re-json-string (re-json-number) (re-json-boolean) (re-json-null)))

(def (re-json-any-array (elem-re : :list))
  (re-seq (re-byte 91) %re-ws
          (re-opt (re-seq elem-re
                          (re-star (re-seq %re-ws (re-byte 44) %re-ws elem-re))))
          %re-ws (re-byte 93)))

(def (re-json-any-object (val-re : :list))
  (let ((pair-re (re-seq %re-json-string %re-ws (re-byte 58) %re-ws val-re)))
    (re-seq (re-byte 123) %re-ws
            (re-opt (re-seq pair-re
                            (re-star (re-seq %re-ws (re-byte 44) %re-ws pair-re))))
            %re-ws (re-byte 125))))

;;; Bounded-depth RFC 8259 JSON Object grammar (supports nested objects & arrays).
(def (re-json-object-grammar (depth : :fixnum := 2))
  (def (val-at (d : :fixnum))
    (if (fx<= d 0)
      (re-json-primitive)
      (let ((sub (val-at (fx- d 1))))
        (re-alt (re-json-primitive)
                (re-json-any-array sub)
                (re-json-any-object sub)))))
  (re-json-any-object (val-at (fxmax 0 (fx- depth 1)))))

;;; Strict single-line RFC 8259 JSONL (NDJSON) grammar: one or more single-line
;;; JSON objects separated by `\n` (no embedded newlines inside an object).
(def (re-json-lines-grammar)
  (let* ((inline-ws (re-star (re-byte 32)))
         (prim (re-json-primitive))
         (pair-re (re-seq %re-json-string inline-ws (re-byte 58) inline-ws prim))
         (line-obj (re-seq (re-byte 123) inline-ws
                           (re-opt (re-seq pair-re
                                           (re-star (re-seq inline-ws (re-byte 44) inline-ws pair-re))))
                           inline-ws (re-byte 125))))
    (re-seq line-obj
            (re-star (re-seq (re-byte 10) line-obj))
            (re-opt (re-byte 10)))))

(def (make-json-lines-rf-spec)
  => response-format-spec
  (make-response-format-spec 'json-lines "json_lines:v1" #f))

(def (resolve-json-ref (root : :t) (ref-str : :string))
  (if (and (hash-table? root) (string? ref-str))
    (let* ((pfx1 "#/$defs/")
           (pfx2 "#/definitions/")
           (l1 (string-length pfx1))
           (l2 (string-length pfx2))
           (rn (string-length ref-str)))
      (cond
       ((and (fx> rn l1) (string=? (substring ref-str 0 l1) pfx1))
        (let ((defs (%hget root "$defs")))
          (and (hash-table? defs) (%hget defs (substring ref-str l1 rn)))))
       ((and (fx> rn l2) (string=? (substring ref-str 0 l2) pfx2))
        (let ((defs (%hget root "definitions")))
          (and (hash-table? defs) (%hget defs (substring ref-str l2 rn)))))
       (else #f)))
    #f))

(def (json-schema->regex (schema : :t) (root : :t := #f) (depth : :fixnum := 0))
  (when (fx> depth 12)
    (error "JSON schema nesting depth exceeds limit (12)"))
  (let ((root-s (or root schema)))
    (unless (hash-table? schema)
      (error "JSON schema node must be an object"))
    (let ((ref (%hget schema "$ref")))
      (cond
       ((string? ref)
        (let ((target (resolve-json-ref root-s ref)))
          (if target
            (json-schema->regex target root-s (fx+ depth 1))
            (error "unresolved $ref in JSON schema" ref))))
       ((eq? (%hget schema "nullable") #t)
        (let ((copy (hash-copy schema)))
          (hash-remove! copy "nullable")
          (re-alt (re-json-null) (json-schema->regex copy root-s (fx+ depth 1)))))
       (else
        (let ((has-const? (hash-key? schema "const"))
              (const-v (hash-get schema "const"))
              (enum-v  (%hget schema "enum"))
              (any-of  (or (%hget schema "anyOf") (%hget schema "oneOf")))
              (type-v  (%hget schema "type")))
          (cond
           (has-const?
            (re-literal (canonical-json-string const-v)))
           ((and (list? enum-v) (pair? enum-v))
            (apply re-alt (map (lambda (v) (re-literal (canonical-json-string v))) enum-v)))
           ((and (list? any-of) (pair? any-of))
            (apply re-alt (map (lambda (s) (json-schema->regex s root-s (fx+ depth 1))) any-of)))
           ((list? type-v)
            (apply re-alt
                   (map (lambda (tname)
                          (let ((copy (hash-copy schema)))
                            (hash-put! copy "type" tname)
                            (json-schema->regex copy root-s (fx+ depth 1))))
                        type-v)))
           ((equal? type-v "string")
            (let ((pat (%hget schema "pattern"))
                  (minl (%hget schema "minLength"))
                  (maxl (%hget schema "maxLength")))
              (when (and (integer? minl) (integer? maxl) (< maxl minl))
                (error "JSON schema string maxLength < minLength" minl maxl))
              (cond
               ((and (string? pat) (fx> (string-length pat) 0))
                (re-seq (re-byte 34) (parse-regex-string pat #t) (re-byte 34)))
               ((or (and (integer? minl) (> minl 0)) (and (integer? maxl) (>= maxl 0)))
                (let ((lo (if (and (integer? minl) (> minl 0)) (min 64 (inexact->exact minl)) 0))
                      (hi (and (integer? maxl) (>= maxl 0) (min 64 (inexact->exact maxl)))))
                  (re-seq (re-byte 34) (re-repeat %re-json-str-char lo hi) (re-byte 34))))
               (else %re-json-string))))
           ((equal? type-v "integer") (re-json-integer))
           ((equal? type-v "number")  (re-json-number))
           ((equal? type-v "boolean") (re-json-boolean))
           ((equal? type-v "null")    (re-json-null))
           ((equal? type-v "array")
            (let* ((items-s (%hget schema "items"))
                   (elem-re (if (hash-table? items-s)
                              (json-schema->regex items-s root-s (fx+ depth 1))
                              (re-json-primitive)))
                   (min-i (%hget schema "minItems"))
                   (max-i (%hget schema "maxItems")))
              (when (and (integer? min-i) (integer? max-i) (< max-i min-i))
                (error "JSON schema array maxItems < minItems" min-i max-i))
              (let ((lo (if (and (integer? min-i) (> min-i 0)) (min 16 (inexact->exact min-i)) 0))
                    (hi (and (integer? max-i) (>= max-i 0) (min 16 (inexact->exact max-i)))))
                (if (and (fx= lo 0) (not hi))
                  (re-json-any-array elem-re)
                  (let* ((sep-elem (re-seq %re-ws (re-byte 44) %re-ws elem-re))
                         (body (cond
                                ((and hi (fx= hi 0)) (re-empty))
                                ((fx= lo 0)
                                 (re-opt (re-seq elem-re
                                                 (re-repeat sep-elem 0 (and hi (fx- hi 1))))))
                                (else
                                 (re-seq elem-re
                                         (re-repeat sep-elem (fx- lo 1) (and hi (fx- hi 1))))))))
                    (re-seq (re-byte 91) %re-ws body %re-ws (re-byte 93)))))))
           ((or (equal? type-v "object") (hash-table? (%hget schema "properties")))
            (let ((props (%hget schema "properties"))
                  (addl  (%hget schema "additionalProperties")))
              (if (or (not (hash-table? props)) (fx= (hash-length props) 0))
                (if (hash-table? addl)
                  (re-json-any-object (json-schema->regex addl root-s (fx+ depth 1)))
                  (re-json-object-grammar 2))
                (let* ((req-raw (%hget schema "required"))
                       (req-list (if (list? req-raw)
                                   (filter (lambda (k) (and (string? k) (hash-key? props k))) req-raw)
                                   '()))
                       (opt-list (sort-list
                                   (filter (lambda (k) (and (string? k) (not (member k req-list))))
                                           (hash-keys props))
                                   string<?))
                       (mk-pair (lambda (k)
                                  (re-seq (re-literal (json-escape-string k))
                                          %re-ws (re-byte 58) %re-ws
                                          (json-schema->regex (hash-ref props k) root-s (fx+ depth 1)))))
                       (req-res (map mk-pair req-list))
                       (opt-res (map mk-pair opt-list))
                       (comma-re (re-seq %re-ws (re-byte 44) %re-ws))
                       (opt-tail (lambda (xs)
                                   (apply re-seq (map (lambda (p) (re-opt (re-seq comma-re p))) xs)))))
                  (cond
                   ((pair? req-res)
                    ;; Strictly O(m + k) linear AST: enforce ALL required fields, then optional fields.
                    (let ((req-body (apply re-seq
                                           (cons (car req-res)
                                                 (map (lambda (p) (re-seq comma-re p)) (cdr req-res))))))
                      (re-seq (re-byte 123) %re-ws req-body (opt-tail opt-res) %re-ws (re-byte 125))))
                   ((fx<= (length opt-res) 12)
                    ;; Strictly O(k^2) AST: empty or first present optional field + linear optional tail.
                    (let ((branches
                           (let lp ((cur opt-res) (acc (list (re-empty))))
                             (if (null? cur)
                               (reverse acc)
                               (lp (cdr cur)
                                   (cons (re-seq (car cur) (opt-tail (cdr cur))) acc))))))
                      (re-seq (re-byte 123) %re-ws (apply re-alt branches) %re-ws (re-byte 125))))
                   (else
                    (let ((any-pair (apply re-alt opt-res)))
                      (re-seq (re-byte 123) %re-ws
                              (re-opt (re-seq any-pair (re-star (re-seq comma-re any-pair))))
                              %re-ws (re-byte 125)))))))))
           (else (re-json-primitive)))))))))

;;; -------------------------------------------------------------------------
;;; Thompson NFA -> Equivalence Classes -> Subset Construction -> Live C11 DFA
;;; -------------------------------------------------------------------------

(def (build-thompson-nfa ast)
  ;; Each NFA state has:
  ;;   eps-v[s] : list of epsilon target states
  ;;   tr-v[s]  : #f or (cons ranges target-state)
  (let ((count 0)
        (cap 64)
        (eps-v (make-vector 64 '()))
        (tr-v  (make-vector 64 #f)))
      (def (ensure-cap! need)
        (when (fx>= need cap)
          (let* ((ncap (fx* cap 2))
                 (ne (make-vector ncap '()))
                 (nt (make-vector ncap #f)))
            (let lp ((i 0 :- :fixnum))
              (when (fx< i count)
                (vector-set! ne i (vector-ref eps-v i))
                (vector-set! nt i (vector-ref tr-v i))
                (lp (fx+ i 1))))
            (set! eps-v ne)
            (set! tr-v nt)
            (set! cap ncap))))
      (def (alloc-st!)
        (ensure-cap! count)
        (let ((id count))
          (set! count (fx+ count 1))
          (vector-set! eps-v id '())
          (vector-set! tr-v id #f)
          id))
      (def (add-eps! u v)
        (vector-set! eps-v u (cons v (vector-ref eps-v u))))
      (def (compile node)
        (let ((tag (car node)))
          (cond
           ((eq? tag 'empty)
            (let ((s (alloc-st!)) (e (alloc-st!)))
              (add-eps! s e)
              (cons s e)))
           ((eq? tag 'ranges)
            (let ((s (alloc-st!)) (e (alloc-st!)) (rs (cadr node)))
              (when (pair? rs)
                (vector-set! tr-v s (cons rs e)))
              (cons s e)))
           ((eq? tag 'seq)
            (let ((parts (map compile (cdr node))))
              (let lp ((cur parts))
                (when (and (pair? cur) (pair? (cdr cur)))
                  (add-eps! (cdar cur) (caadr cur))
                  (lp (cdr cur))))
              (cons (caar parts) (cdr (let last ((xs parts))
                                        (if (null? (cdr xs)) (car xs) (last (cdr xs))))))))
           ((eq? tag 'alt)
            (let ((s (alloc-st!)) (e (alloc-st!)))
              (for-each
                (lambda (sub)
                  (let ((p (compile sub)))
                    (add-eps! s (car p))
                    (add-eps! (cdr p) e)))
                (cdr node))
              (cons s e)))
           ((eq? tag 'star)
            (let ((s (alloc-st!)) (e (alloc-st!)) (p (compile (cadr node))))
              (add-eps! s (car p))
              (add-eps! s e)
              (add-eps! (cdr p) (car p))
              (add-eps! (cdr p) e)
              (cons s e)))
           ((eq? tag 'plus)
            (let ((s (alloc-st!)) (e (alloc-st!)) (p (compile (cadr node))))
              (add-eps! s (car p))
              (add-eps! (cdr p) (car p))
              (add-eps! (cdr p) e)
              (cons s e)))
           ((eq? tag 'opt)
            (let ((s (alloc-st!)) (e (alloc-st!)) (p (compile (cadr node))))
              (add-eps! s (car p))
              (add-eps! s e)
              (add-eps! (cdr p) e)
              (cons s e)))
           (else (error "unknown regex AST node" tag)))))
      (let ((se (compile ast)))
        (values count (car se) (cdr se) eps-v tr-v))))

(def (compute-byte-classes (nfa-n : :fixnum) (tr-v : :vector))
  ;; Partition [0..255] into disjoint intervals induced by all NFA range endpoints.
  (let ((pts (list 0 256)))
    (let lp ((i 0 :- :fixnum))
      (when (fx< i nfa-n)
        (let ((t (vector-ref tr-v i)))
          (when t
            (for-each
              (lambda (r)
                (set! pts (cons (car r) (cons (fx+ (cdr r) 1) pts))))
              (car t))))
        (lp (fx+ i 1))))
    (let ((uniq (dedup-sorted-fixnums (sort-list pts fx<))))
      (let lp ((cur uniq) (acc '()))
        (if (or (null? cur) (null? (cdr cur)))
          (reverse acc)
          (lp (cdr cur) (cons (cons (car cur) (fx- (cadr cur) 1)) acc)))))))

(def (ranges-contain-byte? (rs : :list) (b : :fixnum))
  => :boolean
  (let lp ((cur rs))
    (cond
     ((null? cur) #f)
     ((and (fx>= b (caar cur)) (fx<= b (cdar cur))) #t)
     (else (lp (cdr cur))))))

(def (compile-regex->c-dfa ast)
  (let-values (((nfa-n nfa-start nfa-accept eps-v tr-v) (build-thompson-nfa ast)))
    (let* ((classes (compute-byte-classes nfa-n tr-v))
           (vis (make-vector nfa-n 0))
           (gen 0)
           ;; Subset construction tables:
           (set->id (make-hash-table))
           (queue-sets (make-vector %max-dfa-states #f))
           (dfa-trans  (make-vector %max-dfa-states '())) ; list of (lo hi . to-id)
           (dfa-acc    (make-vector %max-dfa-states #f))
           (num-dfa    0)
           (qhead      0))
      (def (eps-closure (seeds : :list))
        (set! gen (fx+ gen 1))
        (let ((stack '())
              (res '()))
          (for-each
            (lambda (s)
              (when (not (fx= (vector-ref vis s) gen))
                (vector-set! vis s gen)
                (set! stack (cons s stack))))
            seeds)
          (let lp ()
            (when (pair? stack)
              (let ((u (car stack)))
                (set! stack (cdr stack))
                (set! res (cons u res))
                (for-each
                  (lambda (v)
                    (when (not (fx= (vector-ref vis v) gen))
                      (vector-set! vis v gen)
                      (set! stack (cons v stack))))
                  (vector-ref eps-v u)))
              (lp)))
          (sort-list res fx<)))
      (def (intern-set! (st-set : :list))
        (let ((existing (hash-get set->id st-set)))
          (if existing
            existing
            (begin
              (when (fx>= num-dfa %max-dfa-states)
                (error "compiled DFA exceeds max state budget" %max-dfa-states))
              (let ((id num-dfa))
                (set! num-dfa (fx+ num-dfa 1))
                (hash-put! set->id st-set id)
                (vector-set! queue-sets id st-set)
                (vector-set! dfa-acc id (if (memv nfa-accept st-set) #t #f))
                id)))))
      ;; Seed start state
      (let ((start-set (eps-closure (list nfa-start))))
        (intern-set! start-set)
        ;; BFS subset construction
        (let bfs ()
          (when (fx< qhead num-dfa)
            (let* ((u qhead)
                   (uset (vector-ref queue-sets u))
                   (edges '()))
              (set! qhead (fx+ qhead 1))
              (for-each
                (lambda (cls)
                  (let* ((lo (car cls))
                         (hi (cdr cls))
                         (moved
                          (let lp ((xs uset) (acc '()))
                            (if (null? xs) acc
                              (let ((tr (vector-ref tr-v (car xs))))
                                (lp (cdr xs)
                                    (if (and tr (ranges-contain-byte? (car tr) lo))
                                      (cons (cdr tr) acc)
                                      acc)))))))
                    (when (pair? moved)
                      (let* ((tgt-set (eps-closure moved))
                             (v (intern-set! tgt-set)))
                        (set! edges (cons (list lo hi v) edges))))))
                classes)
              (vector-set! dfa-trans u edges)
              (bfs))))
        ;; Reverse-BFS liveness pruning: retain ONLY states that can reach an accepting state!
        (let ((rev-adj (make-vector num-dfa '()))
              (live (make-vector num-dfa #f))
              (rstack '()))
          (let lp ((u 0 :- :fixnum))
            (when (fx< u num-dfa)
              (when (vector-ref dfa-acc u)
                (vector-set! live u #t)
                (set! rstack (cons u rstack)))
              (for-each
                (lambda (e)
                  (let ((v (caddr e)))
                    (vector-set! rev-adj v (cons u (vector-ref rev-adj v)))))
                (vector-ref dfa-trans u))
              (lp (fx+ u 1))))
          (let rbfs ()
            (when (pair? rstack)
              (let ((v (car rstack)))
                (set! rstack (cdr rstack))
                (for-each
                  (lambda (u)
                    (unless (vector-ref live u)
                      (vector-set! live u #t)
                      (set! rstack (cons u rstack))))
                  (vector-ref rev-adj v)))
              (rbfs)))
          (unless (vector-ref live 0)
            (error "compiled DFA has no valid accepting path"))
          ;; Compact live states to dense [0..live-count-1]
          (let ((remap (make-vector num-dfa -1))
                (live-count 0))
            (let lp ((u 0 :- :fixnum))
              (when (fx< u num-dfa)
                (when (vector-ref live u)
                  (vector-set! remap u live-count)
                  (set! live-count (fx+ live-count 1)))
                (lp (fx+ u 1))))
            (let* ((start-id (vector-ref remap 0))
                   (cdfa (c-kont-dfa-create live-count start-id)))
              (unless cdfa
                (error "failed to allocate C11 kont_dfa_t"))
              (let lp ((u 0 :- :fixnum))
                (when (fx< u num-dfa)
                  (let ((ru (vector-ref remap u)))
                    (when (fx>= ru 0)
                      (when (vector-ref dfa-acc u)
                        (c-kont-dfa-set-accept cdfa ru 1))
                      (for-each
                        (lambda (e)
                          (let ((rv (vector-ref remap (caddr e))))
                            (when (fx>= rv 0)
                              (c-kont-dfa-set-trans-range cdfa ru (car e) (cadr e) rv))))
                        (vector-ref dfa-trans u))))
                  (lp (fx+ u 1))))
              cdfa)))))))

;;; -------------------------------------------------------------------------
;;; OpenAI `response_format` Parsing & End-to-End Compilation
;;; -------------------------------------------------------------------------

(def (parse-response-format rf-obj)
  ;; Returns:
  ;;   #f                       -> unconstrained ("text" or omitted)
  ;;   response-format-spec     -> valid structured constraint
  ;;   raises error             -> malformed response_format (caller maps to HTTP 400)
  (cond
   ((or (not rf-obj) (void? rf-obj)) #f)
   ((not (hash-table? rf-obj))
    (error "response_format must be a JSON object"))
   (else
    (let ((t (%hget rf-obj "type")))
      (cond
       ((or (not t) (equal? t "text")) #f)
       ((equal? t "json_object")
        (make-response-format-spec 'json-object "json_object:v1" #f))
       ((equal? t "json_lines")
        (make-json-lines-rf-spec))
       ((equal? t "json_schema")
        (let* ((js (%hget rf-obj "json_schema"))
               (schema (if (hash-table? js)
                         (or (%hget js "schema") js)
                         (%hget rf-obj "schema"))))
          (unless (hash-table? schema)
            (error "response_format.json_schema.schema must be an object"))
          (make-response-format-spec
            'json-schema
            (string-append "json_schema:" (canonical-json-string schema))
            schema)))
       ((equal? t "regex")
        (let ((pat (or (%hget rf-obj "pattern") (%hget rf-obj "regex"))))
          (unless (and (string? pat) (fx> (string-length pat) 0))
            (error "response_format.pattern must be a non-empty string"))
          (make-response-format-spec
            'regex
            (string-append "regex:" pat)
            pat)))
       (else
        (error "unsupported response_format.type" t)))))))

(def (compile-response-format->c-dfa (spec : response-format-spec))
  (using (rf spec :- response-format-spec)
    (let ((ast (cond
                ((eq? rf.kind 'json-object)
                 (re-json-object-grammar 2))
                ((eq? rf.kind 'json-lines)
                 (re-json-lines-grammar))
                ((eq? rf.kind 'json-schema)
                 (json-schema->regex rf.payload rf.payload 0))
                ((eq? rf.kind 'regex)
                 (parse-regex-string rf.payload))
                (else
                 (error "unknown response-format-spec kind" rf.kind)))))
      (compile-regex->c-dfa ast))))
