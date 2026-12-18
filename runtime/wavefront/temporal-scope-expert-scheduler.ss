;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified Percentage-Bounded POO/MOP Scope & Temporal-Causal Expert Residency
;;; Scheduler (`runtime/wavefront/temporal-scope-expert-scheduler.ss`).
;;;
;;; Combines:
;;;   - CLOS-MOP polymorphic policy dispatch (`std/lease/temporal-scope-expert-quota`),
;;;   - Dusa Finite-Choice scope lifecycle, transitive defeat & `:CONFLICTS_WITH:`
;;;     multi-model arbitration (`runtime/wavefront/temporal-scope-choice-engine`),
;;;   - Persistent reused `:gerbil-ascent` stratified Datalog slot safety,
;;;   - Single-authority live-decode staging hooks (`0` ownership drift),
;;;   - Demand-Backed Lazy Demotion + In-Place Shared-Expert Re-Home,
;;;   - Front-loaded cross-layer `MADV_WILLNEED` + single batched layer bind.
;;;
;;; Pure Gerbil Scheme + POO/MOP: ZERO C/FFI, ZERO raw I/O, ZERO raw mutexes.

(import :std/sync/concurrent
        (only-in :clan/poo/object .@)
        (only-in :clan/poo/type element?)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
        :tao3k/kontinuum/std/lease/expert-base-core-and-ascent-policy
        :tao3k/kontinuum/std/lease/online-expert-residency-convergence
        :tao3k/kontinuum/std/lease/temporal-scope-expert-quota
        :tao3k/kontinuum/std/lease/entropy-weighted-layer-quota
        "device-program.ss"
        (only-in "epistemic-collapse-moe-fastpath.ss"
                 ect-moe-reconcile-sync-bind-cap
                 ect-moe-reconcile-bind-matched-advise-cap
                 ect-moe-scheduled-prewarm-advise-cap
                 ect-moe-reconcile-fast-skip-ok?)
        "expert-trigger.ss"
        "pre-wired-transient-staging.ss"
        "pre-wired-expert-slab-driver.ss"
        "expert-slab-hot-reload.ss"
        "expert-overlay-loader.ss"
        "temporal-scope-choice-engine.ss"
        "temporal-scope-slot-ops.ss")

(export
  (struct-out temporal-scope-entry)
  (struct-out temporal-scope-reconcile-report)
  (struct-out temporal-scope-scheduler)
  temporal-scope-scheduler-for-driver
  temporal-scope-scheduler-for-prog
  temporal-scope-scheduler-set-policy!
  temporal-scope-mount-default!
  temporal-scope-upsert!
  temporal-scope-seed-footprint!
  temporal-scope-mark-defeated!
  temporal-scope-mark-closed!
  temporal-scope-remove!
  temporal-scope-begin-turn-capture!
  temporal-scope-commit-turn-footprint!
  temporal-scope-rebalance-layer-caps!
  temporal-scope-refine-default-scope!
  temporal-scope-reconcile!
  temporal-scope-scheduler-stats)

(declare (block) (standard-bindings) (extended-bindings))

(def +temporal-scope-schedulers-by-drv+ (make-concurrent-table 16 eq? eq?-hash))

(def (%now-ms) => :flonum (fl* (host-clock-now-s) 1000.0))

(defstruct temporal-scope-entry
  ((descriptor     : temporal-scope-descriptor)
   (layer-scores   : :vector)
   (turns-observed : :fixnum)
   (last-eval      : :t)
   (last-quota     : :t)
   (last-turn-seq  : :fixnum))
  transparent: #t)

(defstruct temporal-scope-reconcile-report
  ((cap-per-layer              : :fixnum)
   (default-cap                : :fixnum)
   (default-intact-slots       : :fixnum)
   (default-expected           : :fixnum)
   (dynamic-envelope           : :fixnum)
   (total-quota-assigned       : :fixnum)
   (max-live-slots             : :fixnum)
   (min-live-slots             : :fixnum)
   (bloat-violations           : :fixnum)
   (active-scope-count         : :fixnum)
   (scheduled-scope-count      : :fixnum)
   (retired-scope-count        : :fixnum)
   (retracted-unloaded         : :fixnum)
   (priority-unloaded          : :fixnum)
   (free-fills                 : :fixnum)
   (priority-swaps             : :fixnum)
   (scheduled-advises          : :fixnum)
   (shared-rehomes             : :fixnum)
   (lazy-demotes-saved         : :fixnum)
   (ownership-drift-violations : :fixnum)
   (dusa-models                : :fixnum)
   (dusa-ms                    : :flonum)
   (ascent-ms                  : :flonum)
   (reconcile-ms               : :flonum)
   (quota-entries              : :list))
  transparent: #t
  final: #t)

(defstruct temporal-scope-scheduler
  ((drv                         : pre-wired-expert-slab-driver)
   (n-layers                    : :fixnum)
   (n-experts                   : :fixnum)
   (policy                      : :t)
   (choice-engine               : :t)
   (floor-count                 : :fixnum)
   (default-cap                 : :fixnum)
   (default-mounted?            : :boolean)
   (turn-seq                    : :fixnum)
   (scopes-ht                   : :t)
   (slot-owner-vec              : :vector)
   (layer-owned-cnt-vec         : :vector)
   (layer-desired-ht-vec        : :vector)
   (layer-victim-prio-vec       : :vector)  ;; `vector(L)` of `s32vector(cap)` (`O(1)` hot-loop cache)
   (quota-by-id-ht              : :t)
   (weight-by-id-ht             : :t)
   (retired-ids-ht              : :t)
   (active-focal-sid            : :t)
   (active-focal-weight         : :fixnum)
   (capture-slot-freq-snap      : :vector)
   (capture-wtc-snap            : :vector)
   (capture-ghost-snap          : :vector)
   (layer-routing-hist-vec      : :vector)
   (layer-cold-miss-vec         : :s32vector)
   (initial-budget-bytes        : :integer)
   (rebalance-count             : :fixnum)
   (default-refine-count        : :fixnum)
   (reconcile-runs              : :fixnum)
   (total-retracted-unload      : :fixnum)
   (total-priority-unload       : :fixnum)
   (total-free-fills            : :fixnum)
   (total-priority-swaps        : :fixnum)
   (total-scheduled-advs        : :fixnum)
   (total-shared-rehomes        : :fixnum)
   (total-lazy-demotes-saved    : :fixnum)
   (total-live-decode-mutations : :fixnum)
   (total-bloat-violations      : :fixnum)
   (total-ownership-drift       : :fixnum)
   (total-dusa-ms               : :flonum)
   (total-ascent-ms             : :flonum)
   (total-reconcile-ms          : :flonum)
   (last-dusa-receipt           : :t)
   (last-report                 : :t)
   (anti-thrash-v               : :s32vector)) ;; `#(rb-t rb-s rf-sc rf-t dirty pend klo khi unb)`
  transparent: #t)

(def (%mark-dirty! (s : temporal-scope-scheduler)) => :void
  (s32vector-set! (temporal-scope-scheduler-anti-thrash-v s) 4 1) (void))

(def (%set-slot-owner! (s : temporal-scope-scheduler) (l : :fixnum) (sl : :fixnum) new-sid) => :void
  (temporal-scope-set-slot-owner-vecs!
    (temporal-scope-scheduler-slot-owner-vec s)
    (temporal-scope-scheduler-layer-owned-cnt-vec s)
    l sl new-sid))

(def (%refresh-layer-victim-prios! (s : temporal-scope-scheduler) (l : :fixnum)
                                   (slots : :vector) (dcap : :fixnum) (cap : :fixnum)) => :void
  (let* ((pol   (temporal-scope-scheduler-policy s))
         (ov    (:- (vector-ref (temporal-scope-scheduler-slot-owner-vec s) l) :vector))
         (oc-ht (vector-ref (temporal-scope-scheduler-layer-owned-cnt-vec s) l))
         (desht (vector-ref (temporal-scope-scheduler-layer-desired-ht-vec s) l))
         (pv    (:- (vector-ref (temporal-scope-scheduler-layer-victim-prio-vec s) l) :s32vector))
         (retht (temporal-scope-scheduler-retired-ids-ht s))
         (wht   (temporal-scope-scheduler-weight-by-id-ht s))
         (qht   (temporal-scope-scheduler-quota-by-id-ht s))
         (fw    (temporal-scope-scheduler-active-focal-weight s)))
    (do ((sl 0 (fx+ sl 1))) ((fx>= sl cap))
      (if (fx< sl dcap)
        (s32vector-set! pv sl -1)
        (let* ((eid   (pre-wired-pool-slot-expert-id (:- (vector-ref slots sl) pre-wired-pool-slot)))
               (ow    (vector-ref ov sl))
               (ret?  (or (not (string? ow)) (and (hash-ref retht ow #f) #t)))
               (ow-w  (if (string? ow) (hash-ref wht ow 0) 0))
               (ow-q  (if (string? ow) (hash-ref qht ow 0) 0))
               (over? (and (string? ow) (fx> (hash-ref oc-ht ow 0) ow-q)))
               (ind?  (and (fx>= eid 0) (hash-ref desht eid #f) #t))
               (vp    (if (scope-policy-admit-live-decode-victim?
                            pol sl dcap cap ret? over? ind? ow-w fw 0 0 0 1)
                        (live-decode-slot-victim-priority ret? over? ow-w ind?)
                        -1)))
          (s32vector-set! pv sl vp)))))
  (void))

(def (%install-single-authority-hooks! (s : temporal-scope-scheduler)) => :void
  (let* ((drv (temporal-scope-scheduler-drv s))
         (stg (:- (pre-wired-expert-slab-driver-staging drv) pre-wired-transient-staging))
         (vpv (temporal-scope-scheduler-layer-victim-prio-vec s)))
    (pre-wired-transient-set-scope-hooks!
      stg
      (lambda (li sl _eid _pf?)
        (let ((pv (:- (vector-ref vpv li) :s32vector)))
          (if (or (fx< sl 0) (fx>= sl (s32vector-length pv))) -1 (s32vector-ref pv sl))))
      (lambda (li sl _old-eid _new-eid _pf?)
        (let ((pv (:- (vector-ref vpv li) :s32vector)))
          (when (and (fx>= sl 0) (fx< sl (s32vector-length pv)) (fx>= (s32vector-ref pv sl) 0))
            (let ((fsid (temporal-scope-scheduler-active-focal-sid s))
                  (fw   (temporal-scope-scheduler-active-focal-weight s)))
              (%set-slot-owner! s li sl fsid)
              (s32vector-set! pv sl (if (string? fsid) (fx+ 2 fw) 0))
              (set! (temporal-scope-scheduler-total-live-decode-mutations s)
                (fx+ (temporal-scope-scheduler-total-live-decode-mutations s) 1)))))
        (void))))
  (void))

(def (temporal-scope-scheduler-for-driver drv)
  (if (not (pre-wired-expert-slab-driver? drv))
    #f
    (let* ((d    (:- drv pre-wired-expert-slab-driver))
           (pool (pre-wired-expert-slab-driver-pool d))
           (lays (pre-wired-expert-slab-driver-layers d))
           (nl   (if (vector? lays) (vector-length lays) 0)))
      (if (or (fx<= nl 0) (not (pre-wired-pool-state? pool)))
        #f
        (or (concurrent-table-ref +temporal-scope-schedulers-by-drv+ d #f)
            (let* ((ps   (:- pool pre-wired-pool-state))
                   (E    (pre-wired-pool-state-n-experts ps))
                   (cap  (pre-wired-pool-state-cap-per-layer ps))
                   (flr  (fxmin cap 4))
                   (dcap (:- (layer-quota-policy-default-cap PercentageQuotaEnvelopePolicy. cap) :fixnum))
                   (budb (:- (layer-quota-policy-wired-bytes
                               PercentageQuotaEnvelopePolicy.
                               (temporal-scope-layer-caps-vec d)
                               (temporal-scope-layer-strides-vec d))
                             :integer))
                   (sch  (make-temporal-scope-scheduler
                           d nl E PercentageQuotaEnvelopePolicy. TemporalScopeChoiceEngine.
                           flr dcap #f 0 (make-hash-table)
                           (temporal-scope-make-slot-owner-vecs nl cap)
                           (temporal-scope-make-layer-ht-vec nl #f)
                           (temporal-scope-make-layer-ht-vec nl #t)
                           (temporal-scope-make-layer-score-vecs nl cap)
                           (make-hash-table) (make-hash-table) (make-hash-table) #f 0
                           (temporal-scope-make-layer-score-vecs nl E)
                           (temporal-scope-make-layer-score-vecs nl E)
                           (temporal-scope-make-layer-score-vecs nl E)
                           (temporal-scope-make-layer-score-vecs nl E) (make-s32vector nl 0) budb 0 0
                           0 0 0 0 0 0 0 0 0 0 0 0.0 0.0 0.0 #f #f
                           (let ((v (make-s32vector 9 0))) (s32vector-set! v 4 1) v))))
              (%install-single-authority-hooks! sch)
              (concurrent-table-set! +temporal-scope-schedulers-by-drv+ d sch)
              sch))))))

(def (temporal-scope-scheduler-for-prog prog)
  (let ((drv (and prog (pre-wired-expert-slab-driver-for-prog prog))))
    (and drv (temporal-scope-scheduler-for-driver drv))))

(def (temporal-scope-scheduler-set-policy! (sch : temporal-scope-scheduler) policy
                                           floor-count: (floor-count #f)
                                           choice-engine: (choice-engine #f)) => :fixnum
  (using (s sch :- temporal-scope-scheduler)
    (let* ((eff  (if (and policy (element? EntropyLayerQuotaPolicyContract policy))
                   (derive-entropy-weighted-layer-quota-policy policy)
                   (derive-percentage-quota-policy policy)))
           (pool (:- (pre-wired-expert-slab-driver-pool s.drv) pre-wired-pool-state))
           (stg  (:- (pre-wired-expert-slab-driver-staging s.drv) pre-wired-transient-staging))
           (cap  (pre-wired-pool-state-cap-per-layer pool))
           (flr  (if (fixnum? floor-count) (fxmax 0 (fxmin cap (:- floor-count :fixnum))) s.floor-count))
           (dcap (:- (layer-quota-policy-default-cap eff cap) :fixnum)))
      (set! s.policy eff)
      (when choice-engine (set! s.choice-engine (derive-temporal-scope-choice-engine choice-engine)))
      (set! s.floor-count flr) (set! s.default-cap dcap) (%mark-dirty! s)
      (pre-wired-transient-set-base-core-cap! stg dcap) dcap)))

(def (temporal-scope-mount-default! (sch : temporal-scope-scheduler)
                                    (layer-eids-vec : :vector)
                                    default-pct-q16: (default-pct-q16 #f)
                                    floor-count: (floor-count #f))
  (using (s sch :- temporal-scope-scheduler)
    (let* ((pool (:- (pre-wired-expert-slab-driver-pool s.drv) pre-wired-pool-state))
           (stg  (:- (pre-wired-expert-slab-driver-staging s.drv) pre-wired-transient-staging))
           (cap  (pre-wired-pool-state-cap-per-layer pool))
           (flr  (if (fixnum? floor-count) (fxmax 0 (fxmin cap (:- floor-count :fixnum))) s.floor-count))
           (dcap (if (fixnum? default-pct-q16)
                   (compute-default-scope-cap cap flr (:- default-pct-q16 :fixnum))
                   (:- (layer-quota-policy-default-cap s.policy cap) :fixnum))))
      (set! s.floor-count flr) (set! s.default-cap dcap)
      (pre-wired-transient-set-base-core-cap! stg dcap)
      (let-values (((bound advs) (expert-bind-base-core-layers! s.drv dcap layer-eids-vec)))
        (set! s.default-mounted? #t) (%mark-dirty! s) (values dcap bound advs)))))

(def (temporal-scope-upsert! (sch : temporal-scope-scheduler)
                             (desc : temporal-scope-descriptor)) => temporal-scope-entry
  (using (s sch :- temporal-scope-scheduler)
    (let* ((sid (temporal-scope-descriptor-scope-id desc))
           (cur (hash-ref s.scopes-ht sid #f)))
      (if (temporal-scope-entry? cur)
        (let ((e (:- cur temporal-scope-entry)))
          (unless (temporal-scope-desc-equal? (temporal-scope-entry-descriptor e) desc)
            (set! (temporal-scope-entry-descriptor e) desc) (%mark-dirty! s))
          e)
        (let ((e (make-temporal-scope-entry
                   desc (temporal-scope-make-layer-score-vecs s.n-layers s.n-experts) 0 #f #f s.turn-seq)))
          (hash-put! s.scopes-ht sid e) (%mark-dirty! s) e)))))

(def (temporal-scope-seed-footprint! (sch : temporal-scope-scheduler)
                                     (scope-id : :string)
                                     (layer-scores-or-lists : :vector)
                                     scale: (scale : :fixnum := 1)) => :boolean
  (using (s sch :- temporal-scope-scheduler)
    (let ((ent (hash-ref s.scopes-ht scope-id #f)))
      (if (not (temporal-scope-entry? ent))
        #f
        (let ((e-rec (:- ent temporal-scope-entry)))
          (temporal-scope-seed-footprint-layers!
            (temporal-scope-entry-layer-scores e-rec) layer-scores-or-lists s.n-layers s.n-experts scale)
          (set! (temporal-scope-entry-turns-observed e-rec)
            (fx+ (temporal-scope-entry-turns-observed e-rec) 1))
          (%mark-dirty! s) #t)))))

(def (temporal-scope-mark-defeated! (sch : temporal-scope-scheduler) (scope-id : :string)) => :boolean
  (using (s sch :- temporal-scope-scheduler)
    (let ((ent (hash-ref s.scopes-ht scope-id #f)))
      (and (temporal-scope-entry? ent)
           (let* ((e (:- ent temporal-scope-entry)) (d (temporal-scope-entry-descriptor e)))
             (set! (temporal-scope-entry-descriptor e)
               (temporal-scope-clone-desc-flags d (temporal-scope-descriptor-closed? d) #t (temporal-scope-descriptor-shadowed? d)))
             (%mark-dirty! s) #t)))))

(def (temporal-scope-mark-closed! (sch : temporal-scope-scheduler) (scope-id : :string)) => :boolean
  (using (s sch :- temporal-scope-scheduler)
    (let ((ent (hash-ref s.scopes-ht scope-id #f)))
      (and (temporal-scope-entry? ent)
           (let* ((e (:- ent temporal-scope-entry)) (d (temporal-scope-entry-descriptor e)))
             (set! (temporal-scope-entry-descriptor e)
               (temporal-scope-clone-desc-flags d #t (temporal-scope-descriptor-defeated? d) (temporal-scope-descriptor-shadowed? d)))
             (%mark-dirty! s) #t)))))

(def (temporal-scope-remove! (sch : temporal-scope-scheduler) (scope-id : :string)) => :void
  (using (s sch :- temporal-scope-scheduler)
    (hash-remove! s.scopes-ht scope-id) (%mark-dirty! s)
    (do ((l 0 (fx+ l 1))) ((fx>= l s.n-layers))
      (let* ((ov (:- (vector-ref s.slot-owner-vec l) :vector)) (cap (vector-length ov)))
        (do ((sl 0 (fx+ sl 1))) ((fx>= sl cap))
          (let ((ow (vector-ref ov sl)))
            (when (and (string? ow) (string=? ow scope-id)) (%set-slot-owner! s l sl #f)))))))
  (void))

(def (temporal-scope-begin-turn-capture! (sch : temporal-scope-scheduler)
                                         focal-scope-id: (focal-scope-id #f)) => :void
  (using (s sch :- temporal-scope-scheduler)
    (when (string? focal-scope-id)
      (set! s.active-focal-sid focal-scope-id)
      (set! s.active-focal-weight (hash-ref s.weight-by-id-ht focal-scope-id s.active-focal-weight)))
    (let* ((pool (:- (pre-wired-expert-slab-driver-pool s.drv) pre-wired-pool-state))
           (stg  (:- (pre-wired-expert-slab-driver-staging s.drv) pre-wired-transient-staging))
           (cap  (pre-wired-pool-state-cap-per-layer pool))
           (wtcv (pre-wired-transient-staging-wave-touch-cnt-vec stg))
           (gfv  (pre-wired-transient-staging-ghost-freq-vec stg)))
      (pre-wired-transient-reset-prefill-hist! stg)
      (do ((l 0 (fx+ l 1))) ((fx>= l s.n-layers))
        (let ((sf-snap (:- (vector-ref s.capture-slot-freq-snap l) :s32vector))
              (wt-snap (:- (vector-ref s.capture-wtc-snap l) :s32vector))
              (gf-snap (:- (vector-ref s.capture-ghost-snap l) :s32vector))
              (wtc     (:- (vector-ref wtcv l) :s32vector))
              (gfv-l   (:- (vector-ref gfv l) :s32vector))
              (slots   (:- (vector-ref (pre-wired-pool-state-layers-vec pool) l) :vector)))
          (do ((e 0 (fx+ e 1))) ((fx>= e s.n-experts))
            (s32vector-set! sf-snap e 0)
            (s32vector-set! wt-snap e (s32vector-ref wtc e))
            (s32vector-set! gf-snap e (s32vector-ref gfv-l e)))
          (do ((sl 0 (fx+ sl 1))) ((fx>= sl (vector-length slots)))
            (let* ((psl (:- (vector-ref slots sl) pre-wired-pool-slot))
                   (eid (pre-wired-pool-slot-expert-id psl)))
              (when (and (fx>= eid 0) (fx< eid s.n-experts))
                (s32vector-set! sf-snap eid (pre-wired-pool-slot-freq psl)))))))))
  (void))

(def (temporal-scope-commit-turn-footprint! (sch : temporal-scope-scheduler)
                                            (focal-scope-ids : :list)) => :fixnum
  (using (s sch :- temporal-scope-scheduler)
    (let* ((pool (:- (pre-wired-expert-slab-driver-pool s.drv) pre-wired-pool-state))
           (stg  (:- (pre-wired-expert-slab-driver-staging s.drv) pre-wired-transient-staging))
           (cap  (pre-wired-pool-state-cap-per-layer pool))
           (pfv  (pre-wired-transient-staging-prefill-hist-vec stg))
           (wtcv (pre-wired-transient-staging-wave-touch-cnt-vec stg))
           (gfv  (pre-wired-transient-staging-ghost-freq-vec stg))
           (tot-delta 0))
      (pre-wired-pool-complete-epoch! pool (pre-wired-pool-state-submit-epoch pool))
      (temporal-scope-record-layer-routing-deltas!
        pool stg s.n-layers s.n-experts
        s.capture-slot-freq-snap s.capture-wtc-snap s.capture-ghost-snap
        s.layer-routing-hist-vec s.layer-cold-miss-vec)
      (for-each
        (lambda (sid)
          (let ((ent (and (string? sid) (hash-ref s.scopes-ht sid #f))))
            (when (temporal-scope-entry? ent)
              (let* ((e-rec (:- ent temporal-scope-entry))
                     (dst-v (temporal-scope-entry-layer-scores e-rec)))
                (do ((l 0 (fx+ l 1))) ((fx>= l s.n-layers))
                  (let ((dst     (:- (vector-ref dst-v l) :s32vector))
                        (pf-l    (:- (vector-ref pfv l) :s32vector))
                        (wtc     (:- (vector-ref wtcv l) :s32vector))
                        (gfv-l   (:- (vector-ref gfv l) :s32vector))
                        (sf-snap (:- (vector-ref s.capture-slot-freq-snap l) :s32vector))
                        (wt-snap (:- (vector-ref s.capture-wtc-snap l) :s32vector))
                        (gf-snap (:- (vector-ref s.capture-ghost-snap l) :s32vector))
                        (slots   (:- (vector-ref (pre-wired-pool-state-layers-vec pool) l) :vector)))
                    (do ((e 0 (fx+ e 1))) ((fx>= e s.n-experts))
                      (let* ((prev (s32vector-ref dst e))
                             (pf   (fxmin 4 (s32vector-ref pf-l e)))
                             (dwt  (fxmax 0 (fx- (s32vector-ref wtc e) (s32vector-ref wt-snap e))))
                             (dgf  (fxmax 0 (fx- (s32vector-ref gfv-l e) (s32vector-ref gf-snap e))))
                             (add  (fx+ pf (fx+ (fx* dwt 6) (fx* dgf 2)))))
                        (when (or (fx> prev 0) (fx> add 0))
                          (s32vector-set! dst e (fxmin 1000000 (fx+ (fxquotient (fx* prev 3) 4) add)))
                          (when (fx> add 0) (set! tot-delta (fx+ tot-delta 1))))))
                    (do ((sl 0 (fx+ sl 1))) ((fx>= sl (vector-length slots)))
                      (let* ((psl (:- (vector-ref slots sl) pre-wired-pool-slot))
                             (eid (pre-wired-pool-slot-expert-id psl)))
                        (when (and (fx>= eid 0) (fx< eid s.n-experts))
                          (let ((df (fxmax 0 (fx- (pre-wired-pool-slot-freq psl) (s32vector-ref sf-snap eid)))))
                            (when (fx> df 0)
                              (s32vector-set! dst eid (fxmin 1000000 (fx+ (s32vector-ref dst eid) (fx* df 3))))
                              (set! tot-delta (fx+ tot-delta 1)))))))))
                (set! (temporal-scope-entry-turns-observed e-rec) (fx+ (temporal-scope-entry-turns-observed e-rec) 1))
                (set! (temporal-scope-entry-last-turn-seq e-rec) s.turn-seq)))))
        focal-scope-ids)
      (when (fx> tot-delta 0) (%mark-dirty! s)) tot-delta)))

(def (temporal-scope-rebalance-layer-caps! (sch : temporal-scope-scheduler)
                                           new-caps-opt: (new-caps-opt #f))
  (using (s sch :- temporal-scope-scheduler)
    (let* ((pool    (:- (pre-wired-expert-slab-driver-pool s.drv) pre-wired-pool-state))
           (stg     (:- (pre-wired-expert-slab-driver-staging s.drv) pre-wired-transient-staging))
           (old-c   (temporal-scope-layer-caps-vec s.drv))
           (strides (temporal-scope-layer-strides-vec s.drv)))
      (let-values (((plan-c _ents _wts _wb _bb)
                    (if (vector? new-caps-opt)
                      (values new-caps-opt #f #f 0 s.initial-budget-bytes)
                      (temporal-scope-compute-entropy-cap-plan
                        s.drv s.policy s.layer-routing-hist-vec s.layer-cold-miss-vec s.initial-budget-bytes))))
        (if (not (and (vector? plan-c)
                      (layer-quota-policy-rebalance-admissible?
                        s.policy old-c plan-c strides s.initial-budget-bytes
                        (pre-wired-pool-state-submit-epoch pool)
                        (pre-wired-pool-state-completed-epoch pool))))
          (values #f 0 0 0 0)
          (let ((dcap-v (make-vector s.n-layers 0)) (min-d 1000000))
            (do ((l 0 (fx+ l 1))) ((fx>= l s.n-layers))
              (let ((dc (:- (layer-quota-policy-default-cap s.policy (:- (vector-ref plan-c l) :fixnum)) :fixnum)))
                (vector-set! dcap-v l dc) (when (fx< dc min-d) (set! min-d dc))))
            (let-values (((ok? sh gr fr ad)
                          (temporal-scope-rebalance-pool-layer-caps!
                            s.drv s.slot-owner-vec s.layer-owned-cnt-vec s.layer-victim-prio-vec
                            plan-c s.initial-budget-bytes new-dcap-vec: dcap-v)))
              (when ok?
                (set! s.rebalance-count (fx+ s.rebalance-count 1))
                (set! s.default-cap min-d) (%mark-dirty! s)
                (pre-wired-transient-set-base-core-cap! stg min-d))
              (values ok? sh gr fr ad))))))))

(def (temporal-scope-refine-default-scope! (sch : temporal-scope-scheduler)) => :fixnum
  (using (s sch :- temporal-scope-scheduler)
    (let ((scope-vecs '()) (dcap-v (make-vector s.n-layers 0)))
      (hash-for-each
        (lambda (_sid ent)
          (let ((er (:- ent temporal-scope-entry)))
            (when (fx> (temporal-scope-entry-turns-observed er) 0)
              (set! scope-vecs (cons (temporal-scope-entry-layer-scores er) scope-vecs)))))
        s.scopes-ht)
      (do ((l 0 (fx+ l 1))) ((fx>= l s.n-layers))
        (vector-set! dcap-v l
          (:- (layer-quota-policy-default-cap
                s.policy (pre-wired-pool-layer-cap (:- (pre-wired-expert-slab-driver-pool s.drv) pre-wired-pool-state) l))
              :fixnum)))
      (let* ((targets (temporal-scope-collect-cross-scope-defaults
                        s.policy scope-vecs s.layer-routing-hist-vec dcap-v s.n-layers s.n-experts))
             (prom    (temporal-scope-refine-default-scope-layers!
                        s.drv s.slot-owner-vec s.layer-owned-cnt-vec dcap-v targets)))
        (when (fx> prom 0) (set! s.default-refine-count (fx+ s.default-refine-count 1)) (%mark-dirty! s))
        prom))))

(def (temporal-scope-reconcile! (sch : temporal-scope-scheduler)
                                (req-tenant : :integer) (req-epoch : :fixnum)
                                (req-branch : :fixnum) (query-vt : :fixnum)
                                prewarm-lead-vt:  (prewarm-lead-vt #f)
                                depends-on-edges: (depends-on-edges : :list := '())
                                conflict-edges:   (conflict-edges : :list := '()))
  => temporal-scope-reconcile-report
  (using (s sch :- temporal-scope-scheduler)
    (let* ((t0 (%now-ms)) (pol s.policy)
           (lead-vt (if (fixnum? prewarm-lead-vt) (:- prewarm-lead-vt :fixnum) (:- (.@ pol scheduled-prewarm-lead-vt) :fixnum)))
           (atv s.anti-thrash-v)
           (unb-now (pre-wired-expert-slab-driver-slice-unbinds s.drv)))
      (let-values (((klo khi) (temporal-scope-reconcile-key-hashes req-tenant req-epoch req-branch query-vt lead-vt depends-on-edges conflict-edges)))
        (if (and (temporal-scope-reconcile-report? s.last-report)
                 (ect-moe-reconcile-fast-skip-ok?
                   (and (fx= klo (s32vector-ref atv 6)) (fx= khi (s32vector-ref atv 7)))
                   (or (not (fx= (s32vector-ref atv 4) 0)) (not (fx= unb-now (s32vector-ref atv 8))))
                   (fx= (temporal-scope-reconcile-report-ownership-drift-violations s.last-report) 0)
                   (fx= (temporal-scope-reconcile-report-bloat-violations s.last-report) 0)
                   (s32vector-ref atv 5)))
          (begin (set! s.turn-seq (fx+ s.turn-seq 1)) (set! s.reconcile-runs (fx+ s.reconcile-runs 1)) s.last-report)
    (let* ((pool (:- (pre-wired-expert-slab-driver-pool s.drv) pre-wired-pool-state))
           (stg  (:- (pre-wired-expert-slab-driver-staging s.drv) pre-wired-transient-staging))
           (prog (pre-wired-expert-slab-driver-prog s.drv)) (lays (pre-wired-expert-slab-driver-layers s.drv))
           (cap  (pre-wired-pool-state-cap-per-layer pool)) (flr (fxmin cap s.floor-count))
           (dcap (:- (layer-quota-policy-default-cap pol cap) :fixnum)) (dyn-cap (fx- cap dcap))
           (dcap-v (let ((dv (make-vector s.n-layers 0)))
                     (do ((l 0 (fx+ l 1))) ((fx>= l s.n-layers) dv)
                       (vector-set! dv l (:- (layer-quota-policy-default-cap pol (pre-wired-pool-layer-cap pool l)) :fixnum)))))
           (min-dc (let lp ((l 0) (m dcap)) (if (fx>= l s.n-layers) m (lp (fx+ l 1) (fxmin m (:- (vector-ref dcap-v l) :fixnum))))))
           (def-exp (let lp ((l 0) (a 0)) (if (fx>= l s.n-layers) a (lp (fx+ l 1) (fx+ a (:- (vector-ref dcap-v l) :fixnum))))))
           (pmax (:- (.@ pol scheduled-prewarm-max-exps) :fixnum))
           (comp-ep (pre-wired-pool-state-completed-epoch pool))
           (next-wp (fx+ (pre-wired-expert-slab-driver-wave-epoch s.drv) 1))
           (live-v (pre-wired-transient-staging-layer-live-hot stg)) (entries '()) (descs '()))
      (set! s.default-cap min-dc) (set! s.turn-seq (fx+ s.turn-seq 1))
      (pre-wired-transient-set-base-core-cap! stg min-dc)
      (hash-for-each
        (lambda (_sid ent)
          (let ((e-rec (:- ent temporal-scope-entry)))
            (set! entries (cons e-rec entries))
            (set! descs (cons (temporal-scope-entry-descriptor e-rec) descs))))
        s.scopes-ht)
      (set! entries (reverse entries))
      (set! descs (reverse descs))
      ;; 1. Dusa Finite-Choice arbiter (transitive causal defeat + closed-set retirement + conflict choice)!
      (let* ((dusa-rec (choice-engine-arbitrate-scopes
                         s.choice-engine descs pol req-tenant req-epoch req-branch query-vt lead-vt
                         depends-on-edges conflict-edges))
             (dusa-ht  (dusa-scope-arbitration-receipt-actions-ht dusa-rec))
             (dusa-ms  (dusa-scope-arbitration-receipt-solve-ms dusa-rec))
             (dusa-mc  (dusa-scope-arbitration-receipt-feasible-models dusa-rec))
             ;; 2. Evaluate through CLOS-MOP policy, refined by Dusa Finite-Choice verdicts.
             (evals
               (map (lambda (e-rec)
                      (let* ((d   (temporal-scope-entry-descriptor e-rec))
                             (ev0 (:- (scope-policy-evaluate pol d req-tenant req-epoch req-branch query-vt lead-vt)
                                      temporal-scope-eval-result))
                             (da  (hash-ref dusa-ht (temporal-scope-descriptor-scope-id d) #f))
                             (ev  (if (and (eq? da 'retired-dusa)
                                           (not (temporal-scope-eval-result-immediate-unload? ev0)))
                                    (make-temporal-scope-eval-result
                                      (temporal-scope-eval-result-scope-id ev0)
                                      'retired-defeated 0 #f #t
                                      (temporal-scope-eval-result-demand-slots ev0))
                                    ev0)))
                        (set! (temporal-scope-entry-last-eval e-rec) ev)
                        ev))
                    entries))
             ;; 3. Exact non-bloating quotas via CLOS-MOP `scope-policy-allocate-quotas`.
             (quotas     (:- (scope-policy-allocate-quotas pol cap dcap evals) :list))
             (q-by-id    (make-hash-table))
             (w-by-id    (make-hash-table))
             (ret-ids-ht (make-hash-table))
             (act-pairs  '()) (sched-ents '())
             (act-cnt 0) (sch-cnt 0) (ret-cnt 0) (tot-q 0))
        (set! s.last-dusa-receipt dusa-rec)
        (let lp ((es entries) (qs quotas))
          (when (and (pair? es) (pair? qs))
            (let* ((er  (:- (car es) temporal-scope-entry))
                   (qe  (:- (car qs) temporal-scope-quota-entry))
                   (sid (temporal-scope-quota-entry-scope-id qe))
                   (lc  (temporal-scope-quota-entry-lifecycle qe))
                   (q   (temporal-scope-quota-entry-quota-slots qe)))
              (set! (temporal-scope-entry-last-quota er) qe)
              (hash-put! q-by-id sid q)
              (hash-put! w-by-id sid (temporal-scope-quota-entry-effective-weight qe))
              (set! tot-q (fx+ tot-q q))
              (cond
                ((eq? lc 'active) (set! act-cnt (fx+ act-cnt 1)) (set! act-pairs (cons (cons qe er) act-pairs)))
                ((temporal-scope-quota-entry-advisory-prewarm? qe)
                 (set! sch-cnt (fx+ sch-cnt 1)) (set! sched-ents (cons er sched-ents)))
                (else (set! ret-cnt (fx+ ret-cnt 1)) (hash-put! ret-ids-ht sid #t))))
            (lp (cdr es) (cdr qs))))
        (set! act-pairs (temporal-scope-sort-active-desc act-pairs))
        (set! s.quota-by-id-ht q-by-id)
        (set! s.weight-by-id-ht w-by-id)
        (set! s.retired-ids-ht ret-ids-ht)
        (if (pair? act-pairs)
          (let ((top-qe (:- (caar act-pairs) temporal-scope-quota-entry)))
            (set! s.active-focal-sid (temporal-scope-quota-entry-scope-id top-qe))
            (set! s.active-focal-weight (temporal-scope-quota-entry-effective-weight top-qe)))
          (begin (set! s.active-focal-sid #f) (set! s.active-focal-weight 0)))
        ;; 4. Per-layer heterogeneous-cap desired lists & dynamic-only `:gerbil-ascent` arbitration!
        (let* ((desired-per-layer (make-vector s.n-layers '()))
               (qcache (make-hash-table-eq))
               (node-seen (make-hash-table-eq))
               (all-nodes '()) (pin-keys '()) (act-keys '()) (ret-keys '()))
          (do ((l 0 (fx+ l 1))) ((fx>= l s.n-layers))
            (let* ((slots  (:- (vector-ref (pre-wired-pool-state-layers-vec pool) l) :vector))
                   (cap-l  (vector-length slots))
                   (dcap-l (:- (vector-ref dcap-v l) :fixnum))
                   (ql-ht  (car (temporal-scope-per-layer-quota-map qcache pol cap-l dcap-l evals)))
                   (ov     (:- (vector-ref s.slot-owner-vec l) :vector))
                   (oc-ht  (vector-ref s.layer-owned-cnt-vec l))
                   (def-ht (make-hash-table-eq)) (des-ht (make-hash-table-eq)) (des-ls '()))
              (temporal-scope-sync-layer-owners! slots ov oc-ht dcap-l cap-l)
              (do ((sl 0 (fx+ sl 1))) ((fx>= sl dcap-l))
                (let ((eid (pre-wired-pool-slot-expert-id (:- (vector-ref slots sl) pre-wired-pool-slot))))
                  (when (fx>= eid 0) (hash-put! def-ht eid #t))))
              (for-each
                (lambda (pr)
                  (let* ((qe  (:- (car pr) temporal-scope-quota-entry))
                         (er  (:- (cdr pr) temporal-scope-entry))
                         (sid (temporal-scope-quota-entry-scope-id qe))
                         (wt  (temporal-scope-quota-entry-effective-weight qe))
                         (q   (hash-ref ql-ht sid 0))
                         (scv (:- (vector-ref (temporal-scope-entry-layer-scores er) l) :s32vector)))
                    (when (fx> q 0)
                      (let ((top-cands (expert-extract-top-candidates scv s.n-experts 1 (fxmin s.n-experts (fx+ q dcap-l))))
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
              (vector-set! s.layer-desired-ht-vec l des-ht)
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
          (let* ((ta0     (%now-ms))
                 (as-rep  (if (null? all-nodes) #f
                            (ascent-analyze-causal-experts-int all-nodes '() pin-keys '() act-keys ret-keys '())))
                 (as-ms   (fl- (%now-ms) ta0))
                 (safe-ht (make-hash-table-eq)) (retc-ht (make-hash-table-eq))
                 (pin-ht  (make-hash-table-eq)) (act-ht  (make-hash-table-eq))
                 (sched-vecs (map temporal-scope-entry-layer-scores sched-ents))
                 (tot-ret-u 0) (tot-pri-u 0) (tot-ff 0) (tot-sw 0) (tot-adv 0)
                 (tot-rehome 0) (tot-lazy-saved 0) (tot-pending 0)
                 (bloat-v 0) (drift-v 0) (def-intact-tot 0) (max-live 0) (min-live 1000000))
            (when as-rep
              (for-each (lambda (k) (hash-put! safe-ht (:- k :fixnum) #t)) (causal-expert-trigger-report-safe-evict as-rep))
              (for-each (lambda (k) (hash-put! retc-ht (:- k :fixnum) #t)) (causal-expert-trigger-report-retracted-cone as-rep))
              (for-each (lambda (k) (hash-put! pin-ht  (:- k :fixnum) #t)) (causal-expert-trigger-report-must-pin as-rep))
              (for-each (lambda (k) (hash-put! act-ht  (:- k :fixnum) #t)) (causal-expert-trigger-report-causal-active as-rep)))
            (def (slot-evict-ok? (sl : :fixnum) (psl : pre-wired-pool-slot) (l : :fixnum) (k : :fixnum) (dcap-l : :fixnum) (cap-l : :fixnum)) => :boolean
              (and (hash-ref safe-ht k #f)
                   (temporal-scope-dynamic-victim-admissible?
                     sl dcap-l cap-l (s32vector-ref live-v l)
                     (fx< sl (fxmin flr dcap-l)) (and (hash-ref pin-ht k #f) #t) (and (hash-ref act-ht k #f) #t)
                     (pre-wired-pool-slot-last-gpu-epoch psl) comp-ep
                     (pre-wired-pool-slot-pinned-wave-epoch psl) next-wp)))
            ;; 5. Per-layer Anti-Zombie/Re-Home -> Demand-Backed Lazy Trim -> Batched Bind + Bind-Matched Advise (`DHT-9`)!
            (do ((l 0 (fx+ l 1))) ((fx>= l s.n-layers))
              (let* ((slots  (:- (vector-ref (pre-wired-pool-state-layers-vec pool) l) :vector))
                     (cap-l  (vector-length slots))
                     (dcap-l (:- (vector-ref dcap-v l) :fixnum))
                     (qpr    (temporal-scope-per-layer-quota-map qcache pol cap-l dcap-l evals))
                     (ql-ht  (car qpr)) (tot-ql (:- (cdr qpr) :fixnum))
                     (e2s    (:- (vector-ref (pre-wired-pool-state-e2s-vec pool) l) :s32vector))
                     (ov     (:- (vector-ref s.slot-owner-vec l) :vector))
                     (oc-ht  (vector-ref s.layer-owned-cnt-vec l))
                     (des-ls (:- (vector-ref desired-per-layer l) :list))
                     (des-ht (vector-ref s.layer-desired-ht-vec l))
                     (lay    (:- (vector-ref lays l) pre-wired-slab-layer))
                     (unbind-sl '()) (bind-plans '()))
                (do ((sl dcap-l (fx+ sl 1))) ((fx>= sl cap-l))
                  (let* ((psl (:- (vector-ref slots sl) pre-wired-pool-slot))
                         (eid (pre-wired-pool-slot-expert-id psl)))
                    (when (fx>= eid 0)
                      (let ((k (batched-layer-expert-key l eid)))
                        (when (hash-ref retc-ht k #f)
                          (let ((sup (hash-ref des-ht eid #f)))
                            (if (and (pair? sup)
                                     (scope-policy-admit-rehome?
                                       pol #t (:- (cdr sup) :fixnum)
                                       (hash-ref ql-ht (car sup) 0) (hash-ref oc-ht (car sup) 0)))
                              (begin (%set-slot-owner! s l sl (car sup)) (set! tot-rehome (fx+ tot-rehome 1)))
                              (when (and (slot-evict-ok? sl psl l k dcap-l cap-l)
                                         (temporal-scope-stage-unbind-slot! s.drv s.slot-owner-vec s.layer-owned-cnt-vec l sl))
                                (set! unbind-sl (cons sl unbind-sl)) (set! tot-ret-u (fx+ tot-ret-u 1))))))))))
                (let ((miss-need 0) (free-dyn 0) (tot-excess 0) (oq-cands '()) (owned-by-sid (make-hash-table))
                      (slice-b (+ (pre-wired-slab-layer-gu-stride lay)
                                  (pre-wired-slab-layer-up-stride lay)
                                  (pre-wired-slab-layer-dn-stride lay))))
                  (for-each (lambda (dv) (when (fx< (s32vector-ref e2s (:- (vector-ref dv 0) :fixnum)) 0)
                                           (set! miss-need (fx+ miss-need 1)))) des-ls)
                  (let ((sync-cap (ect-moe-reconcile-sync-bind-cap miss-need s.n-layers s.n-experts slice-b)))
                    (do ((sl dcap-l (fx+ sl 1))) ((fx>= sl cap-l))
                      (let* ((psl (:- (vector-ref slots sl) pre-wired-pool-slot))
                             (eid (pre-wired-pool-slot-expert-id psl)) (ow (vector-ref ov sl)))
                        (if (fx< eid 0) (set! free-dyn (fx+ free-dyn 1))
                          (when (string? ow) (hash-put! owned-by-sid ow (cons sl (hash-ref owned-by-sid ow '())))))))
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
                                                                (pre-wired-pool-slot-last-used-tick psl)) cands)))))
                                sl-list)
                              (let lp ((cs (temporal-scope-sort-evict-cands cands)) (r excess))
                                (when (and (fx> r 0) (pair? cs))
                                  (set! oq-cands (cons (car cs) oq-cands)) (lp (cdr cs) (fx- r 1))))))))
                      owned-by-sid)
                    (let* ((trim-b (:- (scope-policy-trim-budget pol tot-excess sync-cap free-dyn) :fixnum)))
                      (set! tot-lazy-saved (fx+ tot-lazy-saved (fxmax 0 (fx- tot-excess trim-b))))
                      (when (fx> trim-b 0)
                        (let lp ((cs (temporal-scope-sort-evict-cands oq-cands)) (r trim-b))
                          (when (and (fx> r 0) (pair? cs))
                            (let ((sl (:- (vector-ref (car cs) 0) :fixnum)))
                              (when (temporal-scope-stage-unbind-slot! s.drv s.slot-owner-vec s.layer-owned-cnt-vec l sl)
                                (set! unbind-sl (cons sl unbind-sl)) (set! tot-pri-u (fx+ tot-pri-u 1))))
                            (lp (cdr cs) (fx- r 1))))))
                    (let-values (((bp2 ub2 ff-i sw-i pu-i)
                                  (temporal-scope-reconcile-bind-layer!
                                    s.drv s.slot-owner-vec s.layer-owned-cnt-vec
                                    l slots e2s ov des-ls des-ht retc-ht w-by-id
                                    dcap-l cap-l sync-cap slot-evict-ok? unbind-sl)))
                      (set! bind-plans bp2) (set! unbind-sl ub2)
                      (set! tot-ff (fx+ tot-ff ff-i)) (set! tot-sw (fx+ tot-sw sw-i))
                      (set! tot-pri-u (fx+ tot-pri-u pu-i))
                      (set! tot-pending (fx+ tot-pending (fxmax 0 (fx- miss-need (fx+ ff-i sw-i)))))
                      (when (pair? bind-plans)
                        (let ((ac (ect-moe-reconcile-bind-matched-advise-cap (length bind-plans) s.n-layers s.n-experts slice-b)))
                          (when (fx> ac 0) (temporal-scope-advise-bound-layer! prog lay bind-plans ac))))
                      (when (or (pair? unbind-sl) (pair? bind-plans))
                        (pre-wired-expert-slab-driver-materialize-tier1-binds! s.drv lay (reverse bind-plans) (reverse unbind-sl)))
                      (let ((eff-pmax (ect-moe-scheduled-prewarm-advise-cap pmax s.n-layers s.n-experts slice-b)))
                        (when (and (fx> eff-pmax 0) (pair? sched-vecs))
                          (set! tot-adv (fx+ tot-adv (temporal-scope-advise-scheduled-layer! prog lay e2s sched-vecs l s.n-experts eff-pmax))))))))
                (let-values (((def-live tot-live b-inc d-inc)
                              (temporal-scope-audit-layer-state slots ov oc-ht dcap-l cap-l tot-ql)))
                  (%refresh-layer-victim-prios! s l slots dcap-l cap-l)
                  (set! def-intact-tot (fx+ def-intact-tot def-live))
                  (when (fx> tot-live max-live) (set! max-live tot-live))
                  (when (fx< tot-live min-live) (set! min-live tot-live))
                  (set! bloat-v (fx+ bloat-v b-inc)) (set! drift-v (fx+ drift-v d-inc)))))
            (let* ((rec-ms (fl- (%now-ms) t0))
                   (rep (make-temporal-scope-reconcile-report
                          cap dcap def-intact-tot def-exp dyn-cap tot-q max-live min-live bloat-v
                          act-cnt sch-cnt ret-cnt tot-ret-u tot-pri-u tot-ff tot-sw tot-adv
                          tot-rehome tot-lazy-saved drift-v dusa-mc dusa-ms as-ms rec-ms quotas)))
              (set! s.reconcile-runs (fx+ s.reconcile-runs 1))
              (set! s.total-retracted-unload (fx+ s.total-retracted-unload tot-ret-u))
              (set! s.total-priority-unload (fx+ s.total-priority-unload tot-pri-u))
              (set! s.total-free-fills (fx+ s.total-free-fills tot-ff))
              (set! s.total-priority-swaps (fx+ s.total-priority-swaps tot-sw))
              (set! s.total-scheduled-advs (fx+ s.total-scheduled-advs tot-adv))
              (set! s.total-shared-rehomes (fx+ s.total-shared-rehomes tot-rehome))
              (set! s.total-lazy-demotes-saved (fx+ s.total-lazy-demotes-saved tot-lazy-saved))
              (set! s.total-bloat-violations (fx+ s.total-bloat-violations bloat-v))
              (set! s.total-ownership-drift (fx+ s.total-ownership-drift drift-v))
              (set! s.total-dusa-ms (fl+ s.total-dusa-ms dusa-ms))
              (set! s.total-ascent-ms (fl+ s.total-ascent-ms as-ms))
              (set! s.total-reconcile-ms (fl+ s.total-reconcile-ms rec-ms))
              (s32vector-set! atv 4 0) (s32vector-set! atv 5 tot-pending)
              (s32vector-set! atv 6 klo) (s32vector-set! atv 7 khi)
              (s32vector-set! atv 8 (pre-wired-expert-slab-driver-slice-unbinds s.drv))
              (set! s.last-report rep) rep))))))))))

(def (temporal-scope-scheduler-stats (sch : temporal-scope-scheduler)) => :list
  (using (s sch :- temporal-scope-scheduler)
    (let* ((pool (:- (pre-wired-expert-slab-driver-pool s.drv) pre-wired-pool-state))
           (cap  (pre-wired-pool-state-cap-per-layer pool)))
      (list (cons 'cap-per-layer cap) (cons 'layer-caps (temporal-scope-layer-caps-vec s.drv))
            (cons 'default-cap s.default-cap) (cons 'dynamic-envelope (fx- cap s.default-cap))
            (cons 'default-mounted? s.default-mounted?) (cons 'registered-scopes (hash-length s.scopes-ht))
            (cons 'rebalance-count s.rebalance-count) (cons 'default-refine-count s.default-refine-count)
            (cons 'reconcile-runs s.reconcile-runs) (cons 'retracted-unloaded s.total-retracted-unload)
            (cons 'priority-unloaded s.total-priority-unload) (cons 'free-fills s.total-free-fills)
            (cons 'priority-swaps s.total-priority-swaps) (cons 'scheduled-advises s.total-scheduled-advs)
            (cons 'shared-rehomes s.total-shared-rehomes) (cons 'lazy-demotes-saved s.total-lazy-demotes-saved)
            (cons 'live-decode-mutations s.total-live-decode-mutations)
            (cons 'bloat-violations s.total-bloat-violations) (cons 'ownership-drift s.total-ownership-drift)
            (cons 'total-dusa-ms s.total-dusa-ms) (cons 'total-ascent-ms s.total-ascent-ms)
            (cons 'total-reconcile-ms s.total-reconcile-ms)))))
