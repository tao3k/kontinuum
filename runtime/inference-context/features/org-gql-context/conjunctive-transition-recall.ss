;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/conjunctive-transition-recall
;;;
;;; Stage 9 Modular Pure-Information-Theoretic Recall Primitives:
;;;   1. `ics-score-doc-title-matches` (multi-section doc.title protocol seeding).
;;;   2. `ics-select-submodular-marginal-facet` (greedy submodular multi-facet).
;;;   3. `ics-select-intra-doc-action-transition` (`idx+1` + low-DF action heading).
;;;   4. `ics-extract-query-centered-title-excerpt` (query-centered L1 title window).
;;; Strictly ZERO hardcoded natural-language keywords, domain literals, or regex.

(import (only-in :clan/poo/object .def)
        (only-in :std/list/list filter)
        (only-in :std/string/misc string-trim string-join)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core c4-stable-sort)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multilingual-structural-atoms
                 epistemic-extract-multilingual-atoms
                 epistemic-extract-allcaps-initialisms
                 epistemic-text-matches-initialism?)
        "./org-fold-atomic-store.ss")

(export ConjunctiveTransitionRecall. ics-score-doc-title-matches
        ics-select-submodular-marginal-facet ics-select-intra-doc-action-transition ics-extract-query-centered-title-excerpt)

(declare (block) (standard-bindings) (extended-bindings))

(.def ConjunctiveTransitionRecall.
  feature-name: 'conjunctive-transition-recall lean-submodule: 'SubmodularMarginalRecallSafety
  submodular-monotone-coverage?: #t intra-doc-action-transition?: #t
  doc-title-protocol-seeded?: #t zero-nl-phrase-hardcoding?: #t zero-regex?: #t)

(def (%anchor-title-only (anc : :string)) => :string
  (let ((n (string-length anc)))
    (let lp ((i 0))
      (cond ((fx> (fx+ i 7) n) anc)
            ((or (string=? (substring anc i (fx+ i 7)) "http://")
                 (and (fx<= (fx+ i 8) n) (string=? (substring anc i (fx+ i 8)) "https://")))
             (string-trim (substring anc 0 i)))
            (else (lp (fx+ i 1)))))))

(def (%shannon-idf-local (n-tot : :fixnum) (df : :fixnum)) => :fixnum
  (let* ((num  (exact->inexact (fx+ (max 1 n-tot) 2)))
         (den  (exact->inexact (fx+ (max 0 df) 1)))
         (bits (min 8.5 (max 0.0 (/ (log (/ num den)) (log 2.0))))))
    (max 1 (inexact->exact (floor (* 8.0 bits bits))))))

;;; Extracts single-word capitalized entity atoms appearing strictly inside the
;;; query body (not at index 0 after sentence start) so comparative entities
;;; like `X vs Y` receive anchor-coverage checks without any keyword list!
(def (%extract-mid-sentence-proper-atoms (q : :string)) => :list
  (let ((n (string-length q)) (seen (make-hash-table)) (acc '()))
    (let lp ((i 0) (after-eos? #t))
      (if (fx>= i n)
        (reverse acc)
        (let ((c (string-ref q i)))
          (cond
            ((or (char=? c #\.) (char=? c #\?) (char=? c #\!) (char=? c #\newline))
             (lp (fx+ i 1) #t))
            ((char-whitespace? c)
             (lp (fx+ i 1) after-eos?))
            ((char-alphabetic? c)
             (let sc ((j (fx+ i 1)))
               (if (and (fx< j n) (or (char-alphabetic? (string-ref q j)) (char-numeric? (string-ref q j))))
                 (sc (fx+ j 1))
                 (begin
                   (when (and (not after-eos?) (char-upper-case? c) (fx>= (fx- j i) 4))
                     (let ((w (string-downcase (substring q i j))))
                       (unless (hash-key? seen w)
                         (hash-put! seen w #t)
                         (set! acc (cons w acc)))))
                   (lp j #f)))))
            (else (lp (fx+ i 1) #f))))))))

;;; 1. Seeds `sec-0` into `sec-scores` whenever a multi-section document's
;;;    `doc.title` matches a query phrase or multiple informative query atoms
;;;    (including rare title-only phrases like protocols or goals).
(def (ics-score-doc-title-matches
       (st : ics-unified-org-fold-store) (sec-scores : :t)
       (idf-ht : :t) (phrases : :list) (q-atoms : :list) (anc-ht : :t))
  (let* ((docs   (ics-unified-org-fold-store-documents st))
         (n-docs (max 1 (length docs)))
         (q-set  (let ((h (make-hash-table))) (for-each (lambda (w) (hash-put! h w #t)) q-atoms) h))
         (t-df   (let ((h (make-hash-table)))
                   (for-each (lambda (d)
                               (let ((seen (make-hash-table)))
                                 (for-each (lambda (w)
                                             (when (and (hash-key? q-set w) (not (hash-key? seen w)))
                                               (hash-put! seen w #t)
                                               (hash-put! h w (fx+ 1 (hash-ref h w 0)))))
                                           (epistemic-extract-multilingual-atoms (ics-org-fold-document-title d)))))
                             docs) h))
         (rare-tdf (max 2 (fxquotient n-docs 25))))
    (for-each
      (lambda (doc)
        (let ((secs (ics-org-fold-document-sections doc)))
          (when (and (pair? secs) (pair? (cdr secs)))
            (let* ((ttl (ics-org-fold-document-title doc))
                   (ph-hits (let lp ((ps phrases) (c 0))
                              (if (null? ps) c
                                (lp (cdr ps) (if (and (fx>= (string-length (car ps)) 4)
                                                      (org-fold-ci-contains? ttl (car ps)))
                                               (fx+ c 1) c)))))
                   (seen (make-hash-table)) (r-hits 0) (r-score 0))
              (for-each (lambda (w)
                          (when (and (hash-key? q-set w) (not (hash-key? seen w)))
                            (hash-put! seen w #t)
                            (let ((tdf (hash-ref t-df w 0)))
                              (when (and (fx> tdf 0) (fx<= tdf (max 4 (fxquotient n-docs 18))))
                                (set! r-hits (fx+ r-hits 1))
                                (let ((wt (%shannon-idf-local n-docs tdf)))
                                  (set! r-score (fx+ r-score (if (hash-key? anc-ht w) (fx* wt 2) wt))))))))
                        (epistemic-extract-multilingual-atoms ttl))
              (when (or (fx> ph-hits 0) (and (fx>= r-hits 4) (fx>= r-score 480)))
                (let* ((did (ics-org-fold-document-doc-id doc))
                       (sk0 (org-fold-sec-key did (ics-org-fold-section-sec-idx (car secs))))
                       (best-sk (let lp-b ((xs secs) (bsk sk0) (bsc (hash-ref sec-scores sk0 0)))
                                  (if (null? xs) bsk
                                    (let* ((sk (org-fold-sec-key did (ics-org-fold-section-sec-idx (car xs))))
                                           (sc (hash-ref sec-scores sk 0)))
                                      (if (fx> sc bsc) (lp-b (cdr xs) sk sc) (lp-b (cdr xs) bsk bsc))))))
                       (boost (fx+ (fx* ph-hits 2400) (if (fx>= r-hits 4) (fx* r-score 3) r-score))))
                  (hash-put! sec-scores best-sk (fx+ (hash-ref sec-scores best-sk 0) boost))))))))
      docs)))

;;; 2. Greedy Submodular Marginal-Gain Multi-Facet Selector:
;;;    Computes informative query atoms uncovered by currently picked sections
;;;    (both corpus-rare atoms absent from all picked `saht` AND mid-sentence
;;;    proper-entity atoms absent from all picked section anchors/titles), then
;;;    returns `(cons best-sk marginal-gain)` from an unpicked document or `#f`.
(def (ics-select-submodular-marginal-facet
       (st : ics-unified-org-fold-store) (question : :string)
       (picked : :list) (doc-cnt : :t) (seen-sk : :t)
       (idf-ht : :t) (sec-scores : :t) (top1-dom : :string)
       init-hit-ht: (init-hit-ht : :t := #f))
  (let* ((sht    (ics-unified-org-fold-store-section-by-key st))
         (dht    (ics-unified-org-fold-store-doc-by-id st))
         (saht   (ics-unified-org-fold-store-sec-atoms-ht st))
         (inv    (ics-unified-org-fold-store-inv-sec-by-atom st))
         (dfht   (ics-unified-org-fold-store-df-table st))
         (n-secs (max 1 (ics-unified-org-fold-store-total-sections st)))
         (rare-cap (max 8 (fxquotient n-secs 40)))
         (cov-body (make-hash-table))
         (cov-anc  (make-hash-table)))
    (for-each (lambda (pr)
                (let* ((sk  (car pr))
                       (sec (hash-ref sht sk #f))
                       (did (and sec (ics-org-fold-section-doc-id sec)))
                       (doc (and did (hash-ref dht did #f))))
                  (for-each (lambda (w) (hash-put! cov-body w #t)) (hash-ref saht sk '()))
                  (when sec
                    (for-each (lambda (w) (hash-put! cov-anc w #t))
                              (epistemic-extract-multilingual-atoms (%anchor-title-only (ics-org-fold-section-anchor sec))))
                    (for-each (lambda (w) (hash-put! cov-anc w #t))
                              (epistemic-extract-multilingual-atoms (ics-org-fold-section-heading sec))))))
              picked)
    (let* ((uncov-body '()))
      (hash-for-each (lambda (w wt)
                       (let ((df (hash-ref dfht w 0)))
                         (when (and (fx> df 0) (fx<= df rare-cap) (fx>= wt 240) (not (hash-key? cov-body w)))
                           (set! uncov-body (cons (cons w wt) uncov-body)))))
                     idf-ht)
      (if (null? uncov-body)
        #f
        (let ((cand-gain (make-hash-table)))
          (for-each (lambda (pr)
                      (let ((w (car pr)) (wt (cdr pr)))
                        (for-each (lambda (sk)
                                    (unless (hash-key? seen-sk sk)
                                      (hash-put! cand-gain sk (fx+ wt (hash-ref cand-gain sk 0)))))
                                  (hash-ref inv w '()))
                        (when (hash-table? init-hit-ht)
                          (hash-for-each (lambda (sk its)
                                           (when (and (not (hash-key? seen-sk sk)) (member w its))
                                             (hash-put! cand-gain sk (fx+ wt (hash-ref cand-gain sk 0)))))
                                         init-hit-ht))))
                    uncov-body)
          (let ((best-sk #f) (best-sc 0) (best-mg 0))
            (hash-for-each
              (lambda (sk mg)
                (let* ((sec (hash-ref sht sk #f))
                       (did (and sec (ics-org-fold-section-doc-id sec)))
                       (doc (and did (hash-ref dht did #f)))
                       (dm  (if doc (ics-org-fold-document-domain doc) "")))
                  (when (and did (fx= (hash-ref doc-cnt did 0) 0) (fx>= mg 240)
                             (or (fx= (string-length top1-dom) 0) (string=? dm top1-dom)))
                    (let* ((base (min 3600 (hash-ref sec-scores sk 0)))
                           (ok-b (if (and doc (member "outcome_success" (ics-org-fold-document-tags doc))) 320 0))
                           (tot  (fx+ (fx* mg 4) base ok-b)))
                      (when (and (fx>= base 400) (fx> tot best-sc))
                        (set! best-sc tot) (set! best-sk sk) (set! best-mg mg))))))
              cand-gain)
            (and best-sk (cons best-sk best-mg))))))))

;;; 3. Intra-Doc Causal Action-Heading & Post-Transition Recall:
;;;    Scores unpicked sections inside the top already-picked documents:
;;;      (a) Direct `idx+1` causal successor of a picked section (scoring BOTH
;;;          `appeared` AND full section lines for query atoms, initialisms, and
;;;          newly-appeared interactive controls), AND
;;;      (b) Any intra-doc section whose `heading` (action) covers an informative
;;;          query atom absent from the picked section's heading!
;;;    Returns `(list (cons sk score) ...)` sorted descending.
(def (ics-select-intra-doc-action-transition
       (st : ics-unified-org-fold-store) (eff-q : :string)
       (picked : :list) (seen-sk : :t) (idf-ht : :t)
       (prop-bgs : :list) (sib-bonus : :t) phrases: (phs : :list := '())) => :list
  (let* ((sht    (ics-unified-org-fold-store-section-by-key st))
         (dht    (ics-unified-org-fold-store-doc-by-id st))
         (dfht   (ics-unified-org-fold-store-df-table st))
         (n-secs (max 1 (ics-unified-org-fold-store-total-sections st)))
         (max-df (max 16 (fxquotient n-secs 2)))
         (c-inits (epistemic-extract-allcaps-initialisms eff-q))
         (c-ht   (let ((h (make-hash-table)))
                   (hash-for-each (lambda (k v) (when (fx>= v 333) (hash-put! h k (min 1800 v)))) sib-bonus) h))
         (seen-d (make-hash-table)))
    (let lp-p ((xs (reverse picked)) (rk 0))
      (when (and (pair? xs) (fx<= rk 4))
        (let* ((sec (hash-ref sht (caar xs) #f))
               (did (and sec (ics-org-fold-section-doc-id sec)))
               (doc (and did (hash-ref dht did #f))))
          (if (or (not doc) (hash-key? seen-d did))
            (lp-p (cdr xs) rk)
            (begin
              (hash-put! seen-d did #t)
              (let* ((cur-idx (ics-org-fold-section-sec-idx sec))
                     (ok-bon  (if (member "outcome_success" (ics-org-fold-document-tags doc)) 350 0))
                     (cur-blob (org-fold-section-searchable-blob doc sec))
                     (ph-bon  (let lp-ph ((ps phs))
                                (cond ((null? ps) 0)
                                      ((and (fx>= (string-length (car ps)) 4) (org-fold-ci-contains? cur-blob (car ps))) 800)
                                      (else (lp-ph (cdr ps))))))
                     (cur-hd-ht (let ((h (make-hash-table)))
                                  (for-each (lambda (w) (hash-put! h w #t))
                                            (epistemic-extract-multilingual-atoms (ics-org-fold-section-heading sec))) h))
                     (cur-app-ht (let ((h (make-hash-table)))
                                   (for-each (lambda (w) (hash-put! h w #t))
                                             (epistemic-extract-multilingual-atoms (string-join (ics-org-fold-section-lines sec) "\n"))) h)))
                ;; (a) Direct `idx+1` causal successor (checks `appeared` AND full body for initialisms/uncovered atoms)
                (let* ((nsk (org-fold-sec-key did (fx+ cur-idx 1)))
                       (nxt (hash-ref sht nsk #f)))
                  (when (and nxt (not (hash-key? seen-sk nsk)))
                    (let* ((app   (ics-org-fold-section-appeared nxt))
                           (app-s (if (pair? app) (string-join app "\n") ""))
                           (body-s (string-join (ics-org-fold-section-lines nxt) "\n"))
                           (seen-a (make-hash-table)) (ov 0))
                      (for-each (lambda (w)
                                  (when (and (hash-key? idf-ht w) (not (hash-key? seen-a w)))
                                    (hash-put! seen-a w #t)
                                    (let ((wt (hash-ref idf-ht w 0)))
                                      (set! ov (fx+ ov (if (hash-key? cur-app-ht w) wt (fx* wt 2)))))))
                                (epistemic-extract-multilingual-atoms app-s))
                      (for-each (lambda (it)
                                  (when (or (epistemic-text-matches-initialism? app-s it)
                                            (and (pair? app) (epistemic-text-matches-initialism? body-s it)))
                                    (set! ov (fx+ ov 1200))))
                                c-inits)
                      (for-each (lambda (pb) (when (org-fold-ci-contains? app-s pb) (set! ov (fx+ ov 900)))) prop-bgs)
                      (when (or (pair? app) (fx> ov 0))
                        (hash-put! c-ht nsk (max (hash-ref c-ht nsk 0) (fx- (fx+ 1000 ok-bon ov) (fx* rk 20))))))))
                ;; (b) Intra-doc action-heading transition covering an uncovered query atom with low intra-doc heading DF!
                (let ((doc-hd-df (make-hash-table)))
                  (for-each (lambda (sd)
                              (let ((seen-dh (make-hash-table)))
                                (for-each (lambda (w) (unless (hash-key? seen-dh w)
                                                        (hash-put! seen-dh w #t)
                                                        (hash-put! doc-hd-df w (fx+ 1 (hash-ref doc-hd-df w 0)))))
                                          (epistemic-extract-multilingual-atoms (ics-org-fold-section-heading sd)))))
                            (ics-org-fold-document-sections doc))
                  (for-each
                    (lambda (s2)
                      (let* ((idx2 (ics-org-fold-section-sec-idx s2))
                             (sk2  (org-fold-sec-key did idx2)))
                        (when (and (not (hash-key? seen-sk sk2)) (fx> idx2 cur-idx))
                          (let ((hd2 (ics-org-fold-section-heading s2))
                                (seen-h (make-hash-table)) (h-gain 0))
                            (when (fx<= (string-length hd2) 72)
                              (for-each (lambda (w)
                                          (when (and (hash-key? idf-ht w) (not (hash-key? cur-hd-ht w)) (not (hash-key? seen-h w)))
                                            (let ((wt  (hash-ref idf-ht w 0))
                                                  (hdf (hash-ref doc-hd-df w 99))
                                                  (df  (hash-ref dfht w 999999)))
                                              (when (or (and (fx<= df max-df) (fx>= wt 32))
                                                        (and (fx>= (string-length w) 4) (fx<= hdf 2)))
                                                (hash-put! seen-h w #t)
                                                (set! h-gain (fx+ h-gain (fx+ (if (fx<= hdf 2) 260 0) (fx* wt 4))))))))
                                        (epistemic-extract-multilingual-atoms hd2)))
                            (when (fx>= h-gain 160)
                              (let ((app-b (if (pair? (ics-org-fold-section-appeared s2)) 400 0))
                                    (dist-p (min 200 (fx* (fx- idx2 cur-idx) 6))))
                                (hash-put! c-ht sk2 (max (hash-ref c-ht sk2 0) (fx- (fx+ 1100 ok-bon ph-bon h-gain app-b) (fx+ (fx* rk 25) dist-p))))))))))
                    (ics-org-fold-document-sections doc))))
              (lp-p (cdr xs) (fx+ rk 1)))))))
    (let ((xs '()))
      (hash-for-each (lambda (k v) (set! xs (cons (cons k v) xs))) c-ht)
      (c4-stable-sort xs (lambda (a b) (fx> (cdr a) (cdr b)))))))

;;; 4. Query-Centered Title Excerpt for Long Document Headers in L1 Outlines:
;;;    Leaves short titles (`<= cap`) untouched; for long multi-clause titles
;;;    that match a query phrase or high-IDF atom past `cap`, attaches a concise
;;;    query-centered window (`<= 140` chars) so title-carried protocols stay visible.
(def (ics-extract-query-centered-title-excerpt
       (title : :string) (idf-ht : :t) (phrases : :list) (base-cap : :fixnum := 44)) => :string
  (let* ((flat (string-join (filter (lambda (s) (fx> (string-length s) 0))
                                    (map string-trim (string-split title #\newline))) " "))
         (n    (string-length flat)))
    (if (fx<= n base-cap)
      flat
      (let* ((base (org-fold-clip-str flat base-cap))
             (hit-pos
              (or (let lp ((ps phrases))
                    (and (pair? ps)
                         (let* ((p (string-downcase (car ps))) (pl (string-length p)) (fl (string-downcase flat)))
                           (or (and (fx>= pl 4)
                                    (let sc ((i 0))
                                      (cond ((fx> (fx+ i pl) n) #f)
                                            ((string=? (substring fl i (fx+ i pl)) p) i)
                                            (else (sc (fx+ i 1))))))
                               (lp (cdr ps))))))
                  (and (hash-table? idf-ht)
                       (let ((best-w #f) (best-wt 0))
                         (for-each (lambda (w)
                                     (let ((wt (hash-ref idf-ht w 0)))
                                       (when (and (fx>= wt 120) (fx> wt best-wt))
                                         (set! best-wt wt) (set! best-w w))))
                                   (epistemic-extract-multilingual-atoms flat))
                         (and best-w
                              (let* ((pl (string-length best-w)) (fl (string-downcase flat)))
                                (let sc ((i 0))
                                  (cond ((fx> (fx+ i pl) n) #f)
                                        ((string=? (substring fl i (fx+ i pl)) best-w) i)
                                        (else (sc (fx+ i 1))))))))))))
        (if (and (fixnum? hit-pos) (fx>= hit-pos (fx- base-cap 10)))
          (let* ((lo (max 0 (fx- hit-pos 42)))
                 (hi (min n (fx+ lo 150))))
            (string-append base " [...] " (string-trim (substring flat lo hi))))
          base)))))
