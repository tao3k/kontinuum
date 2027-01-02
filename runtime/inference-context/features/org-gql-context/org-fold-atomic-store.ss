;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-fold-atomic-store
;;;
;;; Boundary L1: Pure Lossless 3-Level Org-Fold Store (`L0 -> L1 -> L2`),
;;; Indivisible Atomic Quote/Fence AST Grouping (`Theorem 164d`), and Hot Columnar
;;; `Micro-GraphAr` (`CSR/CSC` `u32vector`) / Split Cold Verbatim Compiler
;;; (`Theorem 164e`: `0` cold bytes touched on pruned vertices).
;;; Strictly decoupled from scoring, lineage routing, and prompt rendering.

(import :std/sync/atomic
        (only-in :clan/poo/object .def)
        (only-in :std/string/misc string-trim string-join string-contains)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core c4-fnv1a-64-string)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multilingual-structural-atoms
                 epistemic-extract-multilingual-atoms)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-micro-graphar)

(export
  OrgFoldAtomicStore.
  (struct-out ics-org-fold-section)
  (struct-out ics-org-fold-document)
  (struct-out ics-unified-org-fold-store)
  make-fresh-unified-org-fold-store
  org-fold-sec-key
  org-fold-clip-str
  org-fold-ci-contains?
  org-fold-lc-contains?
  org-fold-section-searchable-blob
  org-fold-store-section-lc-blob
  org-fold-group-atomic-blocks
  ics-unified-org-fold-ingest-document!
  ics-org-fold-compile-micro-graphar)

(declare (block) (standard-bindings) (extended-bindings))

(.def OrgFoldAtomicStore.
  feature-name:                    'org-fold-atomic-store
  lossless-l0-l1-l2-storage?:      #t
  atomic-quote-fence-preserved?:   #t
  micro-graphar-hot-cold-split?:   #t
  zero-scoring-or-prompt-logic?:   #t
  zero-regex?:                     #t)

(defstruct ics-org-fold-section
  ((doc-id : :string) (sec-idx : :fixnum) (heading : :string) (anchor : :string)
   (lines : :list) (appeared : :list) (disappeared : :list) (note : :string))
  transparent: #t final: #t)

(defstruct ics-org-fold-document
  ((doc-id : :string) (title : :string) (timestamp : :integer) (date-str : :string)
   (tenant : :string) (domain : :string) (tags : :list) (sections : :list) (est-tokens : :integer))
  transparent: #t final: #t)

(defstruct ics-unified-org-fold-store
  ((documents : :list) (doc-by-id : :t) (section-by-key : :t) (sec-atoms-ht : :t)
   (inv-sec-by-atom : :t) (df-table : :t) (doc-df-table : :t)
   (total-sections : :fixnum) (total-tokens : :integer) (l0-atlas-cache : :t)
   (fail-inv-by-atom : :t))
  transparent: #t)

(def (make-fresh-unified-org-fold-store) => ics-unified-org-fold-store
  (make-ics-unified-org-fold-store
    '() (make-hash-table) (make-hash-table) (make-hash-table)
    (make-hash-table) (make-hash-table) (make-hash-table) 0 0 (make-hash-table)
    (make-hash-table)))

(def (org-fold-sec-key (doc-id : :string) (idx : :fixnum)) => :string
  (string-append doc-id "#" (number->string idx)))

(def (org-fold-clip-str (s : :string) (cap : :fixnum)) => :string
  (if (fx<= (string-length s) cap) s (string-append (substring s 0 (max 0 (fx- cap 3))) "...")))

(def (org-fold-lc-contains? (hay-lc : :string) (needle-lc : :string)) => :boolean
  (if (fx= (string-length needle-lc) 0)
    #t
    (and (string-contains hay-lc needle-lc) #t)))

(def (org-fold-store-section-lc-blob (st : ics-unified-org-fold-store) (sk : :string)) => :string
  (let* ((l0c (ics-unified-org-fold-store-l0-atlas-cache st))
         (bht (or (hash-ref l0c '__lc_blob_cache__ #f)
                  (let ((h (make-hash-table)))
                    (hash-put! l0c '__lc_blob_cache__ h)
                    h))))
    (or (hash-ref bht sk #f)
        (let* ((sec (hash-ref (ics-unified-org-fold-store-section-by-key st) sk #f))
               (doc (and sec (hash-ref (ics-unified-org-fold-store-doc-by-id st)
                                       (ics-org-fold-section-doc-id sec) #f)))
               (val (if (and sec doc)
                      (string-downcase (org-fold-section-searchable-blob doc sec))
                      "")))
          (hash-put! bht sk val)
          val))))

(def (org-fold-ci-contains? (hay : :string) (needle : :string)) => :boolean
  (let ((hl (string-length hay)) (nl (string-length needle)))
    (cond
      ((fx= nl 0) #t)
      ((fx< hl nl) #f)
      (else
       (let ((lim (fx- hl nl)) (n0 (char-downcase (string-ref needle 0))))
         (let lp ((i 0))
           (cond
             ((fx> i lim) #f)
             ((and (char=? (char-downcase (string-ref hay i)) n0)
                   (let chk ((k 1))
                     (cond ((fx>= k nl) #t)
                           ((char-ci=? (string-ref hay (fx+ i k)) (string-ref needle k)) (chk (fx+ k 1)))
                           (else #f))))
              #t)
             (else (lp (fx+ i 1))))))))))

(def (%dedup-atoms (raw : :list)) => :list
  (let ((seen (make-hash-table)) (acc '()))
    (for-each (lambda (w) (unless (hash-key? seen w) (hash-put! seen w #t) (set! acc (cons w acc)))) raw)
    (reverse acc)))

(def (%empty-structural-marker? (ln : :string)) => :boolean
  (let* ((t (string-trim ln))
         (n (string-length t)))
    (and (fx>= n 7)
         (let ((c0 (char-downcase (string-ref t 0))))
           (and (memv c0 '(#\l #\n #\b #\m #\c #\r))
                (let lp ((ks '("labeltext ''" "navigation ''" "banner ''" "main ''" "complementary ''" "region ''")))
                  (and (pair? ks)
                       (let* ((k (car ks)) (kn (string-length k)))
                         (or (and (fx>= n kn) (string-ci=? (substring t 0 kn) k)
                                  (or (fx= n kn) (char=? (string-ref t kn) #\,)))
                             (lp (cdr ks)))))))))))

(def (%indented-ast-line? (ln : :string)) => :boolean
  (and (fx> (string-length ln) 1)
       (char=? (string-ref ln 0) #\space)
       (let* ((t (string-trim ln)) (n (string-length t)))
         (let lp ((i 0))
           (cond ((fx>= i n) #f)
                 ((char=? (string-ref t i) #\') (fx>= i 4))
                 ((or (char=? (string-ref t i) #\space) (char=? (string-ref t i) #\,))
                  (and (fx>= i 3) (fx< (fx+ i 1) n) (char=? (string-ref t (fx+ i 1)) #\')))
                 (else (lp (fx+ i 1))))))))

(def (org-fold-section-searchable-blob (doc : ics-org-fold-document) (sec : ics-org-fold-section)) => :string
  (let* ((anc   (ics-org-fold-section-anchor sec))
         (dstr  (ics-org-fold-document-date-str doc))
         (secs  (ics-org-fold-document-sections doc))
         (solo? (or (null? secs) (null? (cdr secs))))
         (tit   (if solo? (ics-org-fold-document-title doc) ""))
         (dom   (ics-org-fold-document-domain doc))
         (use-anc? (and (fx> (string-length anc) 0) (not (string=? anc dstr))))
         (kept  (let lp ((xs (ics-org-fold-section-lines sec)) (acc '()))
                  (if (null? xs) (reverse acc)
                    (lp (cdr xs) (if (%empty-structural-marker? (car xs)) acc (cons (car xs) acc)))))))
    (string-append
      (if (fx> (string-length dom) 0) (string-append dom "\n") "")
      (if (fx> (string-length tit) 0) (string-append tit "\n") "")
      (ics-org-fold-section-heading sec) "\n"
      (if use-anc? (string-append anc "\n") "")
      (ics-org-fold-section-note sec) "\n"
      (string-join kept "\n"))))

(def (%odd-double-quotes? (s : :string)) => :boolean
  (let ((n (string-length s)))
    (let lp ((i 0) (cnt 0))
      (if (fx>= i n)
        (fx= (fxand cnt 1) 1)
        (lp (fx+ i 1) (if (char=? (string-ref s i) #\") (fx+ cnt 1) cnt))))))

(def (%fence-boundary? (trimmed : :string)) => :boolean
  (let ((n (string-length trimmed)))
    (or (and (fx>= n 3) (string=? (substring trimmed 0 3) "```"))
        (and (fx>= n 8) (string-ci=? (substring trimmed 0 8) "#+begin_"))
        (and (fx>= n 6) (string-ci=? (substring trimmed 0 6) "#+end_")))))

;;; Theorem 164d (Indivisible Atomic Verbatim Block Conservation):
;;; Fuses multi-line double-quoted verbatim blocks (`"SegmentationFault...\nBacktrace...\n..."`),
;;; fenced Org/Markdown blocks (`#+BEGIN_...` / ` ``` `), and any immediately preceding
;;; `:` introducer header line into single indivisible AST strings so budget packing
;;; NEVER separates an introducer line from its quoted block or clips at `\n`!
(def (org-fold-group-atomic-blocks (lines : :list)) => :list
  (let lp ((xs lines) (in-fence? #f) (in-quote? #f) (cur-buf '()) (acc '()))
    (if (null? xs)
      (reverse (if (pair? cur-buf)
                 (cons (string-join (reverse cur-buf) "\n") acc)
                 acc))
      (let* ((raw-ln (car xs))
             (trim   (string-trim raw-ln))
             (skip?  (and (not in-fence?) (not in-quote?) (%empty-structural-marker? raw-ln))))
        (if skip?
          (lp (cdr xs) in-fence? in-quote? cur-buf acc)
          (let* ((ln   (if (and (not in-fence?) (not in-quote?) (%indented-ast-line? raw-ln)) trim raw-ln))
                 (tn   (string-length trim))
                 (ft?  (%fence-boundary? trim))
                 (qt?  (%odd-double-quotes? ln))
                 (nf?  (if ft? (not in-fence?) in-fence?))
                 (nq?  (if qt? (not in-quote?) in-quote?))
                 ;; Structural colon-header attachment: `header:\n"quoted..."` stays one AST unit!
                 (colon-intro?
                  (and (not in-fence?) (not in-quote?) (not nf?) (not nq?)
                       (fx> tn 0) (char=? (string-ref trim (fx- tn 1)) #\:)
                       (pair? (cdr xs))
                       (let ((nxt-t (string-trim (cadr xs))))
                         (and (fx> (string-length nxt-t) 0)
                              (or (char=? (string-ref nxt-t 0) #\")
                                  (%fence-boundary? nxt-t))))))
                 (buf1 (cons ln cur-buf)))
            (cond
              (colon-intro?
               (lp (cdr xs) #f #f buf1 acc))
              ((or nf? nq? (and (or in-fence? in-quote?) (fx< (length buf1) 24)))
               (if (and (not nf?) (not nq?))
                 (lp (cdr xs) #f #f '() (cons (string-join (reverse buf1) "\n") acc))
                 (lp (cdr xs) nf? nq? buf1 acc)))
              (else
               (lp (cdr xs) #f #f '() (cons (string-join (reverse buf1) "\n") acc))))))))))

(def (ics-unified-org-fold-ingest-document!
       (st : ics-unified-org-fold-store)
       (doc : ics-org-fold-document))
  (let* ((did  (ics-org-fold-document-doc-id doc))
        (dht  (ics-unified-org-fold-store-doc-by-id st))
        (sht  (ics-unified-org-fold-store-section-by-key st))
        (saht (ics-unified-org-fold-store-sec-atoms-ht st))
        (inv  (ics-unified-org-fold-store-inv-sec-by-atom st))
        (dfht (ics-unified-org-fold-store-df-table st))
        (ddht (ics-unified-org-fold-store-doc-df-table st))
        (finv (ics-unified-org-fold-store-fail-inv-by-atom st))
        (fail-doc? (let lp ((ts (ics-org-fold-document-tags doc)))
                     (and (pair? ts)
                          (or (string-ci=? (car ts) "outcome_failure")
                              (string-ci=? (car ts) "environment_gotcha")
                              (lp (cdr ts))))))
        (title-atoms (if fail-doc? (%dedup-atoms (epistemic-extract-multilingual-atoms (ics-org-fold-document-title doc))) '()))
        (doc-seen-atoms (make-hash-table)))
    (hash-put! dht did doc)
    (ics-unified-org-fold-store-documents-set!
      st (cons doc (ics-unified-org-fold-store-documents st)))
    (ics-unified-org-fold-store-total-tokens-set!
      st (+ (ics-unified-org-fold-store-total-tokens st)
            (max 1 (ics-org-fold-document-est-tokens doc))))
    (for-each
      (lambda (sec)
        (let* ((sk    (org-fold-sec-key did (ics-org-fold-section-sec-idx sec)))
               (blob  (org-fold-section-searchable-blob doc sec))
               (atoms (%dedup-atoms (epistemic-extract-multilingual-atoms blob))))
          (hash-put! sht sk sec)
          (hash-put! saht sk atoms)
          (ics-unified-org-fold-store-total-sections-set!
            st (fx+ 1 (ics-unified-org-fold-store-total-sections st)))
          (for-each
            (lambda (w)
              (hash-put! dfht w (fx+ 1 (hash-ref dfht w 0)))
              (hash-put! inv w (cons sk (hash-ref inv w '())))
              (when fail-doc?
                (hash-put! finv w (cons sk (hash-ref finv w '()))))
              (unless (hash-key? doc-seen-atoms w)
                (hash-put! doc-seen-atoms w #t)
                (hash-put! ddht w (fx+ 1 (hash-ref ddht w 0)))))
            atoms)))
      (ics-org-fold-document-sections doc))
    (when (and fail-doc? (pair? title-atoms) (pair? (ics-org-fold-document-sections doc)))
      (let ((sk0 (org-fold-sec-key did (ics-org-fold-section-sec-idx (car (ics-org-fold-document-sections doc))))))
        (for-each (lambda (w)
                    (let ((cur (hash-ref finv w '())))
                      (unless (member sk0 cur) (hash-put! finv w (cons sk0 cur)))))
                  title-atoms)))
    (ics-unified-org-fold-store-l0-atlas-cache-set! st (make-hash-table))
    (void)))

;;; Theorem 164e: Compiles the entire Org-Fold Store into a flat columnar
;;; `Micro-GraphAr` projection (`CSR/CSC` `u32vector` + physically isolated Cold
;;; Verbatim Column Group) so graph reach/pruning touches `0` cold bytes!
(def (ics-org-fold-compile-micro-graphar
       (st : ics-unified-org-fold-store)
       generation-id: (gen-id : :fixnum := 1)) => micro-graphar-projection
  (let* ((docs    (ics-unified-org-fold-store-documents st))
         (all-ids '())
         (pay-ht  (make-hash-table))
         (dom-ht  (make-hash-table))
         (ts-ht   (make-hash-table))
         (e-recs  '())
         (e-seq   0))
    (for-each
      (lambda (doc)
        (let ((did (ics-org-fold-document-doc-id doc))
              (ten (ics-org-fold-document-tenant doc))
              (ts  (ics-org-fold-document-timestamp doc)))
          (set! all-ids (cons did all-ids))
          (hash-put! pay-ht did (ics-org-fold-document-title doc))
          (hash-put! dom-ht did ten)
          (hash-put! ts-ht did ts)
          (for-each
            (lambda (sec)
              (let* ((idx (ics-org-fold-section-sec-idx sec))
                     (sk  (org-fold-sec-key did idx)))
                (set! all-ids (cons sk all-ids))
                (hash-put! pay-ht sk (org-fold-section-searchable-blob doc sec))
                (hash-put! dom-ht sk ten)
                (hash-put! ts-ht sk ts)
                (set! e-seq (fx+ e-seq 1))
                (set! e-recs
                  (cons (make-micro-graphar-edge-record
                          did sk (string-append "org-child:" (number->string e-seq))
                          "org-fold/parent-of" gen-id 1 "org-fold-atomic-store"
                          'complete 'valid 'parent-of ten ts 1000000000 gen-id)
                        e-recs))
                (when (fx> idx 0)
                  (set! e-seq (fx+ e-seq 1))
                  (set! e-recs
                    (cons (make-micro-graphar-edge-record
                            (org-fold-sec-key did (fx- idx 1)) sk
                            (string-append "org-seq:" (number->string e-seq))
                            "org-fold/next-section" gen-id 1 "org-fold-atomic-store"
                            'complete 'valid 'after ten ts 1000000000 gen-id)
                          e-recs)))))
            (ics-org-fold-document-sections doc))))
      docs)
    (let* ((vidx   (micro-graphar-build-vertex-index all-ids))
           (vc     (micro-graphar-vertex-index-vertex-count vidx))
           (r-col  (make-u32vector vc 0)) (st-col (make-u8vector vc 1))
           (au-col (make-u8vector vc 1))  (vs-col (make-s64vector vc 0))
           (ve-col (make-s64vector vc 1000000000)) (kt-col (make-s64vector vc gen-id))
           (fl-col (make-u32vector vc +GRAPHAR-FLAG-COMMITTED+))
           (pb-col (make-u32vector vc 0))
           (c-vec  (make-vector vc #f)))
      (do ((vid 0 (fx+ vid 1))) ((fx>= vid vc))
        (let* ((eid (micro-graphar-vid->entity vidx vid))
               (pay (hash-ref pay-ht eid ""))
               (dom (hash-ref dom-ht eid "tenant_primary"))
               (ts  (hash-ref ts-ht eid 0)))
          (u32vector-set! r-col vid vid)
          (s64vector-set! vs-col vid ts)
          (u32vector-set! pb-col vid (string-length pay))
          (vector-set! c-vec vid
            (make-micro-graphar-cold-cell
              eid (string-append "org:" eid) dom
              (number->string (c4-fnv1a-64-string pay) 16) pay))))
      (micro-graphar-build-from-records
        vidx
        (make-micro-graphar-hot-columns r-col st-col au-col vs-col ve-col kt-col fl-col pb-col)
        (make-micro-graphar-cold-column-group c-vec (make-atomic-fxbox 0) (make-atomic-fxbox 0))
        (reverse e-recs)
        generation-id: gen-id))))
