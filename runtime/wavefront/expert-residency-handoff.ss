;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Cross-Cluster Dynamic Frequency Aging & Quiescent Prefill-to-Decode
;;; Hot-Expert Handoff (`runtime/wavefront/expert-residency-handoff.ss`).
;;;
;;; Pure Gerbil Scheme runtime adapter backed by verified Tier-1 Std SSOT
;;; `std/lease/online-expert-residency-convergence.ss`:
;;;   - Strictly protects Base-Core slots `[0 .. base-cap - 1]`.
;;;   - Enforces GPU epoch quiescence (`last-gpu-epoch <= completed-epoch`).
;;;   - Zero C/FFI, zero new Metal kernels, zero raw mutexes, `GLOBAL_SCC = 0`.

(import :std/sync/concurrent
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
        :tao3k/kontinuum/std/lease/expert-base-core-and-ascent-policy
        :tao3k/kontinuum/std/lease/online-expert-residency-convergence
        (only-in :tao3k/kontinuum/std/lease/slab-residency-single-cb-closure
                 slab-mid-decode-evict-defer-to-quiescent?)
        (only-in :tao3k/kontinuum/std/lease/lexicographic-lcb-tiering
                 empirical-bayes-beta-lcb-bp
                 schmitt-core-admitted?
                 schmitt-halo-handoff-swap-admissible?)
        (only-in :tao3k/kontinuum/std/algorithms/wave-residency-convergence
                 live-handoff-midturn-swap-admissible? live-handoff-free-fill-cap)
        (only-in :tao3k/kontinuum/std/algorithms/wave-execution-governor-policy
                 wave-gov-quiescent-promote-admissible?)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-os-detailed-memory-telemetry
                 host-memory-telemetry-kernel-pressure-level
                 host-memory-telemetry-swapout-pages-per-s)
        (only-in :tao3k/kontinuum/profiles/inference/wave-execution-governor WaveExecutionGovernorSpec.)
        "device-program.ss"
        "wavefront-residency-algebra.ss"
        "pre-wired-transient-staging.ss"
        (only-in "pre-wired-split-moe-ops.ss" pre-wired-split-t2-direct-ready?)
        "pre-wired-expert-slab-driver.ss"
        "expert-overlay-loader.ss"
        (only-in "layer-residency-pipeline.ss" current-silence-warm-yield?-fn))

(export
  handoff-victim-effective-misses
  overram-handoff-swap-admissible?
  overram-midturn-quiescent-promote-admissible?
  expert-apply-shift-dynamic-decay!
  expert-handoff-prefill-to-decode!
  expert-quiescent-promote-turn-boundary!
  expert-maybe-midturn-quiescent-promote!)

(declare (block) (standard-bindings) (extended-bindings))

;; Monotonically decay frequencies of surviving dynamic slots `[base-cap .. cap - 1]`
;; and clear their stale decode-warm markers on genuine cross-cluster topic shifts,
;; leaving Base-Core `[0 .. base-cap - 1]` completely untouched.
(def (expert-apply-shift-dynamic-decay!
       (drv : pre-wired-expert-slab-driver)
       (base-cap : :fixnum)
       (shift-bits : :fixnum := +default-shift-decay-bits+)) => :fixnum
  (let* ((pool  (:- (pre-wired-expert-slab-driver-pool drv) pre-wired-pool-state))
         (stg   (:- (pre-wired-expert-slab-driver-staging drv) pre-wired-transient-staging))
         (nl    (vector-length (pre-wired-expert-slab-driver-layers drv)))
         (dtvv  (pre-wired-transient-staging-decode-touch-vec stg))
         (cnt   0))
    (do ((li 0 (fx+ li 1))) ((fx>= li nl) cnt)
      (let* ((slots (:- (vector-ref (pre-wired-pool-state-layers-vec pool) li) :vector))
             (lcap  (vector-length slots))
             (lbcap (fxmax 0 (fxmin base-cap lcap)))
             (dtv-l (:- (vector-ref dtvv li) :s32vector)))
        (do ((s lbcap (fx+ s 1))) ((fx>= s lcap))
          (let* ((sl (:- (vector-ref slots s) pre-wired-pool-slot))
                 (e  (pre-wired-pool-slot-expert-id sl)))
            (when (fx>= e 0)
              (set! (pre-wired-pool-slot-freq sl)
                (dynamic-shift-decay-freq (pre-wired-pool-slot-freq sl) shift-bits))
              (s32vector-set! dtv-l e 0)
              (set! cnt (fx+ cnt 1)))))))))

;; Pure Lean-bound effective miss count for Schmitt-Halo victim evaluation
;; (`OverRamMidturnResidencyAndModeBRoiLaw.lean` Law `OMR-2`):
;; Under Split-Ind GPU hits, `tick-counter` advances only on recovered layers,
;; so decode-untouched (`dt == 0`) dynamic slots must accumulate real decode waves
;; instead of staying frozen at `ms = 0` inside Schmitt-Core!
(def (handoff-victim-effective-misses (dt : :fixnum) (tick-misses : :fixnum) (decode-waves : :fixnum)) => :fixnum
  (if (fx= dt 0)
    (fxmin 256 (fxmax (fxmax 0 tick-misses) (fxmax 0 decode-waves)))
    (fxmin 256 (fxmax 0 tick-misses))))

;; Pure Lean-bound Over-RAM destructive handoff swap gate
;; (`HandoffShortlistSpineAndLookaheadLaw.lean`):
;; suppresses synchronous destructive Pass-B swaps on closed-set grammar shortlist
;; waves (`shortlist-len > 0`) and on short prompts (`total-phv-hits < 512`, i.e.
;; `< 64` tokens on `K = 8`, or `hits < 4`) when Tier-1 is already full (`live-n >= lcap`),
;; while preserving zero-eviction free-slot fills (`live-n < lcap`) and genuine
;; long-prompt topic shifts (`total-phv-hits >= 512` and `hits >= 4`).
(def (overram-handoff-swap-admissible?
       (over-ram? : :boolean)
       (shortlist-len : :fixnum)
       (live-n : :fixnum)
       (lcap : :fixnum)
       (total-phv-hits : :fixnum)
       (hits : :fixnum)
       (min-hits : :fixnum)) => :boolean
  (if (not over-ram?)
    (fx>= hits min-hits)
    (and (fx<= shortlist-len 0)
         (if (fx>= live-n lcap)
           (and (fx>= total-phv-hits 512)
                (fx>= hits (fxmax 4 min-hits)))
           (fx>= hits min-hits)))))

;; Pure Lean-bound mid-turn batched quiescent promotion gate (`Law OMR-3`):
;; strictly Over-RAM, cooldown >= 12 waves, >= 24 accumulated Split-Ind misses,
;; and calm UMA (`press == 0` and `swp == 0`).
(def (overram-midturn-quiescent-promote-admissible?
       (over-ram? : :boolean)
       (waves-since : :fixnum)
       (sb-misses-since : :fixnum)
       (swapout-pps : :fixnum)
       (pressure-level : :fixnum)
       (min-waves : :fixnum := 12)
       (min-misses : :fixnum := 24)) => :boolean
  (and over-ram?
       (fx>= waves-since (fxmax 8 min-waves))
       (fx>= sb-misses-since (fxmax 12 min-misses))
       (wave-gov-quiescent-promote-admissible? #t swapout-pps pressure-level)))

(def (%find-coldest-handoff-victim
       (slots : :vector) (n-layers : :fixnum) (dtv-l : :s32vector) (phv-l : :s32vector)
       (cur-tick : :fixnum) (bcap : :fixnum) (cap : :fixnum)
       (comp-ep : :fixnum) (next-wep : :fixnum) (reserved : :list)
       (decode-waves : :fixnum := 0))
  (let* ((lim (fxmin cap (vector-length slots)))
         (tick-div (fxmax 1 (fx* lim (fxmax 1 n-layers)))))
    (let lp ((s (fxmax 0 (fxmin bcap lim))) (best -1) (bp 999999) (bf 999999) (bt 0) (bhalo? #f))
      (if (fx>= s lim)
        (values best bf bhalo?)
        (if (memv s reserved)
          (lp (fx+ s 1) best bp bf bt bhalo?)
          (let* ((sl (:- (vector-ref slots s) pre-wired-pool-slot))
                 (e  (pre-wired-pool-slot-expert-id sl)))
            (if (or (fx< e 0)
                    (fx> (pre-wired-pool-slot-last-gpu-epoch sl) comp-ep)
                    (fx>= (pre-wired-pool-slot-pinned-wave-epoch sl) next-wep))
              (lp (fx+ s 1) best bp bf bt bhalo?)
              (let* ((f  (pre-wired-pool-slot-freq sl))
                     (t  (pre-wired-pool-slot-last-used-tick sl))
                     (ph (s32vector-ref phv-l e))
                     (dt (s32vector-ref dtv-l e))
                     (a0 (fxmin 4 (fxmax 1 ph)))
                     (tms (fxmin 256 (fxquotient (fxmax 0 (fx- cur-tick t)) tick-div)))
                     (ms (handoff-victim-effective-misses dt tms decode-waves))
                     (lcb (empirical-bayes-beta-lcb-bp a0 1 f ms 256))
                     (core? (schmitt-core-admitted? #t lcb 5000 3500))
                     (cons? (and core? (fx> ph 0) (fx> dt 0)))
                     (stratum (cond (cons? 2) (core? 1) (else 0)))
                     (vp (fx+ (fx* stratum 10001) lcb)))
                (if (or (fx< best 0)
                        (fx< vp bp)
                        (and (fx= vp bp) (victim-colder-than? f t bf bt)))
                  (lp (fx+ s 1) s vp f t (not core?))
                  (lp (fx+ s 1) best bp bf bt bhalo?))))))))))

;; Run right before Decode Wave 0 after prefill completes:
;;   Pass A: Zero-eviction fill of FREE dynamic slots `[bcap .. cap - 1]` from prefill histogram.
;;   Pass B: When `shift-armed?`, bounded quiescent replacement of coldest decayed dynamic slots.
;;   Pass C: Bounded non-blocking `MADV_WILLNEED` for next hottest cold prompt experts.
(def (expert-handoff-prefill-to-decode!
       (drv : pre-wired-expert-slab-driver)
       (shortlist-len : :fixnum := 0)) => :void
  (let ((stg-raw (pre-wired-expert-slab-driver-staging drv))
        (pool-raw (pre-wired-expert-slab-driver-pool drv)))
    (when (and (pre-wired-transient-staging? stg-raw)
               (pre-wired-pool-state? pool-raw)
               (pre-wired-transient-staging-prefill-pending? (:- stg-raw pre-wired-transient-staging)))
      (let* ((stg      (:- stg-raw pre-wired-transient-staging))
             (pool     (:- pool-raw pre-wired-pool-state))
             (prog     (pre-wired-expert-slab-driver-prog drv))
             (lays     (pre-wired-expert-slab-driver-layers drv))
             (nl       (vector-length lays))
             (E        (pre-wired-pool-state-n-experts pool))
             (raw-bcap (pre-wired-transient-staging-base-core-cap stg))
             (armed?   (pre-wired-transient-staging-shift-armed? stg))
             (fl-q16   (pre-wired-expert-slab-driver-mass-floor-q16 drv))
             (allow-sw? (live-handoff-midturn-swap-admissible? armed? fl-q16))
             (phvv     (pre-wired-transient-staging-prefill-hist-vec stg))
             (dtvv     (pre-wired-transient-staging-decode-touch-vec stg))
             (live-v   (pre-wired-transient-staging-layer-live-hot stg))
             (hcnts    (pre-wired-pool-state-hot-counts pool))
             (max-sw   +default-prefill-handoff-swaps+)
             (max-adv  +default-prefill-handoff-advises+)
             (min-hits +default-prefill-handoff-min-hits+)
             (max-vf   +default-prefill-handoff-max-vic-freq+))
        (set! (pre-wired-transient-staging-prefill-pending? stg) #f)
        (pre-wired-pool-complete-epoch! pool (pre-wired-expert-slab-driver-wave-epoch drv))
        (let ((comp-ep  (pre-wired-pool-state-completed-epoch pool))
              (next-wep (fx+ (pre-wired-expert-slab-driver-wave-epoch drv) 1)))
          (do ((li 0 (fx+ li 1))) ((fx>= li nl))
            (let* ((lay    (:- (vector-ref lays li) pre-wired-slab-layer))
                   (gs     (pre-wired-slab-layer-gu-stride lay))
                   (ds     (pre-wired-slab-layer-dn-stride lay))
                   (slots  (:- (vector-ref (pre-wired-pool-state-layers-vec pool) li) :vector))
                   (lcap   (vector-length slots))
                   (lbcap  (fxmax 0 (fxmin raw-bcap lcap)))
                   (e2s    (:- (vector-ref (pre-wired-pool-state-e2s-vec pool) li) :s32vector))
                   (dtv-l  (:- (vector-ref dtvv li) :s32vector))
                   (phv-l  (:- (vector-ref phvv li) :s32vector))
                   (live-n (s32vector-ref live-v li))
                   (over?  (pre-wired-transient-staging-evict-cold-mmap? stg))
                   (eff-max-sw (if over? (fxmin 2 max-sw) max-sw))
                   (free-budget (if (fx>= live-n lcap) 0
                                  (let ((raw-fb (ect-moe-prefill-handoff-free-fill-cap live-n lcap over?)))
                                    (if over? (fxmin 4 raw-fb) raw-fb))))
                   (eff-adv (if (or over? (fx>= live-n lcap)) 0 max-adv))
                   (tot-phv (if (and over? (fx>= live-n lcap))
                              (let lp ((e 0) (acc 0))
                                (if (fx>= e E) acc
                                  (lp (fx+ e 1) (fx+ acc (s32vector-ref phv-l e)))))
                              512))
                   (sw-allowed-layer? (and (or allow-sw? armed?)
                                           (or (not over?)
                                               (and (fx<= shortlist-len 0)
                                                    (or (fx< live-n lcap)
                                                        (fx>= tot-phv 512))))))
                   (cand-min-hits (if (and over? (fx>= live-n lcap))
                                    (fxmax 4 min-hits)
                                    min-hits))
                   (cands  (if (and (fx>= live-n lcap) (not sw-allowed-layer?)) '()
                             (expert-extract-top-candidates phv-l E cand-min-hits (fx+ (fxmax free-budget (fxmax 8 eff-max-sw)) eff-adv))))
                   (binds  '()) (unb '()) (res '())
                   (fills  0) (swaps 0) (advs 0))
              (for-each
                (lambda (pr)
                  (let ((eid  (:- (car pr) :fixnum))
                        (hits (:- (cdr pr) :fixnum)))
                    (when (and (fx>= eid 0) (fx< eid E) (fx< (s32vector-ref e2s eid) 0))
                      (let ((fs (if (fx< fills free-budget)
                                  (expert-find-free-t1-slot slots lbcap lcap res)
                                  -1)))
                        (cond
                          ((fx>= fs 0)
                           (let* ((sl (:- (vector-ref slots fs) pre-wired-pool-slot))
                                  (tk (fx+ (pre-wired-pool-state-tick-counter pool) 1)))
                             (set! (pre-wired-pool-state-tick-counter pool) tk)
                             (set! (pre-wired-pool-slot-expert-id sl) eid)
                             (set! (pre-wired-pool-slot-freq sl) (fxmin 8 (fx+ 2 hits)))
                             (set! (pre-wired-pool-slot-last-used-tick sl) tk)
                             (set! (pre-wired-pool-slot-hot? sl) #t)
                             (s32vector-set! dtv-l eid 1)
                             (s32vector-set! e2s eid fs)
                             (set! live-n (fxmin lcap (fx+ live-n 1)))
                             (s32vector-set! live-v li live-n)
                             (s32vector-set! hcnts li live-n)
                             (set! res (cons fs res))
                             (set! binds (cons (cons eid fs) binds))
                             (set! fills (fx+ fills 1))
                             (set! (pre-wired-transient-staging-handoff-fills stg)
                               (fx+ (pre-wired-transient-staging-handoff-fills stg) 1))))
                          ((and (or allow-sw? armed?)
                                (fx>= live-n lcap)
                                (fx< swaps eff-max-sw)
                                (overram-handoff-swap-admissible? over? shortlist-len live-n lcap tot-phv hits min-hits))
                           (let-values (((vic vf vhalo?)
                                         (%find-coldest-handoff-victim
                                           slots nl dtv-l phv-l (pre-wired-pool-state-tick-counter pool)
                                           lbcap lcap comp-ep next-wep res)))
                             (if (and (fx>= vic 0)
                                      (let ((vsl (:- (vector-ref slots vic) pre-wired-pool-slot)))
                                        (or (and allow-sw?
                                                 (prefill-handoff-swap-admissible?
                                                   armed? vic lbcap lcap swaps eff-max-sw hits min-hits vf max-vf
                                                   (pre-wired-pool-slot-last-gpu-epoch vsl) comp-ep
                                                   (pre-wired-pool-slot-pinned-wave-epoch vsl) next-wep))
                                            (schmitt-halo-handoff-swap-admissible?
                                              armed? vhalo? vic lbcap lcap swaps eff-max-sw hits min-hits
                                              (pre-wired-pool-slot-last-gpu-epoch vsl) comp-ep
                                              (pre-wired-pool-slot-pinned-wave-epoch vsl) next-wep))))
                               (let* ((vsl   (:- (vector-ref slots vic) pre-wired-pool-slot))
                                      (old-e (pre-wired-pool-slot-expert-id vsl))
                                      (tk    (fx+ (pre-wired-pool-state-tick-counter pool) 1))
                                      (gu-off (nd11-slice-byte-off (pre-wired-slab-layer-gu-base-off lay) eid gs))
                                      (dn-off (nd11-slice-byte-off (pre-wired-slab-layer-dn-base-off lay) eid ds)))
                                 (gpu-prog-advise-file-range! prog (pre-wired-slab-layer-gu-path lay) gu-off gs)
                                 (gpu-prog-advise-file-range! prog (pre-wired-slab-layer-dn-path lay) dn-off ds)
                                 (when (fx>= old-e 0)
                                   (s32vector-set! e2s old-e -1)
                                   (s32vector-set! dtv-l old-e 0)
                                   (set! (pre-wired-pool-state-evictions pool)
                                     (fx+ (pre-wired-pool-state-evictions pool) 1)))
                                 (set! (pre-wired-pool-state-tick-counter pool) tk)
                                 (set! (pre-wired-pool-slot-expert-id vsl) eid)
                                 (set! (pre-wired-pool-slot-freq vsl) (fxmin 8 (fx+ 2 hits)))
                                 (set! (pre-wired-pool-slot-last-used-tick vsl) tk)
                                 (set! (pre-wired-pool-slot-hot? vsl) #t)
                                 (s32vector-set! dtv-l eid 1)
                                 (s32vector-set! e2s eid vic)
                                 (set! res (cons vic res))
                                 (set! unb (cons vic unb))
                                 (set! binds (cons (cons eid vic) binds))
                                 (set! swaps (fx+ swaps 1))
                                 (set! (pre-wired-transient-staging-handoff-swaps stg)
                                   (fx+ (pre-wired-transient-staging-handoff-swaps stg) 1)))
                               (when (fx< advs eff-adv)
                                 (let ((gu-off (nd11-slice-byte-off (pre-wired-slab-layer-gu-base-off lay) eid gs))
                                       (dn-off (nd11-slice-byte-off (pre-wired-slab-layer-dn-base-off lay) eid ds)))
                                   (gpu-prog-advise-file-range! prog (pre-wired-slab-layer-gu-path lay) gu-off gs)
                                   (gpu-prog-advise-file-range! prog (pre-wired-slab-layer-dn-path lay) dn-off ds)
                                   (set! advs (fx+ advs 1))
                                   (set! (pre-wired-transient-staging-handoff-advises stg)
                                     (fx+ (pre-wired-transient-staging-handoff-advises stg) 1)))))))
                          ((fx< advs eff-adv)
                           (let ((gu-off (nd11-slice-byte-off (pre-wired-slab-layer-gu-base-off lay) eid gs))
                                 (dn-off (nd11-slice-byte-off (pre-wired-slab-layer-dn-base-off lay) eid ds)))
                             (gpu-prog-advise-file-range! prog (pre-wired-slab-layer-gu-path lay) gu-off gs)
                             (gpu-prog-advise-file-range! prog (pre-wired-slab-layer-dn-path lay) dn-off ds)
                             (set! advs (fx+ advs 1))
                             (set! (pre-wired-transient-staging-handoff-advises stg)
                               (fx+ (pre-wired-transient-staging-handoff-advises stg) 1)))))))))
                cands)
              (when (or (pair? binds) (pair? unb))
                (pre-wired-expert-slab-driver-materialize-tier1-binds! drv lay (reverse binds) (reverse unb)))
              (do ((e 0 (fx+ e 1))) ((fx>= e E)) (s32vector-set! phv-l e 0)))))
        (pre-wired-transient-clear-shift-armed! stg))))
  (void))

;; Quiescent turn-boundary batched Hot-Core promotion (`0` active-turn IOMMU stalls, Base-Core protected).
(def (expert-quiescent-promote-turn-boundary!
       (drv : pre-wired-expert-slab-driver)
       (max-per-layer : :fixnum := 4)) => :fixnum
  (let ((pool-raw (pre-wired-expert-slab-driver-pool drv))
        (stg-raw  (pre-wired-expert-slab-driver-staging drv)))
    (if (not (and (pre-wired-pool-state? pool-raw) (pre-wired-transient-staging? stg-raw)))
      0
      (let* ((pool (:- pool-raw pre-wired-pool-state))
             (stg  (:- stg-raw pre-wired-transient-staging))
             (lays (pre-wired-expert-slab-driver-layers drv))
             (nl   (vector-length lays))
             (raw-bcap (pre-wired-transient-staging-base-core-cap stg))
             (E    (pre-wired-transient-staging-n-experts stg))
             (hyst (fxmax 2 (:- (.@ WaveExecutionGovernorSpec. decode-hot-core-min-hyst) :fixnum)))
             (live-v (pre-wired-transient-staging-layer-live-hot stg))
             (hcnts  (pre-wired-pool-state-hot-counts pool))
             (tot    0))
        (pre-wired-pool-complete-epoch! pool (pre-wired-expert-slab-driver-wave-epoch drv))
        (let* ((comp-ep (pre-wired-pool-state-completed-epoch pool))
               (next-wep (fx+ (pre-wired-expert-slab-driver-wave-epoch drv) 1))
               (lay0-sb (if (fx> nl 0)
                          (let ((l0 (:- (vector-ref lays 0) pre-wired-slab-layer)))
                            (+ (pre-wired-slab-layer-gu-stride l0)
                               (pre-wired-slab-layer-up-stride l0)
                               (pre-wired-slab-layer-dn-stride l0)))
                          0))
               (max-fill (if (fx> lay0-sb 0) (ect-moe-quiescent-free-fill-cap max-per-layer nl lay0-sb) 0)))
          (do ((li 0 (fx+ li 1)))
              ((or (fx>= li nl)
                   (let ((yf (current-silence-warm-yield?-fn)))
                     (and (procedure? yf) (yf))))
               tot)
            (let* ((lay   (:- (vector-ref lays li) pre-wired-slab-layer))
                   (slots (:- (vector-ref (pre-wired-pool-state-layers-vec pool) li) :vector))
                   (lcap  (vector-length slots))
                   (lbcap (fxmax 0 (fxmin raw-bcap lcap)))
                   (e2s   (:- (vector-ref (pre-wired-pool-state-e2s-vec pool) li) :s32vector))
                   (gfreq (:- (vector-ref (pre-wired-transient-staging-ghost-freq-vec stg) li) :s32vector))
                   (dtv-l (:- (vector-ref (pre-wired-transient-staging-decode-touch-vec stg) li) :s32vector))
                   (phv-l (:- (vector-ref (pre-wired-transient-staging-prefill-hist-vec stg) li) :s32vector))
                   (wtc-l (:- (vector-ref (pre-wired-transient-staging-wave-touch-cnt-vec stg) li) :s32vector))
                   (cands '()))
              (let ((live-n0 (s32vector-ref live-v li)))
                (do ((e 0 (fx+ e 1))) ((fx>= e E))
                  (let* ((free-room? (fx< live-n0 lcap))
                         (min-w (if free-room? 0 2))
                         (wtc   (s32vector-ref wtc-l e))
                         (gf    (s32vector-ref gfreq e)))
                    (when (and (fx< (s32vector-ref e2s e) 0) (fx>= wtc min-w) (fx> gf 0))
                      (set! cands (cons (cons e (if free-room? (fx+ gf (fx* 8 wtc)) gf)) cands))))))
              (let* ((sorted (pre-wired-transient-sort-freq-desc cands))
                     (live-n (s32vector-ref live-v li))
                     (binds '()) (unbinds '()) (res '()) (fills-d 0) (rems-d 0))
                (let lp ((xs sorted))
                  (when (and (pair? xs) (or (fx< fills-d max-fill) (fx< rems-d max-per-layer)))
                    (let* ((e (:- (caar xs) :fixnum)) (gf (:- (cdar xs) :fixnum))
                           (fs (if (fx< fills-d max-fill) (expert-find-free-t1-slot slots lbcap lcap res) -1)))
                      (if (fx>= fs 0)
                        (let* ((sl (:- (vector-ref slots fs) pre-wired-pool-slot))
                               (tk (fx+ (pre-wired-pool-state-tick-counter pool) 1)))
                          (set! (pre-wired-pool-state-tick-counter pool) tk)
                          (set! (pre-wired-pool-slot-expert-id sl) e) (set! (pre-wired-pool-slot-freq sl) (fxmax 4 gf))
                          (set! (pre-wired-pool-slot-last-used-tick sl) tk) (set! (pre-wired-pool-slot-hot? sl) #t)
                          (s32vector-set! dtv-l e 1) (s32vector-set! e2s e fs)
                          (s32vector-set! gfreq e 0) (s32vector-set! wtc-l e 0)
                          (set! live-n (fxmin lcap (fx+ live-n 1))) (s32vector-set! live-v li live-n) (s32vector-set! hcnts li live-n)
                          (set! (pre-wired-transient-staging-hot-core-fills stg) (fx+ (pre-wired-transient-staging-hot-core-fills stg) 1))
                          (set! res (cons fs res)) (set! binds (cons (cons e fs) binds)) (set! fills-d (fx+ fills-d 1)))
                        (when (fx< rems-d max-per-layer)
                          (let-values (((vic vf vhalo?)
                                        (%find-coldest-handoff-victim
                                          slots nl dtv-l phv-l (pre-wired-pool-state-tick-counter pool)
                                          lbcap lcap comp-ep next-wep res
                                          (pre-wired-transient-staging-wave-seq stg))))
                            (let* ((wtc-e    (s32vector-ref wtc-l e))
                                   (cand-lcb (empirical-bayes-beta-lcb-bp 2 1 (fxmax wtc-e gf) 2 256))
                                   (schmitt-ok? (and vhalo?
                                                     (fx>= wtc-e 2)
                                                     (schmitt-core-admitted? #f cand-lcb 5000 3500))))
                              (when (and (fx>= vic 0) (or (fx>= gf (fx+ vf hyst)) schmitt-ok?))
                              (let* ((sl (:- (vector-ref slots vic) pre-wired-pool-slot))
                                     (old-e (pre-wired-pool-slot-expert-id sl))
                                     (tk (fx+ (pre-wired-pool-state-tick-counter pool) 1)))
                                (set! (pre-wired-pool-state-tick-counter pool) tk)
                                (when (fx>= old-e 0)
                                  (s32vector-set! e2s old-e -1)
                                  (set! (pre-wired-pool-state-evictions pool) (fx+ (pre-wired-pool-state-evictions pool) 1)))
                                (set! (pre-wired-pool-slot-expert-id sl) e) (set! (pre-wired-pool-slot-freq sl) (fxmax 2 gf))
                                (set! (pre-wired-pool-slot-last-used-tick sl) tk) (set! (pre-wired-pool-slot-hot? sl) #t)
                                (s32vector-set! dtv-l e 1) (s32vector-set! e2s e vic)
                                (s32vector-set! gfreq e 0) (s32vector-set! wtc-l e 0)
                                (set! (pre-wired-transient-staging-hot-core-promotes stg) (fx+ (pre-wired-transient-staging-hot-core-promotes stg) 1))
                                (set! res (cons vic res)) (set! unbinds (cons vic unbinds))
                                (set! binds (cons (cons e vic) binds)) (set! rems-d (fx+ rems-d 1)))))))))
                    (lp (cdr xs))))
                (when (or (pair? binds) (pair? unbinds))
                  (pre-wired-expert-slab-driver-materialize-tier1-binds! drv lay (reverse binds) (reverse unbinds))
                  (set! tot (fx+ tot (length binds))))))))))))

;; Per-driver mid-turn promotion watermarks `(cons last-wave-seq last-sb-misses)`.
(def +midturn-promote-watermarks+ (make-concurrent-table 16 eq? eq?-hash))

;; Between-wave quiescent batched Hot-Core convergence (`Law OMR-3` & `OMR-4`):
;; runs strictly when GPU CB is already complete, Over-RAM driver is active,
;; cooldown (`>= 12` waves) & accumulated Split-Ind misses (`>= 24`) fired,
;; and UMA is calm (`press == 0` and `swp == 0`). Zero `sb-cache` invalidations!
(def (expert-maybe-midturn-quiescent-promote!
       (drv : pre-wired-expert-slab-driver)
       (max-per-layer : :fixnum := 2)) => :fixnum
  (let ((stg-raw (pre-wired-expert-slab-driver-staging drv)))
    (if (or (pre-wired-expert-slab-driver-closed? drv)
            (pre-wired-expert-slab-driver-inram-strided? drv)
            (slab-mid-decode-evict-defer-to-quiescent?
              (pre-wired-split-t2-direct-ready? (pre-wired-expert-slab-driver-split-up drv)) #f)
            (not (pre-wired-transient-staging? stg-raw)))
      0
      (let* ((stg  (:- stg-raw pre-wired-transient-staging))
             (cur-w (pre-wired-transient-staging-wave-seq stg))
             (cur-m (pre-wired-expert-slab-driver-split-ind-sb-misses drv))
             (wm    (concurrent-table-ref +midturn-promote-watermarks+ drv #f))
             (lw    (if (pair? wm) (:- (car wm) :fixnum) 0))
             (lm    (if (pair? wm) (:- (cdr wm) :fixnum) 0))
             (dw    (fxmax 0 (fx- cur-w lw)))
             (dm    (fxmax 0 (fx- cur-m lm))))
        (if (or (fx< dw 12) (fx< dm 24))
          0
          (let* ((tel (host-os-detailed-memory-telemetry))
                 (swp (host-memory-telemetry-swapout-pages-per-s tel))
                 (prs (host-memory-telemetry-kernel-pressure-level tel)))
            (if (not (overram-midturn-quiescent-promote-admissible? #t dw dm swp prs 12 24))
              0
              (begin
                (concurrent-table-set! +midturn-promote-watermarks+ drv (cons cur-w cur-m))
                (expert-quiescent-promote-turn-boundary! drv max-per-layer)))))))))

;; Register quiescent prefill-to-decode handoff, turn-boundary, and mid-turn promote hooks.
(pre-wired-expert-slab-driver-set-handoff-hook! expert-handoff-prefill-to-decode!)
(pre-wired-expert-slab-driver-set-quiescent-promote-hook! expert-quiescent-promote-turn-boundary!)
(pre-wired-expert-slab-driver-set-midturn-promote-hook! expert-maybe-midturn-quiescent-promote!)
