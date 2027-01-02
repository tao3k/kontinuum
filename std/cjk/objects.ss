;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Shared Common CJK UTF-8 / Unicode Classifier & Quota Planner (`Std.Cjk`,
;;; `std/cjk/objects.ss`, `SB-34a`).
;;;
;;; Single source of truth for:
;;;   - Unicode codepoint predicates (CJK ideographs, CJK/fullwidth punctuation,
;;;     CJK sentence/clause boundaries `。！？；\n`)
;;;   - Zero-allocation raw UTF-8 `u8vector` token classification (`'unused |
;;;     'byte | 'cjk-single | 'cjk-multi | 'cjk-punct | 'ascii | 'other`)
;;;   - Zero-allocation per-token bitmask flags (`+CJK-FLAG-IDEOGRAPH+`,
;;;     `+CJK-FLAG-PUNCT+`, `+CJK-FLAG-SENTENCE-END+`)
;;;   - Formally verified single-char-first CJK shortlist quota planner (`SB-34a`).
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO upward imports, ZERO `Any`.

(import (only-in :clan/poo/object .def)
        "types.ss")

(declare (block) (standard-bindings) (extended-bindings))

(export
  (import: "types.ss")
  cjk-ideograph-codepoint?
  cjk-punct-codepoint?
  cjk-sentence-end-codepoint?
  cjk-char?
  cjk-punct-char?
  cjk-utf8-3byte-at?
  cjk-utf8-ideograph-3byte-at?
  cjk-utf8-punct-3byte-at?
  cjk-utf8-sentence-end-3byte-at?
  cjk-token-class-is-cjk?
  cjk-classify-utf8-token
  cjk-classify-utf8-shortlist-bucket
  cjk-utf8-token-flags
  cjk-string-flags
  cjk-plan-shortlist-quota
  CjkTextCodec.)

;; -------------------------------------------------------------------------
;; 1. Unicode Codepoint & Char Predicates
;; -------------------------------------------------------------------------

(def (cjk-ideograph-codepoint? (cp : :fixnum)) => :boolean
  (or (and (fx>= cp #x4E00) (fx<= cp #x9FFF))      ;; CJK Unified Ideographs
      (and (fx>= cp #x3400) (fx<= cp #x4DBF))      ;; CJK Unified Ideographs Ext A
      (and (fx>= cp #xF900) (fx<= cp #xFAFF))      ;; CJK Compatibility Ideographs
      (and (fx>= cp #x20000) (fx<= cp #x2CEAF))))  ;; CJK Unified Ideographs Ext B..F

;; CJK symbols, fullwidth ASCII punctuation, and general punctuation boundaries
;; so CJK runs split cleanly across clauses (`Std.Cjk` single source of truth).
(def (cjk-punct-codepoint? (cp : :fixnum)) => :boolean
  (or (and (fx>= cp #x3000) (fx<= cp #x303F))      ;; CJK symbols & punctuation (、。〈〉《》「」『』【】\u3000)
      (and (fx>= cp #xFF01) (fx<= cp #xFF0F))      ;; Fullwidth ASCII punct (！＂＃＄％＆＇（）＊＋，－．／)
      (and (fx>= cp #xFF1A) (fx<= cp #xFF20))      ;; Fullwidth ：；＜＝＞？＠
      (and (fx>= cp #xFF3B) (fx<= cp #xFF40))      ;; Fullwidth ［＼］＾＿｀
      (and (fx>= cp #xFF5B) (fx<= cp #xFF65))      ;; Fullwidth ｛｜｝～
      (and (fx>= cp #xFE10) (fx<= cp #xFE1F))      ;; Vertical Forms
      (and (fx>= cp #xFE30) (fx<= cp #xFE4F))      ;; CJK Compatibility Forms
      (and (fx>= cp #x2000) (fx<= cp #x206F))))    ;; General punctuation (“”‘’—…·)

;; Sentence / clause terminal boundaries (`。！？；` + `\n`).
(def (cjk-sentence-end-codepoint? (cp : :fixnum)) => :boolean
  (or (fx= cp #x3002)   ;; 。
      (fx= cp #xFF01)   ;; ！
      (fx= cp #xFF1F)   ;; ？
      (fx= cp #xFF1B)   ;; ；
      (fx= cp #x000A))) ;; \n

(def (cjk-char? (ch : :char)) => :boolean
  (cjk-ideograph-codepoint? (char->integer ch)))

(def (cjk-punct-char? (ch : :char)) => :boolean
  (cjk-punct-codepoint? (char->integer ch)))

;; -------------------------------------------------------------------------
;; 2. Zero-Allocation Raw UTF-8 Byte-Slice Classifiers
;; -------------------------------------------------------------------------

(def (%buf-starts-with-unused? (buf : :u8vector) (len : :fixnum)) => :boolean
  (and (fx>= len 8)
       (fx= (u8vector-ref buf 0) 60)   ;; <
       (fx= (u8vector-ref buf 1) 117)  ;; u
       (fx= (u8vector-ref buf 2) 110)  ;; n
       (fx= (u8vector-ref buf 3) 117)  ;; u
       (fx= (u8vector-ref buf 4) 115)  ;; s
       (fx= (u8vector-ref buf 5) 101)  ;; e
       (fx= (u8vector-ref buf 6) 100))) ;; d

(def (cjk-utf8-ideograph-3byte-at? (buf : :u8vector) (i : :fixnum) (len : :fixnum)) => :boolean
  (and (fx>= i 0)
       (fx<= (fx+ i 2) (fx- len 1))
       (let ((b0 (u8vector-ref buf i))
             (b1 (u8vector-ref buf (fx+ i 1)))
             (b2 (u8vector-ref buf (fx+ i 2))))
         (and (fx= (fxand b1 #xC0) #x80)
              (fx= (fxand b2 #xC0) #x80)
              (or (and (fx>= b0 #xE4) (fx<= b0 #xE9))
                  (and (fx= b0 #xE3) (fx>= b1 #x90)))))))

(def (cjk-utf8-punct-3byte-at? (buf : :u8vector) (i : :fixnum) (len : :fixnum)) => :boolean
  (and (fx>= i 0)
       (fx<= (fx+ i 2) (fx- len 1))
       (let ((b0 (u8vector-ref buf i))
             (b1 (u8vector-ref buf (fx+ i 1)))
             (b2 (u8vector-ref buf (fx+ i 2))))
         (and (fx= (fxand b1 #xC0) #x80)
              (fx= (fxand b2 #xC0) #x80)
              (or (and (fx= b0 #xE3) (fx= b1 #x80))
                  (and (fx= b0 #xEF) (fx>= b1 #xBC) (fx<= b1 #xBF)))))))

(def (cjk-utf8-sentence-end-3byte-at? (buf : :u8vector) (i : :fixnum) (len : :fixnum)) => :boolean
  (and (fx>= i 0)
       (fx<= (fx+ i 2) (fx- len 1))
       (let ((b0 (u8vector-ref buf i))
             (b1 (u8vector-ref buf (fx+ i 1)))
             (b2 (u8vector-ref buf (fx+ i 2))))
         (or (and (fx= b0 #xE3) (fx= b1 #x80) (fx= b2 #x82))   ;; 。 U+3002
             (and (fx= b0 #xEF) (fx= b1 #xBC) (fx= b2 #x81))   ;; ！ U+FF01
             (and (fx= b0 #xEF) (fx= b1 #xBC) (fx= b2 #x9F))   ;; ？ U+FF1F
             (and (fx= b0 #xEF) (fx= b1 #xBC) (fx= b2 #x9B)))))) ;; ； U+FF1B

(def (cjk-utf8-3byte-at? (buf : :u8vector) (i : :fixnum) (len : :fixnum)) => :boolean
  (or (cjk-utf8-ideograph-3byte-at? buf i len)
      (cjk-utf8-punct-3byte-at? buf i len)))

(def (cjk-token-class-is-cjk? (cls : :symbol)) => :boolean
  (or (eq? cls 'cjk-single)
      (eq? cls 'cjk-multi)
      (eq? cls 'cjk-punct)
      (eq? cls 'cjk)))

;; Fine-grained zero-alloc UTF-8 token classifier:
;;   'unused | 'byte | 'cjk-single | 'cjk-multi | 'cjk-punct | 'ascii | 'other
(def (cjk-classify-utf8-token (buf : :u8vector) (len : :fixnum)) => :symbol
  (cond
    ((fx<= len 0) 'unused)
    ((%buf-starts-with-unused? buf len) 'unused)
    ((fx= len 1) 'byte)
    (else
     (let lp ((i 0 :- :fixnum) (all-ascii? #t) (saw-ideo? #f) (saw-punct? #f))
       (if (fx>= i len)
         (cond
           ((and saw-ideo? (fx= len 3)) 'cjk-single)
           (saw-ideo? 'cjk-multi)
           ((and saw-punct? (fx= len 3)) 'cjk-punct)
           (saw-punct? 'cjk-multi)
           (all-ascii? 'ascii)
           (else 'other))
         (let ((b0 (u8vector-ref buf i)))
           (cond
             ((fx< b0 #x80) (lp (fx+ i 1) all-ascii? saw-ideo? saw-punct?))
             ((cjk-utf8-ideograph-3byte-at? buf i len)
              (lp (fx+ i 3) #f #t saw-punct?))
             ((cjk-utf8-punct-3byte-at? buf i len)
              (lp (fx+ i 3) #f saw-ideo? #t))
             (else (lp (fx+ i 1) #f saw-ideo? saw-punct?)))))))))

;; Backwards-compatible coarse 5-bucket projection for shortlist callers:
;;   'unused | 'byte | 'cjk | 'ascii | 'other
(def (cjk-classify-utf8-shortlist-bucket (buf : :u8vector) (len : :fixnum)) => :symbol
  (let ((cls (cjk-classify-utf8-token buf len)))
    (if (cjk-token-class-is-cjk? cls) 'cjk cls)))

;; Zero-allocation bitmask flags for a single raw UTF-8 token piece.
(def (cjk-utf8-token-flags (buf : :u8vector) (len : :fixnum)) => :fixnum
  (let lp ((i 0 :- :fixnum) (mask 0 :- :fixnum))
    (if (fx>= i len)
      mask
      (let ((b0 (u8vector-ref buf i)))
        (cond
          ((fx= b0 10)
           (lp (fx+ i 1) (fxior mask +CJK-FLAG-SENTENCE-END+)))
          ((fx< b0 #x80)
           (lp (fx+ i 1) mask))
          ((cjk-utf8-sentence-end-3byte-at? buf i len)
           (lp (fx+ i 3) (fxior mask +CJK-FLAG-PUNCT+ +CJK-FLAG-SENTENCE-END+)))
          ((cjk-utf8-punct-3byte-at? buf i len)
           (lp (fx+ i 3) (fxior mask +CJK-FLAG-PUNCT+)))
          ((cjk-utf8-ideograph-3byte-at? buf i len)
           (lp (fx+ i 3) (fxior mask +CJK-FLAG-IDEOGRAPH+)))
          (else
           (lp (fx+ i 1) mask)))))))

;; Bitmask flags for a Scheme string piece (zero intermediate u8vector allocation).
(def (cjk-string-flags (s : :string)) => :fixnum
  (let ((n (string-length s)))
    (let lp ((i 0 :- :fixnum) (mask 0 :- :fixnum))
      (if (fx>= i n)
        mask
        (let* ((cp (char->integer (string-ref s i)))
               (m1 (if (cjk-ideograph-codepoint? cp) (fxior mask +CJK-FLAG-IDEOGRAPH+) mask))
               (m2 (if (cjk-punct-codepoint? cp) (fxior m1 +CJK-FLAG-PUNCT+) m1))
               (m3 (if (cjk-sentence-end-codepoint? cp) (fxior m2 +CJK-FLAG-SENTENCE-END+) m2)))
          (lp (fx+ i 1) m3))))))

;; -------------------------------------------------------------------------
;; 3. Formally Verified Single-Char-First CJK Shortlist Quota Planner (`SB-34a`)
;; -------------------------------------------------------------------------

(def (cjk-plan-shortlist-quota
       (rem : :fixnum)
       (cjk-ratio : :real := 0.36)
       (ascii-ratio : :real := 0.58)
       (single-hanzi-pct : :fixnum := 60)) => cjk-shortlist-quota
  (let* ((r      (fxmax 0 rem))
         (q-cjk  (fxmin r (fxmax 0 (inexact->exact (floor (* r (exact->inexact cjk-ratio)))))))
         (spct   (fxmax 1 (fxmin 100 single-hanzi-pct)))
         (q-cjk1 (if (fx> q-cjk 0)
                   (fxmax 1 (fxmin q-cjk (fxquotient (fx* q-cjk spct) 100)))
                   0))
         (q-cjkN (fxmax 0 (fx- q-cjk q-cjk1)))
         (q-asc  (fxmin (fx- r q-cjk)
                        (fxmax 0 (inexact->exact (floor (* r (exact->inexact ascii-ratio)))))))
         (q-byt  (fxmin 640 (fxmax 0 (fx- r (fx+ q-cjk q-asc))))))
    (make-cjk-shortlist-quota q-cjk q-cjk1 q-cjkN q-asc q-byt)))

(.def CjkTextCodec.
  ideograph-codepoint?:    cjk-ideograph-codepoint?
  punct-codepoint?:        cjk-punct-codepoint?
  sentence-end-codepoint?: cjk-sentence-end-codepoint?
  classify-utf8-token:     cjk-classify-utf8-token
  token-flags-from-utf8:   cjk-utf8-token-flags
  plan-shortlist-quota:    cjk-plan-shortlist-quota)
