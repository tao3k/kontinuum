;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Engineering Rules & POO Policies `ND-10a..10e` + `ND-11a..11e`:
;;; POO Base-Profile Expert Core Partition, Targeted `/v1/models/warm`
;;; Base-Core Pre-Binding, Stratified `:gerbil-ascent` x ISO GQL x Lineage
;;; Dynamic POO Overlay Expand/Remove, Miss-Density Adaptive Layer Budgets,
;;; Same-Cut Hysteresis, and Signed Persistent Sediment
;;; (`runtime/wavefront/lineage-expert-hot-reloader.ss`).
;;;
;;; Strict boundaries: ZERO C/FFI imports, ZERO new Metal kernels, ZERO raw mutexes.

(import :std/sync/concurrent
        (only-in :clan/poo/object .mix .@)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
        :tao3k/kontinuum/std/lease/lineage-demand-expert-hot-reload
        :tao3k/kontinuum/std/lease/expert-base-core-and-ascent-policy
        "device-program.ss"
        "pre-wired-transient-staging.ss"
        "pre-wired-split-moe-ops.ss"
        "pre-wired-expert-slab-driver.ss"
        "expert-overlay-loader.ss")

(export
  current-nd10-lineage-hot-reload-enabled?
  (struct-out lineage-footprint-entry)
  (struct-out lineage-expert-reloader)
  lineage-expert-reloader-for-driver
  lineage-expert-reloader-for-prog
  lineage-expert-reloader-mix-policy!
  lineage-expert-reloader-reset-policy!
  lineage-expert-reloader-warm-base-profile!
  lineage-expert-reloader-add-overlay!
  lineage-expert-reloader-remove-overlay!
  lineage-expert-reloader-begin-turn-trigger!
  lineage-expert-reloader-commit-turn!
  lineage-expert-reloader-flush-epoch!
  lineage-expert-reloader-save-sediment!
  lineage-expert-reloader-load-sediment!
  lineage-expert-reloader-collect-strata
  lineage-expert-reloader-stats)

(declare (block) (standard-bindings) (extended-bindings))

(def current-nd10-lineage-hot-reload-enabled? (make-parameter #t))
(def +lineage-reloaders-by-drv+ (make-concurrent-table 16 eq? eq?-hash))

(def (%now-ms) => :flonum
  (fl* (host-clock-now-s) 1000.0))

(def (%fp-key (tenant-h : :integer) (epoch : :fixnum) (branch : :fixnum)
              (kind : :string) (scope : :string)) => :string
  (string-append (number->string tenant-h) "|"
                 (number->string epoch) "|"
                 (number->string branch) "|"
                 kind "|" scope))

(defstruct lineage-footprint-entry
  ((tenant-hash     : :integer)
   (corpus-epoch    : :fixnum)
   (active-branch   : :fixnum)
   (scope-key       : :string)
   (defeated?       : :boolean)
   (turns-recorded  : :fixnum)
   (layer-scores    : :vector)) ;; vector(L) of s32vector(E)
  transparent: #t
  final: #t)

(defstruct lineage-expert-reloader
  ((drv                          : pre-wired-expert-slab-driver)
   (n-layers                     : :fixnum)
   (n-experts                    : :fixnum)
   (base-policy                  : :t)
   (policy-reload-gen            : :fixnum)
   (live-corpus-epoch            : :fixnum)
   ;; `ND-11a`/`ND-11b`: POO Base-Profile Expert Core partition state
   (base-core-cap                : :fixnum)
   (base-floor-count             : :fixnum)
   (base-wired-slots             : :fixnum)
   (base-core-advises            : :fixnum)
   ;; `ND-11c`: Dynamic POO Overlay Registry (`overlay-id -> #(id kind mixin eids-vec)`)
   (active-overlays              : :t)
   (overlay-gen                  : :fixnum)
   ;; `ND-11d`: Per-layer cold-miss tracker & same-cut hysteresis state
   (layer-cold-misses            : :s32vector)
   (last-cut-digest              : :integer)
   (last-epoch                   : :fixnum)
   (last-branch                  : :fixnum)
   (last-demand-code             : :fixnum)
   (last-policy-gen              : :fixnum)
   (last-overlay-gen             : :fixnum)
   ;; Active turn context (set by begin-turn-trigger!, consumed by observe & commit)
   (turn-active?                 : :boolean)
   (turn-tenant-hash             : :integer)
   (turn-corpus-epoch            : :fixnum)
   (turn-branch                  : :fixnum)
   (turn-cut-digest              : :integer)
   (turn-focal-ids               : :list)
   (turn-demand-kind             : :symbol)
   (turn-stale-in-cut            : :fixnum)
   (turn-defeated?               : :boolean)
   (turn-waves-observed          : :fixnum)
   (turn-accum-vec               : :vector)
   (scratch-scores               : :s32vector)
   (desired-marks                : :s32vector)
   (desired-gen                  : :fixnum)
   ;; Footprints scoped strictly by `(tenant-hash, corpus-epoch, active-branch, scope)`
   (footprint-ht                 : :t)
   ;; Telemetry (`ND-10` + `ND-11`)
   (trigger-fires                : :fixnum)
   (trigger-hits                 : :fixnum)
   (trigger-skips-defeated       : :fixnum)
   (hot-reload-free-fills        : :fixnum)
   (hot-reload-quiesced-swaps    : :fixnum)
   (hot-reload-deferred-inflight : :fixnum)
   (hot-reload-explicit-removes  : :fixnum)
   (madvise-advises-issued       : :fixnum)
   (semantic-neighbor-hits       : :fixnum)
   (same-cut-skips               : :fixnum)
   (ascent-arbiter-runs          : :fixnum)
   (sediment-loads               : :fixnum)
   (sediment-saves               : :fixnum)
   (footprint-commits            : :fixnum)
   (footprint-commits-rejected   : :fixnum)
   (epoch-flushes                : :fixnum)
   (last-trigger-ms              : :flonum)
   (total-trigger-ms             : :flonum))
  transparent: #t)

(def (%make-layer-score-vecs (nl : :fixnum) (E : :fixnum)) => :vector
  (let ((v (make-vector nl #f)))
    (do ((l 0 (fx+ l 1))) ((fx>= l nl) v)
      (vector-set! v l (make-s32vector E 0)))))

(def (%zero-layer-score-vecs! (v : :vector) (nl : :fixnum) (E : :fixnum)) => :void
  (do ((l 0 (fx+ l 1))) ((fx>= l nl))
    (let ((sv (:- (vector-ref v l) :s32vector)))
      (do ((e 0 (fx+ e 1))) ((fx>= e E))
        (s32vector-set! sv e 0))))
  (void))

(def (lineage-expert-reloader-for-driver drv)
  (if (not (pre-wired-expert-slab-driver? drv))
    #f
    (let* ((d    (:- drv pre-wired-expert-slab-driver))
           (lays (pre-wired-expert-slab-driver-layers d))
           (nl   (if (vector? lays) (vector-length lays) 0)))
      (if (or (fx<= nl 0) (not (pre-wired-pool-state? (pre-wired-expert-slab-driver-pool d))))
        #f
        (or (concurrent-table-ref +lineage-reloaders-by-drv+ d #f)
            (let* ((pool (:- (pre-wired-expert-slab-driver-pool d) pre-wired-pool-state))
                   (E    (pre-wired-pool-state-n-experts pool))
                   (cap  (pre-wired-pool-state-cap-per-layer pool))
                   (part (nd11-resolve-base-partition ExpertBaseCorePolicy. cap))
                   (rel  (make-lineage-expert-reloader
                           d nl E ExpertBaseCorePolicy. 1 1
                           (nd11-base-partition-base-core-cap part)
                           (nd11-base-partition-floor-anchor-count part)
                           0 0
                           (make-hash-table) 1
                           (make-s32vector nl 0) 0 0 0 0 0 0
                           #f 0 1 0 0 '() 'query-decode 0 #f 0
                           (%make-layer-score-vecs nl E)
                           (make-s32vector E 0) (make-s32vector E 0) 0
                           (make-hash-table)
                           0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0.0 0.0)))
              (concurrent-table-set! +lineage-reloaders-by-drv+ d rel)
              rel))))))

(def (lineage-expert-reloader-for-prog prog)
  (let ((drv (and prog (pre-wired-expert-slab-driver-for-prog prog))))
    (and drv (lineage-expert-reloader-for-driver drv))))

;; ============================================================================
;; 1. Runtime POO Policy Hot-Reloading (`ND-10b` + `ND-11a`)
;; ============================================================================

(def (lineage-expert-reloader-mix-policy! prog policy-mixin)
  (let ((rel (lineage-expert-reloader-for-prog prog)))
    (if (not (lineage-expert-reloader? rel))
      (values 'no-moe-driver 0 #f)
      (using (r rel :- lineage-expert-reloader)
        (let* ((pool   (:- (pre-wired-expert-slab-driver-pool r.drv) pre-wired-pool-state))
               (cap    (pre-wired-pool-state-cap-per-layer pool))
               (merged (.mix policy-mixin r.base-policy))
               (clamp  (nd10-clamp-hot-reload-policy merged cap r.n-layers 'query-decode))
               (part   (nd11-resolve-base-partition merged cap))
               (ngen   (fx+ r.policy-reload-gen 1)))
          (set! r.base-policy merged)
          (set! r.policy-reload-gen ngen)
          (set! r.base-core-cap (nd11-base-partition-base-core-cap part))
          (set! r.base-floor-count (nd11-base-partition-floor-anchor-count part))
          (values 'reloaded ngen clamp))))))

(def (lineage-expert-reloader-reset-policy! prog) => :fixnum
  (let ((rel (lineage-expert-reloader-for-prog prog)))
    (if (not (lineage-expert-reloader? rel))
      0
      (using (r rel :- lineage-expert-reloader)
        (let* ((pool (:- (pre-wired-expert-slab-driver-pool r.drv) pre-wired-pool-state))
               (part (nd11-resolve-base-partition ExpertBaseCorePolicy.
                                                  (pre-wired-pool-state-cap-per-layer pool))))
          (set! r.base-policy ExpertBaseCorePolicy.)
          (set! r.base-core-cap (nd11-base-partition-base-core-cap part))
          (set! r.base-floor-count (nd11-base-partition-floor-anchor-count part))
          (set! r.policy-reload-gen (fx+ r.policy-reload-gen 1))
          r.policy-reload-gen)))))

;; ============================================================================
;; 2. Zero-Dispatch Online Footprint & Per-Layer Miss Capture (`ND-10e`/`ND-11d`)
;; ============================================================================

(def (%on-slab-layer-observe! drv (li : :fixnum) (B : :fixnum) (K : :fixnum)
                              (E : :fixnum) (ids : :u32vector) (ws : :f32vector)) => :void
  (when (current-nd10-lineage-hot-reload-enabled?)
    (let ((rel (concurrent-table-ref +lineage-reloaders-by-drv+ drv #f)))
      (when (lineage-expert-reloader? rel)
        (using (r rel :- lineage-expert-reloader)
          (when (and (fx>= li 0) (fx< li r.n-layers))
            (let* ((pool  (:- (pre-wired-expert-slab-driver-pool drv) pre-wired-pool-state))
                   (e2s   (:- (vector-ref (pre-wired-pool-state-e2s-vec pool) li) :s32vector))
                   (mvec  r.layer-cold-misses)
                   (sv    (:- (vector-ref r.turn-accum-vec li) :s32vector))
                   (tot-p (fx* B K))
                   (dec?  (fx<= B 16))
                   (base  (if dec? 4 1))
                   (wmul  (if dec? 8.0 2.0))
                   (lmiss 0))
              (when (and r.turn-active? (fx= li 0))
                (set! r.turn-waves-observed (fx+ r.turn-waves-observed 1)))
              (do ((i 0 (fx+ i 1))) ((fx>= i tot-p))
                (let ((e (u32vector-ref ids i)))
                  (when (and (fx>= e 0) (fx< e E))
                    (when (fx< (s32vector-ref e2s e) 0)
                      (set! lmiss (fx+ lmiss 1)))
                    (when r.turn-active?
                      (let* ((w   (flmax 0.0 (f32vector-ref ws i)))
                             (inc (fx+ base (inexact->exact (flfloor (fl* w wmul)))))
                             (cur (s32vector-ref sv e)))
                        (s32vector-set! sv e (fxmin 65535 (fx+ cur inc))))))))
              (when (fx> lmiss 0)
                (s32vector-set! mvec li (fxmin 65535 (fx+ (s32vector-ref mvec li) lmiss))))))))))
  (void))

(def (%merge-footprint-entry! (r : lineage-expert-reloader)
                              (tenant-h : :integer) (epoch : :fixnum) (branch : :fixnum)
                              (kind : :string) (scope : :string)) => :void
  (let* ((k   (%fp-key tenant-h epoch branch kind scope))
         (ent (or (hash-ref (lineage-expert-reloader-footprint-ht r) k #f)
                  (let ((ne (make-lineage-footprint-entry
                              tenant-h epoch branch k #f 0
                              (%make-layer-score-vecs (lineage-expert-reloader-n-layers r)
                                                      (lineage-expert-reloader-n-experts r)))))
                    (hash-put! (lineage-expert-reloader-footprint-ht r) k ne)
                    ne)))
         (e   (:- ent lineage-footprint-entry))
         (nl  (lineage-expert-reloader-n-layers r))
         (E   (lineage-expert-reloader-n-experts r))
         (av  (lineage-expert-reloader-turn-accum-vec r))
         (dv  (lineage-footprint-entry-layer-scores e)))
    (do ((li 0 (fx+ li 1))) ((fx>= li nl))
      (let ((src (:- (vector-ref av li) :s32vector))
            (dst (:- (vector-ref dv li) :s32vector)))
        (do ((ei 0 (fx+ ei 1))) ((fx>= ei E))
          (let ((nv (s32vector-ref src ei))
                (ov (s32vector-ref dst ei)))
            (when (or (fx> nv 0) (fx> ov 0))
              (s32vector-set! dst ei (fxmin 65535 (fx+ (fxquotient (fx* ov 3) 4) nv))))))))
    (set! (lineage-footprint-entry-turns-recorded e)
      (fx+ (lineage-footprint-entry-turns-recorded e) 1)))
  (void))

(def (lineage-expert-reloader-commit-turn!
       prog
       (turn-admitted? : :boolean)
       (live-corpus-epoch : :fixnum)
       defeated?: (defeated? : :boolean := #f)) => :boolean
  (let ((rel (lineage-expert-reloader-for-prog prog)))
    (if (not (lineage-expert-reloader? rel))
      #f
      (using (r rel :- lineage-expert-reloader)
        (let ((active? r.turn-active?)
              (waves   r.turn-waves-observed))
          (set! r.turn-active? #f)
          (if (not (and active? (fx> waves 0)))
            #f
            (if (not (nd10-footprint-commit-admissible?
                       turn-admitted? r.turn-stale-in-cut r.turn-corpus-epoch
                       live-corpus-epoch (or defeated? r.turn-defeated?)))
              (begin
                (set! r.footprint-commits-rejected (fx+ r.footprint-commits-rejected 1))
                #f)
              (begin
                (when (not (= r.turn-cut-digest 0))
                  (%merge-footprint-entry! r r.turn-tenant-hash r.turn-corpus-epoch
                                           r.turn-branch "CUT" (number->string r.turn-cut-digest)))
                (for-each
                  (lambda (sid)
                    (when (string? sid)
                      (%merge-footprint-entry! r r.turn-tenant-hash r.turn-corpus-epoch
                                               r.turn-branch "SEC" sid)))
                  r.turn-focal-ids)
                (%merge-footprint-entry! r r.turn-tenant-hash r.turn-corpus-epoch
                                         r.turn-branch "BR" (number->string r.turn-branch))
                (set! r.footprint-commits (fx+ r.footprint-commits 1))
                #t))))))))

;; ============================================================================
;; 3. `ND-11b`/`ND-11c`: Base-Core Warm Loader, Overlay Expand/Remove & Sediment
;; ============================================================================

;; Targeted Base-Core Warm Pre-Binder (`ND-11b`, replacing blind 14.4 GB wiring):
;; binds ONLY `[0 .. B_base - 1]` universal Base-Core experts into Tier-1 `bit-62`
;; slots + targeted `MADV_WILLNEED` for those exact slices, leaving `[B_base .. C_env - 1]`
;; completely FREE for zero-eviction Turn-1 Lazy Expand (`free-fills > 0`).
(def (lineage-expert-reloader-warm-base-profile!
       prog
       base-profile:   (base-profile ExpertBaseCorePolicy.)
       layer-eids-opt: (layer-eids-opt #f)
       calibrate-fn:   (calibrate-fn #f)
       sediment-path:  (sediment-path : :string := "")
       model-digest:   (model-digest : :integer := 0))
  (let ((rel (lineage-expert-reloader-for-prog prog)))
    (if (not (lineage-expert-reloader? rel))
      (values 0 0 0)
      (using (r rel :- lineage-expert-reloader)
        (let* ((pool (:- (pre-wired-expert-slab-driver-pool r.drv) pre-wired-pool-state))
               (cap  (pre-wired-pool-state-cap-per-layer pool))
               (mdig (if (= model-digest 0)
                       (expert-model-identity-digest (pre-wired-expert-slab-driver-gguf-path r.drv))
                       model-digest))
               (part (nd11-resolve-base-partition base-profile cap))
               (bcap (nd11-base-partition-base-core-cap part))
               (fanc (nd11-base-partition-floor-anchor-count part)))
          (set! r.base-policy (.mix base-profile r.base-policy))
          (set! r.base-core-cap bcap)
          (pre-wired-transient-set-base-core-cap! (:- (pre-wired-expert-slab-driver-staging r.drv) pre-wired-transient-staging) bcap)
          (set! r.base-floor-count fanc)
          (set! r.policy-reload-gen (fx+ r.policy-reload-gen 1))
          (let* ((sed-vec
                   (cond
                     ((vector? layer-eids-opt) layer-eids-opt)
                     ((and (fx> (string-length sediment-path) 0) (not (= mdig 0)))
                      (let-values (((ok? pay) (expert-sediment-load sediment-path mdig r.n-layers r.n-experts #t 0 0 0)))
                        (if (and ok? (pair? pay) (list? (car pay)))
                          (begin (set! r.sediment-loads (fx+ r.sediment-loads 1)) (list->vector (car pay)))
                          #f)))
                     (else #f)))
                 (eff-vec
                   (cond
                     ((vector? sed-vec) sed-vec)
                     ((procedure? calibrate-fn)
                      (%zero-layer-score-vecs! r.turn-accum-vec r.n-layers r.n-experts)
                      (set! r.turn-active? #t) (set! r.turn-waves-observed 0)
                      (dynamic-wind void calibrate-fn (lambda () (set! r.turn-active? #f)))
                      (let ((v (make-vector r.n-layers '())))
                        (do ((li 0 (fx+ li 1))) ((fx>= li r.n-layers))
                          (vector-set! v li (expert-extract-top-candidates (:- (vector-ref r.turn-accum-vec li) :s32vector) r.n-experts 1 bcap)))
                        (when (and (nd11-base-partition-sediment-persist-enabled? part) (fx> (string-length sediment-path) 0) (not (= mdig 0)))
                          (when (expert-sediment-save! sediment-path mdig r.n-layers r.n-experts #t 0 0 0 (list (vector->list v)))
                            (set! r.sediment-saves (fx+ r.sediment-saves 1))))
                        (pre-wired-pool-complete-epoch! pool (pre-wired-expert-slab-driver-wave-epoch r.drv))
                        (let-values (((rem _def) (expert-unbind-all-layers-ascent! r.drv r.n-layers bcap fanc #f #f (fxmax 0 (fx- cap bcap)))))
                          (set! r.hot-reload-explicit-removes (fx+ r.hot-reload-explicit-removes rem)))
                        v))
                     (else #f))))
            (if (not (vector? eff-vec))
              (values bcap 0 0)
              (let-values (((bound advs) (expert-bind-base-core-layers! r.drv bcap eff-vec)))
                (let ((already (let lp ((li 0) (a 0))
                                 (if (fx>= li r.n-layers) a
                                   (let ((slots (:- (vector-ref (pre-wired-pool-state-layers-vec pool) li) :vector)))
                                     (let slp ((s 0) (c a))
                                       (if (fx>= s (fxmin bcap (vector-length slots))) (lp (fx+ li 1) c)
                                         (slp (fx+ s 1) (if (fx>= (pre-wired-pool-slot-expert-id (:- (vector-ref slots s) pre-wired-pool-slot)) 0) (fx+ c 1) c)))))))))
                  (set! r.base-wired-slots already)
                  (set! r.base-core-advises (fx+ r.base-core-advises advs))
                  (values bcap already advs))))))))))

;; Dynamic Overlay Expand (`ND-11c`): register a named overlay & lazy-load into FREE dynamic slots.
(def (lineage-expert-reloader-add-overlay!
       prog overlay-id policy-mixin
       layer-eids-vec: (layer-eids-vec #f)
       max-free-per-layer: (max-free-per-layer : :fixnum := 4))
  (let ((rel (lineage-expert-reloader-for-prog prog)))
    (if (not (lineage-expert-reloader? rel))
      (values 0 0)
      (using (r rel :- lineage-expert-reloader)
        (hash-put! r.active-overlays overlay-id (vector overlay-id policy-mixin layer-eids-vec))
        (set! r.overlay-gen (fx+ r.overlay-gen 1))
        (if (not (vector? layer-eids-vec))
          (values r.overlay-gen 0)
          (let ((tot-f (expert-fill-free-dynamic-layers!
                         r.drv r.n-layers r.n-experts r.base-core-cap
                         (:- layer-eids-vec :vector) max-free-per-layer)))
            (set! r.hot-reload-free-fills (fx+ r.hot-reload-free-fills tot-f))
            (values r.overlay-gen tot-f)))))))

;; Explicit Overlay Remove (`ND-11c`): remove overlay & invoke `:gerbil-ascent` to unbind safe dynamic slots.
(def (lineage-expert-reloader-remove-overlay!
       prog overlay-id
       retracted-eids-vec: (retracted-eids-vec #f)
       protect-eids-vec:   (protect-eids-vec #f)
       max-removes-per-layer: (max-removes-per-layer : :fixnum := 8))
  (let ((rel (lineage-expert-reloader-for-prog prog)))
    (if (not (lineage-expert-reloader? rel))
      (values 0 0)
      (using (r rel :- lineage-expert-reloader)
        (let* ((old-ov  (hash-ref r.active-overlays overlay-id #f))
               (ret-vec (or retracted-eids-vec (and (vector? old-ov) (vector-ref old-ov 2)))))
          (hash-remove! r.active-overlays overlay-id)
          (set! r.overlay-gen (fx+ r.overlay-gen 1))
          (let-values (((tot-rem tot-def)
                        (expert-unbind-all-layers-ascent!
                          r.drv r.n-layers r.base-core-cap r.base-floor-count
                          r.active-overlays ret-vec max-removes-per-layer
                          protect-eids-vec: protect-eids-vec)))
            (set! r.ascent-arbiter-runs (fx+ r.ascent-arbiter-runs 1))
            (set! r.hot-reload-explicit-removes (fx+ r.hot-reload-explicit-removes tot-rem))
            (set! r.hot-reload-deferred-inflight (fx+ r.hot-reload-deferred-inflight tot-def))
            (values tot-rem tot-def)))))))

(def (lineage-expert-reloader-flush-epoch! prog (new-epoch : :fixnum)) => :fixnum
  (let ((rel (lineage-expert-reloader-for-prog prog)))
    (if (not (lineage-expert-reloader? rel))
      0
      (using (r rel :- lineage-expert-reloader)
        (let* ((n    (hash-length r.footprint-ht))
               (pool (:- (pre-wired-expert-slab-driver-pool r.drv) pre-wired-pool-state))
               (cap  (pre-wired-pool-state-cap-per-layer pool)))
          (set! r.footprint-ht (make-hash-table))
          (set! r.active-overlays (make-hash-table))
          (set! r.overlay-gen (fx+ r.overlay-gen 1))
          (set! r.live-corpus-epoch (fxmax 1 new-epoch))
          (set! r.turn-active? #f) (set! r.last-cut-digest 0)
          (let-values (((rem _def) (expert-unbind-all-layers-ascent! r.drv r.n-layers r.base-core-cap r.base-floor-count #f #f (fxmax 0 (fx- cap r.base-core-cap)))))
            (set! r.hot-reload-explicit-removes (fx+ r.hot-reload-explicit-removes rem)))
          (when (fx> n 0) (set! r.epoch-flushes (fx+ r.epoch-flushes 1)))
          n)))))

(def (lineage-expert-reloader-save-sediment!
       prog (path : :string) (tenant-domain : :string) (corpus-epoch : :fixnum) (active-branch : :fixnum)
       model-digest: (model-digest : :integer := 0) topk-per-layer: (topk-per-layer : :fixnum := 16)) => :boolean
  (let ((rel (lineage-expert-reloader-for-prog prog)))
    (if (not (lineage-expert-reloader? rel))
      #f
      (using (r rel :- lineage-expert-reloader)
        (let* ((th   (expert-fnv64-string tenant-domain))
               (mdig (if (= model-digest 0) (expert-model-identity-digest (pre-wired-expert-slab-driver-gguf-path r.drv)) model-digest))
               (pay  '()))
          (hash-for-each
            (lambda (_k ent)
              (let ((e (:- ent lineage-footprint-entry)))
                (when (and (= (lineage-footprint-entry-tenant-hash e) th)
                           (fx= (lineage-footprint-entry-corpus-epoch e) corpus-epoch)
                           (fx= (lineage-footprint-entry-active-branch e) active-branch)
                           (not (lineage-footprint-entry-defeated? e)))
                  (let ((ltops (let lp ((li 0) (acc '()))
                                 (if (fx>= li r.n-layers) (reverse acc)
                                   (lp (fx+ li 1) (cons (expert-extract-top-candidates (:- (vector-ref (lineage-footprint-entry-layer-scores e) li) :s32vector) r.n-experts 1 topk-per-layer) acc))))))
                    (set! pay (cons (list (lineage-footprint-entry-scope-key e) (lineage-footprint-entry-turns-recorded e) ltops) pay))))))
            r.footprint-ht)
          (let ((ok? (expert-sediment-save! path mdig r.n-layers r.n-experts #f th corpus-epoch active-branch pay)))
            (when ok? (set! r.sediment-saves (fx+ r.sediment-saves 1)))
            ok?))))))

(def (lineage-expert-reloader-load-sediment!
       prog (path : :string) (tenant-domain : :string) (corpus-epoch : :fixnum) (active-branch : :fixnum)
       model-digest: (model-digest : :integer := 0)) => :fixnum
  (let ((rel (lineage-expert-reloader-for-prog prog)))
    (if (not (lineage-expert-reloader? rel))
      0
      (using (r rel :- lineage-expert-reloader)
        (let* ((th   (expert-fnv64-string tenant-domain))
               (mdig (if (= model-digest 0) (expert-model-identity-digest (pre-wired-expert-slab-driver-gguf-path r.drv)) model-digest)))
          (let-values (((ok? pay) (expert-sediment-load path mdig r.n-layers r.n-experts #f th corpus-epoch active-branch)))
            (if (not ok?) 0
              (let ((loaded 0))
                (for-each
                  (lambda (rec)
                    (when (and (list? rec) (fx= (length rec) 3) (string? (car rec)))
                      (let* ((skey (:- (car rec) :string))
                             (turns (if (fixnum? (cadr rec)) (:- (cadr rec) :fixnum) 1))
                             (vecs (%make-layer-score-vecs r.n-layers r.n-experts)))
                        (expert-decode-layer-top-lists! vecs (:- (caddr rec) :list) r.n-layers r.n-experts)
                        (hash-put! r.footprint-ht skey (make-lineage-footprint-entry th corpus-epoch active-branch skey #f turns vecs))
                        (set! loaded (fx+ loaded 1)))))
                  pay)
                (when (fx> loaded 0) (set! r.sediment-loads (fx+ r.sediment-loads 1)) (set! r.last-cut-digest 0))
                loaded))))))))

;; ============================================================================
;; 4. Proactive Pre-Wave Trigger (`ND-10a..10d` + `ND-11c`/`ND-11d`)
;; ============================================================================

(def (lineage-expert-reloader-collect-strata
       (r : lineage-expert-reloader) (tenant-h : :integer) (epoch : :fixnum)
       (branch : :fixnum) (cut-digest : :integer) (focal-ids : :list)
       (precedence-list : :list) (shadowed-ids : :list) (external-defeats : :list)
       (stale-in-cut : :fixnum) (clamped : nd10-clamped-policy)
       graph-index (sem-w-q16 : :fixnum))
  (let ((ht  (lineage-expert-reloader-footprint-ht r))
        (out '())
        (sem-hit? #f))
    (def (try-add! kind scope wq16 is-sem?)
      (when (fx> wq16 0)
        (let ((ent (hash-ref ht (%fp-key tenant-h epoch branch kind scope) #f)))
          (when (lineage-footprint-entry? ent)
            (let ((e (:- ent lineage-footprint-entry)))
              (when (nd10-lineage-trigger-admissible?
                      (lineage-footprint-entry-tenant-hash e) tenant-h
                      (lineage-footprint-entry-corpus-epoch e) epoch
                      (lineage-footprint-entry-active-branch e) branch
                      stale-in-cut (lineage-footprint-entry-defeated? e) wq16)
                (when is-sem? (set! sem-hit? #t))
                (set! out (cons (cons e wq16) out))))))))
    (when (not (= cut-digest 0))
      (try-add! "CUT" (number->string cut-digest) (nd10-clamped-policy-focal-cut-w-q16 clamped) #f))
    (let ((c4-ws (nd10-c4-resolve-lineage-stratum-weights
                   precedence-list focal-ids shadowed-ids external-defeats clamped)))
      (for-each (lambda (pr) (try-add! "SEC" (:- (car pr) :string) (:- (cdr pr) :fixnum) #f)) c4-ws)
      ;; Cold-start ISO GQL semantic neighbors (`:tags` + 1-hop `:DEPENDS_ON:`/`:SUPPORTS:`/`:MITIGATES:`).
      (when (and graph-index (fx> sem-w-q16 0))
        (for-each
          (lambda (pr) (try-add! "SEC" (:- (car pr) :string) (:- (cdr pr) :fixnum) #t))
          (expert-extract-semantic-neighbors
            graph-index focal-ids (map car c4-ws) shadowed-ids external-defeats
            tenant-h epoch stale-in-cut sem-w-q16))))
    (try-add! "BR" (number->string branch) (nd10-clamped-policy-branch-w-q16 clamped) #f)
    (values (reverse out) sem-hit?)))

(def (lineage-expert-reloader-begin-turn-trigger!
       prog
       (tenant-domain : :string)
       (corpus-epoch : :fixnum)
       (active-branch : :fixnum)
       (cut-digest : :integer)
       (focal-ids : :list)
       (precedence-list : :list)
       (shadowed-ids : :list)
       (external-defeats : :list)
       (demand-kind : :symbol := 'query-decode)
       stale-in-cut:   (stale-in-cut : :fixnum := 0)
       policy-overlay: (policy-overlay : :t := #f)
       graph-index:    (graph-index : :t := #f)
       observe-only?:  (observe-only? : :boolean := #f))
  (let ((rel (and (current-nd10-lineage-hot-reload-enabled?)
                  (lineage-expert-reloader-for-prog prog))))
    (if (not (lineage-expert-reloader? rel))
      (values 0 0 0)
      (using (r rel :- lineage-expert-reloader)
        (let* ((t0       (%now-ms))
               (tenant-h (expert-fnv64-string tenant-domain))
               (drv      r.drv)
               (pool     (:- (pre-wired-expert-slab-driver-pool drv) pre-wired-pool-state))
               (stg      (:- (pre-wired-expert-slab-driver-staging drv) pre-wired-transient-staging))
               (lays     (pre-wired-expert-slab-driver-layers drv))
               (nl       r.n-layers)
               (E        r.n-experts)
               (cap      (pre-wired-pool-state-cap-per-layer pool))
               (dcode    (nd10-demand-kind->code demand-kind))
               (dmixin   (nd10-demand-mixin-for-kind demand-kind))
               (ov-mixs  (let ((acc '()))
                           (hash-for-each (lambda (_k ov) (when (vector-ref ov 1) (set! acc (cons (vector-ref ov 1) acc))))
                                          r.active-overlays)
                           acc))
               (overlays (append (if policy-overlay (list policy-overlay) '()) ov-mixs (list dmixin)))
               (eff-pol  (nd10-compose-trigger-policy r.base-policy overlays))
               (clamped  (nd10-clamp-hot-reload-policy eff-pol cap nl demand-kind))
               (part     (nd11-resolve-base-partition eff-pol cap)))
          (%zero-layer-score-vecs! r.turn-accum-vec nl E)
          (set! r.turn-active? #t)
          (set! r.turn-tenant-hash tenant-h)
          (set! r.turn-corpus-epoch corpus-epoch)
          (set! r.turn-branch active-branch)
          (set! r.turn-cut-digest cut-digest)
          (set! r.turn-focal-ids focal-ids)
          (set! r.turn-demand-kind demand-kind)
          (set! r.turn-stale-in-cut stale-in-cut)
          (set! r.turn-defeated? #f)
          (set! r.turn-waves-observed 0)
          (set! r.live-corpus-epoch corpus-epoch)
          (set! r.trigger-fires (fx+ r.trigger-fires 1))
          (cond
            ((or (not (nd10-clamped-policy-enabled? clamped))
                 (not (fx= stale-in-cut 0)))
             (when (not (fx= stale-in-cut 0))
               (set! r.trigger-skips-defeated (fx+ r.trigger-skips-defeated 1)))
             (values 0 0 0))
            (observe-only? (values 0 0 0))
            ;; `ND-11d`: Same-cut non-expanding no-op hysteresis (`0` redundant swap churn!).
            ((and (not policy-overlay)
                  (nd11-same-cut-noop-skip?
                    r.last-cut-digest cut-digest r.last-epoch corpus-epoch
                    r.last-branch active-branch r.last-demand-code dcode
                    r.last-policy-gen r.policy-reload-gen r.last-overlay-gen r.overlay-gen))
             (set! r.same-cut-skips (fx+ r.same-cut-skips 1))
             (values 0 0 0))
            (else
             (let-values (((strata sem-hit?)
                           (lineage-expert-reloader-collect-strata
                             r tenant-h corpus-epoch active-branch cut-digest
                             focal-ids precedence-list shadowed-ids external-defeats
                             stale-in-cut clamped graph-index
                             (nd11-base-partition-semantic-neighbor-w-q16 part))))
               (when sem-hit? (set! r.semantic-neighbor-hits (fx+ r.semantic-neighbor-hits 1)))
               (if (null? strata)
                 (values 0 0 0)
                 (let* ((comp-ep     (pre-wired-pool-state-completed-epoch pool))
                        (next-wep    (fx+ (pre-wired-expert-slab-driver-wave-epoch drv) 1))
                        (dswap-cap   (nd10-clamped-policy-demand-swap-cap clamped))
                        (max-tot-sw  (nd10-clamped-policy-eff-max-total-swaps clamped))
                        (eff-hyst    (nd10-clamped-policy-eff-hyst clamped))
                        (eff-mk      (nd10-clamped-policy-eff-madvise-k clamped))
                        (eff-ml      (nd10-clamped-policy-eff-advise-layers clamped))
                        (max-tot-adv (nd10-clamped-policy-eff-max-total-advises clamped))
                        (min-sc      (nd10-clamped-policy-min-trigger-score clamped))
                        (live-v      (pre-wired-transient-staging-layer-live-hot stg))
                        (hcnts       (pre-wired-pool-state-hot-counts pool))
                        (mvec        r.layer-cold-misses)
                        (tot-miss    (let lp ((i 0) (a 0))
                                       (if (fx>= i nl) a (lp (fx+ i 1) (fx+ a (s32vector-ref mvec i))))))
                        (scores      r.scratch-scores)
                        (dmarks      r.desired-marks)
                        (tot-fills   0)
                        (tot-swaps   0)
                        (tot-advs    0))
                   (set! r.trigger-hits (fx+ r.trigger-hits 1))
                   (do ((li 0 (fx+ li 1))) ((fx>= li nl))
                     (do ((e 0 (fx+ e 1))) ((fx>= e E)) (s32vector-set! scores e 0))
                     (for-each
                       (lambda (sp)
                         (let* ((ent (:- (car sp) lineage-footprint-entry))
                                (wq  (:- (cdr sp) :fixnum))
                                (lsv (:- (vector-ref (lineage-footprint-entry-layer-scores ent) li) :s32vector)))
                           (do ((e 0 (fx+ e 1))) ((fx>= e E))
                             (let ((v (s32vector-ref lsv e)))
                               (when (fx> v 0)
                                 (let ((add (fxmax 1 (fxarithmetic-shift-right (fx* v wq) 16))))
                                   (s32vector-set! scores e (fxmin 65535 (fx+ (s32vector-ref scores e) add)))))))))
                       strata)
                     (let* ((rem-bud  (fxmax 0 (fx- max-tot-sw (fx+ tot-fills tot-swaps))))
                            (l-m      (s32vector-ref mvec li))
                            (l-cap    (nd11-adaptive-layer-swap-cap l-m tot-miss rem-bud dswap-cap))
                            (lay      (:- (vector-ref lays li) pre-wired-slab-layer))
                            (slots    (:- (vector-ref (pre-wired-pool-state-layers-vec pool) li) :vector))
                            (lcap     (vector-length slots))
                            (lbcap    (fxmin r.base-core-cap lcap))
                            (cands    (if (fx> lcap 0) (expert-extract-top-candidates scores E min-sc (fx+ lcap eff-mk)) '()))
                            (e2s      (:- (vector-ref (pre-wired-pool-state-e2s-vec pool) li) :s32vector))
                            (live-n   (s32vector-ref live-v li))
                            (floor-s  (expert-find-floor-slot slots lcap))
                            (bind-plans '()) (unbind-sl '()) (reserved '()) (l-swaps 0) (l-advs 0))
                       ;; Decay per-layer miss density gently (`3/4`) so recent bottleneck layers dominate.
                       (when (fx> l-m 0) (s32vector-set! mvec li (fxquotient (fx* l-m 3) 4)))
                       (set! r.desired-gen (fx+ r.desired-gen 1))
                       (let ((dgen r.desired-gen))
                         (let ml ((xs cands) (k 0))
                           (when (and (pair? xs) (fx< k lcap))
                             (s32vector-set! dmarks (:- (caar xs) :fixnum) dgen)
                             (ml (cdr xs) (fx+ k 1))))
                         (for-each
                           (lambda (pr)
                             (let* ((eid  (:- (car pr) :fixnum))
                                    (sc   (:- (cdr pr) :fixnum))
                                    (res? (fx>= (s32vector-ref e2s eid) 0)))
                               (unless res?
                                 (let ((reloaded? #f))
                                   ;; Zero-eviction lazy expand into FREE dynamic slots first (`0` evictions, `free-fills > 0`!)
                                   (let* ((fdyn   (expert-find-free-t1-slot slots lbcap lcap reserved))
                                          (free-s (if (fx>= fdyn 0) fdyn (expert-find-free-t1-slot slots 0 lcap reserved)))
                                          (fcap   (fxmax l-cap (fxmin 8 (fxmax 0 (fx- lcap live-n))))))
                                     (if (and (fx>= free-s 0)
                                              (nd10-tier1-hot-reload-admissible?
                                                free-s lcap eid E #f #t #f #f
                                                0 comp-ep 0 next-wep sc 0 eff-hyst
                                                l-swaps fcap tot-swaps (fxmax max-tot-sw (fx+ tot-swaps 1))))
                                       (let* ((sl (:- (vector-ref slots free-s) pre-wired-pool-slot))
                                              (tk (fx+ (pre-wired-pool-state-tick-counter pool) 1)))
                                         (set! (pre-wired-pool-state-tick-counter pool) tk)
                                         (set! (pre-wired-pool-slot-expert-id sl) eid)
                                         (set! (pre-wired-pool-slot-freq sl) (fxmax 2 (fxmin 16 sc)))
                                         (set! (pre-wired-pool-slot-last-used-tick sl) tk)
                                         (set! (pre-wired-pool-slot-hot? sl) #t)
                                         (s32vector-set! e2s eid free-s)
                                         (set! live-n (nd10-post-reload-live-slots live-n lcap #t #t))
                                         (s32vector-set! live-v li live-n)
                                         (s32vector-set! hcnts li live-n)
                                         (set! reserved (cons free-s reserved))
                                         (set! bind-plans (cons (cons eid free-s) bind-plans))
                                         (set! l-swaps (fx+ l-swaps 1))
                                         (set! tot-fills (fx+ tot-fills 1))
                                         (set! reloaded? #t))
                                       (when (and (fx< l-swaps l-cap) (fx< tot-swaps max-tot-sw))
                                         (let-values (((vic vsc blocked?)
                                                       (expert-find-coldest-lineage-victim
                                                         slots lcap lbcap r.base-floor-count
                                                         scores dmarks dgen comp-ep next-wep floor-s reserved)))
                                           (if (and (fx>= vic 0)
                                                    (let ((vsl (:- (vector-ref slots vic) pre-wired-pool-slot)))
                                                      (nd10-tier1-hot-reload-admissible?
                                                        vic lcap eid E #f #f #f #f
                                                        (pre-wired-pool-slot-last-gpu-epoch vsl) comp-ep
                                                        (pre-wired-pool-slot-pinned-wave-epoch vsl) next-wep
                                                        sc vsc eff-hyst
                                                        l-swaps l-cap tot-swaps max-tot-sw)))
                                             (let* ((vsl   (:- (vector-ref slots vic) pre-wired-pool-slot))
                                                    (old-e (pre-wired-pool-slot-expert-id vsl))
                                                    (ogpu  (pre-wired-pool-slot-last-gpu-epoch vsl))
                                                    (tk    (fx+ (pre-wired-pool-state-tick-counter pool) 1)))
                                               (set! (pre-wired-pool-state-tick-counter pool) tk)
                                               (when (fx> ogpu (pre-wired-pool-state-max-copied-slot-gpu-epoch pool))
                                                 (set! (pre-wired-pool-state-max-copied-slot-gpu-epoch pool) ogpu))
                                               (when (fx>= old-e 0)
                                                 (s32vector-set! e2s old-e -1)
                                                 (set! (pre-wired-pool-state-evictions pool)
                                                   (fx+ (pre-wired-pool-state-evictions pool) 1)))
                                               (set! (pre-wired-pool-slot-expert-id vsl) eid)
                                               (set! (pre-wired-pool-slot-freq vsl) (fxmax 2 (fxmin 16 sc)))
                                               (set! (pre-wired-pool-slot-last-used-tick vsl) tk)
                                               (set! (pre-wired-pool-slot-hot? vsl) #t)
                                               (s32vector-set! e2s eid vic)
                                               (set! reserved (cons vic reserved))
                                               (set! unbind-sl (cons vic unbind-sl))
                                               (set! bind-plans (cons (cons eid vic) bind-plans))
                                               (set! l-swaps (fx+ l-swaps 1))
                                               (set! tot-swaps (fx+ tot-swaps 1))
                                               (set! reloaded? #t))
                                             (when blocked?
                                               (set! r.hot-reload-deferred-inflight
                                                 (fx+ r.hot-reload-deferred-inflight 1))))))))
                                   (when (and (not reloaded?) (fx< li eff-ml) (fx< l-advs eff-mk) (fx< tot-advs max-tot-adv))
                                     (let* ((gs (pre-wired-slab-layer-gu-stride lay)) (ds (pre-wired-slab-layer-dn-stride lay))
                                            (sup (pre-wired-expert-slab-driver-split-up drv))
                                            (gu-off (nd11-slice-byte-off (pre-wired-slab-layer-gu-base-off lay) eid gs))
                                            (dn-off (nd11-slice-byte-off (pre-wired-slab-layer-dn-base-off lay) eid ds)))
                                       (gpu-prog-advise-file-range! prog (pre-wired-slab-layer-gu-path lay) gu-off gs)
                                       (gpu-prog-advise-file-range! prog (pre-wired-slab-layer-dn-path lay) dn-off ds)
                                       (when (and sup (pre-wired-slab-layer-split-gu? lay))
                                         (pre-wired-split-up-advise-expert! prog sup (pre-wired-slab-layer-up-path lay) (pre-wired-slab-layer-up-base-off lay) li eid))
                                       (set! l-advs (fx+ l-advs 1)) (set! tot-advs (fx+ tot-advs 1))
                                       (set! (pre-wired-transient-staging-hc-affinity-advises stg) (fx+ (pre-wired-transient-staging-hc-affinity-advises stg) 1))))))))
                           cands))
                       (when (or (pair? bind-plans) (pair? unbind-sl))
                         (pre-wired-expert-slab-driver-materialize-tier1-binds!
                           drv lay (reverse bind-plans) (reverse unbind-sl)))))
                   (let ((dt (flmax 0.0 (fl- (%now-ms) t0))))
                     (set! r.last-cut-digest cut-digest)
                     (set! r.last-epoch corpus-epoch)
                     (set! r.last-branch active-branch)
                     (set! r.last-demand-code dcode)
                     (set! r.last-policy-gen r.policy-reload-gen)
                     (set! r.last-overlay-gen r.overlay-gen)
                     (set! r.hot-reload-free-fills (fx+ r.hot-reload-free-fills tot-fills))
                     (set! r.hot-reload-quiesced-swaps (fx+ r.hot-reload-quiesced-swaps tot-swaps))
                     (set! r.madvise-advises-issued (fx+ r.madvise-advises-issued tot-advs))
                     (set! r.last-trigger-ms dt)
                     (set! r.total-trigger-ms (fl+ r.total-trigger-ms dt))
                     (values tot-fills tot-swaps tot-advs))))))))))))

(def (%reloader-stats-for-driver drv) => :list
  (let ((rel (concurrent-table-ref +lineage-reloaders-by-drv+ drv #f)))
    (if (not (lineage-expert-reloader? rel))
      '()
      (using (r rel :- lineage-expert-reloader)
        `((nd10-policy-reload-gen        . ,r.policy-reload-gen)
          (nd10-trigger-fires            . ,r.trigger-fires)
          (nd10-trigger-hits             . ,r.trigger-hits)
          (nd10-trigger-skips-defeated   . ,r.trigger-skips-defeated)
          (nd10-hot-reload-free-fills    . ,r.hot-reload-free-fills)
          (nd10-hot-reload-quiesced-swaps . ,r.hot-reload-quiesced-swaps)
          (nd10-hot-reload-deferred      . ,r.hot-reload-deferred-inflight)
          (nd10-madvise-advises          . ,r.madvise-advises-issued)
          (nd10-footprint-commits        . ,r.footprint-commits)
          (nd10-footprint-commits-rej    . ,r.footprint-commits-rejected)
          (nd10-epoch-flushes            . ,r.epoch-flushes)
          (nd10-footprints-live          . ,(hash-length r.footprint-ht))
          (nd10-last-trigger-ms          . ,r.last-trigger-ms)
          (nd10-total-trigger-ms         . ,r.total-trigger-ms)
          (nd11-base-core-cap            . ,r.base-core-cap)
          (nd11-base-floor-count         . ,r.base-floor-count)
          (nd11-base-wired-slots         . ,r.base-wired-slots)
          (nd11-base-core-advises        . ,r.base-core-advises)
          (nd11-active-overlays          . ,(hash-length r.active-overlays))
          (nd11-overlay-gen              . ,r.overlay-gen)
          (nd11-explicit-removes         . ,r.hot-reload-explicit-removes)
          (nd11-semantic-neighbor-hits   . ,r.semantic-neighbor-hits)
          (nd11-same-cut-skips           . ,r.same-cut-skips)
          (nd11-ascent-arbiter-runs      . ,r.ascent-arbiter-runs)
          (nd11-sediment-loads           . ,r.sediment-loads)
          (nd11-sediment-saves           . ,r.sediment-saves))))))

(def (lineage-expert-reloader-stats prog) => :list
  (let ((drv (and prog (pre-wired-expert-slab-driver-for-prog prog))))
    (if drv (%reloader-stats-for-driver drv) '())))

(pre-wired-expert-slab-driver-set-observe-hook! %on-slab-layer-observe!)
(pre-wired-expert-slab-driver-set-stats-hook! %reloader-stats-for-driver)
