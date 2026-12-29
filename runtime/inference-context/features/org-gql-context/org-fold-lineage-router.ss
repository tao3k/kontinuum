;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-fold-lineage-router
;;;
;;; Boundary L3/L4: Corpus-Intrinsic Shannon-IDF + 3-Pillar `Reasoning` Causal
;;; Lineage Frontier Router (`Theorems 93, 147, 153a, 157a-b, 159a-b, 162a-c`).
;;; Strictly decoupled from storage structs and prompt/KV rendering.

(import (only-in :clan/poo/object .def)
        (only-in :std/string/misc string-join)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core c4-stable-sort)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multilingual-structural-atoms
                 epistemic-extract-multilingual-atoms
                 epistemic-extract-quoted-anchors)
        "./org-fold-atomic-store.ss"
        (prefix-in "./epistemic-causal-lineage-frontier.ss" lin.))

(export
  OrgFoldLineageRouter.
  org-fold-shannon-idf
  org-fold-route-with-lineage
  ics-unified-org-fold-route)

(declare (block) (standard-bindings) (extended-bindings))

(.def OrgFoldLineageRouter.
  feature-name:                'org-fold-lineage-router
  shannon-idf-equivariant?:    #t
  three-pillar-lineage-routed?: #t
  zero-nl-phrase-hardcoding?:  #t
  zero-regex?:                 #t)

;;; Exact corpus-intrinsic Shannon Self-Information weight (`Theorem 147`).
(def (org-fold-shannon-idf (n-secs : :fixnum) (df : :fixnum)) => :fixnum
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
                  (let* ((df (hash-ref dfht w 0)) (wt (org-fold-shannon-idf n-secs df)))
                    (hash-put! idf-ht w wt)
                    (when (fx> df 0) (set! in-c (cons (cons w wt) in-c))))))
              (append ancs q-atoms))
    (values idf-ht (c4-stable-sort in-c (lambda (a b) (fx> (cdr a) (cdr b)))))))

(def (org-fold-route-with-lineage
       (st : ics-unified-org-fold-store) (question : :string)
       top-docs: (top-d : :fixnum := 4) top-secs: (top-s : :fixnum := 8) expand-1hop?: (hop1? : :boolean := #t))
  (let* ((q-atoms (epistemic-extract-multilingual-atoms question min-len: 3))
         (n-secs (max 1 (ics-unified-org-fold-store-total-sections st)))
         (inv (ics-unified-org-fold-store-inv-sec-by-atom st))
         (sht (ics-unified-org-fold-store-section-by-key st))
         (dht (ics-unified-org-fold-store-doc-by-id st))
         (saht (ics-unified-org-fold-store-sec-atoms-ht st))
         (dfht (ics-unified-org-fold-store-df-table st)))
    (let-values (((phrases ancs) (epistemic-extract-quoted-anchors question)))
      (let-values (((idf-ht in-c-sorted) (%build-query-idf st q-atoms ancs)))
        (let ((sec-scores (make-hash-table))
              (anc-ht (let ((h (make-hash-table))) (for-each (lambda (a) (hash-put! h a #t)) ancs) h)))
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
                    (let ((blob (org-fold-section-searchable-blob doc sec)) (bonus 0))
                      (for-each
                        (lambda (ph)
                          (when (org-fold-ci-contains? blob ph)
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
          (let* ((direct-secs
                  (let ((xs '()))
                    (hash-for-each (lambda (k v) (set! xs (cons (cons k v) xs))) sec-scores)
                    (c4-stable-sort xs (lambda (a b) (fx> (cdr a) (cdr b))))))
                 (top1-sc-all (if (pair? direct-secs) (max 1 (cdr (car direct-secs))) 1))
                 (lin-rec
                  (if (and hop1? (pair? direct-secs))
                    (let ((seeds (let lp ((xs direct-secs) (k 0) (acc '()))
                                   (if (or (null? xs) (fx>= k 3))
                                     (reverse acc)
                                     (if (or (fx= k 0) (fx>= (fx* (cdar xs) 100) (fx* top1-sc-all 40)))
                                       (lp (cdr xs) (fx+ k 1) (cons (caar xs) acc))
                                       (reverse acc))))))
                      (lin.derive-chronological-lineage-frontier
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
                        sec-key-fn: (lambda (did sec) (org-fold-sec-key did (ics-org-fold-section-sec-idx sec)))))
                    #f))
                 (hop1-bonus (if (lin.ics-reasoning-lineage-receipt? lin-rec)
                               (lin.ics-reasoning-lineage-receipt-hop-scores-ht lin-rec)
                               (make-hash-table)))
                 (sib-bonus  (if (lin.ics-reasoning-lineage-receipt? lin-rec)
                               (lin.ics-reasoning-lineage-receipt-sibling-scores-ht lin-rec)
                               (make-hash-table))))
            (let* ((hop1-secs (let ((xs '()))
                                (hash-for-each (lambda (k v) (set! xs (cons (cons k v) xs))) hop1-bonus)
                                (c4-stable-sort xs (lambda (a b) (fx> (cdr a) (cdr b))))))
                   (sib-secs  (let ((xs '()))
                                (hash-for-each (lambda (k v) (when (fx>= v 333) (set! xs (cons (cons k v) xs)))) sib-bonus)
                                (c4-stable-sort xs (lambda (a b) (fx> (cdr a) (cdr b))))))
                   (top1-sc top1-sc-all)
                   (sib-reserve (if (and hop1? (pair? sib-secs) (fx>= top-s 5)) 1 0))
                   (hop1-reserve (cond ((not (and hop1? (pair? hop1-secs))) 0)
                                       ((and (fx>= top-s 6) (pair? (cdr hop1-secs))) 2)
                                       ((fx>= top-s 4) 1) (else 0)))
                   (direct-slots (max 2 (fx- top-s (fx+ hop1-reserve sib-reserve))))
                   (seen-sk (make-hash-table)) (doc-cnt (make-hash-table))
                   (hop1-picked '()) (picked '())
                   (pick-one! (lambda (pr)
                                (let* ((sk (car pr)) (s (hash-ref sht sk #f))
                                       (d (and s (ics-org-fold-section-doc-id s))))
                                  (when (and s (not (hash-key? seen-sk sk)))
                                    (hash-put! seen-sk sk #t)
                                    (when d (hash-put! doc-cnt d (fx+ 1 (hash-ref doc-cnt d 0))))
                                    (set! picked (cons pr picked)))))))
              (for-each (lambda (pr)
                          (let* ((sk (car pr)) (sc (cdr pr)) (sec (hash-ref sht sk #f))
                                 (did (and sec (ics-org-fold-section-doc-id sec)))
                                 (cnt (if did (hash-ref doc-cnt did 0) 99)))
                            (when (and did (fx< (length picked) direct-slots)
                                       (or (and (fx= cnt 0) (fx>= (fx* sc 100) (fx* top1-sc 35)))
                                           (and (fx= cnt 1) (fx>= (fx* sc 100) (fx* top1-sc 65)))))
                              (pick-one! pr))))
                        direct-secs)
              (for-each (lambda (pr) (when (fx< (length picked) direct-slots) (pick-one! pr))) direct-secs)
              (when (and (fx> sib-reserve 0) (pair? sib-secs) (fx< (length picked) top-s))
                (let lp-sib ((xs sib-secs))
                  (when (and (pair? xs) (fx< (length picked) top-s))
                    (let ((sk (caar xs)))
                      (if (hash-key? seen-sk sk) (lp-sib (cdr xs))
                          (pick-one! (cons sk (max 1 (fxquotient (fx* top1-sc 52) 100)))))))))
              (for-each (lambda (pr)
                          (let* ((sec (hash-ref sht (car pr) #f))
                                 (did (and sec (ics-org-fold-section-doc-id sec))))
                            (when (and did (fx= (hash-ref doc-cnt did 0) 0) (fx< (length picked) top-s))
                              (let ((scaled (cons (car pr) (max 1 (fxquotient (fx* top1-sc 48) 100)))))
                                (set! hop1-picked (cons scaled hop1-picked)) (pick-one! scaled)))))
                        hop1-secs)
              (for-each (lambda (pr)
                          (when (and (fx< (length picked) top-s) (fx>= (cdr pr) 400))
                            (let ((scaled (cons (car pr) (max 1 (fxquotient (fx* top1-sc 40) 100)))))
                              (set! hop1-picked (cons scaled hop1-picked)) (pick-one! scaled))))
                        hop1-secs)
              (for-each (lambda (pr) (when (fx< (length picked) top-s) (pick-one! pr))) direct-secs)
              (let* ((chosen-secs (reverse picked))
                     (hop1-d-res (min (length hop1-picked) (if (fx>= top-d 4) 2 1)))
                     (hop1-d-cap (max 1 (fx- top-d hop1-d-res)))
                     (doc-ord '()) (doc-seen (make-hash-table))
                     (add-docs! (lambda (lst cap)
                                  (for-each (lambda (pr)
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
       (st : ics-unified-org-fold-store) (question : :string)
       top-docs: (top-d : :fixnum := 4) top-secs: (top-s : :fixnum := 8) expand-1hop?: (hop1? : :boolean := #t))
  (let-values (((rdocs rsecs idf phs ancs _lin)
                (org-fold-route-with-lineage st question top-docs: top-d top-secs: top-s expand-1hop?: hop1?)))
    (values rdocs rsecs idf phs ancs)))
