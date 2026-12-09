;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Bi-Temporal Causal Cone Assessment & Invalidation Predicates
;;; (`reasoning/temporal-causality/bitemporal-cone-eval.ss`).
;;; Extracted from `store.ss` to uphold the <= 800 LOC modularity ceiling.

(import (only-in :clan/poo/object .ref)
        (only-in :tao3k/agentic-ai-lab/modules/temporal-causality/time/func
                 agentic-ai-lab-temporal-compare)
        (only-in :tao3k/agentic-ai-lab/modules/temporal-causality/time/bitemporal-cone
                 agentic-ai-lab-bitemporal-mutation
                 agentic-ai-lab-bitemporal-cone-assess))

(export event-invalidates-since?
        assess-bitemporal-cone-events)

;;; Pure Bi-Temporal Causal Invalidation Predicate (`MarlinCausalBypass.lean`).
(def (event-invalidates-since? (sv : :fixnum) (sk : :fixnum)
                               (qv : :fixnum) (qk : :fixnum)
                               (ev-vt : :fixnum) (ev-kt : :fixnum))
  => :boolean
  (and (fx<= ev-vt qv)
       (fx<= ev-kt qk)
       (or (fx< sv ev-vt)
           (fx< sk ev-kt))))

(def (%dedup-sorted-strings (xs : :list)) => :list
  (let ((seen (make-hash-table)))
    (list-sort string<?
      (let lp ((r xs) (acc '()))
        (if (null? r)
          acc
          (let ((s (car r)))
            (if (or (not (string? s)) (hash-key? seen s))
              (lp (cdr r) acc)
              (begin (hash-put! seen s #t) (lp (cdr r) (cons s acc))))))))))

(def (%event->upstream-entry ev (idx : :fixnum)
                             canon-dep-key make-live-temporal-axes
                             normalize-temporal-modality
                             default-vt-dom default-kt-dom)
  (cond
   ((vector? ev)
    (let ((len (vector-length ev)))
      (if (fx>= len 9)
        (let* ((ek (vector-ref ev 0))
               (ev-vt (vector-ref ev 1))
               (ev-kt (vector-ref ev 2))
               (mid-raw (vector-ref ev 4))
               (mid (if (and (string? mid-raw) (fx> (string-length mid-raw) 0))
                      mid-raw (string-append "mut-" (number->string idx))))
               (vdom (vector-ref ev 5))
               (kdom (vector-ref ev 6))
               (vmod (vector-ref ev 7))
               (kmod (vector-ref ev 8)))
          (values ek mid
                  (make-live-temporal-axes (string-append "ax-" mid) ev-vt ev-kt vdom kdom vmod kmod)
                  (and (eq? vmod 'observed) (eq? kmod 'observed))))
        (let* ((ek (vector-ref ev 0))
               (ev-vt (vector-ref ev 1))
               (ev-kt (vector-ref ev 2))
               (mid (string-append "mut-" (number->string idx))))
          (values ek mid
                  (make-live-temporal-axes (string-append "ax-" mid) ev-vt ev-kt)
                  #t)))))
   ((hash-table? ev)
    (let* ((raw-k (or (hash-get ev "id") (hash-get ev "subject_key")))
           (ek (canon-dep-key raw-k))
           (vt-raw (hash-get ev "valid_time"))
           (kt-raw (hash-get ev "knowledge_time"))
           (ev-vt (if (fixnum? vt-raw) vt-raw 0))
           (ev-kt (if (fixnum? kt-raw) kt-raw 0))
           (mid-raw (or (hash-get ev "mutation_id") (hash-get ev "identity")))
           (mid (if (and (string? mid-raw) (fx> (string-length mid-raw) 0))
                  mid-raw (string-append "mut-" (number->string idx))))
           (vdom-raw (hash-get ev "valid_time_domain"))
           (kdom-raw (hash-get ev "knowledge_time_domain"))
           (vdom (if (and (string? vdom-raw) (fx> (string-length vdom-raw) 0)) vdom-raw default-vt-dom))
           (kdom (if (and (string? kdom-raw) (fx> (string-length kdom-raw) 0)) kdom-raw default-kt-dom))
           (vmod (normalize-temporal-modality (or (hash-get ev "valid_time_modality") (hash-get ev "modality"))))
           (kmod (normalize-temporal-modality (or (hash-get ev "knowledge_time_modality") (hash-get ev "modality")))))
      (values ek mid
              (make-live-temporal-axes (string-append "ax-" mid) ev-vt ev-kt vdom kdom vmod kmod)
              (and (eq? vmod 'observed) (eq? kmod 'observed)))))
   (else (values #f #f #f #f))))

(def (assess-bitemporal-cone-events (receipt-id : :string)
                                    dep-keys
                                    sealed-axes
                                    query-axes
                                    (events : :list)
                                    canon-dep-key
                                    make-live-temporal-axes
                                    temporal-axes->hash
                                    normalize-temporal-modality
                                    default-vt-dom
                                    default-kt-dom)
  (let* ((ordered-deps (%dedup-sorted-strings (map canon-dep-key dep-keys)))
         (cut-cv (agentic-ai-lab-temporal-compare
                   (.ref sealed-axes 'event-instant)
                   (.ref query-axes 'event-instant)))
         (cut-ck (agentic-ai-lab-temporal-compare
                   (.ref sealed-axes 'ingress-instant)
                   (.ref query-axes 'ingress-instant)))
         (cut-uncertain? (if (or (memq cut-cv '(incomparable unknown))
                                 (memq cut-ck '(incomparable unknown)))
                           #t #f)))
    (let loop ((rest events :- :list) (idx 0 :- :fixnum) (obs-muts '()) (unobs-hits '()))
      (if (null? rest)
        (let* ((rcpt (agentic-ai-lab-bitemporal-cone-assess
                       receipt-id ordered-deps sealed-axes query-axes obs-muts))
               (up-inv (.ref rcpt 'invalidating-mutation-ids))
               (up-unc (.ref rcpt 'incomparable-or-unknown?))
               (inv-ids (%dedup-sorted-strings (append up-inv unobs-hits)))
               (unc? (or up-unc cut-uncertain? (pair? unobs-hits)))
               (dirty? (or (.ref rcpt 'cone-dirty?) unc? (pair? inv-ids))))
          (hash ("kind" (symbol->string (.ref rcpt 'kind)))
                ("identity" (.ref rcpt 'identity))
                ("semantic_digest" (.ref rcpt 'semantic-digest))
                ("sealed_axes" (temporal-axes->hash sealed-axes))
                ("query_axes" (temporal-axes->hash query-axes))
                ("dependency_subjects" (.ref rcpt 'dependency-subjects))
                ("invalidating_mutation_ids" inv-ids)
                ("cone_dirty" dirty?)
                ("incomparable_or_unknown" unc?)
                ("runtime_executed" (.ref rcpt 'runtime-executed?))))
        (let-values (((ek mid maxes obs?)
                      (%event->upstream-entry (car rest) idx
                        canon-dep-key make-live-temporal-axes
                        normalize-temporal-modality default-vt-dom default-kt-dom)))
          (cond
           ((and (string? ek) (fx> (string-length ek) 0) maxes obs?)
            (loop (cdr rest) (fx+ idx 1)
                  (cons (agentic-ai-lab-bitemporal-mutation mid ek maxes) obs-muts)
                  unobs-hits))
           ((and (string? ek) (member ek ordered-deps) maxes (not obs?))
            (loop (cdr rest) (fx+ idx 1) obs-muts (cons mid unobs-hits)))
           (else
            (loop (cdr rest) (fx+ idx 1) obs-muts unobs-hits))))))))
