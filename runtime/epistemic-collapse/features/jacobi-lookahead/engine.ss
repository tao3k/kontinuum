;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/engine
;;; Feature:   DisjointParallelJacobiLookahead (`(decode +jacobi-lookahead)`)
;;;
;;; Implements zero-extra-pass disjoint parallel Jacobi lookahead planning:
;;;   1. Exact Break-Even & Serial-Self-Draft Dominance Laws (exact integer
;;;      arithmetic, zero floating-point drift).
;;;   2. Disjoint Verification/Lookahead Partition (`V ∩ J = ∅`) with explicit
;;;      `committable-mask` (`1` for `V`, `0` for `J`), hardware Zero-Blit
;;;      capacity conservation (`|V| + |J| <= 8` on recurrent GDN Tree-WY,
;;;      `<= 16` on pure-attention), and guarded commit projection proving zero
;;;      KV/GDN contamination from any mutation inside `J`.
;;;   3. Zero-Extra-Expert-DRAM MoE Reuse confining `J`'s routed experts strictly
;;;      inside `V`'s already-loaded expert union (`J_experts ⊆ V_experts`,
;;;      `|V_experts ∪ J_experts| == |V_experts|`) with probability renormalization.
;;;   4. Online Break-Even ROI Gate shrinking `|J| -> 0` on incompressible
;;;      entropy storms with periodic single-slot canary re-probing and recovery.
;;;   5. Bounded Jacobi Fixed-Point N-Gram Pool + Pluggable `SubMsDraftSlotIface`
;;;      (compatible with shadow-draft / MTP / EAGLE lookahead candidate feeders)
;;;      and zero-allocation `still` telemetry sink.
;;;
;;; Strictly ZERO C/FFI imports, ZERO serving imports, ZERO raw mutexes, ZERO `Any`.

(import :std/interface
        :std/sync/atomic
        (only-in :clan/poo/object .def)
        "types.ss"
        "laws-and-pool.ss")

(export
  +jacobi-gdn-zero-blit-cap+
  +jacobi-pure-attn-tree-cap+
  +jacobi-default-max-lookahead-slots+
  +jacobi-default-max-neg-roi-streak+
  +jacobi-default-canary-interval+
  +jacobi-default-pool-capacity+
  +jacobi-telemetry-slot-planned-waves+
  +jacobi-telemetry-slot-active-j-slots+
  +jacobi-telemetry-slot-roi-shrinks+
  +jacobi-telemetry-slot-roi-canaries+
  +jacobi-telemetry-slot-moe-drops+
  +jacobi-telemetry-slot-contamination-blocks+
  +jacobi-telemetry-slot-pool-hits+
  +jacobi-telemetry-slot-pool-inserts+
  ;; Exact formal mathematical laws
  serial-self-draft-dominated?
  zero-extra-pass-tree-beats-baseline?
  jacobi-hardware-zero-blit-cap
  ;; Zero-contamination guarded commit projection
  jacobi-slot-committable?
  apply-disjoint-wave-commit!
  verify-disjoint-plan-invariants
  ;; Zero-extra-expert-DRAM MoE confinement
  dedup-expert-ids
  confine-lookahead-experts-to-verification-union
  jacobi-moe-wave-beats-baseline?
  ;; Bounded Jacobi N-Gram Lookahead Pool
  (struct-out jacobi-ngram-pool)
  make-jacobi-ngram-pool-empty
  jacobi-ngram-pool-insert!
  jacobi-ngram-pool-probe!
  jacobi-ngram-pool-reset!
  ;; Pluggable closure-backed Sub-ms Draft Slot adapter
  (struct-out closure-sub-ms-draft-slot)
  make-closure-sub-ms-draft-slot-iface
  ;; Planner & online break-even ROI governor
  (struct-out jacobi-lookahead-planner)
  jacobi-lookahead-planner-sub-ms-slot-opt
  create-jacobi-lookahead-planner
  make-jacobi-lookahead-planner-iface
  jacobi-plan-disjoint-wave!
  jacobi-observe-wave-outcome!
  jacobi-planner-roi-snapshot
  jacobi-planner-reset!
  jacobi-planner-attach-sub-ms-slot!
  jacobi-planner-set-b1-presync-fn!
  jacobi-planner-sync-b1-pre!
  jacobi-planner-set-b1-cooldown-stash-fn!
  jacobi-planner-stash-b1-cooldown!
  jacobi-planner-set-non-mtp-postsync-fn!
  jacobi-planner-sync-non-mtp-post!
  jacobi-planner-set-non-mtp-post-cooldown-stash-fn!
  jacobi-planner-stash-non-mtp-post-cooldown!
  mtp-non-mtp-wave-post-sync-count
  jacobi-planner-telemetry-snapshot
  DisjointJacobiLookaheadEngine.)

;; ============================================================================
;; 5. Pluggable Closure-Backed `SubMsDraftSlotIface`
;; ============================================================================

(defstruct closure-sub-ms-draft-slot
  ((propose-fn : :procedure)
   (observe-fn : :procedure)
   (reset-fn   : :procedure))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#closure-sub-ms-draft-slot)

(def (%csds-propose! (self : closure-sub-ms-draft-slot)
                     (anchor-tok : :fixnum) (out-toks : :s32vector) (max-j : :fixnum))
  => :fixnum
  (:- ((closure-sub-ms-draft-slot-propose-fn self) anchor-tok out-toks max-j) :fixnum))

(def (%csds-observe! (self : closure-sub-ms-draft-slot)
                     (committed-toks : :s32vector) (committed-len : :fixnum))
  => :void
  ((closure-sub-ms-draft-slot-observe-fn self) committed-toks committed-len)
  (void))

(def (%csds-reset! (self : closure-sub-ms-draft-slot)) => :void
  ((closure-sub-ms-draft-slot-reset-fn self))
  (void))

(implement SubMsDraftSlotIface closure-sub-ms-draft-slot
  (propose-lookahead! %csds-propose!)
  (observe-commit!    %csds-observe!)
  (reset-slot!        %csds-reset!))

(def (make-closure-sub-ms-draft-slot-iface (propose-fn : :procedure)
                                           (observe-fn : :procedure := (lambda (_ __) (void)))
                                           (reset-fn   : :procedure := (lambda () (void))))
  (SubMsDraftSlotIface (make-closure-sub-ms-draft-slot propose-fn observe-fn reset-fn)))

;; ============================================================================
;; 6. Disjoint Parallel Jacobi Lookahead Planner & Online Break-Even ROI Gate
;; ============================================================================

(defstruct jacobi-lookahead-planner
  ((max-lookahead-slots   : :fixnum)
   (max-neg-roi-streak    : :fixnum)
   (canary-interval       : :fixnum)
   (lookahead-budget      : :fixnum)
   (consecutive-neg-roi   : :fixnum)
   (waves-since-shrink    : :fixnum)
   (roi-shrink-count      : :fixnum)
   (roi-canary-count      : :fixnum)
   (roi-reexpand-count    : :fixnum)
   (planned-waves         : :fixnum)
   (ewma-accept-len       : :flonum)
   (ewma-overhead-ratio   : :flonum)
   (last-wave-canary?     : :boolean)
   (last-wave-had-j?      : :boolean)
   (pool                  : jacobi-ngram-pool)
   (sub-ms-slot-box       : :t)
   (b1-presync-box        : :t)
   (non-mtp-postsync-box  : :t)
   (b1-cd-stash-box       : :t)
   (non-mtp-cd-stash-box  : :t)
   (scratch-j-toks        : :s32vector)
   (state-gen-ab          : :t))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#jacobi-lookahead-planner)

(def (jacobi-lookahead-planner-sub-ms-slot-opt (planner : jacobi-lookahead-planner))
  (atomic-box-ref (jacobi-lookahead-planner-sub-ms-slot-box planner) (memory-order acquire)))

(def (create-jacobi-lookahead-planner
       (initial-budget      : :fixnum := 2)
       (max-lookahead-slots : :fixnum := +jacobi-default-max-lookahead-slots+)
       (max-neg-roi-streak  : :fixnum := +jacobi-default-max-neg-roi-streak+)
       (canary-interval     : :fixnum := +jacobi-default-canary-interval+)
       (pool-capacity       : :fixnum := +jacobi-default-pool-capacity+)
       (sub-ms-slot-opt     : :t := #f))
  => jacobi-lookahead-planner
  (let* ((max-j   (fxmax 0 (fxmin 8 max-lookahead-slots)))
         (init-b  (fxmax 0 (fxmin max-j initial-budget)))
         (streak  (fxmax 1 max-neg-roi-streak))
         (c-int   (fxmax 1 canary-interval))
         (slot    (if (and sub-ms-slot-opt (SubMsDraftSlotIface? sub-ms-slot-opt))
                    sub-ms-slot-opt
                    #f)))
    (make-jacobi-lookahead-planner
      max-j streak c-int init-b
      0 0 0 0 0 0
      1.0 1.0 #f #f
      (make-jacobi-ngram-pool-empty pool-capacity)
      (make-atomic-box slot)
      (make-atomic-box #f)
      (make-atomic-box #f)
      (make-atomic-box #f)
      (make-atomic-box #f)
      (make-s32vector 16 0)
      (make-atomic-fxbox 0))))

(def (jacobi-planner-attach-sub-ms-slot! (planner : jacobi-lookahead-planner) slot-opt) => :boolean
  (if (or (not slot-opt) (SubMsDraftSlotIface? slot-opt))
    (begin
      (atomic-box-set! (jacobi-lookahead-planner-sub-ms-slot-box planner) slot-opt (memory-order release))
      #t)
    #f))

(def (jacobi-planner-set-b1-presync-fn! (planner : jacobi-lookahead-planner) fn-opt) => :boolean
  (if (or (not fn-opt) (procedure? fn-opt))
    (begin
      (atomic-box-set! (jacobi-lookahead-planner-b1-presync-box planner) fn-opt (memory-order release))
      #t)
    #f))

(def (jacobi-planner-sync-b1-pre! (planner : jacobi-lookahead-planner) (cur-tok : :fixnum)) => :void
  (let ((fn (atomic-box-ref (jacobi-lookahead-planner-b1-presync-box planner) (memory-order acquire))))
    (when (procedure? fn) (fn cur-tok)))
  (void))

(def (jacobi-planner-set-b1-cooldown-stash-fn! (planner : jacobi-lookahead-planner) fn-opt) => :boolean
  (if (or (not fn-opt) (procedure? fn-opt))
    (begin
      (atomic-box-set! (jacobi-lookahead-planner-b1-cd-stash-box planner) fn-opt (memory-order release))
      #t)
    #f))

(def (jacobi-planner-stash-b1-cooldown! (planner : jacobi-lookahead-planner) (cur-tok : :fixnum)) => :void
  (let ((fn (atomic-box-ref (jacobi-lookahead-planner-b1-cd-stash-box planner) (memory-order acquire))))
    (when (procedure? fn) (fn cur-tok)))
  (void))

;; Pure Lean-bound post-wave MTP catch-up token count for non-MTP `B >= 2` waves
;; (`mtpNonMtpWavePostSyncCount` in `AboveShannonFrechetHorizonMtpCoherenceAndFreerideLaw.lean`):
;; returns `0` on `n-acc = 1` (zero extra CBs!) and `n-acc - 1` when `n-acc >= 2` on a linear prefix.
(def (mtp-non-mtp-wave-post-sync-count
       (has-slot? : :boolean) (is-mtp-wave? : :boolean) (linear-prefix? : :boolean)
       (n-acc : :fixnum) (base-after-pre : :fixnum) (new-main : :fixnum) (max-seq : :fixnum)) => :fixnum
  (if (and has-slot? (not is-mtp-wave?) linear-prefix?
           (fx>= n-acc 2)
           (fx= (fx+ base-after-pre n-acc) new-main)
           (fx< (fx+ new-main 1) max-seq))
    (fx- n-acc 1)
    0))

(def (jacobi-planner-set-non-mtp-postsync-fn! (planner : jacobi-lookahead-planner) fn-opt) => :boolean
  (if (or (not fn-opt) (procedure? fn-opt))
    (begin
      (atomic-box-set! (jacobi-lookahead-planner-non-mtp-postsync-box planner) fn-opt (memory-order release))
      #t)
    #f))

(def (jacobi-planner-sync-non-mtp-post!
       (planner : jacobi-lookahead-planner) (out-accepted : :s32vector)
       (n-acc : :fixnum) (pos0 : :fixnum)) => :void
  (when (fx>= n-acc 2)
    (let ((fn (atomic-box-ref (jacobi-lookahead-planner-non-mtp-postsync-box planner) (memory-order acquire))))
      (when (procedure? fn) (fn out-accepted n-acc pos0))))
  (void))

(def (jacobi-planner-set-non-mtp-post-cooldown-stash-fn! (planner : jacobi-lookahead-planner) fn-opt) => :boolean
  (if (or (not fn-opt) (procedure? fn-opt))
    (begin
      (atomic-box-set! (jacobi-lookahead-planner-non-mtp-cd-stash-box planner) fn-opt (memory-order release))
      #t)
    #f))

(def (jacobi-planner-stash-non-mtp-post-cooldown!
       (planner : jacobi-lookahead-planner) (out-accepted : :s32vector)
       (n-acc : :fixnum) (pos0 : :fixnum)) => :void
  (when (fx>= n-acc 2)
    (let ((fn (atomic-box-ref (jacobi-lookahead-planner-non-mtp-cd-stash-box planner) (memory-order acquire))))
      (when (procedure? fn) (fn out-accepted n-acc pos0))))
  (void))

(def (jacobi-planner-reset! (planner : jacobi-lookahead-planner)
                            (initial-budget : :fixnum := 2))
  => :void
  (using (p planner :- jacobi-lookahead-planner)
    (set! p.lookahead-budget (fxmax 0 (fxmin p.max-lookahead-slots initial-budget)))
    (set! p.consecutive-neg-roi 0)
    (set! p.waves-since-shrink 0)
    (set! p.roi-shrink-count 0)
    (set! p.roi-canary-count 0)
    (set! p.roi-reexpand-count 0)
    (set! p.planned-waves 0)
    (set! p.ewma-accept-len 1.0)
    (set! p.ewma-overhead-ratio 1.0)
    (set! p.last-wave-canary? #f)
    (set! p.last-wave-had-j? #f)
    (jacobi-ngram-pool-reset! p.pool)
    (let ((slot (atomic-box-ref p.sub-ms-slot-box (memory-order acquire))))
      (when (and slot (SubMsDraftSlotIface? slot))
        (SubMsDraftSlotIface-reset-slot! slot)))
    (atomic-fxbox-fetch-add! p.state-gen-ab 1 (memory-order acquire-release)))
  (void))

;; Plan a unified zero-extra-pass wave by preserving verification sub-tree `V`
;; in `[0, verify-n)` (`committable-mask = 1`) and appending strictly
;; `non_committable` parallel Jacobi lookahead slots `J` in
;; `[verify-n, verify-n + j-actual)` (`committable-mask = 0`), respecting:
;;   - hardware Zero-Blit cap (`8` recurrent GDN, `16` pure-attention),
;;   - online break-even ROI budget (`lookahead-budget`, or 1-slot canary probe
;;     when `lookahead-budget == 0` and `waves-since-shrink >= canary-interval`),
;;   - candidate sourcing priority: pluggable `SubMsDraftSlotIface` -> Jacobi
;;     fixed-point n-gram pool -> deterministic root-anchored lookahead seed.
(def (jacobi-plan-disjoint-wave! (planner : jacobi-lookahead-planner)
                                 (toks : :s32vector)
                                 (pars : :s32vector)
                                 (verify-n : :fixnum)
                                 (requested-cap : :fixnum)
                                 (recurrent-gdn? : :boolean))
  => jacobi-wave-plan
  (using (p planner :- jacobi-lookahead-planner)
    (let* ((buf-lim   (fxmin (s32vector-length toks) (s32vector-length pars)))
           (hw-cap    (fxmin buf-lim (jacobi-hardware-zero-blit-cap recurrent-gdn? requested-cap)))
           (v-actual  (fxmax 1 (fxmin verify-n hw-cap)))
           (rem-cap   (fxmax 0 (fx- hw-cap v-actual)))
           (was-act?  (fx> p.lookahead-budget 0))
           (canary?   (and (not was-act?)
                           (fx> p.max-lookahead-slots 0)
                           (fx>= p.waves-since-shrink p.canary-interval)
                           (fx> rem-cap 0)))
           (j-target  (cond
                        (was-act? (fxmin p.lookahead-budget (fxmin p.max-lookahead-slots rem-cap)))
                        (canary?  1)
                        (else     0)))
           (anchor    (if (fx> v-actual 0) (s32vector-ref toks (fx- v-actual 1)) 0))
           (root-tok  (s32vector-ref toks 0))
           (cand-n    (if (fx<= j-target 0)
                        0
                        (let* ((slot  (atomic-box-ref p.sub-ms-slot-box (memory-order acquire)))
                               (sub-n (if (and slot (SubMsDraftSlotIface? slot))
                                        (:- (SubMsDraftSlotIface-propose-lookahead!
                                              slot anchor p.scratch-j-toks j-target)
                                            :fixnum)
                                        0))
                               (clamped-sub (fxmax 0 (fxmin j-target sub-n))))
                          (if (fx>= clamped-sub j-target)
                            j-target
                            (let* ((need   (fx- j-target clamped-sub))
                                   (tmp    (make-s32vector need 0))
                                   (pool-n (jacobi-ngram-pool-probe! p.pool anchor tmp need)))
                              (do ((i 0 (fx+ i 1))) ((fx>= i pool-n))
                                (s32vector-set! p.scratch-j-toks (fx+ clamped-sub i)
                                                (s32vector-ref tmp i)))
                              (let ((filled (fx+ clamped-sub pool-n)))
                                ;; Remaining Jacobi lookahead slots carry anchored
                                ;; fixed-point probes for parallel trajectory seeding.
                                (do ((i filled (fx+ i 1))) ((fx>= i j-target))
                                  (s32vector-set! p.scratch-j-toks i
                                                  (if (fx= i 0) anchor root-tok)))
                                j-target))))))
           (j-actual  (fxmin j-target cand-n))
           (total     (fx+ v-actual j-actual))
           (mask      (make-u8vector total 0))
           (out-toks  (make-s32vector total 0))
           (out-pars  (make-s32vector total -1)))
      ;; Copy committable verification sub-tree `V` (`[0, v-actual)`).
      (s32vector-set! pars 0 -1)
      (do ((i 0 (fx+ i 1))) ((fx>= i v-actual))
        (u8vector-set! mask i 1)
        (s32vector-set! out-toks i (s32vector-ref toks i))
        (let ((par-i (if (fx= i 0) -1 (fxmax 0 (fxmin (fx- i 1) (s32vector-ref pars i))))))
          (s32vector-set! pars i par-i)
          (s32vector-set! out-pars i par-i)))
      ;; Append strictly `non_committable` Jacobi lookahead sub-tree `J`
      ;; (`[v-actual, total)`), chained from verification tail `v-actual - 1`
      ;; so `J` never alters any verification parent and stays topologically sorted.
      (do ((j 0 (fx+ j 1))) ((fx>= j j-actual))
        (let ((slot (fx+ v-actual j))
              (par  (if (fx= j 0) (fx- v-actual 1) (fx+ v-actual (fx- j 1))))
              (tok  (s32vector-ref p.scratch-j-toks j)))
          (u8vector-set! mask slot 0)
          (s32vector-set! toks slot tok)
          (s32vector-set! pars slot par)
          (s32vector-set! out-toks slot tok)
          (s32vector-set! out-pars slot par)))
      (set! p.planned-waves (fx+ p.planned-waves 1))
      (set! p.last-wave-canary? canary?)
      (set! p.last-wave-had-j? (fx> j-actual 0))
      (when canary?
        (set! p.roi-canary-count (fx+ p.roi-canary-count 1))
        (set! p.waves-since-shrink 0)
        (%telemetry-inc! +jacobi-telemetry-slot-roi-canaries+ 1))
      (%telemetry-inc! +jacobi-telemetry-slot-planned-waves+ 1)
      (%telemetry-set! +jacobi-telemetry-slot-active-j-slots+ j-actual)
      (make-jacobi-wave-plan
        v-actual j-actual total hw-cap canary? mask out-toks out-pars))))

;; Update online Break-Even ROI gate & harvest lookahead trajectories after a wave.
;; Enforces `invRoiGateBoundsProseRegret`:
;;   - `consecutive-neg-roi < max-neg-roi-streak` ALWAYS holds after every step
;;     (reaching `max-neg-roi-streak` shrinks `lookahead-budget -> 0` and resets
;;     the streak immediately to `0`, restoring 0-regret `B=1`!).
;;   - When `accepted-k >= 2` AND break-even holds (`accepted-k > wave-us / baseline-us`),
;;     resets negative streak and re-expands `lookahead-budget` cleanly up to
;;     `max-lookahead-slots`.
(def (jacobi-observe-wave-outcome! (planner : jacobi-lookahead-planner)
                                   (accepted-k : :fixnum)
                                   (wave-us : :flonum)
                                   (baseline-us : :flonum)
                                   (lookahead-emitted : :s32vector := '#s32())
                                   (lookahead-n : :fixnum := 0)
                                   (anchor-tok : :fixnum := -1))
  => jacobi-roi-snapshot
  (using (p planner :- jacobi-lookahead-planner)
    (let* ((k-safe     (fxmax 1 accepted-k))
           (base-safe  (if (and (flfinite? baseline-us) (fl> baseline-us 0.0)) baseline-us 1.0))
           (wave-safe  (if (and (flfinite? wave-us) (fl> wave-us 0.0)) wave-us base-safe))
           (ratio      (fl/ wave-safe base-safe))
           ;; Exact integer cross-check at 1000x microsecond scale
           (t-b1-int   (fxmax 1 (inexact->exact (round (fl* base-safe 1000.0)))))
           (t-w-int    (fxmax t-b1-int (inexact->exact (round (fl* wave-safe 1000.0)))))
           (t-ex-int   (fxmax 0 (fx- t-w-int t-b1-int)))
           (pos-roi?   (and (fx>= k-safe 2)
                            (zero-extra-pass-tree-beats-baseline? k-safe 1 t-b1-int t-ex-int)))
           (was-act?   (fx> p.lookahead-budget 0)))
      ;; Update EWMA observables (alpha = 0.25).
      (set! p.ewma-accept-len
        (fl+ (fl* 0.75 p.ewma-accept-len) (fl* 0.25 (exact->inexact k-safe))))
      (set! p.ewma-overhead-ratio
        (fl+ (fl* 0.75 p.ewma-overhead-ratio) (fl* 0.25 ratio)))
      ;; Harvest non-committable lookahead tokens into the bounded Jacobi n-gram pool.
      (when (and (fx>= anchor-tok 0) (fx> lookahead-n 0) (s32vector? lookahead-emitted))
        (jacobi-ngram-pool-insert! p.pool anchor-tok lookahead-emitted lookahead-n))
      ;; Online Break-Even ROI State Machine.
      (cond
        (pos-roi?
         (let ((reexp? (fx= p.lookahead-budget 0)))
           (set! p.lookahead-budget
             (fxmin p.max-lookahead-slots
                    (if reexp? (fxmin 2 p.max-lookahead-slots)
                        (fxmin p.max-lookahead-slots (fx+ p.lookahead-budget 1)))))
           (set! p.consecutive-neg-roi 0)
           (set! p.waves-since-shrink 0)
           (when (and reexp? (fx> p.lookahead-budget 0))
             (set! p.roi-reexpand-count (fx+ p.roi-reexpand-count 1)))))
        (was-act?
         (let ((next-streak (fx+ p.consecutive-neg-roi 1)))
           (if (fx>= next-streak p.max-neg-roi-streak)
             (begin
               (set! p.lookahead-budget 0)
               (set! p.consecutive-neg-roi 0)
               (set! p.waves-since-shrink 0)
               (set! p.roi-shrink-count (fx+ p.roi-shrink-count 1))
               (%telemetry-inc! +jacobi-telemetry-slot-roi-shrinks+ 1))
             (begin
               (set! p.consecutive-neg-roi next-streak)
               (set! p.waves-since-shrink 0)))))
        (else
         ;; Budget is 0 (0-regret B=1 regime): advance canary cooldown counter
         ;; unless this wave already consumed a canary probe.
         (set! p.consecutive-neg-roi 0)
         (if p.last-wave-canary?
           (set! p.waves-since-shrink 0)
           (set! p.waves-since-shrink (fx+ p.waves-since-shrink 1)))))
      (set! p.last-wave-canary? #f)
      (atomic-fxbox-fetch-add! p.state-gen-ab 1 (memory-order acquire-release))
      (jacobi-planner-roi-snapshot p))))

(def (jacobi-planner-roi-snapshot (planner : jacobi-lookahead-planner))
  => jacobi-roi-snapshot
  (using (p planner :- jacobi-lookahead-planner)
    (using (pool p.pool :- jacobi-ngram-pool)
      (make-jacobi-roi-snapshot
        p.lookahead-budget
        p.max-lookahead-slots
        p.consecutive-neg-roi
        p.waves-since-shrink
        p.roi-shrink-count
        p.roi-canary-count
        p.roi-reexpand-count
        p.ewma-accept-len
        p.ewma-overhead-ratio
        pool.hits
        pool.inserts
        p.planned-waves
        (%telemetry-sum +jacobi-telemetry-slot-contamination-blocks+)
        (%telemetry-sum +jacobi-telemetry-slot-moe-drops+)))))

;; ============================================================================
;; 7. `:std/interface` Implementation & POO Prototype
;; ============================================================================

(def (%jlp-plan-wave! (self : jacobi-lookahead-planner)
                      (toks : :s32vector) (pars : :s32vector) (verify-n : :fixnum)
                      (cap : :fixnum) (recurrent-gdn? : :boolean))
  => jacobi-wave-plan
  (jacobi-plan-disjoint-wave! self toks pars verify-n cap recurrent-gdn?))

(def (%jlp-observe-wave! (self : jacobi-lookahead-planner)
                         (accepted-k : :fixnum) (wave-us : :flonum) (baseline-us : :flonum)
                         (lookahead-emitted : :s32vector) (lookahead-n : :fixnum)
                         (anchor-tok : :fixnum))
  => jacobi-roi-snapshot
  (jacobi-observe-wave-outcome! self accepted-k wave-us baseline-us
                                lookahead-emitted lookahead-n anchor-tok))

(def (%jlp-confine-experts (self : jacobi-lookahead-planner)
                           (v-experts : :list) (j-experts-raw : :list) (j-weights-raw : :list))
  => jacobi-moe-confinement
  (confine-lookahead-experts-to-verification-union v-experts j-experts-raw j-weights-raw))

(def (%jlp-reset-planner! (self : jacobi-lookahead-planner)) => :void
  (jacobi-planner-reset! self))

(def (%jlp-roi-snapshot (self : jacobi-lookahead-planner)) => jacobi-roi-snapshot
  (jacobi-planner-roi-snapshot self))

(implement JacobiLookaheadPlannerIface jacobi-lookahead-planner
  (plan-wave!      %jlp-plan-wave!)
  (observe-wave!   %jlp-observe-wave!)
  (confine-experts %jlp-confine-experts)
  (reset-planner!  %jlp-reset-planner!)
  (roi-snapshot    %jlp-roi-snapshot))

(def (make-jacobi-lookahead-planner-iface
       (initial-budget      : :fixnum := 2)
       (max-lookahead-slots : :fixnum := +jacobi-default-max-lookahead-slots+)
       (max-neg-roi-streak  : :fixnum := +jacobi-default-max-neg-roi-streak+)
       (canary-interval     : :fixnum := +jacobi-default-canary-interval+)
       (pool-capacity       : :fixnum := +jacobi-default-pool-capacity+)
       (sub-ms-slot-opt     : :t := #f))
  (let ((raw (create-jacobi-lookahead-planner
               initial-budget max-lookahead-slots max-neg-roi-streak
               canary-interval pool-capacity sub-ms-slot-opt)))
    (values (JacobiLookaheadPlannerIface raw) raw)))

(.def DisjointJacobiLookaheadEngine.
  identity:               'decode-disjoint-parallel-jacobi-lookahead-engine
  feature:                'jacobi-lookahead
  gdn-zero-blit-cap:      +jacobi-gdn-zero-blit-cap+
  pure-attn-tree-cap:     +jacobi-pure-attn-tree-cap+
  max-lookahead-slots:    +jacobi-default-max-lookahead-slots+
  max-neg-roi-streak:     +jacobi-default-max-neg-roi-streak+
  canary-interval:        +jacobi-default-canary-interval+
  zero-extra-expert-dram: #t
  non-committable-j:      #t)
