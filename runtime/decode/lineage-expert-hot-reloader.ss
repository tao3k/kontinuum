;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Engineering Rules & POO Policies `ND-10a..10e`: Live Metal 3 GQL x Reasoning
;;; x Lineage Hot/Cold Expert Trigger & POO Epoch-Fenced Tier-1 Hot-Core
;;; Hot-Reloader (`runtime/decode/lineage-expert-hot-reloader.ss`).
;;;
;;; Connects the causal-cut epistemic layer (`epistemic-chat-causal-cut.ss`,
;;; `holographic-holedag-nodecode.ss`) directly to the live Metal 3 MoE driver
;;; (`pre-wired-expert-slab-driver.ss`, `pre-wired-transient-staging.ss`):
;;;   - Zero-dispatch online expert footprint capture directly from host-slab
;;;     `b-top-ids`/`b-top-w` readbacks (`ND-10e`), scoped strictly by
;;;     `(tenant, corpus-epoch, active-branch, cut-digest/focal-section)`.
;;;   - Proactive pre-wave trigger BEFORE Layer 0 executes: resolves C4 lineage
;;;     stratum weights (`FocalCut > FocalSection > NonDefeatedAncestor > Branch`),
;;;     strictly blocks cross-tenant / stale-epoch / defeated footprints (`ND-10a`),
;;;     clamps runtime POO `.mix` policy overrides fail-closed (`ND-10b`), executes
;;;     epoch-quiesced zero-copy `bit-62` Tier-1 Hot-Core hot-reloads (`ND-10c`,
;;;     `0` dynamic GPU buffer allocs, `0-ULP` byte-offset invariant `ND-10d`), and
;;;     issues bounded multi-layer `MADV_WILLNEED` pre-advises (`hc-affinity-advises`).
;;;
;;; Strict boundaries: ZERO C/FFI imports, ZERO new Metal kernels, ZERO raw mutexes.

(import :std/sync/concurrent
        (only-in :clan/poo/object .mix .@)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
        :tao3k/kontinuum/std/lease/lineage-demand-expert-hot-reload
        "device-program.ss"
        "pre-wired-transient-staging.ss"
        "pre-wired-expert-slab-driver.ss")

(export
  current-nd10-lineage-hot-reload-enabled?
  (struct-out lineage-footprint-entry)
  (struct-out lineage-expert-reloader)
  lineage-expert-reloader-for-driver
  lineage-expert-reloader-for-prog
  lineage-expert-reloader-mix-policy!
  lineage-expert-reloader-reset-policy!
  lineage-expert-reloader-begin-turn-trigger!
  lineage-expert-reloader-commit-turn!
  lineage-expert-reloader-flush-epoch!
  lineage-expert-reloader-stats)

(declare (block) (standard-bindings) (extended-bindings))

(def current-nd10-lineage-hot-reload-enabled? (make-parameter #t))
(def +lineage-reloaders-by-drv+ (make-concurrent-table 16 eq? eq?-hash))

(def (%now-ms) => :flonum
  (fl* (host-clock-now-s) 1000.0))

;; Deterministic FNV-1a 64-bit string hash for tenant isolation keys.
(def (%str-fnv64 (s : :string)) => :integer
  (let* ((bv (string->utf8 s))
         (n  (u8vector-length bv)))
    (let lp ((i 0) (h #xcbf29ce484222325))
      (if (fx>= i n)
        h
        (lp (fx+ i 1)
            (bitwise-and (* (bitwise-xor h (u8vector-ref bv i)) #x100000001b3)
                         #xffffffffffffffff))))))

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
  ((drv                        : pre-wired-expert-slab-driver)
   (n-layers                   : :fixnum)
   (n-experts                  : :fixnum)
   (base-policy                : :t)
   (policy-reload-gen          : :fixnum)
   (live-corpus-epoch          : :fixnum)
   ;; Active turn context (set by begin-turn-trigger!, consumed by observe & commit)
   (turn-active?               : :boolean)
   (turn-tenant-hash           : :integer)
   (turn-corpus-epoch          : :fixnum)
   (turn-branch                : :fixnum)
   (turn-cut-digest            : :integer)
   (turn-focal-ids             : :list)
   (turn-demand-kind           : :symbol)
   (turn-stale-in-cut          : :fixnum)
   (turn-defeated?             : :boolean)
   (turn-waves-observed        : :fixnum)
   (turn-accum-vec             : :vector) ;; vector(L) of s32vector(E)
   (scratch-scores             : :s32vector)
   (desired-marks              : :s32vector)
   (desired-gen                : :fixnum)
   ;; Footprints scoped strictly by `(tenant-hash, corpus-epoch, active-branch, scope)`
   (footprint-ht               : :t)
   ;; Telemetry
   (trigger-fires              : :fixnum)
   (trigger-hits               : :fixnum)
   (trigger-skips-defeated     : :fixnum)
   (hot-reload-free-fills      : :fixnum)
   (hot-reload-quiesced-swaps  : :fixnum)
   (hot-reload-deferred-inflight : :fixnum)
   (madvise-advises-issued     : :fixnum)
   (footprint-commits          : :fixnum)
   (footprint-commits-rejected : :fixnum)
   (epoch-flushes              : :fixnum)
   (last-trigger-ms            : :flonum)
   (total-trigger-ms           : :flonum))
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
                   (rel  (make-lineage-expert-reloader
                           d nl E LineageDemandExpertHotReloadPolicy. 1 1
                           #f 0 1 0 0 '() 'query-decode 0 #f 0
                           (%make-layer-score-vecs nl E)
                           (make-s32vector E 0) (make-s32vector E 0) 0
                           (make-hash-table)
                           0 0 0 0 0 0 0 0 0 0 0.0 0.0)))
              (concurrent-table-set! +lineage-reloaders-by-drv+ d rel)
              rel))))))

(def (lineage-expert-reloader-for-prog prog)
  (let ((drv (and prog (pre-wired-expert-slab-driver-for-prog prog))))
    (and drv (lineage-expert-reloader-for-driver drv))))

;; ============================================================================
;; 1. Runtime POO Policy Hot-Reloading (`ND-10b` via `.mix` + Fail-Closed Clamp)
;; ============================================================================

;; Dynamically `.mix` a caller/domain POO policy mixin onto the live reloader,
;; clamping monotonically against the driver's UMA cap and bumping `policy-reload-gen`.
(def (lineage-expert-reloader-mix-policy! prog policy-mixin)
  (let ((rel (lineage-expert-reloader-for-prog prog)))
    (if (not (lineage-expert-reloader? rel))
      (values 'no-moe-driver 0 #f)
      (using (r rel :- lineage-expert-reloader)
        (let* ((pool   (:- (pre-wired-expert-slab-driver-pool r.drv) pre-wired-pool-state))
               (cap    (pre-wired-pool-state-cap-per-layer pool))
               (merged (.mix policy-mixin r.base-policy))
               (clamp  (nd10-clamp-hot-reload-policy merged cap r.n-layers 'query-decode))
               (ngen   (fx+ r.policy-reload-gen 1)))
          (set! r.base-policy merged)
          (set! r.policy-reload-gen ngen)
          (values 'reloaded ngen clamp))))))

(def (lineage-expert-reloader-reset-policy! prog) => :fixnum
  (let ((rel (lineage-expert-reloader-for-prog prog)))
    (if (not (lineage-expert-reloader? rel))
      0
      (using (r rel :- lineage-expert-reloader)
        (set! r.base-policy LineageDemandExpertHotReloadPolicy.)
        (set! r.policy-reload-gen (fx+ r.policy-reload-gen 1))
        r.policy-reload-gen))))

;; ============================================================================
;; 2. Zero-Dispatch Online Expert Footprint Capture (`ND-10e`)
;; ============================================================================

(def (%on-slab-layer-observe! drv (li : :fixnum) (B : :fixnum) (K : :fixnum)
                              (E : :fixnum) (ids : :u32vector) (ws : :f32vector)) => :void
  (when (current-nd10-lineage-hot-reload-enabled?)
    (let ((rel (concurrent-table-ref +lineage-reloaders-by-drv+ drv #f)))
      (when (lineage-expert-reloader? rel)
        (using (r rel :- lineage-expert-reloader)
          (when (and r.turn-active? (fx>= li 0) (fx< li r.n-layers))
            (let* ((sv    (:- (vector-ref r.turn-accum-vec li) :s32vector))
                   (tot-p (fx* B K))
                   (dec?  (fx<= B 16))
                   (base  (if dec? 4 1))
                   (wmul  (if dec? 8.0 2.0)))
              (when (fx= li 0)
                (set! r.turn-waves-observed (fx+ r.turn-waves-observed 1)))
              (do ((i 0 (fx+ i 1))) ((fx>= i tot-p))
                (let ((e (u32vector-ref ids i)))
                  (when (and (fx>= e 0) (fx< e E))
                    (let* ((w   (flmax 0.0 (f32vector-ref ws i)))
                           (inc (fx+ base (inexact->exact (flfloor (fl* w wmul)))))
                           (cur (s32vector-ref sv e)))
                      (s32vector-set! sv e (fxmin 65535 (fx+ cur inc)))))))))))))
  (void))

;; Merge accumulated turn scores into a single scoped footprint entry with
;; gentle decay (`3/4 * old + new`) so active lineage patterns converge fast.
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
              (let ((decayed (fxquotient (fx* ov 3) 4)))
                (s32vector-set! dst ei (fxmin 65535 (fx+ decayed nv)))))))))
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

;; Flush stale-epoch footprints cleanly on corpus reload or belief revision.
(def (lineage-expert-reloader-flush-epoch! prog (new-epoch : :fixnum)) => :fixnum
  (let ((rel (lineage-expert-reloader-for-prog prog)))
    (if (not (lineage-expert-reloader? rel))
      0
      (using (r rel :- lineage-expert-reloader)
        (let ((n (hash-length r.footprint-ht)))
          (set! r.footprint-ht (make-hash-table))
          (set! r.live-corpus-epoch (fxmax 1 new-epoch))
          (set! r.turn-active? #f)
          (when (fx> n 0) (set! r.epoch-flushes (fx+ r.epoch-flushes 1)))
          n)))))

;; ============================================================================
;; 3. Proactive Pre-Wave Trigger & Epoch-Fenced Tier-1 Hot-Reload (`ND-10a..10d`)
;; ============================================================================

;; Select top-K `(eid . score)` pairs above `min-score` descending by score.
(def (%extract-top-candidates (scores : :s32vector) (E : :fixnum)
                              (min-score : :fixnum) (limit : :fixnum)) => :list
  (let ((pairs '()))
    (do ((e 0 (fx+ e 1))) ((fx>= e E))
      (let ((sc (s32vector-ref scores e)))
        (when (fx>= sc min-score)
          (set! pairs (cons (cons e sc) pairs)))))
    (let ((sorted (pre-wired-transient-sort-freq-desc pairs)))
      (let lp ((xs sorted) (k 0) (acc '()))
        (if (or (null? xs) (fx>= k limit))
          (reverse acc)
          (lp (cdr xs) (fx+ k 1) (cons (car xs) acc)))))))

;; Find free slot (`expert-id < 0`) in `slots` not in `reserved`.
(def (%find-free-t1-slot (slots : :vector) (cap : :fixnum) (reserved : :list)) => :fixnum
  (let lp ((s 0))
    (cond
      ((fx>= s cap) -1)
      ((and (not (memv s reserved))
            (fx< (pre-wired-pool-slot-expert-id (:- (vector-ref slots s) pre-wired-pool-slot)) 0))
       s)
      (else (lp (fx+ s 1))))))

;; Identify coldest quiesced, non-floor, non-desired Tier-1 victim slot.
;; Returns `(values slot-idx victim-score inflight-blocked?)`.
;; Floor protection: the single highest-frequency slot in each layer (`floor-slot`)
;; is treated as the immutable `TenantFloorAnchor` (`old-is-floor? = #t`).
(def (%find-coldest-lineage-victim
       (slots : :vector) (cap : :fixnum) (scores : :s32vector)
       (dmarks : :s32vector) (dgen : :fixnum)
       (comp-ep : :fixnum) (next-wave-ep : :fixnum)
       (floor-slot : :fixnum) (reserved : :list))
  (let lp ((s 0) (best -1) (bscore 99999999) (btick 0) (blocked? #f))
    (if (fx>= s cap)
      (values best bscore blocked?)
      (if (or (fx= s floor-slot) (memv s reserved))
        (lp (fx+ s 1) best bscore btick blocked?)
        (let* ((sl (:- (vector-ref slots s) pre-wired-pool-slot))
               (e  (pre-wired-pool-slot-expert-id sl)))
          (cond
            ((fx< e 0) (lp (fx+ s 1) best bscore btick blocked?))
            ((fx= (s32vector-ref dmarks e) dgen)
             (lp (fx+ s 1) best bscore btick blocked?))
            ((or (fx> (pre-wired-pool-slot-last-gpu-epoch sl) comp-ep)
                 (fx>= (pre-wired-pool-slot-pinned-wave-epoch sl) next-wave-ep))
             (lp (fx+ s 1) best bscore btick #t))
            (else
             (let* ((lin-s (s32vector-ref scores e))
                    (rec-s (fxquotient (pre-wired-pool-slot-freq sl) 4))
                    (eff-s (fx+ lin-s rec-s))
                    (tk    (pre-wired-pool-slot-last-used-tick sl)))
               (if (or (fx< best 0)
                       (fx< eff-s bscore)
                       (and (fx= eff-s bscore) (fx< tk btick)))
                 (lp (fx+ s 1) s eff-s tk blocked?)
                 (lp (fx+ s 1) best bscore btick blocked?))))))))))

(def (%find-floor-slot (slots : :vector) (cap : :fixnum)) => :fixnum
  (let lp ((s 0) (best -1) (bf -1))
    (if (fx>= s cap)
      best
      (let* ((sl (:- (vector-ref slots s) pre-wired-pool-slot))
             (e  (pre-wired-pool-slot-expert-id sl))
             (f  (pre-wired-pool-slot-freq sl)))
        (if (and (fx>= e 0) (fx> f bf))
          (lp (fx+ s 1) s f)
          (lp (fx+ s 1) best bf))))))

;; Collect all admissible `(entry . weight-q16)` pairs in strict C4 precedence order:
;; `ExactCut > FocalSections > NonDefeatedAncestors > BranchBaseline`.
(def (%collect-admissible-strata
       (r : lineage-expert-reloader) (tenant-h : :integer) (epoch : :fixnum)
       (branch : :fixnum) (cut-digest : :integer) (focal-ids : :list)
       (precedence-list : :list) (shadowed-ids : :list) (external-defeats : :list)
       (stale-in-cut : :fixnum) (clamped : nd10-clamped-policy)) => :list
  (let ((ht  (lineage-expert-reloader-footprint-ht r))
        (out '()))
    (def (try-add! kind scope wq16)
      (when (fx> wq16 0)
        (let ((ent (hash-ref ht (%fp-key tenant-h epoch branch kind scope) #f)))
          (when (lineage-footprint-entry? ent)
            (let ((e (:- ent lineage-footprint-entry)))
              (when (nd10-lineage-trigger-admissible?
                      (lineage-footprint-entry-tenant-hash e) tenant-h
                      (lineage-footprint-entry-corpus-epoch e) epoch
                      (lineage-footprint-entry-active-branch e) branch
                      stale-in-cut
                      (lineage-footprint-entry-defeated? e)
                      wq16)
                (set! out (cons (cons e wq16) out))))))))
    (when (not (= cut-digest 0))
      (try-add! "CUT" (number->string cut-digest) (nd10-clamped-policy-focal-cut-w-q16 clamped)))
    (for-each
      (lambda (pr)
        (try-add! "SEC" (:- (car pr) :string) (:- (cdr pr) :fixnum)))
      (nd10-c4-resolve-lineage-stratum-weights
        precedence-list focal-ids shadowed-ids external-defeats clamped))
    (try-add! "BR" (number->string branch) (nd10-clamped-policy-branch-w-q16 clamped))
    (reverse out)))

;; Proactive pre-wave GQL x Reasoning x Lineage hot/cold expert trigger!
;; Called BEFORE Layer 0 runs on Metal 3. Returns `(values free-fills swaps advises)`.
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
       stale-in-cut: (stale-in-cut : :fixnum := 0)
       policy-overlay: (policy-overlay : :t := #f))
  (let ((rel (and (current-nd10-lineage-hot-reload-enabled?)
                  (lineage-expert-reloader-for-prog prog))))
    (if (not (lineage-expert-reloader? rel))
      (values 0 0 0)
      (using (r rel :- lineage-expert-reloader)
        (let* ((t0       (%now-ms))
               (tenant-h (%str-fnv64 tenant-domain))
               (drv      r.drv)
               (pool     (:- (pre-wired-expert-slab-driver-pool drv) pre-wired-pool-state))
               (stg      (:- (pre-wired-expert-slab-driver-staging drv) pre-wired-transient-staging))
               (lays     (pre-wired-expert-slab-driver-layers drv))
               (nl       r.n-layers)
               (E        r.n-experts)
               (cap      (pre-wired-pool-state-cap-per-layer pool))
               (dmixin   (nd10-demand-mixin-for-kind demand-kind))
               (overlays (if policy-overlay (list policy-overlay dmixin) (list dmixin)))
               (eff-pol  (nd10-compose-trigger-policy r.base-policy overlays))
               (clamped  (nd10-clamp-hot-reload-policy eff-pol cap nl demand-kind)))
          ;; Prepare clean turn accumulator for zero-dispatch online capture.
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
            (else
             (let ((strata (%collect-admissible-strata
                             r tenant-h corpus-epoch active-branch cut-digest
                             focal-ids precedence-list shadowed-ids external-defeats
                             stale-in-cut clamped)))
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
                        (gs          (pre-wired-transient-staging-gu-stride stg))
                        (ds          (pre-wired-transient-staging-dn-stride stg))
                        (scores      r.scratch-scores)
                        (dmarks      r.desired-marks)
                        (tot-fills   0)
                        (tot-swaps   0)
                        (tot-advs    0))
                   (set! r.trigger-hits (fx+ r.trigger-hits 1))
                   (do ((li 0 (fx+ li 1))) ((fx>= li nl))
                     (do ((e 0 (fx+ e 1))) ((fx>= e E)) (s32vector-set! scores e 0))
                     ;; Weighted sum across C4-ordered admissible lineage strata.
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
                     (let* ((cands (if (fx> cap 0)
                                     (%extract-top-candidates scores E min-sc (fx+ cap eff-mk))
                                     '()))
                            (lay   (:- (vector-ref lays li) pre-wired-slab-layer))
                            (slots (:- (vector-ref (pre-wired-pool-state-layers-vec pool) li) :vector))
                            (e2s   (:- (vector-ref (pre-wired-pool-state-e2s-vec pool) li) :s32vector))
                            (live-n (s32vector-ref live-v li))
                            (floor-s (%find-floor-slot slots cap))
                            (bind-plans '())
                            (unbind-sl  '())
                            (reserved   '())
                            (l-swaps    0)
                            (l-advs     0))
                       ;; Mark top-`cap` desired experts for this lineage (`old-in-desired?` protection!).
                       (set! r.desired-gen (fx+ r.desired-gen 1))
                       (let ((dgen r.desired-gen))
                         (let ml ((xs cands) (k 0))
                           (when (and (pair? xs) (fx< k cap))
                             (s32vector-set! dmarks (:- (caar xs) :fixnum) dgen)
                             (ml (cdr xs) (fx+ k 1))))
                         ;; Bounded epoch-quiesced Tier-1 Hot-Core hot-reload + MADV_WILLNEED prewarm.
                         (for-each
                           (lambda (pr)
                             (let* ((eid   (:- (car pr) :fixnum))
                                    (sc    (:- (cdr pr) :fixnum))
                                    (res?  (fx>= (s32vector-ref e2s eid) 0)))
                               (unless res?
                                 (let ((reloaded? #f))
                                   (when (and (fx< l-swaps dswap-cap)
                                              (fx< (fx+ tot-fills tot-swaps) max-tot-sw))
                                     (let ((free-s (%find-free-t1-slot slots cap reserved)))
                                       (if (and (fx>= free-s 0)
                                                (nd10-tier1-hot-reload-admissible?
                                                  free-s cap eid E #f #t #f #f
                                                  0 comp-ep 0 next-wep sc 0 eff-hyst
                                                  l-swaps dswap-cap (fx+ tot-fills tot-swaps) max-tot-sw))
                                         (let* ((sl (:- (vector-ref slots free-s) pre-wired-pool-slot))
                                                (tk (fx+ (pre-wired-pool-state-tick-counter pool) 1)))
                                           (set! (pre-wired-pool-state-tick-counter pool) tk)
                                           (set! (pre-wired-pool-slot-expert-id sl) eid)
                                           (set! (pre-wired-pool-slot-freq sl) (fxmax 2 (fxmin 16 sc)))
                                           (set! (pre-wired-pool-slot-last-used-tick sl) tk)
                                           (set! (pre-wired-pool-slot-hot? sl) #t)
                                           (s32vector-set! e2s eid free-s)
                                           (set! live-n (nd10-post-reload-live-slots live-n cap #t #t))
                                           (s32vector-set! live-v li live-n)
                                           (s32vector-set! hcnts li live-n)
                                           (set! reserved (cons free-s reserved))
                                           (set! bind-plans (cons (cons eid free-s) bind-plans))
                                           (set! l-swaps (fx+ l-swaps 1))
                                           (set! tot-fills (fx+ tot-fills 1))
                                           (set! reloaded? #t))
                                         (let-values (((vic vsc blocked?)
                                                       (%find-coldest-lineage-victim
                                                         slots cap scores dmarks dgen
                                                         comp-ep next-wep floor-s reserved)))
                                           (if (and (fx>= vic 0)
                                                    (let ((vsl (:- (vector-ref slots vic) pre-wired-pool-slot)))
                                                      (nd10-tier1-hot-reload-admissible?
                                                        vic cap eid E #f #f #f #f
                                                        (pre-wired-pool-slot-last-gpu-epoch vsl) comp-ep
                                                        (pre-wired-pool-slot-pinned-wave-epoch vsl) next-wep
                                                        sc vsc eff-hyst
                                                        l-swaps dswap-cap (fx+ tot-fills tot-swaps) max-tot-sw)))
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
                                   ;; Remaining cold lineage experts receive non-blocking `MADV_WILLNEED`.
                                   (when (and (not reloaded?)
                                              (fx< li eff-ml)
                                              (fx< l-advs eff-mk)
                                              (fx< tot-advs max-tot-adv))
                                     (let ((gu-off (nd10-expert-slice-byte-off
                                                     (pre-wired-slab-layer-gu-base-off lay) eid gs))
                                           (dn-off (nd10-expert-slice-byte-off
                                                     (pre-wired-slab-layer-dn-base-off lay) eid ds)))
                                       (gpu-prog-advise-file-range!
                                         prog (pre-wired-slab-layer-gu-path lay) gu-off gs)
                                       (gpu-prog-advise-file-range!
                                         prog (pre-wired-slab-layer-dn-path lay) dn-off ds)
                                       (set! l-advs (fx+ l-advs 1))
                                       (set! tot-advs (fx+ tot-advs 1))
                                       (set! (pre-wired-transient-staging-hc-affinity-advises stg)
                                         (fx+ (pre-wired-transient-staging-hc-affinity-advises stg) 1))))))))
                           cands))
                       (when (or (pair? bind-plans) (pair? unbind-sl))
                         (pre-wired-expert-slab-driver-materialize-tier1-binds!
                           drv lay (reverse bind-plans) (reverse unbind-sl)))))
                   (let ((dt (flmax 0.0 (fl- (%now-ms) t0))))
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
          (nd10-total-trigger-ms         . ,r.total-trigger-ms))))))

(def (lineage-expert-reloader-stats prog) => :list
  (let ((drv (and prog (pre-wired-expert-slab-driver-for-prog prog))))
    (if drv (%reloader-stats-for-driver drv) '())))

;; Wire zero-dispatch observer & telemetry collector onto `pre-wired-expert-slab-driver`.
(pre-wired-expert-slab-driver-set-observe-hook! %on-slab-layer-observe!)
(pre-wired-expert-slab-driver-set-stats-hook! %reloader-stats-for-driver)
