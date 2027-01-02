;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/reasoning/temporal-causality/epistemic-org-subsection-folder
;;;
;;; Constitutional Law 35 — Lossless ORG-Element Structural Sub-Section Folding,
;;; Zero-Silent-Omission Query-Driven Verbatim Unfold, Fold-Mask-Isolated Causal-Cut
;;; LCP Delta Mounting & Epoch-Fenced Section Token Cache (`SF-1a..1e`, `[RED-NEG-SF-1..8]`).
;;;
;;; Formal Proofs:
;;;   - Pure Lean 4 (`-DwarningAsError=true`, `0 sorry`, `0 axiom`):
;;;     `OrgSubSectionStructuralFoldSafety.lean`
;;;   - Two-Layer `LeanPoo.Quint`:
;;;     `IcsOrgSubSectionStructuralFoldSpec.lean` (`9/9` PASS).
;;;
;;; Architectural Guarantees:
;;;   - `SF-1a`: Single-pass deterministic Org-Element partition preserves EVERY
;;;     byte verbatim (`summary-loss-bytes = 0`): full-unfold reproduces `raw-text`
;;;     byte-for-byte; prose-starved sections fail-closed unfold all content blocks.
;;;   - `SF-1b`: Zero-silent-omission query-driven automatic unfold: any query term
;;;     matching a folded drawer, plain-list, src-block, or table unconditionally
;;;     sets its unfold bit and mounts that child block verbatim into GPU `EMUU-KV`.
;;;   - `SF-1c`: Fold-mask-isolated LCP prefix reuse: changing `fold-mask`,
;;;     `content-digest`, `corpus-epoch`, or defeat/shadow status breaks LCP fail-closed.
;;;   - `SF-1d`: Epoch-fenced & fold-mask-isolated section token-encoding cache key.
;;;   - `SF-1e`: Defeat-fenced & tenant-fenced unfolded drafter parity + GDN slot conservation.
;;;
;;; Strictly pure Reasoning Tier-3 SSOT: ZERO `runtime/*`, ZERO `models/*`,
;;; ZERO I/O, ZERO C/FFI, ZERO `eval`, ZERO raw `box`.

(import (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/lease/granular-list-fold-and-cold-subslice)

(export
  +sf-max-foldable-blocks+
  (struct-out org-fold-segment)
  (struct-out org-folded-section-index)
  (struct-out org-fold-projection-receipt)
  (struct-out folded-cut-prefix-entry)
  sf-parse-org-subsection-index
  sf-extract-query-terms
  sf-compute-unfold-mask
  sf-render-folded-section
  sf-project-org-section-for-query
  sf-full-unfold-mask
  sf-folded-entry-reusable?
  sf-compute-lcp-len
  sf-tok-cache-key
  sf-tok-cache-hit-admissible?
  sf-unfolded-drafter-admissible?
  EpistemicOrgSubSectionFolder.)

(def +sf-max-foldable-blocks+ 28)

;; ============================================================================
;; 1. Records
;; ============================================================================

(defstruct org-fold-segment
  ((kind          : :symbol)   ;; 'spine | 'drawer | 'plain-list | 'plain-list-caption | 'src-block | 'table
   (block-idx     : :fixnum)   ;; `-1` for `'spine`, `0..M-1` for foldable child blocks
   (text          : :string)   ;; exact original UTF-8 lines including `\n`
   (byte-len      : :fixnum)
   (terms-ht      : :t)        ;; hash-table `normalized-term -> #t` (for foldable blocks)
   (list-group-id : :fixnum))  ;; `-1` for standalone blocks; `>= 0` for `ND-6a` granular list sibling groups
  transparent: #t
  final: #t)

(defstruct org-folded-section-index
  ((raw-text               : :string)
   (raw-bytes              : :fixnum)
   (segments               : :list)     ;; ordered list of `org-fold-segment`
   (total-blocks           : :fixnum)
   (has-declarative-prose? : :boolean)
   (content-block-mask     : :fixnum))  ;; bitmask of non-drawer content blocks
  transparent: #t
  final: #t)

(defstruct org-fold-projection-receipt
  ((projected-text        : :string)
   (unfold-mask           : :fixnum)
   (total-blocks          : :fixnum)
   (unfolded-blocks       : :fixnum)
   (raw-bytes             : :fixnum)
   (projected-bytes       : :fixnum)
   (folded-bytes-saved    : :fixnum)
   (summary-loss-bytes    : :fixnum)    ;; ALWAYS `0`
   (auto-unfold-triggered? : :boolean)
   (prose-starved-guarded? : :boolean))
  transparent: #t
  final: #t)

(defstruct folded-cut-prefix-entry
  ((section-id     : :string)
   (fold-mask      : :fixnum)
   (content-digest : :integer)
   (corpus-epoch   : :fixnum)
   (end-tok-pos    : :fixnum)
   (gdn-slot-id    : :fixnum))
  transparent: #t
  final: #t)

;; ============================================================================
;; 2. Pure Lexical & Org-Element Line Classifiers (ZERO Regex, ZERO I/O)
;; ============================================================================

(def (%ws-char? (c : :char)) => :boolean
  (or (char=? c #\space) (char=? c #\tab) (char=? c #\newline) (char=? c #\return)))

(def (%trim-str (s : :string)) => :string
  (let* ((n (string-length s))
         (lo (let lp ((i 0))
               (if (and (fx< i n) (%ws-char? (string-ref s i))) (lp (fx+ i 1)) i)))
         (hi (let lp ((j n))
               (if (and (fx> j lo) (%ws-char? (string-ref s (fx- j 1)))) (lp (fx- j 1)) j))))
    (if (fx<= hi lo) "" (substring s lo hi))))

(def (%string-ci-starts-with? (s : :string) (pfx : :string)) => :boolean
  (let ((n (string-length s)) (m (string-length pfx)))
    (and (fx>= n m)
         (let lp ((i 0))
           (cond ((fx>= i m) #t)
                 ((char-ci=? (string-ref s i) (string-ref pfx i)) (lp (fx+ i 1)))
                 (else #f))))))

;; Split `raw-text` into exact newline-preserving line slices so concatenating
;; all slices reproduces `raw-text` byte-for-byte!
(def (%split-lines-exact (s : :string)) => :list
  (let ((n (string-length s)))
    (if (fx= n 0)
      '()
      (let lp ((i 0) (st 0) (acc '()))
        (cond
          ((fx>= i n)
           (if (fx< st n)
             (reverse (cons (substring s st n) acc))
             (reverse acc)))
          ((char=? (string-ref s i) #\newline)
           (lp (fx+ i 1) (fx+ i 1) (cons (substring s st (fx+ i 1)) acc)))
          (else (lp (fx+ i 1) st acc)))))))

(def (%drawer-name-char? (c : :char)) => :boolean
  (or (char-alphabetic? c) (char-numeric? c) (char=? c #\_) (char=? c #\-)))

;; Org drawer open line: trimmed `:NAME:` (non-empty, not `:END:`, no spaces).
(def (%drawer-open-line? (trimmed : :string)) => :boolean
  (let ((n (string-length trimmed)))
    (and (fx>= n 3)
         (char=? (string-ref trimmed 0) #\:)
         (char=? (string-ref trimmed (fx- n 1)) #\:)
         (not (string-ci=? trimmed ":END:"))
         (let lp ((i 1))
           (cond ((fx>= i (fx- n 1)) #t)
                 ((%drawer-name-char? (string-ref trimmed i)) (lp (fx+ i 1)))
                 (else #f))))))

(def (%drawer-end-line? (trimmed : :string)) => :boolean
  (string-ci=? trimmed ":END:"))

(def (%src-begin-line? (trimmed : :string)) => :boolean
  (%string-ci-starts-with? trimmed "#+begin_"))

(def (%src-end-line? (trimmed : :string)) => :boolean
  (%string-ci-starts-with? trimmed "#+end_"))

(def (%table-line? (trimmed : :string)) => :boolean
  (and (fx> (string-length trimmed) 0)
       (char=? (string-ref trimmed 0) #\|)))

(def (%plain-list-line? (trimmed : :string)) => :boolean
  (let ((n (string-length trimmed)))
    (cond
      ((and (fx>= n 2)
            (or (char=? (string-ref trimmed 0) #\-)
                (char=? (string-ref trimmed 0) #\+))
            (char=? (string-ref trimmed 1) #\space))
       #t)
      ((and (fx>= n 3) (char-numeric? (string-ref trimmed 0)))
       (let lp ((i 1))
         (cond
           ((fx>= i (fx- n 1)) #f)
           ((char-numeric? (string-ref trimmed i)) (lp (fx+ i 1)))
           ((and (or (char=? (string-ref trimmed i) #\.)
                     (char=? (string-ref trimmed i) #\)))
                 (char=? (string-ref trimmed (fx+ i 1)) #\space))
            #t)
           (else #f))))
      (else #f))))

(def (%headline-line? (trimmed : :string)) => :boolean
  (and (fx>= (string-length trimmed) 2)
       (char=? (string-ref trimmed 0) #\*)))

(def (%keyword-or-comment-line? (trimmed : :string)) => :boolean
  (and (fx>= (string-length trimmed) 1)
       (char=? (string-ref trimmed 0) #\#)))

(def (%list-caption-line? (trimmed : :string)) => :boolean
  (let ((n (string-length trimmed)))
    (and (fx>= n 4)
         (not (%headline-line? trimmed))
         (not (%keyword-or-comment-line? trimmed))
         (not (%drawer-open-line? trimmed))
         (not (%plain-list-line? trimmed))
         (not (%table-line? trimmed))
         (char=? (string-ref trimmed (fx- n 1)) #\:))))

(def (%declarative-prose-line? (trimmed : :string)) => :boolean
  (and (fx>= (string-length trimmed) 8)
       (not (%headline-line? trimmed))
       (not (%keyword-or-comment-line? trimmed))
       (not (%drawer-open-line? trimmed))
       (not (%drawer-end-line? trimmed))
       (not (%plain-list-line? trimmed))
       (not (%table-line? trimmed))))

(def (%term-char? (c : :char)) => :boolean
  (or (char-alphabetic? c) (char-numeric? c) (char=? c #\_) (char=? c #\-)))

(def (%trim-edge-hyphens (s : :string)) => :string
  (let* ((n (string-length s))
         (lo (let lp ((i 0))
               (if (and (fx< i n)
                        (or (char=? (string-ref s i) #\-)
                            (char=? (string-ref s i) #\_)))
                 (lp (fx+ i 1)) i)))
         (hi (let lp ((j n))
               (if (and (fx> j lo)
                        (or (char=? (string-ref s (fx- j 1)) #\-)
                            (char=? (string-ref s (fx- j 1)) #\_)))
                 (lp (fx- j 1)) j))))
    (if (fx<= hi lo) "" (substring s lo hi))))

(def (%stopword? (w : :string)) => :boolean
  (and (member w
         '("the" "and" "for" "are" "was" "were" "what" "which" "who" "where"
           "when" "how" "why" "that" "this" "these" "those" "with" "from"
           "have" "has" "had" "into" "onto" "about" "your" "our" "their"
           "its" "can" "could" "would" "should" "will" "not" "but" "also"
           "very" "just" "only" "than" "then" "them" "they" "you" "she"
           "his" "her" "all" "any" "report" "exact" "concisely" "briefly"
           "please" "give" "tell" "state" "show" "find" "get" "user"
           "assistant" "system" "model"))
       #t))

;; Extract normalized lowercase lexical tokens (preserving hyphen/underscore
;; identifiers like `alpha-reactor-spec` and `c4_rank` as intact terms!).
(def (%index-terms-into-ht! (text : :string) (ht : :t)) => :void
  (let ((n (string-length text)))
    (let lp ((i 0) (st -1))
      (cond
        ((fx>= i n)
         (when (fx>= st 0)
           (let ((w (%trim-edge-hyphens (string-downcase (substring text st n)))))
             (when (and (fx>= (string-length w) 3) (not (%stopword? w)))
               (hash-put! ht w #t)))))
        ((%term-char? (string-ref text i))
         (lp (fx+ i 1) (if (fx< st 0) i st)))
        (else
         (when (fx>= st 0)
           (let ((w (%trim-edge-hyphens (string-downcase (substring text st i)))))
             (when (and (fx>= (string-length w) 3) (not (%stopword? w)))
               (hash-put! ht w #t))))
         (lp (fx+ i 1) -1)))))
  (void))

(def (%concat-strings (xs : :list)) => :string
  (if (null? xs)
    ""
    (apply string-append xs)))

(def (%utf8-len (s : :string)) => :fixnum
  (u8vector-length (string->utf8 s)))

;; ============================================================================
;; 3. `SF-1a`: Single-Pass Lossless Org-Element Structural Partitioner
;; ============================================================================

(def (sf-parse-org-subsection-index (raw-text : :string)) => org-folded-section-index
  (let* ((lines   (%split-lines-exact raw-text))
         (n-lines (length lines))
         (lvec    (list->vector lines))
         (tvec    (let ((v (make-vector n-lines "")))
                    (do ((i 0 (fx+ i 1))) ((fx>= i n-lines) v)
                      (vector-set! v i (%trim-str (vector-ref lvec i))))))
         (segs-rev '())
         (spine-buf '())
         (blk-idx  0)
         (next-grp 0)
         (has-prose? #f)
         (content-mask 0))
    (def (flush-spine!)
      (when (pair? spine-buf)
        (let ((tx (%concat-strings (reverse spine-buf))))
          (set! segs-rev
            (cons (make-org-fold-segment 'spine -1 tx (%utf8-len tx) #f -1) segs-rev))
          (set! spine-buf '()))))
    (def (emit-fold-block! kind slice-lines (grp-id : :fixnum := -1))
      (if (fx>= blk-idx +sf-max-foldable-blocks+)
        ;; Fail-closed cap: keep overflow blocks verbatim in spine!
        (for-each (lambda (ln) (set! spine-buf (cons ln spine-buf))) slice-lines)
        (begin
          (flush-spine!)
          (let ((tx (%concat-strings slice-lines))
                (ht (make-hash-table))
                (bi blk-idx))
            (%index-terms-into-ht! tx ht)
            (when (memq kind '(plain-list plain-list-caption src-block table))
              (set! content-mask (fxior content-mask (fxarithmetic-shift-left 1 bi))))
            (set! segs-rev
              (cons (make-org-fold-segment kind bi tx (%utf8-len tx) ht grp-id) segs-rev))
            (set! blk-idx (fx+ blk-idx 1))))))
    (let lp ((i 0))
      (when (fx< i n-lines)
        (let ((ln (vector-ref lvec i))
              (tr (vector-ref tvec i)))
          (cond
            ;; 1. Org Drawer (`:PROPERTIES: ... :END:`, `:LOGBOOK: ... :END:`, etc.)
            ((%drawer-open-line? tr)
             (let find-end ((j (fx+ i 1)))
               (cond
                 ((fx>= j n-lines)
                  ;; Unclosed drawer: fail-closed keep verbatim in spine!
                  (set! spine-buf (cons ln spine-buf))
                  (lp (fx+ i 1)))
                 ((%drawer-end-line? (vector-ref tvec j))
                  (let collect ((k i) (acc '()))
                    (if (fx> k j)
                      (begin
                        (emit-fold-block! 'drawer (reverse acc))
                        (lp (fx+ j 1)))
                      (collect (fx+ k 1) (cons (vector-ref lvec k) acc)))))
                 (else (find-end (fx+ j 1))))))

            ;; 2. Org Block (`#+begin_... ... #+end_...`)
            ((%src-begin-line? tr)
             (let find-end ((j (fx+ i 1)))
               (cond
                 ((fx>= j n-lines)
                  (set! spine-buf (cons ln spine-buf))
                  (lp (fx+ i 1)))
                 ((%src-end-line? (vector-ref tvec j))
                  (let collect ((k i) (acc '()))
                    (if (fx> k j)
                      (begin
                        (emit-fold-block! 'src-block (reverse acc))
                        (lp (fx+ j 1)))
                      (collect (fx+ k 1) (cons (vector-ref lvec k) acc)))))
                 (else (find-end (fx+ j 1))))))

            ;; 3. Org Table (`| ... |` contiguous block)
            ((%table-line? tr)
             (let collect ((j i) (acc '()))
               (if (and (fx< j n-lines) (%table-line? (vector-ref tvec j)))
                 (collect (fx+ j 1) (cons (vector-ref lvec j) acc))
                 (begin
                   (emit-fold-block! 'table (reverse acc))
                   (lp j)))))

            ;; 4. Org Plain-List (`- ...` / `+ ` / `1. `, optionally with immediate caption line)
            ;; `ND-6a`: Large plain-lists (`N > 8` items) partition losslessly into sibling
            ;; chunks (`<= +sf-max-foldable-blocks+`) for Shannon self-information selective unfold!
            ((or (%plain-list-line? tr)
                 (and (%list-caption-line? tr)
                      (fx< (fx+ i 1) n-lines)
                      (%plain-list-line? (vector-ref tvec (fx+ i 1)))))
             (let* ((cap-line  (if (%plain-list-line? tr) #f ln))
                    (start-j   (if (%plain-list-line? tr) i (fx+ i 1))))
               (let collect ((j start-j) (items-rev '()))
                 (if (and (fx< j n-lines) (%plain-list-line? (vector-ref tvec j)))
                   (collect (fx+ j 1) (cons (vector-ref lvec j) items-rev))
                   (let* ((items     (reverse items-rev))
                          (item-n    (length items))
                          (rem-slots (fxmax 0 (fx- +sf-max-foldable-blocks+ blk-idx)))
                          (cap-cost  (if cap-line 1 0))
                          (avail     (fxmax 0 (fx- rem-slots cap-cost)))
                          (chunks    (nd6-list-chunk-count item-n avail)))
                     (if (and (fx>= chunks 2) (fx> item-n +nd6-min-list-split-items+))
                       (let ((gid   next-grp)
                             (csz   (nd6-list-chunk-size item-n chunks)))
                         (set! next-grp (fx+ next-grp 1))
                         (when cap-line
                           (emit-fold-block! 'plain-list-caption (list cap-line) gid))
                         (let chunk-lp ((rem items))
                           (when (pair? rem)
                             (let take ((xs rem) (k 0) (acc '()))
                               (if (or (null? xs) (fx>= k csz))
                                 (begin
                                   (emit-fold-block! 'plain-list (reverse acc) gid)
                                   (chunk-lp xs))
                                 (take (cdr xs) (fx+ k 1) (cons (car xs) acc)))))))
                       (emit-fold-block! 'plain-list (if cap-line (cons cap-line items) items) -1))
                     (lp j))))))

            ;; 5. Verbatim Spine (headline or declarative prose paragraph)
            (else
             (when (%declarative-prose-line? tr)
               (set! has-prose? #t))
             (set! spine-buf (cons ln spine-buf))
             (lp (fx+ i 1)))))))
    (flush-spine!)
    (make-org-folded-section-index
      raw-text (%utf8-len raw-text) (reverse segs-rev) blk-idx has-prose? content-mask)))

(def (sf-full-unfold-mask (sec-index : org-folded-section-index)) => :fixnum
  (let ((m (org-folded-section-index-total-blocks sec-index)))
    (if (fx<= m 0) 0 (fx- (fxarithmetic-shift-left 1 m) 1))))

;; ============================================================================
;; 4. `SF-1b`: Zero-Silent-Omission Query-Driven Automatic Verbatim Unfold
;; ============================================================================

;; Strip `\x01;role\x02;` chat-wire prefixes cleanly before extracting query terms.
(def (%strip-chat-wire-headers (s : :string)) => :string
  (let ((n (string-length s))
        (out '()))
    (let lp ((i 0))
      (cond
        ((fx>= i n) (%concat-strings (reverse out)))
        ((char=? (string-ref s i) #\x01)
         (let skip ((j (fx+ i 1)))
           (cond
             ((fx>= j n) (%concat-strings (reverse out)))
             ((char=? (string-ref s j) #\x02) (lp (fx+ j 1)))
             (else (skip (fx+ j 1))))))
        (else
         (let scan ((j i))
           (if (or (fx>= j n) (char=? (string-ref s j) #\x01))
             (begin
               (set! out (cons (substring s i j) out))
               (lp j))
             (scan (fx+ j 1)))))))))

(def (%collect-raw-query-strings! expr (acc-ht : :t)) => :void
  (cond
    ((string? expr)
     (%index-terms-into-ht! expr acc-ht))
    ((and (pair? expr) (eq? (car expr) 'id))
     ;; Section-selection `(id "sec-...")` selects the section via GQL/Index;
     ;; do not falsely unfold `:PROPERTIES:` solely from the ID lookup clause.
     (void))
    ((pair? expr)
     (%collect-raw-query-strings! (car expr) acc-ht)
     (%collect-raw-query-strings! (cdr expr) acc-ht))
    ((symbol? expr)
     (let ((s (symbol->string expr)))
       (unless (member s '("id" "and" "or" "not" "tag" "title" "all" "any"))
         (%index-terms-into-ht! s acc-ht))))
    (else (void))))

;; Returns `(values term-list force-all?)` from `raw-query` + `prompt-text`.
(def (sf-extract-query-terms raw-query (prompt-text : :string))
  (let ((ht (make-hash-table)))
    (%collect-raw-query-strings! raw-query ht)
    (%index-terms-into-ht! (%strip-chat-wire-headers prompt-text) ht)
    (let ((force-all? (or (hash-key? ht "verbatim")
                          (hash-key? ht "unfold")
                          (hash-key? ht "raw-org")
                          (hash-key? ht "full-section")))
          (terms '()))
      (hash-for-each (lambda (k _v) (set! terms (cons k terms))) ht)
      (values terms force-all?))))

(def (%mask-bit? (mask : :fixnum) (b : :fixnum)) => :boolean
  (not (fx= (fxand mask (fxarithmetic-shift-left 1 b)) 0)))

(def (%terms-overlap-ht? (qterms : :list) (bht : :t)) => :boolean
  (and (hash-table? bht)
       (let lp ((xs qterms))
         (cond
           ((null? xs) #f)
           ((hash-key? bht (car xs)) #t)
           (else (lp (cdr xs)))))))

(def (%count-terms-overlap-ht (qterms : :list) (bht : :t)) => :fixnum
  (if (not (hash-table? bht))
    0
    (let lp ((xs qterms) (c 0))
      (if (null? xs)
        c
        (lp (cdr xs) (if (hash-key? bht (car xs)) (fx+ c 1) c))))))

;; Compute zero-silent-omission `unfold-mask` (`SF-1a` + `SF-1b` + `ND-6a`).
;; For granular sibling plain-list groups (`list-group-id >= 0`, `M >= 2`),
;; computes per-term sibling frequency `df(t)`: selective terms (`1 <= df(t) < M`,
;; `I(t) = log2(M/df(t)) > 0`) unfold matching sibling chunks while pruning
;; universal noise (`df == M`); when no term is selective, fails closed to all matches.
;; Returns `(values unfold-mask unfolded-count auto-triggered? prose-guarded?)`.
(def (sf-compute-unfold-mask (sec-index : org-folded-section-index)
                             (query-terms : :list)
                             force-all?: (force-all? : :boolean := #f))
  (using (idx sec-index :- org-folded-section-index)
    (if (fx<= idx.total-blocks 0)
      (values 0 0 #f #f)
      (let* ((prose-guard? (not idx.has-declarative-prose?))
             (mask (cond
                     (force-all? (sf-full-unfold-mask idx))
                     (prose-guard? idx.content-block-mask)
                     (else 0)))
             (auto? #f))
        (unless force-all?
          (let ((grp-siblings (make-hash-table-eq))
                (grp-captions (make-hash-table-eq)))
            (for-each
              (lambda (seg)
                (using (s seg :- org-fold-segment)
                  (cond
                    ((fx< s.block-idx 0) (void))
                    ((and (eq? s.kind 'plain-list) (fx>= s.list-group-id 0))
                     (hash-put! grp-siblings s.list-group-id
                                (cons s (hash-ref grp-siblings s.list-group-id '()))))
                    ((and (eq? s.kind 'plain-list-caption) (fx>= s.list-group-id 0))
                     (hash-put! grp-captions s.list-group-id s))
                    (else
                     (when (%terms-overlap-ht? query-terms s.terms-ht)
                       (set! mask (fxior mask (fxarithmetic-shift-left 1 s.block-idx)))
                       (set! auto? #t))))))
              idx.segments)
            ;; `ND-6a`: Resolve each granular sibling list group under Shannon self-information!
            (hash-for-each
              (lambda (gid sibs)
                (let* ((m-sibs (length sibs))
                       (sel-terms
                         (let lp ((qt query-terms) (acc '()))
                           (if (null? qt)
                             acc
                             (let* ((t  (car qt))
                                    (df (let cnt ((xs sibs) (c 0))
                                          (if (null? xs)
                                            c
                                            (let ((ht (org-fold-segment-terms-ht (:- (car xs) org-fold-segment))))
                                              (cnt (cdr xs) (if (and (hash-table? ht) (hash-key? ht t)) (fx+ c 1) c)))))))
                               (lp (cdr qt) (if (nd6-term-is-selective? df m-sibs) (cons t acc) acc))))))
                       (sel-cnt (length sel-terms))
                       (any-unfolded? #f))
                  (for-each
                    (lambda (seg)
                      (using (s seg :- org-fold-segment)
                        (let ((sel-hits (%count-terms-overlap-ht sel-terms s.terms-ht))
                              (any-hits (%count-terms-overlap-ht query-terms s.terms-ht)))
                          (when (nd6-sibling-chunk-unfold? #f prose-guard? sel-cnt sel-hits any-hits)
                            (set! mask (fxior mask (fxarithmetic-shift-left 1 s.block-idx)))
                            (when (or (fx> sel-hits 0) (fx> any-hits 0))
                              (set! auto? #t))
                            (set! any-unfolded? #t)))))
                    sibs)
                  (let ((cap (hash-ref grp-captions gid #f)))
                    (when cap
                      (using (cs cap :- org-fold-segment)
                        (let ((cap-hit? (%terms-overlap-ht? query-terms cs.terms-ht)))
                          (when (or any-unfolded? cap-hit? prose-guard?)
                            (set! mask (fxior mask (fxarithmetic-shift-left 1 cs.block-idx)))
                            (when cap-hit? (set! auto? #t)))))))))
              grp-siblings)))
        (let ((cnt (let lp ((b 0) (c 0))
                     (if (fx>= b idx.total-blocks) c
                       (lp (fx+ b 1) (if (%mask-bit? mask b) (fx+ c 1) c))))))
          (values mask cnt (or auto? force-all?) prose-guard?))))))

;; Render exact verbatim projection under `unfold-mask` (`0` summary loss!).
(def (sf-render-folded-section (sec-index : org-folded-section-index)
                               (unfold-mask : :fixnum)) => :string
  (using (idx sec-index :- org-folded-section-index)
    (let ((parts '()))
      (for-each
        (lambda (seg)
          (using (s seg :- org-fold-segment)
            (when (or (eq? s.kind 'spine)
                      (and (fx>= s.block-idx 0) (%mask-bit? unfold-mask s.block-idx)))
              (set! parts (cons s.text parts)))))
        idx.segments)
      (%concat-strings (reverse parts)))))

;; Single-call convenience projection returning an immutable `org-fold-projection-receipt`.
(def (sf-project-org-section-for-query
       (sec-index-or-text : :t)
       raw-query
       (prompt-text : :string)
       enable-folding?: (enable-folding? : :boolean := #t)
       force-all?:      (force-all-in? : :boolean := #f)) => org-fold-projection-receipt
  (let ((idx (if (org-folded-section-index? sec-index-or-text)
               (:- sec-index-or-text org-folded-section-index)
               (sf-parse-org-subsection-index (:- sec-index-or-text :string)))))
    (if (not enable-folding?)
      (let ((fmask (sf-full-unfold-mask idx)))
        (make-org-fold-projection-receipt
          (org-folded-section-index-raw-text idx)
          fmask
          (org-folded-section-index-total-blocks idx)
          (org-folded-section-index-total-blocks idx)
          (org-folded-section-index-raw-bytes idx)
          (org-folded-section-index-raw-bytes idx)
          0 0 #f #f))
      (let-values (((qterms q-force?) (sf-extract-query-terms raw-query prompt-text)))
        (let-values (((mask ucnt auto? pguard?)
                      (sf-compute-unfold-mask idx qterms force-all?: (or force-all-in? q-force?))))
          (let* ((ptx  (sf-render-folded-section idx mask))
                 (plen (%utf8-len ptx))
                 (rlen (org-folded-section-index-raw-bytes idx))
                 (sav  (fxmax 0 (fx- rlen plen))))
            (make-org-fold-projection-receipt
              ptx mask (org-folded-section-index-total-blocks idx) ucnt
              rlen plen sav 0 auto? pguard?)))))))

;; ============================================================================
;; 5. `SF-1c`, `SF-1d`, `SF-1e`: Fold-Mask LCP, Token Cache Key & Drafter Fence
;; ============================================================================

(def (sf-folded-entry-reusable? (mounted : folded-cut-prefix-entry)
                                (target-sid : :string)
                                (target-fold-mask : :fixnum)
                                (target-digest : :integer)
                                (target-epoch : :fixnum)
                                (target-defeated? : :boolean)
                                (target-shadowed? : :boolean)) => :boolean
  (using (m mounted :- folded-cut-prefix-entry)
    (and (string=? m.section-id target-sid)
         (fx= m.fold-mask target-fold-mask)
         (= m.content-digest target-digest)
         (fx= m.corpus-epoch target-epoch)
         (not target-defeated?)
         (not target-shadowed?))))

;; Compute exact fold-mask-isolated LCP length across `mounted-entries` and
;; `target-specs`, where each target spec is
;; `(vector sid fold-mask digest defeated? shadowed? ...)`.
(def (sf-compute-lcp-len (mounted-entries : :list)
                         (target-specs : :list)
                         (corpus-epoch : :fixnum)
                         require-gdn-slot?: (req-gdn? : :boolean := #f)) => :fixnum
  (let lp ((ms mounted-entries) (ts target-specs) (k 0) (best-valid 0))
    (if (or (null? ms) (null? ts))
      (if req-gdn? best-valid k)
      (let* ((m   (:- (car ms) folded-cut-prefix-entry))
             (tv  (:- (car ts) :vector))
             (ok? (sf-folded-entry-reusable?
                    m
                    (:- (vector-ref tv 0) :string)
                    (:- (vector-ref tv 1) :fixnum)
                    (:- (vector-ref tv 2) :integer)
                    corpus-epoch
                    (:- (vector-ref tv 3) :boolean)
                    (:- (vector-ref tv 4) :boolean))))
        (if (not ok?)
          (if req-gdn? best-valid k)
          (let* ((nk  (fx+ k 1))
                 (nbv (if (or (not req-gdn?) (fx>= (folded-cut-prefix-entry-gdn-slot-id m) 0))
                        nk
                        best-valid)))
            (lp (cdr ms) (cdr ts) nk nbv)))))))

;; `SF-1d`: Canonical 5-tuple string key isolating `(sid, fold-mask, digest, epoch, first?)`.
(def (sf-tok-cache-key (sid : :string)
                       (fold-mask : :fixnum)
                       (content-digest : :integer)
                       (corpus-epoch : :fixnum)
                       (first? : :boolean)) => :string
  (string-append sid "|"
                 (number->string fold-mask) "|"
                 (number->string content-digest) "|"
                 (number->string corpus-epoch) "|"
                 (if first? "1" "0")))

(def (sf-tok-cache-hit-admissible? (cached-key : :string)
                                   (target-key : :string)
                                   (target-defeated? : :boolean)
                                   (target-shadowed? : :boolean)) => :boolean
  (and (string=? cached-key target-key)
       (not target-defeated?)
       (not target-shadowed?)))

;; `SF-1e`: Defeat-fenced & tenant-fenced unfolded section drafter admissibility.
(def (sf-unfolded-drafter-admissible? (active-tenant : :string)
                                      (node-tenant : :string)
                                      (focal? : :boolean)
                                      (defeated? : :boolean)
                                      (shadowed? : :boolean)
                                      (_fold-mask : :fixnum)) => :boolean
  (and (string=? active-tenant node-tenant)
       focal?
       (not defeated?)
       (not shadowed?)))

(.def (EpistemicOrgSubSectionFolder. self [AlgorithmEngineBase.])
  feature-name:        'law35-org-subsection-structural-folder
  implementation-name: 'lossless-org-element-fold-zero-omission-unfold-and-lcp-mask-isolation
  zero-lossy-summary?: #t
  parse-index:         sf-parse-org-subsection-index
  extract-query-terms: sf-extract-query-terms
  compute-unfold-mask: sf-compute-unfold-mask
  render-section:      sf-render-folded-section
  project-for-query:   sf-project-org-section-for-query
  compute-lcp-len:     sf-compute-lcp-len
  tok-cache-key:       sf-tok-cache-key)
