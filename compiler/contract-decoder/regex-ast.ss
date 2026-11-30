;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Byte-Range Algebra, Canonical JSON Serializer, Regex AST Constructors,
;;; and UTF-8 Byte-Level Regular Expression Parser for `compiler/contract-decoder`.
;;; Pure zero-external-dependency module shared by `dfa-compiler.ss` and
;;; `kontinuum-serve`.

(export string->utf8-bytes
        sort-list
        dedup-sorted-fixnums
        json-escape-string
        canonical-json-string
        %hget
        normalize-ranges
        invert-ranges
        intersect-ranges
        re-empty
        re-ranges
        re-byte
        re-seq
        re-alt
        re-star
        re-plus
        re-opt
        re-repeat
        re-literal
        parse-regex-string)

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
