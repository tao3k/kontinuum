;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Batched Tier-1 Dynamic Slot Operations, Front-Loaded Cross-Layer
;;; `MADV_WILLNEED` Prefetching, and Ownership-Drift Auditing for the Unified
;;; Temporal-Scope Expert Scheduler (`runtime/decode/temporal-scope-slot-ops.ss`).
;;;
;;; Pure Gerbil Scheme: ZERO C/FFI, ZERO raw I/O, ZERO raw mutexes, `GLOBAL_SCC = 0`.

(import :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
        :tao3k/kontinuum/std/lease/expert-base-core-and-ascent-policy
        :tao3k/kontinuum/std/lease/temporal-scope-expert-quota
        "device-program.ss"
        "pre-wired-transient-staging.ss"
        "pre-wired-expert-slab-driver.ss"
        "expert-lazy-loader.ss")

(export
  temporal-scope-make-layer-score-vecs
  temporal-scope-make-slot-owner-vecs
  temporal-scope-make-layer-ht-vec
  temporal-scope-owned-cnt-adj!
  temporal-scope-set-slot-owner-vecs!
  temporal-scope-clone-desc-flags
  temporal-scope-sort-active-desc
  temporal-scope-sort-evict-cands
  temporal-scope-stage-unbind-slot!
  temporal-scope-stage-bind-slot!
  temporal-scope-prefill-advise-missing!
  temporal-scope-audit-layer-state)

(declare (block) (standard-bindings) (extended-bindings))

(def (temporal-scope-make-layer-score-vecs (nl : :fixnum) (E : :fixnum)) => :vector
  (let ((v (make-vector nl #f)))
    (do ((l 0 (fx+ l 1))) ((fx>= l nl) v) (vector-set! v l (make-s32vector E 0)))))

(def (temporal-scope-make-slot-owner-vecs (nl : :fixnum) (cap : :fixnum)) => :vector
  (let ((v (make-vector nl #f)))
    (do ((l 0 (fx+ l 1))) ((fx>= l nl) v) (vector-set! v l (make-vector cap #f)))))

(def (temporal-scope-make-layer-ht-vec (nl : :fixnum) (eq-ht? : :boolean)) => :vector
  (let ((v (make-vector nl #f)))
    (do ((l 0 (fx+ l 1))) ((fx>= l nl) v)
      (vector-set! v l (if eq-ht? (make-hash-table-eq) (make-hash-table))))))

(def (temporal-scope-owned-cnt-adj! oc-ht sid (delta : :fixnum)) => :void
  (when (string? sid)
    (let ((nv (fx+ (hash-ref oc-ht sid 0) delta)))
      (if (fx> nv 0) (hash-put! oc-ht sid nv) (hash-remove! oc-ht sid))))
  (void))

(def (temporal-scope-set-slot-owner-vecs!
       (slot-owner-vec : :vector) (owned-cnt-vec : :vector)
       (l : :fixnum) (sl : :fixnum) new-sid) => :void
  (let* ((ov    (:- (vector-ref slot-owner-vec l) :vector))
         (oc-ht (vector-ref owned-cnt-vec l))
         (old   (vector-ref ov sl)))
    (unless (equal? old new-sid)
      (temporal-scope-owned-cnt-adj! oc-ht old -1)
      (vector-set! ov sl new-sid)
      (temporal-scope-owned-cnt-adj! oc-ht new-sid 1)))
  (void))

(def (temporal-scope-clone-desc-flags
       (d : temporal-scope-descriptor)
       (closed? : :boolean) (defeated? : :boolean) (shadowed? : :boolean))
  => temporal-scope-descriptor
  (using (x d :- temporal-scope-descriptor)
    (make-temporal-scope-descriptor
      x.scope-id x.scope-kind x.tenant-hash x.corpus-epoch x.branch-id
      x.authority x.gql-hop x.c4-rank x.turn-age x.valid-start x.valid-end
      closed? defeated? shadowed? x.demand-slots x.tags x.source-ids)))

(def (temporal-scope-sort-active-desc (xs : :list)) => :list
  (let lp ((r xs) (acc '()))
    (if (null? r)
      acc
      (lp (cdr r)
          (let ins ((it (car r)) (ys acc))
            (if (or (null? ys)
                    (let ((w1 (temporal-scope-quota-entry-effective-weight (:- (car it) temporal-scope-quota-entry)))
                          (w2 (temporal-scope-quota-entry-effective-weight (:- (caar ys) temporal-scope-quota-entry))))
                      (or (fx> w1 w2)
                          (and (fx= w1 w2)
                               (string<? (temporal-scope-quota-entry-scope-id (:- (car it) temporal-scope-quota-entry))
                                         (temporal-scope-quota-entry-scope-id (:- (caar ys) temporal-scope-quota-entry)))))))
              (cons it ys)
              (cons (car ys) (ins it (cdr ys)))))))))

(def (temporal-scope-sort-evict-cands (xs : :list)) => :list
  (let lp ((r xs) (acc '()))
    (if (null? r)
      acc
      (lp (cdr r)
          (let ins ((it (car r)) (ys acc))
            (if (or (null? ys)
                    (temporal-scope-evict-priority-before?
                      (:- (vector-ref it 1) :fixnum) (:- (vector-ref it 2) :fixnum)
                      (:- (vector-ref it 3) :fixnum) (:- (vector-ref it 4) :fixnum)
                      (:- (vector-ref (car ys) 1) :fixnum) (:- (vector-ref (car ys) 2) :fixnum)
                      (:- (vector-ref (car ys) 3) :fixnum) (:- (vector-ref (car ys) 4) :fixnum)))
              (cons it ys)
              (cons (car ys) (ins it (cdr ys)))))))))

(def (temporal-scope-stage-unbind-slot!
       (drv : pre-wired-expert-slab-driver)
       (slot-owner-vec : :vector) (owned-cnt-vec : :vector)
       (l : :fixnum) (slot-idx : :fixnum)) => :boolean
  (let* ((pool   (:- (pre-wired-expert-slab-driver-pool drv) pre-wired-pool-state))
         (stg    (:- (pre-wired-expert-slab-driver-staging drv) pre-wired-transient-staging))
         (slots  (:- (vector-ref (pre-wired-pool-state-layers-vec pool) l) :vector))
         (e2s    (:- (vector-ref (pre-wired-pool-state-e2s-vec pool) l) :s32vector))
         (live-v (pre-wired-transient-staging-layer-live-hot stg))
         (hcnts  (pre-wired-pool-state-hot-counts pool))
         (sl     (:- (vector-ref slots slot-idx) pre-wired-pool-slot))
         (eid    (pre-wired-pool-slot-expert-id sl)))
    (and (fx>= eid 0)
         (begin
           (s32vector-set! e2s eid -1)
           (set! (pre-wired-pool-slot-expert-id sl) -1)
           (set! (pre-wired-pool-slot-freq sl) 0)
           (set! (pre-wired-pool-slot-hot? sl) #f)
           (temporal-scope-set-slot-owner-vecs! slot-owner-vec owned-cnt-vec l slot-idx #f)
           (let ((nlive (fxmax 0 (fx- (s32vector-ref live-v l) 1))))
             (s32vector-set! live-v l nlive)
             (s32vector-set! hcnts l nlive))
           #t))))

(def (temporal-scope-stage-bind-slot!
       (drv : pre-wired-expert-slab-driver)
       (slot-owner-vec : :vector) (owned-cnt-vec : :vector)
       (l : :fixnum) (slot-idx : :fixnum)
       (eid : :fixnum) (init-freq : :fixnum) (owner-sid : :string)) => :boolean
  (let* ((pool   (:- (pre-wired-expert-slab-driver-pool drv) pre-wired-pool-state))
         (stg    (:- (pre-wired-expert-slab-driver-staging drv) pre-wired-transient-staging))
         (slots  (:- (vector-ref (pre-wired-pool-state-layers-vec pool) l) :vector))
         (e2s    (:- (vector-ref (pre-wired-pool-state-e2s-vec pool) l) :s32vector))
         (cap    (pre-wired-pool-state-cap-per-layer pool))
         (live-v (pre-wired-transient-staging-layer-live-hot stg))
         (hcnts  (pre-wired-pool-state-hot-counts pool))
         (sl     (:- (vector-ref slots slot-idx) pre-wired-pool-slot)))
    (and (fx< (pre-wired-pool-slot-expert-id sl) 0)
         (fx< (s32vector-ref e2s eid) 0)
         (let ((tk (fx+ (pre-wired-pool-state-tick-counter pool) 1)))
           (set! (pre-wired-pool-state-tick-counter pool) tk)
           (set! (pre-wired-pool-slot-expert-id sl) eid)
           (set! (pre-wired-pool-slot-freq sl) (fxmax 2 (fxmin 32 init-freq)))
           (set! (pre-wired-pool-slot-last-used-tick sl) tk)
           (set! (pre-wired-pool-slot-hot? sl) #t)
           (s32vector-set! e2s eid slot-idx)
           (temporal-scope-set-slot-owner-vecs! slot-owner-vec owned-cnt-vec l slot-idx owner-sid)
           (let ((nlive (fxmin cap (fx+ (s32vector-ref live-v l) 1))))
             (s32vector-set! live-v l nlive)
             (s32vector-set! hcnts l nlive))
           (set! (pre-wired-transient-staging-hot-core-fills stg)
             (fx+ (pre-wired-transient-staging-hot-core-fills stg) 1))
           #t))))

(def (temporal-scope-prefill-advise-missing!
       (drv : pre-wired-expert-slab-driver) (n-layers : :fixnum)
       (desired-per-layer : :vector)) => :void
  (let ((pool (:- (pre-wired-expert-slab-driver-pool drv) pre-wired-pool-state))
        (prog (pre-wired-expert-slab-driver-prog drv))
        (lays (pre-wired-expert-slab-driver-layers drv)))
    (do ((l 0 (fx+ l 1))) ((fx>= l n-layers))
      (let* ((e2s (:- (vector-ref (pre-wired-pool-state-e2s-vec pool) l) :s32vector))
             (lay (:- (vector-ref lays l) pre-wired-slab-layer))
             (gp  (pre-wired-slab-layer-gu-path lay)) (gb (pre-wired-slab-layer-gu-base-off lay)) (gs (pre-wired-slab-layer-gu-stride lay))
             (dp  (pre-wired-slab-layer-dn-path lay)) (db (pre-wired-slab-layer-dn-base-off lay)) (ds (pre-wired-slab-layer-dn-stride lay)))
        (for-each
          (lambda (dv)
            (let ((eid (:- (vector-ref dv 0) :fixnum)))
              (when (fx< (s32vector-ref e2s eid) 0)
                (gpu-prog-advise-file-range! prog gp (nd11-slice-byte-off gb eid gs) gs)
                (gpu-prog-advise-file-range! prog dp (nd11-slice-byte-off db eid ds) ds))))
          (:- (vector-ref desired-per-layer l) :list)))))
  (void))

;; Returns `(values def-live tot-live bloat-inc drift-inc)`.
(def (temporal-scope-audit-layer-state
       (slots : :vector) (ov : :vector) oc-ht
       (dcap : :fixnum) (cap : :fixnum) (tot-q : :fixnum))
  (let ((def-live 0) (tot-live 0) (drift 0) (chk-cnt (make-hash-table)))
    (do ((sl 0 (fx+ sl 1))) ((fx>= sl cap))
      (let ((eid (pre-wired-pool-slot-expert-id (:- (vector-ref slots sl) pre-wired-pool-slot)))
            (ow  (vector-ref ov sl)))
        (if (fx>= eid 0)
          (begin (set! tot-live (fx+ tot-live 1))
                 (when (fx< sl dcap) (set! def-live (fx+ def-live 1)))
                 (when (string? ow) (hash-put! chk-cnt ow (fx+ (hash-ref chk-cnt ow 0) 1))))
          (when ow (set! drift (fx+ drift 1))))))
    (hash-for-each (lambda (sid c) (unless (fx= c (hash-ref oc-ht sid 0)) (set! drift (fx+ drift 1)))) chk-cnt)
    (hash-for-each (lambda (sid c) (unless (fx= c (hash-ref chk-cnt sid 0)) (set! drift (fx+ drift 1)))) oc-ht)
    (values def-live tot-live (if (or (fx> tot-live cap) (fx> (fx+ dcap tot-q) cap)) 1 0) drift)))
