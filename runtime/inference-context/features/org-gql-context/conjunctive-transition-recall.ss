;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure information-theoretic recall primitives (doc-title seeding, submodular
;;; marginal facet selection, intra-doc causal transition recall, title excerpts).
;;; Strictly zero hardcoded natural-language keywords, domain literals, or regex.

(import (only-in :clan/poo/object .def)
        (only-in :std/list/list filter)
        (only-in :std/string/misc string-trim string-join string-contains)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core c4-stable-sort)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multilingual-structural-atoms
                 epistemic-extract-multilingual-atoms
                 epistemic-extract-allcaps-initialisms
                 epistemic-text-matches-initialism?)
        "./org-fold-atomic-store.ss")

(export ConjunctiveTransitionRecall.
        ics-score-doc-title-matches
        ics-select-submodular-marginal-facet
        ics-select-intra-doc-action-transition
        ics-extract-query-centered-title-excerpt)

(declare (block) (standard-bindings) (extended-bindings))

(.def ConjunctiveTransitionRecall.
  feature-name: 'conjunctive-transition-recall
  lean-submodule: 'SubmodularMarginalRecallSafety
  submodular-monotone-coverage?: #t
  intra-doc-action-transition?: #t
  doc-title-protocol-seeded?: #t
  zero-nl-phrase-hardcoding?: #t
  zero-regex?: #t)

(def (%shannon-idf-local (n-tot : :fixnum) (df : :fixnum)) => :fixnum
  (def num (exact->inexact (fx+ (fxmax 1 n-tot) 2)))
  (def den (exact->inexact (fx1+ (fxmax 0 df))))
  (def bits (min 8.5 (max 0.0 (/ (log (/ num den)) (log 2.0)))))
  (fxmax 1 (inexact->exact (floor (* 8.0 bits bits)))))

(def (%doc-outcome-success? (doc : ics-org-fold-document)) => :boolean
  (and (member "outcome_success" (ics-org-fold-document-tags doc)) #t))

(def (%atom-set (atoms : :list))
  (def ht (make-hash-table))
  (for-each (lambda (w) (hash-put! ht w #t)) atoms)
  ht)

(def (%hash-pairs-desc (ht : :t)) => :list
  (def xs [])
  (hash-for-each (lambda (k v) (set! xs (cons (cons k v) xs))) ht)
  (c4-stable-sort xs (lambda (a b) (fx> (cdr a) (cdr b)))))

;; 1. Seeds best section in `sec-scores` when a multi-section document's title
;;    matches a query phrase or >= 4 rare query atoms.
(def (ics-score-doc-title-matches
       (st : ics-unified-org-fold-store) (sec-scores : :t)
       (_idf : :t) (phrases : :list) (q-atoms : :list) (anc-ht : :t)) => :void
  (def docs (ics-unified-org-fold-store-documents st))
  (def n-docs (fxmax 1 (length docs)))
  (def q-set (%atom-set q-atoms))
  (def t-df (make-hash-table))
  (def rare-cap (fxmax 4 (fxquotient n-docs 18)))
  (def (best-doc-section-key did secs)
    (def sk0 (org-fold-sec-key did (ics-org-fold-section-sec-idx (car secs))))
    (let loop ((xs secs) (bsk sk0) (bsc (hash-ref sec-scores sk0 0)))
      (match xs
        ([] bsk)
        ([s . tail]
         (def sk (org-fold-sec-key did (ics-org-fold-section-sec-idx s)))
         (def sc (hash-ref sec-scores sk 0))
         (if (fx> sc bsc) (loop tail sk sc) (loop tail bsk bsc))))))
  (def (score-doc! doc)
    (using (d doc :- ics-org-fold-document)
      (when (and (pair? d.sections) (pair? (cdr d.sections)))
        (let ()
          (def ph-hits
            (length (filter (lambda (p) (and (fx>= (string-length p) 4)
                                             (org-fold-ci-contains? d.title p)))
                            phrases)))
          (def seen (make-hash-table))
          (def r-hits 0)
          (def r-score 0)
          (for-each
            (lambda (w)
              (when (and (hash-key? q-set w) (not (hash-key? seen w)))
                (hash-put! seen w #t)
                (let (tdf (hash-ref t-df w 0))
                  (when (and (fx> tdf 0) (fx<= tdf rare-cap))
                    (set! r-hits (fx1+ r-hits))
                    (let (wt (%shannon-idf-local n-docs tdf))
                      (set! r-score (fx+ r-score (if (hash-key? anc-ht w) (fx* wt 2) wt))))))))
            (epistemic-extract-multilingual-atoms d.title))
          (when (or (fx> ph-hits 0) (and (fx>= r-hits 4) (fx>= r-score 480)))
            (let ((bsk   (best-doc-section-key d.doc-id d.sections))
                  (boost (fx+ (fx* ph-hits 2400) (if (fx>= r-hits 4) (fx* r-score 3) r-score))))
              (hash-put! sec-scores bsk (fx+ (hash-ref sec-scores bsk 0) boost))))))))
  (for-each
    (lambda (d)
      (def seen (make-hash-table))
      (for-each
        (lambda (w)
          (when (and (hash-key? q-set w) (not (hash-key? seen w)))
            (hash-put! seen w #t)
            (hash-put! t-df w (fx1+ (hash-ref t-df w 0)))))
        (epistemic-extract-multilingual-atoms (ics-org-fold-document-title d))))
    docs)
  (for-each score-doc! docs))

;; 2. Greedy submodular marginal-gain selector over uncovered corpus-rare query atoms.
(def (ics-select-submodular-marginal-facet
       (st : ics-unified-org-fold-store) (_question : :string)
       (picked : :list) (doc-cnt : :t) (seen-sk : :t)
       (idf-ht : :t) (sec-scores : :t) (top1-dom : :string)
       init-hit-ht: (init-hit-ht : :t := #f))
  (using (store st :- ics-unified-org-fold-store)
    (def sht store.section-by-key)
    (def dht store.doc-by-id)
    (def saht store.sec-atoms-ht)
    (def inv store.inv-sec-by-atom)
    (def dfht store.df-table)
    (def rare-cap (fxmax 8 (fxquotient (fxmax 1 store.total-sections) 40)))
    (def cov-body (make-hash-table))
    (def uncov [])
    (for-each
      (lambda (pr)
        (match pr
          ([sk . _] (for-each (lambda (w) (hash-put! cov-body w #t)) (hash-ref saht sk [])))))
      picked)
    (hash-for-each
      (lambda (w wt)
        (def df (hash-ref dfht w 0))
        (when (and (fx> df 0) (fx<= df rare-cap) (fx>= wt 240) (not (hash-key? cov-body w)))
          (set! uncov (cons (cons w wt) uncov))))
      idf-ht)
    (if (null? uncov)
      #f
      (let ((cand-gain (make-hash-table)) (best-sk #f) (best-sc 0) (best-mg 0))
        (def (add-gain! sk wt)
          (unless (hash-key? seen-sk sk)
            (hash-put! cand-gain sk (fx+ wt (hash-ref cand-gain sk 0)))))
        (for-each
          (lambda (pr)
            (match pr
              ([w . wt]
               (for-each (cut add-gain! <> wt) (hash-ref inv w []))
               (when (hash-table? init-hit-ht)
                 (hash-for-each
                   (lambda (sk its) (when (member w its) (add-gain! sk wt)))
                   init-hit-ht)))))
          uncov)
        (hash-for-each
          (lambda (sk mg)
            (alet* ((sec (hash-ref sht sk #f))
                    (did (ics-org-fold-section-doc-id sec))
                    (doc (hash-ref dht did #f)))
              (def dm (ics-org-fold-document-domain doc))
              (when (and (fx= (hash-ref doc-cnt did 0) 0)
                         (fx>= mg 240)
                         (or (fx= (string-length top1-dom) 0) (string=? dm top1-dom)))
                (let* ((base (min 3600 (hash-ref sec-scores sk 0)))
                       (ok-b (if (%doc-outcome-success? doc) 320 0))
                       (tot  (fx+ (fx* mg 4) base ok-b)))
                  (when (and (fx>= base 400) (fx> tot best-sc))
                    (set! best-sc tot)
                    (set! best-sk sk)
                    (set! best-mg mg))))))
          cand-gain)
        (and best-sk (cons best-sk best-mg))))))

(def (%prefix-idf-weight (idf-ht : :t) (w : :string)) => :fixnum
  (def exact (hash-ref idf-ht w 0))
  (if (fx> exact 0)
    exact
    (let ((wl (string-length w)) (best 0))
      (when (fx>= wl 5)
        (hash-for-each
          (lambda (qw qwt)
            (when (fx> qwt 0)
              (let* ((ql (string-length qw))
                     (mn (min wl ql)))
                (when (and (fx>= mn 5) (fx<= (abs (fx- wl ql)) 2)
                           (string-ci=? (substring w 0 mn) (substring qw 0 mn)))
                  (let ((scaled (fxquotient (fx* qwt 3) 4)))
                    (when (fx> scaled best) (set! best scaled)))))))
          idf-ht))
      best)))

;; 3. Intra-doc causal `idx+1` successor & low-DF action-heading recall.
(def (ics-select-intra-doc-action-transition
       (st : ics-unified-org-fold-store) (eff-q : :string)
       (picked : :list) (seen-sk : :t) (idf-ht : :t)
       (prop-bgs : :list) (sib-bonus : :t) phrases: (phs : :list := [])) => :list
  (using (store st :- ics-unified-org-fold-store)
    (def sht store.section-by-key)
    (def dht store.doc-by-id)
    (def dfht store.df-table)
    (def max-df (fxmax 16 (fxquotient (fxmax 1 store.total-sections) 2)))
    (def c-inits (epistemic-extract-allcaps-initialisms eff-q))
    (def c-ht (make-hash-table))
    (def seen-d (make-hash-table))
    (def (bump! k v) (hash-put! c-ht k (fxmax (hash-ref c-ht k 0) v)))
    (def (score-successor! did cur-idx cur-anc ok-bon rk cur-app-ht)
      (def nsk (org-fold-sec-key did (fx1+ cur-idx)))
      (unless (hash-key? seen-sk nsk)
        (alet (nxt (hash-ref sht nsk #f))
          (using (ns nxt :- ics-org-fold-section)
            (def app-s  (if (pair? ns.appeared) (string-join ns.appeared "\n") ""))
            (def body-s (string-join ns.lines "\n"))
            (def seen-a (make-hash-table))
            (def ov 0)
            (def page-ent-b
              (if (and (fx> (string-length ns.anchor) 0) (not (string-ci=? ns.anchor cur-anc)))
                (if (pair? ns.appeared) 1100 550)
                0))
            (for-each
              (lambda (w)
                (when (and (hash-key? idf-ht w) (not (hash-key? seen-a w)))
                  (hash-put! seen-a w #t)
                  (let (wt (hash-ref idf-ht w 0))
                    (set! ov (fx+ ov (if (hash-key? cur-app-ht w) wt (fx* wt 2)))))))
              (epistemic-extract-multilingual-atoms app-s))
            (for-each
              (lambda (it)
                (when (or (epistemic-text-matches-initialism? app-s it)
                          (and (pair? ns.appeared) (epistemic-text-matches-initialism? body-s it)))
                  (set! ov (fx+ ov 1200))))
              c-inits)
            (for-each
              (lambda (pb) (when (org-fold-ci-contains? app-s pb) (set! ov (fx+ ov 900))))
              prop-bgs)
            (when (or (pair? ns.appeared) (fx> ov 0) (fx> page-ent-b 0))
              (bump! nsk (fx- (fx+ 1000 page-ent-b ok-bon ov) (fx* rk 20))))))))
    (def (score-intra-headings! doc did cur-idx ok-bon ph-bon rk cur-hd-ht)
      (def doc-hd-df (make-hash-table))
      (def (score-sec! s2)
        (using (ss s2 :- ics-org-fold-section)
          (def sk2 (org-fold-sec-key did ss.sec-idx))
          (when (and (not (hash-key? seen-sk sk2)) (not (fx= ss.sec-idx cur-idx))
                     (fx<= (string-length ss.heading) 72))
            (let ()
              (def fwd? (fx> ss.sec-idx cur-idx))
              (def seen-h (make-hash-table))
              (def h-gain 0)
              (def uniq-hit? #f)
              (for-each
                (lambda (w)
                  (when (and (not (hash-key? cur-hd-ht w)) (not (hash-key? seen-h w)))
                    (let ((wt  (%prefix-idf-weight idf-ht w))
                          (hdf (hash-ref doc-hd-df w 99))
                          (df  (hash-ref dfht w 999999)))
                      (when (and (fx> wt 0)
                                 (or (and fwd? (fx<= df max-df) (fx>= wt 32))
                                     (and (fx>= (string-length w) 4) (fx<= hdf (if fwd? 2 1)))))
                        (when (fx<= hdf 1) (set! uniq-hit? #t))
                        (hash-put! seen-h w #t)
                        (set! h-gain (fx+ h-gain (fx+ (if (fx<= hdf 2) 260 0) (fx* wt 4))))))))
                (epistemic-extract-multilingual-atoms ss.heading))
              (when (and (fx>= h-gain 160) (or fwd? (and uniq-hit? (fx>= h-gain 480))))
                (let ((app-b  (if (pair? ss.appeared) 400 0))
                      (dist-p (min 200 (fx* (abs (fx- ss.sec-idx cur-idx)) 6)))
                      (dir-b  (if fwd? 1100 920)))
                  (bump! sk2 (fx- (fx+ dir-b ok-bon ph-bon h-gain app-b) (fx+ (fx* rk 25) dist-p)))))))))
      (for-each
        (lambda (sd)
          (def seen-dh (make-hash-table))
          (for-each
            (lambda (w)
              (unless (hash-key? seen-dh w)
                (hash-put! seen-dh w #t)
                (hash-put! doc-hd-df w (fx1+ (hash-ref doc-hd-df w 0)))))
            (epistemic-extract-multilingual-atoms (ics-org-fold-section-heading sd))))
        (ics-org-fold-document-sections doc))
      (for-each score-sec! (ics-org-fold-document-sections doc)))
    (hash-for-each (lambda (k v) (when (fx>= v 333) (hash-put! c-ht k (min 1800 v)))) sib-bonus)
    (let loop ((xs (reverse picked)) (rk 0))
      (match xs
        ([[sk . _] . tail]
         (when (fx<= rk 4)
           (alet* ((sec (hash-ref sht sk #f))
                   (did (ics-org-fold-section-doc-id sec))
                   (doc (hash-ref dht did #f)))
             (if (hash-key? seen-d did)
               (loop tail rk)
               (begin
                 (hash-put! seen-d did #t)
                 (using (s sec :- ics-org-fold-section)
                   (def ok-bon (if (%doc-outcome-success? doc) 350 0))
                   (def blob   (org-fold-section-searchable-blob doc sec))
                   (def ph-bon
                     (if (ormap (lambda (p) (and (fx>= (string-length p) 4) (org-fold-ci-contains? blob p))) phs)
                       800 0))
                   (def cur-hd-ht  (%atom-set (epistemic-extract-multilingual-atoms s.heading)))
                   (def cur-app-ht (%atom-set (epistemic-extract-multilingual-atoms (string-join s.lines "\n"))))
                   (score-successor! did s.sec-idx s.anchor ok-bon rk cur-app-ht)
                   (score-intra-headings! doc did s.sec-idx ok-bon ph-bon rk cur-hd-ht))
                 (loop tail (fx1+ rk)))))))
        (_ (void))))
    (%hash-pairs-desc c-ht)))

;; 4. Query-centered window excerpt for long document headers in L1 outlines.
(def (ics-extract-query-centered-title-excerpt
       (title : :string) (idf-ht : :t) (phrases : :list) (base-cap : :fixnum := 44)) => :string
  (def flat
    (string-join (filter (lambda (s) (fx> (string-length s) 0))
                         (map string-trim (string-split title #\newline)))
                 " "))
  (def n (string-length flat))
  (if (fx<= n base-cap)
    flat
    (let ((base (org-fold-clip-str flat base-cap)) (fl (string-downcase flat)))
      (def (find-ci needle)
        (and (fx>= (string-length needle) 4)
             (string-contains fl (string-downcase needle))))
      (def (best-idf-pos)
        (and (hash-table? idf-ht)
             (let ((best-w #f) (best-wt 0))
               (for-each
                 (lambda (w)
                   (def wt (hash-ref idf-ht w 0))
                   (when (and (fx>= wt 120) (fx> wt best-wt))
                     (set! best-wt wt) (set! best-w w)))
                 (epistemic-extract-multilingual-atoms flat))
               (and best-w (string-contains fl (string-downcase best-w))))))
      (def hit-pos (or (ormap find-ci phrases) (best-idf-pos)))
      (if (and (fixnum? hit-pos) (fx>= hit-pos (fx- base-cap 10)))
        (let* ((lo (fxmax 0 (fx- hit-pos 42)))
               (hi (min n (fx+ lo 150))))
          (string-join [base "[...]" (string-trim (substring flat lo hi))] " "))
        base))))
