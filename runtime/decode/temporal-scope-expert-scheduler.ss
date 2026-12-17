;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified Percentage-Bounded POO Scope & Temporal-Causal Expert Residency
;;; Scheduler (`runtime/decode/temporal-scope-expert-scheduler.ss`).
;;;
;;; Treats `DefaultPersistentScope.` (`[0 .. default-cap - 1]`) as a permanently
;;; pinned non-reloaded base scope and manages all dynamic scopes within the
;;; exact remaining percentage envelope `[default-cap .. cap - 1]` via:
;;;   - Tier-1 Std percentage-quota algebra (`std/lease/temporal-scope-expert-quota`),
;;;   - Single-session batched `:gerbil-ascent` stratified Datalog arbitration
;;;     (`ascent-analyze-causal-experts-int`),
;;;   - Immediate Tier-0 unloading of `DEADLINE`-expired, `CLOSED`, `DRed`-defeated,
;;;     shadowed, and isolated scopes,
;;;   - Advisory-only `MADV_WILLNEED` pre-warming for `SCHEDULED` lookahead scopes
;;;     (`0` Tier-1 evictions),
;;;   - Real per-layer Metal routing footprint capture (`prefill-hist` + `wave-touch`
;;;     + resident slot frequency deltas) with ZERO hardcoded domains or models.
;;;
;;; Strictly pure Gerbil Scheme + POO: ZERO C/FFI, ZERO raw I/O, ZERO raw mutexes,
;;; `GLOBAL_SCC = 0`.

(import :std/sync/concurrent
        (only-in :clan/poo/object .@ .mix)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
        :tao3k/kontinuum/std/lease/expert-base-core-and-ascent-policy
        :tao3k/kontinuum/std/lease/online-expert-residency-convergence
        :tao3k/kontinuum/std/lease/temporal-scope-expert-quota
        "device-program.ss"
        "expert-trigger.ss"
        "pre-wired-transient-staging.ss"
        "pre-wired-expert-slab-driver.ss"
        "expert-lazy-loader.ss")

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
  temporal-scope-reconcile!
  temporal-scope-scheduler-stats)

(declare (block) (standard-bindings) (extended-bindings))

(def +temporal-scope-schedulers-by-drv+ (make-concurrent-table 16 eq? eq?-hash))

(def (%now-ms) => :flonum
  (fl* (host-clock-now-s) 1000.0))

(def (%make-layer-score-vecs (nl : :fixnum) (E : :fixnum)) => :vector
  (let ((v (make-vector nl #f)))
    (do ((l 0 (fx+ l 1))) ((fx>= l nl) v)
      (vector-set! v l (make-s32vector E 0)))))

(def (%make-slot-owner-vecs (nl : :fixnum) (cap : :fixnum)) => :vector
  (let ((v (make-vector nl #f)))
    (do ((l 0 (fx+ l 1))) ((fx>= l nl) v)
      (vector-set! v l (make-vector cap #f)))))

(defstruct temporal-scope-entry
  ((descriptor     : temporal-scope-descriptor)
   (layer-scores   : :vector)    ;; vector(L) of s32vector(E)
   (turns-observed : :fixnum)
   (last-eval      : :t)         ;; `#f` or `temporal-scope-eval-result`
   (last-quota     : :t)         ;; `#f` or `temporal-scope-quota-entry`
   (last-turn-seq  : :fixnum))
  transparent: #t)

(defstruct temporal-scope-reconcile-report
  ((cap-per-layer        : :fixnum)
   (default-cap          : :fixnum)
   (default-intact-slots : :fixnum)
   (default-expected     : :fixnum)
   (dynamic-envelope     : :fixnum)
   (total-quota-assigned : :fixnum)
   (max-live-slots       : :fixnum)
   (min-live-slots       : :fixnum)
   (bloat-violations     : :fixnum)
   (active-scope-count   : :fixnum)
   (scheduled-scope-count : :fixnum)
   (retired-scope-count  : :fixnum)
   (retracted-unloaded   : :fixnum)
   (priority-unloaded    : :fixnum)
   (free-fills           : :fixnum)
   (priority-swaps       : :fixnum)
   (scheduled-advises    : :fixnum)
   (ascent-ms            : :flonum)
   (reconcile-ms         : :flonum)
   (quota-entries        : :list))
  transparent: #t
  final: #t)

(defstruct temporal-scope-scheduler
  ((drv                    : pre-wired-expert-slab-driver)
   (n-layers               : :fixnum)
   (n-experts              : :fixnum)
   (policy                 : :t)
   (floor-count            : :fixnum)
   (default-cap            : :fixnum)
   (default-mounted?       : :boolean)
   (turn-seq               : :fixnum)
   (scopes-ht              : :t)       ;; `scope-id (string) -> temporal-scope-entry`
   (slot-owner-vec         : :vector)  ;; `vector(L)` of `vector(cap)` -> `#f | scope-id`
   ;; Turn routing capture snapshots (for exact delta observation of live GPU routing)
   (capture-slot-freq-snap : :vector)  ;; `vector(L)` of `s32vector(E)`
   (capture-wtc-snap       : :vector)  ;; `vector(L)` of `s32vector(E)`
   (capture-ghost-snap     : :vector)  ;; `vector(L)` of `s32vector(E)`
   ;; Cumulative telemetry
   (reconcile-runs         : :fixnum)
   (total-retracted-unload : :fixnum)
   (total-priority-unload  : :fixnum)
   (total-free-fills       : :fixnum)
   (total-priority-swaps   : :fixnum)
   (total-scheduled-advs   : :fixnum)
   (total-bloat-violations : :fixnum)
   (total-ascent-ms        : :flonum)
   (total-reconcile-ms     : :flonum)
   (last-report            : :t))
  transparent: #t)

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
                   (cfg  (resolve-percentage-quota-policy PercentageQuotaEnvelopePolicy.))
                   (flr  (fxmin cap 4))
                   (dcap (compute-default-scope-cap
                           cap flr (percentage-quota-policy-config-default-scope-pct-q16 cfg)))
                   (sch  (make-temporal-scope-scheduler
                           d nl E PercentageQuotaEnvelopePolicy. flr dcap #f 0
                           (make-hash-table)
                           (%make-slot-owner-vecs nl cap)
                           (%make-layer-score-vecs nl E)
                           (%make-layer-score-vecs nl E)
                           (%make-layer-score-vecs nl E)
                           0 0 0 0 0 0 0 0.0 0.0 #f)))
              (concurrent-table-set! +temporal-scope-schedulers-by-drv+ d sch)
              sch))))))

(def (temporal-scope-scheduler-for-prog prog)
  (let ((drv (and prog (pre-wired-expert-slab-driver-for-prog prog))))
    (and drv (temporal-scope-scheduler-for-driver drv))))

(def (temporal-scope-scheduler-set-policy! (sch : temporal-scope-scheduler) policy
                                           floor-count: (floor-count #f)) => :fixnum
  (using (s sch :- temporal-scope-scheduler)
    (let* ((eff  (if policy (.mix policy PercentageQuotaEnvelopePolicy.) PercentageQuotaEnvelopePolicy.))
           (cfg  (resolve-percentage-quota-policy eff))
           (pool (:- (pre-wired-expert-slab-driver-pool s.drv) pre-wired-pool-state))
           (stg  (:- (pre-wired-expert-slab-driver-staging s.drv) pre-wired-transient-staging))
           (cap  (pre-wired-pool-state-cap-per-layer pool))
           (flr  (if (fixnum? floor-count) (fxmax 0 (fxmin cap (:- floor-count :fixnum))) s.floor-count))
           (dcap (compute-default-scope-cap
                   cap flr (percentage-quota-policy-config-default-scope-pct-q16 cfg))))
      (set! s.policy eff)
      (set! s.floor-count flr)
      (set! s.default-cap dcap)
      (pre-wired-transient-set-base-core-cap! stg dcap)
      dcap)))

;; Mount the persistent `DefaultPersistentScope.` ONCE into `[0 .. default-cap - 1]`.
;; Never hot-reloaded or evicted by dynamic scope reconciliation (`Patch.frame`).
(def (temporal-scope-mount-default! (sch : temporal-scope-scheduler)
                                    (layer-eids-vec : :vector)
                                    default-pct-q16: (default-pct-q16 #f)
                                    floor-count: (floor-count #f))
  (using (s sch :- temporal-scope-scheduler)
    (let* ((pool (:- (pre-wired-expert-slab-driver-pool s.drv) pre-wired-pool-state))
           (stg  (:- (pre-wired-expert-slab-driver-staging s.drv) pre-wired-transient-staging))
           (cap  (pre-wired-pool-state-cap-per-layer pool))
           (cfg  (resolve-percentage-quota-policy s.policy))
           (pct  (if (fixnum? default-pct-q16)
                   (:- default-pct-q16 :fixnum)
                   (percentage-quota-policy-config-default-scope-pct-q16 cfg)))
           (flr  (if (fixnum? floor-count) (fxmax 0 (fxmin cap (:- floor-count :fixnum))) s.floor-count))
           (dcap (compute-default-scope-cap cap flr pct)))
      (set! s.floor-count flr)
      (set! s.default-cap dcap)
      (pre-wired-transient-set-base-core-cap! stg dcap)
      (let-values (((bound advs) (expert-bind-base-core-layers! s.drv dcap layer-eids-vec)))
        (set! s.default-mounted? #t)
        (values dcap bound advs)))))

(def (temporal-scope-upsert! (sch : temporal-scope-scheduler)
                             (desc : temporal-scope-descriptor)) => temporal-scope-entry
  (using (s sch :- temporal-scope-scheduler)
    (let* ((sid (temporal-scope-descriptor-scope-id desc))
           (cur (hash-ref s.scopes-ht sid #f)))
      (if (temporal-scope-entry? cur)
        (let ((e (:- cur temporal-scope-entry)))
          (set! (temporal-scope-entry-descriptor e) desc)
          e)
        (let ((e (make-temporal-scope-entry
                   desc (%make-layer-score-vecs s.n-layers s.n-experts) 0 #f #f s.turn-seq)))
          (hash-put! s.scopes-ht sid e)
          e)))))

;; Seed a dynamic scope's per-layer expert histogram from observed scores or prior footprints.
(def (temporal-scope-seed-footprint! (sch : temporal-scope-scheduler)
                                     (scope-id : :string)
                                     (layer-scores-or-lists : :vector)
                                     scale: (scale : :fixnum := 1)) => :boolean
  (using (s sch :- temporal-scope-scheduler)
    (let ((ent (hash-ref s.scopes-ht scope-id #f)))
      (if (not (temporal-scope-entry? ent))
        #f
        (let ((dst-v (temporal-scope-entry-layer-scores (:- ent temporal-scope-entry)))
              (nl    (fxmin s.n-layers (vector-length layer-scores-or-lists)))
              (sc    (fxmax 1 scale)))
          (do ((l 0 (fx+ l 1))) ((fx>= l nl))
            (let ((dst (:- (vector-ref dst-v l) :s32vector))
                  (src (vector-ref layer-scores-or-lists l)))
              (cond
                ((s32vector? src)
                 (let ((E (fxmin s.n-experts (s32vector-length (:- src :s32vector)))))
                   (do ((e 0 (fx+ e 1))) ((fx>= e E))
                     (let ((v (s32vector-ref (:- src :s32vector) e)))
                       (when (fx> v 0)
                         (s32vector-set! dst e (fxmin 1000000 (fx+ (s32vector-ref dst e) (fx* v sc)))))))))
                ((list? src)
                 (for-each
                   (lambda (item)
                     (let* ((eid (if (pair? item) (:- (car item) :fixnum) (:- item :fixnum)))
                            (wt  (if (pair? item) (fxmax 1 (:- (cdr item) :fixnum)) 8)))
                       (when (and (fx>= eid 0) (fx< eid s.n-experts))
                         (s32vector-set! dst eid (fxmin 1000000 (fx+ (s32vector-ref dst eid) (fx* wt sc)))))))
                   src)))))
          (set! (temporal-scope-entry-turns-observed (:- ent temporal-scope-entry))
            (fx+ (temporal-scope-entry-turns-observed (:- ent temporal-scope-entry)) 1))
          #t)))))

(def (%clone-desc-flags (d : temporal-scope-descriptor)
                        (closed? : :boolean) (defeated? : :boolean) (shadowed? : :boolean))
  => temporal-scope-descriptor
  (using (x d :- temporal-scope-descriptor)
    (make-temporal-scope-descriptor
      x.scope-id x.scope-kind x.tenant-hash x.corpus-epoch x.branch-id
      x.authority x.gql-hop x.c4-rank x.turn-age x.valid-start x.valid-end
      closed? defeated? shadowed? x.demand-slots x.tags x.source-ids)))

(def (temporal-scope-mark-defeated! (sch : temporal-scope-scheduler) (scope-id : :string)) => :boolean
  (using (s sch :- temporal-scope-scheduler)
    (let ((ent (hash-ref s.scopes-ht scope-id #f)))
      (if (not (temporal-scope-entry? ent))
        #f
        (let* ((e (:- ent temporal-scope-entry))
               (d (temporal-scope-entry-descriptor e)))
          (set! (temporal-scope-entry-descriptor e)
            (%clone-desc-flags d (temporal-scope-descriptor-closed? d) #t
                               (temporal-scope-descriptor-shadowed? d)))
          #t)))))

(def (temporal-scope-mark-closed! (sch : temporal-scope-scheduler) (scope-id : :string)) => :boolean
  (using (s sch :- temporal-scope-scheduler)
    (let ((ent (hash-ref s.scopes-ht scope-id #f)))
      (if (not (temporal-scope-entry? ent))
        #f
        (let* ((e (:- ent temporal-scope-entry))
               (d (temporal-scope-entry-descriptor e)))
          (set! (temporal-scope-entry-descriptor e)
            (%clone-desc-flags d #t (temporal-scope-descriptor-defeated? d)
                               (temporal-scope-descriptor-shadowed? d)))
          #t)))))

(def (temporal-scope-remove! (sch : temporal-scope-scheduler) (scope-id : :string)) => :void
  (using (s sch :- temporal-scope-scheduler)
    (hash-remove! s.scopes-ht scope-id)
    (do ((l 0 (fx+ l 1))) ((fx>= l s.n-layers))
      (let* ((ov  (:- (vector-ref s.slot-owner-vec l) :vector))
             (cap (vector-length ov)))
        (do ((sl 0 (fx+ sl 1))) ((fx>= sl cap))
          (let ((ow (vector-ref ov sl)))
            (when (and (string? ow) (string=? ow scope-id))
              (vector-set! ov sl #f)))))))
  (void))

;; Snapshot live Metal 3 MoE routing counters before prefill+decode so we capture
;; exact turn-local deltas (BOTH resident Tier-1 hits AND cold misses!).
(def (temporal-scope-begin-turn-capture! (sch : temporal-scope-scheduler)) => :void
  (using (s sch :- temporal-scope-scheduler)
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
          (do ((sl 0 (fx+ sl 1))) ((fx>= sl cap))
            (let* ((psl (:- (vector-ref slots sl) pre-wired-pool-slot))
                   (eid (pre-wired-pool-slot-expert-id psl)))
              (when (and (fx>= eid 0) (fx< eid s.n-experts))
                (s32vector-set! sf-snap eid (pre-wired-pool-slot-freq psl)))))))))
  (void))

;; Commit the turn's exact live GPU routing deltas into the focal dynamic scope(s).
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
                    ;; Exponential decay (`3/4`) keeps scope footprints fresh without unbounded drift.
                    (do ((e 0 (fx+ e 1))) ((fx>= e s.n-experts))
                      (let* ((prev (s32vector-ref dst e))
                             (pf   (s32vector-ref pf-l e))
                             (dwt  (fxmax 0 (fx- (s32vector-ref wtc e) (s32vector-ref wt-snap e))))
                             (dgf  (fxmax 0 (fx- (s32vector-ref gfv-l e) (s32vector-ref gf-snap e))))
                             (add  (fx+ pf (fx+ (fx* dwt 4) dgf))))
                        (when (or (fx> prev 0) (fx> add 0))
                          (let ((dec (fxquotient (fx* prev 3) 4)))
                            (s32vector-set! dst e (fxmin 1000000 (fx+ dec add)))
                            (when (fx> add 0) (set! tot-delta (fx+ tot-delta 1)))))))
                    ;; Add positive resident slot frequency deltas & claim unowned live dynamic slots for `sid`.
                    (let ((ov (:- (vector-ref s.slot-owner-vec l) :vector)))
                      (do ((sl 0 (fx+ sl 1))) ((fx>= sl cap))
                        (let* ((psl (:- (vector-ref slots sl) pre-wired-pool-slot))
                               (eid (pre-wired-pool-slot-expert-id psl)))
                          (when (and (fx>= eid 0) (fx< eid s.n-experts))
                            (let ((df (fxmax 0 (fx- (pre-wired-pool-slot-freq psl) (s32vector-ref sf-snap eid)))))
                              (when (fx> df 0)
                                (s32vector-set! dst eid (fxmin 1000000 (fx+ (s32vector-ref dst eid) (fx* df 2))))
                                (set! tot-delta (fx+ tot-delta 1))
                                (when (and (fx>= sl s.default-cap) (not (vector-ref ov sl)))
                                  (vector-set! ov sl sid))))))))))
                (set! (temporal-scope-entry-turns-observed e-rec) (fx+ (temporal-scope-entry-turns-observed e-rec) 1))
                (set! (temporal-scope-entry-last-turn-seq e-rec) s.turn-seq)))))
        focal-scope-ids)
      tot-delta)))

(def (%sort-active-scopes-desc (xs : :list)) => :list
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

(def (%sort-evict-cands (xs : :list)) => :list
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

(def (%unbind-dynamic-slot! (drv : pre-wired-expert-slab-driver)
                            (li : :fixnum) (slot-idx : :fixnum)
                            (ov : :vector)) => :boolean
  (let* ((pool   (:- (pre-wired-expert-slab-driver-pool drv) pre-wired-pool-state))
         (stg    (:- (pre-wired-expert-slab-driver-staging drv) pre-wired-transient-staging))
         (lay    (:- (vector-ref (pre-wired-expert-slab-driver-layers drv) li) pre-wired-slab-layer))
         (slots  (:- (vector-ref (pre-wired-pool-state-layers-vec pool) li) :vector))
         (e2s    (:- (vector-ref (pre-wired-pool-state-e2s-vec pool) li) :s32vector))
         (live-v (pre-wired-transient-staging-layer-live-hot stg))
         (hcnts  (pre-wired-pool-state-hot-counts pool))
         (sl     (:- (vector-ref slots slot-idx) pre-wired-pool-slot))
         (eid    (pre-wired-pool-slot-expert-id sl)))
    (if (fx< eid 0)
      #f
      (begin
        (s32vector-set! e2s eid -1)
        (set! (pre-wired-pool-slot-expert-id sl) -1)
        (set! (pre-wired-pool-slot-freq sl) 0)
        (set! (pre-wired-pool-slot-hot? sl) #f)
        (vector-set! ov slot-idx #f)
        (let ((nlive (fxmax 0 (fx- (s32vector-ref live-v li) 1))))
          (s32vector-set! live-v li nlive)
          (s32vector-set! hcnts li nlive))
        (pre-wired-expert-slab-driver-materialize-tier1-binds! drv lay '() (list slot-idx))
        #t))))

(def (%bind-dynamic-slot! (drv : pre-wired-expert-slab-driver)
                          (li : :fixnum) (slot-idx : :fixnum)
                          (eid : :fixnum) (init-freq : :fixnum)
                          (owner-sid : :string) (ov : :vector)) => :boolean
  (let* ((prog   (pre-wired-expert-slab-driver-prog drv))
         (pool   (:- (pre-wired-expert-slab-driver-pool drv) pre-wired-pool-state))
         (stg    (:- (pre-wired-expert-slab-driver-staging drv) pre-wired-transient-staging))
         (lay    (:- (vector-ref (pre-wired-expert-slab-driver-layers drv) li) pre-wired-slab-layer))
         (slots  (:- (vector-ref (pre-wired-pool-state-layers-vec pool) li) :vector))
         (e2s    (:- (vector-ref (pre-wired-pool-state-e2s-vec pool) li) :s32vector))
         (cap    (pre-wired-pool-state-cap-per-layer pool))
         (live-v (pre-wired-transient-staging-layer-live-hot stg))
         (hcnts  (pre-wired-pool-state-hot-counts pool))
         (gs     (pre-wired-slab-layer-gu-stride lay))
         (ds     (pre-wired-slab-layer-dn-stride lay))
         (sl     (:- (vector-ref slots slot-idx) pre-wired-pool-slot)))
    (if (or (fx>= (pre-wired-pool-slot-expert-id sl) 0) (fx>= (s32vector-ref e2s eid) 0))
      #f
      (let ((tk     (fx+ (pre-wired-pool-state-tick-counter pool) 1))
            (gu-off (nd11-slice-byte-off (pre-wired-slab-layer-gu-base-off lay) eid gs))
            (dn-off (nd11-slice-byte-off (pre-wired-slab-layer-dn-base-off lay) eid ds)))
        (gpu-prog-advise-file-range! prog (pre-wired-slab-layer-gu-path lay) gu-off gs)
        (gpu-prog-advise-file-range! prog (pre-wired-slab-layer-dn-path lay) dn-off ds)
        (set! (pre-wired-pool-state-tick-counter pool) tk)
        (set! (pre-wired-pool-slot-expert-id sl) eid)
        (set! (pre-wired-pool-slot-freq sl) (fxmax 2 (fxmin 32 init-freq)))
        (set! (pre-wired-pool-slot-last-used-tick sl) tk)
        (set! (pre-wired-pool-slot-hot? sl) #t)
        (s32vector-set! e2s eid slot-idx)
        (vector-set! ov slot-idx owner-sid)
        (let ((nlive (fxmin cap (fx+ (s32vector-ref live-v li) 1))))
          (s32vector-set! live-v li nlive)
          (s32vector-set! hcnts li nlive))
        (set! (pre-wired-transient-staging-hot-core-fills stg)
          (fx+ (pre-wired-transient-staging-hot-core-fills stg) 1))
        (pre-wired-expert-slab-driver-materialize-tier1-binds! drv lay (list (cons eid slot-idx)) '())
        #t))))

;; Reconcile ALL dynamic scopes at `(req-tenant, req-epoch, req-branch, query-vt)`
;; under strict percentage-bounded non-bloating conservation and DefaultScope isolation.
(def (temporal-scope-reconcile! (sch : temporal-scope-scheduler)
                                (req-tenant : :integer)
                                (req-epoch : :fixnum)
                                (req-branch : :fixnum)
                                (query-vt : :fixnum)
                                prewarm-lead-vt: (prewarm-lead-vt #f)) => temporal-scope-reconcile-report
  (using (s sch :- temporal-scope-scheduler)
    (let* ((t0      (%now-ms))
           (cfg     (resolve-percentage-quota-policy s.policy))
           (pool    (:- (pre-wired-expert-slab-driver-pool s.drv) pre-wired-pool-state))
           (stg     (:- (pre-wired-expert-slab-driver-staging s.drv) pre-wired-transient-staging))
           (prog    (pre-wired-expert-slab-driver-prog s.drv))
           (cap     (pre-wired-pool-state-cap-per-layer pool))
           (flr     (fxmin cap s.floor-count))
           (dcap    (compute-default-scope-cap cap flr (percentage-quota-policy-config-default-scope-pct-q16 cfg)))
           (dyn-cap (fx- cap dcap))
           (lead-vt (if (fixnum? prewarm-lead-vt)
                      (:- prewarm-lead-vt :fixnum)
                      (percentage-quota-policy-config-scheduled-prewarm-lead-vt cfg)))
           (pmax    (percentage-quota-policy-config-scheduled-prewarm-max-exps cfg))
           (comp-ep (pre-wired-pool-state-completed-epoch pool))
           (next-wp (fx+ (pre-wired-expert-slab-driver-wave-epoch s.drv) 1))
           (live-v  (pre-wired-transient-staging-layer-live-hot stg))
           (entries '())
           (evals   '()))
      (set! s.default-cap dcap)
      (set! s.turn-seq (fx+ s.turn-seq 1))
      (pre-wired-transient-set-base-core-cap! stg dcap)
      ;; 1. Collect & evaluate every registered dynamic scope via Tier-1 Std SSOT.
      (hash-for-each
        (lambda (_sid ent)
          (let* ((e-rec (:- ent temporal-scope-entry))
                 (ev    (evaluate-temporal-scope
                          (temporal-scope-entry-descriptor e-rec)
                          req-tenant req-epoch req-branch query-vt lead-vt)))
            (set! (temporal-scope-entry-last-eval e-rec) ev)
            (set! entries (cons e-rec entries))
            (set! evals (cons ev evals))))
        s.scopes-ht)
      (set! entries (reverse entries))
      (set! evals (reverse evals))
      ;; 2. Allocate exact non-bloating percentage-bounded quotas (`dcap + Σ q <= cap`).
      (let* ((quotas     (allocate-percentage-bounded-scope-quotas cap dcap evals))
             (q-by-id    (make-hash-table))
             (w-by-id    (make-hash-table))
             (act-pairs  '())
             (sched-ents '())
             (ret-ids-ht (make-hash-table))
             (act-cnt    0)
             (sch-cnt    0)
             (ret-cnt    0)
             (tot-q      0))
        (let lp ((es entries) (qs quotas))
          (when (and (pair? es) (pair? qs))
            (let* ((er  (:- (car es) temporal-scope-entry))
                   (qe  (:- (car qs) temporal-scope-quota-entry))
                   (sid (temporal-scope-quota-entry-scope-id qe))
                   (lc  (temporal-scope-quota-entry-lifecycle qe)))
              (set! (temporal-scope-entry-last-quota er) qe)
              (hash-put! q-by-id sid qe)
              (hash-put! w-by-id sid (temporal-scope-quota-entry-effective-weight qe))
              (set! tot-q (fx+ tot-q (temporal-scope-quota-entry-quota-slots qe)))
              (cond
                ((eq? lc 'active)
                 (set! act-cnt (fx+ act-cnt 1))
                 (set! act-pairs (cons (cons qe er) act-pairs)))
                ((temporal-scope-quota-entry-advisory-prewarm? qe)
                 (set! sch-cnt (fx+ sch-cnt 1))
                 (set! sched-ents (cons er sched-ents)))
                (else
                 (set! ret-cnt (fx+ ret-cnt 1))
                 (hash-put! ret-ids-ht sid #t))))
            (lp (cdr es) (cdr qs))))
        (set! act-pairs (%sort-active-scopes-desc act-pairs))
        ;; 3. Build per-layer desired active expert lists (capped by each scope's exact quota!)
        ;;    and single-session batched `:gerbil-ascent` EDB facts.
        (let* ((desired-per-layer (make-vector s.n-layers '())) ;; vector(L) of list of `(eid scope-id weight score)`
               (desired-ht-vec    (make-vector s.n-layers #f))
               (all-nodes '()) (flr-keys '()) (pin-keys '()) (act-keys '()) (ret-keys '()))
          (do ((l 0 (fx+ l 1))) ((fx>= l s.n-layers))
            (let* ((slots (:- (vector-ref (pre-wired-pool-state-layers-vec pool) l) :vector))
                   (ov    (:- (vector-ref s.slot-owner-vec l) :vector))
                   (def-ht (make-hash-table-eq))
                   (des-ht (make-hash-table-eq))
                   (des-ls '()))
              ;; Mark DefaultScope experts `[0 .. dcap - 1]` as immutable floor anchors.
              (do ((sl 0 (fx+ sl 1))) ((fx>= sl dcap))
                (let ((eid (pre-wired-pool-slot-expert-id (:- (vector-ref slots sl) pre-wired-pool-slot))))
                  (when (fx>= eid 0)
                    (hash-put! def-ht eid #t)
                    (let ((k (batched-layer-expert-key l eid)))
                      (set! all-nodes (cons k all-nodes))
                      (set! flr-keys (cons k flr-keys))))))
              ;; Gather active scope desired experts strictly up to each scope's `quota-slots`.
              (for-each
                (lambda (pr)
                  (let* ((qe   (:- (car pr) temporal-scope-quota-entry))
                         (er   (:- (cdr pr) temporal-scope-entry))
                         (sid  (temporal-scope-quota-entry-scope-id qe))
                         (wt   (temporal-scope-quota-entry-effective-weight qe))
                         (q    (temporal-scope-quota-entry-quota-slots qe))
                         (scv  (:- (vector-ref (temporal-scope-entry-layer-scores er) l) :s32vector)))
                    (when (fx> q 0)
                      (let ((top-cands (expert-extract-top-candidates scv s.n-experts 1 (fxmin s.n-experts (fx+ q dcap))))
                            (taken 0))
                        (for-each
                          (lambda (cp)
                            (let ((eid (:- (car cp) :fixnum))
                                  (sc  (:- (cdr cp) :fixnum)))
                              (when (and (fx< taken q)
                                         (not (hash-ref def-ht eid #f)))
                                (set! taken (fx+ taken 1))
                                (unless (hash-ref des-ht eid #f)
                                  (hash-put! des-ht eid wt)
                                  (set! des-ls (cons (vector eid sid wt sc) des-ls))
                                  (let ((k (batched-layer-expert-key l eid)))
                                    (set! all-nodes (cons k all-nodes))
                                    (set! act-keys (cons k act-keys)))))))
                          top-cands)))))
                act-pairs)
              (vector-set! desired-per-layer l (reverse des-ls))
              (vector-set! desired-ht-vec l des-ht)
              ;; Inspect currently resident dynamic slots `[dcap .. cap - 1]` for `:gerbil-ascent`.
              (do ((sl dcap (fx+ sl 1))) ((fx>= sl cap))
                (let* ((psl (:- (vector-ref slots sl) pre-wired-pool-slot))
                       (eid (pre-wired-pool-slot-expert-id psl)))
                  (when (fx>= eid 0)
                    (let ((k  (batched-layer-expert-key l eid))
                          (ow (vector-ref ov sl)))
                      (set! all-nodes (cons k all-nodes))
                      (when (or (fx> (pre-wired-pool-slot-last-gpu-epoch psl) comp-ep)
                                (fx>= (pre-wired-pool-slot-pinned-wave-epoch psl) next-wp))
                        (set! pin-keys (cons k pin-keys)))
                      (when (and (string? ow) (hash-ref ret-ids-ht ow #f) (not (hash-ref des-ht eid #f)))
                        (set! ret-keys (cons k ret-keys)))))))))
          ;; 4. Execute ONE single batched `:gerbil-ascent` stratified Datalog session across all L layers!
          (let* ((ta0     (%now-ms))
                 (as-rep  (if (null? all-nodes)
                            #f
                            (ascent-analyze-causal-experts-int
                              all-nodes flr-keys pin-keys '() act-keys ret-keys '())))
                 (as-ms   (fl- (%now-ms) ta0))
                 (safe-ht (make-hash-table-eq))
                 (retc-ht (make-hash-table-eq))
                 (pin-ht  (make-hash-table-eq))
                 (act-ht  (make-hash-table-eq))
                 (tot-ret-u 0) (tot-pri-u 0) (tot-ff 0) (tot-sw 0) (tot-adv 0)
                 (bloat-v 0) (def-intact-tot 0) (max-live 0) (min-live cap))
            (when as-rep
              (for-each (lambda (k) (hash-put! safe-ht (:- k :fixnum) #t))
                        (causal-expert-trigger-report-safe-evict as-rep))
              (for-each (lambda (k) (hash-put! retc-ht (:- k :fixnum) #t))
                        (causal-expert-trigger-report-retracted-cone as-rep))
              (for-each (lambda (k) (hash-put! pin-ht (:- k :fixnum) #t))
                        (causal-expert-trigger-report-must-pin as-rep))
              (for-each (lambda (k) (hash-put! act-ht (:- k :fixnum) #t))
                        (causal-expert-trigger-report-causal-active as-rep)))
            (def (slot-evict-ok? (sl : :fixnum) (psl : pre-wired-pool-slot)
                                 (l : :fixnum) (k : :fixnum)) => :boolean
              (and (hash-ref safe-ht k #f)
                   (temporal-scope-dynamic-victim-admissible?
                     sl dcap cap (s32vector-ref live-v l)
                     (fx< sl flr) (and (hash-ref pin-ht k #f) #t) (and (hash-ref act-ht k #f) #t)
                     (pre-wired-pool-slot-last-gpu-epoch psl) comp-ep
                     (pre-wired-pool-slot-pinned-wave-epoch psl) next-wp)))
            ;; 5. Per-layer priority unload (`retracted_cone` -> over-quota -> cold) & quota-bounded mount!
            (do ((l 0 (fx+ l 1))) ((fx>= l s.n-layers))
              (let* ((slots  (:- (vector-ref (pre-wired-pool-state-layers-vec pool) l) :vector))
                     (e2s    (:- (vector-ref (pre-wired-pool-state-e2s-vec pool) l) :s32vector))
                     (ov     (:- (vector-ref s.slot-owner-vec l) :vector))
                     (des-ls (:- (vector-ref desired-per-layer l) :list))
                     (des-ht (vector-ref desired-ht-vec l)))
                ;; Phase 5a: Immediate unload of ALL `retracted_cone` slots (DEADLINE/CLOSED/DRed/isolated).
                (do ((sl dcap (fx+ sl 1))) ((fx>= sl cap))
                  (let* ((psl (:- (vector-ref slots sl) pre-wired-pool-slot))
                         (eid (pre-wired-pool-slot-expert-id psl)))
                    (when (fx>= eid 0)
                      (let ((k (batched-layer-expert-key l eid)))
                        (when (and (hash-ref retc-ht k #f) (slot-evict-ok? sl psl l k))
                          (when (%unbind-dynamic-slot! s.drv l sl ov)
                            (set! tot-ret-u (fx+ tot-ret-u 1))))))))
                ;; Phase 5b: Trim over-quota dynamic scopes (`owned(l, sid) > quota(sid)`).
                (let ((owned-by-sid (make-hash-table)))
                  (do ((sl dcap (fx+ sl 1))) ((fx>= sl cap))
                    (let* ((psl (:- (vector-ref slots sl) pre-wired-pool-slot))
                           (ow  (vector-ref ov sl)))
                      (when (and (fx>= (pre-wired-pool-slot-expert-id psl) 0) (string? ow))
                        (hash-put! owned-by-sid ow (cons sl (hash-ref owned-by-sid ow '()))))))
                  (hash-for-each
                    (lambda (sid sl-list)
                      (let* ((qe  (hash-ref q-by-id sid #f))
                             (lim (if (temporal-scope-quota-entry? qe)
                                    (temporal-scope-quota-entry-quota-slots (:- qe temporal-scope-quota-entry))
                                    0))
                             (excess (fx- (length sl-list) lim)))
                        (when (fx> excess 0)
                          (let ((cands '()))
                            (for-each
                              (lambda (sl)
                                (let* ((psl (:- (vector-ref slots sl) pre-wired-pool-slot))
                                       (eid (pre-wired-pool-slot-expert-id psl))
                                       (k   (batched-layer-expert-key l eid)))
                                  (when (and (fx>= eid 0) (slot-evict-ok? sl psl l k))
                                    (set! cands
                                      (cons (vector sl 1 (hash-ref w-by-id sid 0)
                                                    (pre-wired-pool-slot-freq psl)
                                                    (pre-wired-pool-slot-last-used-tick psl))
                                            cands)))))
                              sl-list)
                            (let lp ((cs (%sort-evict-cands cands)) (rem excess))
                              (when (and (fx> rem 0) (pair? cs))
                                (when (%unbind-dynamic-slot! s.drv l (:- (vector-ref (car cs) 0) :fixnum) ov)
                                  (set! tot-pri-u (fx+ tot-pri-u 1)))
                                (lp (cdr cs) (fx- rem 1))))))))
                    owned-by-sid))
                ;; Phase 5c: Re-tag resident desired experts to their active owner and mount missing ones!
                (for-each
                  (lambda (dv)
                    (let* ((eid (:- (vector-ref dv 0) :fixnum)) (sid (:- (vector-ref dv 1) :string))
                           (wt  (:- (vector-ref dv 2) :fixnum)) (sc  (:- (vector-ref dv 3) :fixnum))
                           (cur (s32vector-ref e2s eid))
                           (ifq (fxmax 4 (fxmin 24 (fx+ 4 (fxquotient sc 4))))))
                      (if (fx>= cur 0)
                        (when (fx>= cur dcap) (vector-set! ov cur sid))
                        (let ((fs (expert-find-free-t1-slot slots dcap cap '())))
                          (if (fx>= fs dcap)
                            (when (%bind-dynamic-slot! s.drv l fs eid ifq sid ov)
                              (set! tot-ff (fx+ tot-ff 1)))
                            (let ((vcands '()))
                              (do ((sl dcap (fx+ sl 1))) ((fx>= sl cap))
                                (let* ((psl (:- (vector-ref slots sl) pre-wired-pool-slot))
                                       (ve  (pre-wired-pool-slot-expert-id psl)))
                                  (when (fx>= ve 0)
                                    (let ((k (batched-layer-expert-key l ve)))
                                      (when (and (not (hash-ref des-ht ve #f)) (slot-evict-ok? sl psl l k))
                                        (let* ((ow   (vector-ref ov sl))
                                               (ow-w (if (string? ow) (hash-ref w-by-id ow 0) 0))
                                               (tier (cond ((hash-ref retc-ht k #f) 0) ((string? ow) 1) (else 2))))
                                          (when (or (fx= tier 0) (not (string? ow)) (fx< ow-w wt))
                                            (set! vcands
                                              (cons (vector sl tier ow-w (pre-wired-pool-slot-freq psl)
                                                            (pre-wired-pool-slot-last-used-tick psl))
                                                    vcands)))))))))
                              (when (pair? vcands)
                                (let ((vs (:- (vector-ref (car (%sort-evict-cands vcands)) 0) :fixnum)))
                                  (when (%unbind-dynamic-slot! s.drv l vs ov)
                                    (set! tot-pri-u (fx+ tot-pri-u 1))
                                    (when (%bind-dynamic-slot! s.drv l vs eid ifq sid ov)
                                      (set! tot-sw (fx+ tot-sw 1))))))))))))
                  des-ls)
                ;; Phase 5d: Advisory-only `SCHEDULED` pre-warm (`MADV_WILLNEED`, `0` Tier-1 evictions!).
                (when (and (fx> pmax 0) (pair? sched-ents))
                  (let* ((lay (:- (vector-ref (pre-wired-expert-slab-driver-layers s.drv) l) pre-wired-slab-layer))
                         (gs  (pre-wired-slab-layer-gu-stride lay))
                         (ds  (pre-wired-slab-layer-dn-stride lay)))
                    (for-each
                      (lambda (ser)
                        (let* ((scv (:- (vector-ref (temporal-scope-entry-layer-scores (:- ser temporal-scope-entry)) l) :s32vector))
                               (top (expert-extract-top-candidates scv s.n-experts 1 pmax)))
                          (for-each
                            (lambda (cp)
                              (let ((eid (:- (car cp) :fixnum)))
                                (when (fx< (s32vector-ref e2s eid) 0)
                                  (gpu-prog-advise-file-range!
                                    prog (pre-wired-slab-layer-gu-path lay)
                                    (nd11-slice-byte-off (pre-wired-slab-layer-gu-base-off lay) eid gs) gs)
                                  (gpu-prog-advise-file-range!
                                    prog (pre-wired-slab-layer-dn-path lay)
                                    (nd11-slice-byte-off (pre-wired-slab-layer-dn-base-off lay) eid ds) ds)
                                  (set! tot-adv (fx+ tot-adv 2)))))
                            top)))
                      sched-ents)))
                ;; Phase 5e: Strict non-bloating & DefaultScope intact audit.
                (let ((def-live 0) (tot-live 0))
                  (do ((sl 0 (fx+ sl 1))) ((fx>= sl cap))
                    (when (fx>= (pre-wired-pool-slot-expert-id (:- (vector-ref slots sl) pre-wired-pool-slot)) 0)
                      (set! tot-live (fx+ tot-live 1))
                      (when (fx< sl dcap) (set! def-live (fx+ def-live 1)))))
                  (set! def-intact-tot (fx+ def-intact-tot def-live))
                  (when (fx> tot-live max-live) (set! max-live tot-live))
                  (when (fx< tot-live min-live) (set! min-live tot-live))
                  (when (or (fx> tot-live cap) (fx> (fx+ dcap tot-q) cap))
                    (set! bloat-v (fx+ bloat-v 1))))))
            (let* ((rec-ms (fl- (%now-ms) t0))
                   (rep (make-temporal-scope-reconcile-report
                          cap dcap def-intact-tot (fx* s.n-layers dcap)
                          dyn-cap tot-q max-live min-live bloat-v
                          act-cnt sch-cnt ret-cnt
                          tot-ret-u tot-pri-u tot-ff tot-sw tot-adv
                          as-ms rec-ms quotas)))
              (set! s.reconcile-runs (fx+ s.reconcile-runs 1))
              (set! s.total-retracted-unload (fx+ s.total-retracted-unload tot-ret-u))
              (set! s.total-priority-unload (fx+ s.total-priority-unload tot-pri-u))
              (set! s.total-free-fills (fx+ s.total-free-fills tot-ff))
              (set! s.total-priority-swaps (fx+ s.total-priority-swaps tot-sw))
              (set! s.total-scheduled-advs (fx+ s.total-scheduled-advs tot-adv))
              (set! s.total-bloat-violations (fx+ s.total-bloat-violations bloat-v))
              (set! s.total-ascent-ms (fl+ s.total-ascent-ms as-ms))
              (set! s.total-reconcile-ms (fl+ s.total-reconcile-ms rec-ms))
              (set! s.last-report rep)
              rep)))))))

(def (temporal-scope-scheduler-stats (sch : temporal-scope-scheduler)) => :list
  (using (s sch :- temporal-scope-scheduler)
    (let* ((pool (:- (pre-wired-expert-slab-driver-pool s.drv) pre-wired-pool-state))
           (cap  (pre-wired-pool-state-cap-per-layer pool))
           (dyn  (fx- cap s.default-cap)))
      (list (cons 'cap-per-layer          cap)
            (cons 'default-cap            s.default-cap)
            (cons 'dynamic-envelope       dyn)
            (cons 'default-mounted?       s.default-mounted?)
            (cons 'registered-scopes      (hash-length s.scopes-ht))
            (cons 'reconcile-runs         s.reconcile-runs)
            (cons 'retracted-unloaded     s.total-retracted-unload)
            (cons 'priority-unloaded      s.total-priority-unload)
            (cons 'free-fills             s.total-free-fills)
            (cons 'priority-swaps         s.total-priority-swaps)
            (cons 'scheduled-advises      s.total-scheduled-advs)
            (cons 'bloat-violations       s.total-bloat-violations)
            (cons 'total-ascent-ms        s.total-ascent-ms)
            (cons 'total-reconcile-ms     s.total-reconcile-ms)))))
