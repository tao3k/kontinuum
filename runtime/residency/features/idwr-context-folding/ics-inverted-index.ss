;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/idwr-context-folding/ics-inverted-index
;;;
;;; `O(|qterms|)` Cached Inverted Term-Postings Index & Zero-Allocation UTF-8
;;; Token Estimator for 1000M-Scale `Runtime.InferenceContext` Multi-Turn Folding
;;; (`ICM-2`).
;;;
;;; Eliminates redundant per-turn `O(N * |section_bytes|)` `string-downcase` /
;;; `str-find-sub` full-document scans and redundant `string->utf8` multi-MB
;;; buffer copies across follow-up turns `2..N`.
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO I/O, ZERO mutable globals.

(import (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core
                 c4-stable-sort)
        (only-in :tao3k/kontinuum/runtime/residency/features/idwr-context-folding/ics-kv-memory-policy
                 ics-inverted-term-idf-weight)
        :tao3k/kontinuum/runtime/inference-context/ics-types
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-contract-bridge)

(export
  (struct-out ics-section-inverted-index)
  ics-utf8-byte-length
  ics-fast-est-toks
  ics-extract-query-terms
  ics-build-section-inverted-index
  ics-inverted-index-score
  ics-inverted-index-lookup-spec)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct ics-section-inverted-index
  ((total-sections : :fixnum)
   (postings-ht    : :t)      ;; `term-string -> list of fixnum section indices`
   (spec-by-id     : :t)      ;; `section-id -> ics-org-element-section-spec`
   (id-vec         : :vector))
  final: #t)

;; Zero-allocation exact UTF-8 byte length of a Scheme string.
(def (ics-utf8-byte-length (s : :string)) => :fixnum
  (let ((n (string-length s)))
    (let lp ((i 0 :- :fixnum) (acc 0 :- :fixnum)) => :fixnum
      (if (fx>= i n)
        acc
        (let ((cp (char->integer (string-ref s i))))
          (lp (fx+ i 1)
              (fx+ acc
                   (cond
                     ((fx< cp #x80) 1)
                     ((fx< cp #x800) 2)
                     ((fx< cp #x10000) 3)
                     (else 4)))))))))

;; Zero-allocation fast token count estimate (`ceil(utf8_bytes / 3)`).
(def (ics-fast-est-toks (s : :string)) => :fixnum
  (fxmax 1 (fxquotient (fx+ (ics-utf8-byte-length s) 2) 3)))

(def (%alnum-char? (c : :char)) => :boolean
  (let ((b (char->integer c)))
    (or (and (fx>= b 48) (fx<= b 57))
        (and (fx>= b 65) (fx<= b 90))
        (and (fx>= b 97) (fx<= b 122)))))

;; CJK & fullwidth punctuation / whitespace split boundaries so CJK runs never merge across clauses.
(def (%cjk-punct-code? (b : :fixnum)) => :boolean
  (or (and (fx>= b #x3000) (fx<= b #x303F))   ;; CJK symbols & punctuation (、。〈〉《》「」『』【】\u3000)
      (and (fx>= b #xFF01) (fx<= b #xFF0F))   ;; Fullwidth ASCII punct (！＂＃＄％＆＇（）＊＋，－．／)
      (and (fx>= b #xFF1A) (fx<= b #xFF20))   ;; Fullwidth ：；＜＝＞？＠
      (and (fx>= b #xFF3B) (fx<= b #xFF40))   ;; Fullwidth ［＼］＾＿｀
      (and (fx>= b #xFF5B) (fx<= b #xFF65))   ;; Fullwidth ｛｜｝～
      (and (fx>= b #x2000) (fx<= b #x206F)))) ;; General punctuation (“”‘’—…·)

(def (%ident-char? (c : :char)) => :boolean
  (let ((b (char->integer c)))
    (or (and (fx>= b 48) (fx<= b 57))
        (and (fx>= b 65) (fx<= b 90))
        (and (fx>= b 97) (fx<= b 122))
        (fx= b 45)
        (fx= b 95)
        (and (fx>= b 128) (not (%cjk-punct-code? b))))))

;; Lowercase ASCII-only fast path (avoids slow Unicode casefold per word).
(def (%downcase-token (s : :string) (lo : :fixnum) (hi : :fixnum)) => :string
  (let* ((len (fx- hi lo))
         (out (make-string len)))
    (do ((k 0 (fx+ k 1))) ((fx>= k len) out)
      (let* ((c (string-ref s (fx+ lo k)))
             (b (char->integer c)))
        (string-set! out k (if (and (fx>= b 65) (fx<= b 90)) (integer->char (fx+ b 32)) c))))))

;; Emit normalized terms from `text` into `emit-fn` (invoked with each unique term string):
;;   - Full compound identifiers `[a-z0-9_-]+` (len >= 3, e.g. `"emerald-falcon-9472"`),
;;   - Split alphanumeric sub-tokens `[a-z0-9]+` (len >= 3, e.g. `"emerald"`, `"falcon"`, `"9472"`),
;;   - Non-ASCII / CJK 2-char bigrams for zero-space CJK query recall.
(def (%scan-unique-terms (text : :string) (max-terms : :fixnum) emit-fn) => :void
  (let ((n (string-length text))
        (seen (make-hash-table))
        (cnt 0))
    (let ((add! (lambda (tok)
                  (when (and (fx< cnt max-terms) (not (hash-key? seen tok)))
                    (hash-put! seen tok #t)
                    (set! cnt (fx+ cnt 1))
                    (emit-fn tok)))))
      (let lp ((i 0))
        (when (and (fx< i n) (fx< cnt max-terms))
          (let ((c (string-ref text i)))
            (if (not (%ident-char? c))
              (lp (fx+ i 1))
              (let ((b0 (char->integer c)))
                (if (fx>= b0 128)
                  ;; Non-ASCII / CJK run (split cleanly at CJK punctuation): emit full run + 2-char bigrams.
                  (let lp-cjk ((j (fx+ i 1)))
                    (if (and (fx< j n)
                             (let ((bj (char->integer (string-ref text j))))
                               (and (fx>= bj 128) (not (%cjk-punct-code? bj)))))
                      (lp-cjk (fx+ j 1))
                      (let ((rlen (fx- j i)))
                        (when (fx>= rlen 2)
                          (when (fx<= rlen 16) (add! (substring text i j)))
                          (when (fx> rlen 2)
                            (let bg ((k i))
                              (when (and (fx<= (fx+ k 2) j) (fx< cnt max-terms))
                                (add! (substring text k (fx+ k 2)))
                                (bg (fx+ k 1))))))
                        (lp j))))
                  ;; ASCII compound identifier + split sub-words.
                  (let lp-id ((j (fx+ i 1)) (has-sep? #f))
                    (if (and (fx< j n)
                             (let ((cj (string-ref text j)))
                               (and (%ident-char? cj) (fx< (char->integer cj) 128))))
                      (let ((cj (string-ref text j)))
                        (lp-id (fx+ j 1) (or has-sep? (char=? cj #\-) (char=? cj #\_))))
                      (begin
                        (when (fx>= (fx- j i) 3)
                          (add! (%downcase-token text i j)))
                        (when has-sep?
                          (let sub ((p i))
                            (when (and (fx< p j) (fx< cnt max-terms))
                              (if (not (%alnum-char? (string-ref text p)))
                                (sub (fx+ p 1))
                                (let sub2 ((q (fx+ p 1)))
                                  (if (and (fx< q j) (%alnum-char? (string-ref text q)))
                                    (sub2 (fx+ q 1))
                                    (begin
                                      (when (fx>= (fx- q p) 3)
                                        (add! (%downcase-token text p q)))
                                      (sub q))))))))
                        (lp j))))))))))))
  (void))

(def (%make-query-stopword-ht)
  (let ((ht (make-hash-table)))
    (for-each (lambda (w) (hash-put! ht w #t))
      '("the" "and" "for" "are" "was" "not" "but" "why" "how" "who" "can" "has"
        "had" "its" "you" "our" "now" "all" "any" "one" "two" "what" "that" "this"
        "with" "from" "into" "does" "have" "were" "will" "they" "them" "then"
        "than" "when" "your" "also" "just" "very" "some" "more" "only" "here"
        "there" "where" "which" "about" "could" "would" "should" "please" "both"
        "请根" "根据" "回答" "请问" "什么" "多少" "如何" "是否" "关于" "内容" "以下" "可以" "以及" "进行" "说明" "总结" "详细" "简洁" "准确" "指出" "中文"))
    ht))

(def +ics-query-stopwords+ (%make-query-stopword-ht))

;; Extract up to `64` deduplicated salient query terms matching the inverted index tokenizer.
(def (ics-extract-query-terms (text : :string) (max-terms : :fixnum := 64)) => :list
  (let ((acc '()))
    (%scan-unique-terms text max-terms
      (lambda (tok)
        (unless (hash-key? +ics-query-stopwords+ tok)
          (set! acc (cons tok acc)))))
    (reverse acc)))

;; Build one `O(|document|)` cached inverted term-postings index for `specs`.
(def (ics-build-section-inverted-index (specs : :list)) => ics-section-inverted-index
  (let* ((n-sec       (length specs))
         (postings-ht (make-hash-table))
         (spec-by-id  (make-hash-table))
         (id-vec      (make-vector n-sec "")))
    (let lp ((xs specs) (idx 0))
      (when (pair? xs)
        (let* ((sp  (:- (car xs) ics-org-element-section-spec))
               (sid (ics-org-element-section-spec-id sp))
               (txt (ics-org-element-section-spec-raw-text sp)))
          (vector-set! id-vec idx sid)
          (hash-put! spec-by-id sid sp)
          (%scan-unique-terms
            txt 2048
            (lambda (tok)
              (hash-put! postings-ht tok (cons idx (hash-ref postings-ht tok '())))))
          (lp (cdr xs) (fx+ idx 1)))))
    (make-ics-section-inverted-index n-sec postings-ht spec-by-id id-vec)))

;; Score sections against `qterms` in `O(|qterms| * avg_postings)` using exact IDF weights.
;; Returns sorted `((section-id . score) ...)` for sections with `score > 0`.
(def (ics-inverted-index-score
       (idx : ics-section-inverted-index)
       (qterms : :list)
       (max-df-pct : :fixnum := 60)) => :list
  (using (ix idx :- ics-section-inverted-index)
    (if (or (null? qterms) (fx<= ix.total-sections 0))
      '()
      (let ((scores (make-hash-table)))
        (for-each
          (lambda (term)
            (let ((plist (hash-ref ix.postings-ht term #f)))
              (when (pair? plist)
                (let* ((df (length plist))
                       (w  (ics-inverted-term-idf-weight df ix.total-sections (ics-utf8-byte-length term) max-df-pct)))
                  (when (fx> w 0)
                    (for-each
                      (lambda (sidx)
                        (hash-put! scores sidx (fx+ (hash-ref scores sidx 0) w)))
                      plist))))))
          qterms)
        (let ((pairs '()))
          (hash-for-each
            (lambda (sidx sc)
              (when (fx> (:- sc :fixnum) 0)
                (set! pairs (cons (cons (vector-ref ix.id-vec (:- sidx :fixnum)) (:- sc :fixnum)) pairs))))
            scores)
          (c4-stable-sort pairs (lambda (a b) (fx> (:- (cdr a) :fixnum) (:- (cdr b) :fixnum)))))))))

(def (ics-inverted-index-lookup-spec (idx : ics-section-inverted-index) (sid : :string))
  (hash-ref (ics-section-inverted-index-spec-by-id idx) sid #f))
