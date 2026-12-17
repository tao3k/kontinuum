;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Cross-Cluster Dynamic Frequency Aging & Quiescent Prefill-to-Decode
;;; Hot-Expert Handoff (`runtime/decode/expert-residency-handoff.ss`).
;;;
;;; Pure Gerbil Scheme runtime adapter backed by verified Tier-1 Std SSOT
;;; `std/lease/online-expert-residency-convergence.ss`:
;;;   - Strictly protects Base-Core slots `[0 .. base-cap - 1]`.
;;;   - Enforces GPU epoch quiescence (`last-gpu-epoch <= completed-epoch`).
;;;   - Zero C/FFI, zero new Metal kernels, zero raw mutexes, `GLOBAL_SCC = 0`.

(import :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
        :tao3k/kontinuum/std/lease/expert-base-core-and-ascent-policy
        :tao3k/kontinuum/std/lease/online-expert-residency-convergence
        "device-program.ss"
        "pre-wired-transient-staging.ss"
        "pre-wired-expert-slab-driver.ss"
        "expert-lazy-loader.ss")

(export
  expert-apply-shift-dynamic-decay!
  expert-handoff-prefill-to-decode!)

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
         (cap   (pre-wired-pool-state-cap-per-layer pool))
         (bcap  (fxmax 0 (fxmin base-cap cap)))
         (dtvv  (pre-wired-transient-staging-decode-touch-vec stg))
         (cnt   0))
    (do ((li 0 (fx+ li 1))) ((fx>= li nl) cnt)
      (let ((slots (:- (vector-ref (pre-wired-pool-state-layers-vec pool) li) :vector))
            (dtv-l (:- (vector-ref dtvv li) :s32vector)))
        (do ((s bcap (fx+ s 1))) ((fx>= s cap))
          (let* ((sl (:- (vector-ref slots s) pre-wired-pool-slot))
                 (e  (pre-wired-pool-slot-expert-id sl)))
            (when (fx>= e 0)
              (set! (pre-wired-pool-slot-freq sl)
                (dynamic-shift-decay-freq (pre-wired-pool-slot-freq sl) shift-bits))
              (s32vector-set! dtv-l e 0)
              (set! cnt (fx+ cnt 1)))))))))

(def (%find-coldest-handoff-victim
       (slots : :vector) (bcap : :fixnum) (cap : :fixnum)
       (comp-ep : :fixnum) (next-wep : :fixnum) (reserved : :list))
  (let lp ((s bcap) (best -1) (bf 999999) (bt 0))
    (if (fx>= s cap)
      (values best bf)
      (if (memv s reserved)
        (lp (fx+ s 1) best bf bt)
        (let* ((sl (:- (vector-ref slots s) pre-wired-pool-slot))
               (e  (pre-wired-pool-slot-expert-id sl)))
          (if (or (fx< e 0)
                  (fx> (pre-wired-pool-slot-last-gpu-epoch sl) comp-ep)
                  (fx>= (pre-wired-pool-slot-pinned-wave-epoch sl) next-wep))
            (lp (fx+ s 1) best bf bt)
            (let ((f (pre-wired-pool-slot-freq sl))
                  (t (pre-wired-pool-slot-last-used-tick sl)))
              (if (or (fx< best 0) (victim-colder-than? f t bf bt))
                (lp (fx+ s 1) s f t)
                (lp (fx+ s 1) best bf bt)))))))))

;; Run right before Decode Wave 0 after prefill completes:
;;   Pass A: Zero-eviction fill of FREE dynamic slots `[bcap .. cap - 1]` from prefill histogram.
;;   Pass B: When `shift-armed?`, bounded quiescent replacement of coldest decayed dynamic slots.
;;   Pass C: Bounded non-blocking `MADV_WILLNEED` for next hottest cold prompt experts.
(def (expert-handoff-prefill-to-decode! (drv : pre-wired-expert-slab-driver)) => :void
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
             (cap      (pre-wired-pool-state-cap-per-layer pool))
             (bcap     (fxmax 0 (fxmin (pre-wired-transient-staging-base-core-cap stg) cap)))
             (armed?   (pre-wired-transient-staging-shift-armed? stg))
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
                   (e2s    (:- (vector-ref (pre-wired-pool-state-e2s-vec pool) li) :s32vector))
                   (dtv-l  (:- (vector-ref dtvv li) :s32vector))
                   (phv-l  (:- (vector-ref phvv li) :s32vector))
                   (live-n (s32vector-ref live-v li))
                   (cands  (expert-extract-top-candidates phv-l E min-hits (fx+ (fxmax 8 max-sw) max-adv)))
                   (free-budget (let ((rem (fxmax 0 (fx- cap live-n))))
                                  (if armed?
                                    (fxmin 6 rem)
                                    (if (fx> rem 6) (fxmin 4 (fx- rem 6)) (fxmin 2 rem)))))
                   (binds  '()) (unb '()) (res '())
                   (fills  0) (swaps 0) (advs 0))
              (for-each
                (lambda (pr)
                  (let ((eid  (:- (car pr) :fixnum))
                        (hits (:- (cdr pr) :fixnum)))
                    (when (and (fx>= eid 0) (fx< eid E) (fx< (s32vector-ref e2s eid) 0))
                      (let ((fs (if (fx< fills free-budget)
                                  (expert-find-free-t1-slot slots bcap cap res)
                                  -1)))
                        (cond
                          ((fx>= fs 0)
                           (let* ((sl (:- (vector-ref slots fs) pre-wired-pool-slot))
                                  (tk (fx+ (pre-wired-pool-state-tick-counter pool) 1))
                                  (gu-off (nd11-slice-byte-off (pre-wired-slab-layer-gu-base-off lay) eid gs))
                                  (dn-off (nd11-slice-byte-off (pre-wired-slab-layer-dn-base-off lay) eid ds)))
                             (gpu-prog-advise-file-range! prog (pre-wired-slab-layer-gu-path lay) gu-off gs)
                             (gpu-prog-advise-file-range! prog (pre-wired-slab-layer-dn-path lay) dn-off ds)
                             (set! (pre-wired-pool-state-tick-counter pool) tk)
                             (set! (pre-wired-pool-slot-expert-id sl) eid)
                             (set! (pre-wired-pool-slot-freq sl) (fxmin 8 (fx+ 2 hits)))
                             (set! (pre-wired-pool-slot-last-used-tick sl) tk)
                             (set! (pre-wired-pool-slot-hot? sl) #t)
                             (s32vector-set! dtv-l eid 1)
                             (s32vector-set! e2s eid fs)
                             (set! live-n (fxmin cap (fx+ live-n 1)))
                             (s32vector-set! live-v li live-n)
                             (s32vector-set! hcnts li live-n)
                             (set! res (cons fs res))
                             (set! binds (cons (cons eid fs) binds))
                             (set! fills (fx+ fills 1))
                             (set! (pre-wired-transient-staging-handoff-fills stg)
                               (fx+ (pre-wired-transient-staging-handoff-fills stg) 1))))
                          ((and armed? (fx< swaps max-sw))
                           (let-values (((vic vf) (%find-coldest-handoff-victim slots bcap cap comp-ep next-wep res)))
                             (if (and (fx>= vic 0)
                                      (let ((vsl (:- (vector-ref slots vic) pre-wired-pool-slot)))
                                        (prefill-handoff-swap-admissible?
                                          armed? vic bcap cap swaps max-sw hits min-hits vf max-vf
                                          (pre-wired-pool-slot-last-gpu-epoch vsl) comp-ep
                                          (pre-wired-pool-slot-pinned-wave-epoch vsl) next-wep)))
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
                               (when (fx< advs max-adv)
                                 (let ((gu-off (nd11-slice-byte-off (pre-wired-slab-layer-gu-base-off lay) eid gs))
                                       (dn-off (nd11-slice-byte-off (pre-wired-slab-layer-dn-base-off lay) eid ds)))
                                   (gpu-prog-advise-file-range! prog (pre-wired-slab-layer-gu-path lay) gu-off gs)
                                   (gpu-prog-advise-file-range! prog (pre-wired-slab-layer-dn-path lay) dn-off ds)
                                   (set! advs (fx+ advs 1))
                                   (set! (pre-wired-transient-staging-handoff-advises stg)
                                     (fx+ (pre-wired-transient-staging-handoff-advises stg) 1)))))))
                          ((fx< advs max-adv)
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

;; Register quiescent prefill-to-decode handoff hook on the slab driver.
(pre-wired-expert-slab-driver-set-handoff-hook! expert-handoff-prefill-to-decode!)
