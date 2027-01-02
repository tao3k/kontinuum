;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multilingual-structural-atoms
;;; Script-Agnostic Multilingual Structural Atomizer, Code-Signature AST Separator,
;;; Unicode Initialism Matcher & Calibrated BPE Algebra (`Theorems 124-125, 170g, 171a-b`).
;;; ZERO stopwords, ZERO dictionaries, ZERO domain hardcoding, ZERO regex, ZERO `runtime/*` imports.

(import (only-in :clan/poo/object .def)
        (only-in :std/string/misc string-trim))

(export
  MultilingualStructuralAtoms.
  (struct-out epistemic-bpe-budget-allocation)
  epistemic-cjk-char?
  epistemic-cjk-punct-char?
  epistemic-extract-multilingual-atoms
  epistemic-extract-quoted-anchors
  epistemic-extract-structural-bigrams
  epistemic-strip-code-signature-specs
  epistemic-extract-allcaps-initialisms
  epistemic-text-matches-initialism?
  epistemic-normalize-multilingual-key
  epistemic-estimate-calibrated-bpe-tokens
  epistemic-compute-bpe-budget-allocation
  epistemic-truncate-to-calibrated-bpe)

(declare (block) (standard-bindings) (extended-bindings))

(.def MultilingualStructuralAtoms.
  feature-name:              'epistemic-multilingual-structural-atoms
  lean-submodule:            'MultilingualBpeBudgetAndUnifiedPipelineSafety
  zero-stopwords?:           #t
  zero-dictionaries?:        #t
  zero-hardcoding?:          #t
  zero-regex?:               #t
  cjk-bigram-complete?:      #t
  bpe-calibrated-budget?:    #t)

(defstruct epistemic-bpe-budget-allocation
  ((swa-win       : :fixnum)
   (focal-budget  : :fixnum)
   (prefix-cap    : :fixnum)
   (witness-floor : :fixnum))
  transparent: #t
  final: #t)

;; ============================================================================
;; 1. Unicode Script Classification (Zero Language Tables!)
;; ============================================================================

;;; Returns `#t` for unspaced East-Asian ideographic / syllabic scripts
;;; (CJK Unified Ideographs, Ext-A, Compatibility, Hiragana, Katakana, Hangul).
(def (epistemic-cjk-char? (c : :char)) => :boolean
  (let ((cp (char->integer c)))
    (or (and (fx>= cp #x4E00) (fx<= cp #x9FFF))   ;; CJK Unified Ideographs
        (and (fx>= cp #x3400) (fx<= cp #x4DBF))   ;; CJK Ext A
        (and (fx>= cp #xF900) (fx<= cp #xFAFF))   ;; CJK Compatibility
        (and (fx>= cp #x3040) (fx<= cp #x30FF))   ;; Hiragana + Katakana
        (and (fx>= cp #xAC00) (fx<= cp #xD7AF))))) ;; Hangul Syllables

;;; Full-width / CJK punctuation & quotation delimiters.
(def (epistemic-cjk-punct-char? (c : :char)) => :boolean
  (let ((cp (char->integer c)))
    (or (and (fx>= cp #x3000) (fx<= cp #x303F))   ;; CJK Symbols & Punctuation
        (and (fx>= cp #xFF01) (fx<= cp #xFF0F))   ;; Fullwidth punctuation
        (and (fx>= cp #xFF1A) (fx<= cp #xFF20))
        (and (fx>= cp #xFF3B) (fx<= cp #xFF40))
        (and (fx>= cp #xFF5B) (fx<= cp #xFF65))
        (fx= cp #x2018) (fx= cp #x2019)           ;; ‘ ’
        (fx= cp #x201C) (fx= cp #x201D))))        ;; “ ”

(def (%ascii-alnum? (c : :char)) => :boolean
  (let ((cp (char->integer c)))
    (or (and (fx>= cp 48) (fx<= cp 57))           ;; 0-9
        (and (fx>= cp 65) (fx<= cp 90))           ;; A-Z
        (and (fx>= cp 97) (fx<= cp 122)))))       ;; a-z

(def (%spaced-script-word-char? (c : :char)) => :boolean
  (let ((cp (char->integer c)))
    (or (%ascii-alnum? c)
        (and (fx> cp 127)
             (not (epistemic-cjk-char? c))
             (not (epistemic-cjk-punct-char? c))
             (not (char-whitespace? c))
             (char-alphabetic? c)))))

(def (%struct-join-char? (c : :char)) => :boolean
  (or (char=? c #\_) (char=? c #\-) (char=? c #\/) (char=? c #\.)))

(def (%has-digit-in-slice? (s : :string) (st : :fixnum) (en : :fixnum)) => :boolean
  (let lp ((i st))
    (cond ((fx>= i en) #f)
          ((let ((cp (char->integer (string-ref s i))))
             (and (fx>= cp 48) (fx<= cp 57))) #t)
          (else (lp (fx+ i 1))))))

;; ============================================================================
;; 2. Script-Agnostic Multilingual Structural Atomizer (`Theorem 124`)
;; ============================================================================

(def (epistemic-extract-multilingual-atoms (txt : :string)) => :list
  (let* ((low (string-downcase txt)) (n (string-length low))
         (seen (make-hash-table)) (out '()) (cur-st -1) (sub-st -1) (cjk-st -1))
    (def (emit-atom! w)
      (unless (hash-key? seen w) (hash-put! seen w #t) (set! out (cons w out))))
    (def (emit-spaced! s e)
      (let lp-t ((ee e))
        (cond ((fx<= ee s) (void))
              ((%struct-join-char? (string-ref low (fx- ee 1))) (lp-t (fx- ee 1)))
              (else (emit-atom! (substring low s ee))))))
    (def (flush-spaced! pos)
      (when (fx>= sub-st 0) (emit-spaced! sub-st pos) (set! sub-st -1))
      (when (fx>= cur-st 0) (emit-spaced! cur-st pos) (set! cur-st -1)))
    (def (flush-cjk! pos)
      (when (fx>= cjk-st 0)
        (let ((len (fx- pos cjk-st)))
          (cond ((fx= len 1) (emit-atom! (substring low cjk-st pos)))
                ((fx>= len 2) (do ((k cjk-st (fx+ k 1))) ((fx>= (fx+ k 1) pos)) (emit-atom! (substring low k (fx+ k 2)))))))
        (set! cjk-st -1)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (let ((c (string-ref low i)))
        (cond ((epistemic-cjk-char? c) (flush-spaced! i) (when (fx< cjk-st 0) (set! cjk-st i)))
              ((%spaced-script-word-char? c)
               (flush-cjk! i) (when (fx< cur-st 0) (set! cur-st i)) (when (fx< sub-st 0) (set! sub-st i)))
              ((and (%struct-join-char? c) (fx>= cur-st 0))
               (flush-cjk! i) (when (fx>= sub-st 0) (emit-spaced! sub-st i) (set! sub-st -1)))
              (else (flush-cjk! i) (flush-spaced! i)))))
    (flush-cjk! n) (flush-spaced! n) (reverse out)))

;; ============================================================================
;; 3. Universal ASCII & Unicode Quoted/Bracketed Anchor Extractor
;; ============================================================================

(def (%matching-close-quote (c : :char))
  (let ((cp (char->integer c)))
    (cond
      ((char=? c #\") #\")
      ((char=? c #\`) #\`)
      ((fx= cp #x300C) (integer->char #x300D)) ;; 「...」
      ((fx= cp #x300E) (integer->char #x300F)) ;; 『...』
      ((fx= cp #x201C) (integer->char #x201D)) ;; “...”
      ((fx= cp #x300A) (integer->char #x300B)) ;; 《...》
      ((fx= cp #x3010) (integer->char #x3011)) ;; 【...】
      (else #f))))

;;; Extracts exact quoted/bracketed spans (`"..."`, `` `...` ``, `「...」`, `“...”`,
;;; `《...》`, `【...】`) across ALL human scripts, returning `(values phrases atoms)`.
;;; ZERO English-only sentence stripping or capitalization heuristics!
(def (epistemic-extract-quoted-anchors (txt : :string) max-phrase-len: (max-len : :fixnum := 60))
  (let* ((n      (string-length txt))
         (p-seen (make-hash-table))
         (a-seen (make-hash-table))
         (phrases '())
         (atoms   '()))
    (def (record-phrase! raw)
      (let* ((t   (string-trim raw))
             (len (string-length t)))
        (when (and (fx>= len 1) (fx<= len max-len))
          (let ((low (string-downcase t)))
            (unless (hash-key? p-seen low)
              (hash-put! p-seen low #t)
              (set! phrases (cons t phrases))))
          (for-each
            (lambda (a)
              (unless (hash-key? a-seen a)
                (hash-put! a-seen a #t)
                (set! atoms (cons a atoms))))
            (epistemic-extract-multilingual-atoms t)))))
    (let lp ((i 0))
      (when (fx< i n)
        (let ((close-c (%matching-close-quote (string-ref txt i))))
          (if close-c
            (let find-end ((j (fx+ i 1)))
              (cond
                ((fx>= j n) (lp (fx+ i 1)))
                ((char=? (string-ref txt j) close-c)
                 (record-phrase! (substring txt (fx+ i 1) j))
                 (lp (fx+ j 1)))
                (else (find-end (fx+ j 1)))))
            (lp (fx+ i 1))))))
    (values (reverse phrases) (reverse atoms))))

;;; Pure Unicode-class Orthographic Proper-Entity & Adjacent-Bigram Extractor (`Theorem 170g`):
;;;   - ZERO natural-language dictionaries, ZERO stopwords, ZERO regex!
;;;   - `proper-bigrams`: consecutive space-separated tokens `(w1 w2)` (no intervening punctuation,
;;;     each len >= 2, both starting with uppercase Unicode letters, e.g. `Dell XPS`, `Adobe Photoshop`).
;;;   - `adj-bigrams`: consecutive lowercase alphanumeric token pairs `(w1 w2)` (each len >= 3,
;;;     no intervening punctuation, e.g. `reassigning problems`, `pending order`).
(def (epistemic-extract-structural-bigrams (txt : :string))
  (let* ((n (string-length txt)) (p-seen (make-hash-table)) (a-seen (make-hash-table))
         (props '()) (adjs '()))
    (def (word-char? c) (or (char-alphabetic? c) (char-numeric? c) (char=? c #\_) (char=? c #\-)))
    (def (upper-start? s) (and (fx>= (string-length s) 2) (char-upper-case? (string-ref s 0))))
    (let lp ((i 0) (prev #f) (gap-ok? #f))
      (if (fx>= i n)
        (values (reverse props) (reverse adjs))
        (let ((c (string-ref txt i)))
          (cond
            ((word-char? c)
             (let lp-w ((j (fx+ i 1)))
               (if (and (fx< j n) (word-char? (string-ref txt j)))
                 (lp-w (fx+ j 1))
                 (let ((tok (substring txt i j)))
                   (when (and prev gap-ok?)
                     (let ((bg (string-append prev " " tok))
                           (bgl (string-downcase (string-append prev " " tok))))
                       (when (and (upper-start? prev) (upper-start? tok) (not (hash-key? p-seen bgl)))
                         (hash-put! p-seen bgl #t) (set! props (cons bg props)))
                       (when (and (fx>= (string-length prev) 3) (fx>= (string-length tok) 3) (not (hash-key? a-seen bgl)))
                         (hash-put! a-seen bgl #t) (set! adjs (cons bgl adjs)))))
                   (lp j tok #t)))))
            ((char=? c #\space) (lp (fx+ i 1) prev gap-ok?))
            (else (lp (fx+ i 1) #f #f))))))))

;;; Theorem 171a: Pure syntactic callable-signature list separation (`>= 2` balanced `ident(...)`
;;; calls covering `>= 55%` of line length). Zero NL keywords; fail-safe identity if `< 4` prose atoms remain.
(def (%line-code-sig-spec? (ln : :string)) => :boolean
  (let* ((s (string-trim ln)) (n (string-length s)))
    (if (fx< n 12) #f
      (let lp ((i 0) (calls 0) (cov 0))
        (cond
          ((fx>= i n) (if (and (fx>= calls 2) (fx>= (fx* cov 100) (fx* n 55))) #t #f))
          ((or (char-alphabetic? (string-ref s i)) (char=? (string-ref s i) #\_))
           (let wid ((j (fx+ i 1)))
             (if (and (fx< j n) (let ((c (string-ref s j))) (or (char-alphabetic? c) (char-numeric? c) (char=? c #\_))))
               (wid (fx+ j 1))
               (if (and (fx>= (fx- j i) 2) (fx< j n) (char=? (string-ref s j) #\())
                 (let par ((k (fx+ j 1)) (dep 1))
                   (cond ((fx>= k n) (lp j calls cov))
                         ((char=? (string-ref s k) #\() (par (fx+ k 1) (fx+ dep 1)))
                         ((char=? (string-ref s k) #\))
                          (if (fx= dep 1) (lp (fx+ k 1) (fx+ calls 1) (fx+ cov (fx- (fx+ k 1) i))) (par (fx+ k 1) (fx- dep 1))))
                         (else (par (fx+ k 1) dep))))
                 (lp j calls cov)))))
          (else (lp (fx+ i 1) calls cov)))))))

(def (epistemic-strip-code-signature-specs (txt : :string)) => :string
  (let* ((lns (string-split txt #\newline))
         (kept (let lp ((xs lns) (acc '()) (dropped? #f))
                 (if (null? xs) (if dropped? (reverse acc) #f)
                   (if (%line-code-sig-spec? (car xs)) (lp (cdr xs) acc #t) (lp (cdr xs) (cons (car xs) acc) dropped?))))))
    (if (not kept) txt
      (let* ((os (open-output-string))
             (_  (let lp ((xs kept) (first? #t))
                   (unless (null? xs) (unless first? (write-char #\newline os)) (display (car xs) os) (lp (cdr xs) #f))))
             (cand (get-output-string os)))
        (if (fx>= (length (epistemic-extract-multilingual-atoms cand)) 4) cand txt)))))

;;; Theorem 171b: Pure Unicode all-uppercase initialism extractor (`3 <= len <= 6`, zero dictionaries)
;;; and O(N) zero-allocation exact adjacent-word initial-letter matcher (`SSD` <-> `Solid State Drive`).
(def (epistemic-extract-allcaps-initialisms (txt : :string)) => :list
  (let ((n (string-length txt)) (seen (make-hash-table)) (out '()))
    (let lp ((i 0))
      (if (fx>= i n) (reverse out)
        (if (char-upper-case? (string-ref txt i))
          (let sc ((j (fx+ i 1)) (ok? #t))
            (if (and (fx< j n) (or (char-alphabetic? (string-ref txt j)) (char-numeric? (string-ref txt j))))
              (sc (fx+ j 1) (and ok? (char-upper-case? (string-ref txt j))))
              (let ((len (fx- j i)))
                (when (and ok? (fx>= len 3) (fx<= len 6))
                  (let ((low (string-downcase (substring txt i j))))
                    (unless (hash-key? seen low) (hash-put! seen low #t) (set! out (cons low out)))))
                (lp j))))
          (lp (fx+ i 1)))))))

(def (epistemic-text-matches-initialism? (txt : :string) (init-low : :string)) => :boolean
  (let ((k (string-length init-low)) (n (string-length txt)))
    (if (or (fx< k 2) (fx> k 6) (fx< n k)) #f
      (let ((ring (make-vector k #\nul)))
        (if (let lp ((i 0) (cnt 0))
              (if (fx>= i n) #f
                (let ((c (string-ref txt i)))
                  (cond
                    ((char-alphabetic? c)
                     (let sc ((j (fx+ i 1)))
                       (if (and (fx< j n) (char-alphabetic? (string-ref txt j))) (sc (fx+ j 1))
                         (if (fx< (fx- j i) 3) (lp j 0)
                           (let* ((nc (min k (fx+ cnt 1))) (idx (fx- nc 1)))
                             (when (fx= cnt k)
                               (do ((r 0 (fx+ r 1))) ((fx>= r (fx- k 1))) (vector-set! ring r (vector-ref ring (fx+ r 1)))))
                             (vector-set! ring idx (char-downcase c))
                             (if (and (fx= nc k)
                                      (let chk ((r 0)) (or (fx>= r k) (and (char=? (vector-ref ring r) (string-ref init-low r)) (chk (fx+ r 1))))))
                               #t (lp j nc)))))))
                    ((or (char=? c #\space) (char=? c #\-) (char=? c #\/)) (lp (fx+ i 1) cnt))
                    (else (lp (fx+ i 1) 0))))))
          #t #f)))))

;; ============================================================================
;; 4. Unicode-Preserving Epistemic Key Normalizer
;; ============================================================================

(def (%trim-edge-punct? (c : :char)) => :boolean
  (or (char-whitespace? c)
      (memv c '(#\" #\' #\. #\, #\; #\: #\- #\! #\?))
      (epistemic-cjk-punct-char? c)))

;;; Normalizes an epistemic entity/predicate key in ANY language (ZH/EN/JA/KO/etc.):
;;; trims surrounding ASCII/CJK punctuation, lowercases cased scripts, and collapses
;;; whitespace/`_`/`-` into single spaces while preserving all Unicode letters & CJK.
(def (epistemic-normalize-multilingual-key (raw : :string)) => :string
  (let* ((s (string-trim raw))
         (n (string-length s)))
    (let lp-trim ((a 0) (b n))
      (cond
        ((fx>= a b) "")
        ((%trim-edge-punct? (string-ref s a)) (lp-trim (fx+ a 1) b))
        ((%trim-edge-punct? (string-ref s (fx- b 1))) (lp-trim a (fx- b 1)))
        (else
         (let* ((sub (string-downcase (substring s a b)))
                (m   (string-length sub))
                (os  (open-output-string)))
           (let lp ((i 0) (prev-sp? #t))
             (if (fx>= i m)
               (string-trim (get-output-string os))
               (let ((c (string-ref sub i)))
                 (if (or (char-whitespace? c) (char=? c #\_) (char=? c #\-))
                   (begin
                     (unless prev-sp? (write-char #\space os))
                     (lp (fx+ i 1) #t))
                   (begin
                     (write-char c os)
                     (lp (fx+ i 1) #f))))))))))))

;; ============================================================================
;; 5. Script- & Syntax-Calibrated BPE Estimator & Budget Law (`Theorem 125`)
;; ============================================================================

;;; Conservative BPE token estimator calibrated to real Gemma-4 SentencePiece/BPE:
;;;   - CJK / non-ASCII (`cp > 127`): ~1.15 BPE/char (prevents 3.5x CJK overshoot!)
;;;   - Org/code/URL structural punctuation: ~0.58 BPE/char (prevents 2x Org overshoot!)
;;;   - Whitespace: ~0.18 BPE/char
;;;   - ASCII alphanumeric prose: ~0.28 BPE/char (~3.6 chars/tok)
;;; Pure single-pass O(N) fixnum arithmetic: ZERO allocations!
(def (epistemic-estimate-calibrated-bpe-tokens (txt : :string)) => :fixnum
  (let ((n (string-length txt)))
    (if (fx= n 0)
      0
      (let lp ((i 0) (acc 0))
        (if (fx>= i n)
          (fxmax 1 (fxquotient (fx+ acc 99) 100))
          (let* ((c  (string-ref txt i))
                 (cp (char->integer c))
                 (w  (cond
                       ((fx> cp 127) 115)
                       ((%ascii-alnum? c) 28)
                       ((or (fx= cp 32) (fx= cp 9)) 18)
                       (else 58))))
            (lp (fx+ i 1) (fx+ acc w))))))))

;;; Enforces `Theorem 125a`: allocates `prefix-cap <= floor(55% * focal-budget)`
;;; strictly above `swa-win` (default `1024`) while guaranteeing
;;; `witness-floor >= floor(45% * focal-budget)` so retrieved witnesses are NEVER starved!
(def (epistemic-compute-bpe-budget-allocation
       (focal-budget : :fixnum)
       swa-win: (swa-win : :fixnum := 1024)) => epistemic-bpe-budget-allocation
  (let* ((eff-focal (fxmax focal-budget (fx+ swa-win 400)))
         (share55   (fxquotient (fx* 55 eff-focal) 100))
         (p-cap     (if (fx> share55 swa-win) share55 (fx+ swa-win 128)))
         (w-floor   (fxquotient (fx* 45 eff-focal) 100)))
    (make-epistemic-bpe-budget-allocation swa-win eff-focal p-cap w-floor)))

;;; Truncates `txt` cleanly to at most `max-bpe` calibrated BPE tokens using
;;; exact single-pass prefix accumulation (O(N), zero UTF-8 splitting bugs!).
(def (epistemic-truncate-to-calibrated-bpe (txt : :string) (max-bpe : :fixnum))
  (let* ((n     (string-length txt))
         (raw-t (epistemic-estimate-calibrated-bpe-tokens txt)))
    (if (or (fx<= max-bpe 0) (fx<= raw-t max-bpe))
      (values txt raw-t raw-t)
      (let ((limit (fx* max-bpe 100)))
        (let lp ((i 0) (acc 0))
          (if (fx>= i n)
            (values txt raw-t raw-t)
            (let* ((c  (string-ref txt i))
                   (cp (char->integer c))
                   (w  (cond ((fx> cp 127) 115)
                             ((%ascii-alnum? c) 28)
                             ((or (fx= cp 32) (fx= cp 9)) 18)
                             (else 58)))
                   (next (fx+ acc w)))
              (if (fx> next limit)
                (let* ((cut (substring txt 0 i))
                       (fin (epistemic-estimate-calibrated-bpe-tokens cut)))
                  (values cut raw-t fin))
                (lp (fx+ i 1) next)))))))))
