;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Score/Owner/Descriptor Vector Builders, Sorting, Prefetch Advise, and
;;; Ownership-Drift Audit Helpers (`runtime/wavefront/temporal-scope-slot-helpers.ss`).
;;;
;;; Extracted from `runtime/wavefront/temporal-scope-slot-ops.ss` under Vyzo `26.02`
;;; modularization; re-exported transparently by `temporal-scope-slot-ops.ss`.
;;; Pure Gerbil Scheme: ZERO C/FFI, ZERO raw I/O, ZERO raw mutexes.

(import :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
        :tao3k/kontinuum/std/lease/expert-base-core-and-ascent-policy
        :tao3k/kontinuum/std/lease/temporal-scope-expert-quota
        (only-in :tao3k/kontinuum/std/lease/slab-residency-single-cb-closure
                 slab-slot-owner-sync-keep?)
        "device-program.ss"
        "pre-wired-transient-staging.ss"
        "pre-wired-expert-slab-driver.ss"
        "expert-slab-hot-reload.ss")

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
  temporal-scope-advise-bound-layer!
  temporal-scope-desc-equal?
  temporal-scope-reconcile-key-hashes
  temporal-scope-seed-footprint-layers!
  temporal-scope-sync-layer-owners!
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
         (cap    (vector-length slots))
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
       (desired-per-layer : :vector)
       (max-per-layer : :fixnum := 6)) => :void
  (when (fx> max-per-layer 0)
    (let ((pool (:- (pre-wired-expert-slab-driver-pool drv) pre-wired-pool-state))
          (prog (pre-wired-expert-slab-driver-prog drv))
          (lays (pre-wired-expert-slab-driver-layers drv)))
      (do ((l 0 (fx+ l 1))) ((fx>= l n-layers))
        (let* ((e2s (:- (vector-ref (pre-wired-pool-state-e2s-vec pool) l) :s32vector))
               (lay (:- (vector-ref lays l) pre-wired-slab-layer))
               (gp  (pre-wired-slab-layer-gu-path lay)) (gb (pre-wired-slab-layer-gu-base-off lay)) (gs (pre-wired-slab-layer-gu-stride lay))
               (sp? (pre-wired-slab-layer-split-gu? lay)) (up (pre-wired-slab-layer-up-path lay)) (ub (pre-wired-slab-layer-up-base-off lay)) (us (pre-wired-slab-layer-up-stride lay))
               (dp  (pre-wired-slab-layer-dn-path lay)) (db (pre-wired-slab-layer-dn-base-off lay)) (ds (pre-wired-slab-layer-dn-stride lay)))
          (let lp ((xs (:- (vector-ref desired-per-layer l) :list)) (k 0))
            (when (and (pair? xs) (fx< k max-per-layer))
              (let ((eid (:- (vector-ref (car xs) 0) :fixnum)))
                (if (fx< (s32vector-ref e2s eid) 0)
                  (begin
                    (gpu-prog-advise-file-range! prog gp (nd11-slice-byte-off gb eid gs) gs)
                    (when sp? (gpu-prog-advise-file-range! prog up (nd11-slice-byte-off ub eid us) us))
                    (gpu-prog-advise-file-range! prog dp (nd11-slice-byte-off db eid ds) ds)
                    (lp (cdr xs) (fx+ k 1)))
                  (lp (cdr xs) k)))))))))
  (void))

;; Bind-matched 3-tensor `MADV_WILLNEED` for ONLY the exact `bind-plans` bound on
;; layer `l`, capped by `adv-cap` (Lean 4 `DHT-9`: zero unbound or over-RAM sync I/O).
(def (temporal-scope-advise-bound-layer!
       prog (lay : pre-wired-slab-layer) (bind-plans : :list) (adv-cap : :fixnum)) => :fixnum
  (if (or (fx<= adv-cap 0) (null? bind-plans))
    0
    (let ((gp  (pre-wired-slab-layer-gu-path lay)) (gb (pre-wired-slab-layer-gu-base-off lay)) (gs (pre-wired-slab-layer-gu-stride lay))
          (sp? (pre-wired-slab-layer-split-gu? lay)) (up (pre-wired-slab-layer-up-path lay)) (ub (pre-wired-slab-layer-up-base-off lay)) (us (pre-wired-slab-layer-up-stride lay))
          (dp  (pre-wired-slab-layer-dn-path lay)) (db (pre-wired-slab-layer-dn-base-off lay)) (ds (pre-wired-slab-layer-dn-stride lay)))
      (let lp ((xs bind-plans) (k 0))
        (if (or (null? xs) (fx>= k adv-cap))
          k
          (let ((eid (:- (caar xs) :fixnum)))
            (gpu-prog-advise-file-range! prog gp (nd11-slice-byte-off gb eid gs) gs)
            (when sp? (gpu-prog-advise-file-range! prog up (nd11-slice-byte-off ub eid us) us))
            (gpu-prog-advise-file-range! prog dp (nd11-slice-byte-off db eid ds) ds)
            (lp (cdr xs) (fx+ k 1))))))))

;; Exact structural equality on `temporal-scope-descriptor` so no-op upserts
;; never spuriously dirty the `DHT-10` reconcile direct path.
(def (temporal-scope-desc-equal?
       (a : temporal-scope-descriptor) (b : temporal-scope-descriptor)) => :boolean
  (using ((x a :- temporal-scope-descriptor) (y b :- temporal-scope-descriptor))
    (and (string=? x.scope-id y.scope-id)
         (eq? x.scope-kind y.scope-kind)
         (= x.tenant-hash y.tenant-hash)
         (fx= x.corpus-epoch y.corpus-epoch)
         (fx= x.branch-id y.branch-id)
         (fx= x.authority y.authority)
         (fx= x.gql-hop y.gql-hop)
         (fx= x.c4-rank y.c4-rank)
         (fx= x.turn-age y.turn-age)
         (fx= x.valid-start y.valid-start)
         (fx= x.valid-end y.valid-end)
         (eq? x.closed? y.closed?)
         (eq? x.defeated? y.defeated?)
         (eq? x.shadowed? y.shadowed?)
         (fx= x.demand-slots y.demand-slots)
         (equal? x.tags y.tags)
         (equal? x.source-ids y.source-ids))))

;; 2x31-bit deterministic key hash for `DHT-10` same-cut reconcile direct path.
(def (temporal-scope-reconcile-key-hashes
       (req-tenant : :integer) (req-epoch : :fixnum) (req-branch : :fixnum)
       (query-vt : :fixnum) (lead-vt : :fixnum)
       (depends-on-edges : :list) (conflict-edges : :list))
  (let* ((m   #x7fffffff)
         (mix (lambda (h v) (bitwise-and (fx+ (fx* h 16777619) (bitwise-and v m)) m)))
         (h1  (mix (mix (mix (mix (mix 216613626 (bitwise-and req-tenant m)) req-epoch) req-branch) query-vt) lead-vt))
         (h2  (mix (mix (mix (mix 374761393 (bitwise-and (arithmetic-shift req-tenant -31) m)) query-vt) req-epoch) lead-vt)))
    (for-each
      (lambda (e)
        (let ((eh (equal?-hash e)))
          (set! h1 (mix h1 eh))
          (set! h2 (mix h2 (fx+ eh 31)))))
      depends-on-edges)
    (for-each
      (lambda (e)
        (let ((eh (equal?-hash e)))
          (set! h1 (mix h1 (fx+ eh 97)))
          (set! h2 (mix h2 eh))))
      conflict-edges)
    (values h1 h2)))

(def (temporal-scope-seed-footprint-layers!
       (dst-v : :vector) (src-v : :vector)
       (n-layers : :fixnum) (n-experts : :fixnum) (scale : :fixnum)) => :void
  (let ((nl (fxmin n-layers (vector-length src-v))) (sc (fxmax 1 scale)))
    (do ((l 0 (fx+ l 1))) ((fx>= l nl))
      (let ((dst (:- (vector-ref dst-v l) :s32vector))
            (src (vector-ref src-v l)))
        (cond
          ((s32vector? src)
           (let ((E (fxmin n-experts (s32vector-length (:- src :s32vector)))))
             (do ((e 0 (fx+ e 1))) ((fx>= e E))
               (let ((v (s32vector-ref (:- src :s32vector) e)))
                 (when (fx> v 0)
                   (s32vector-set! dst e (fxmin 1000000 (fx+ (s32vector-ref dst e) (fx* v sc)))))))))
          ((list? src)
           (for-each
             (lambda (item)
               (let* ((eid (if (pair? item) (:- (car item) :fixnum) (:- item :fixnum)))
                      (wt  (if (pair? item) (fxmax 1 (:- (cdr item) :fixnum)) 8)))
                 (when (and (fx>= eid 0) (fx< eid n-experts))
                   (s32vector-set! dst eid (fxmin 1000000 (fx+ (s32vector-ref dst eid) (fx* wt sc)))))))
             src))))))
  (void))

;; Single-authority O(cap) slot-owner sync (Lean 4 `DHT-8b`): clears stale dynamic-scope
;; owners on Default-Core (`sl < dcap`) and empty slots (`eid < 0`) and rebuilds `oc-ht`
;; so `ownership-drift == 0` holds across rebalances and upstream pre-mount unbinds.
(def (temporal-scope-sync-layer-owners!
       (slots : :vector) (ov : :vector) oc-ht
       (dcap : :fixnum) (cap : :fixnum)) => :void
  (hash-clear! oc-ht)
  (do ((sl 0 (fx+ sl 1))) ((fx>= sl cap))
    (let* ((eid (pre-wired-pool-slot-expert-id (:- (vector-ref slots sl) pre-wired-pool-slot)))
           (ow  (vector-ref ov sl)))
      (if (slab-slot-owner-sync-keep? (fx>= sl dcap) (fx>= eid 0) (string? ow))
        (hash-put! oc-ht ow (fx+ (hash-ref oc-ht ow 0) 1))
        (when ow (vector-set! ov sl #f)))))
  (void))

;; Returns `(values def-live tot-live bloat-inc drift-inc)`.
(def (temporal-scope-audit-layer-state
       (slots : :vector) (ov : :vector) oc-ht
       (dcap : :fixnum) (cap : :fixnum) (tot-q : :fixnum))
  (let ((def-live 0) (tot-live 0) (drift 0) (chk-cnt (make-hash-table)))
    (do ((sl 0 (fx+ sl 1))) ((fx>= sl cap))
      (let* ((eid (pre-wired-pool-slot-expert-id (:- (vector-ref slots sl) pre-wired-pool-slot)))
             (ow  (vector-ref ov sl)))
        (if (fx>= eid 0)
          (begin
            (set! tot-live (fx+ tot-live 1))
            (when (fx< sl dcap) (set! def-live (fx+ def-live 1)))
            (when (and (fx>= sl dcap) (string? ow))
              (hash-put! chk-cnt ow (fx+ (hash-ref chk-cnt ow 0) 1))))
          (when (and (fx>= sl dcap) (string? ow))
            (set! drift (fx+ drift 1))))))
    (hash-for-each (lambda (sid c) (unless (fx= c (hash-ref oc-ht sid 0)) (set! drift (fx+ drift 1)))) chk-cnt)
    (hash-for-each (lambda (sid c) (unless (fx= c (hash-ref chk-cnt sid 0)) (set! drift (fx+ drift 1)))) oc-ht)
    (values def-live tot-live (if (or (fx> tot-live cap) (fx> (fx+ dcap tot-q) cap)) 1 0) drift)))
