;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Batched Tier-1 Dynamic Slot Operations, Front-Loaded Cross-Layer
;;; `MADV_WILLNEED` Prefetching, Quiesced Shrink-Before-Grow Per-Layer Cap
;;; Rebalancing, Cross-Scope Intersection DefaultCore Refinement, and
;;; Ownership-Drift Auditing (`runtime/wavefront/temporal-scope-slot-ops.ss`).
;;;
;;; Pure Gerbil Scheme: ZERO C/FFI, ZERO raw I/O, ZERO raw mutexes, `GLOBAL_SCC = 0`.

(import (only-in :clan/poo/object .o .@ .mix)
        :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
        :tao3k/kontinuum/std/lease/expert-base-core-and-ascent-policy
        :tao3k/kontinuum/std/lease/temporal-scope-expert-quota
        :tao3k/kontinuum/std/lease/entropy-weighted-layer-quota
        (only-in :tao3k/kontinuum/std/lease/slab-residency-single-cb-closure
                 slab-slot-owner-sync-keep?)
        (only-in :tao3k/kontinuum/std/lease/online-expert-residency-convergence batched-layer-expert-key)
        "device-program.ss"
        (only-in "lumi-nocache-slab.ss" lumi-nocache-slab lumi-nocache-slab? lumi-nocache-slab-layer-caps)
        (only-in "wavefront-residency-algebra.ss"
                 ect-moe-rebalance-single-cb-floor-cap
                 ect-moe-reconcile-sync-bind-cap)
        "pre-wired-transient-staging.ss"
        "pre-wired-expert-slab-driver.ss"
        "expert-slab-hot-reload.ss"
        "expert-overlay-loader.ss")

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
  temporal-scope-reconcile-bind-layer!
  temporal-scope-audit-layer-state
  temporal-scope-layer-strides-vec
  temporal-scope-layer-caps-vec
  temporal-scope-compute-entropy-cap-plan
  temporal-scope-rebalance-pool-layer-caps!
  temporal-scope-refine-default-scope-layers!
  temporal-scope-record-layer-routing-deltas!
  temporal-scope-collect-cross-scope-defaults
  temporal-scope-advise-scheduled-layer!
  temporal-scope-per-layer-quota-map)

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

;; Bounded synchronous Tier-1 bind/swap pass for layer `l` (Lean 4 `DHT-7`):
;; binds at most `sync-cap` non-resident desired experts synchronously while all
;; excess desired experts rely on non-blocking 3-tensor `MADV_WILLNEED`.
;; Returns `(values bind-plans unbind-sl ff-inc sw-inc pri-u-inc)`.
(def (temporal-scope-reconcile-bind-layer!
       (drv : pre-wired-expert-slab-driver)
       (slot-owner-vec : :vector) (owned-cnt-vec : :vector)
       (l : :fixnum) (slots : :vector) (e2s : :s32vector) (ov : :vector)
       (des-ls : :list) des-ht retc-ht w-by-id
       (dcap-l : :fixnum) (cap-l : :fixnum) (sync-cap : :fixnum)
       slot-evict-ok? (init-unbind-sl : :list))
  (let ((bind-plans '()) (unbind-sl init-unbind-sl)
        (ff-inc 0) (sw-inc 0) (pri-u-inc 0) (sync-done 0))
    (for-each
      (lambda (dv)
        (let* ((eid (:- (vector-ref dv 0) :fixnum)) (sid (:- (vector-ref dv 1) :string))
               (wt  (:- (vector-ref dv 2) :fixnum)) (sc  (:- (vector-ref dv 3) :fixnum))
               (cur (s32vector-ref e2s eid))
               (ifq (fxmax 4 (fxmin 24 (fx+ 4 (fxquotient sc 4))))))
          (cond
            ((fx>= cur 0)
             (when (fx>= cur dcap-l)
               (temporal-scope-set-slot-owner-vecs! slot-owner-vec owned-cnt-vec l cur sid)))
            ((fx< sync-done sync-cap)
             (let ((fs (expert-find-free-t1-slot slots dcap-l cap-l '())))
               (if (fx>= fs dcap-l)
                 (when (temporal-scope-stage-bind-slot! drv slot-owner-vec owned-cnt-vec l fs eid ifq sid)
                   (set! bind-plans (cons (cons eid fs) bind-plans))
                   (set! ff-inc (fx+ ff-inc 1))
                   (set! sync-done (fx+ sync-done 1)))
                 (let ((vcands '()))
                   (do ((sl dcap-l (fx+ sl 1))) ((fx>= sl cap-l))
                     (let* ((psl (:- (vector-ref slots sl) pre-wired-pool-slot))
                            (ve  (pre-wired-pool-slot-expert-id psl)))
                       (when (fx>= ve 0)
                         (let ((k (batched-layer-expert-key l ve)))
                           (when (and (not (hash-ref des-ht ve #f)) (slot-evict-ok? sl psl l k dcap-l cap-l))
                             (let* ((ow   (vector-ref ov sl))
                                    (ow-w (if (string? ow) (hash-ref w-by-id ow 0) 0))
                                    (tier (cond ((hash-ref retc-ht k #f) 0) ((string? ow) 1) (else 2))))
                               (when (or (fx= tier 0) (not (string? ow)) (fx< ow-w wt))
                                 (set! vcands (cons (vector sl tier ow-w (pre-wired-pool-slot-freq psl)
                                                            (pre-wired-pool-slot-last-used-tick psl)) vcands)))))))))
                   (when (pair? vcands)
                     (let ((vs (:- (vector-ref (car (temporal-scope-sort-evict-cands vcands)) 0) :fixnum)))
                       (when (temporal-scope-stage-unbind-slot! drv slot-owner-vec owned-cnt-vec l vs)
                         (set! unbind-sl (cons vs unbind-sl)) (set! pri-u-inc (fx+ pri-u-inc 1))
                         (when (temporal-scope-stage-bind-slot! drv slot-owner-vec owned-cnt-vec l vs eid ifq sid)
                           (set! bind-plans (cons (cons eid vs) bind-plans))
                           (set! sw-inc (fx+ sw-inc 1))
                           (set! sync-done (fx+ sync-done 1)))))))))))))
      des-ls)
    (values bind-plans unbind-sl ff-inc sw-inc pri-u-inc)))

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

;; ============================================================================
;; Heterogeneous Per-Layer Cap Inspection, Entropy Plan & Shrink-Before-Grow
;; ============================================================================

(def (temporal-scope-layer-strides-vec (drv : pre-wired-expert-slab-driver)) => :vector
  (let* ((lays (pre-wired-expert-slab-driver-layers drv))
         (nl   (vector-length lays))
         (v    (make-vector nl 0)))
    (do ((l 0 (fx+ l 1))) ((fx>= l nl) v)
      (let ((lay (:- (vector-ref lays l) pre-wired-slab-layer)))
        (vector-set! v l (+ (pre-wired-slab-layer-gu-stride lay)
                            (pre-wired-slab-layer-up-stride lay)
                            (pre-wired-slab-layer-dn-stride lay)))))))

(def (temporal-scope-layer-caps-vec (drv : pre-wired-expert-slab-driver)) => :vector
  (let* ((pool (:- (pre-wired-expert-slab-driver-pool drv) pre-wired-pool-state))
         (nl   (pre-wired-pool-state-n-layers pool))
         (v    (make-vector nl 0)))
    (do ((l 0 (fx+ l 1))) ((fx>= l nl) v)
      (vector-set! v l (pre-wired-pool-layer-cap pool l)))))

;; Compute entropy-weighted heterogeneous per-layer cap plan via CLOS-MOP `policy`.
;; Returns `(values new-caps-or-#f entropies-q16-vec weights-vec wired-bytes budget-bytes)`.
(def (temporal-scope-compute-entropy-cap-plan
       (drv : pre-wired-expert-slab-driver) policy
       (layer-hists-vec : :vector) (layer-cold-vec : :s32vector)
       (total-budget-bytes : :integer))
  (let* ((pool    (:- (pre-wired-expert-slab-driver-pool drv) pre-wired-pool-state))
         (nl      (pre-wired-pool-state-n-layers pool))
         (E       (pre-wired-pool-state-n-experts pool))
         (tk      (pre-wired-pool-state-top-k pool))
         (strides (temporal-scope-layer-strides-vec drv))
         (ent-v   (make-vector nl 0))
         (wt-v    (make-vector nl 1)))
    (do ((l 0 (fx+ l 1))) ((fx>= l nl))
      (let* ((hv (:- (vector-ref layer-hists-vec l) :s32vector))
             (cm (s32vector-ref layer-cold-vec l))
             (hq (:- (layer-quota-policy-shannon-entropy-q16 policy hv) :fixnum))
             (wt (:- (layer-quota-policy-layer-weight policy hv cm) :fixnum)))
        (vector-set! ent-v l hq)
        (vector-set! wt-v l wt)))
    (let* ((base-cap (pre-wired-pool-state-cap-per-layer pool))
           (raw-flr  (:- (.@ policy min-layer-cap) :fixnum))
           (eff-flr  (ect-moe-rebalance-single-cb-floor-cap base-cap E raw-flr))
           (eff-pol  (if (fx> eff-flr raw-flr) (.mix (.o (min-layer-cap := eff-flr)) policy) policy))
           (nc       (layer-quota-policy-allocate-caps
                       eff-pol wt-v strides total-budget-bytes E tk)))
      (values nc ent-v wt-v
              (if (vector? nc) (:- (layer-quota-policy-wired-bytes eff-pol nc strides) :integer) 0)
              total-budget-bytes))))

;; Quiesced Two-Phase Shrink-Before-Grow Online Pool Rebalance (Lean 4 `Theorem ELQ-3`):
;;   - Phase A shrinks ALL layers with `new-cap < old-cap` FIRST (unbinds tail GPU slices,
;;     reclaims wired bytes, truncates `layers-vec[l]`, `slot-gu-wids`, `slot-dn-wids`,
;;     `slot-owner-vec[l]`, and `layer-victim-prio-vec[l]`).
;;   - Phase B grows ALL layers with `new-cap > old-cap` AFTER shrink completes so transient
;;     wired bytes NEVER exceed `total-budget-bytes`.
;; Returns `(values ok? shrink-layers grow-layers slots-freed slots-added)`.
(def (temporal-scope-rebalance-pool-layer-caps!
       (drv : pre-wired-expert-slab-driver)
       (slot-owner-vec : :vector) (owned-cnt-vec : :vector)
       (layer-victim-prio-vec : :vector)
       (new-caps-vec : :vector) (total-budget-bytes : :integer)
       new-dcap-vec: (new-dcap-vec #f))
  (let* ((pool    (:- (pre-wired-expert-slab-driver-pool drv) pre-wired-pool-state))
         (lays    (pre-wired-expert-slab-driver-layers drv))
         (nl      (pre-wired-pool-state-n-layers pool))
         (E       (pre-wired-pool-state-n-experts pool))
         (tk      (pre-wired-pool-state-top-k pool))
         (sub-ep  (pre-wired-pool-state-submit-epoch pool))
         (comp-ep (pre-wired-pool-state-completed-epoch pool))
         (strides (temporal-scope-layer-strides-vec drv))
         (old-caps (temporal-scope-layer-caps-vec drv))
         (stg0    (pre-wired-expert-slab-driver-staging drv))
         (lslab   (and (pre-wired-transient-staging? stg0)
                       (pre-wired-transient-staging-lumi-slab (:- stg0 pre-wired-transient-staging))))
         (lcaps   (and (lumi-nocache-slab? lslab)
                       (lumi-nocache-slab-layer-caps (:- lslab lumi-nocache-slab)))))
    (if (or (not (fx= (vector-length new-caps-vec) nl))
            (fx> sub-ep comp-ep)
            (> (let lp ((l 0) (acc 0))
                 (if (fx>= l nl) acc
                   (lp (fx+ l 1) (+ acc (* (:- (vector-ref new-caps-vec l) :fixnum)
                                           (:- (vector-ref strides l) :integer))))))
               total-budget-bytes)
            (let bad? ((l 0))
              (and (fx< l nl)
                   (let ((c (:- (vector-ref new-caps-vec l) :fixnum)))
                     (or (fx< c tk)
                         (fx> c E)
                         (and lcaps (fx> c (s32vector-ref lcaps l)))
                         (bad? (fx+ l 1)))))))
      (values #f 0 0 0 0)
      (let ((lv (pre-wired-pool-state-layers-vec pool))
            (sh-l 0) (gr-l 0) (freed 0) (added 0))
        ;; Phase A: SHRINK FIRST (zero transient UMA overshoot!)
        (do ((l 0 (fx+ l 1))) ((fx>= l nl))
          (let ((oc (:- (vector-ref old-caps l) :fixnum))
                (nc (:- (vector-ref new-caps-vec l) :fixnum)))
            (when (fx< nc oc)
              (let* ((lay      (:- (vector-ref lays l) pre-wired-slab-layer))
                     (old-sl   (:- (vector-ref lv l) :vector))
                     (old-gw   (pre-wired-slab-layer-slot-gu-wids lay))
                     (old-uw   (pre-wired-slab-layer-slot-up-wids lay))
                     (old-dw   (pre-wired-slab-layer-slot-dn-wids lay))
                     (old-ov   (:- (vector-ref slot-owner-vec l) :vector))
                     (old-pv   (:- (vector-ref layer-victim-prio-vec l) :s32vector))
                     (unbind-s '()))
                (do ((sl nc (fx+ sl 1))) ((fx>= sl oc))
                  (when (temporal-scope-stage-unbind-slot! drv slot-owner-vec owned-cnt-vec l sl)
                    (set! unbind-s (cons sl unbind-s))
                    (set! freed (fx+ freed 1))))
                (when (pair? unbind-s)
                  (pre-wired-expert-slab-driver-materialize-tier1-binds! drv lay '() (reverse unbind-s)))
                (let ((nsl (make-vector nc #f))
                      (ngw (make-s32vector nc -1))
                      (nuw (if (pre-wired-slab-layer-split-gu? lay) (make-s32vector nc -1) (make-s32vector 0 -1)))
                      (ndw (make-s32vector nc -1))
                      (nov (make-vector nc #f))
                      (npv (make-s32vector nc 0)))
                  (do ((sl 0 (fx+ sl 1))) ((fx>= sl nc))
                    (vector-set! nsl sl (vector-ref old-sl sl))
                    (s32vector-set! ngw sl (s32vector-ref old-gw sl))
                    (when (pre-wired-slab-layer-split-gu? lay) (s32vector-set! nuw sl (s32vector-ref old-uw sl)))
                    (s32vector-set! ndw sl (s32vector-ref old-dw sl))
                    (vector-set! nov sl (vector-ref old-ov sl))
                    (s32vector-set! npv sl (s32vector-ref old-pv sl)))
                  (vector-set! lv l nsl)
                  (set! (pre-wired-slab-layer-slot-gu-wids lay) ngw)
                  (set! (pre-wired-slab-layer-slot-up-wids lay) nuw)
                  (set! (pre-wired-slab-layer-slot-dn-wids lay) ndw)
                  (vector-set! slot-owner-vec l nov)
                  (vector-set! layer-victim-prio-vec l npv)
                  (set! sh-l (fx+ sh-l 1)))))))
        ;; Phase B: GROW AFTER SHRINK
        (do ((l 0 (fx+ l 1))) ((fx>= l nl))
          (let ((oc (:- (vector-ref old-caps l) :fixnum))
                (nc (:- (vector-ref new-caps-vec l) :fixnum)))
            (when (fx> nc oc)
              (let* ((lay    (:- (vector-ref lays l) pre-wired-slab-layer))
                     (old-sl (:- (vector-ref lv l) :vector))
                     (old-gw (pre-wired-slab-layer-slot-gu-wids lay))
                     (old-uw (pre-wired-slab-layer-slot-up-wids lay))
                     (old-dw (pre-wired-slab-layer-slot-dn-wids lay))
                     (old-ov (:- (vector-ref slot-owner-vec l) :vector))
                     (old-pv (:- (vector-ref layer-victim-prio-vec l) :s32vector))
                     (nsl    (make-vector nc #f))
                     (ngw    (make-s32vector nc -1))
                     (nuw    (if (pre-wired-slab-layer-split-gu? lay) (make-s32vector nc -1) (make-s32vector 0 -1)))
                     (ndw    (make-s32vector nc -1))
                     (nov    (make-vector nc #f))
                     (npv    (make-s32vector nc 0)))
                (do ((sl 0 (fx+ sl 1))) ((fx>= sl oc))
                  (vector-set! nsl sl (vector-ref old-sl sl))
                  (s32vector-set! ngw sl (s32vector-ref old-gw sl))
                  (when (pre-wired-slab-layer-split-gu? lay) (s32vector-set! nuw sl (s32vector-ref old-uw sl)))
                  (s32vector-set! ndw sl (s32vector-ref old-dw sl))
                  (vector-set! nov sl (vector-ref old-ov sl))
                  (s32vector-set! npv sl (s32vector-ref old-pv sl)))
                (do ((sl oc (fx+ sl 1))) ((fx>= sl nc))
                  (vector-set! nsl sl (make-pre-wired-pool-slot sl -1 0 0 0 0 #f))
                  (set! added (fx+ added 1)))
                (vector-set! lv l nsl)
                (set! (pre-wired-slab-layer-slot-gu-wids lay) ngw)
                (set! (pre-wired-slab-layer-slot-up-wids lay) nuw)
                (set! (pre-wired-slab-layer-slot-dn-wids lay) ndw)
                (vector-set! slot-owner-vec l nov)
                (vector-set! layer-victim-prio-vec l npv)
                (set! gr-l (fx+ gr-l 1))))))
        ;; Clear dynamic scope ownership on any slot now inside `[0 .. new-dcap[l] - 1]`.
        (when (vector? new-dcap-vec)
          (do ((l 0 (fx+ l 1))) ((fx>= l nl))
            (let ((dc (fxmin (:- (vector-ref new-caps-vec l) :fixnum)
                             (:- (vector-ref (:- new-dcap-vec :vector) l) :fixnum))))
              (do ((sl 0 (fx+ sl 1))) ((fx>= sl dc))
                (temporal-scope-set-slot-owner-vecs! slot-owner-vec owned-cnt-vec l sl #f)))))
        ;; Update total pool resident slot accounting cleanly.
        (let ((tot-cap (let lp ((l 0) (s 0))
                         (if (fx>= l nl) s (lp (fx+ l 1) (fx+ s (:- (vector-ref new-caps-vec l) :fixnum)))))))
          (set! (pre-wired-pool-state-live-resident-slots pool) tot-cap))
        (values #t sh-l gr-l freed added)))))

;; Quiesced Cross-Scope Intersection Adaptive `DefaultPersistentScope.` Refinement:
;; Refines `[0 .. dcap[l]-1]` ONLY, keeping `e2s` strictly injective and `Patch.frame`
;; isolated on dynamic slots (only unbinding a dynamic slot if a chosen universal expert
;; was already resident there and is being promoted into `[0 .. dcap[l]-1]`).
(def (temporal-scope-refine-default-scope-layers!
       (drv : pre-wired-expert-slab-driver)
       (slot-owner-vec : :vector) (owned-cnt-vec : :vector)
       (dcap-vec : :vector) (target-eids-per-layer : :vector)) => :fixnum
  (let* ((pool    (:- (pre-wired-expert-slab-driver-pool drv) pre-wired-pool-state))
         (stg     (:- (pre-wired-expert-slab-driver-staging drv) pre-wired-transient-staging))
         (lays    (pre-wired-expert-slab-driver-layers drv))
         (nl      (pre-wired-pool-state-n-layers pool))
         (sub-ep  (pre-wired-pool-state-submit-epoch pool))
         (comp-ep (pre-wired-pool-state-completed-epoch pool))
         (live-v  (pre-wired-transient-staging-layer-live-hot stg))
         (hcnts   (pre-wired-pool-state-hot-counts pool))
         (promoted 0))
    (if (fx> sub-ep comp-ep)
      0
      (begin
        (do ((l 0 (fx+ l 1))) ((fx>= l nl))
          (let* ((dcap   (:- (vector-ref dcap-vec l) :fixnum))
                 (targets (:- (vector-ref target-eids-per-layer l) :list))
                 (slots  (:- (vector-ref (pre-wired-pool-state-layers-vec pool) l) :vector))
                 (e2s    (:- (vector-ref (pre-wired-pool-state-e2s-vec pool) l) :s32vector))
                 (lay    (:- (vector-ref lays l) pre-wired-slab-layer))
                 (cap    (vector-length slots))
                 (eff-d  (fxmin dcap cap))
                 (keep-ht (make-hash-table-eq))
                 (need-ls '())
                 (unbind-sl '())
                 (bind-plans '()))
            (do ((sl 0 (fx+ sl 1))) ((fx>= sl eff-d))
              (temporal-scope-set-slot-owner-vecs! slot-owner-vec owned-cnt-vec l sl #f))
            (for-each (lambda (e) (hash-put! keep-ht (:- e :fixnum) #t)) targets)
            ;; Collect targets not yet sitting in `[0 .. eff-d - 1]`.
            (for-each
              (lambda (e)
                (let* ((eid (:- e :fixnum))
                       (cur (s32vector-ref e2s eid)))
                  (when (or (fx< cur 0) (fx>= cur eff-d))
                    (set! need-ls (cons eid need-ls)))))
              targets)
            (set! need-ls (reverse need-ls))
            ;; Replace non-target default slots `[0 .. eff-d - 1]` with `need-ls`.
            (let lp ((sl 0) (rem need-ls))
              (when (and (fx< sl eff-d) (pair? rem))
                (let* ((psl (:- (vector-ref slots sl) pre-wired-pool-slot))
                       (oe  (pre-wired-pool-slot-expert-id psl)))
                  (if (and (fx>= oe 0) (hash-ref keep-ht oe #f))
                    (lp (fx+ sl 1) rem)
                    (let* ((ne  (:- (car rem) :fixnum))
                           (cur (s32vector-ref e2s ne)))
                      ;; If `ne` currently sits in a dynamic slot `>= eff-d`, vacate it first (zero alias!).
                      (when (fx>= cur eff-d)
                        (when (temporal-scope-stage-unbind-slot! drv slot-owner-vec owned-cnt-vec l cur)
                          (set! unbind-sl (cons cur unbind-sl))))
                      ;; Vacate default slot `sl` if occupied.
                      (when (fx>= oe 0)
                        (s32vector-set! e2s oe -1)
                        (set! (pre-wired-pool-slot-expert-id psl) -1)
                        (set! unbind-sl (cons sl unbind-sl))
                        (let ((nlv (fxmax 0 (fx- (s32vector-ref live-v l) 1))))
                          (s32vector-set! live-v l nlv)
                          (s32vector-set! hcnts l nlv)))
                      ;; Bind universal expert `ne` into default slot `sl`.
                      (let ((tk (fx+ (pre-wired-pool-state-tick-counter pool) 1)))
                        (set! (pre-wired-pool-state-tick-counter pool) tk)
                        (set! (pre-wired-pool-slot-expert-id psl) ne)
                        (set! (pre-wired-pool-slot-freq psl) 24)
                        (set! (pre-wired-pool-slot-last-used-tick psl) tk)
                        (set! (pre-wired-pool-slot-hot? psl) #t)
                        (s32vector-set! e2s ne sl)
                        (temporal-scope-set-slot-owner-vecs! slot-owner-vec owned-cnt-vec l sl #f)
                        (let ((nlv (fxmin cap (fx+ (s32vector-ref live-v l) 1))))
                          (s32vector-set! live-v l nlv)
                          (s32vector-set! hcnts l nlv))
                        (set! bind-plans (cons (cons ne sl) bind-plans))
                        (set! promoted (fx+ promoted 1)))
                      (lp (fx+ sl 1) (cdr rem)))))))
            (when (or (pair? unbind-sl) (pair? bind-plans))
              (pre-wired-expert-slab-driver-materialize-tier1-binds!
                drv lay (reverse bind-plans) (reverse unbind-sl)))))
        promoted))))

(def (temporal-scope-record-layer-routing-deltas!
       (pool : pre-wired-pool-state) (stg : pre-wired-transient-staging)
       (nl : :fixnum) (E : :fixnum)
       (sf-snap-v : :vector) (wt-snap-v : :vector) (gf-snap-v : :vector)
       (hist-v : :vector) (cold-v : :s32vector)) => :void
  (let ((pfv  (pre-wired-transient-staging-prefill-hist-vec stg))
        (wtcv (pre-wired-transient-staging-wave-touch-cnt-vec stg))
        (gfv  (pre-wired-transient-staging-ghost-freq-vec stg)))
    (do ((l 0 (fx+ l 1))) ((fx>= l nl))
      (let ((rhv     (:- (vector-ref hist-v l) :s32vector))
            (pf-l    (:- (vector-ref pfv l) :s32vector))
            (wtc     (:- (vector-ref wtcv l) :s32vector))
            (gfv-l   (:- (vector-ref gfv l) :s32vector))
            (sf-snap (:- (vector-ref sf-snap-v l) :s32vector))
            (wt-snap (:- (vector-ref wt-snap-v l) :s32vector))
            (gf-snap (:- (vector-ref gf-snap-v l) :s32vector))
            (slots   (:- (vector-ref (pre-wired-pool-state-layers-vec pool) l) :vector))
            (cm-add  0))
        (do ((e 0 (fx+ e 1))) ((fx>= e E))
          (let* ((pf  (fxmin 4 (s32vector-ref pf-l e)))
                 (dwt (fxmax 0 (fx- (s32vector-ref wtc e) (s32vector-ref wt-snap e))))
                 (dgf (fxmax 0 (fx- (s32vector-ref gfv-l e) (s32vector-ref gf-snap e))))
                 (inc (fx+ pf (fx+ (fx* dwt 4) (fx* dgf 2)))))
            (when (fx> dgf 0) (set! cm-add (fx+ cm-add dgf)))
            (when (fx> inc 0) (s32vector-set! rhv e (fxmin 10000000 (fx+ (s32vector-ref rhv e) inc))))))
        (do ((sl 0 (fx+ sl 1))) ((fx>= sl (vector-length slots)))
          (let* ((psl (:- (vector-ref slots sl) pre-wired-pool-slot))
                 (eid (pre-wired-pool-slot-expert-id psl)))
            (when (and (fx>= eid 0) (fx< eid E))
              (let ((df (fxmax 0 (fx- (pre-wired-pool-slot-freq psl) (s32vector-ref sf-snap eid)))))
                (when (fx> df 0) (s32vector-set! rhv eid (fxmin 10000000 (fx+ (s32vector-ref rhv eid) (fx* df 2)))))))))
        (when (fx> cm-add 0)
          (s32vector-set! cold-v l (fxmin 10000000 (fx+ (s32vector-ref cold-v l) cm-add)))))))
  (void))

(def (temporal-scope-collect-cross-scope-defaults
       policy (scope-layer-vecs : :list) (fallback-hist-v : :vector)
       (dcap-v : :vector) (nl : :fixnum) (E : :fixnum)) => :vector
  (let ((out (make-vector nl '())))
    (do ((l 0 (fx+ l 1))) ((fx>= l nl) out)
      (let ((hists-l (map (lambda (lv) (vector-ref (:- lv :vector) l)) scope-layer-vecs))
            (fb-l    (vector-ref fallback-hist-v l))
            (dcap-l  (:- (vector-ref dcap-v l) :fixnum)))
        (vector-set! out l
          (layer-quota-policy-select-cross-scope-default-experts
            policy hists-l fb-l dcap-l E))))))

(def (temporal-scope-advise-scheduled-layer!
       prog (lay : pre-wired-slab-layer) (e2s : :s32vector)
       (sched-score-vecs : :list) (l : :fixnum) (E : :fixnum) (pmax : :fixnum)) => :fixnum
  (let ((gs  (pre-wired-slab-layer-gu-stride lay))
        (ds  (pre-wired-slab-layer-dn-stride lay))
        (sp? (pre-wired-slab-layer-split-gu? lay))
        (us  (pre-wired-slab-layer-up-stride lay))
        (adv 0))
    (for-each
      (lambda (sv)
        (let ((top (expert-extract-top-candidates (:- (vector-ref (:- sv :vector) l) :s32vector) E 1 pmax)))
          (for-each
            (lambda (cp)
              (let ((eid (:- (car cp) :fixnum)))
                (when (fx< (s32vector-ref e2s eid) 0)
                  (gpu-prog-advise-file-range! prog (pre-wired-slab-layer-gu-path lay)
                    (nd11-slice-byte-off (pre-wired-slab-layer-gu-base-off lay) eid gs) gs)
                  (when sp?
                    (gpu-prog-advise-file-range! prog (pre-wired-slab-layer-up-path lay)
                      (nd11-slice-byte-off (pre-wired-slab-layer-up-base-off lay) eid us) us))
                  (gpu-prog-advise-file-range! prog (pre-wired-slab-layer-dn-path lay)
                    (nd11-slice-byte-off (pre-wired-slab-layer-dn-base-off lay) eid ds) ds)
                  (set! adv (fx+ adv (if sp? 3 2))))))
            top)))
      sched-score-vecs)
    adv))

;; Cached per-layer `(q-ht . tot-q)` for heterogeneous `cap-l` / `dcap-l` (Theorem ELQ-4).
(def (temporal-scope-per-layer-quota-map
       cache-ht pol (cap-l : :fixnum) (dcap-l : :fixnum) (evals : :list))
  (let* ((ck (fx+ (fx* cap-l 1024) dcap-l))
         (hit (hash-ref cache-ht ck #f)))
    (or hit
        (let* ((qs (:- (scope-policy-allocate-quotas pol cap-l dcap-l evals) :list))
               (ht (make-hash-table))
               (tq 0))
          (for-each
            (lambda (qe)
              (let ((q (temporal-scope-quota-entry-quota-slots (:- qe temporal-scope-quota-entry))))
                (hash-put! ht (temporal-scope-quota-entry-scope-id (:- qe temporal-scope-quota-entry)) q)
                (set! tq (fx+ tq q))))
            qs)
          (let ((pr (cons ht tq)))
            (hash-put! cache-ht ck pr)
            pr)))))
