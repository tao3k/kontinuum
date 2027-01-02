;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/reasoning/temporal-causality/epistemic-nodecode-clause-extractor
;;;
;;; Pure Lexical, Clause Parsing, Query-Span Alignment, & Structural Style
;;; Classification Helpers for `epistemic-nodecode-template-lifter.ss`.
;;; Strictly pure Reasoning Tier-3 SSOT: ZERO I/O, ZERO Regex, ZERO C/FFI.

(import :tao3k/kontinuum/std/lease/tight-causality-cold-convergence)

(export
  +nd-stop-words+
  +nd-internal-org-props+
  %ws? %word-char? %trim %strip-punct %downcase %upcase-first %sentence-case %title-case
  %find-sub %find-sub-ci %find-last-sub %split-lines %split-delim %tail-two-words %tokenize-words-ci
  %strip-lead-bullet %strip-lead-article %parse-body-clause-fields
  %insert-sorted-scored %insert-sorted-pos %word-count %ends-with-word-suffix?
  %query-subject-spans %align-query-key-text
  %infer-casing-mode %classify-kv-sep %classify-clause-sep %render-key %render-sep)

(declare (block) (standard-bindings) (extended-bindings))

(def +nd-stop-words+
  '("the" "and" "for" "are" "was" "were" "what" "which" "who" "how" "when" "where"
    "report" "state" "exact" "only" "concisely" "please" "give" "list" "show"
    "tell" "from" "with" "this" "that" "these" "those" "about" "into" "values"
    "value" "status" "of" "in" "on" "to" "by" "at" "is" "be" "as" "or" "an"))

(def +nd-internal-org-props+
  '("ID" "AFTER" "BEFORE" "VALID_FROM" "VALID_TO" "EMUU_STRATUM" "TENANT_DOMAIN"
    "SUPERSEDES" "SUPPORTS" "BRANCH" "MODE" "CUSTOM_ID"))

;; ============================================================================
;; 1. Pure String & Lexical Helpers (Zero I/O, Zero Regex)
;; ============================================================================

(def (%ws? (c : :char)) => :boolean
  (or (char=? c #\space) (char=? c #\tab) (char=? c #\newline) (char=? c #\return)))

(def (%word-char? (c : :char)) => :boolean
  (or (char-alphabetic? c) (char-numeric? c) (char=? c #\_) (char=? c #\-)))

(def (%trim (s : :string)) => :string
  (let* ((n (string-length s))
         (lo (let lp ((i 0)) (if (and (fx< i n) (%ws? (string-ref s i))) (lp (fx+ i 1)) i)))
         (hi (let lp ((j n)) (if (and (fx> j lo) (%ws? (string-ref s (fx- j 1)))) (lp (fx- j 1)) j))))
    (if (fx<= hi lo) "" (substring s lo hi))))

(def (%strip-punct (s : :string)) => :string
  (let* ((t (%trim s)) (n (string-length t)))
    (let lp ((j n))
      (if (and (fx> j 0)
               (let ((c (string-ref t (fx- j 1))))
                 (or (char=? c #\.) (char=? c #\,) (char=? c #\;) (char=? c #\:))))
        (lp (fx- j 1))
        (if (fx= j n) t (substring t 0 j))))))

(def (%downcase (s : :string)) => :string
  (let* ((n (string-length s)) (out (make-string n)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n) out)
      (string-set! out i (char-downcase (string-ref s i))))))

(def (%upcase-first (s : :string)) => :string
  (let ((n (string-length s)))
    (if (fx= n 0) ""
      (let ((c0 (string-ref s 0)))
        (if (char-lower-case? c0)
          (string-append (string (char-upcase c0)) (substring s 1 n))
          s)))))

(def (%sentence-case (s : :string)) => :string
  (let ((n (string-length s)))
    (if (fx= n 0) ""
      (let ((out (make-string n)))
        (string-set! out 0 (char-upcase (string-ref s 0)))
        (do ((i 1 (fx+ i 1))) ((fx>= i n) out)
          (string-set! out i (char-downcase (string-ref s i))))))))

(def (%title-case (s : :string)) => :string
  (let* ((n (string-length s)) (out (make-string n)))
    (let lp ((i 0) (new-w? #t))
      (if (fx>= i n) out
        (let ((c (string-ref s i)))
          (cond
            ((or (%ws? c) (char=? c #\/) (char=? c #\-))
             (string-set! out i c) (lp (fx+ i 1) #t))
            (new-w?
             (string-set! out i (char-upcase c)) (lp (fx+ i 1) #f))
            (else
             (string-set! out i (char-downcase c)) (lp (fx+ i 1) #f))))))))

(def (%find-sub (s : :string) (sub : :string) (start : :fixnum))
  (let ((n (string-length s)) (m (string-length sub)))
    (and (fx> m 0) (fx<= (fx+ start m) n)
         (let lp ((i start))
           (cond ((fx> (fx+ i m) n) #f)
                 ((let eq ((k 0))
                    (or (fx>= k m)
                        (and (char=? (string-ref s (fx+ i k)) (string-ref sub k)) (eq (fx+ k 1))))) i)
                 (else (lp (fx+ i 1))))))))

(def (%find-sub-ci (s : :string) (sub : :string) (start : :fixnum))
  (%find-sub (%downcase s) (%downcase sub) start))

(def (%find-last-sub (s : :string) (sub : :string))
  (let lp ((pos 0) (hit #f))
    (let ((p (%find-sub s sub pos))) (if p (lp (fx+ p 1) p) hit))))

(def (%split-lines (s : :string)) => :list
  (let ((n (string-length s)))
    (let lp ((i 0) (st 0) (acc '()))
      (cond ((fx>= i n) (reverse (cons (substring s st n) acc)))
            ((char=? (string-ref s i) #\newline)
             (lp (fx+ i 1) (fx+ i 1) (cons (substring s st i) acc)))
            (else (lp (fx+ i 1) st acc))))))

(def (%split-delim (s : :string) (delim : :string)) => :list
  (let ((dl (string-length delim)) (n (string-length s)))
    (let lp ((st 0) (acc '()))
      (let ((p (%find-sub s delim st)))
        (if (not p) (reverse (cons (substring s st n) acc))
          (lp (fx+ p dl) (cons (substring s st p) acc)))))))

(def (%tail-two-words (s : :string)) => :string
  (let* ((t (%strip-punct s)) (n (string-length t)))
    (let lp ((i (fx- n 1)) (sp 0))
      (cond ((fx< i 0) t)
            ((%ws? (string-ref t i))
             (if (fx>= sp 1) (substring t (fx+ i 1) n) (lp (fx- i 1) (fx+ sp 1))))
            (else (lp (fx- i 1) sp))))))

(def (%tokenize-words-ci (s : :string)) => :list
  (let* ((ls (%downcase s)) (n (string-length ls)))
    (let lp ((i 0) (acc '()))
      (if (fx>= i n)
        (reverse acc)
        (if (not (%word-char? (string-ref ls i)))
          (lp (fx+ i 1) acc)
          (let end ((j (fx+ i 1)))
            (if (and (fx< j n) (%word-char? (string-ref ls j)))
              (end (fx+ j 1))
              (let ((w (substring ls i j)))
                (lp j (if (and (fx>= (string-length w) 2) (not (member w +nd-stop-words+)))
                        (cons (cons w i) acc)
                        acc))))))))))

;; ============================================================================
;; 2. Clause Parsing & Query-Span Alignment Helpers
;; ============================================================================

(def (%strip-lead-bullet (s : :string)) => :string
  (let ((t (%trim s)))
    (cond
      ((and (fx>= (string-length t) 2)
            (or (char=? (string-ref t 0) #\-) (char=? (string-ref t 0) #\*))
            (char=? (string-ref t 1) #\space))
       (%trim (substring t 2 (string-length t))))
      (else t))))

(def (%strip-lead-article (s : :string)) => :string
  (let ((t (%trim s)))
    (let ((lt (%downcase t)))
      (cond
        ((and (fx> (string-length t) 4) (string=? (substring lt 0 4) "the "))
         (%trim (substring t 4 (string-length t))))
        ((and (fx> (string-length t) 2) (string=? (substring lt 0 2) "a "))
         (%trim (substring t 2 (string-length t))))
        (else t)))))

(def (%parse-body-clause-fields (raw : :string))
  (let* ((clean (%strip-punct (%strip-lead-bullet raw)))
         (cops  '(" is " " are " " was " " were " " = " ": ")))
    (let lp ((cs cops))
      (if (null? cs)
        #f
        (let* ((cop (car cs))
               (pos (%find-sub clean cop 0)))
          (if (not pos)
            (lp (cdr cs))
            (let* ((raw-lhs (%trim (substring clean 0 pos)))
                   (rhs     (%strip-punct (substring clean (fx+ pos (string-length cop))
                                                     (string-length clean))))
                   ;; If we matched a verbal copula (`is/are/was/were/=`) after `"Header: "`, trim header!
                   (lhs0    (if (not (string=? cop ": "))
                              (let ((cp (%find-last-sub raw-lhs ": ")))
                                (if cp (%trim (substring raw-lhs (fx+ cp 2) (string-length raw-lhs))) raw-lhs))
                              raw-lhs))
                   (lhs     (%strip-lead-article lhs0)))
              (if (and (fx> (string-length lhs) 0)
                       (fx<= (string-length lhs) 64)
                       (fx> (string-length rhs) 0)
                       (fx<= (string-length rhs) 48))
                (vector lhs (%tail-two-words lhs) rhs)
                #f))))))))

(def (%insert-sorted-scored (item : :pair) (xs : :list)) => :list
  ;; item = `(list score first-pos clause)` -> sort by score desc, first-pos asc
  (if (null? xs)
    (list item)
    (let ((h (car xs)))
      (if (or (fx> (car item) (car h))
              (and (fx= (car item) (car h)) (fx<= (cadr item) (cadr h))))
        (cons item xs)
        (cons h (%insert-sorted-scored item (cdr xs)))))))

(def (%insert-sorted-pos (item : :pair) (xs : :list)) => :list
  ;; sort by query mention offset ascending
  (if (null? xs)
    (list item)
    (let ((h (car xs)))
      (if (fx<= (cadr item) (cadr h))
        (cons item xs)
        (cons h (%insert-sorted-pos item (cdr xs)))))))

(def (%word-count (s : :string)) => :fixnum
  (let ((n (string-length s)))
    (let lp ((i 0) (in-w? #f) (c 0))
      (if (fx>= i n) c
        (if (%ws? (string-ref s i))
          (lp (fx+ i 1) #f c)
          (lp (fx+ i 1) #t (if in-w? c (fx+ c 1))))))))

(def (%ends-with-word-suffix? (whole : :string) (suf : :string)) => :boolean
  (let ((nw (string-length whole)) (ns (string-length suf)))
    (and (fx> ns 0) (fx> nw (fx+ ns 1))
         (char=? (string-ref whole (fx- nw (fx+ ns 1))) #\space)
         (string=? (substring whole (fx- nw ns) nw) suf))))

(def (%query-subject-spans (query-text : :string)) => :list
  (let* ((clean (%strip-punct (%downcase query-text)))
         (parts (let lp ((xs (%split-delim clean " and ")) (acc '()))
                  (if (null? xs) (reverse acc)
                    (lp (cdr xs) (append (reverse (%split-delim (car xs) ", ")) acc))))))
    (let norm ((ps parts) (acc '()))
      (if (null? ps) (reverse acc)
        (let* ((ws (let sp ((s (%trim (car ps))) (i 0) (st 0) (a '()))
                     (cond ((fx>= i (string-length s))
                            (reverse (if (fx> i st) (cons (substring s st i) a) a)))
                           ((%ws? (string-ref s i))
                            (sp s (fx+ i 1) (fx+ i 1) (if (fx> i st) (cons (substring s st i) a) a)))
                           (else (sp s (fx+ i 1) st a)))))
               (t1 (let drop-l ((r ws))
                     (if (and (pair? r) (member (car r) +nd-stop-words+)) (drop-l (cdr r)) r)))
               (t2 (reverse (let drop-r ((r (reverse t1)))
                              (if (and (pair? r) (member (car r) +nd-stop-words+)) (drop-r (cdr r)) r))))
               (ph (if (null? t2) ""
                     (let j ((r (cdr t2)) (a (:- (car t2) :string)))
                       (if (null? r) a (j (cdr r) (string-append a " " (:- (car r) :string))))))))
          (norm (cdr ps) (if (fx> (string-length ph) 0) (cons ph acc) acc)))))))

(def (%align-query-key-text (kp : :string) (qspans : :list)) => :string
  (let* ((kl (%downcase kp))
         (kw (%word-count kl)))
    (let lp ((xs qspans))
      (if (null? xs) kp
        (let ((ql (:- (car xs) :string)))
          (cond
            ((string=? ql kl) kp)
            ((and (%ends-with-word-suffix? ql kl) (fx= (%word-count ql) (fx+ kw 1))) ql)
            ((and (%ends-with-word-suffix? kl ql) (fx>= (string-length ql) 4)) ql)
            ((nd7-elide-non-adjacent-topic-prefix #f kl ql) => (lambda (el) el))
            (else (lp (cdr xs)))))))))

;; ============================================================================
;; 3. Structural Style Classification & Rendering Primitives
;; ============================================================================

(def (%infer-casing-mode (s : :string)) => :symbol
  (let ((n (string-length s)))
    (if (fx= n 0)
      'sentence
      (let lp ((i 0) (new-w? #t) (w-cnt 0) (cap-w 0) (all-up? #t) (all-lo? #t))
        (if (fx>= i n)
          (cond
            ((and all-up? (fx> n 1)) 'verbatim)
            (all-lo? 'lower)
            ((and (fx>= w-cnt 2) (fx= cap-w w-cnt)) 'title)
            (else 'sentence))
          (let ((c (string-ref s i)))
            (cond
              ((or (%ws? c) (char=? c #\/) (char=? c #\-))
               (lp (fx+ i 1) #t w-cnt cap-w all-up? all-lo?))
              ((char-alphabetic? c)
               (let ((up? (char-upper-case? c)))
                 (lp (fx+ i 1) #f
                     (if new-w? (fx+ w-cnt 1) w-cnt)
                     (if (and new-w? up?) (fx+ cap-w 1) cap-w)
                     (and all-up? up?)
                     (and all-lo? (not up?)))))
              (else
               (lp (fx+ i 1) #f w-cnt cap-w all-up? all-lo?)))))))))

(def (%classify-kv-sep (s : :string)) => :symbol
  (cond
    ((%find-sub s ":" 0)  'colon-space)
    ((%find-sub s "=" 0)  'eq-space)
    ((%find-sub-ci s "is" 0) 'is-space)
    (else 'colon-space)))

(def (%classify-clause-sep (s : :string)) => :symbol
  (cond
    ((%find-sub s "\n" 0) 'newline)
    ((%find-sub s ";" 0)  'semi-space)
    ((%find-sub s "," 0)  'comma-space)
    ((%find-sub s "." 0)  'period-space)
    ((%find-sub-ci s "and" 0) 'and-space)
    (else 'semi-space)))

(def (%render-key (k : :string) (casing : :symbol)) => :string
  (case casing
    ((title)    (%title-case k))
    ((sentence) (%sentence-case k))
    ((lower)    (%downcase k))
    (else       k)))

(def (%render-sep (kind : :symbol)) => :string
  (case kind
    ((colon-space) ": ")
    ((is-space)    " is ")
    ((eq-space)    " = ")
    ((comma-space) ", ")
    ((semi-space)  "; ")
    ((period-space) ". ")
    ((newline)     "\n")
    ((and-space)   " and ")
    (else          "; ")))
