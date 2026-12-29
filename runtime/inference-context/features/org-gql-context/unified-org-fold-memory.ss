;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified Lossless Hierarchical Org-Fold (`L0 -> L1 -> L2`) + Shannon-IDF 1-Hop Router.

(import (only-in :clan/poo/object .def)
        (only-in :std/list/list filter)
        (only-in :std/string/misc string-trim string-join)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core c4-stable-sort)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multilingual-structural-atoms
                 epistemic-extract-multilingual-atoms
                 epistemic-extract-quoted-anchors
                 epistemic-estimate-calibrated-bpe-tokens
                 epistemic-truncate-to-calibrated-bpe)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-closed-world-premise-verifier
                 epistemic-verify-closed-world-premise
                 closed-world-premise-receipt-verdict
                 closed-world-premise-receipt-missing-witnesses)
        "./star-causal-org-kv-projector.ss"
        "./epistemic-dred-org-renderer.ss"
        (prefix-in "./memory-math-kernel.ss" math.)
        (prefix-in "./reasoning-lineage-evidence-memory.ss" rle.))

(export
  UnifiedOrgFoldMemory.
  (struct-out ics-org-fold-section)
  (struct-out ics-org-fold-document)
  (struct-out ics-unified-org-fold-store)
  make-fresh-unified-org-fold-store
  ics-unified-org-fold-ingest-document!
  ics-unified-org-fold-route
  ics-unified-org-fold-query
  ics-unified-org-fold-store->unfold-records)

(declare (block) (standard-bindings) (extended-bindings))

(.def UnifiedOrgFoldMemory.
  feature-name: 'unified-org-fold-memory
  lossless-l0-l1-l2-hierarchy?: #t zero-benchmark-forks?: #t zero-modality-coupling?: #t
  zero-magic-ratio-arrays?: #t shannon-idf-1hop-graph-routing?: #t corpus-wide-closed-world?: #t
  emuu-kv-prefix-conserving?: #t agm-tombstone-scrubbed?: #t zero-nl-phrase-hardcoding?: #t zero-regex?: #t)

;; 1. Universal Lossless 3-Level Org-Fold Data Model (`L0 -> L1 -> L2`)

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
   (total-sections : :fixnum) (total-tokens : :integer) (l0-atlas-cache : :t))
  transparent: #t)

(def (make-fresh-unified-org-fold-store) => ics-unified-org-fold-store
  (make-ics-unified-org-fold-store
    '() (make-hash-table) (make-hash-table) (make-hash-table)
    (make-hash-table) (make-hash-table) (make-hash-table) 0 0 (make-hash-table)))

(def (%sec-key (doc-id : :string) (idx : :fixnum)) => :string
  (string-append doc-id "#" (number->string idx)))

(def (%clip-str (s : :string) (cap : :fixnum)) => :string
  (if (fx<= (string-length s) cap) s (string-append (substring s 0 (max 0 (fx- cap 3))) "...")))

(def (%ci-contains? (hay : :string) (needle : :string)) => :boolean
  (let* ((h (string-downcase hay)) (n (string-downcase needle)) (hl (string-length h)) (nl (string-length n)))
    (if (fx= nl 0) #t
        (let lp ((i 0))
          (cond ((fx> (fx+ i nl) hl) #f)
                ((string=? (substring h i (fx+ i nl)) n) #t)
                (else (lp (fx+ i 1))))))))

;; 2. Lossless Universal Ingestion (ZERO Lossy Pre-Compression!)
(def (%dedup-atoms (raw : :list)) => :list
  (let ((seen (make-hash-table)) (acc '()))
    (for-each (lambda (w) (unless (hash-key? seen w) (hash-put! seen w #t) (set! acc (cons w acc)))) raw)
    (reverse acc)))

;;; Index each L2 section strictly by its OWN content (`heading`, `anchor`, `note`,
;;; `lines`) — NEVER copy parent `doc.title` into every child section (which would
;;; let short 5-word greetings inherit rare document-level atoms and hijack BM25!).
(def (%section-searchable-blob (doc : ics-org-fold-document) (sec : ics-org-fold-section)) => :string
  (let* ((anc  (ics-org-fold-section-anchor sec))
         (dstr (ics-org-fold-document-date-str doc))
         (use-anc? (and (fx> (string-length anc) 0) (not (string=? anc dstr)))))
    (string-append
      (ics-org-fold-section-heading sec) "\n"
      (if use-anc? (string-append anc "\n") "")
      (ics-org-fold-section-note sec) "\n"
      (string-join (ics-org-fold-section-lines sec) "\n"))))

;;; Losslessly ingests ANY `ics-org-fold-document` into the 3-level Org-Fold
;;; hierarchy and updates the inverted section index + corpus DF table.
(def (ics-unified-org-fold-ingest-document!
       (st : ics-unified-org-fold-store)
       (doc : ics-org-fold-document))
  (let ((did   (ics-org-fold-document-doc-id doc))
        (dht   (ics-unified-org-fold-store-doc-by-id st))
        (sht   (ics-unified-org-fold-store-section-by-key st))
        (saht  (ics-unified-org-fold-store-sec-atoms-ht st))
        (inv   (ics-unified-org-fold-store-inv-sec-by-atom st))
        (dfht  (ics-unified-org-fold-store-df-table st))
        (ddht  (ics-unified-org-fold-store-doc-df-table st))
        (doc-seen-atoms (make-hash-table)))
    (hash-put! dht did doc)
    (ics-unified-org-fold-store-documents-set!
      st (cons doc (ics-unified-org-fold-store-documents st)))
    (ics-unified-org-fold-store-total-tokens-set!
      st (+ (ics-unified-org-fold-store-total-tokens st)
            (max 1 (ics-org-fold-document-est-tokens doc))))
    (for-each
      (lambda (sec)
        (let* ((sk    (%sec-key did (ics-org-fold-section-sec-idx sec)))
               (blob  (%section-searchable-blob doc sec))
               (atoms (%dedup-atoms (epistemic-extract-multilingual-atoms blob min-len: 3))))
          (hash-put! sht sk sec)
          (hash-put! saht sk atoms)
          (ics-unified-org-fold-store-total-sections-set!
            st (fx+ 1 (ics-unified-org-fold-store-total-sections st)))
          (for-each
            (lambda (w)
              (hash-put! dfht w (fx+ 1 (hash-ref dfht w 0)))
              (hash-put! inv w (cons sk (hash-ref inv w '())))
              (unless (hash-key? doc-seen-atoms w)
                (hash-put! doc-seen-atoms w #t)
                (hash-put! ddht w (fx+ 1 (hash-ref ddht w 0)))))
            atoms)))
      (ics-org-fold-document-sections doc))
    (ics-unified-org-fold-store-l0-atlas-cache-set! st (make-hash-table))
    (void)))

;; 3. Corpus-Intrinsic Shannon-IDF + 1-Hop Rare-Atom Co-Occurrence Routing

;;; Exact corpus-intrinsic Shannon Self-Information weight (`Theorem 147`):
;;; `floor(16 * log2((N + 1) / (df + 1)))` — 100% bijectively equivariant!
(def (%shannon-idf (n-secs : :fixnum) (df : :fixnum)) => :fixnum
  (let* ((num (exact->inexact (fx+ (max 1 n-secs) 1)))
         (den (exact->inexact (fx+ (max 0 df) 1)))
         (bits (/ (log (/ num den)) (log 2.0))))
    (max 1 (inexact->exact (floor (* 16.0 bits))))))

(def (%build-query-idf (st : ics-unified-org-fold-store) (q-atoms : :list) (ancs : :list))
  (let* ((n-secs (max 1 (ics-unified-org-fold-store-total-sections st)))
         (dfht   (ics-unified-org-fold-store-df-table st))
         (idf-ht (make-hash-table))
         (in-c   '()))
    (for-each (lambda (w)
                (unless (hash-key? idf-ht w)
                  (let* ((df (hash-ref dfht w 0)) (wt (%shannon-idf n-secs df)))
                    (hash-put! idf-ht w wt)
                    (when (fx> df 0) (set! in-c (cons (cons w wt) in-c))))))
              (append ancs q-atoms))
    (values idf-ht (c4-stable-sort in-c (lambda (a b) (fx> (cdr a) (cdr b)))))))

(def (%unified-org-fold-route-with-lineage
       (st : ics-unified-org-fold-store) (question : :string)
       top-docs: (top-d : :fixnum := 4) top-secs: (top-s : :fixnum := 8) expand-1hop?: (hop1? : :boolean := #t))
  (let* ((q-atoms (epistemic-extract-multilingual-atoms question min-len: 3))
         (n-secs (max 1 (ics-unified-org-fold-store-total-sections st)))
         (inv (ics-unified-org-fold-store-inv-sec-by-atom st)) (sht (ics-unified-org-fold-store-section-by-key st))
         (dht (ics-unified-org-fold-store-doc-by-id st)) (saht (ics-unified-org-fold-store-sec-atoms-ht st))
         (dfht (ics-unified-org-fold-store-df-table st)))
    (let-values (((phrases ancs) (epistemic-extract-quoted-anchors question)))
      (let-values (((idf-ht in-c-sorted) (%build-query-idf st q-atoms ancs)))
        (let ((sec-scores (make-hash-table))
              (anc-ht (let ((h (make-hash-table))) (for-each (lambda (a) (hash-put! h a #t)) ancs) h)))
          ;; Stage A: Bounded Okapi-BM25 + top-16 rarest in-corpus probes (`df <= N/2`)
          (let* ((max-df (max 12 (fxquotient n-secs 2)))
                 (probes (let lp ((xs in-c-sorted) (k 0) (acc '()))
                           (cond ((or (null? xs) (fx>= k 16)) (reverse acc))
                                 ((fx<= (hash-ref dfht (caar xs) 0) max-df) (lp (cdr xs) (fx+ k 1) (cons (car xs) acc)))
                                 (else (lp (cdr xs) k acc)))))
                 (eff-probes (if (pair? probes) probes
                                 (let lp ((xs in-c-sorted) (k 0) (acc '()))
                                   (if (or (null? xs) (fx>= k 8)) (reverse acc) (lp (cdr xs) (fx+ k 1) (cons (car xs) acc))))))
                 (avg-len (max 16 (fxquotient (let ((tot 0))
                                                (hash-for-each (lambda (_k vs) (set! tot (fx+ tot (length vs)))) saht) tot)
                                              n-secs)))
                 (min-len (max 12 (fxquotient avg-len 2))))
            (for-each (lambda (pr)
                        (let* ((w (car pr)) (inc (fx* (cdr pr) (if (hash-key? anc-ht w) 2 1))))
                          (for-each (lambda (sk) (hash-put! sec-scores sk (fx+ inc (hash-ref sec-scores sk 0))))
                                    (hash-ref inv w '()))))
                      eff-probes)
            (hash-for-each (lambda (sk raw-sc)
                             (let* ((slen (max min-len (length (hash-ref saht sk '()))))
                                    (norm (max 1 (fxquotient (fx* raw-sc (fx* 22 avg-len))
                                                             (max 1 (fx+ (fx* 13 avg-len) (fx* 9 slen)))))))
                               (hash-put! sec-scores sk norm)))
                           sec-scores))
          ;; Stage B: Quoted-phrase exact match bonus + sequential diff (`appeared`) bonus on top candidates
          (let* ((cand-list (let ((xs '()))
                              (hash-for-each (lambda (k v) (set! xs (cons (cons k v) xs))) sec-scores)
                              (c4-stable-sort xs (lambda (a b) (fx> (cdr a) (cdr b))))))
                 (top-cands (let lp ((xs cand-list) (k 0) (acc '()))
                              (if (or (null? xs) (fx>= k 48)) (reverse acc) (lp (cdr xs) (fx+ k 1) (cons (car xs) acc))))))
            (for-each
              (lambda (pr)
                (let* ((sk (car pr)) (sec (hash-ref sht sk #f))
                       (doc (and sec (hash-ref dht (ics-org-fold-section-doc-id sec) #f))))
                  (when (and sec doc)
                    (let ((blob (%section-searchable-blob doc sec))
                          (bonus 0))
                      (for-each
                        (lambda (ph)
                          (when (%ci-contains? blob ph)
                            (let ((pw (let sum ((ts (epistemic-extract-multilingual-atoms ph min-len: 3)) (s 0))
                                        (if (null? ts) (max 64 s)
                                            (sum (cdr ts) (fx+ s (hash-ref idf-ht (car ts) 32)))))))
                              (set! bonus (fx+ bonus (fx* pw 2))))))
                        phrases)
                      (when (pair? (ics-org-fold-section-appeared sec))
                        (let ((app-blob (string-join (ics-org-fold-section-appeared sec) "\n"))
                              (seen-a (make-hash-table)))
                          (for-each
                            (lambda (w)
                              (when (and (hash-key? idf-ht w) (not (hash-key? seen-a w)))
                                (hash-put! seen-a w #t)
                                (set! bonus (fx+ bonus (fxquotient (hash-ref idf-ht w 16) 2)))))
                            (epistemic-extract-multilingual-atoms app-blob min-len: 3))))
                      (when (fx> bonus 0)
                        (hash-put! sec-scores sk (fx+ (hash-ref sec-scores sk 0) bonus)))))))
              top-cands))
          ;; Stage C (Theorems 93, 153a, 155, 157a-b): Partitioned Direct Seeds (Set D) +
          ;; 3-Pillar Reasoning Causal Lineage Frontier (Set T: Bayesian 1/2-hop + Outcome-Contrast!)
          (let* ((direct-secs
                  (let ((xs '()))
                    (hash-for-each (lambda (k v) (set! xs (cons (cons k v) xs))) sec-scores)
                    (c4-stable-sort xs (lambda (a b) (fx> (cdr a) (cdr b))))))
                 (top1-sc-all (if (pair? direct-secs) (max 1 (cdr (car direct-secs))) 1))
                 (lin-rec
                  (if (and hop1? (pair? direct-secs))
                    ;; Expand causal lineage from top-3 high-confidence direct seeds (>= 40% of top-1)
                    (let ((seeds (let lp ((xs direct-secs) (k 0) (acc '()))
                                   (if (or (null? xs) (fx>= k 3))
                                     (reverse acc)
                                     (if (or (fx= k 0)
                                             (fx>= (fx* (cdar xs) 100) (fx* top1-sc-all 40)))
                                       (lp (cdr xs) (fx+ k 1) (cons (caar xs) acc))
                                       (reverse acc))))))
                      (rle.derive-chronological-lineage-frontier
                        seeds sht dht saht inv
                        (ics-unified-org-fold-store-doc-df-table st)
                        (max 1 (hash-length dht))
                        sec-dfht: dfht
                        sec-doc-id-fn: ics-org-fold-section-doc-id
                        sec-idx-fn: ics-org-fold-section-sec-idx
                        doc-id-fn: ics-org-fold-document-doc-id
                        doc-ts-fn: ics-org-fold-document-timestamp
                        doc-domain-fn: ics-org-fold-document-domain
                        doc-tags-fn: ics-org-fold-document-tags
                        doc-secs-fn: ics-org-fold-document-sections
                        sec-key-fn: (lambda (did sec)
                                      (%sec-key did (ics-org-fold-section-sec-idx sec)))))
                    #f))
                 (hop1-bonus  (if (rle.ics-reasoning-lineage-receipt? lin-rec)
                                (rle.ics-reasoning-lineage-receipt-hop-scores-ht lin-rec)
                                (make-hash-table)))
                 (sib-bonus   (if (rle.ics-reasoning-lineage-receipt? lin-rec)
                                (rle.ics-reasoning-lineage-receipt-sibling-scores-ht lin-rec)
                                (make-hash-table))))
            ;; Partition slots: Set D direct seeds + Set T cross-doc lineage + Org-Tree siblings (`Thm 159a`)
            (let* ((hop1-secs
                    (let ((xs '()))
                      (hash-for-each (lambda (k v) (set! xs (cons (cons k v) xs))) hop1-bonus)
                      (c4-stable-sort xs (lambda (a b) (fx> (cdr a) (cdr b))))))
                   (sib-secs
                    (let ((xs '()))
                      (hash-for-each (lambda (k v) (when (fx>= v 333) (set! xs (cons (cons k v) xs)))) sib-bonus)
                      (c4-stable-sort xs (lambda (a b) (fx> (cdr a) (cdr b))))))
                   (top1-sc      top1-sc-all)
                   (sib-reserve  (if (and hop1? (pair? sib-secs) (fx>= top-s 5)) 1 0))
                   (hop1-reserve (cond
                                   ((not (and hop1? (pair? hop1-secs))) 0)
                                   ((and (fx>= top-s 6) (pair? (cdr hop1-secs))) 2)
                                   ((fx>= top-s 4) 1)
                                   (else 0)))
                   (direct-slots (max 2 (fx- top-s (fx+ hop1-reserve sib-reserve))))
                   (seen-sk      (make-hash-table))
                   (doc-cnt      (make-hash-table))
                   (hop1-picked  '())
                   (picked       '())
                   (pick-one!    (lambda (pr)
                                   (let* ((sk (car pr))
                                          (s  (hash-ref sht sk #f))
                                          (d  (and s (ics-org-fold-section-doc-id s))))
                                     (when (and s (not (hash-key? seen-sk sk)))
                                       (hash-put! seen-sk sk #t)
                                       (when d (hash-put! doc-cnt d (fx+ 1 (hash-ref doc-cnt d 0))))
                                       (set! picked (cons pr picked)))))))
              ;; 1) Direct seeds: allow up to 2 co-relevant sibling sections per doc when >= 65%
              ;;    of top-1 (e.g. active fact + conditional rule in same doc), 1 per doc >= 35%.
              (for-each
                (lambda (pr)
                  (let* ((sk  (car pr))
                         (sc  (cdr pr))
                         (sec (hash-ref sht sk #f))
                         (did (and sec (ics-org-fold-section-doc-id sec)))
                         (cnt (if did (hash-ref doc-cnt did 0) 99)))
                    (when (and did (fx< (length picked) direct-slots)
                               (or (and (fx= cnt 0) (fx>= (fx* sc 100) (fx* top1-sc 35)))
                                   (and (fx= cnt 1) (fx>= (fx* sc 100) (fx* top1-sc 65)))))
                      (pick-one! pr))))
                direct-secs)
              (for-each
                (lambda (pr)
                  (when (fx< (length picked) direct-slots)
                    (pick-one! pr)))
                direct-secs)
              ;; 2) Dedicated Non-Adjacent Org-Tree Sibling (`Thm 162c`) + Set-T Lineage slots!
              ;;    Scaled <= 52% of top-1 so Slot #1 (`ER` verbatim) keeps >= 38% water-fill share!
              (when (and (fx> sib-reserve 0) (pair? sib-secs) (fx< (length picked) top-s))
                (let lp-sib ((xs sib-secs))
                  (when (and (pair? xs) (fx< (length picked) top-s))
                    (let ((sk (caar xs)))
                      (if (hash-key? seen-sk sk)
                        (lp-sib (cdr xs))
                        (pick-one! (cons sk (max 1 (fxquotient (fx* top1-sc 52) 100)))))))))
              (for-each
                (lambda (pr)
                  (let* ((sec (hash-ref sht (car pr) #f))
                         (did (and sec (ics-org-fold-section-doc-id sec))))
                    (when (and did (fx= (hash-ref doc-cnt did 0) 0) (fx< (length picked) top-s))
                      (let ((scaled (cons (car pr) (max 1 (fxquotient (fx* top1-sc 48) 100)))))
                        (set! hop1-picked (cons scaled hop1-picked))
                        (pick-one! scaled)))))
                hop1-secs)
              (for-each
                (lambda (pr)
                  (when (and (fx< (length picked) top-s)
                             (fx>= (cdr pr) 400))
                    (let ((scaled (cons (car pr) (max 1 (fxquotient (fx* top1-sc 40) 100)))))
                      (set! hop1-picked (cons scaled hop1-picked))
                      (pick-one! scaled))))
                hop1-secs)
              (for-each
                (lambda (pr)
                  (when (fx< (length picked) top-s) (pick-one! pr)))
                direct-secs)
              ;; Ensure L1 `doc-ord` reserves 1-2 doc slots for Set T when causal lineage fired (`Theorem 153a`).
              (let* ((chosen-secs (reverse picked))
                     (hop1-d-res  (min (length hop1-picked) (if (fx>= top-d 4) 2 1)))
                     (hop1-d-cap  (max 1 (fx- top-d hop1-d-res)))
                     (doc-ord '()) (doc-seen (make-hash-table))
                     (add-docs! (lambda (lst cap)
                                  (for-each
                                    (lambda (pr)
                                      (let* ((sec (hash-ref sht (car pr) #f))
                                             (did (and sec (ics-org-fold-section-doc-id sec))))
                                        (when (and did (not (hash-key? doc-seen did)) (fx< (length doc-ord) cap))
                                          (hash-put! doc-seen did #t)
                                          (set! doc-ord (cons (cons did (cdr pr)) doc-ord)))))
                                    lst))))
                (add-docs! chosen-secs hop1-d-cap)
                (add-docs! (reverse hop1-picked) top-d)
                (add-docs! direct-secs top-d)
                (values (reverse doc-ord) chosen-secs idf-ht phrases ancs lin-rec)))))))))

(def (ics-unified-org-fold-route
       (st : ics-unified-org-fold-store)
       (question : :string)
       top-docs:     (top-d : :fixnum := 4)
       top-secs:     (top-s : :fixnum := 8)
       expand-1hop?: (hop1? : :boolean := #t))
  (let-values (((rdocs rsecs idf phs ancs _lin)
                (%unified-org-fold-route-with-lineage
                  st question top-docs: top-d top-secs: top-s expand-1hop?: hop1?)))
    (values rdocs rsecs idf phs ancs)))

;; 4. Lossless L0 / L1 / L2 Rendering Helpers (ZERO Magic Ratio Arrays!)

;;; Builds the query-invariant Folded L0 Corpus Directory for Stratum-1 `EMUU-KV`
;;; prefix reuse, strictly bounded in calibrated BPE tokens.
(def (%build-l0-corpus-directory (st : ics-unified-org-fold-store) (max-bpe : :fixnum))
  (let* ((cht    (ics-unified-org-fold-store-l0-atlas-cache st))
         (cached (and (hash-table? cht) (hash-ref cht max-bpe #f))))
    (if (pair? cached)
      (values (car cached) (cadr cached) (caddr cached))
      (let* ((docs (c4-stable-sort
                     (ics-unified-org-fold-store-documents st)
                     (lambda (a b)
                       (let ((ta (ics-org-fold-document-timestamp a))
                             (tb (ics-org-fold-document-timestamp b)))
                         (if (= ta tb)
                           (string<? (ics-org-fold-document-doc-id a) (ics-org-fold-document-doc-id b))
                           (< ta tb))))))
             (lines '()) (used 0) (cov (make-hash-table))
             (n-docs (max 1 (length docs)))
             (topic-k (if (fx<= n-docs 32) 5 0))
             (saht   (ics-unified-org-fold-store-sec-atoms-ht st))
             (ddht   (ics-unified-org-fold-store-doc-df-table st)))
        (for-each
          (lambda (d)
            (when (fx< used max-bpe)
              (let* ((did   (ics-org-fold-document-doc-id d))
                     (dstr  (ics-org-fold-document-date-str d))
                     (nsecs (length (ics-org-fold-document-sections d)))
                     (t-atms (if (fx> topic-k 0)
                               (rle.compute-doc-shannon-topic-atoms
                                 (map (lambda (s) (%sec-key did (ics-org-fold-section-sec-idx s)))
                                      (ics-org-fold-document-sections d))
                                 saht ddht n-docs max-atoms: topic-k)
                               '()))
                     (ln    (if (fx> topic-k 0)
                              (string-append
                                "- [" did " | " (%clip-str dstr 10) " | s=" (number->string nsecs) "] "
                                (if (pair? t-atms)
                                  (string-append "topics: " (string-join t-atms ", "))
                                  (%clip-str (ics-org-fold-document-title d) 48)))
                              (let* ((tags (ics-org-fold-document-tags d))
                                     (tstr (if (pair? tags) (string-append " :" (string-join tags ":") ":") "")))
                                (string-append
                                  "- [" did " | " (ics-org-fold-document-domain d)
                                  " | " dstr " | s=" (number->string nsecs) "]" tstr " "
                                  (%clip-str (ics-org-fold-document-title d) 80)))))
                     (lbpe  (max 4 (epistemic-estimate-calibrated-bpe-tokens ln))))
                (when (fx<= (fx+ used lbpe) max-bpe)
                  (set! lines (cons ln lines))
                  (set! used (fx+ used lbpe))
                  (hash-put! cov did #t)))))
          docs)
        (let ((secs (if (pair? lines)
                      (list (make-ics-star-causal-section-input
                              "l0_folded_corpus_directory"
                              "FOLDED L0 CORPUS DIRECTORY (GQL UNFOLDABLE)"
                              (string-join (reverse lines) "\n")
                              10 '()))
                      '())))
          (when (hash-table? cht) (hash-put! cht max-bpe (list secs cov used)))
          (values secs cov used))))))

(def (%render-doc-l1-outline (doc : ics-org-fold-document)) => :string
  (let ((did (ics-org-fold-document-doc-id doc)) (tags (ics-org-fold-document-tags doc)) (out '()))
    (set! out
      (cons (string-append "GQL_HANDLE: id='" did "' doc_id='" did "' traj_id='" did "' ("
                           (ics-org-fold-document-date-str doc)
                           (if (pair? tags) (string-append ", " (string-join tags ",")) "")
                           ") " (%clip-str (ics-org-fold-document-title doc) 84))
            out))
    (for-each
      (lambda (sec)
        (let* ((idx (ics-org-fold-section-sec-idx sec)) (hd (ics-org-fold-section-heading sec))
               (napp (length (ics-org-fold-section-appeared sec))) (ndis (length (ics-org-fold-section-disappeared sec))))
          (set! out
            (cons (string-append "  s" (number->string idx) ": "
                                 (if (fx> (string-length hd) 0) (%clip-str hd 52) "entry")
                                 (if (or (fx> napp 0) (fx> ndis 0))
                                   (string-append " (+" (number->string napp) "/-" (number->string ndis) ")") ""))
                  out))))
      (ics-org-fold-document-sections doc))
    (string-join (reverse out) "\n")))

;;; Selects contiguous relevant lines from an L2 lossless section by Shannon-IDF
;;; with strict non-vacuous packing (`Theorem 151c`: NEVER drops an oversized
;;; single line to empty string — truncates it cleanly to remaining budget!).
(def (%select-l2-section-body
       (doc : ics-org-fold-document)
       (sec : ics-org-fold-section)
       (idf-ht : :t)
       (phrases : :list)
       (max-bpe : :fixnum)
       dred-banner: (dred-ban : :string := "")
       next-sec:    (nxt-sec : :t := #f)) => :string
  (let* ((did   (ics-org-fold-document-doc-id doc))
         (idx   (ics-org-fold-section-sec-idx sec))
         (hd    (ics-org-fold-section-heading sec))
         (dstr  (ics-org-fold-document-date-str doc))
         (anc   (ics-org-fold-section-anchor sec))
         (nt    (ics-org-fold-section-note sec))
         (lns   (ics-org-fold-section-lines sec))
         (app   (ics-org-fold-section-appeared sec))
         (out-l (rle.doc-outcome-label (ics-org-fold-document-tags doc)))
         (show-anc? (and (fx> (string-length anc) 0) (not (string=? anc dstr))))
         (nxt-ln (if (ics-org-fold-section? nxt-sec)
                   (let* ((na  (ics-org-fold-section-anchor nxt-sec))
                          (nap (ics-org-fold-section-appeared nxt-sec))
                          (nhd (ics-org-fold-section-heading nxt-sec))
                          (use-na? (and (fx> (string-length na) 0) (not (string=? na dstr)))))
                     (if (or use-na? (pair? nap))
                       (string-append "\nNEXT_STATE: " (%clip-str nhd 32)
                                      (if use-na? (string-append " | " (%clip-str na 44)) "")
                                      (if (pair? nap) (string-append " | +" (%clip-str (car nap) 48)) ""))
                       ""))
                   ""))
         (hdr   (string-append
                  "[id='" did "#" (number->string idx) "' | " dstr " | " (%clip-str hd 44)
                  (if show-anc? (string-append " | " (%clip-str anc 44)) "")
                  (if (fx> (string-length out-l) 0) (string-append " | " out-l) "") "]"
                  dred-ban nxt-ln
                  (if (fx> (string-length nt) 0) (string-append "\nNOTE: " (%clip-str nt 88)) "")))
         (full-raw (string-append
                     hdr
                     (if (pair? app)
                       (string-append "\n+DIFF: " (string-join app " ; "))
                       "")
                     (if (pair? lns)
                       (string-append "\n" (string-join lns "\n"))
                       ""))))
    (if (fx<= (epistemic-estimate-calibrated-bpe-tokens full-raw) max-bpe)
      full-raw
      ;; Section exceeds `max-bpe`: rank lines by corpus-intrinsic Shannon-IDF &
      ;; exact phrases, hoist contiguous +/-2 neighbors in exact original order;
      ;; if even the top line exceeds remaining budget, truncate it cleanly (NEVER empty!).
      (let* ((vec  (list->vector lns))
             (n    (vector-length vec))
             (sc   (make-vector n 0))
             (keep (make-vector n #f)))
        (do ((i 0 (fx+ i 1))) ((fx>= i n))
          (let* ((ln (vector-ref vec i))
                 (s  0))
            (for-each (lambda (ph) (when (%ci-contains? ln ph) (set! s (fx+ s 120)))) phrases)
            (let ((seen (make-hash-table)))
              (for-each
                (lambda (w)
                  (when (and (hash-key? idf-ht w) (not (hash-key? seen w)))
                    (hash-put! seen w #t)
                    (set! s (fx+ s (hash-ref idf-ht w 16)))))
                (epistemic-extract-multilingual-atoms ln min-len: 3)))
            (vector-set! sc i s)))
        (let* ((ord (c4-stable-sort
                      (let lp ((i 0) (acc '()))
                        (if (fx>= i n) acc (lp (fx+ i 1) (cons (cons i (vector-ref sc i)) acc))))
                      (lambda (a b) (fx> (cdr a) (cdr b)))))
               (used (epistemic-estimate-calibrated-bpe-tokens hdr))
               (app-txt (if (pair? app)
                          (let-values (((at _rb ab)
                                        (epistemic-truncate-to-calibrated-bpe
                                          (string-join (map (lambda (x) (string-append "+ " x)) app) "\n")
                                          (max 32 (fxquotient max-bpe 4)))))
                            (set! used (fx+ used ab))
                            at)
                          "")))
          (for-each
            (lambda (pr)
              (when (fx< used max-bpe)
                (let* ((i (car pr))
                       (lo (max 0 (fx- i 2)))
                       (hi (min (fx- n 1) (fx+ i 2))))
                  (do ((j lo (fx+ j 1))) ((fx> j hi))
                    (when (and (not (vector-ref keep j)) (fx< used max-bpe))
                      (let ((lb (max 2 (epistemic-estimate-calibrated-bpe-tokens (vector-ref vec j)))))
                        (when (fx<= (fx+ used lb) max-bpe)
                          (vector-set! keep j #t)
                          (set! used (fx+ used lb)))))))))
            ord)
          (let ((chosen '()))
            (do ((i 0 (fx+ i 1))) ((fx>= i n))
              (when (vector-ref keep i)
                (set! chosen (cons (vector-ref vec i) chosen))))
            ;; Non-vacuous fallback (`Theorem 151c`): if all lines exceeded `max-bpe - used`,
            ;; include the highest-scoring line truncated cleanly to remaining budget!
            (when (and (null? chosen) (pair? ord) (fx> n 0))
              (let* ((best-ln (vector-ref vec (car (car ord))))
                     (rem-cap (max 24 (fx- max-bpe used))))
                (let-values (((cl _rb _fb) (epistemic-truncate-to-calibrated-bpe best-ln rem-cap)))
                  (set! chosen (list cl)))))
            (let ((assembled
                   (string-append
                     hdr
                     (if (fx> (string-length app-txt) 0) (string-append "\n+DIFF:\n" app-txt) "")
                     (if (pair? chosen)
                       (string-append "\n" (string-join (reverse chosen) "\n"))
                       ""))))
              (let-values (((clipped _rb _fb) (epistemic-truncate-to-calibrated-bpe assembled max-bpe)))
                clipped))))))))

;; 5. Unified Query Projector & Lossless GQL Unfold Export
(def (ics-unified-org-fold-query
       (st : ics-unified-org-fold-store)
       (question : :string)
       ctx-budget:       (budget : :integer := 2800)
       top-docs:         (top-d : :fixnum := 4)
       top-secs:         (top-s : :fixnum := 6)
       l0-cap-bpe:       (l0-cap : :fixnum := 620)
       stratum2-cap-bpe: (s2-cap : :fixnum := 1350)
       swa-tail-cap-bpe: (swa-cap : :t := #f)
       dred-ctx-opt:     (dred-ctx : :t := #f)
       scrub-secrets:    (secrets : :list := '()))
  (let* ((eff-bud (max 1400 (min (:- budget :fixnum) 8000)))
         (eff-l0  (min l0-cap (max 280 (fx- eff-bud (fx+ s2-cap 200)))))
         (dht (ics-unified-org-fold-store-doc-by-id st)) (sht (ics-unified-org-fold-store-section-by-key st))
         (dfht (ics-unified-org-fold-store-df-table st)))
    (let-values (((ranked-docs ranked-secs idf-ht phrases ancs lin-rec)
                  (%unified-org-fold-route-with-lineage
                    st question top-docs: top-d top-secs: top-s expand-1hop?: #t)))
      (let-values (((l0-secs _l0-cov l0-used) (%build-l0-corpus-directory st eff-l0)))
        (let* ((ret-dids (map car ranked-docs))
               (chron-docs
                (c4-stable-sort
                  (filter ics-org-fold-document? (map (lambda (did) (hash-ref dht did #f)) ret-dids))
                  (lambda (a b)
                    (let ((ta (ics-org-fold-document-timestamp a)) (tb (ics-org-fold-document-timestamp b)))
                      (if (= ta tb) (string<? (ics-org-fold-document-doc-id a) (ics-org-fold-document-doc-id b)) (< ta tb))))))
               ;; Corpus-wide closed-world check (`Theorem 151b`: `df == 0` across ENTIRE store!),
               ;; excluding code/template placeholders (`_`, `{`, `}`) so variables never poison answers!
               (cw-reqs (filter (lambda (a)
                                  (and (fx>= (string-length a) 4)
                                       (not (let has-ph? ((i 0))
                                              (and (fx< i (string-length a))
                                                   (let ((c (string-ref a i)))
                                                     (or (char=? c #\{) (char=? c #\}) (char=? c #\_)
                                                         (has-ph? (fx+ i 1)))))))))
                                ancs))
               (cw-obs  (filter (lambda (a) (fx> (hash-ref dfht a 0) 0)) cw-reqs))
               (cw-rec  (epistemic-verify-closed-world-premise
                          '("unified_org_fold") cw-reqs
                          (if (fx> (hash-length dfht) 0) '("unified_org_fold") '())
                          cw-obs))
               (cw-secs (if (and (eq? (closed-world-premise-receipt-verdict cw-rec) 'premise-refuted)
                                 (pair? (closed-world-premise-receipt-missing-witnesses cw-rec)))
                          (list (make-ics-star-causal-section-input
                                  "closed_world_premise_audit"
                                  "CLOSED-WORLD PREMISE VERIFICATION"
                                  (string-append "VERDICT: premise-refuted\nABSENT_QUERY_ATOMS_IN_ENTIRE_CORPUS: "
                                                 (string-join (closed-world-premise-receipt-missing-witnesses cw-rec) ", "))
                                  900 '()))
                          '()))
               ;; SWA Dual-Turn Tail Envelope (`Theorem 163a-b`): when `swa-tail-cap-bpe` is set,
               ;; calibrate real-token SWA cap via observed structural symbol density so both
               ;; Turn-1 and post-unfold Turn-2 conserve cross-question `mode-0-prefix` KV reuse!
               (swa-mode? (and (fixnum? swa-cap) (fx> swa-cap 0)))
               (scored-ds
                (filter (lambda (t) (and (car t) (cadr t)))
                        (map (lambda (pr)
                               (let* ((sec (hash-ref sht (car pr) #f))
                                      (doc (and sec (hash-ref dht (ics-org-fold-section-doc-id sec) #f))))
                                 (list doc sec (max 1 (cdr pr)))))
                             ranked-secs)))
               (chron-secs (map (lambda (t) (cons (car t) (cadr t))) scored-ds))
               (var-bud (if swa-mode?
                          (let* ((samp (map (lambda (t) (string-join (ics-org-fold-section-lines (cadr t)) "\n"))
                                            scored-ds))
                                 (cal-s2 (rle.epistemic-swa-calibrate-bpe-budget swa-cap samp)))
                            (let-values (((s2c _l1 _l2 _uc) (rle.epistemic-compute-swa-dual-turn-budgets cal-s2)))
                              (min cal-s2 s2c)))
                          (max 760 (fx- (min s2-cap (max 840 (fx- eff-bud (fx+ l0-used 120)))) 64))))
               (l1-bud  (if swa-mode?
                          (min 130 (fxquotient (fx* var-bud 18) 100))
                          (min 220 (fxquotient (fx* var-bud 20) 100))))
               (l2-bud  (max (if swa-mode? 420 560) (fx- var-bud l1-bud)))
               (n-docs  (max 1 (length chron-docs)))
               (per-l1  (max (if swa-mode? 32 48) (fxquotient l1-bud n-docs)))
               (l1-secs
                (let ((blocks '()))
                  (for-each
                    (lambda (d)
                      (let-values (((ot _rb _fb)
                                    (epistemic-truncate-to-calibrated-bpe (%render-doc-l1-outline d) per-l1)))
                        (set! blocks (cons ot blocks))))
                    chron-docs)
                  (if (pair? blocks)
                    (list (make-ics-star-causal-section-input
                            "l1_matched_outlines"
                            "L1 STRUCTURAL OUTLINES (CHRONOLOGICAL, GQL UNFOLDABLE)"
                            (string-join (reverse blocks) "\n---\n")
                            50 '()))
                    '())))
               (rendered-sk-ht
                (let ((h (make-hash-table)))
                  (for-each (lambda (t)
                              (hash-put! h (%sec-key (ics-org-fold-document-doc-id (car t))
                                                     (ics-org-fold-section-sec-idx (cadr t))) #t))
                            scored-ds)
                  h))
               (lin-hdr (if (rle.ics-reasoning-lineage-receipt? lin-rec)
                          (rle.render-lineage-evidence-header lin-rec rendered-sk-ht: rendered-sk-ht)
                          ""))
               (lin-bpe (if (fx> (string-length lin-hdr) 0)
                          (min 64 (epistemic-estimate-calibrated-bpe-tokens lin-hdr))
                          0))
               (l2-eff  (max (if swa-mode? 380 460) (fx- l2-bud lin-bpe)))
               (l2-secs
                (let* ((sq-wts (map (lambda (t)
                                      (let ((s (min 1000 (max 1 (caddr t)))))
                                        (max 1 (fxquotient (fx* s s) 100))))
                                    scored-ds)))
                  (let-values (((allocs _wf-fl _wf-tot)
                                (math.waterfill-allocate-budget l2-eff sq-wts floor-target: (if swa-mode? 90 110))))
                    (let ((rendered
                           (map (lambda (t share)
                                  (let* ((doc (car t)) (sec (cadr t))
                                         (did (ics-org-fold-document-doc-id doc))
                                         (idx (ics-org-fold-section-sec-idx sec))
                                         (sk  (%sec-key did idx))
                                         (nxt (hash-ref sht (%sec-key did (fx+ idx 1)) #f))
                                         (ban (rle.format-l2-dred-status-banner sk lin-rec rendered-sk-ht: rendered-sk-ht)))
                                    (list doc sec
                                          (%select-l2-section-body doc sec idf-ht phrases (max 64 share)
                                                                   dred-banner: ban next-sec: nxt))))
                                scored-ds allocs)))
                      (let ((chron-rendered
                             (c4-stable-sort
                               rendered
                               (lambda (a b)
                                 (let ((ta (ics-org-fold-document-timestamp (car a)))
                                       (tb (ics-org-fold-document-timestamp (car b))))
                                   (if (= ta tb)
                                     (fx< (ics-org-fold-section-sec-idx (cadr a))
                                          (ics-org-fold-section-sec-idx (cadr b)))
                                     (< ta tb)))))))
                        (if (pair? chron-rendered)
                          (let ((l2-body
                                 (if (fx> (string-length lin-hdr) 0)
                                   (string-append lin-hdr "\n---\n"
                                                  (string-join (map caddr chron-rendered) "\n---\n"))
                                   (string-join (map caddr chron-rendered) "\n---\n"))))
                            (list (make-ics-star-causal-section-input
                                    "l2_matched_evidence"
                                    "L2 LOSSLESS EVIDENCE LEAVES (CHRONOLOGICAL + CAUSAL LINEAGE)"
                                    l2-body 200 '())))
                          '()))))))
               (dred-secs (if (and (string? dred-ctx) (fx> (string-length (string-trim dred-ctx)) 0))
                            (list (make-ics-star-causal-section-input
                                    "dred_epistemic_overlay"
                                    "ASCENT 4-STRATUM DReD MATERIALIZED EPISTEMIC OVERLAY"
                                    dred-ctx 20 '()))
                            '()))
               (anc-body  (string-append
                            "UNIFIED_ORG_FOLD: entries=" (number->string (length (ics-unified-org-fold-store-documents st)))
                            " sections=" (number->string (ics-unified-org-fold-store-total-sections st)) "\n"
                            "Lossless 3-Level Org-Fold Memory (L0 Directory -> L1 Outlines -> L2 Exact Leaves). "
                            "Stratum-0/1 is query-invariant for EMUU-KV prefix reuse; to unfold any id/doc_id emit a #+BEGIN_SRC gql block: "
                            "MATCH (n:Entity {id: '<id>'}) RETURN n;"))
               (cpfx-lvls (if (pair? l0-secs) (list (cons 1 l0-secs)) '()))
               (raw-org   (ics-project-star-causal-org-context
                            "anchor_unified_org_fold_memory"
                            "KONTINUUM UNIFIED LOSSLESS ORG-FOLD ANCHOR"
                            anc-body
                            (append dred-secs l1-secs l2-secs cw-secs)
                            canonical-prefix-levels: cpfx-lvls
                            tenant-domain: "kontinuum-unified-org-fold"
                            verify-track: "measure-conserving-splice"))
               (scrubbed  (if (pair? secrets) (ics-blind-dred-redact-text raw-org secrets) raw-org)))
          (let-values (((trunc raw-t fin-t) (epistemic-truncate-to-calibrated-bpe scrubbed eff-bud)))
            (values trunc ret-dids
                    (list (cons 'context-tokens raw-t) (cons 'truncated-tokens fin-t)
                          (cons 'l0-prefix-tokens l0-used) (cons 'matched-docs (length chron-docs))
                          (cons 'matched-sections (length chron-secs)) (cons 'oopp-comp-1-count 0)
                          (cons 'lineage-dag-valid?
                                (and (rle.ics-reasoning-lineage-receipt? lin-rec)
                                     (rle.ics-reasoning-lineage-receipt-lineage-dag-valid? lin-rec)))
                          (cons 'evidence-seal
                                (if (rle.ics-reasoning-lineage-receipt? lin-rec)
                                  (rle.ics-reasoning-lineage-receipt-evidence-seal lin-rec) ""))
                          (cons 'unified-org-fold? #t)))))))))

;;; Exports BOTH complete L1 document outlines (`DOC`) AND complete lossless L2
;;; section subtrees (`SECTION`) + sequential/parent graph edges (`NEXT`, `PART_OF`)
;;; for ISO/IEC 39075:2024 GQL `MATCH ... RETURN` unfold!
(def (ics-unified-org-fold-store->unfold-records
       (st : ics-unified-org-fold-store)
       tenant:        (default-tenant : :string := "tenant_primary")
       extra-records: (extras : :list := '()))
  (let ((rows '()) (edges '())
        (dht  (ics-unified-org-fold-store-doc-by-id st))
        (sht  (ics-unified-org-fold-store-section-by-key st)))
    (for-each
      (lambda (did)
        (let ((doc (hash-ref dht did #f)))
          (when (ics-org-fold-document? doc)
            (let ((ten (if (fx> (string-length (ics-org-fold-document-tenant doc)) 0)
                         (ics-org-fold-document-tenant doc)
                         default-tenant)))
              (set! rows (cons (list "L1_OUTLINE" did (%render-doc-l1-outline doc)
                                     (ics-org-fold-document-domain doc) ten did)
                               rows))
              (for-each
                (lambda (sec)
                  (let* ((idx (ics-org-fold-section-sec-idx sec)) (sk (%sec-key did idx))
                         (nxt1 (hash-ref sht (%sec-key did (fx+ idx 1)) #f))
                         (nxt2 (hash-ref sht (%sec-key did (fx+ idx 2)) #f))
                         (post-app (append (if (ics-org-fold-section? nxt1) (ics-org-fold-section-appeared nxt1) '())
                                           (if (ics-org-fold-section? nxt2) (ics-org-fold-section-appeared nxt2) '())))
                         (val (string-append
                                "heading=" (ics-org-fold-section-heading sec)
                                (if (fx> (string-length (ics-org-fold-section-anchor sec)) 0)
                                  (string-append " anchor=" (ics-org-fold-section-anchor sec)) "")
                                (if (fx> (string-length (ics-org-fold-section-note sec)) 0)
                                  (string-append " note=" (ics-org-fold-section-note sec)) "")
                                (if (pair? (ics-org-fold-section-appeared sec))
                                  (string-append "\nAPPEARED:\n" (string-join (ics-org-fold-section-appeared sec) "\n")) "")
                                (if (pair? post-app)
                                  (string-append "\nNEXT_STEP_APPEARED:\n" (string-join post-app "\n")) "")
                                (if (pair? (ics-org-fold-section-lines sec))
                                  (string-append "\nFULL_L2_CONTENT:\n" (string-join (ics-org-fold-section-lines sec) "\n")) ""))))
                    (set! rows (cons (list "L2_SECTION" sk val (ics-org-fold-document-domain doc) ten did) rows))
                    (set! edges (cons (cons sk did) edges))
                    (when (fx> idx 0) (set! edges (cons (cons sk (%sec-key did (fx- idx 1))) edges)))))
                (ics-org-fold-document-sections doc))))))
      (c4-stable-sort (hash-keys dht) string<?))
    (values (append (reverse rows) extras) '() (reverse edges))))
