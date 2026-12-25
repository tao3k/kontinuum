;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/epistemic-hierarchical-kv-folder
;;;
;;; 1000M-Scale Multi-Stratum Lossless Org/GQL Hierarchical KV Folding Engine
;;; (`EpistemicHierarchicalKvFolder.`, `HF-1a..1c`, `HF-2`).
;;;
;;; Composes inter-section causal-cone role stratification (`L0` unmounted,
;;; `L1` lossless structural spine, `L2` query-targeted intra-section + sparse
;;; paragraph fold, `L3` verbatim full unfold) with physical GPU KV ceiling
;;; governance (`max-cut-phys-toks`) and fold-stratum-isolated composite masks.
;;;
;;; Architectural Guarantees:
;;;   - `summary-loss-bytes = 0` ALWAYS: every emitted byte is an exact verbatim
;;;     substring of the original Org section; zero lossy LLM summaries.
;;;   - Active causal cones exceeding `32K–256K` verbatim tokens inside a `1000M`
;;;     Org/GQL corpus fold losslessly into `O(1)` physical GPU KV (`<= ceiling`)
;;;     while progressive drill-down queries (`L1 -> L2 -> L3`) unfold any buried
;;;     paragraph, drawer, table, src-block, or list verbatim on demand!
;;;
;;; Strictly pure Gerbil Scheme + POO: ZERO C/FFI, ZERO raw I/O, ZERO hardcodes.

(import (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/lease/hierarchical-emmu-kv-folding-closure
        :tao3k/kontinuum/std/lease/stratum-prefix-gdn-keyframe-closure
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/think-oopp/policy
                 ect-detail-overlay-suppressible?)
        (only-in :tao3k/kontinuum/std/lease/tight-moe-shared-cut-nodecode
                 nd3-resolve-fold-prompt)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-causal-cut
                 epistemic-causal-cut-plan
                 epistemic-causal-cut-plan-mount-order-ids
                 epistemic-causal-cut-plan-focal-ids
                 epistemic-causal-cut-plan-shadowed-ids
                 epistemic-demand-causal-node-slab!)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-causal-admission-gate
                 epistemic-fnv1a-64-normalized)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-org-subsection-folder
                 org-fold-segment
                 org-fold-segment-kind
                 org-fold-segment-block-idx
                 org-fold-segment-text
                 org-fold-segment-terms-ht
                 org-folded-section-index
                 org-folded-section-index?
                 org-folded-section-index-raw-text
                 org-folded-section-index-raw-bytes
                 org-folded-section-index-segments
                 sf-parse-org-subsection-index
                 sf-extract-query-terms
                 sf-full-unfold-mask
                 sf-compute-unfold-mask
                 sf-render-folded-section))

(export
  +hf-default-l2-para-fold-chars+
  +hf-default-cut-decode-reserve+
  hf-extract-l1-structural-spine
  hf-extract-detail-delta
  hf-fold-l2-spine-paragraphs
  hf-project-causal-cut-sections
  EpistemicHierarchicalKvFolder.)

(declare (block) (standard-bindings) (extended-bindings))

;; Trigger lossless paragraph-level folding inside a single `L2` section only
;; when its spine+projected text exceeds `~1600` UTF-8 bytes (`~400` tokens).
(def +hf-default-l2-para-fold-chars+ 1600)
;; Reserve at least `512` physical KV slots for query + multi-turn decode tail.
(def +hf-default-cut-decode-reserve+ 512)

(def (%utf8-len (s : :string)) => :fixnum
  (u8vector-length (string->utf8 s)))

(def (%est-toks-from-bytes (b : :fixnum)) => :fixnum
  (if (fx<= b 0) 0 (fxmax 1 (fxquotient (fx+ b 3) 4))))

(def (%ws-char? (c : :char)) => :boolean
  (or (char=? c #\space) (char=? c #\tab) (char=? c #\newline) (char=? c #\return)))

(def (%trim-str (s : :string)) => :string
  (let* ((n (string-length s))
         (lo (let lp ((i 0))
               (if (and (fx< i n) (%ws-char? (string-ref s i))) (lp (fx+ i 1)) i)))
         (hi (let lp ((j n))
               (if (and (fx> j lo) (%ws-char? (string-ref s (fx- j 1)))) (lp (fx- j 1)) j))))
    (if (fx<= hi lo) "" (substring s lo hi))))

(def (%split-lines-exact (s : :string)) => :list
  (let ((n (string-length s)))
    (if (fx= n 0)
      '()
      (let lp ((i 0) (st 0) (acc '()))
        (cond
          ((fx>= i n)
           (if (fx< st n) (reverse (cons (substring s st n) acc)) (reverse acc)))
          ((char=? (string-ref s i) #\newline)
           (lp (fx+ i 1) (fx+ i 1) (cons (substring s st (fx+ i 1)) acc)))
          (else (lp (fx+ i 1) st acc)))))))

(def (%headline-line? (tr : :string)) => :boolean
  (and (fx>= (string-length tr) 2) (char=? (string-ref tr 0) #\*)))

(def (%prose-line? (tr : :string)) => :boolean
  (let ((n (string-length tr)))
    (and (fx>= n 8)
         (not (char=? (string-ref tr 0) #\*))
         (not (char=? (string-ref tr 0) #\#))
         (not (char=? (string-ref tr 0) #\:))
         (not (char=? (string-ref tr 0) #\|))
         (not (char=? (string-ref tr 0) #\-))
         (not (char=? (string-ref tr 0) #\+)))))

(def (%term-char? (c : :char)) => :boolean
  (or (char-alphabetic? c) (char-numeric? c) (char=? c #\_) (char=? c #\-)))

(def (%trim-edge-hyphens (s : :string)) => :string
  (let* ((n (string-length s))
         (lo (let lp ((i 0))
               (if (and (fx< i n) (or (char=? (string-ref s i) #\-) (char=? (string-ref s i) #\_)))
                 (lp (fx+ i 1)) i)))
         (hi (let lp ((j n))
               (if (and (fx> j lo) (or (char=? (string-ref s (fx- j 1)) #\-) (char=? (string-ref s (fx- j 1)) #\_)))
                 (lp (fx- j 1)) j))))
    (if (fx<= hi lo) "" (substring s lo hi))))

(def (%text-query-term-hits (text : :string) (qht : :t)) => :fixnum
  (if (or (not (hash-table? qht)) (fx= (hash-length qht) 0))
    0
    (let ((n (string-length text))
          (seen (make-hash-table))
          (hits 0))
      (let lp ((i 0) (st -1))
        (cond
          ((fx>= i n)
           (when (fx>= st 0)
             (let ((w (%trim-edge-hyphens (string-downcase (substring text st n)))))
               (when (and (fx>= (string-length w) 3) (hash-key? qht w) (not (hash-key? seen w)))
                 (hash-put! seen w #t)
                 (set! hits (fx+ hits 1)))))
           hits)
          ((%term-char? (string-ref text i))
           (lp (fx+ i 1) (if (fx< st 0) i st)))
          (else
           (when (fx>= st 0)
             (let ((w (%trim-edge-hyphens (string-downcase (substring text st i)))))
               (when (and (fx>= (string-length w) 3) (hash-key? qht w) (not (hash-key? seen w)))
                 (hash-put! seen w #t)
                 (set! hits (fx+ hits 1)))))
           (lp (fx+ i 1) -1)))))))

;; Collect distinct query terms matching ANY segment (spine OR foldable child block)
;; of `sec-index` into a fresh hash-table (`term -> #t`) for Shannon inter-section IDF.
(def (%section-matched-terms-ht (sec-index : org-folded-section-index) (qterms : :list) (qht : :t))
  (let ((matched (make-hash-table)))
    (unless (null? qterms)
      (for-each
        (lambda (seg)
          (let ((s (:- seg org-fold-segment)))
            (if (eq? (org-fold-segment-kind s) 'spine)
              (let* ((txt (org-fold-segment-text s))
                     (n   (string-length txt)))
                (let lp ((i 0) (st -1))
                  (cond
                    ((fx>= i n)
                     (when (fx>= st 0)
                       (let ((w (%trim-edge-hyphens (string-downcase (substring txt st n)))))
                         (when (hash-key? qht w) (hash-put! matched w #t)))))
                    ((%term-char? (string-ref txt i))
                     (lp (fx+ i 1) (if (fx< st 0) i st)))
                    (else
                     (when (fx>= st 0)
                       (let ((w (%trim-edge-hyphens (string-downcase (substring txt st i)))))
                         (when (hash-key? qht w) (hash-put! matched w #t))))
                     (lp (fx+ i 1) -1)))))
              (let ((bht (org-fold-segment-terms-ht s)))
                (when (hash-table? bht)
                  (for-each
                    (lambda (qt)
                      (when (hash-key? bht qt)
                        (hash-put! matched qt #t)))
                    qterms))))))
        (org-folded-section-index-segments sec-index)))
    matched))

;; Extract lossless `L1` structural spine from `sec-index`:
;; exact verbatim Org headline + first declarative thesis line (`summary-loss-bytes = 0`).
(def (hf-extract-l1-structural-spine (sec-index : org-folded-section-index)) => :string
  (let ((head-ln #f)
        (thesis-ln #f)
        (first-nonempty #f))
    (for-each
      (lambda (seg)
        (let ((s (:- seg org-fold-segment)))
          (when (and (eq? (org-fold-segment-kind s) 'spine)
                     (not (and head-ln thesis-ln)))
            (for-each
              (lambda (ln)
                (let ((tr (%trim-str ln)))
                  (when (fx> (string-length tr) 0)
                    (unless first-nonempty (set! first-nonempty ln))
                    (cond
                      ((and (not head-ln) (%headline-line? tr))
                       (set! head-ln ln))
                      ((and (not thesis-ln) (%prose-line? tr))
                       (set! thesis-ln ln))))))
              (%split-lines-exact (org-fold-segment-text s))))))
      (org-folded-section-index-segments sec-index))
    (cond
      ((and head-ln thesis-ln) (string-append head-ln thesis-ln))
      (head-ln head-ln)
      (thesis-ln thesis-ln)
      (first-nonempty first-nonempty)
      (else (org-folded-section-index-raw-text sec-index)))))

;; True iff `delta-text` contains at least one substantive non-headline,
;; non-`:PROPERTIES:`/`:END:` drawer line (prose, table, src, list, etc.).
(def (%detail-delta-has-non-prop-content? (delta-text : :string)) => :boolean
  (let lp ((xs (%split-lines-exact delta-text)) (in-prop? #f))
    (if (null? xs)
      #f
      (let* ((tr (%trim-str (:- (car xs) :string)))
             (n  (string-length tr)))
        (cond
          ((fx= n 0) (lp (cdr xs) in-prop?))
          ((%headline-line? tr) (lp (cdr xs) in-prop?))
          ((string=? (string-upcase tr) ":PROPERTIES:") (lp (cdr xs) #t))
          ((and in-prop? (string=? (string-upcase tr) ":END:")) (lp (cdr xs) #f))
          ((or in-prop? (char=? (string-ref tr 0) #\:)) (lp (cdr xs) in-prop?))
          (else #t))))))

;; Extract the strict lossless `L2`/`L3` detail overlay delta relative to `l1-spine`
;; (`GK-1`, `summary-loss-bytes = 0`). Strips exact lines already emitted verbatim
;; in `l1-spine`, returning `""` when no additional detail exists beyond `L1`, or
;; `"\n<verbatim-headline><verbatim-delta-lines>\n"` otherwise.
(def (hf-extract-detail-delta (l1-spine : :string) (full-proj : :string)) => :string
  (if (or (fx= (string-length full-proj) 0) (string=? l1-spine full-proj))
    ""
    (let ((l1-lines (%split-lines-exact l1-spine))
          (seen     (make-hash-table))
          (head-ln  #f))
      (for-each
        (lambda (ln)
          (let ((tr (%trim-str ln)))
            (when (fx> (string-length tr) 0)
              (when (and (not head-ln) (%headline-line? tr))
                (set! head-ln ln))
              (hash-put! seen tr #t))))
        l1-lines)
      (let ((rem '()))
        (for-each
          (lambda (ln)
            (let ((tr (%trim-str ln)))
              (unless (or (fx= (string-length tr) 0) (hash-key? seen tr))
                (set! rem (cons ln rem)))))
          (%split-lines-exact full-proj))
        (if (null? rem)
          ""
          (let ((body (apply string-append (reverse rem))))
            (string-append "\n" (or head-ln "") body)))))))

;; Losslessly fold non-matching prose paragraphs inside an oversized `L2` section
;; (`> max-chars` bytes), unconditionally retaining the Org headline, first
;; declarative thesis paragraph, every unfolded child block (drawer/table/src/list),
;; and every prose paragraph matching a Shannon-selective query term (`1 <= df < P`,
;; `I(t) = log2(P / df(t)) > 0`, pruning `df == P` zero-information boilerplate!).
(def (hf-fold-l2-spine-paragraphs
       (projected-text : :string)
       (qht : :t)
       (max-chars : :fixnum := +hf-default-l2-para-fold-chars+)) => :string
  (if (fx<= (%utf8-len projected-text) max-chars)
    projected-text
    (let* ((lines (%split-lines-exact projected-text))
           (paras
             (let lp ((xs lines) (cur '()) (acc '()))
               (if (null? xs)
                 (reverse (if (pair? cur) (cons (apply string-append (reverse cur)) acc) acc))
                 (let ((ln (car xs)))
                   (if (fx= (string-length (%trim-str ln)) 0)
                     (if (pair? cur)
                       (lp (cdr xs) '() (cons (apply string-append (reverse (cons ln cur))) acc))
                       (lp (cdr xs) '() acc))
                     (lp (cdr xs) (cons ln cur) acc))))))
           (is-blk?
             (lambda (tr)
               (and (fx> (string-length tr) 0)
                    (or (char=? (string-ref tr 0) #\:)
                        (char=? (string-ref tr 0) #\|)
                        (char=? (string-ref tr 0) #\#)
                        (char=? (string-ref tr 0) #\-)
                        (char=? (string-ref tr 0) #\+)))))
           ;; Compute Shannon document frequency across prose paragraphs (`P >= 2`).
           (pdf-ht (make-hash-table))
           (n-prose 0))
      (for-each
        (lambda (p)
          (let ((tr (%trim-str p)))
            (when (and (not (%headline-line? tr)) (not (is-blk? tr)) (%prose-line? tr))
              (set! n-prose (fx+ n-prose 1))
              (let ((seen (make-hash-table))
                    (n    (string-length p)))
                (let lp ((i 0) (st -1))
                  (cond
                    ((fx>= i n)
                     (when (fx>= st 0)
                       (let ((w (%trim-edge-hyphens (string-downcase (substring p st n)))))
                         (when (and (hash-key? qht w) (not (hash-key? seen w)))
                           (hash-put! seen w #t)
                           (hash-put! pdf-ht w (fx+ (hash-ref pdf-ht w 0) 1))))))
                    ((%term-char? (string-ref p i))
                     (lp (fx+ i 1) (if (fx< st 0) i st)))
                    (else
                     (when (fx>= st 0)
                       (let ((w (%trim-edge-hyphens (string-downcase (substring p st i)))))
                         (when (and (hash-key? qht w) (not (hash-key? seen w)))
                           (hash-put! seen w #t)
                           (hash-put! pdf-ht w (fx+ (hash-ref pdf-ht w 0) 1)))))
                     (lp (fx+ i 1) -1))))))))
        paras)
      ;; Keep ONLY terms with `> 1.0 bit` Shannon self-information (`df * 2 < n-prose`)!
      ;; Near-universal boilerplate terms (`df >= n-prose / 2`, `I(t) <= 1.0 bit`) are
      ;; pruned so repetitive archival paragraphs never crowd out drill-down drawers.
      (let ((sel-pht (make-hash-table)))
        (if (fx>= n-prose 3)
          (hash-for-each
            (lambda (t df)
              (when (and (fx>= df 1) (fx< (fx* df 2) n-prose))
                (hash-put! sel-pht t #t)))
            pdf-ht)
          (hash-for-each (lambda (t _v) (hash-put! sel-pht t #t)) qht))
        (let ((kept '())
              (kept-thesis? #f))
          (for-each
            (lambda (p)
              (let* ((tr   (%trim-str p))
                     (hd?  (%headline-line? tr))
                     (blk? (is-blk? tr))
                     (hit? (fx> (%text-query-term-hits p sel-pht) 0)))
                (cond
                  ((or hd? blk? hit?)
                   (set! kept (cons p kept)))
                  ((and (not kept-thesis?) (%prose-line? tr))
                   (set! kept-thesis? #t)
                   (set! kept (cons p kept))))))
            paras)
          (if (null? kept)
            projected-text
            (apply string-append (reverse kept))))))))

;; Project every section in `(epistemic-causal-cut-plan-mount-order-ids cplan)`
;; through the 4-stratum lossless hierarchical Org/GQL KV folder + physical KV
;; ceiling governor (`HF-1a..1c`, `HF-2`).
;; Returns `(values sec-data proj-ht folded-bytes-saved auto-unfold-cnt l1-cnt l2-cnt l3-cnt raw-cone-bytes)`.
(def (hf-project-causal-cut-sections
       (cplan : epistemic-causal-cut-plan)
       section-fold-index-ht
       raw-text-by-id
       raw-query
       (prompt-text : :string)
       (enable-folding? : :boolean)
       (max-cut-phys-toks : :fixnum))
  (let* ((mnt-ids  (epistemic-causal-cut-plan-mount-order-ids cplan))
         (foc-ids  (epistemic-causal-cut-plan-focal-ids cplan))
         (sh-ids   (epistemic-causal-cut-plan-shadowed-ids cplan))
         (foc-ht   (make-hash-table))
         (sh-ht    (make-hash-table))
         (eff-pr   (nd3-resolve-fold-prompt raw-query prompt-text)))
    (for-each (lambda (id) (hash-put! foc-ht id #t)) foc-ids)
    (for-each (lambda (id) (hash-put! sh-ht id #t)) sh-ids)
    (let-values (((qterms force-all?) (sf-extract-query-terms raw-query eff-pr)))
      (let ((qht (make-hash-table)))
        (for-each (lambda (t) (hash-put! qht t #t)) qterms)
        (let* ((n (length mnt-ids))
               (parsed    (make-vector n #f))
               (raw-items (make-vector n #f))
               (descs     (make-vector n #f))
               (df-ht     (make-hash-table))
               (all-df-ht (make-hash-table))
               (n-nonfoc  0)
               (raw-cone-bytes 0))
          ;; Pass A0: parse sections & compute Shannon inter-section document frequency
          ;; across non-focal ancestors AND across all `n` sections (for selective block unfold).
          (let lp ((xs mnt-ids) (i 0))
            (when (pair? xs)
              (let* ((sid  (:- (car xs) :string))
                     (slab (epistemic-demand-causal-node-slab! cplan sid))
                     (raw  (if (and (pair? slab) (string? (cdr slab)))
                             (cdr slab)
                             (hash-ref raw-text-by-id sid "")))
                     (fidx (or (hash-ref section-fold-index-ht sid #f)
                               (let ((ni (sf-parse-org-subsection-index raw)))
                                 (hash-put! section-fold-index-ht sid ni)
                                 ni)))
                     (foc? (hash-key? foc-ht sid))
                     (sh?  (hash-key? sh-ht sid))
                     (mht  (%section-matched-terms-ht fidx qterms qht)))
                (hash-for-each
                  (lambda (t _v) (hash-put! all-df-ht t (fx+ (hash-ref all-df-ht t 0) 1)))
                  mht)
                (unless foc?
                  (set! n-nonfoc (fx+ n-nonfoc 1))
                  (hash-for-each
                    (lambda (t _v) (hash-put! df-ht t (fx+ (hash-ref df-ht t 0) 1)))
                    mht))
                (vector-set! parsed i (vector sid raw fidx foc? sh? mht))
                (lp (cdr xs) (fx+ i 1)))))
          ;; Identify Shannon-selective query terms (`1 <= df(t) < M`, `I(t) > 0`).
          (let ((sel-ht (make-hash-table))
                (blk-qterms '()))
            (when (fx>= n-nonfoc 2)
              (hash-for-each
                (lambda (t df)
                  (when (and (fx>= df 1) (fx< df n-nonfoc))
                    (hash-put! sel-ht t #t)))
                df-ht))
            (when (fx>= n 2)
              (hash-for-each
                (lambda (t df)
                  (when (and (fx>= df 1) (fx< df n))
                    (set! blk-qterms (cons t blk-qterms))))
                all-df-ht))
            (let* ((eff-blk-qterms (if (pair? blk-qterms) blk-qterms qterms))
                   (use-sel? (fx> (hash-length sel-ht) 0))
                   (tot-raw-b (let lp ((i 0) (s 0))
                                (if (fx>= i n) s
                                  (lp (fx+ i 1)
                                      (fx+ s (org-folded-section-index-raw-bytes
                                               (:- (vector-ref (:- (vector-ref parsed i) :vector) 2)
                                                   org-folded-section-index)))))))
                   ;; In `> 32K–64K` active cones inside a `1000M` corpus, never let a casual
                   ;; `"verbatim"` cue force-expand every unrelated paragraph into `L3` and
                   ;; crowd out query-matched drill-down drawers (`HF-1b` budget safety!).
                   (eff-force? (and force-all?
                                    (or (not enable-folding?)
                                        (fx<= max-cut-phys-toks 0)
                                        (fx<= (%est-toks-from-bytes tot-raw-b) max-cut-phys-toks)))))
              ;; Pass A1: evaluate per-section `L1` spine + `L2`/`L3` projection.
              (do ((i 0 (fx+ i 1))) ((fx>= i n))
                (let* ((pv   (:- (vector-ref parsed i) :vector))
                       (sid  (:- (vector-ref pv 0) :string))
                       (raw  (:- (vector-ref pv 1) :string))
                       (fidx (:- (vector-ref pv 2) org-folded-section-index))
                       (foc? (:- (vector-ref pv 3) :boolean))
                       (sh?  (:- (vector-ref pv 4) :boolean))
                       (mht  (vector-ref pv 5))
                       (rb   (org-folded-section-index-raw-bytes fidx))
                       (qh   (if (or foc? (not use-sel?))
                               (hash-length mht)
                               (let ((c 0))
                                 (hash-for-each (lambda (t _v) (when (hash-key? sel-ht t) (set! c (fx+ c 1)))) mht)
                                 c)))
                       (st0  (hf-select-section-stratum #f sh? enable-folding? eff-force? foc? qh))
                       (l1tx (hf-extract-l1-structural-spine fidx))
                       (l1b  (%utf8-len l1tx)))
                  (let-values (((subm _ucnt auto? _pg)
                                (cond
                                  ((fx= st0 +hf-stratum-full-l3+)
                                   (values (sf-full-unfold-mask fidx) 0 #f #f))
                                  ((fx= st0 +hf-stratum-query-l2+)
                                   (sf-compute-unfold-mask fidx (if foc? qterms eff-blk-qterms) force-all?: #f))
                                  (else (values 0 0 #f #f)))))
                    (let* ((l2tx (cond
                                   ((fx= st0 +hf-stratum-full-l3+) raw)
                                   ((fx= st0 +hf-stratum-query-l2+)
                                    (hf-fold-l2-spine-paragraphs
                                      (sf-render-folded-section fidx subm)
                                      (if (and (not foc?) use-sel?) sel-ht qht)))
                                   (else l1tx)))
                           (initb (%utf8-len l2tx)))
                      (set! raw-cone-bytes (fx+ raw-cone-bytes rb))
                      (vector-set! raw-items i (vector sid sh? rb l1tx l2tx subm auto?))
                      (vector-set! descs i (vector foc? st0 (%est-toks-from-bytes l1b) (%est-toks-from-bytes initb) qh))))))))
          ;; Pass B: enforce physical GPU KV ceiling (`HF-1b`) deterministically!
          (let-values (((final-strata _gov-toks _demoted)
                        (if enable-folding?
                          (hf-plan-cut-strata-under-budget descs max-cut-phys-toks)
                          (values (let ((v (make-vector n +hf-stratum-full-l3+))) v) 0 0))))
            (let ((proj-ht  (make-hash-table))
                  (l1-rev   '())
                  (det-rev  '())
                  (flat-rev '())
                  (det-cnt  0)
                  (saved-b  0)
                  (auto-n   0)
                  (l1-n 0) (l2-n 0) (l3-n 0))
              (do ((i 0 (fx+ i 1))) ((fx>= i n))
                (let* ((it   (:- (vector-ref raw-items i) :vector))
                       (sid  (:- (vector-ref it 0) :string))
                       (sh?  (:- (vector-ref it 1) :boolean))
                       (rb   (:- (vector-ref it 2) :fixnum))
                       (l1tx (:- (vector-ref it 3) :string))
                       (l2tx (:- (vector-ref it 4) :string))
                       (subm (:- (vector-ref it 5) :fixnum))
                       (aut? (:- (vector-ref it 6) :boolean))
                       (st   (:- (vector-ref final-strata i) :fixnum))
                       (ptxt (cond
                               ((fx= st +hf-stratum-unmounted+) "")
                               ((fx= st +hf-stratum-spine-l1+) l1tx)
                               (else l2tx)))
                       (sm   (if (fx>= st +hf-stratum-query-l2+) subm 0))
                       (cmsk (hf-compose-fold-mask st sm))
                       (pb   (%utf8-len ptxt))
                       (dig  (epistemic-fnv1a-64-normalized ptxt))
                       ;; Invariant `L1`-spine prefix entry (`GK-1`)
                       (st-p (if (fx= st +hf-stratum-unmounted+) +hf-stratum-unmounted+ +hf-stratum-spine-l1+))
                       (pt-p (if (fx= st +hf-stratum-unmounted+) "" l1tx))
                       (mk-p (hf-compose-fold-mask st-p 0))
                       (dg-p (epistemic-fnv1a-64-normalized pt-p))
                       (dtxt0 (if (fx>= st +hf-stratum-query-l2+)
                                (hf-extract-detail-delta l1tx ptxt)
                                ""))
                       (dtxt  (if (and (fx> (string-length dtxt0) 0)
                                       (ect-detail-overlay-suppressible?
                                         sm (%text-query-term-hits dtxt0 qht)
                                         (%detail-delta-has-non-prop-content? dtxt0)))
                                ""
                                dtxt0)))
                  (cond
                    ((fx= st +hf-stratum-spine-l1+) (set! l1-n (fx+ l1-n 1)))
                    ((fx= st +hf-stratum-query-l2+) (set! l2-n (fx+ l2-n 1)))
                    ((fx= st +hf-stratum-full-l3+)  (set! l3-n (fx+ l3-n 1))))
                  (hash-put! proj-ht sid ptxt)
                  (set! saved-b (fx+ saved-b (fxmax 0 (fx- rb pb))))
                  (when (and aut? (fx>= st +hf-stratum-query-l2+))
                    (set! auto-n (fx+ auto-n 1)))
                  (set! flat-rev (cons (vector sid cmsk dig #f sh? ptxt) flat-rev))
                  (set! l1-rev   (cons (vector sid mk-p dg-p #f sh? pt-p) l1-rev))
                  (when (fx> (string-length dtxt) 0)
                    (set! det-cnt (fx+ det-cnt 1))
                    (set! det-rev
                      (cons (vector (gk-overlay-section-id sid) cmsk
                                    (epistemic-fnv1a-64-normalized dtxt) #f sh? dtxt)
                            det-rev)))))
              (let ((sec-data (if (gk-stratum-overlay-admissible? enable-folding? n det-cnt)
                                (append (reverse l1-rev) (reverse det-rev))
                                (reverse flat-rev))))
                (values sec-data proj-ht saved-b auto-n l1-n l2-n l3-n raw-cone-bytes)))))))))

(.def EpistemicHierarchicalKvFolder.
  feature-name:           'hierarchical-1000m-org-gql-kv-folder
  implementation-name:    'lossless-four-stratum-fold-progressive-unfold-and-phys-kv-governor
  zero-lossy-summary?:    #t
  extract-l1-spine:       hf-extract-l1-structural-spine
  extract-detail-delta:   hf-extract-detail-delta
  fold-l2-paragraphs:     hf-fold-l2-spine-paragraphs
  project-cut-sections:   hf-project-causal-cut-sections)
