;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme Temporal-Scope Layer Footprint Capture, EWMA Delta Accumulation,
;;; Desired/Ascent Input Construction, & Over-Quota Victim Collection
;;; (`runtime/wavefront/temporal-scope-footprint-ops.ss`).
;;;
;;; Strictly pure Gerbil Scheme + POO/MOP: ZERO C/FFI, ZERO raw I/O, ZERO raw mutexes.

(import :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
        :tao3k/kontinuum/std/lease/expert-base-core-and-ascent-policy
        :tao3k/kontinuum/std/lease/online-expert-residency-convergence
        :tao3k/kontinuum/std/lease/temporal-scope-expert-quota
        "pre-wired-transient-staging.ss"
        "expert-overlay-loader.ss"
        "temporal-scope-slot-ops.ss")

(export
  temporal-scope-capture-layer-snaps!
  temporal-scope-accumulate-entry-deltas!
  temporal-scope-build-desired-and-ascent!
  temporal-scope-collect-overquota-cands!)

(declare (block) (standard-bindings) (extended-bindings))

;; Snapshot per-layer slot frequencies, wave-touch counts, and ghost frequencies
;; at turn start for exact delta attribution on turn commit.
(def (temporal-scope-capture-layer-snaps!
       (pool : pre-wired-pool-state) (stg : pre-wired-transient-staging)
       (n-layers : :fixnum) (n-experts : :fixnum)
       (sf-snaps : :vector) (wt-snaps : :vector) (gf-snaps : :vector)) => :void
  (let ((wtcv (pre-wired-transient-staging-wave-touch-cnt-vec stg))
        (gfv  (pre-wired-transient-staging-ghost-freq-vec stg)))
    (pre-wired-transient-reset-prefill-hist! stg)
    (do ((l 0 (fx+ l 1))) ((fx>= l n-layers))
      (let ((sf-snap (:- (vector-ref sf-snaps l) :s32vector))
            (wt-snap (:- (vector-ref wt-snaps l) :s32vector))
            (gf-snap (:- (vector-ref gf-snaps l) :s32vector))
            (wtc     (:- (vector-ref wtcv l) :s32vector))
            (gfv-l   (:- (vector-ref gfv l) :s32vector))
            (slots   (:- (vector-ref (pre-wired-pool-state-layers-vec pool) l) :vector)))
        (do ((e 0 (fx+ e 1))) ((fx>= e n-experts))
          (s32vector-set! sf-snap e 0)
          (s32vector-set! wt-snap e (s32vector-ref wtc e))
          (s32vector-set! gf-snap e (s32vector-ref gfv-l e)))
        (do ((sl 0 (fx+ sl 1))) ((fx>= sl (vector-length slots)))
          (let* ((psl (:- (vector-ref slots sl) pre-wired-pool-slot))
                 (eid (pre-wired-pool-slot-expert-id psl)))
            (when (and (fx>= eid 0) (fx< eid n-experts))
              (s32vector-set! sf-snap eid (pre-wired-pool-slot-freq psl))))))))
  (void))

;; Accumulate per-layer EWMA routing, prefill-hist, ghost-freq, and slot-freq
;; deltas into one scope entry's `dst-v` (`vector(L)` of `s32vector(E)`).
;; Returns total non-zero delta updates written.
(def (temporal-scope-accumulate-entry-deltas!
       (pool : pre-wired-pool-state) (stg : pre-wired-transient-staging)
       (n-layers : :fixnum) (n-experts : :fixnum)
       (sf-snaps : :vector) (wt-snaps : :vector) (gf-snaps : :vector)
       (dst-v : :vector)) => :fixnum
  (let ((pfv  (pre-wired-transient-staging-prefill-hist-vec stg))
        (wtcv (pre-wired-transient-staging-wave-touch-cnt-vec stg))
        (gfv  (pre-wired-transient-staging-ghost-freq-vec stg))
        (tot  0))
    (do ((l 0 (fx+ l 1))) ((fx>= l n-layers) tot)
      (let ((dst     (:- (vector-ref dst-v l) :s32vector))
            (pf-l    (:- (vector-ref pfv l) :s32vector))
            (wtc     (:- (vector-ref wtcv l) :s32vector))
            (gfv-l   (:- (vector-ref gfv l) :s32vector))
            (sf-snap (:- (vector-ref sf-snaps l) :s32vector))
            (wt-snap (:- (vector-ref wt-snaps l) :s32vector))
            (gf-snap (:- (vector-ref gf-snaps l) :s32vector))
            (slots   (:- (vector-ref (pre-wired-pool-state-layers-vec pool) l) :vector)))
        (do ((e 0 (fx+ e 1))) ((fx>= e n-experts))
          (let* ((prev (s32vector-ref dst e))
                 (pf   (fxmin 4 (s32vector-ref pf-l e)))
                 (dwt  (fxmax 0 (fx- (s32vector-ref wtc e) (s32vector-ref wt-snap e))))
                 (dgf  (fxmax 0 (fx- (s32vector-ref gfv-l e) (s32vector-ref gf-snap e))))
                 (add  (fx+ pf (fx+ (fx* dwt 6) (fx* dgf 2)))))
            (when (or (fx> prev 0) (fx> add 0))
              (s32vector-set! dst e (fxmin 1000000 (fx+ (fxquotient (fx* prev 3) 4) add)))
              (when (fx> add 0) (set! tot (fx+ tot 1))))))
        (do ((sl 0 (fx+ sl 1))) ((fx>= sl (vector-length slots)))
          (let* ((psl (:- (vector-ref slots sl) pre-wired-pool-slot))
                 (eid (pre-wired-pool-slot-expert-id psl)))
            (when (and (fx>= eid 0) (fx< eid n-experts))
              (let ((df (fxmax 0 (fx- (pre-wired-pool-slot-freq psl) (s32vector-ref sf-snap eid)))))
                (when (fx> df 0)
                  (s32vector-set! dst eid (fxmin 1000000 (fx+ (s32vector-ref dst eid) (fx* df 3))))
                  (set! tot (fx+ tot 1)))))))))))

;; Construct per-layer heterogeneous-cap desired lists, update
;; `layer-desired-ht-vec`, and collect dynamic-only `:gerbil-ascent` arbitration sets.
;; Returns `(values desired-per-layer all-nodes pin-keys act-keys ret-keys)`.
(def (temporal-scope-build-desired-and-ascent!
       (pool : pre-wired-pool-state) pol qcache (dcap-v : :vector) evals
       (slot-owner-vec : :vector) (layer-owned-cnt-vec : :vector)
       (layer-desired-ht-vec : :vector)
       (act-pairs : :list) entry-scores-fn ret-ids-ht
       (n-layers : :fixnum) (n-experts : :fixnum)
       (comp-ep : :fixnum) (next-wp : :fixnum))
  (let ((desired-per-layer (make-vector n-layers '()))
        (node-seen (make-hash-table-eq))
        (all-nodes '()) (pin-keys '()) (act-keys '()) (ret-keys '()))
    (do ((l 0 (fx+ l 1))) ((fx>= l n-layers))
      (let* ((slots  (:- (vector-ref (pre-wired-pool-state-layers-vec pool) l) :vector))
             (cap-l  (vector-length slots))
             (dcap-l (:- (vector-ref dcap-v l) :fixnum))
             (ql-ht  (car (temporal-scope-per-layer-quota-map qcache pol cap-l dcap-l evals)))
             (ov     (:- (vector-ref slot-owner-vec l) :vector))
             (oc-ht  (vector-ref layer-owned-cnt-vec l))
             (def-ht (make-hash-table-eq)) (des-ht (make-hash-table-eq)) (des-ls '()))
        (temporal-scope-sync-layer-owners! slots ov oc-ht dcap-l cap-l)
        (do ((sl 0 (fx+ sl 1))) ((fx>= sl dcap-l))
          (let ((eid (pre-wired-pool-slot-expert-id (:- (vector-ref slots sl) pre-wired-pool-slot))))
            (when (fx>= eid 0) (hash-put! def-ht eid #t))))
        (for-each
          (lambda (pr)
            (let* ((qe  (:- (car pr) temporal-scope-quota-entry))
                   (sid (temporal-scope-quota-entry-scope-id qe))
                   (wt  (temporal-scope-quota-entry-effective-weight qe))
                   (q   (hash-ref ql-ht sid 0))
                   (scv (:- (vector-ref (entry-scores-fn (cdr pr)) l) :s32vector)))
              (when (fx> q 0)
                (let ((top-cands (expert-extract-top-candidates scv n-experts 1 (fxmin n-experts (fx+ q dcap-l))))
                      (taken 0))
                  (for-each
                    (lambda (cp)
                      (let ((eid (:- (car cp) :fixnum)) (sc (:- (cdr cp) :fixnum)))
                        (when (and (fx< taken q) (not (hash-ref def-ht eid #f)))
                          (set! taken (fx+ taken 1))
                          (unless (hash-ref des-ht eid #f)
                            (hash-put! des-ht eid (cons sid wt))
                            (set! des-ls (cons (vector eid sid wt sc) des-ls))))))
                    top-cands)))))
          act-pairs)
        (vector-set! desired-per-layer l (reverse des-ls))
        (vector-set! layer-desired-ht-vec l des-ht)
        (do ((sl dcap-l (fx+ sl 1))) ((fx>= sl cap-l))
          (let* ((psl (:- (vector-ref slots sl) pre-wired-pool-slot))
                 (eid (pre-wired-pool-slot-expert-id psl)))
            (when (fx>= eid 0)
              (let ((k (batched-layer-expert-key l eid)) (ow (vector-ref ov sl)))
                (unless (hash-key? node-seen k)
                  (hash-put! node-seen k #t) (set! all-nodes (cons k all-nodes)))
                (when (or (fx> (pre-wired-pool-slot-last-gpu-epoch psl) comp-ep)
                          (fx>= (pre-wired-pool-slot-pinned-wave-epoch psl) next-wp))
                  (set! pin-keys (cons k pin-keys)))
                (if (and (string? ow) (hash-ref ret-ids-ht ow #f))
                  (set! ret-keys (cons k ret-keys))
                  (when (hash-ref des-ht eid #f) (set! act-keys (cons k act-keys))))))))))
    (values desired-per-layer all-nodes pin-keys act-keys ret-keys)))

;; Scan dynamic slots `[dcap-l .. cap-l)` to count free slots,
;; compute total over-quota excess, and collect sorted evictable over-quota candidates.
;; Returns `(values free-dyn tot-excess oq-cands)`.
(def (temporal-scope-collect-overquota-cands!
       (slots : :vector) (ov : :vector) ql-ht w-by-id
       (l : :fixnum) (dcap-l : :fixnum) (cap-l : :fixnum)
       slot-evict-ok?)
  (let ((free-dyn 0) (tot-excess 0) (oq-cands '()) (owned-by-sid (make-hash-table)))
    (do ((sl dcap-l (fx+ sl 1))) ((fx>= sl cap-l))
      (let* ((psl (:- (vector-ref slots sl) pre-wired-pool-slot))
             (eid (pre-wired-pool-slot-expert-id psl)) (ow (vector-ref ov sl)))
        (if (fx< eid 0)
          (set! free-dyn (fx+ free-dyn 1))
          (when (string? ow)
            (hash-put! owned-by-sid ow (cons sl (hash-ref owned-by-sid ow '())))))))
    (hash-for-each
      (lambda (sid sl-list)
        (let ((excess (fx- (length sl-list) (hash-ref ql-ht sid 0))))
          (when (fx> excess 0)
            (set! tot-excess (fx+ tot-excess excess))
            (let ((cands '()))
              (for-each
                (lambda (sl)
                  (let* ((psl (:- (vector-ref slots sl) pre-wired-pool-slot))
                         (eid (pre-wired-pool-slot-expert-id psl))
                         (k   (batched-layer-expert-key l eid)))
                    (when (and (fx>= eid 0) (slot-evict-ok? sl psl l k dcap-l cap-l))
                      (set! cands (cons (vector sl 1 (hash-ref w-by-id sid 0)
                                                (pre-wired-pool-slot-freq psl)
                                                (pre-wired-pool-slot-last-used-tick psl))
                                        cands)))))
                sl-list)
              (let lp ((cs (temporal-scope-sort-evict-cands cands)) (r excess))
                (when (and (fx> r 0) (pair? cs))
                  (set! oq-cands (cons (car cs) oq-cands))
                  (lp (cdr cs) (fx- r 1))))))))
      owned-by-sid)
    (values free-dyn tot-excess oq-cands)))
